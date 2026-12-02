import 'dart:async';
import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';
// The bridge itself, to make a second one as a restarted Dart would.
// ignore: implementation_imports
import 'package:dart_craft/src/craft_engine.dart';
// The generated API, to read what the native side holds without joining it.
// ignore: implementation_imports
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft_example/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';

import 'stand_in_engine.dart';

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
  /// its stream closes and `result` or `failed` when its answer arrives. It watches the job's own answer and waits
  /// for nothing: a test that needs the answer waits for it with its own words.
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
  Future<void> settle() => spend(
    const Duration(milliseconds: 100),
    'what is on its way from the native side to arrive',
  );

  Future<(CraftEngine, Future<void> Function(CraftEngine))> start() =>
      startStandIn('a stand-in engine start for a job');

  boundedTest('a job reports its progress in order and ends with the engine\'s '
      'reply', () async {
    final (engine, shutDown) = await start();
    // The test opens each report and waits for it before the next, so no report is overtaken and the job stays
    // open while its last report is on its way.
    final job = await answered(
      engine.startJob('count', {'beats': 5, 'latch': 'progress'}),
      'the job of five beats',
    );
    final reports = <Progress>[];
    job.progress.listen(reports.add);
    for (var beat = 1; beat <= 5; beat++) {
      final arrived = answered(
        job.progress.firstWhere((report) => report.done == beat),
        'the report of the beat that was to be told',
      );
      await Future.wait(<Future<Object?>>[
        arrived,
        answered(
          engine.request('openLatch', {'name': 'progress', 'to': beat}),
          'the latch opened to beat $beat',
        ),
      ]);
    }
    await answered(
      engine.request('openLatch', {'name': 'progress', 'to': 6}),
      'the latch opened past the last beat',
    );
    expect(await answered(job.result, 'the job, at its own end'), {
      'counted': 5,
    });
    expect(reports, hasLength(5));
    expect(reports.first, const Progress(done: 1, total: 5));
    expect(reports.last, const Progress(done: 5, total: 5, secondsLeft: 0));
    expect([for (final report in reports) report.done], [1, 2, 3, 4, 5]);
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  boundedTest('a job that fails ends as the engine\'s refusal, after its '
      'progress', () async {
    final (engine, shutDown) = await start();
    final job = await answered(
      engine.startJob('count', {
        'beats': 2,
        'latch': 'refused',
        'fail': {'kind': 'io', 'detail': 'the disk is full'},
      }),
      'the started job',
    );
    final said = heard(job);
    for (var beat = 1; beat <= 2; beat++) {
      final arrived = answered(
        job.progress.firstWhere((report) => report.done == beat),
        'the report of the beat that was to be told',
      );
      await Future.wait(<Future<Object?>>[
        arrived,
        answered(
          engine.request('openLatch', {'name': 'refused', 'to': beat}),
          'the latch opened to beat $beat',
        ),
      ]);
    }
    await answered(
      engine.request('openLatch', {'name': 'refused', 'to': 3}),
      'the latch opened past the last beat',
    );
    await expectLater(
      answered(job.result, 'the job, at its own end'),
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
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  boundedTest(
    'a cancelled job stops in the engine and ends as cancelled',
    () async {
      final (engine, shutDown) = await start();
      final job = await answered(
        engine.startJob('count', {'beats': 2000, 'latch': 'stop'}),
        'the started job',
      );
      final said = heard(job);
      final onFirst = answered(job.progress.first, 'the first progress report');
      await Future.wait(<Future<Object?>>[
        onFirst,
        answered(
          engine.request('openLatch', {'name': 'stop', 'to': 1}),
          'the latch opening',
        ),
      ]);
      // The engine waits at the next gate: the cancel wakes it there, as the next beat would have.
      await answered(job.cancel(), 'the cancel');
      await expectLater(
        answered(job.result, 'the job at its own end'),
        throwsA(isA<CancelledException>()),
      );
      await settle();
      expect(said.last, 'failed');
      expect(said[said.length - 2], 'closed');
      // The engine is free again: the job no longer holds its thread.
      expect(
        await answered(
          engine.request('echo', {'after': 'cancel'}),
          'the echo after the cancel',
        ),
        {'after': 'cancel'},
      );
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest('a job cancelled before its first report ends cleanly, having '
      'reported nothing', () async {
    final (engine, shutDown) = await start();
    final job = await answered(
      engine.startJob('count', {'beats': 5, 'latch': 'early'}),
      'the started job',
    );
    final said = heard(job);
    // The engine waits at the first gate: the cancel finds the job before any report and wakes it there.
    await answered(job.cancel(), 'the cancel');
    await expectLater(
      answered(job.result, 'the job at its own end'),
      throwsA(isA<CancelledException>()),
    );
    await settle();
    expect(said, ['closed', 'failed']);
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  boundedTest('a job cancelled after its last report ends cleanly', () async {
    final (engine, shutDown) = await start();
    final job = await answered(
      engine.startJob('count', {'beats': 2, 'latch': 'lastreport'}),
      'the started job',
    );
    final said = heard(job);
    for (var beat = 1; beat <= 2; beat++) {
      final arrived = answered(
        job.progress.firstWhere((report) => report.done == beat),
        'the report of the beat that was to be told',
      );
      await Future.wait(<Future<Object?>>[
        arrived,
        answered(
          engine.request('openLatch', {'name': 'lastreport', 'to': beat}),
          'the latch opening',
        ),
      ]);
    }
    // The engine waits once more before its answer: the cancel comes to a job that has reported everything and
    // has not answered yet.
    await answered(job.cancel(), 'the cancel');
    // The work ran to its end and the call answered it; the cancel reached the call as it ended, so the finished
    // answer is thrown away and the job ends as cancelled, the same on both platforms. The words that carry the
    // kind are each platform's own, so only the kind is held here.
    await expectLater(
      answered(job.result, 'the job at its own end'),
      throwsA(isA<CancelledException>()),
    );
    await settle();
    expect(said, [1, 2, 'closed', 'failed']);
    // Cancelling again, now that it has ended, changes nothing.
    await answered(job.cancel(), 'the second cancel');
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  boundedTest(
    'a job cancelled after its last report, whose engine then fails it, '
    'ends with the engine\'s failure',
    () async {
      final (engine, shutDown) = await start();
      final job = await answered(
        engine.startJob('count', {
          'beats': 2,
          'latch': 'lastrefusal',
          'fail': {'kind': 'io', 'detail': 'the disk is full'},
        }),
        'the started job',
      );
      final said = heard(job);
      for (var beat = 1; beat <= 2; beat++) {
        final arrived = answered(
          job.progress.firstWhere((report) => report.done == beat),
          'the report of the beat that was to be told',
        );
        await Future.wait(<Future<Object?>>[
          arrived,
          answered(
            engine.request('openLatch', {'name': 'lastrefusal', 'to': beat}),
            'the latch opening',
          ),
        ]);
      }
      // The engine waits once more before its answer: the cancel comes to a job that has reported everything, and
      // the refusal it waits with stands.
      await answered(job.cancel(), 'the cancel');
      // The cancel reached the job while it ran, and the engine failed it all the same. A failure is no answer for
      // a cancel to take the place of: what the engine failed the job with stands, on both platforms.
      await expectLater(
        answered(job.result, 'the job the engine was to fail, at its own end'),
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
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'a hundred reports and the reply at once: none reaches the app after '
    'the result, and every one it gets is in order',
    () async {
      final (engine, shutDown) = await start();
      var reports = 0;
      for (var run = 0; run < 20; run++) {
        final job = await answered(
          engine.startJob('count', {'beats': 100}),
          'the started job',
        );
        final said = heard(job);
        expect(await answered(job.result, 'the job, at its own end'), {
          'counted': 100,
        });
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
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest('two jobs on two engines report each to its own', () async {
    final (first, shutFirst) = await start();
    final (second, shutSecond) = await start();
    final one = await answered(
      first.startJob('count', {'beats': 4, 'latch': 'one'}),
      'the job on the first engine',
    );
    final two = await answered(
      second.startJob('count', {'beats': 3, 'latch': 'two'}),
      'the job on the second engine',
    );
    expect(one.id, isNot(two.id));
    final ofOne = heard(one);
    final ofTwo = heard(two);
    // Each job waits at its own gate: every report of either arrives before the test opens the next.
    for (var beat = 1; beat <= 3; beat++) {
      // Both reports are listened for before either gate opens, and the gates open in turn.
      await Future.wait(<Future<Object?>>[
        answered(
          one.progress.firstWhere((report) => report.done == beat),
          'the first job\'s report of the beat',
        ),
        answered(
          two.progress.firstWhere((report) => report.done == beat),
          'the second job\'s report of the beat',
        ),
        answered(
          first.request('openLatch', {'name': 'one', 'to': beat}),
          'the first job\'s latch opening',
        ).then(
          (_) => answered(
            second.request('openLatch', {'name': 'two', 'to': beat}),
            'the second job\'s latch opening',
          ),
        ),
      ]);
    }
    final onFour = answered(
      one.progress.firstWhere((report) => report.done == 4),
      'the first job\'s report of its fourth beat',
    );
    await Future.wait(<Future<Object?>>[
      onFour,
      answered(
        first.request('openLatch', {'name': 'one', 'to': 4}),
        'the latch opening',
      ),
    ]);
    await Future.wait([
      answered(
        first.request('openLatch', {'name': 'one', 'to': 5}),
        'the opening of the first job\'s last latch',
      ),
      answered(
        second.request('openLatch', {'name': 'two', 'to': 4}),
        'the opening of the second job\'s last latch',
      ),
    ]);
    await Future.wait([
      answered(one.result, 'the first job, at its own end'),
      answered(two.result, 'the second job, at its own end'),
    ]);
    await settle();
    expect(ofOne, [1, 2, 3, 4, 'closed', 'result']);
    expect(ofTwo, [1, 2, 3, 'closed', 'result']);
    await answered(shutFirst(first), 'the first engine\'s shut down');
    await answered(shutSecond(second), 'the second engine\'s shut down');
  }, timeout: testLimit);

  boundedTest('after a restart of Dart the running job is found again, and its '
      'result arrives', () async {
    final (engine, shutDown) = await start();
    final started = await answered(
      engine.startJob('count', {'beats': 12, 'latch': 'restart'}),
      'the started job',
    );
    final onFirst = answered(
      started.progress.first,
      'the first progress report',
    );
    await Future.wait(<Future<Object?>>[
      onFirst,
      answered(
        engine.request('openLatch', {'name': 'restart', 'to': 1}),
        'the latch opened to beat 1',
      ),
    ]);
    // A hot restart drops every Dart object and keeps the native side: a second bridge is what the new Dart has,
    // and its listening takes the event channel over, as the new isolate's would.
    final restarted = CraftBridge();
    final again = (await answered(
      restarted.runningEngines(noun: standInNoun),
      'the running engines after the restart',
    )).singleWhere((found) => found.handle == engine.handle);
    final found = (await answered(again.jobs(), 'the jobs')).single;
    expect(found.id, started.id);
    expect(found.method, 'count');
    final said = heard(found);
    // The new Dart opens the gate one step at a time too: every report after the restart reaches it before the next.
    for (var beat = 2; beat <= 12; beat++) {
      final arrived = answered(
        found.progress.firstWhere((report) => report.done == beat),
        'the report of the beat that was to be told',
      );
      await Future.wait(<Future<Object?>>[
        arrived,
        answered(
          again.request('openLatch', {'name': 'restart', 'to': beat}),
          'the latch opened to beat $beat, after the restart',
        ),
      ]);
    }
    await answered(
      again.request('openLatch', {'name': 'restart', 'to': 13}),
      'the latch opened past the last beat',
    );
    expect(await answered(found.result, 'the found job at its own end'), {
      'counted': 12,
    });
    await settle();
    expect(said.sublist(said.length - 2), ['closed', 'result']);
    final dones = said.sublist(0, said.length - 2).cast<int>();
    expect(dones, isNotEmpty);
    expect(dones, [...dones]..sort());
    expect(dones.last, 12);
    expect(await answered(again.jobs(), 'the jobs'), isEmpty);
    await answered(shutDown(again), 'the shut down');
  }, timeout: testLimit);

  boundedTest(
    'a job that ended with no Dart to hear its answer is found after a '
    'restart, with its result',
    () async {
      final gone = CraftBridge(
        binaryMessenger: _NeverTells(
          ServicesBinding.instance.defaultBinaryMessenger,
        ),
      );
      final shutDown = endsOnce((CraftEngine late) => late.shutDown());
      final engine = await made(
        gone.startEngine(standInNoun),
        'a stand-in engine start on the Dart that cannot hear answers',
        end: shutDown,
      );

      final started = await answered(
        engine.startJob('count', {'beats': 2, 'latch': 'quiet'}),
        'the started job',
      );
      // The test opens every gate at once: the job runs to its end, and the answer waits there for a Dart that
      // cannot hear it.
      await answered(
        engine.request('openLatch', {'name': 'quiet', 'to': 3}),
        'the latch opening',
      );
      expect(
        await answered(started.result, 'the started job, at its own end'),
        {'counted': 2},
      );
      await settle();
      Future<List<CraftJob>> jobsOfARestartedDart() async => answered(
        (await answered(
          CraftBridge().runningEngines(),
          'the running engines',
        )).singleWhere((found) => found.handle == engine.handle).jobs(),
        'the jobs of the restarted Dart',
      );
      final found = (await jobsOfARestartedDart()).single;
      expect(found.id, started.id);
      expect(found.method, 'count');
      final said = heard(found);
      expect(await answered(found.result, 'the found job at its own end'), {
        'counted': 2,
      });
      await settle();
      expect(said, ['closed', 'result']);
      // That Dart tells the native side it heard the answer as the answer reaches it, and nothing answers the telling: the
      // test asks the native side until it has let the job go, and a side that never does fails the test by its limit.
      while ((await answered(
        CraftBridgeApi().listJobs(),
        'the jobs the native side still holds for the unheard answer',
      )).any((held) => held.job == started.id)) {}
      expect(await jobsOfARestartedDart(), isEmpty);
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'a job found after a restart is cancelled as any job is',
    () async {
      final shutDown = endsOnce((CraftEngine late) => late.shutDown());
      final engine = await made(
        CraftBridge().startEngine(standInNoun),
        'a stand-in engine start to be found again after a restart',
        end: shutDown,
      );
      final started = await answered(
        engine.startJob('count', {'beats': 2000, 'latch': 'latefound'}),
        'the started job',
      );
      final onFirst = answered(
        started.progress.first,
        'the first progress report',
      );
      await Future.wait(<Future<Object?>>[
        onFirst,
        answered(
          engine.request('openLatch', {'name': 'latefound', 'to': 1}),
          'the latch opening',
        ),
      ]);
      final restarted = CraftBridge();
      final again = (await answered(
        restarted.runningEngines(),
        'the running engines',
      )).singleWhere((found) => found.handle == engine.handle);
      final found = (await answered(again.jobs(), 'the jobs')).single;
      // The engine waits at the next gate: the cancel found there ends the job as any other cancel does.
      await answered(found.cancel(), 'the cancel');
      await expectLater(
        answered(found.result, 'the found at its own end'),
        throwsA(isA<CancelledException>()),
      );
      await answered(shutDown(again), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest('a job on an engine that has been shut down fails its result as '
      'not-started', () async {
    final (engine, shutDown) = await start();
    await answered(shutDown(engine), 'the shut down');
    final job = await answered(
      engine.startJob('count', {'beats': 1}),
      'the job asked of the ended engine',
    );
    await expectLater(
      answered(job.result, 'the job, at its own end'),
      throwsA(
        isA<InternalErrorException>().having(
          (error) => error.message,
          'message',
          'not-started: no engine is running under handle ${engine.handle}',
        ),
      ),
    );
  }, timeout: testLimit);
}
