import 'package:dart_craft/dart_craft.dart';
// The generated API, to call the native side with a handle no engine of Dart's names.
// ignore: implementation_imports
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft_example/main.dart';
import 'package:dart_craft_example/second_engine.dart';
import 'package:dart_craft_example/stand_in.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// What an engine's end is on a device, against the stand-in engine: a second shut down that succeeds and ends
/// nothing, `recovery` as the parent's engine answers it after its end, and every other call refused as it is for
/// a handle never started.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Matcher notStarted(int handle) => isA<InternalErrorException>().having(
    (error) => error.message,
    'message',
    'not-started: no engine is running under handle $handle',
  );

  test('a second shut down succeeds, and recovery after the first answers as '
      'before', () async {
    final engine = await CraftEngine.start(standInNoun);
    final before = await engine.recovery();
    await engine.shutDown();
    await engine.shutDown();
    await engine.shutDown();
    final after = await engine.recovery();
    expect(after.removed, before.removed);
    expect(after.untouched, before.untouched);
    expect(after.refused, before.refused);
    expect(after.failed, before.failed);
    expect(after.journal, ['journal']);
    expect(await CraftEngine.running(), isNot(anyElement(engine.handle)));
  });

  test('every other call of an ended engine is not-started', () async {
    final engine = await CraftEngine.start(standInNoun);
    await engine.shutDown();
    await expectLater(
      engine.request('echo', {}),
      throwsA(notStarted(engine.handle)),
    );
    await expectLater(engine.mcp('line'), throwsA(notStarted(engine.handle)));
    await expectLater(
      engine.frameBytes({'width': 4, 'height': 4}),
      throwsA(notStarted(engine.handle)),
    );
    await expectLater(
      (await engine.startJob('count', {'beats': 1})).result,
      throwsA(notStarted(engine.handle)),
    );
    await expectLater(
      PreviewController.create(engine, pixelSize: const Size(10, 10)),
      throwsA(notStarted(engine.handle)),
    );
  });

  test('a job running at the end fails as cancelled, and one started after '
      'it as not-started', () async {
    final engine = await CraftEngine.start(standInNoun);
    final running = await engine.startJob('count', {'beats': 2000, 'ms': 5});
    await running.progress.first;
    await engine.shutDown();
    await expectLater(running.result, throwsA(isA<CancelledException>()));
    await expectLater(
      (await engine.startJob('count', {'beats': 1})).result,
      throwsA(notStarted(engine.handle)),
    );
  });

  test('a preview of an ended engine draws nothing and keeps its texture until '
      'it is disposed', () async {
    final engine = await CraftEngine.start(standInNoun);
    final preview = await PreviewController.create(
      engine,
      pixelSize: const Size(64, 64),
    );
    final shown = await preview.show(standInSource(), seconds: 1);
    await engine.shutDown();
    while (preview.handle.status.value.state != PreviewState.unavailable) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await expectLater(
      preview.show(standInSource(), seconds: 2),
      throwsA(notStarted(engine.handle)),
    );
    await expectLater(
      preview.play(standInSource(), from: 0, framesPerSecond: 30),
      throwsA(notStarted(engine.handle)),
    );
    expect((await preview.currentShown())?.seconds, shown?.seconds);
    expect((await preview.stop())?.seconds, shown?.seconds);
    await preview.setPixelSize(const Size(32, 32));
    await preview.dispose();
    await preview.dispose();
    expect(preview.handle.status.value.state, PreviewState.disposed);
    await expectLater(
      preview.show(standInSource(), seconds: 3),
      throwsA(
        isA<CraftException>().having(
          (error) => error.message,
          'message',
          startsWith('disposed'),
        ),
      ),
    );
  });

  test('engines ended with a job running and a preview playing leave no job '
      'held and no pacer thread', () async {
    const probe = MethodChannel('dart_craft_example/probe');
    final handles = <int>{};
    for (var made = 0; made < 20; made++) {
      final engine = await CraftEngine.start(standInNoun);
      handles.add(engine.handle);
      final preview = await PreviewController.create(
        engine,
        pixelSize: const Size(64, 64),
      );
      await preview.play(standInSource(), from: 0, framesPerSecond: 30);
      final job = await engine.startJob('count', {'beats': 2000, 'ms': 5});
      // Its first report says the job's own call has reached the engine, which a shut down could otherwise overtake.
      await job.progress.first;
      await engine.shutDown();
      await expectLater(job.result, throwsA(isA<CancelledException>()));
      await preview.dispose();
    }
    final clock = Stopwatch()..start();
    while (await probe.invokeMethod<int>('pacerThreads') != 0 &&
        clock.elapsed.inSeconds < 10) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await probe.invokeMethod<int>('pacerThreads'), 0);
    expect([
      for (final job in await CraftBridgeApi().listJobs()) job.handle,
    ], isNot(anyElement(isIn(handles))));
    expect([
      for (final engine in await CraftEngine.running()) engine.handle,
    ], isNot(anyElement(isIn(handles))));
  });

  test('many shut downs made while the first is still ending answer once the '
      'engine has stopped', () async {
    final engine = await CraftEngine.start(standInNoun);
    // The engine's one thread is held for a second after the job's first report, and its end waits behind that.
    final job = await engine.startJob('count', {
      'beats': 1,
      'ms': 0,
      'hold': 1000,
    });
    job.result.ignore();
    await job.progress.first;
    final clock = Stopwatch()..start();
    final answered = <Duration>[];
    await Future.wait([
      for (var made = 0; made < 100; made++)
        engine.shutDown().then((_) => answered.add(clock.elapsed)),
    ]);
    expect(answered, hasLength(100));
    expect(
      answered.reduce((a, b) => a < b ? a : b),
      greaterThan(const Duration(milliseconds: 600)),
    );
    expect(await CraftEngine.running(), isNot(anyElement(engine.handle)));
  });

  test('a handle no engine was started under is not-started for a shut down '
      'and a recovery', () async {
    final api = CraftBridgeApi();
    const never = 987654321;
    for (final call in [
      () => api.shutDown(never),
      () => api.recovery(0, never),
    ]) {
      await expectLater(
        call(),
        throwsA(
          isA<PlatformException>()
              .having((error) => error.code, 'code', 'not-started')
              .having(
                (error) => error.message,
                'message',
                'no engine is running under handle $never',
              ),
        ),
      );
    }
  });

  test('two hundred engines started and ended leave none running, and every '
      'one ended once', () async {
    Future<Map<String, int>?> counts() =>
        enginesChannel.invokeMapMethod<String, int>('standIns');
    final before = (await counts())!;
    final started = [
      for (var made = 0; made < 200; made++)
        await CraftEngine.start(standInNoun),
    ];
    for (final engine in started) {
      await engine.shutDown();
    }
    final handles = {for (final engine in started) engine.handle};
    expect(handles, hasLength(200));
    expect([
      for (final engine in await CraftEngine.running()) engine.handle,
    ], isNot(anyElement(isIn(handles))));
    final after = (await counts())!;
    expect(after['started']! - before['started']!, 200);
    expect(after['ended']! - before['ended']!, 200);
  });
}
