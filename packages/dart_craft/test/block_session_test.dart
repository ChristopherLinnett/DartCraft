import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/block_session.dart';
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft/src/frames.dart';
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft/src/testing/stand_in_host.dart' show failure;
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/native_blocks.dart';

/// Who owns a block the native side sent, as Dart says it: an isolate begins a session before it has an engine, takes
/// each block before it reads or frees a byte of it, and ends the session with itself and with nothing else. What the
/// native side does with the three is its own tests' (`BlockDeliveryTest.kt`, `BlockDeliveryTests.swift`).
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late StandInHost host;
  late CountedBlocks blocks;

  /// What had happened to each block when it was taken: how often it had been freed.
  late Map<int, int> freesWhenTaken;

  setUp(() {
    host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
    host.handlers['startEngine'] = (arguments) => [7];
    host.handlers['runningEngines'] = (arguments) => [
      [RunningEngineMessage(handle: 7, noun: 'stand-in')],
    ];
    blocks = CountedBlocks();
    freesWhenTaken = {};
    host.has = (block) {
      freesWhenTaken[block] = blocks.frees(block);
      return true;
    };
  });

  CraftBridge bridge() => CraftBridge(
    binaryMessenger: binding.defaultBinaryMessenger,
    frames: FrameForms(free: countingFree),
    events: () => const Stream.empty(),
  );

  Future<CraftEngine> engine() => bridge().startEngine('stand-in');

  ReplyMessage blockOf(String text) {
    final held = Uint8List.fromList(utf8.encode(text));
    return ReplyMessage(
      bytes: null,
      address: blocks.allocate(held),
      byteLength: held.length,
    );
  }

  FrameMessage frameOf(int width, int height) => FrameMessage(
    address: blocks.allocateBlank(width * height * 4),
    byteLength: width * height * 4,
    width: width,
    height: height,
  );

  List<String> callNames() => [for (final (name, _) in host.calls) name];

  group('a session', () {
    test('is begun before the first engine is started, and once', () async {
      final ours = bridge();
      await ours.startEngine('stand-in');
      await ours.startEngine('stand-in');
      await ours.runningEngines();
      expect(callNames(), [
        'beginSession',
        'startEngine',
        'startEngine',
        'runningEngines',
      ]);
    });

    test(
      'is begun before the first engines are found, as after a restart',
      () async {
        await bridge().runningEngines();
        expect(callNames(), ['beginSession', 'runningEngines']);
      },
    );

    test('is begun once for starts made at the same moment', () async {
      final ours = bridge();
      await Future.wait([
        ours.startEngine('stand-in'),
        ours.startEngine('stand-in'),
        ours.runningEngines(),
      ]);
      expect(callNames().where((name) => name == 'beginSession'), hasLength(1));
    });

    test('a native side could not begin is begun by the next start', () async {
      final ours = bridge();
      host.handlers['beginSession'] = (arguments) =>
          failure('internal', 'not now');
      for (var asked = 0; asked < 2; asked++) {
        await expectLater(
          ours.startEngine('stand-in'),
          throwsA(isA<InternalErrorException>()),
        );
      }
      expect(host.callsOf('startEngine'), isEmpty);
      host.handlers['beginSession'] = (arguments) => [host.begun];
      await ours.startEngine('stand-in');
      expect(host.callsOf('beginSession'), hasLength(3));
      expect(host.callsOf('startEngine'), hasLength(1));
    });

    final unreadable = <String, BlockSessionMessage Function()>{
      'with no number': () => host.begun..session = 0,
      'with a number below zero': () => host.begun..session = -1,
      'with no take': () => host.begun..take = 0,
      'with no end': () => host.begun..end = 0,
    };
    for (final MapEntry(key: name, value: begun) in unreadable.entries) {
      test('$name is refused, and no engine is started', () async {
        final said = begun();
        host.handlers['beginSession'] = (arguments) => [said];
        await expectLater(
          bridge().startEngine('stand-in'),
          throwsA(
            isA<InternalErrorException>().having(
              (error) => error.message,
              'message',
              'the bridge began a session this version cannot read: session '
                  '${said.session}, take at ${said.take} and end at ${said.end}',
            ),
          ),
        );
        expect(host.callsOf('startEngine'), isEmpty);
      });
    }

    test('is named by every call that can be answered with a block', () async {
      final ours = await engine();
      host.handlers['request'] = (arguments) => [blockOf('{}  ')];
      host.handlers['mcp'] = (arguments) => [blockOf('{}  ')];
      host.handlers['recovery'] = (arguments) => [
        RecoveryMessage(
          removed: [],
          untouched: [],
          refused: [],
          failed: [],
          journal: [],
        ),
      ];
      host.handlers['reserveJob'] = (arguments) => [41];
      host.handlers['runJob'] = (arguments) => [blockOf('{}  ')];
      host.handlers['forgetJob'] = (arguments) => [null];
      host.handlers['listJobs'] = (arguments) => [
        [HeldJobMessage(job: 9, handle: 7, method: 'export')],
      ];
      host.handlers['awaitJob'] = (arguments) => [blockOf('{}  ')];
      host.handlers['frame'] = (arguments) => [frameOf(2, 2)];
      await ours.request('m', {});
      await ours.mcp('{}');
      await ours.mcpJson({});
      await ours.recovery();
      await (await ours.startJob('export', {})).result;
      await (await ours.jobs()).single.result;
      await ours.frameBytes({});
      for (final (method, count) in [
        ('request', 1),
        ('mcp', 2),
        ('recovery', 1),
        ('runJob', 1),
        ('awaitJob', 1),
        ('frame', 1),
      ]) {
        expect(
          [for (final arguments in host.callsOf(method)) arguments.first],
          List.filled(count, host.session),
          reason: method,
        );
      }
    });
  });

  group('a block is taken, before anything is read or freed, once:', () {
    test('a reply decoded', () async {
      final reply = blockOf('{"a":1}');
      host.handlers['request'] = (arguments) => [reply];
      expect(await (await engine()).request('m', {}), {'a': 1});
      expect(host.taken, [(host.session, reply.address)]);
      expect(freesWhenTaken, {reply.address: 0});
      expect(blocks.frees(reply.address), 1);
    });

    test("a line's reply, as text and decoded", () async {
      final ours = await engine();
      final text = blockOf('{"a":1}');
      host.handlers['mcp'] = (arguments) => [text];
      expect(await ours.mcp('{}'), '{"a":1}');
      final decoded = blockOf('{"a":2}');
      host.handlers['mcp'] = (arguments) => [decoded];
      expect(await ours.mcpJson({}), {'a': 2});
      expect(host.taken, [
        (host.session, text.address),
        (host.session, decoded.address),
      ]);
      expect(freesWhenTaken.values, [0, 0]);
      expect(blocks.counts, {1});
    });

    test("a job's answer, of one started and of one joined", () async {
      final ours = await engine();
      final ran = blockOf('{"a":1}');
      final joined = blockOf('{"a":2}');
      host.handlers['reserveJob'] = (arguments) => [41];
      host.handlers['runJob'] = (arguments) => [ran];
      host.handlers['forgetJob'] = (arguments) => [null];
      host.handlers['listJobs'] = (arguments) => [
        [HeldJobMessage(job: 9, handle: 7, method: 'export')],
      ];
      host.handlers['awaitJob'] = (arguments) => [joined];
      expect(await (await ours.startJob('export', {})).result, {'a': 1});
      expect(await (await ours.jobs()).single.result, {'a': 2});
      expect(host.taken, [
        (host.session, ran.address),
        (host.session, joined.address),
      ]);
      expect(freesWhenTaken.values, [0, 0]);
      expect(blocks.counts, {1});
    });

    test(
      'a joined answer is taken as it arrives and freed once, and heard once '
      'by however many listen',
      () async {
        final ours = await engine();
        final answer = blockOf('{"a":2}');
        final held = [HeldJobMessage(job: 9, handle: 7, method: 'export')];
        host.handlers['listJobs'] = (arguments) => [
          [...held],
        ];
        host.handlers['awaitJob'] = (arguments) => [answer];
        host.handlers['forgetJob'] = (arguments) {
          held.clear();
          return [null];
        };
        final job = (await ours.jobs()).single;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        // Its block is taken, read and given back before anything listens: a hearing is no part of who owns it.
        expect(host.taken, [(host.session, answer.address)]);
        expect(freesWhenTaken.values, [0]);
        expect(blocks.counts, {1});
        expect(host.callsOf('forgetJob'), isEmpty);
        expect(await job.result, {'a': 2});
        expect(await job.result, {'a': 2});
        expect(await job.result.timeout(const Duration(seconds: 5)), {'a': 2});
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(host.callsOf('forgetJob'), [
          [9],
        ]);
        expect(host.taken, hasLength(1));
        expect(blocks.counts, {1});
        expect(await ours.jobs(), isEmpty);
        expect(host.callsOf('awaitJob'), hasLength(1));
      },
    );

    test('a recovery report', () async {
      final block = blockOf(
        '{"removed":[],"untouched":[],"refused":[],"failed":[],"journal":[]}',
      );
      host.handlers['recovery'] = (arguments) => [
        RecoveryMessage(
          removed: [],
          untouched: [],
          refused: [],
          failed: [],
          journal: [],
          carried: block,
        ),
      ];
      await (await engine()).recovery();
      expect(host.taken, [(host.session, block.address)]);
      expect(freesWhenTaken, {block.address: 0});
      expect(blocks.counts, {1});
    });

    test('a frame as bytes, straight, as a PNG and as an image', () async {
      final ours = await engine();
      final frames = [
        frameOf(2, 2),
        frameOf(2, 3),
        frameOf(3, 3),
        frameOf(4, 4),
      ];
      var asked = 0;
      host.handlers['frame'] = (arguments) => [frames[asked++]];
      final bytes = await ours.frameBytes({});
      final straight = await ours.frameRgba({});
      final png = await ours.framePng({});
      (await ours.frameImage({})).dispose();
      expect(bytes.bytes, hasLength(16));
      expect(straight.bytes, hasLength(24));
      expect(png, hasLength(36));
      expect(host.taken, [
        for (final frame in frames) (host.session, frame.address),
      ]);
      expect(freesWhenTaken.values, [0, 0, 0, 0]);
      expect(blocks.frees(frames.last.address), 1);
    });

    test('one whose shape is refused, which is then freed once', () async {
      final ours = await engine();
      final reply = blockOf('{}  ')..byteLength = 0;
      host.handlers['request'] = (arguments) => [reply];
      await expectLater(
        ours.request('m', {}),
        throwsA(isA<InternalErrorException>()),
      );
      final frame = frameOf(2, 2)..width = 3;
      host.handlers['frame'] = (arguments) => [frame];
      await expectLater(
        ours.frameBytes({}),
        throwsA(isA<InternalErrorException>()),
      );
      expect(host.taken, [
        (host.session, reply.address),
        (host.session, frame.address),
      ]);
      expect(freesWhenTaken.values, [0, 0]);
      expect(blocks.counts, {1});
    });
  });

  group('a joined answer in a block is taken as it arrives, whoever hears it '
      'and whenever:', () {
    late List<HeldJobMessage> held;

    /// Completed when the decode of a long answer, which the test holds, may go on.
    late Completer<void> decode;

    /// An answer of [text], made long enough to be decoded off the UI isolate.
    ReplyMessage long(String text) =>
        blockOf('{"text":"$text","more":"${'x' * replyInlineLimit}"}');

    /// An engine of a bridge of its own, whose long answers are decoded once [decode] is set.
    Future<CraftEngine> decodedAtWill() => CraftBridge(
      binaryMessenger: binding.defaultBinaryMessenger,
      frames: FrameForms(free: countingFree),
      events: () => const Stream.empty(),
      runOffIsolate: <R>(R Function() work) async {
        await decode.future;
        return work();
      },
    ).startEngine('stand-in');

    Object? textOf(Object? answer) => (answer! as Map)['text'];

    setUp(() {
      held = [HeldJobMessage(job: 9, handle: 7, method: 'export')];
      decode = Completer<void>();
      host.handlers['listJobs'] = (arguments) => [
        [...held],
      ];
      host.handlers['forgetJob'] = (arguments) {
        held.removeWhere((job) => job.job == arguments[0]!);
        return [null];
      };
    });

    test('two listings at one moment join it once', () async {
      final answer = long('once');
      decode.complete();
      host.handlers['awaitJob'] = (arguments) => [answer];
      final ours = await decodedAtWill();
      final found = await Future.wait([ours.jobs(), ours.jobs()]);
      expect(found.last.single, same(found.first.single));
      expect(
        [
          for (final answered in await Future.wait([
            for (final jobs in found) jobs.single.result,
          ]))
            textOf(answered),
        ],
        ['once', 'once'],
      );
      expect(host.taken, [(host.session, answer.address)]);
      expect(blocks.counts, {1});
      await pumpEventQueue();
      expect(host.callsOf('forgetJob'), [
        [9],
      ]);
    });

    test('a wait that gave up while it was decoded has not heard it, and the '
        'next listing answers the job with its answer ready', () async {
      final answer = long('ready');
      host.handlers['awaitJob'] = (arguments) => [answer];
      final ours = await decodedAtWill();
      final found = (await ours.jobs()).single;
      await pumpEventQueue();
      // Taken as it arrived, and Dart's while it is decoded.
      expect(host.taken, [(host.session, answer.address)]);
      expect(blocks.counts, {0});
      expect(await ours.jobs(), [same(found)]);
      await expectLater(
        found.result.timeout(const Duration(milliseconds: 5)),
        throwsA(isA<TimeoutException>()),
      );
      decode.complete();
      await pumpEventQueue();
      expect(blocks.counts, {1});
      expect(host.callsOf('forgetJob'), isEmpty);
      expect(await ours.jobs(), [same(found)]);
      expect(textOf(await found.result), 'ready');
      await pumpEventQueue();
      expect(host.callsOf('forgetJob'), [
        [9],
      ]);
      expect(host.taken, hasLength(1));
      expect(blocks.counts, {1});
    });

    test('a listing that finds the job gone while it is decoded lets go of '
        'the job, and the block is given back once', () async {
      final answer = long('kept');
      host.handlers['awaitJob'] = (arguments) => [answer];
      final ours = await decodedAtWill();
      final found = (await ours.jobs()).single;
      await pumpEventQueue();
      held.clear();
      expect(await ours.jobs(), isEmpty);
      expect(blocks.counts, {0});
      decode.complete();
      // Whoever kept the job has its answer, and the native side, which holds it no longer, is told of nothing.
      expect(textOf(await found.result), 'kept');
      await pumpEventQueue();
      expect(host.callsOf('forgetJob'), isEmpty);
      expect(host.taken, hasLength(1));
      expect(blocks.counts, {1});
    });

    test('one that is no JSON is given back once, and is heard by its '
        'failure', () async {
      host.handlers['awaitJob'] = (arguments) => [blockOf('no JSON')];
      final ours = await decodedAtWill();
      final found = (await ours.jobs()).single;
      await pumpEventQueue();
      expect(blocks.counts, {1});
      expect(host.callsOf('forgetJob'), isEmpty);
      await expectLater(found.result, throwsA(isA<InternalErrorException>()));
      await pumpEventQueue();
      expect(host.callsOf('forgetJob'), [
        [9],
      ]);
      expect(host.taken, hasLength(1));
      expect(blocks.counts, {1});
    });

    test('one the native side does not have for this isolate is refused, '
        'never freed, and fails nobody who does not listen', () async {
      host.has = (block) => false;
      final answer = blockOf('{"a":1}');
      host.handlers['awaitJob'] = (arguments) => [answer];
      final ours = await decodedAtWill();
      final found = (await ours.jobs()).single;
      // An error nobody handles would fail this test from its zone.
      await pumpEventQueue();
      expect(host.callsOf('forgetJob'), isEmpty);
      expect(await ours.jobs(), [same(found)]);
      await expectLater(
        found.result,
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            startsWith('the bridge answered a block this isolate cannot take'),
          ),
        ),
      );
      await collectHard();
      expect(blocks.counts, {0});
    });

    test('a Dart that restarted before it heard it joins it anew, and is '
        'answered a block of its own', () async {
      decode.complete();
      final answers = [blockOf('{"to":1}'), blockOf('{"to":2}')];
      var asked = 0;
      host.handlers['awaitJob'] = (arguments) => [answers[asked++]];
      await (await decodedAtWill()).jobs();
      await pumpEventQueue();
      final first = host.session;
      final found = (await (await decodedAtWill()).jobs()).single;
      expect(await found.result, {'to': 2});
      expect(host.taken, [
        (first, answers.first.address),
        (host.session, answers.last.address),
      ]);
      expect(host.session, isNot(first));
      expect(
        [for (final arguments in host.callsOf('awaitJob')) arguments.first],
        [first, host.session],
      );
      expect(blocks.counts, {1});
      expect(held, isEmpty);
    });
  });

  group('a first message that is refused is sent again by the next call:', () {
    /// Makes [method] refuse once, and answer from then on as it did.
    void refuseOnce(String method) {
      final answers = host.handlers[method]!;
      host.handlers[method] = (arguments) {
        host.handlers[method] = answers;
        return failure('io', 'not now', {'detail': 'not now'});
      };
    }

    final refused = throwsA(isA<IoException>());

    setUp(() {
      host.handlers['reserveJob'] = (arguments) => [41];
      host.handlers['runJob'] = (arguments) => [blockOf('{"a":1}')];
      host.handlers['forgetJob'] = (arguments) => [null];
      host.handlers['listJobs'] = (arguments) => [
        [HeldJobMessage(job: 9, handle: 7, method: 'export')],
      ];
      host.handlers['awaitJob'] = (arguments) => [blockOf('{"a":2}')];
    });

    test('the session, for every start that waited on it', () async {
      refuseOnce('beginSession');
      final ours = bridge();
      await Future.wait([
        expectLater(ours.startEngine('stand-in'), refused),
        expectLater(ours.runningEngines(), refused),
      ]);
      expect(callNames(), ['beginSession']);
      await Future.wait([ours.startEngine('stand-in'), ours.runningEngines()]);
      expect(callNames().skip(1), [
        'beginSession',
        'startEngine',
        'runningEngines',
      ]);
    });

    test('the start itself, which leaves the session begun', () async {
      refuseOnce('startEngine');
      final ours = bridge();
      await expectLater(ours.startEngine('stand-in'), refused);
      await ours.startEngine('stand-in');
      expect(callNames(), ['beginSession', 'startEngine', 'startEngine']);
    });

    test("a job's id", () async {
      refuseOnce('reserveJob');
      final ours = await engine();
      await expectLater(ours.startJob('export', {}), refused);
      expect(host.callsOf('runJob'), isEmpty);
      expect(await (await ours.startJob('export', {})).result, {'a': 1});
    });

    test('a listing', () async {
      refuseOnce('listJobs');
      final ours = await engine();
      await expectLater(ours.jobs(), refused);
      expect(await (await ours.jobs()).single.result, {'a': 2});
      expect(host.callsOf('awaitJob'), hasLength(1));
    });
  });

  test('a reply that crosses as bytes, and an answer with no address, have '
      'nothing to take', () async {
    final ours = await engine();
    host.handlers['request'] = (arguments) => [
      Uint8List.fromList(utf8.encode('{"a":1}')),
    ];
    expect(await ours.request('m', {}), {'a': 1});
    host.handlers['frame'] = (arguments) => [frameOf(2, 2)..address = 0];
    await expectLater(
      ours.frameBytes({}),
      throwsA(isA<InternalErrorException>()),
    );
    expect(host.taken, isEmpty);
  });

  group('a block the native side does not have for this isolate', () {
    setUp(() => host.has = (block) => false);

    Matcher cannotTake(int address) => throwsA(
      isA<InternalErrorException>().having(
        (error) => error.message,
        'message',
        'the bridge answered a block this isolate cannot take: address '
            '$address, session ${host.session}',
      ),
    );

    test('is refused as a reply, and neither read nor freed', () async {
      final ours = await engine();
      final reply = blockOf('{"a":1}');
      host.handlers['request'] = (arguments) => [reply];
      await expectLater(ours.request('m', {}), cannotTake(reply.address));
      await collectHard();
      expect(blocks.counts, {0});
    });

    test('is refused as a frame in every form, and never freed', () async {
      final ours = await engine();
      for (final ask in [
        () => ours.frameBytes({}),
        () => ours.frameRgba({}),
        () => ours.framePng({}),
        () => ours.frameImage({}),
      ]) {
        final frame = frameOf(2, 2);
        host.handlers['frame'] = (arguments) => [frame];
        await expectLater(ask(), cannotTake(frame.address));
      }
      await collectHard();
      expect(blocks.counts, {0});
    });

    test('is refused before its shape is looked at', () async {
      final ours = await engine();
      final reply = blockOf('{}  ')..byteLength = 0;
      host.handlers['request'] = (arguments) => [reply];
      await expectLater(ours.request('m', {}), cannotTake(reply.address));
      expect(blocks.counts, {0});
    });
  });

  group('the end of a session', () {
    /// Begins a session in an isolate of its own, which then waits; answers the isolate and the word its end steps.
    Future<({Isolate isolate, int word, ReceivePort exited})>
    elsewhere() async {
      final word = blocks.allocateBlank(4);
      final begun = ReceivePort();
      final exited = ReceivePort();
      final isolate = await Isolate.spawn(_beginAndWait, (
        session: word,
        begun: begun.sendPort,
      ), onExit: exited.sendPort);
      await begun.first;
      return (isolate: isolate, word: word, exited: exited);
    }

    test('is not the collector taking it, whatever holds it no more', () async {
      final session = blocks.allocateBlank(4);
      void begin() => BlockSession.begin(
        BlockSessionMessage(
          session: session,
          take: 1,
          end: countingFree().address,
        ),
      );

      begin();
      await collectHard();
      expect(blocks.frees(session), 0);
    });

    test('is the end of its isolate, once, and of no other', () async {
      final first = await elsewhere();
      final second = await elsewhere();
      await collectHard();
      expect(blocks.frees(first.word), 0);
      first.isolate.kill(priority: Isolate.beforeNextEvent);
      await first.exited.first;
      expect(await collectUntil(() => blocks.frees(first.word) == 1), isTrue);
      expect(blocks.frees(second.word), 0);
      second.isolate.kill(priority: Isolate.immediate);
      await second.exited.first;
      expect(await collectUntil(() => blocks.frees(second.word) == 1), isTrue);
      await collectHard();
      expect(blocks.counts, {1});
    });
  });

  test('two bridges of an isolate have a session each, and each takes its own '
      'blocks for it', () async {
    final first = await engine();
    final secondHost = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
    secondHost.handlers['startEngine'] = (arguments) => [8];
    final second = await engine();
    final replies = [blockOf('1   '), blockOf('2   ')];
    var asked = 0;
    secondHost.handlers['request'] = (arguments) => [replies[asked++]];
    await first.request('m', {});
    await second.request('m', {});
    expect(host.taken, [(host.session, replies.first.address)]);
    expect(secondHost.taken, [(secondHost.session, replies.last.address)]);
    expect(
      [for (final call in secondHost.callsOf('request')) call.first],
      [host.session, secondHost.session],
    );
  });
}

/// Begins a session whose end steps the word it is numbered by, says so and waits to be ended.
void _beginAndWait(({int session, SendPort begun}) asked) {
  BlockSession.begin(
    BlockSessionMessage(
      session: asked.session,
      take: 1,
      end: countingFree().address,
    ),
  );
  ReceivePort();
  asked.begun.send(Pointer<Void>.fromAddress(asked.session).address);
}
