import 'dart:isolate';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/counted_frames.dart';
import 'package:dart_craft_example/main.dart';
import 'package:dart_craft_example/second_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// What the native side sent a Dart that ended, on a device: every block its Dart did not take goes back, once, and no
/// block it took does. A block given back twice, or under a Dart that reads it, ends the process, and one that is not
/// given back stays in the allocator's count. A hot restart, which no test can make, is `tool/hot_restart.dart`'s.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// Long enough for an isolate that was told to end to have ended, and for what is freed late to have been.
  const settle = Duration(milliseconds: 500);

  Future<int> heap() async =>
      (await enginesChannel.invokeMethod<int>('nativeHeap'))!;

  Future<int> frees() async =>
      (await enginesChannel.invokeMethod<int>('nativeFrees'))!;

  /// How many blocks the native side gives back while [during] runs and a while after it, when [expected] are to be.
  Future<int> freesOf(Future<void> Function() during, int expected) async {
    final before = await frees();
    await during();
    final clock = Stopwatch()..start();
    while (await frees() - before < expected &&
        clock.elapsed < const Duration(seconds: 20)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await Future<void>.delayed(settle);
    return await frees() - before;
  }

  test('a Flutter engine that ends gives back every block its Dart did not '
      'take, each once, again and again', () async {
    await Future<void>.delayed(settle);
    final before = await heap();
    const rounds = 3;
    for (var round = 0; round < rounds; round++) {
      final beforeSpawn = await frees();
      await enginesChannel.invokeMapMethod<String, Object?>('spawn');
      expect(
        await frees() - beforeSpawn,
        0,
        reason: 'round $round: a block of a Dart that has not ended',
      );
      expect(
        await freesOf(
          // On iOS an app ends a Flutter engine by its context, or by letting the object go.
          () => enginesChannel.invokeMethod<void>('destroy', {
            'destroyContext': round.isEven,
          }),
          leftReplies,
        ),
        leftReplies,
        reason: 'round $round',
      );
    }
    expect(
      await heap() - before,
      lessThan(rounds * leftReplies * leftReplyBytes ~/ 4),
    );
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
    'a Flutter engine that ends with answers on their way to its Dart leaves '
    'no block of them',
    () async {
      const rounds = 24;
      await Future<void>.delayed(settle);
      final before = await heap();
      final freed = await freesOf(() async {
        for (var round = 0; round < rounds; round++) {
          await enginesChannel.invokeMapMethod<String, Object?>('spawn', {
            'entrypoint': 'engineOfManyAnswers',
          });
          // Each round ends at another moment of the answers' way.
          await Future<void>.delayed(Duration(milliseconds: 13 * (round % 8)));
          await enginesChannel.invokeMethod<void>('destroy');
        }
      }, rounds);
      // The count of a process's frees says at least how many blocks came back while these engines ended, and
      // nothing more: it cannot name which block any one free was, so it cannot say each answer that was on its
      // way came back exactly once and none twice. That holds block by block where the memory names every block:
      // `every answer on its way when the engine goes, none taken, has its address freed once as its session ends`
      // in `BlockDeliveryTest` on Android and `everyAnswerOnItsWayWhenTheEngineGoesNoneTakenHasItsAddressFreedOnceAsItsSessionEnds`
      // in `BlockDeliveryTests` on iOS, each block handed over, the detach run, the session ended, and each
      // address then given back once; beside them, `a block that Dart did not take goes back as its session ends,
      // once` and its twin hold every form of answer when only the session ends. The heap bound is this device's
      // real allocator saying no answer was left in it whole.
      expect(freed, greaterThanOrEqualTo(rounds));
      expect(
        await heap() - before,
        lessThan(rounds * manyAnswersBytes ~/ 4),
        reason: 'at least $freed blocks were given back natively',
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('the isolates of one Flutter engine each take the blocks sent to '
      'them, while the others begin and end', () async {
    final engine = await CraftEngine.start(standInNoun);
    final token = RootIsolateToken.instance!;
    final handle = engine.handle;
    final before = await frees();
    for (var round = 0; round < 16; round++) {
      final elsewhere = [
        for (var isolate = 0; isolate < 3; isolate++)
          Isolate.run(() => _takeElsewhere(token, handle)),
      ];
      expect(await _take(engine), _taken);
      expect(await Future.wait(elsewhere), everyElement(_taken));
    }
    expect(await _take(engine), _taken);
    expect(
      await frees() - before,
      0,
      reason: 'every block was taken by the isolate it was sent to',
    );
    await engine.shutDown();
  });

  test('an isolate that ends gives back every block it did not take, and none '
      'of another isolate', () async {
    final engine = await CraftEngine.start(standInNoun);
    final token = RootIsolateToken.instance!;
    final handle = engine.handle;
    const left = 4;
    // This isolate leaves some of its own, which must wait for as long as it lives.
    await leaveReplies(handle, left);
    expect(
      await freesOf(
        () => Isolate.run(() => _leaveElsewhere(token, handle, left)),
        left,
      ),
      left,
    );
    expect(await _take(engine), _taken);
    await engine.shutDown();
  });

  test('a job whose large answer its isolate left is found by another, whole, '
      'until it is heard', () async {
    final engine = await CraftEngine.start(standInNoun);
    final token = RootIsolateToken.instance!;
    final handle = engine.handle;
    expect(
      await freesOf(
        () => Isolate.run(() => _leaveJobElsewhere(token, handle)),
        1,
      ),
      1,
    );
    final before = await frees();
    final found = (await engine.jobs()).single;
    expect((await engine.jobs()).single, same(found));
    expect((await found.result)! as String, hasLength(leftReplyBytes - 2));
    await Future<void>.delayed(settle);
    expect(await engine.jobs(), isEmpty);
    expect(await frees() - before, 0, reason: 'the answer was taken');
    await engine.shutDown();
  });
}

Future<void> _leaveJobElsewhere(RootIsolateToken token, int handle) {
  BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  return leaveJob(handle);
}

const _rounds = 6;
const _bytes = 1200000;
const _taken = _rounds * _bytes;

/// How many characters of large replies [engine] answered.
Future<int> _take(CraftEngine engine) async {
  var taken = 0;
  for (var round = 0; round < _rounds; round++) {
    final reply = await engine.request('big', {'bytes': _bytes});
    taken += (reply! as String).length;
  }
  return taken;
}

Future<int> _takeElsewhere(RootIsolateToken token, int handle) async {
  BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  final engines = await CraftEngine.running(noun: standInNoun);
  return _take(engines.singleWhere((engine) => engine.handle == handle));
}

Future<void> _leaveElsewhere(RootIsolateToken token, int handle, int count) {
  BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  return leaveReplies(handle, count);
}
