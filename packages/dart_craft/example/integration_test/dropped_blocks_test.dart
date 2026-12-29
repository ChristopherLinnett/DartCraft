import 'dart:isolate';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/counted_frames.dart';
import 'package:dart_craft_example/main.dart';
import 'package:dart_craft_example/second_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';

import 'stand_in_engine.dart';

/// What the native side sent a Dart that ended, on a device: what its Dart did not take comes back, and no block it
/// took does. Each round counts what was sent, what its Dart took and what came back, and the three add up whatever the
/// moment the Dart ended at. A process counts frees and cannot say which block each was of: `BlockDeliveryTest` on
/// Android and `BlockDeliveryTests` on iOS hold each block by its address. A block given back twice, or under a Dart
/// that reads it, ends the process, and one that is not given back stays in the allocator's count. A hot restart, which
/// no test can make, is `tool/hot_restart.dart`'s.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// Long enough for an isolate that was told to end to have ended, and for what is freed late to have been.
  const settle = Duration(milliseconds: 500);

  Future<int> heap() async => (await answered<int?>(
    enginesChannel.invokeMethod<int>('nativeHeap'),
    'the bytes the native side holds',
  ))!;

  Future<int> frees() async => (await answered<int?>(
    enginesChannel.invokeMethod<int>('nativeFrees'),
    'the count of blocks the native side has freed',
  ))!;

  Future<Map<String, int>> standIns() async =>
      (await answered<Map<String, int>?>(
        enginesChannel.invokeMapMethod<String, int>('standIns'),
        'the counts of stand-in engines and of their answers',
      ))!;

  Future<(CraftEngine, Future<void> Function(CraftEngine))> start() =>
      startStandIn('a stand-in engine start beside the native free counts');

  /// How many blocks the native side has given back since its count of frees stood at [before], once [expected] are
  /// and a while after. The count is read before what gives the blocks back begins, and that work waits with words of
  /// its own, each wait bounded by itself: no bound here covers more than one of them.
  Future<int> freedSince(int before, int expected) async {
    await waitUntil(
      () async => await frees() - before >= expected,
      'the freed blocks to reach $expected',
      within: const Duration(seconds: 20),
      every: const Duration(milliseconds: 10),
    );
    await spend(settle, 'the last freed block to show in the count');
    return await frees() - before;
  }

  boundedTest(
    'a Flutter engine that ends gives back every block its Dart did not '
    'take, each once, again and again',
    () async {
      await spend(
        settle,
        'the heap to stand still before the rounds are weighed',
      );
      final before = await heap();
      const rounds = 3;
      for (var round = 0; round < rounds; round++) {
        final beforeSpawn = await frees();
        await answered(
          enginesChannel.invokeMapMethod<String, Object?>('spawn'),
          'the spawned engine',
        );
        expect(
          await frees() - beforeSpawn,
          0,
          reason: 'round $round: a block of a Dart that has not ended',
        );
        final beforeEnd = await frees();
        // On iOS an app ends a Flutter engine by its context, or by letting the object go.
        await answered(
          enginesChannel.invokeMethod<void>('destroy', {
            'destroyContext': round.isEven,
          }),
          'the round\'s end of the Flutter engine',
        );
        expect(
          await freedSince(beforeEnd, leftReplies),
          leftReplies,
          reason: 'round $round',
        );
      }
      expect(
        await heap() - before,
        lessThan(rounds * leftReplies * leftReplyBytes ~/ 4),
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  boundedTest(
    'a Flutter engine that ends with answers on their way to its Dart gives '
    'back every one that was sent and not taken, each once, at each moment '
    'of their way',
    () async {
      // A round for each count of the answers that are on their way as the Flutter engine ends, from none to all of
      // them, four times over.
      const rounds = 4 * (manyAnswers + 1);
      await spend(settle, 'the heap to stand still before all of the rounds');
      final before = await heap();
      // Both counts run on over the rounds, so a block given back once more after its round is over is not lost
      // between two of them.
      final freesBefore = await frees();
      var left = 0;
      for (var round = 0; round < rounds; round++) {
        final onTheirWay = round % (manyAnswers + 1);
        final answersBefore = (await standIns())['largeAnswers']!;
        final found = (await answered(
          enginesChannel.invokeMapMethod<String, Object?>('spawn', {
            'entrypoint': 'engineOfManyAnswers',
          }),
          'the spawned engine of round $round',
        ))!;
        await answered(
          endWithAnswersOnTheirWay(found, answers: onTheirWay),
          'the end of the second engine of round $round',
        );
        // An engine gives every answer it was asked for before it ends, so none is sent once it has.
        await waitUntil(() async {
          final now = await standIns();
          return now['ended'] == now['started'];
        }, 'the stand-in engine of round $round to end');
        final sent = (await standIns())['largeAnswers']! - answersBefore;
        final taken = found['taken']! as int;
        final words = 'round $round: $sent answers sent, $taken of them taken';
        expect(sent - taken, greaterThanOrEqualTo(onTheirWay), reason: words);
        left += sent - taken;
        expect(await freedSince(freesBefore, left), left, reason: words);
      }
      // What its Dart took is that Dart's to give back, which the native side does not count.
      expect(await heap() - before, lessThan(rounds * manyAnswersBytes ~/ 4));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  boundedTest('the isolates of one Flutter engine each take the blocks sent to '
      'them, while the others begin and end', () async {
    final (engine, shutDown) = await start();
    final token = RootIsolateToken.instance!;
    final handle = engine.handle;
    final before = await frees();
    for (var round = 0; round < 16; round++) {
      // The other isolates take theirs while this one takes its own, joined as they are made.
      expect(
        await Future.wait(<Future<int>>[
          for (var isolate = 0; isolate < 3; isolate++)
            answered(
              Isolate.run(() => _takeElsewhere(token, handle)),
              'the blocks isolate $isolate of round $round took',
            ),
          _take(engine),
        ]),
        everyElement(_taken),
      );
    }
    expect(await _take(engine), _taken);
    expect(
      await frees() - before,
      0,
      reason: 'every block was taken by the isolate it was sent to',
    );
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  boundedTest(
    'an isolate that ends gives back every block it did not take, and none '
    'of another isolate',
    () async {
      final (engine, shutDown) = await start();
      final token = RootIsolateToken.instance!;
      final handle = engine.handle;
      const left = 4;
      // This isolate leaves some of its own, which must wait for as long as it lives.
      await answered(leaveReplies(handle, left), 'the left replies');
      final beforeLeaving = await frees();
      await answered(
        Isolate.run(() => _leaveElsewhere(token, handle, left)),
        'the isolate that leaves the replies elsewhere, to its end',
      );
      expect(await freedSince(beforeLeaving, left), left);
      expect(await _take(engine), _taken);
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'a job whose large answer its isolate left is found by another, whole, '
    'until it is heard',
    () async {
      final (engine, shutDown) = await start();
      final token = RootIsolateToken.instance!;
      final handle = engine.handle;
      final beforeLeaving = await frees();
      await answered(
        Isolate.run(() => _leaveJobElsewhere(token, handle)),
        'the isolate that leaves the job elsewhere, to its end',
      );
      expect(await freedSince(beforeLeaving, 1), 1);
      final before = await frees();
      final found = (await answered(engine.jobs(), 'the jobs')).single;
      expect((await answered(engine.jobs(), 'the jobs')).single, same(found));
      expect(
        (await answered(
              found.result,
              'the job found elsewhere, at its own end',
            ))!
            as String,
        hasLength(leftReplyBytes - 2),
      );
      await spend(settle, 'the taken job to leave the jobs list');
      expect(await answered(engine.jobs(), 'the jobs'), isEmpty);
      expect(await frees() - before, 0, reason: 'the answer was taken');
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );
}

Future<void> _leaveJobElsewhere(RootIsolateToken token, int handle) {
  BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  return answered(
    leaveJob(handle),
    'the job, left running for another isolate to find',
  );
}

const _rounds = 6;
const _bytes = 1200000;
const _taken = _rounds * _bytes;

/// How many characters of large replies [engine] answered.
Future<int> _take(CraftEngine engine) async {
  var taken = 0;
  for (var round = 0; round < _rounds; round++) {
    final reply = await answered(
      engine.request('big', {'bytes': _bytes}),
      'the big reply',
    );
    taken += (reply! as String).length;
  }
  return taken;
}

Future<int> _takeElsewhere(RootIsolateToken token, int handle) async {
  BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  final engines = await answered(
    CraftEngine.running(noun: standInNoun),
    'the running engines',
  );
  return _take(engines.singleWhere((engine) => engine.handle == handle));
}

Future<void> _leaveElsewhere(RootIsolateToken token, int handle, int count) {
  BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  return answered(
    leaveReplies(handle, count),
    'the replies, left untaken for another isolate',
  );
}
