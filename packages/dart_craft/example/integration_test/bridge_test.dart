import 'dart:io';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/counted_frames.dart';
import 'package:dart_craft_example/main.dart';
import 'package:dart_craft_example/second_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'waits.dart';

// The package's own test support, which counts frees by address: one definition of it.
import '../../test/support/native_blocks.dart';

/// The bridge on a device, against the stand-in engine the example's native side registers: every call here crosses
/// the real channel, the real task queue and the real native threads.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<CraftEngine> start() => answered(
    CraftEngine.start(standInNoun),
    'a stand-in engine start to drive the bridge over the real channel',
  );

  test('the example app starts an engine and shows its answer', () async {
    final engine = await start();
    expect(await engine.request('echo', {'hello': 'engine'}), {
      'hello': 'engine',
    });
    await engine.shutDown();
  }, timeout: testLimit);

  test(
    'any method and any JSON cross, and text keeps its characters',
    () async {
      final engine = await start();
      final params = {
        'text': 'é ü 日本語 🎞',
        'list': [1, 2.5, null, true],
        'nested': {'a': <Object?>[]},
      };
      expect(await engine.request('echo', params), params);
      await engine.shutDown();
    },
    timeout: testLimit,
  );

  test('a whole number crosses whole, whatever holds it', () async {
    final engine = await start();
    // The stand-in answers the text it was sent, so what comes back is what crossed: a number written `3.0`
    // would come back a double.
    final reply =
        (await engine.request('echo', {
              'steps': 3.0,
              'at': const Vec2(3.0, 4.0),
              'scale': 2.5,
            }))!
            as Map<String, Object?>;
    expect(reply['steps'], isA<int>());
    expect(reply['at'], everyElement(isA<int>()));
    expect(reply, {
      'steps': 3,
      'at': [3, 4],
      'scale': 2.5,
    });
    await engine.shutDown();
  }, timeout: testLimit);

  test(
    'an mcp line crosses as UTF-8, and a line with no answer is null',
    () async {
      final engine = await start();
      expect(await engine.mcp('é'), 're:é');
      expect(await engine.mcp(''), isNull);
      await engine.shutDown();
    },
    timeout: testLimit,
  );

  test('recovery reads the whole report', () async {
    final engine = await start();
    final report = await engine.recovery();
    expect(report.removed, ['removed']);
    expect(report.untouched, ['untouched']);
    expect(report.refused, [
      const RecoveryNote(path: 'refused', reason: 'a link'),
    ]);
    expect(report.failed, [const RecoveryNote(path: 'failed', reason: 'busy')]);
    expect(report.journal, ['journal']);
    await engine.shutDown();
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
          ];
      for (final (kind, extra, type) in cases) {
        test(kind, () async {
          final engine = await start();
          await expectLater(
            engine.request('fail', {
              'kind': kind,
              'detail': 'the engine says so',
              ...extra,
            }),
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
          await engine.shutDown();
        }, timeout: testLimit);
      }
    },
  );

  test('an unknown noun is refused by name', () async {
    await expectLater(
      CraftEngine.start('nothing-registered'),
      throwsA(
        isA<InternalErrorException>().having(
          (e) => e.message,
          'message',
          'unknown-noun: no Craft plugin registered an engine under "nothing-registered"',
        ),
      ),
    );
  }, timeout: testLimit);

  test(
    'a call after shut down, on a handle that is not running, is not-started',
    () async {
      final engine = await start();
      await engine.shutDown();
      await expectLater(
        engine.request('echo', {}),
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

  test('a second start of one noun is a second engine', () async {
    final first = await start();
    final second = await start();
    expect(second.handle, isNot(first.handle));
    expect(await first.request('echo', {'n': 1}), {'n': 1});
    expect(await second.request('echo', {'n': 2}), {'n': 2});
    await first.shutDown();
    expect(await second.request('echo', {'n': 3}), {'n': 3});
    await second.shutDown();
  }, timeout: testLimit);

  test(
    'a restarted Dart finds its running engine again by its handle',
    () async {
      final engine = await start();
      // A hot restart drops every Dart object and keeps the native engine; asking what runs is how Dart finds it.
      final found = (await CraftEngine.running(noun: standInNoun))
          .singleWhere((e) => e.handle == engine.handle);
      expect(found.noun, standInNoun);
      expect(await found.request('echo', {'again': true}), {'again': true});
      await found.shutDown();
      expect(
        (await CraftEngine.running()).where((e) => e.handle == engine.handle),
        isEmpty,
      );
    },
    timeout: testLimit,
  );

  test('two 200 ms calls to two engines run together', () async {
    final first = await start();
    final second = await start();
    final clock = Stopwatch()..start();
    await Future.wait([
      first.request('work', {'ms': 200}),
      second.request('work', {'ms': 200}),
    ]);
    expect(clock.elapsedMilliseconds, lessThan(300));
    await first.shutDown();
    await second.shutDown();
  }, timeout: testLimit);

  test(
    'a 1 KB call answers at once while a 10 MB reply is on its way',
    () async {
      final engine = await start();
      // The reply is built once on the engine's thread, so the calls below cost the engine nothing.
      await engine.request('big', {'bytes': 10000000});
      final small = {'s': 'y' * 1000};
      var fastest = 1 << 30;
      for (var round = 0; round < 5; round++) {
        final large = engine.request('big', {'bytes': 10000000});
        final clock = Stopwatch()..start();
        await engine.request('echo', small);
        fastest = fastest < clock.elapsedMilliseconds
            ? fastest
            : clock.elapsedMilliseconds;
        await large;
      }
      expect(fastest, lessThan(50));
      await engine.shutDown();
    },
    timeout: testLimit,
  );

  test(
    'the stand-in engine saw no body of the bridge where its platform forbids '
    'one',
    () async {
      final engine = await start();
      if (Platform.isIOS) {
        // The `recovery` the start reads is the only one yet: it must not have run on the main thread.
        final atStart =
            (await engine.request('threads', {}))! as Map<String, Object?>;
        expect(atStart['recoveryOnMain'], isFalse);
      }
      await engine.request('echo', {});
      await engine.mcp('line');
      await engine.recovery();
      // A test on a device cannot watch the bridge's threads, so the stand-in tells what it saw. The timed test
      // before this one does not show a body in the wrong place on a phone, where the bytes of a 10 MB reply are
      // produced in about ten milliseconds.
      final threads =
          (await engine.request('threads', {}))! as Map<String, Object?>;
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
      await engine.shutDown();
    },
    timeout: testLimit,
  );

  Future<int> ended() async => (await answered(
    enginesChannel.invokeMapMethod<String, int>('standIns'),
    'the stand-in counts of engines started and ended',
  ))!['ended']!;

  // On iOS the plugin hears its detach as the Flutter engine deallocates, which must still happen: a plugin that kept
  // the Flutter engine alive would never hear it.
  Future<void> deallocated(Stopwatch waited) async {
    while (Platform.isIOS &&
        (await enginesChannel.invokeMethod<bool>('secondAlive'))! &&
        waited.elapsed.inSeconds < 10) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    if (Platform.isIOS) {
      expect(await enginesChannel.invokeMethod<bool>('secondAlive'), isFalse);
    }
  }

  test('a second Flutter engine of the process has engines of its own, and its '
      'detach ends only those', () async {
    final mine = await start();
    final endedBefore = await ended();
    final second = (await enginesChannel.invokeMapMethod<String, Object?>(
      'spawn',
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
      for (final engine in await CraftEngine.running()) engine.handle,
    ], isNot(contains(theirs)));

    final waited = Stopwatch()..start();
    await enginesChannel.invokeMethod<void>('destroy');
    // The detach ends the second Flutter engine's engine on a thread of its own, so it shows a moment later.
    while (await ended() == endedBefore && waited.elapsed.inSeconds < 10) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await ended(), endedBefore + 1);
    await deallocated(waited);
    // The frames its Dart held as bytes are freed by their finalizers as its isolate group ends, each block once.
    await collectUntil(
      () => !blocks.counts.contains(0),
      timeout: const Duration(seconds: 10),
    );
    await collectHard();
    expect(
      [for (final address in blocks.addresses) blocks.frees(address)],
      [1, 1, 1, 1, 1],
    );
    // The play the second Flutter engine left running went with it, and its pacer's thread ends a moment later.
    const probe = MethodChannel('dart_craft_example/probe');
    while (await probe.invokeMethod<int>('pacerThreads') != 0 &&
        waited.elapsed.inSeconds < 10) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await probe.invokeMethod<int>('pacerThreads'), 0);
    // The next Flutter engine's plugin instance, as the next activity's is, finds none of the engine that went.
    final next = (await enginesChannel.invokeMapMethod<String, Object?>(
      'spawn',
    ))!;
    expect(next['running'], [next['handle']]);
    expect(next['handle'], isNot(theirs));
    // An app lets go of a Flutter engine without destroying its context as well, and the plugin hears its detach
    // the same.
    await enginesChannel.invokeMethod<void>('destroy', {
      'destroyContext': false,
    });
    while (await ended() == endedBefore + 1 && waited.elapsed.inSeconds < 20) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await ended(), endedBefore + 2);
    await deallocated(waited);
    // The first Flutter engine's engine runs on, and the registry kept its starter.
    expect(await mine.request('echo', {'still': true}), {'still': true});
    final after = await start();
    await after.shutDown();
    await mine.shutDown();
  }, timeout: testLimit);

  test(
    'a Flutter engine whose context is destroyed while the app keeps the object '
    'ends its engines, sends nothing more and never runs again',
    () async {
      final mine = await start();
      final endedBefore = await ended();
      // Its job reports every 10 ms and its preview plays, so a send is on its way when the context goes.
      await enginesChannel.invokeMapMethod<String, Object?>('spawn');
      expect(
        await enginesChannel.invokeMethod<bool>('destroyContextKept'),
        isFalse,
      );
      final waited = Stopwatch()..start();
      while (await ended() == endedBefore && waited.elapsed.inSeconds < 10) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await ended(), endedBefore + 1);
      // What was under way when the context went has had time to reach the object that is still held.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await enginesChannel.invokeMethod<bool>('secondAlive'), isTrue);
      await enginesChannel.invokeMethod<void>('destroy');
      await deallocated(waited);
      expect(await ended(), endedBefore + 1);
      expect(await mine.request('echo', {'still': true}), {'still': true});
      await mine.shutDown();
    },
    skip: Platform.isIOS ? false : 'iOS alone has a context to destroy',
    timeout: testLimit,
  );

  test(
    'a reply over the limit and one under it decode to the same tree',
    () async {
      final engine = await start();
      final under = await engine.request('big', {
        'bytes': replyInlineLimit - 4,
      });
      final over = await engine.request('big', {'bytes': replyInlineLimit + 1});
      expect((under! as String).length, replyInlineLimit - 4);
      expect((over! as String).length, replyInlineLimit + 1);
      await engine.shutDown();
    },
    timeout: testLimit,
  );
}
