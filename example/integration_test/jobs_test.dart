import 'dart:async';
import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';
// The bridge itself, to make a second one as a restarted Dart would.
// ignore: implementation_imports
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft_example/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// A messenger whose Dart never gets to say that it heard a job's answer, as a Dart that restarts in that moment
/// does not: everything else crosses as it does in an app.
final class _NeverTells implements BinaryMessenger {
  _NeverTells(this.inner);

  final BinaryMessenger inner;

  @override
  Future<ByteData?> send(String channel, ByteData? message) async =>
      channel == 'dev.flutter.pigeon.dart_craft.CraftBridgeApi.forgetJob'
      ? null
      : inner.send(channel, message);

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      inner.setMessageHandler(channel, handler);

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    ui.PlatformMessageResponseCallback? callback,
  ) async {
    // What the messenger's own method has given way to.
    ui.channelBuffers.push(channel, data, callback ?? (_) {});
  }
}

/// The job a long call is, on a device, against the stand-in engine: every call here crosses the real channel, and
/// every report comes over the real event channel from the real main thread.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// Everything [job] says and how it ends, in the order the app hears it: each report's `done`, then `closed` when
  /// its stream closes and `result` or `failed` when its answer arrives.
  List<Object> heard(CraftJob job) {
    final said = <Object>[];
    job.progress.listen(
      (progress) => said.add(progress.done),
      onDone: () => said.add('closed'),
    );
    unawaited(
      job.result.then(
        (_) => said.add('result'),
        onError: (Object _) => said.add('failed'),
      ),
    );
    return said;
  }

  /// Lets what is already on its way from the native side arrive.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  test('a job reports its progress in order and ends with the engine\'s '
      'reply', () async {
    final engine = await CraftEngine.start(standInNoun);
    // The job holds a moment after its last report: a reply overtakes a report sent just before it.
    final job = await engine.startJob('count', {
      'beats': 5,
      'ms': 40,
      'hold': 200,
    });
    final reports = <Progress>[];
    job.progress.listen(reports.add);
    expect(await job.result, {'counted': 5});
    expect(reports, hasLength(5));
    expect(reports.first, const Progress(done: 1, total: 5));
    expect(reports.last, const Progress(done: 5, total: 5, secondsLeft: 0));
    expect([for (final report in reports) report.done], [1, 2, 3, 4, 5]);
    await engine.shutDown();
  });

  test('a job that fails ends as the engine\'s refusal, after its '
      'progress', () async {
    final engine = await CraftEngine.start(standInNoun);
    final job = await engine.startJob('count', {
      'beats': 2,
      'ms': 40,
      'hold': 200,
      'fail': {'kind': 'io', 'detail': 'the disk is full'},
    });
    final said = heard(job);
    await expectLater(
      job.result,
      throwsA(
        isA<IoException>().having(
          (error) => error.message,
          'message',
          contains('the disk is full'),
        ),
      ),
    );
    await settle();
    expect(said, [1, 2, 'closed', 'failed']);
    await engine.shutDown();
  });

  test('a cancelled job stops in the engine and ends as cancelled', () async {
    final engine = await CraftEngine.start(standInNoun);
    final job = await engine.startJob('count', {'beats': 2000, 'ms': 10});
    final said = heard(job);
    await job.progress.first;
    await job.cancel();
    await expectLater(job.result, throwsA(isA<CancelledException>()));
    await settle();
    expect(said.last, 'failed');
    expect(said[said.length - 2], 'closed');
    expect(said.length, lessThan(1000));
    // The engine is free again: the job no longer holds its thread.
    expect(await engine.request('echo', {'after': 'cancel'}), {
      'after': 'cancel',
    });
    await engine.shutDown();
  });

  test('a job cancelled before its first report ends cleanly, having '
      'reported nothing', () async {
    final engine = await CraftEngine.start(standInNoun);
    final job = await engine.startJob('count', {'beats': 5, 'ms': 300});
    final said = heard(job);
    await job.cancel();
    await expectLater(job.result, throwsA(isA<CancelledException>()));
    await settle();
    expect(said, ['closed', 'failed']);
    await engine.shutDown();
  });

  test('a job cancelled after its last report ends cleanly', () async {
    final engine = await CraftEngine.start(standInNoun);
    final job = await engine.startJob('count', {
      'beats': 2,
      'ms': 20,
      'hold': 400,
    });
    final said = heard(job);
    await job.progress.firstWhere((progress) => progress.done == 2);
    await job.cancel();
    // The engine reads a cancel at a report, so the work ran to its end and the engine answered it. The cancel
    // reached the job before it had ended, so it ends as cancelled all the same, on both platforms.
    await expectLater(
      job.result,
      throwsA(
        isA<CancelledException>().having(
          (error) => error.message,
          'message',
          'the call was cancelled',
        ),
      ),
    );
    await settle();
    expect(said, [1, 2, 'closed', 'failed']);
    // Cancelling again, now that it has ended, changes nothing.
    await job.cancel();
    await engine.shutDown();
  });

  test('a job cancelled after its last report, whose engine then fails it, '
      'ends with the engine\'s failure', () async {
    final engine = await CraftEngine.start(standInNoun);
    final job = await engine.startJob('count', {
      'beats': 2,
      'ms': 20,
      'hold': 400,
      'fail': {'kind': 'io', 'detail': 'the disk is full'},
    });
    final said = heard(job);
    await job.progress.firstWhere((progress) => progress.done == 2);
    await job.cancel();
    // The cancel reached the job while it ran, and the engine failed it all the same. A failure is no answer for
    // a cancel to take the place of: what the engine failed the job with stands, on both platforms.
    await expectLater(
      job.result,
      throwsA(
        isA<IoException>().having(
          (error) => error.message,
          'message',
          contains('the disk is full'),
        ),
      ),
    );
    await settle();
    expect(said, [1, 2, 'closed', 'failed']);
    await engine.shutDown();
  });

  test('a hundred reports and the reply at once: none reaches the app after '
      'the result, and every one it gets is in order', () async {
    final engine = await CraftEngine.start(standInNoun);
    var reports = 0;
    for (var run = 0; run < 20; run++) {
      final job = await engine.startJob('count', {'beats': 100});
      final said = heard(job);
      expect(await job.result, {'counted': 100});
      await settle();
      expect(said.sublist(said.length - 2), [
        'closed',
        'result',
      ], reason: '$said');
      final dones = said.sublist(0, said.length - 2).cast<int>();
      expect(dones, [...dones]..sort(), reason: '$said');
      expect(dones.toSet(), hasLength(dones.length), reason: '$said');
      reports += dones.length;
    }
    // How many of the two thousand reports reached the app before a result: the rest were overtaken by it.
    // ignore: avoid_print
    print('reports heard before their result: $reports of 2000');
    await engine.shutDown();
  });

  test('two jobs on two engines report each to its own', () async {
    final first = await CraftEngine.start(standInNoun);
    final second = await CraftEngine.start(standInNoun);
    final one = await first.startJob('count', {
      'beats': 4,
      'ms': 30,
      'hold': 200,
    });
    final two = await second.startJob('count', {
      'beats': 3,
      'ms': 30,
      'hold': 200,
    });
    expect(one.id, isNot(two.id));
    final ofOne = heard(one);
    final ofTwo = heard(two);
    await Future.wait([one.result, two.result]);
    await settle();
    expect(ofOne, [1, 2, 3, 4, 'closed', 'result']);
    expect(ofTwo, [1, 2, 3, 'closed', 'result']);
    await first.shutDown();
    await second.shutDown();
  });

  test('after a restart of Dart the running job is found again, and its '
      'result arrives', () async {
    final engine = await CraftEngine.start(standInNoun);
    final started = await engine.startJob('count', {
      'beats': 12,
      'ms': 100,
      'hold': 200,
    });
    await started.progress.first;
    // A hot restart drops every Dart object and keeps the native side: a second bridge is what the new Dart has,
    // and its listening takes the event channel over, as the new isolate's would.
    final restarted = CraftBridge();
    final again = (await restarted.runningEngines(noun: standInNoun))
        .singleWhere((found) => found.handle == engine.handle);
    final found = (await again.jobs()).single;
    expect(found.id, started.id);
    expect(found.method, 'count');
    final said = heard(found);
    expect(await found.result, {'counted': 12});
    await settle();
    expect(said.sublist(said.length - 2), ['closed', 'result']);
    final dones = said.sublist(0, said.length - 2).cast<int>();
    expect(dones, isNotEmpty);
    expect(dones, [...dones]..sort());
    expect(dones.last, 12);
    expect(await again.jobs(), isEmpty);
    await again.shutDown();
  });

  test('a job that ended with no Dart to hear its answer is found after a '
      'restart, with its result', () async {
    final gone = CraftBridge(
      binaryMessenger: _NeverTells(
        ServicesBinding.instance.defaultBinaryMessenger,
      ),
    );
    final engine = await gone.startEngine(standInNoun);
    final started = await engine.startJob('count', {'beats': 2, 'ms': 20});
    expect(await started.result, {'counted': 2});
    await settle();
    Future<List<CraftJob>> jobsOfARestartedDart() async =>
        (await CraftBridge().runningEngines())
            .singleWhere((found) => found.handle == engine.handle)
            .jobs();
    final found = (await jobsOfARestartedDart()).single;
    expect(found.id, started.id);
    expect(found.method, 'count');
    final said = heard(found);
    expect(await found.result, {'counted': 2});
    await settle();
    expect(said, ['closed', 'result']);
    // That Dart said it heard the answer, so the native side has let the job go.
    expect(await jobsOfARestartedDart(), isEmpty);
    await engine.shutDown();
  });

  test('a job found after a restart is cancelled as any job is', () async {
    final engine = await CraftBridge().startEngine(standInNoun);
    final started = await engine.startJob('count', {'beats': 2000, 'ms': 10});
    await started.progress.first;
    final restarted = CraftBridge();
    final again = (await restarted.runningEngines()).singleWhere(
      (found) => found.handle == engine.handle,
    );
    final found = (await again.jobs()).single;
    await found.cancel();
    await expectLater(found.result, throwsA(isA<CancelledException>()));
    await again.shutDown();
  });

  test('a job on an engine that has been shut down fails its result as '
      'not-started', () async {
    final engine = await CraftEngine.start(standInNoun);
    await engine.shutDown();
    final job = await engine.startJob('count', {'beats': 1});
    await expectLater(
      job.result,
      throwsA(
        isA<InternalErrorException>().having(
          (error) => error.message,
          'message',
          'not-started: no engine is running under handle ${engine.handle}',
        ),
      ),
    );
  });
}
