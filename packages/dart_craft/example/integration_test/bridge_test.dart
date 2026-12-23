import 'dart:io';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/counted_frames.dart';
import 'package:dart_craft_example/main.dart';
import 'package:dart_craft_example/second_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';

// The package's own test support, which counts frees by address: one definition of it.
import '../../test/support/native_blocks.dart';
import 'stand_in_engine.dart';

/// The bridge on a device, against the stand-in engine the example's native side registers: every call here crosses
/// the real channel, the real task queue and the real native threads.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<(CraftEngine, Future<void> Function(CraftEngine))> start() =>
      startStandIn(
        'a stand-in engine start to drive the bridge over the real channel',
      );

  boundedTest(
    'the example app starts an engine and shows its answer',
    () async {
      final (engine, shutDown) = await start();
      expect(
        await answered(engine.request('echo', {'hello': 'engine'}), 'the echo'),
        {'hello': 'engine'},
      );
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'any method and any JSON cross, and text keeps its characters',
    () async {
      final (engine, shutDown) = await start();
      final params = {
        'text': 'é ü 日本語 🎞',
        'list': [1, 2.5, null, true],
        'nested': {'a': <Object?>[]},
      };
      expect(
        await answered(engine.request('echo', params), 'the echo'),
        params,
      );
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest('a whole number crosses whole, whatever holds it', () async {
    final (engine, shutDown) = await start();
    // The stand-in answers the text it was sent, so what comes back is what crossed: a number written `3.0`
    // would come back a double.
    final reply =
        (await answered(
              engine.request('echo', {
                'steps': 3.0,
                'at': const Vec2(3.0, 4.0),
                'scale': 2.5,
              }),
              'the echo',
            ))!
            as Map<String, Object?>;
    expect(reply['steps'], isA<int>());
    expect(reply['at'], everyElement(isA<int>()));
    expect(reply, {
      'steps': 3,
      'at': [3, 4],
      'scale': 2.5,
    });
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  boundedTest(
    'an mcp line crosses as UTF-8, and a line with no answer is null',
    () async {
      final (engine, shutDown) = await start();
      expect(await answered(engine.mcp('é'), 'the mcp line'), 're:é');
      expect(await answered(engine.mcp(''), 'the empty mcp line'), isNull);
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest('recovery reads the whole report', () async {
    final (engine, shutDown) = await start();
    final report = await answered(engine.recovery(), 'the recovery');
    expect(report.removed, ['removed']);
    expect(report.untouched, ['untouched']);
    expect(report.refused, [
      const RecoveryNote(path: 'refused', reason: 'a link'),
    ]);
    expect(report.failed, [const RecoveryNote(path: 'failed', reason: 'busy')]);
    expect(report.journal, ['journal']);
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  group(
    'every kind of refusal arrives as its type with the engine\'s words',
    () {
      final cases =
          <(String, Map<String, Object?>, TypeMatcher<CraftException>)>[
            ('invalidParams', {}, isA<InvalidParamsException>()),
            (
              'commandFailed',
              {'command': 'layer.new', 'step': 2},
              isA<CommandFailedException>()
                  .having((e) => e.command, 'command', 'layer.new')
                  .having((e) => e.step, 'step', 2),
            ),
            ('notFound', {}, isA<NotFoundException>()),
            ('unsupported', {}, isA<UnsupportedException>()),
            ('cancelled', {}, isA<CancelledException>()),
            ('io', {}, isA<IoException>()),
            ('gpu', {}, isA<GpuException>()),
            ('internal', {}, isA<InternalErrorException>()),
            ('busy', {}, isA<BusyException>()),
          ];
      for (final (kind, extra, type) in cases) {
        boundedTest(kind, () async {
          final (engine, shutDown) = await start();
          await expectLater(
            answered(
              engine.request('fail', {
                'kind': kind,
                'detail': 'the engine says so',
                ...extra,
              }),
              'the refusal of kind $kind, at its refusal',
            ),
            throwsA(
              type.having(
                (CraftException e) => e.message,
                'message',
                // A cancelled export carries no detail: its words are the core's own.
                kind == 'cancelled'
                    ? isNotEmpty
                    : contains('the engine says so'),
              ),
            ),
          );
          await answered(shutDown(engine), 'the shut down');
        }, timeout: testLimit);
      }
    },
  );

  group('a GPU refusal arrives with the parent\'s reason', () {
    for (final reason in const [
      GpuRefusal.surfaceChanged,
      GpuRefusal.surfaceLost,
      GpuRefusal.noSurface,
      GpuRefusal.noDevice,
      GpuRefusal.surfaceRefused,
      GpuRefusal.deviceError,
    ]) {
      boundedTest(reason.word, () async {
        final (engine, shutDown) = await start();
        await expectLater(
          answered(
            engine.request('fail', {'kind': 'gpu', 'reason': reason.word}),
            'the GPU refusal of reason ${reason.word}, at its refusal',
          ),
          throwsA(
            isA<GpuException>().having((e) => e.reason, 'reason', reason),
          ),
        );
        await answered(shutDown(engine), 'the shut down');
      }, timeout: testLimit);
    }
  });

  boundedTest('an unknown noun is refused by name', () async {
    await expectLater(
      answered(
        CraftEngine.start('nothing-registered'),
        'a start of no engine of that name',
      ),
      throwsA(
        isA<InternalErrorException>().having(
          (e) => e.message,
          'message',
          'unknown-noun: no Craft plugin registered an engine under "nothing-registered"',
        ),
      ),
    );
  }, timeout: testLimit);

  boundedTest(
    'a call after shut down, on a handle that is not running, is not-started',
    () async {
      final (engine, shutDown) = await start();
      await answered(shutDown(engine), 'the shut down');
      await expectLater(
        answered(engine.request('echo', {}), 'an echo to the ended engine'),
        throwsA(
          isA<InternalErrorException>().having(
            (e) => e.message,
            'message',
            'not-started: no engine is running under handle ${engine.handle}',
          ),
        ),
      );
    },
    timeout: testLimit,
  );

  boundedTest('a second start of one noun is a second engine', () async {
    final (first, shutFirst) = await start();
    final (second, shutSecond) = await start();
    expect(second.handle, isNot(first.handle));
    expect(await answered(first.request('echo', {'n': 1}), 'the first reply'), {
      'n': 1,
    });
    expect(
      await answered(second.request('echo', {'n': 2}), 'the second reply'),
      {'n': 2},
    );
    await answered(shutFirst(first), 'the first engine\'s shut down');
    expect(
      await answered(second.request('echo', {'n': 3}), 'the third reply'),
      {'n': 3},
    );
    await answered(shutSecond(second), 'the second engine\'s shut down');
  }, timeout: testLimit);

  boundedTest(
    'a restarted Dart finds its running engine again by its handle',
    () async {
      final (engine, shutDown) = await start();
      // A hot restart drops every Dart object and keeps the native engine; asking what runs is how Dart finds it.
      final found = (await answered(
        CraftEngine.running(noun: standInNoun),
        'the running engines',
      )).singleWhere((e) => e.handle == engine.handle);
      expect(found.noun, standInNoun);
      expect(
        await answered(found.request('echo', {'again': true}), 'the echo'),
        {'again': true},
      );
      await answered(shutDown(found), 'the shut down');
      expect(
        (await answered(
          CraftEngine.running(),
          'the running engines',
        )).where((e) => e.handle == engine.handle),
        isEmpty,
      );
    },
    timeout: testLimit,
  );

  boundedTest('two 200 ms calls to two engines run together', () async {
    final (first, shutFirst) = await start();
    final (second, shutSecond) = await start();
    final clock = Stopwatch()..start();
    await Future.wait([
      answered(
        first.request('work', {'ms': 200}),
        'the first engine\'s 200 ms of work',
      ),
      answered(
        second.request('work', {'ms': 200}),
        'the second engine\'s 200 ms of work',
      ),
    ]);
    expect(clock.elapsedMilliseconds, lessThan(300));
    await answered(shutFirst(first), 'the first engine\'s shut down');
    await answered(shutSecond(second), 'the second engine\'s shut down');
  }, timeout: testLimit);

  boundedTest(
    'a 1 KB call answers at once while a 10 MB reply is on its way',
    () async {
      final (engine, shutDown) = await start();
      // The reply is built once on the engine's thread, so the calls below cost the engine nothing.
      await answered(
        engine.request('big', {'bytes': 10000000}),
        'the big reply',
      );
      final small = {'s': 'y' * 1000};
      var fastest = 1 << 30;
      for (var round = 0; round < 5; round++) {
        final large = answered(
          engine.request('big', {'bytes': 10000000}),
          'the ten megabyte reply, on its way',
        );
        final clock = Stopwatch()..start();
        // The small echo is timed to its own answer, joined with the large reply as it is made.
        final timed = await Future.wait(<Future<Object?>>[
          large,
          answered(
            engine.request('echo', small),
            'the small echo',
          ).then((_) => clock.elapsedMilliseconds),
        ]);
        final took = timed[1]! as int;
        fastest = fastest < took ? fastest : took;
      }
      expect(fastest, lessThan(50));
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'the stand-in engine saw no body of the bridge where its platform forbids '
    'one',
    () async {
      final (engine, shutDown) = await start();
      if (Platform.isIOS) {
        // The `recovery` the start reads is the only one yet: it must not have run on the main thread.
        final atStart =
            (await answered(
                  engine.request('threads', {}),
                  'the thread report',
                ))!
                as Map<String, Object?>;
        expect(atStart['recoveryOnMain'], isFalse);
      }
      await answered(engine.request('echo', {}), 'the echo');
      await answered(engine.mcp('line'), 'the mcp line');
      await answered(engine.recovery(), 'the recovery');
      // A test on a device cannot watch the bridge's threads, so the stand-in tells what it saw. The timed test
      // before this one does not show a body in the wrong place on a phone, where the bytes of a 10 MB reply are
      // produced in about ten milliseconds.
      final threads =
          (await answered(engine.request('threads', {}), 'the thread report'))!
              as Map<String, Object?>;
      if (Platform.isAndroid) {
        // The thread it was made on, which is the start's, the `recovery` its start reads, and the thread each call
        // of it was entered on, this one included; and what dispatched each call that can suspend. A body with no
        // hop enters on the channel's queue, and one sent to the main thread on that: either way the reply would be
        // produced where the rule forbids.
        expect(threads['seen'], hasLength(6));
        expect(threads['offIo'], isEmpty);
      } else {
        // A Swift body's thread shows in one place only, where it calls the engine without suspending, which is
        // `recovery`: Swift runs an `async` call off every actor whoever makes it, so the engine's other calls
        // would say nothing. Where a reply is encoded is the host's own, and the Swift tests hold that.
        expect(threads['recoveryOnMain'], isFalse);
      }
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  Future<int> ended() async => (await answered(
    enginesChannel.invokeMapMethod<String, int>('standIns'),
    'the stand-in counts of engines started and ended',
  ))!['ended']!;

  // On iOS the plugin hears its detach as the Flutter engine deallocates, which must still happen: a plugin that kept
  // the Flutter engine alive would never hear it.
  /// Waits for the second engine's object to be gone, on iOS. The wait carries
  /// its own ten seconds, so a long wait before it can take no part of the time
  /// the release gets.
  Future<void> deallocated() async {
    if (Platform.isIOS) {
      await waitUntil(
        () async => !(await answered(
          enginesChannel.invokeMethod<bool>('secondAlive'),
          "the second engine's life",
        ))!,
        'the second engine\'s object to be gone',
        within: const Duration(seconds: 10),
        every: const Duration(milliseconds: 20),
      );
    }
    if (Platform.isIOS) {
      expect(
        await answered(
          enginesChannel.invokeMethod<bool>('secondAlive'),
          "the second engine's life",
        ),
        isFalse,
      );
    }
  }

  boundedTest(
    'a second Flutter engine of the process has engines of its own, and its '
    'detach ends only those',
    () async {
      final (mine, shutMine) = await start();
      final endedBefore = await ended();
      final second = (await answered(
        enginesChannel.invokeMapMethod<String, Object?>('spawn'),
        'the spawned engine',
      ))!;
      final theirs = second['handle']! as int;
      final blocks = CountedBlocks();
      for (final address in second['frames']! as List<Object?>) {
        blocks.watch(address! as int, firstWord: standInFirstWord);
      }
      expect(blocks.addresses, hasLength(5));
      expect(theirs, isNot(mine.handle));
      expect(second['echoed'], {'from': 'second'});
      // Each Flutter engine sees the engines it started, and no other's.
      expect(second['running'], [theirs]);
      expect([
        for (final engine in await answered(
          CraftEngine.running(),
          'the running engines',
        ))
          engine.handle,
      ], isNot(contains(theirs)));

      await answered(
        enginesChannel.invokeMethod<void>('destroy'),
        'the destroy of the second engine',
      );
      // The detach ends the second Flutter engine's engine on a thread of its own, so it shows a moment later.
      await waitUntil(
        () async => await ended() != endedBefore,
        'the second engine\'s end to show in the ended count',
        within: const Duration(seconds: 10),
        every: const Duration(milliseconds: 20),
      );
      expect(await ended(), endedBefore + 1);
      await deallocated();
      // The frames its Dart held as bytes are freed by their finalizers as its isolate group ends, each block once.
      await answered(
        collectUntil(
          () => !blocks.counts.contains(0),
          timeout: const Duration(seconds: 10),
        ),
        'the counted blocks to leave the count',
      );
      await answered(collectHard(), 'the collector, made to run its rounds');
      expect(
        [for (final address in blocks.addresses) blocks.frees(address)],
        [1, 1, 1, 1, 1],
      );
      // The play the second Flutter engine left running went with it, and its pacer's thread ends a moment later.
      const probe = MethodChannel('dart_craft_example/probe');
      await waitUntil(
        () async =>
            await answered(
              probe.invokeMethod<int>('pacerThreads'),
              'the pacer thread count',
            ) ==
            0,
        'the second engine\'s pacer thread to stand down',
        within: const Duration(seconds: 10),
        every: const Duration(milliseconds: 20),
      );
      expect(
        await answered(
          probe.invokeMethod<int>('pacerThreads'),
          'the pacer thread count',
        ),
        0,
      );
      // The next Flutter engine's plugin instance, as the next activity's is, finds none of the engine that went.
      final next = (await answered(
        enginesChannel.invokeMapMethod<String, Object?>('spawn'),
        'the next spawned engine',
      ))!;
      expect(next['running'], [next['handle']]);
      expect(next['handle'], isNot(theirs));
      // An app lets go of a Flutter engine without destroying its context as well, and the plugin hears its detach
      // the same. This detach carries its own twenty seconds: the waits before
      // it have spent theirs on the first detach, and a second detach measured
      // by one shared clock would be found late for time it was never given.
      await answered(
        enginesChannel.invokeMethod<void>('destroy', {'destroyContext': false}),
        'the destroy keeping the context',
      );
      await waitUntil(
        () async => await ended() != endedBefore + 1,
        'the kept-context detach to show in the ended count',
        within: const Duration(seconds: 20),
        every: const Duration(milliseconds: 20),
      );
      expect(await ended(), endedBefore + 2);
      await deallocated();
      // The first Flutter engine's engine runs on, and the registry kept its starter.
      expect(
        await answered(mine.request('echo', {'still': true}), 'the echo'),
        {'still': true},
      );
      final (after, shutAfter) = await start();
      await answered(
        shutAfter(after),
        'the shut down of the engine started after',
      );
      await answered(shutMine(mine), 'the shut down of the engine that ran on');
    },
    timeout: testLimit,
  );

  boundedTest(
    'a Flutter engine whose context is destroyed while the app keeps the object '
    'ends its engines, sends nothing more and never runs again',
    () async {
      final (mine, shutMine) = await start();
      final endedBefore = await ended();
      // Its job reports every 10 ms and its preview plays, so a send is on its way when the context goes.
      await answered(
        enginesChannel.invokeMapMethod<String, Object?>('spawn'),
        'the spawned engine',
      );
      expect(
        await answered(
          enginesChannel.invokeMethod<bool>('destroyContextKept'),
          'the kept-context destroy',
        ),
        isFalse,
      );
      await waitUntil(
        () async => await ended() != endedBefore,
        'the second engine\'s end to show in the ended count',
        within: const Duration(seconds: 10),
        every: const Duration(milliseconds: 20),
      );
      expect(await ended(), endedBefore + 1);
      // What was under way when the context went has had time to reach the object that is still held.
      await spend(
        const Duration(milliseconds: 300),
        'what was under way when the context went to reach the object still held',
      );
      expect(
        await answered(
          enginesChannel.invokeMethod<bool>('secondAlive'),
          "the second engine's life",
        ),
        isTrue,
      );
      await answered(
        enginesChannel.invokeMethod<void>('destroy'),
        'the destroy of the second engine',
      );
      await deallocated();
      expect(await ended(), endedBefore + 1);
      expect(
        await answered(mine.request('echo', {'still': true}), 'the echo'),
        {'still': true},
      );
      await answered(shutMine(mine), 'the shut down');
    },
    skip: Platform.isIOS ? false : 'iOS alone has a context to destroy',
    timeout: testLimit,
  );

  boundedTest(
    'a reply over the limit and one under it decode to the same tree',
    () async {
      final (engine, shutDown) = await start();
      final under = await answered(
        engine.request('big', {'bytes': replyInlineLimit - 4}),
        'the reply under the limit',
      );
      final over = await answered(
        engine.request('big', {'bytes': replyInlineLimit + 1}),
        'the reply over the limit',
      );
      expect((under! as String).length, replyInlineLimit - 4);
      expect((over! as String).length, replyInlineLimit + 1);
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );
}
