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
import 'package:integration_waits/waits.dart';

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

  boundedTest(
    'a second shut down succeeds, and recovery after the first answers as '
    'before',
    () async {
      final engine = await answered(
        CraftEngine.start(standInNoun),
        'a stand-in engine start to end twice over',
      );
      final before = await answered(
        engine.recovery(),
        'the recovery before the end',
      );
      await answered(engine.shutDown(), 'the first shut down');
      await answered(engine.shutDown(), 'the second shut down');
      await answered(engine.shutDown(), 'the third shut down');
      final after = await answered(
        engine.recovery(),
        'the recovery after the ends',
      );
      expect(after.removed, before.removed);
      expect(after.untouched, before.untouched);
      expect(after.refused, before.refused);
      expect(after.failed, before.failed);
      expect(after.journal, ['journal']);
      expect(
        await answered(
          CraftEngine.running(),
          'the engines running after the twice-over ends',
        ),
        isNot(anyElement(engine.handle)),
      );
    },
    timeout: testLimit,
  );

  boundedTest('every other call of an ended engine is not-started', () async {
    final engine = await answered(
      CraftEngine.start(standInNoun),
      'a stand-in engine start to end before poking it',
    );
    await answered(engine.shutDown(), 'the end of the engine before the pokes');
    await expectLater(
      answered(engine.request('echo', {}), 'an echo to the ended engine'),
      throwsA(notStarted(engine.handle)),
    );
    await expectLater(
      answered(engine.mcp('line'), 'a line to the ended engine'),
      throwsA(notStarted(engine.handle)),
    );
    await expectLater(
      answered(
        engine.frameBytes({'width': 4, 'height': 4}),
        'a frame of the ended engine',
      ),
      throwsA(notStarted(engine.handle)),
    );
    final pokedJob = await answered(
      engine.startJob('count', {'beats': 1}),
      'a job asked of the ended engine',
    );
    await expectLater(
      answered(
        pokedJob.result,
        'the job asked of the ended engine, at its end',
      ),
      throwsA(notStarted(engine.handle)),
    );
    await expectLater(
      answered(
        PreviewController.create(engine, pixelSize: const Size(10, 10)),
        'a preview of the ended engine',
      ),
      throwsA(notStarted(engine.handle)),
    );
  }, timeout: testLimit);

  boundedTest(
    'a job running at the end fails as cancelled, and one started after '
    'it as not-started',
    () async {
      final engine = await answered(
        CraftEngine.start(standInNoun),
        'a stand-in engine start to end while a job runs',
      );
      final running = await answered(
        engine.startJob('count', {'beats': 2000, 'ms': 5}),
        'a job of two thousand beats, to outlive its engine',
      );
      await answered(running.progress.first, 'the long job\'s first report');
      await answered(
        engine.shutDown(),
        'the end of the engine with its job still running',
      );
      await expectLater(
        answered(running.result, 'the job running at the end, at its own end'),
        throwsA(isA<CancelledException>()),
      );
      final startedAfterEnd = await answered(
        engine.startJob('count', {'beats': 1}),
        'a job asked after the engine ended',
      );
      await expectLater(
        answered(
          startedAfterEnd.result,
          'the job asked after the end, at its own end',
        ),
        throwsA(notStarted(engine.handle)),
      );
    },
    timeout: testLimit,
  );

  boundedTest(
    'a preview of an ended engine draws nothing and keeps its texture until '
    'it is disposed',
    () async {
      final engine = await answered(
        CraftEngine.start(standInNoun),
        'a stand-in engine start to end under a preview',
      );
      final preview = await answered(
        PreviewController.create(engine, pixelSize: const Size(64, 64)),
        'a preview of 64 by 64 pixels under that engine',
      );
      final shown = await answered(
        preview.show(standInSource(), seconds: 1),
        'the preview\'s frame of one second, drawn before the end',
      );
      await answered(
        engine.shutDown(),
        'the end of the engine that holds the preview',
      );
      await waitUntil(
        () => preview.handle.status.value.state == PreviewState.unavailable,
        'the preview saying unavailable once its engine ended',
        standsAt: () => preview.handle.status.value,
        every: const Duration(milliseconds: 10),
      );
      await expectLater(
        answered(
          preview.show(standInSource(), seconds: 2),
          'a show on the preview of the ended engine',
        ),
        throwsA(notStarted(engine.handle)),
      );
      await expectLater(
        answered(
          preview.play(standInSource(), from: 0, framesPerSecond: 30),
          'a play on the preview of the ended engine',
        ),
        throwsA(notStarted(engine.handle)),
      );
      expect(
        (await answered(
          preview.currentShown(),
          'the shown frame the ended preview still holds',
        ))?.seconds,
        shown?.seconds,
      );
      expect(
        (await answered(
          preview.stop(),
          'the stop of the ended preview, answering the held frame',
        ))?.seconds,
        shown?.seconds,
      );
      await answered(
        preview.setPixelSize(const Size(32, 32)),
        'a size asked of the ended preview',
      );
      await answered(
        preview.dispose(),
        'the first end of the ended engine\'s preview',
      );
      await answered(preview.dispose(), 'the second end of that preview');
      expect(preview.handle.status.value.state, PreviewState.disposed);
      await expectLater(
        answered(
          preview.show(standInSource(), seconds: 3),
          'a show on the ended preview',
        ),
        throwsA(
          isA<CraftException>().having(
            (error) => error.message,
            'message',
            startsWith('disposed'),
          ),
        ),
      );
    },
    timeout: testLimit,
  );

  boundedTest(
    'engines ended with a job running and a preview playing leave no job '
    'held and no pacer thread',
    () async {
      const probe = MethodChannel('dart_craft_example/probe');
      final handles = <int>{};
      for (var made = 0; made < 20; made++) {
        final engine = await answered(
          CraftEngine.start(standInNoun),
          'stand-in engine start number $made of the twenty',
        );
        handles.add(engine.handle);
        final preview = await answered(
          PreviewController.create(engine, pixelSize: const Size(64, 64)),
          'the preview of engine number $made, to play as it ends',
        );
        await answered(
          preview.play(standInSource(), from: 0, framesPerSecond: 30),
          'the play of engine number $made, to outlive it',
        );
        final job = await answered(
          engine.startJob('count', {'beats': 2000, 'ms': 5}),
          'the job of engine number $made, to outlive it',
        );
        // Its first report says the job's own call has reached the engine, which a shut down could otherwise overtake.
        await answered(
          job.progress.first,
          'the first report of job number $made',
        );
        await answered(
          engine.shutDown(),
          'the end of engine number $made with its play and job live',
        );
        await expectLater(
          answered(job.result, 'the job of the ended engine, at its own end'),
          throwsA(isA<CancelledException>()),
        );
        await answered(
          preview.dispose(),
          'the end of the preview of engine number $made',
        );
      }
      await waitUntil(
        () async =>
            await answered(
              probe.invokeMethod<int>('pacerThreads'),
              'the count of pacer threads still live',
            ) ==
            0,
        'every ended engine\'s pacer thread to stand down',
        within: const Duration(seconds: 10),
        every: const Duration(milliseconds: 20),
      );
      expect(
        await answered(
          probe.invokeMethod<int>('pacerThreads'),
          'the count of pacer threads at the ten-second mark',
        ),
        0,
      );
      expect([
        for (final job in await answered(
          CraftBridgeApi().listJobs(),
          'the jobs still listed after the twenty ends',
        ))
          job.handle,
      ], isNot(anyElement(isIn(handles))));
      expect([
        for (final engine in await answered(
          CraftEngine.running(),
          'the engines still running after the twenty ends',
        ))
          engine.handle,
      ], isNot(anyElement(isIn(handles))));
    },
    // Twenty engines each started, played and ended take more wall than a suite's test
    // limit, so this test names a longer one of its own; every wait inside still keeps
    // its patience' share of this longer time, and no single wait grows with it.
    timeout: const Timeout(Duration(minutes: 5)),
  );

  boundedTest(
    'many shut downs made while the first is still ending answer once the '
    'engine has stopped',
    () async {
      final engine = await answered(
        CraftEngine.start(standInNoun),
        'a stand-in engine start to shut down a hundred ways',
      );
      // The engine's one thread is held for a second after the job's first report, and its end waits behind that.
      final job = await answered(
        engine.startJob('count', {'beats': 1, 'ms': 0, 'hold': 1000}),
        'a job that holds the engine\'s thread for a second',
      );
      job.result.ignore();
      await answered(job.progress.first, 'the holding job\'s first report');
      final clock = Stopwatch()..start();
      final endedAt = <Duration>[];
      await Future.wait([
        for (var made = 0; made < 100; made++)
          answered(
            engine.shutDown(),
            'shut down number $made of the hundred made mid-end',
          ).then((_) => endedAt.add(clock.elapsed)),
      ]);
      expect(endedAt, hasLength(100));
      expect(
        endedAt.reduce((a, b) => a < b ? a : b),
        greaterThan(const Duration(milliseconds: 600)),
      );
      expect(
        await answered(
          CraftEngine.running(),
          'the engines running after the hundred ends',
        ),
        isNot(anyElement(engine.handle)),
      );
    },
    timeout: testLimit,
  );

  boundedTest(
    'a handle no engine was started under is not-started for a shut down '
    'and a recovery',
    () async {
      final api = CraftBridgeApi();
      const never = 987654321;
      for (final call in [
        () => answered(
          api.shutDown(never),
          'a shut down of a handle never started',
        ),
        () => answered(
          api.recovery(0, never),
          'a recovery of a handle never started',
        ),
      ]) {
        await expectLater(
          answered(call(), 'the refused call, at its refusal'),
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
    },
    timeout: testLimit,
  );

  boundedTest(
    'two hundred engines started and ended leave none running, and every '
    'one ended once',
    () async {
      Future<Map<String, int>?> counts(String what) => answered(
        enginesChannel.invokeMapMethod<String, int>('standIns'),
        what,
      );
      final before = (await counts(
        'the stand-in counts of starts and ends before the two hundred',
      ))!;
      final started = [
        for (var made = 0; made < 200; made++)
          await answered(
            CraftEngine.start(standInNoun),
            'start number $made of the two hundred',
          ),
      ];
      for (final engine in started) {
        await answered(engine.shutDown(), 'one of the two hundred engine ends');
      }
      final handles = {for (final engine in started) engine.handle};
      expect(handles, hasLength(200));
      expect([
        for (final engine in await answered(
          CraftEngine.running(),
          'the engines running after the two hundred ends',
        ))
          engine.handle,
      ], isNot(anyElement(isIn(handles))));
      final after = (await counts(
        'the stand-in counts of starts and ends after the two hundred',
      ))!;
      expect(after['started']! - before['started']!, 200);
      expect(after['ended']! - before['ended']!, 200);
    },
    // Two hundred engines started and ended take more wall than a suite's test limit,
    // so this test names a longer one of its own; every wait inside still keeps its
    // patience' share of this longer time, and no single wait grows with it.
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
