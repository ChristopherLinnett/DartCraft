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
/// took does. Where a round left whole replies, its count of what came back is exact; where answers were on their
/// way, the rounds are counted as one, since a process counts frees and cannot say which block came back or in
/// which round. A block given back twice, or under a Dart that reads it, ends the process, and one that is not
/// given back stays in the allocator's count. A hot restart, which no test can make, is `tool/hot_restart.dart`'s.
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
    'back at least as many blocks as it had rounds over all of them, and its '
    'heap did not grow past the bound',
    () async {
      const rounds = 24;
      await spend(settle, 'the heap to stand still before all of the rounds');
      final before = await heap();
      final beforeRounds = await frees();
      for (var round = 0; round < rounds; round++) {
        await answered(
          enginesChannel.invokeMapMethod<String, Object?>('spawn', {
            'entrypoint': 'engineOfManyAnswers',
          }),
          'the spawned engine of round $round',
        );
        // Each round ends at another moment of the answers' way.
        await spend(
          Duration(milliseconds: 13 * (round % 8)),
          'another moment of the answers\' way, in round $round',
        );
        await answered(
          enginesChannel.invokeMethod<void>('destroy'),
          'the destroy of the second engine of round $round',
        );
      }
      final freed = await freedSince(beforeRounds, rounds);
      // What these checks say, and no more: over all the rounds at least as many blocks were given back as there
      // were rounds, and the heap did not grow past the bound. A process counts frees and cannot name which block
      // any one of them was nor in which round it came back: one 4 MiB answer kept under the bound still passes
      // here. Each block is held by its address where the host's own `detach` and `end` run before a memory that
      // counts each one: `every answer on its way when the engine goes, none taken, has its address freed once as
      // its session ends` in `BlockDeliveryTest` on Android and
      // `everyAnswerOnItsWayWhenTheEngineGoesNoneTakenHasItsAddressFreedOnceAsItsSessionEnds` in
      // `BlockDeliveryTests` on iOS, each handing over one answer of every form that carries a block, then
      // detaching, ending the session, and finding each address freed once and no other freed at all.
      expect(freed, greaterThanOrEqualTo(rounds));
      expect(
        await heap() - before,
        lessThan(rounds * manyAnswersBytes ~/ 4),
        reason: 'at least $freed blocks were given back natively',
      );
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
        Isolate.run(
          () async => await answered(
            _leaveElsewhere(token, handle, left),
            'the isolate\'s leaving of the replies',
          ),
        ),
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
        Isolate.run(
          () async => await answered(
            _leaveJobElsewhere(token, handle),
            'the isolate\'s leaving of the job',
          ),
        ),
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
