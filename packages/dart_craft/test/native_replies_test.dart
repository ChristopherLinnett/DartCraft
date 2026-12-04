import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft/src/frames.dart';
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft/src/native_blocks.dart';
import 'package:dart_craft/src/replies.dart';
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/native_blocks.dart';

/// What an isolate that asks for a decode is told: the reply's block and a word that holds the decode until the test
/// lets it end.
typedef _Asked = ({int address, int length, int gate, SendPort decoding});

/// Asks for the decode of a block and waits for it, on the isolate a test then ends.
Future<void> _askForDecode(_Asked asked) async {
  await Replies(NativeBlocks(free: countingFree), Isolate.run).decoded(
    ReplyMessage(bytes: null, address: asked.address, byteLength: asked.length),
    thenParse: _heldAtGate(asked.gate, asked.decoding),
  );
}

/// A second parse that says the decode is under way, and does not end until the word at [gate] is set.
Object? Function(Object?) _heldAtGate(int gate, SendPort decoding) => (tree) {
  decoding.send(true);
  final word = Pointer<Uint32>.fromAddress(gate);
  while (word.value == 0) {
    sleep(const Duration(milliseconds: 1));
  }
  return tree;
};

/// Waits until the word at [address] is set, for at most forty seconds, so that an isolate nobody ends ends itself.
void _waitFor(int address) {
  final word = Pointer<Uint32>.fromAddress(address);
  final clock = Stopwatch()..start();
  while (word.value == 0 && clock.elapsed < const Duration(seconds: 40)) {
    sleep(const Duration(milliseconds: 1));
  }
}

/// What the isolate an [_EndableRunner] starts does: says it is there and waits for the word [beforeWork], does the
/// decode, says it has and waits for the word [afterWork]. A test ends it at either wait, or inside the decode.
typedef _Started = ({
  void Function() work,
  int beforeWork,
  int afterWork,
  SendPort reached,
});

void _decodeAndWait(_Started started) {
  started.reached.send('before');
  _waitFor(started.beforeWork);
  started.work();
  started.reached.send('after');
  _waitFor(started.afterWork);
}

/// A runner that starts the decode on an isolate of its own, as `Isolate.run` does, and holds that isolate at two
/// words the test sets, so the test ends it where it chooses and never by a clock. It answers as `Isolate.run` does
/// for an isolate that ended without a result: with an error.
final class _EndableRunner {
  _EndableRunner()
    : beforeWork = mallocFilled(4, 0),
      afterWork = mallocFilled(4, 0) {
    _reached.listen((said) {
      (said == 'before' ? _atFirstWait : _atSecondWait).complete();
    });
  }

  final int beforeWork;
  final int afterWork;
  final _reached = ReceivePort();
  final _atFirstWait = Completer<void>();
  final _atSecondWait = Completer<void>();
  final _isolate = Completer<Isolate>();

  /// Completes when the isolate is there and has not begun to decode.
  Future<void> get beforeDecode => _atFirstWait.future;

  /// Completes when the isolate has decoded and given the block back.
  Future<void> get afterDecode => _atSecondWait.future;

  /// Ends the isolate at once, wherever it is.
  Future<void> end() async =>
      (await _isolate.future).kill(priority: Isolate.immediate);

  Future<R> call<R>(R Function() work) async {
    final exited = ReceivePort();
    _isolate.complete(
      await Isolate.spawn<_Started>(_decodeAndWait, (
        work: work,
        beforeWork: beforeWork,
        afterWork: afterWork,
        reached: _reached.sendPort,
      ), onExit: exited.sendPort),
    );
    await exited.first;
    _reached.close();
    throw StateError('the decoding isolate ended before it answered');
  }
}

/// Runs [computation] on a real isolate, as `Isolate.run` does, and ends that isolate after it has read and
/// before it answers: what the end of every isolate but the root one, a hot restart's, leaves a decode under way.
/// The runtime fails the wait in its own words, since an isolate's end is one message that says only that the
/// isolate ended and nothing of how it came — an isolate ended from outside leaves that same message, which the
/// group below reads for itself — so nothing here is a failure a test wrote.
Future<R> _endsAfterReading<R>(R Function() computation) => Isolate.run<R>(() {
  computation();
  return Isolate.exit();
});

/// Runs every decode it is asked for on a real isolate, ending the first of them after its read and before its
/// answer, so a test reads both what an ended decode leaves the call and that the decodes after it are answered.
final class _EndsTheFirstDecode {
  int ended = 0;

  Future<R> call<R>(R Function() computation) {
    if (ended > 0) {
      return Isolate.run(computation);
    }
    ended++;
    return _endsAfterReading(computation);
  }
}

/// A second parse that ends the isolate that is reading, instead of answering: the isolate is then gone while it
/// still holds the block it was given.
Object? _endInsteadOfReadingOut(Object? tree) => Isolate.exit();

/// Stays alive until something ends it, saying it is there: an isolate ended from outside is ended between two of
/// its short sleeps, and none of them outlives the test that made it.
void _idleUntilEnded(SendPort said) {
  said.send('there');
  final clock = Stopwatch()..start();
  while (clock.elapsed < const Duration(seconds: 40)) {
    sleep(const Duration(milliseconds: 5));
  }
}

/// Asks for the decode of a block through a runner that tells it has been asked and never starts anything, so the
/// block is between the isolate that asked and the one that would decode it for as long as the test likes.
Future<void> _askAndNeverStart(_Asked asked) async {
  await Replies(NativeBlocks(free: countingFree), <R>(R Function() work) {
    asked.decoding.send(true);
    return Completer<R>().future;
  }).decoded(
    ReplyMessage(bytes: null, address: asked.address, byteLength: asked.length),
  );
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late StandInHost host;
  late CountedBlocks blocks;
  late CraftBridge bridge;
  late List<String> ranOff;

  setUp(() {
    host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
    host.handlers['startEngine'] = (arguments) => [7];
    blocks = CountedBlocks();
    ranOff = [];
    bridge = CraftBridge(
      binaryMessenger: binding.defaultBinaryMessenger,
      frames: FrameForms(free: countingFree),
      events: () => const Stream.empty(),
      // The real thing: what a block's decode reads is made in the isolate that decodes it.
      runOffIsolate: <R>(R Function() computation) {
        ranOff.add('off');
        return Isolate.run(computation);
      },
    );
  });

  Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));

  /// A block of the C library's memory holding [text], watched by the counting free, as a reply says it.
  ReplyMessage blockOf(String text) {
    final held = bytes(text);
    return ReplyMessage(
      bytes: null,
      address: blocks.allocate(held),
      byteLength: held.length,
    );
  }

  String padded(int length) => '{"a":"${'x' * (length - 8)}"}';

  Future<CraftEngine> engine() => bridge.startEngine('stand-in');

  group('a reply as memory', () {
    test('is decoded from its block, off the UI isolate when it is large, and '
        'freed exactly once after', () async {
      final text = padded(nativeReplyBytes + 5);
      final reply = blockOf(text);
      host.handlers['request'] = (arguments) => [reply];
      final result = await (await engine()).request('m', {}) as Map;
      expect((result['a']! as String).length, nativeReplyBytes + 5 - 8);
      expect(ranOff, ['off']);
      expect(blocks.counts, {1});
    });

    test(
      'is decoded in place when it is small, and still freed once',
      () async {
        host.handlers['request'] = (arguments) => [blockOf('{"a":1}')];
        expect(await (await engine()).request('m', {}), {'a': 1});
        expect(ranOff, isEmpty);
        expect(blocks.counts, {1});
      },
    );

    test(
      'reaches an mcp line, its decode and its text, each freed once',
      () async {
        final engine0 = await engine();
        host.handlers['mcp'] = (arguments) => [blockOf('{"id":1,"é":true}')];
        expect(await engine0.mcp('{}'), '{"id":1,"é":true}');
        host.handlers['mcp'] = (arguments) => [blockOf('{"id":2}')];
        expect(await engine0.mcpJson({}), {'id': 2});
        expect(blocks.addresses, hasLength(2));
        expect(blocks.counts, {1});
      },
    );

    test('reaches a job started, and a job joined, each freed once', () async {
      host.handlers['reserveJob'] = (arguments) => [41];
      host.handlers['runJob'] = (arguments) => [blockOf('{"done":1}')];
      host.handlers['forgetJob'] = (arguments) => [null];
      final job = await (await engine()).startJob('export', {});
      expect(await job.result, {'done': 1});
      host.handlers['listJobs'] = (arguments) => [
        [HeldJobMessage(job: 9, handle: 7, method: 'export')],
      ];
      host.handlers['awaitJob'] = (arguments) => [blockOf('{"done":2}')];
      final found = (await (await engine()).jobs()).single;
      expect(await found.result, {'done': 2});
      expect(blocks.addresses, hasLength(2));
      expect(blocks.counts, {1});
    });

    test('that is not JSON fails as a typed error and is freed once', () async {
      host.handlers['request'] = (arguments) => [blockOf('oops oops')];
      await expectLater(
        (await engine()).request('m', {}),
        throwsA(isA<InternalErrorException>()),
      );
      expect(blocks.counts, {1});
    });

    test(
      'that is not UTF-8 fails as a typed error and is freed once',
      () async {
        host.handlers['mcp'] = (arguments) => [
          ReplyMessage(
            bytes: null,
            address: blocks.allocate(
              Uint8List.fromList([0xff, 0xfe, 0xfd, 0xfc]),
            ),
            byteLength: 4,
          ),
        ];
        await expectLater(
          (await engine()).mcp('{}'),
          throwsA(isA<InternalErrorException>()),
        );
        expect(blocks.counts, {1});
      },
    );

    test('whose parse of a line throws is freed once', () async {
      host.handlers['mcp'] = (arguments) => [blockOf('{"text":"oops"}')];
      await expectLater(
        (await engine()).mcpJson({}, thenParse: (_) => throw StateError('no')),
        throwsA(isA<StateError>()),
      );
      expect(blocks.counts, {1});
    });
  });

  group('a block under a decode on another isolate', () {
    Uint8List large() => bytes(padded(replyInlineLimit + 100));

    test('outlives the isolate that asked for it, whose end frees nothing, '
        'and is freed once when the decode ends', () async {
      final text = large();
      final address = blocks.allocate(text);
      final gate = Pointer<Uint32>.fromAddress(mallocFilled(4, 0));
      final decoding = ReceivePort();
      final exited = ReceivePort();
      final asking = await Isolate.spawn(_askForDecode, (
        address: address,
        length: text.length,
        gate: gate.address,
        decoding: decoding.sendPort,
      ), onExit: exited.sendPort);
      await decoding.first;
      asking.kill(priority: Isolate.immediate);
      await exited.first;
      await collectHard();
      expect(blocks.frees(address), 0, reason: 'freed under a running decode');
      gate.value = 1;
      expect(await collectUntil(() => blocks.frees(address) == 1), isTrue);
      await collectHard();
      expect(blocks.frees(address), 1);
    });

    test('is not freed by the collector while the decode runs', () async {
      final text = large();
      final address = blocks.allocate(text);
      final gate = Pointer<Uint32>.fromAddress(mallocFilled(4, 0));
      final decoding = ReceivePort();
      final decoded = bridge.replies.decoded(
        ReplyMessage(bytes: null, address: address, byteLength: text.length),
        thenParse: _heldAtGate(gate.address, decoding.sendPort),
      );
      await decoding.first;
      await collectHard();
      expect(blocks.frees(address), 0);
      gate.value = 1;
      expect(((await decoded)! as Map)['a'], hasLength(text.length - 8));
      expect(blocks.frees(address), 1);
    });

    test('that fails in its isolate is freed once, by that isolate', () async {
      final text = bytes('x' * (replyInlineLimit + 100));
      final address = blocks.allocate(text);
      await expectLater(
        bridge.replies.decoded(
          ReplyMessage(bytes: null, address: address, byteLength: text.length),
        ),
        throwsA(isA<InternalErrorException>()),
      );
      expect(ranOff, ['off']);
      await collectHard();
      expect(blocks.frees(address), 1);
    });

    test('whose isolate cannot be started is freed once, here', () async {
      final text = large();
      final address = blocks.allocate(text);
      final replies = Replies(
        bridge.frames.blocks,
        <R>(R Function() work) => throw StateError('no isolate'),
      );
      await expectLater(
        replies.decoded(
          ReplyMessage(bytes: null, address: address, byteLength: text.length),
        ),
        throwsA(isA<StateError>()),
      );
      await collectHard();
      expect(blocks.frees(address), 1);
    });

    test('run in this isolate by a runner is still freed once', () async {
      final text = large();
      final address = blocks.allocate(text);
      final replies = Replies(
        bridge.frames.blocks,
        <R>(R Function() work) async => work(),
      );
      await replies.decoded(
        ReplyMessage(bytes: null, address: address, byteLength: text.length),
      );
      await collectHard();
      expect(blocks.frees(address), 1);
    });
  });

  group('a decoding isolate that ends on its own', () {
    Uint8List large() => bytes(padded(replyInlineLimit + 100));

    /// Asks for the decode of a new block through [runner], and answers what the asking side then said.
    Future<({int address, Future<Object?> told})> ask(
      _EndableRunner runner, {
      Object? Function(Object?)? thenParse,
    }) async {
      final text = large();
      final address = blocks.allocate(text);
      final replies = Replies(bridge.frames.blocks, runner.call);
      final told = replies
          .decoded(
            ReplyMessage(
              bytes: null,
              address: address,
              byteLength: text.length,
            ),
            thenParse: thenParse,
          )
          .then<Object?>((_) => null, onError: (Object error) => error);
      return (address: address, told: told);
    }

    test('before it took the block leaves the block to the asker, who frees it '
        'once', () async {
      final runner = _EndableRunner();
      final asked = await ask(runner);
      await runner.beforeDecode;
      expect(blocks.frees(asked.address), 0);
      await runner.end();
      expect(await asked.told, isA<StateError>());
      await collectHard();
      expect(blocks.frees(asked.address), 1);
    });

    test('inside the decode leaves the block to that isolate, which frees it '
        'once, and not to the asker', () async {
      final runner = _EndableRunner();
      Pointer<Uint32>.fromAddress(runner.beforeWork).value = 1;
      final gate = Pointer<Uint32>.fromAddress(mallocFilled(4, 0));
      final decoding = ReceivePort();
      final asked = await ask(
        runner,
        thenParse: _heldAtGate(gate.address, decoding.sendPort),
      );
      await decoding.first;
      expect(blocks.frees(asked.address), 0);
      await runner.end();
      expect(await asked.told, isA<StateError>());
      expect(
        await collectUntil(() => blocks.frees(asked.address) == 1),
        isTrue,
      );
      await collectHard();
      expect(blocks.frees(asked.address), 1);
    });

    test(
      'after it freed the block leaves nothing for the asker to free',
      () async {
        final runner = _EndableRunner();
        Pointer<Uint32>.fromAddress(runner.beforeWork).value = 1;
        final asked = await ask(runner);
        await runner.afterDecode;
        expect(blocks.frees(asked.address), 1);
        await runner.end();
        expect(await asked.told, isA<StateError>());
        await collectHard();
        expect(blocks.frees(asked.address), 1);
      },
    );
  });

  group('a decoding isolate that ends before it answers', () {
    CraftBridge bridgedOver(OffIsolateRunner runner) => CraftBridge(
      binaryMessenger: binding.defaultBinaryMessenger,
      frames: FrameForms(free: countingFree),
      events: () => const Stream.empty(),
      runOffIsolate: runner,
    );

    test('leaves the call the failure of the crossing this package makes, and '
        'the block given back once', () async {
      final ended = _EndsTheFirstDecode();
      final one = bridgedOver(ended.call);
      final reply = blockOf(padded(replyInlineLimit + 100));
      host.handlers['request'] = (arguments) => [reply];
      final engine = await one.startEngine('stand-in');
      await expectLater(
        engine.request('m', {}),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'the words of the end the runtime read',
            'the isolate that reads a reply ended before it answered: '
                'Computation ended without result',
          ),
        ),
      );
      expect(ended.ended, 1);
      // The reading isolate gives the block back before it ends, and the failure is told only once it has
      // ended, so the count has settled by now: nothing is left to free the block a second time.
      expect(blocks.frees(reply.address), 1);
      await collectHard();
      expect(blocks.frees(reply.address), 1);
      // The engine heard nothing of a call whose reading was lost on the way: the next one is answered, on a
      // real isolate again.
      host.handlers['request'] = (arguments) => [
        blockOf(padded(replyInlineLimit + 200)),
      ];
      expect(
        ((await engine.request('m', {}))! as Map)['a'],
        hasLength(replyInlineLimit + 200 - 8),
      );
      expect(blocks.counts, {1});
    });

    test(
      'while it holds the block leaves the call told and the block given back '
      'once, by that isolate’s end',
      () async {
        final text = bytes(padded(replyInlineLimit + 100));
        final address = blocks.allocate(text);
        await expectLater(
          bridge.replies.decoded(
            ReplyMessage(
              bytes: null,
              address: address,
              byteLength: text.length,
            ),
            thenParse: _endInsteadOfReadingOut,
          ),
          throwsA(isA<InternalErrorException>()),
        );
        expect(await collectUntil(() => blocks.frees(address) == 1), isTrue);
        await collectHard();
        expect(blocks.frees(address), 1);
      },
    );

    test(
      'an isolate ended from outside leaves the wait that same one message',
      () async {
        // What a hot restart's tool does is end the isolate from outside it, which no test can do to the
        // isolate `Isolate.run` started: whichever way it went, the one that waits is given this message
        // and nothing else, which is why the tests above end the reading isolate from within.
        final heard = <Object?>[];
        var next = Completer<void>();
        final said = ReceivePort();
        said.listen((message) {
          heard.add(message);
          next.complete();
          next = Completer<void>();
        });
        final idle = await Isolate.spawn(
          _idleUntilEnded,
          said.sendPort,
          onExit: said.sendPort,
        );
        await next.future;
        expect(heard, ['there']);
        idle.kill(priority: Isolate.immediate);
        await next.future;
        expect(heard.last, isNull);
        said.close();
      },
    );
  });

  group('an asking isolate that ends before the decoding one is started', () {
    test(
      'drops the block: it is neither freed under a read nor twice',
      () async {
        final text = bytes(padded(replyInlineLimit + 100));
        final address = blocks.allocate(text);
        final decoding = ReceivePort();
        final exited = ReceivePort();
        final asking = await Isolate.spawn(_askAndNeverStart, (
          address: address,
          length: text.length,
          gate: 0,
          decoding: decoding.sendPort,
        ), onExit: exited.sendPort);
        await decoding.first;
        asking.kill(priority: Isolate.immediate);
        await exited.first;
        await collectHard();
        expect(blocks.frees(address), 0);
      },
    );
  });

  group('a reply that cannot be read', () {
    final shapes = <String, ReplyMessage Function()>{
      'with both bytes and a block': () => ReplyMessage(
        bytes: bytes('{}'),
        address: blocks.allocate(bytes('{}  ')),
        byteLength: 4,
      ),
      'with a block of no length': () => ReplyMessage(
        bytes: null,
        address: blocks.allocate(bytes('{}  ')),
        byteLength: 0,
      ),
      'with a block longer than the limit': () => ReplyMessage(
        bytes: null,
        address: blocks.allocate(bytes('{}  ')),
        byteLength: maxReplyBytes + 1,
      ),
      'with a block of a negative length': () => ReplyMessage(
        bytes: null,
        address: blocks.allocate(bytes('{}  ')),
        byteLength: -1,
      ),
    };
    for (final MapEntry(key: name, value: make) in shapes.entries) {
      test('$name is refused and its block freed once', () async {
        host.handlers['request'] = (arguments) => [make()];
        await expectLater(
          (await engine()).request('m', {}),
          throwsA(
            isA<InternalErrorException>().having(
              (error) => error.message,
              'message',
              startsWith('the bridge answered a reply this version cannot '),
            ),
          ),
        );
        expect(blocks.counts, {1});
      });
    }

    for (final claimed in [1, 3]) {
      test('with 2 bytes that say they are $claimed is refused', () async {
        host.handlers['request'] = (arguments) => [
          ReplyMessage(bytes: bytes('{}'), address: 0, byteLength: claimed),
        ];
        await expectLater(
          (await engine()).request('m', {}),
          throwsA(
            isA<InternalErrorException>().having(
              (error) => error.message,
              'message',
              startsWith('the bridge answered a reply this version cannot '),
            ),
          ),
        );
        expect(blocks.addresses, isEmpty);
      });
    }

    test(
      'with neither bytes nor a block is refused, and frees nothing',
      () async {
        host.handlers['request'] = (arguments) => [
          ReplyMessage(bytes: null, address: 0, byteLength: 0),
        ];
        await expectLater(
          (await engine()).request('m', {}),
          throwsA(isA<InternalErrorException>()),
        );
        expect(blocks.addresses, isEmpty);
      },
    );
  });

  group('a recovery report as memory', () {
    RecoveryMessage carrying(
      ReplyMessage block, {
      List<String> removed = const [],
    }) => RecoveryMessage(
      removed: removed,
      untouched: const [],
      refused: const [],
      failed: const [],
      journal: const [],
      carried: block,
    );

    test('is read whole from its block, which is freed once', () async {
      final report = {
        'removed': ['a'],
        'untouched': ['b'],
        'refused': [
          {'path': 'c', 'reason': 'link'},
        ],
        'failed': [
          {'path': 'd', 'reason': 'busy'},
        ],
        'journal': ['e'],
      };
      final block = blockOf(jsonEncode(report));
      host.handlers['recovery'] = (arguments) => [carrying(block)];
      final read = await (await engine()).recovery();
      expect(read.removed, ['a']);
      expect(read.untouched, ['b']);
      expect(read.refused, [const RecoveryNote(path: 'c', reason: 'link')]);
      expect(read.failed, [const RecoveryNote(path: 'd', reason: 'busy')]);
      expect(read.journal, ['e']);
      expect(blocks.counts, {1});
    });

    final shapes = <String, String>{
      'not an object': '[]',
      'a list missing':
          '{"removed":[],"untouched":[],"refused":[],"failed":[]}',
      'a text that is no text':
          '{"removed":[1],"untouched":[],"refused":[],"failed":[],"journal":[]}',
      'a note with no reason':
          '{"removed":[],"untouched":[],"refused":[{"path":"a"}],"failed":[],"journal":[]}',
      'a note that is no object':
          '{"removed":[],"untouched":[],"refused":[1],"failed":[],"journal":[]}',
    };
    for (final MapEntry(key: name, value: text) in shapes.entries) {
      test('$name is refused, and its block freed once', () async {
        final block = blockOf(text);
        host.handlers['recovery'] = (arguments) => [carrying(block)];
        await expectLater(
          (await engine()).recovery(),
          throwsA(
            isA<InternalErrorException>().having(
              (error) => error.message,
              'message',
              'the bridge answered a recovery report this version cannot read',
            ),
          ),
        );
        expect(blocks.counts, {1});
      });
    }

    test('with lists beside its block is refused, and freed once', () async {
      final block = blockOf(
        '{"removed":[],"untouched":[],"refused":[],"failed":[],"journal":[]}',
      );
      host.handlers['recovery'] = (arguments) => [
        carrying(block, removed: ['a']),
      ];
      await expectLater(
        (await engine()).recovery(),
        throwsA(isA<InternalErrorException>()),
      );
      expect(blocks.counts, {1});
    });
  });

  group('a block nobody released', () {
    test(
      'is freed once when the collector takes it, and never twice',
      () async {
        final reply = blockOf('{"a":1}');
        // Never released, and out of reach as soon as this returns.
        void take() => bridge.replies.take(reply);

        take();
        expect(blocks.counts, {0});
        expect(await collectUntil(() => blocks.counts.single == 1), isTrue);
        await collectHard();
        expect(blocks.counts, {1});
      },
    );

    test(
      'is freed once by release, and not again when the collector comes',
      () async {
        final reply = blockOf('{"a":1}');
        // The holder is out of reach as soon as this returns, so the collector may take it.
        void takeAndRelease() {
          final taken = bridge.replies.take(reply);
          taken.release();
          taken.release();
        }

        takeAndRelease();
        expect(blocks.counts, {1});
        final freedAgain = await collectUntil(
          () => blocks.counts.single > 1,
          timeout: const Duration(seconds: 3),
        );
        expect(freedAgain, isFalse);
        expect(blocks.counts, {1});
      },
    );

    test(
      'a block seen only through a view is freed when its decode is done',
      () async {
        final reply = blockOf(padded(200000));
        final seen = await bridge.replies.reading(reply, (held, _) async {
          expect(blocks.counts, {0});
          return held.view.length;
        });
        expect(seen, 200000);
        expect(blocks.counts, {1});
      },
    );
  });
}
