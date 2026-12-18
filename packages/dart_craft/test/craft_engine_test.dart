import 'dart:convert';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft/src/testing/stand_in_host.dart'
    show channelPrefix, failure;
import 'package:dart_craft/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/line_parses.dart';

// The names this file's tests call the shared stand-in host by.
typedef _Host = StandInHost;
const _prefix = channelPrefix;
const _failure = failure;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late _Host host;
  late CraftBridge bridge;
  late List<bool> offIsolate;

  setUp(() {
    host = _Host()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
    offIsolate = [];
    bridge = CraftBridge(
      binaryMessenger: binding.defaultBinaryMessenger,
      runOffIsolate: <R>(R Function() computation) async {
        offIsolate.add(true);
        return computation();
      },
    );
  });

  Future<CraftEngine> started([String noun = 'stand-in']) {
    host.handlers['startEngine'] = (arguments) => [7];
    return bridge.startEngine(noun);
  }

  Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));

  group('start', () {
    test(
      'names the noun, the default folders and the GPU it asks for',
      () async {
        final engine = await started('effects');
        expect(engine.noun, 'effects');
        expect(engine.handle, 7);
        final options = host.callsOf('startEngine').single[1]! as StartMessage;
        expect(host.callsOf('startEngine').single[0], 'effects');
        expect(options.folders, isNull);
        expect(options.gpu, GpuChoiceMessage.preferred);
      },
    );

    test('carries the folders and a CPU-only choice', () async {
      host.handlers['startEngine'] = (arguments) => [1];
      await bridge.startEngine(
        'effects',
        gpu: GpuChoice.cpuOnly,
        folders: const Folders(
          container: '/c',
          bundle: '/b',
          config: '/c/config',
          cache: '/c/cache',
          models: '/c/models',
          staged: '/c/staged',
          plugins: null,
          fonts: ['/f'],
        ),
      );
      final options = host.callsOf('startEngine').single[1]! as StartMessage;
      expect(options.gpu, GpuChoiceMessage.cpuOnly);
      final folders = options.folders!;
      expect(folders.container, '/c');
      expect(folders.bundle, '/b');
      expect(folders.config, '/c/config');
      expect(folders.cache, '/c/cache');
      expect(folders.models, '/c/models');
      expect(folders.staged, '/c/staged');
      expect(folders.plugins, isNull);
      expect(folders.fonts, ['/f']);
    });

    test('an unknown noun is an internal failure that names it', () {
      host.handlers['startEngine'] = (arguments) => _failure(
        'unknown-noun',
        'no Craft plugin registered an engine under "film"',
      );
      expect(
        bridge.startEngine('film'),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'unknown-noun: no Craft plugin registered an engine under "film"',
          ),
        ),
      );
    });
  });

  group('request', () {
    test('carries UTF-8 JSON both ways and any method', () async {
      final engine = await started();
      host.handlers['request'] = (arguments) => [bytes('{"echo":[1,"é"]}')];
      final reply = await engine.request('anything.at.all', {
        'a': [1, 'é'],
      });
      expect(reply, {
        'echo': [1, 'é'],
      });
      final (_, arguments) = host.calls.last;
      expect(arguments[0], host.session);
      expect(arguments[1], 7);
      expect(arguments[2], 'anything.at.all');
      expect(utf8.decode(arguments[3]! as Uint8List), '{"a":[1,"é"]}');
    });

    test('writes a whole number whole, whatever holds it', () async {
      final engine = await started();
      host.handlers['request'] = (arguments) => [bytes('null')];
      await engine.request('edit.history', {
        'steps': 3.0,
        'at': const Vec2(3.0, 4.0),
        'scale': 2.5,
        'index': 2,
      });
      expect(
        utf8.decode(host.calls.last.$2[3]! as Uint8List),
        '{"steps":3,"at":[3,4],"scale":2.5,"index":2}',
      );
    });

    test('refuses what is not JSON before anything is sent', () async {
      final engine = await started();
      host.calls.clear();
      await expectLater(
        engine.request('m', {'x': DateTime(2000)}),
        throwsA(isA<InvalidParamsException>()),
      );
      expect(host.calls, isEmpty);
    });

    test('a reply over the limit is decoded off the UI isolate', () async {
      final engine = await started();
      String padded(int length) => '["${'x' * (length - 4)}"]';
      host.handlers['request'] = (arguments) => [
        bytes(padded(replyInlineLimit)),
      ];
      await engine.request('m', {});
      expect(offIsolate, isEmpty);
      host.handlers['request'] = (arguments) => [
        bytes(padded(replyInlineLimit + 1)),
      ];
      await engine.request('m', {});
      expect(offIsolate, [true]);
    });

    test('a reply that is not JSON is an internal failure', () async {
      final engine = await started();
      host.handlers['request'] = (arguments) => [bytes('oops')];
      await expectLater(
        engine.request('m', {}),
        throwsA(isA<InternalErrorException>()),
      );
    });

    test('a call on a handle that is not running is not-started', () async {
      final engine = await started();
      host.handlers['request'] = (arguments) =>
          _failure('not-started', 'no engine is running under handle 7');
      await expectLater(
        engine.request('m', {}),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'not-started: no engine is running under handle 7',
          ),
        ),
      );
    });

    test(
      'an app without the plugin gets a typed failure, not a crash',
      () async {
        final engine = await started();
        host.uninstall();
        await expectLater(
          engine.request('m', {}),
          throwsA(
            isA<InternalErrorException>().having(
              (error) => error.message,
              'message',
              'channel-error: Unable to establish connection on channel: '
                  '"${_prefix}request".',
            ),
          ),
        );
      },
    );
  });

  group('every kind the parent refuses with arrives as its type', () {
    final reports = <(String, Object?, TypeMatcher<CraftException>)>[
      ('invalidParams', {'detail': 'd'}, isA<InvalidParamsException>()),
      (
        'commandFailed',
        {'detail': 'd', 'command': 'layer.new', 'step': 2},
        isA<CommandFailedException>()
            .having((e) => e.command, 'command', 'layer.new')
            .having((e) => e.step, 'step', 2),
      ),
      ('notFound', {'detail': 'd'}, isA<NotFoundException>()),
      ('unsupported', {'detail': 'd'}, isA<UnsupportedException>()),
      ('cancelled', <String, Object?>{}, isA<CancelledException>()),
      ('io', {'detail': 'd'}, isA<IoException>()),
      ('gpu', {'detail': 'd'}, isA<GpuException>()),
      ('internal', {'detail': 'd'}, isA<InternalErrorException>()),
      ('busy', {'detail': 'd'}, isA<BusyException>()),
      ('projectReplaced', {'detail': 'd'}, isA<ProjectReplacedException>()),
    ];
    for (final (kind, details, matcher) in reports) {
      test(kind, () async {
        final engine = await started();
        host.handlers['request'] = (arguments) =>
            _failure(kind, 'the engine\'s words for $kind', details);
        await expectLater(
          engine.request('m', {}),
          throwsA(
            matcher.having(
              (CraftException e) => e.message,
              'message',
              'the engine\'s words for $kind',
            ),
          ),
        );
      });
    }
  });

  group('mcp', () {
    test('carries a line as UTF-8 and answers the line as text', () async {
      final engine = await started();
      host.handlers['mcp'] = (arguments) => [bytes('{"id":1,"é":true}')];
      expect(await engine.mcp('{"id":1}'), '{"id":1,"é":true}');
      expect(utf8.decode(host.calls.last.$2[2]! as Uint8List), '{"id":1}');
    });

    test('a line that needs no reply answers null', () async {
      final engine = await started();
      host.handlers['mcp'] = (arguments) => [null];
      expect(await engine.mcp('{}'), isNull);
    });

    test('a reply that is not UTF-8 is an internal failure', () async {
      final engine = await started();
      host.handlers['mcp'] = (arguments) => [
        Uint8List.fromList([0xff, 0xfe]),
      ];
      await expectLater(
        engine.mcp('{}'),
        throwsA(isA<InternalErrorException>()),
      );
    });
  });

  group('mcpJson', () {
    test('writes the message by the one writer and answers the reply '
        'decoded', () async {
      final engine = await started();
      host.handlers['mcp'] = (arguments) => [
        bytes('{"id":1,"result":{"é":[1,2.5]}}'),
      ];
      expect(
        await engine.mcpJson({
          'id': 1.0,
          'method': 'tools/call',
          'params': {
            'arguments': {'layer': 2.0},
          },
        }),
        {
          'id': 1,
          'result': {
            'é': [1, 2.5],
          },
        },
      );
      expect(
        utf8.decode(host.calls.last.$2[2]! as Uint8List),
        '{"id":1,"method":"tools/call","params":{"arguments":{"layer":2}}}',
      );
      expect(offIsolate, isEmpty);
    });

    test('a message that needs no reply answers null', () async {
      final engine = await started();
      host.handlers['mcp'] = (arguments) => [null];
      expect(await engine.mcpJson({'method': 'notified'}), isNull);
    });

    test('a reply at the line limit has both parses in place, and one just '
        'over it has both in one hop', () async {
      final engine = await started();
      String line(int length) =>
          '{"text":"${'y' * (length - '{"text":""}'.length)}"}';
      host.handlers['mcp'] = (arguments) => [bytes(line(mcpLineInlineLimit))];
      expect(
        await engine.mcpJson({}, thenParse: textOf),
        hasLength(mcpLineInlineLimit - 11),
      );
      expect(offIsolate, isEmpty);
      host.handlers['mcp'] = (arguments) => [
        bytes(line(mcpLineInlineLimit + 1)),
      ];
      expect(
        await engine.mcpJson({}, thenParse: textOf),
        hasLength(mcpLineInlineLimit - 10),
      );
      expect(offIsolate, [true], reason: 'one hop for both parses');
    });

    test('refuses a message that is not JSON before anything is sent, by '
        'name', () async {
      final engine = await started();
      host.calls.clear();
      await expectLater(
        engine.mcpJson({'id': double.nan}),
        throwsA(
          isA<InvalidParamsException>().having(
            (error) => error.message,
            'message',
            'message.id is not JSON: NaN',
          ),
        ),
      );
      expect(host.calls, isEmpty);
    });

    // The two failures of a line are told apart on both of its paths: at the limit, where both parses run in
    // place, and one byte over it, where both run in the one hop.
    for (final (where, length, hops) in [
      ('in place', mcpLineInlineLimit, <bool>[]),
      ('in one hop', mcpLineInlineLimit + 1, [true]),
    ]) {
      test(
        'a reply of $length bytes that is not JSON, and one whose inner '
        'text is not, are internal failures that say which, $where',
        () async {
          final engine = await started();
          Uint8List padded(String start) => bytes(start.padRight(length));
          Matcher failsWith(String words) => throwsA(
            isA<InternalErrorException>().having(
              (error) => error.message,
              'message',
              startsWith(words),
            ),
          );
          host.handlers['mcp'] = (arguments) => [padded('oops')];
          await expectLater(
            engine.mcpJson({}, thenParse: innerJsonOf),
            failsWith('the engine answered with text that is not JSON: '),
          );
          expect(offIsolate, hops);
          offIsolate.clear();
          host.handlers['mcp'] = (arguments) => [padded('{"text":"oops"}')];
          await expectLater(
            engine.mcpJson({}, thenParse: innerJsonOf),
            failsWith(
              'the engine answered a line whose inner text is not JSON: ',
            ),
          );
          expect(offIsolate, hops);
        },
      );
    }
  });

  test('recovery reads the whole report', () async {
    final engine = await started();
    host.handlers['recovery'] = (arguments) => [
      RecoveryMessage(
        removed: ['a'],
        untouched: ['b'],
        refused: [RecoveryNoteMessage(path: 'c', reason: 'link')],
        failed: [RecoveryNoteMessage(path: 'd', reason: 'busy')],
        journal: ['e'],
      ),
    ];
    final report = await engine.recovery();
    expect(report.removed, ['a']);
    expect(report.untouched, ['b']);
    expect(report.refused, [const RecoveryNote(path: 'c', reason: 'link')]);
    expect(report.failed, [const RecoveryNote(path: 'd', reason: 'busy')]);
    expect(report.journal, ['e']);
  });

  test('shut down names the handle', () async {
    final engine = await started();
    host.handlers['shutDown'] = (arguments) => [null];
    await engine.shutDown();
    expect(host.calls.last.$1, 'shutDown');
    expect(host.calls.last.$2, [7]);
  });

  group('the end', () {
    test('a second shut down is asked of the native side, which answers it, '
        'and a recovery after the first is asked as well', () async {
      final engine = await started();
      host.handlers['shutDown'] = (arguments) => [null];
      host.handlers['recovery'] = (arguments) => [
        RecoveryMessage(
          removed: ['a'],
          untouched: [],
          refused: [],
          failed: [],
          journal: [],
        ),
      ];
      await engine.shutDown();
      await engine.shutDown();
      expect((await engine.recovery()).removed, ['a']);
      expect(
        [
          for (final call in host.calls) call.$1,
        ].where((name) => name != 'startEngine' && name != 'beginSession'),
        ['shutDown', 'shutDown', 'recovery'],
      );
    });

    test('a shut down of a handle the native side does not know is '
        'not-started, in its words', () async {
      final engine = await started();
      host.handlers['shutDown'] = (arguments) =>
          _failure('not-started', 'no engine is running under handle 7');
      await expectLater(
        engine.shutDown(),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'not-started: no engine is running under handle 7',
          ),
        ),
      );
    });
  });

  group('running', () {
    test(
      'finds the engines again from a bridge made after a restart',
      () async {
        host.handlers['runningEngines'] = (arguments) => [
          [
            RunningEngineMessage(handle: 3, noun: 'effects'),
            RunningEngineMessage(handle: 4, noun: 'film'),
          ],
        ];
        final restarted = CraftBridge(
          binaryMessenger: binding.defaultBinaryMessenger,
        );
        final all = await restarted.runningEngines();
        expect(
          [for (final e in all) (e.noun, e.handle)],
          [('effects', 3), ('film', 4)],
        );
        final film = await restarted.runningEngines(noun: 'film');
        expect([for (final e in film) e.handle], [4]);
      },
    );
  });

  group('a reply of a wrong shape is a typed error too', () {
    // The bridge's own rule, in the package's words: what crossed is checked, and a reply that is
    // not the shape Dart declared is a typed error like any other, in the words of the kind it
    // failed to be. A job's answer and a frame's are held to this where they are read; these are
    // the replies of the bridge read at the bridge itself.
    Matcher refusedIn(String words) => throwsA(
      isA<InternalErrorException>().having(
        (error) => error.message,
        'message',
        startsWith('$words:'),
      ),
    );

    // The stand-in's answer with a message's raw `fields` under that message's own codec tag,
    // through the stand-in's own handler path. What the codec writes for a message is the tag of
    // its kind and then whatever its `encode` answers, so `fields` can hold what no message built
    // here can hold: a list with an element of another kind, or one field fewer than the declared
    // shape. The folders answer and the recovery report cross their wrong shapes through this one
    // door; what crossed comes back as the message, its lists views checked element by element
    // where they are read.
    Object crossedMessage(Object kind, List<Object?> fields) => switch (kind) {
      final FoldersMessage folders => _CrossedFolders(folders, fields),
      final RecoveryMessage report => _CrossedRecovery(report, fields),
      final Object other => throw UnsupportedError(
        'a ${other.runtimeType} answers no wrong shape through here',
      ),
    };

    // Any whole message of each kind stands for its codec tag; the crossed fields are the reply.
    final foldersKind = FoldersMessage(
      container: '/c',
      bundle: null,
      config: '/c/config',
      cache: '/c/cache',
      models: '/c/models',
      staged: '/c/staged',
      plugins: null,
      fonts: const [],
    );
    final reportKind = RecoveryMessage(
      removed: const [],
      untouched: const [],
      refused: const [],
      failed: const [],
      journal: const [],
    );

    test('a session answered where the message goes, from a start', () async {
      host.handlers['beginSession'] = (arguments) => ['text'];
      await expectLater(
        bridge.startEngine('stand-in'),
        refusedIn('the bridge began a session this version cannot read'),
      );
    });

    test('a session answered where the message goes, from a finding', () async {
      host.handlers['beginSession'] = (arguments) => ['text'];
      await expectLater(
        bridge.runningEngines(),
        refusedIn('the bridge began a session this version cannot read'),
      );
    });

    test('an engine list answered where the list goes, from a finding', () async {
      host.handlers['runningEngines'] = (arguments) => ['text'];
      await expectLater(
        bridge.runningEngines(),
        refusedIn(
          'the bridge answered which engines run in a way this version cannot read',
        ),
      );
    });

    test('an engine list whose list is of its shape and one element is not, '
        'from a finding', () async {
      // A message's list crosses as a view checked element by element as it
      // is read, after the read is over: the list is read to its elements
      // within the reading, where a wrong element is this reply's wrong shape.
      host.handlers['runningEngines'] = (arguments) => [
        ['text'],
      ];
      await expectLater(
        bridge.runningEngines(),
        refusedIn(
          'the bridge answered which engines run in a way this version cannot read',
        ),
      );
    });

    test('a recovery report whose list holds what is no note', () async {
      // The report crosses under its own codec tag, so nothing refuses it before its lists are
      // read: the refusal must come from the element the codec's view finds where it is read.
      final engine = await started();
      host.handlers['recovery'] = (arguments) => [
        crossedMessage(reportKind, <Object?>[
          <String>[],
          <String>[],
          <Object?>['no note'],
          <String>[],
          <String>[],
          null,
        ]),
      ];
      await expectLater(
        engine.recovery(),
        refusedIn(
          'the bridge answered a recovery report this version cannot read',
        ),
      );
    });

    test('default folders answered where the message goes', () async {
      host.handlers['appDefaultFolders'] = (arguments) => ['text'];
      await expectLater(
        bridge.appDefaultFolders(),
        refusedIn(
          'the bridge answered the default folders in a way this version cannot '
          'read',
        ),
      );
    });

    test('default folders answered a message short of its last field', () async {
      // Seven fields under the folders message's tag: what crosses is a tagged folders message,
      // and the decode of it reads past the list that crossed. That is the reply's own wrong
      // shape, and it is refused in the reply's words like any other.
      host.handlers['appDefaultFolders'] = (arguments) => [
        crossedMessage(foldersKind, <Object?>[
          '/c',
          null,
          '/c/config',
          '/c/cache',
          '/c/models',
          '/c/staged',
          null,
        ]),
      ];
      await expectLater(
        bridge.appDefaultFolders(),
        refusedIn(
          'the bridge answered the default folders in a way this version cannot '
          'read',
        ),
      );
    });

    test('default folders whose font list holds what is no path', () async {
      // The message crosses under its own codec tag, so nothing refuses it before the font list
      // is read: the list crosses raw, one element is not a path, and the reading reads it to its
      // elements, where a wrong element is this reply's wrong shape.
      host.handlers['appDefaultFolders'] = (arguments) => [
        crossedMessage(foldersKind, <Object?>[
          '/c',
          null,
          '/c/config',
          '/c/cache',
          '/c/models',
          '/c/staged',
          null,
          <Object?>['/f', 3],
        ]),
      ];
      await expectLater(
        bridge.appDefaultFolders(),
        refusedIn(
          'the bridge answered the default folders in a way this version cannot '
          'read',
        ),
      );
    });
  });
}

/// A folders message that answers raw `fields` under the folders message's own codec tag. The
/// codec takes a message's tag from its kind and its fields from `encode`, so a crossed message
/// carries what no message built here can; the sample rides along for the tag, and its own fields
/// never cross.
class _CrossedFolders extends FoldersMessage {
  _CrossedFolders(FoldersMessage sample, this._fields)
    : super(
        container: sample.container,
        bundle: sample.bundle,
        config: sample.config,
        cache: sample.cache,
        models: sample.models,
        staged: sample.staged,
        plugins: sample.plugins,
        fonts: sample.fonts,
      );

  final List<Object?> _fields;

  @override
  Object encode() => _fields;
}

/// A recovery report answering raw `fields`, the same door as [_CrossedFolders], the other
/// message.
class _CrossedRecovery extends RecoveryMessage {
  _CrossedRecovery(RecoveryMessage sample, this._fields)
    : super(
        removed: sample.removed,
        untouched: sample.untouched,
        refused: sample.refused,
        failed: sample.failed,
        journal: sample.journal,
      );

  final List<Object?> _fields;

  @override
  Object encode() => _fields;
}
