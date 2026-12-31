import 'dart:convert';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/engine_life.dart';
import 'support/expectations.dart';
import 'support/mcp_json.dart';
import 'support/recording_transport.dart';

/// An engine over a transport that answers every request with [reply].
(EffectsEngine, RecordingTransport) engineAnswering([Object? reply]) {
  final RecordingTransport transport = RecordingTransport(reply: reply);
  return (EffectsEngine(transport), transport);
}

/// Fails unless [call] is refused as no JSON with exactly [words], before any request is sent.
Future<void> expectRefused(
  Future<Object?> Function(EffectsEngine engine) call,
  String words,
) async {
  final (EffectsEngine engine, RecordingTransport transport) = engineAnswering(
    <String, Object?>{},
  );
  await expectLater(call(engine), throwsA(refusedArgument(words)));
  expect(transport.requests, isEmpty, reason: 'nothing reached the transport');
}

/// Fails unless [call] answers a reply of the wrong shape, with exactly [words].
Future<void> expectBadReply(
  Future<Object?> Function(EffectsEngine engine) call,
  Object? reply,
  String words,
) async {
  final (EffectsEngine engine, _) = engineAnswering(reply);
  await expectLater(
    call(engine),
    throwsA(
      isA<InternalErrorException>()
          .having((InternalErrorException e) => e.detail, 'detail', words)
          .having((InternalErrorException e) => e.message, 'message', words),
    ),
  );
}

/// One of each kind of failure the bridge can report.
final List<CraftException> everyKind = <CraftException>[
  const InvalidParamsException('d', message: 'invalid'),
  const CommandFailedException('a.command', 'd', step: 1, message: 'failed'),
  const NotFoundException('d', message: 'not found'),
  const UnsupportedException('d', message: 'unsupported'),
  const CancelledException(message: 'cancelled'),
  const IoException('d', message: 'io'),
  const GpuException('d', message: 'gpu'),
  const InternalErrorException('d', message: 'internal'),
];

/// Each call an engine makes through its transport, made with what it needs and nothing else.
final Map<String, Future<Object?> Function(EffectsEngine)> everyCall =
    <String, Future<Object?> Function(EffectsEngine)>{
      'exec': (EffectsEngine e) => e.exec('a.command'),
      'run': (EffectsEngine e) => e.run(const <RunStep>[RunStep('a')]),
      'props': (EffectsEngine e) =>
          e.props(layer: const ItemReference.number(1)),
      'get': (EffectsEngine e) =>
          e.get(path: 'p', layer: const ItemReference.number(1)),
      'set': (EffectsEngine e) =>
          e.set(path: 'p', layer: const ItemReference.number(1)),
      'timings': (EffectsEngine e) => e.timings(),
      'replay': (EffectsEngine e) => e.replay('s'),
      'request': (EffectsEngine e) => e.request('a.method'),
      'mcp': (EffectsEngine e) => e.mcp('l'),
      'mcpJson': (EffectsEngine e) => e.mcpJson(<String, Object?>{'id': 1}),
      'frameBytes': (EffectsEngine e) => e.frameBytes(),
      'frameRgba': (EffectsEngine e) => e.frameRgba(),
      'framePng': (EffectsEngine e) => e.framePng(),
      'frame': (EffectsEngine e) =>
          e.frame(const <String, Object?>{}, FrameLayout.png),
      'frameImage': (EffectsEngine e) => e.frameImage(),
      'recovery': (EffectsEngine e) => e.recovery(),
      'shutDown': (EffectsEngine e) => e.shutDown(),
    };

/// A transport that breaks its contract by throwing [failure] at once, before any future.
final class ThrowingTransport implements EngineTransport {
  /// A transport whose every call throws [failure] at once.
  ThrowingTransport(this.failure);

  /// What every call throws.
  final CraftException failure;

  @override
  Future<Object?> request(String method, Map<String, Object?> params) =>
      throw failure;

  @override
  Future<String?> mcp(String line) => throw failure;

  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) => answerMcpJson(mcp, message, thenParse: thenParse);

  @override
  Future<EngineJob> startJob(
    String method,
    Map<String, Object?> params, {
    bool systemHeld = false,
  }) => throw failure;

  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      throw failure;

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) => throw failure;

  @override
  Future<Recovery> recovery() => throw failure;

  @override
  Future<void> shutDown() => throw failure;
}

/// [params] as the JSON a transport writes of them: a typed value is its own JSON.
Map<String, Object?> written(Map<String, Object?> params) =>
    jsonDecode(jsonEncode(params)) as Map<String, Object?>;

/// The arguments of a frame, as a test hands them to either form of the call.
final class FrameArguments {
  /// A frame asked for with these arguments, those not given left out.
  const FrameArguments({
    this.comp,
    this.time,
    this.frame,
    this.maxSide,
    this.scale,
    this.transparent,
  });

  /// The composition.
  final ItemReference? comp;

  /// The time in seconds.
  final double? time;

  /// The frame number.
  final int? frame;

  /// The longest side in pixels.
  final int? maxSide;

  /// The fraction of the size.
  final double? scale;

  /// Whether the composition's alpha is kept.
  final bool? transparent;
}

void main() {
  group('exec', () {
    test('sends the command and its parameters', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering(<String, Object?>{'ok': true});
      final Object? reply = await engine.exec(
        'a.command',
        params: <String, Object?>{'name': 'Title', 'size': 3},
      );
      expect(reply, <String, Object?>{'ok': true});
      expectSent(transport, (
        'exec',
        <String, Object?>{
          'command': 'a.command',
          'params': <String, Object?>{'name': 'Title', 'size': 3},
        },
      ));
    });

    test('sends empty parameters when there are none', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering();
      await engine.exec('a.command');
      expectSent(transport, (
        'exec',
        <String, Object?>{
          'command': 'a.command',
          'params': <String, Object?>{},
        },
      ));
    });

    test('writes typed values as their JSON', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering();
      await engine.exec(
        'a.command',
        params: <String, Object?>{
          'pos': const Vec2(1.5, 2),
          'layer': const ItemReference.number(3),
        },
      );
      expect(
        transport.requests.single.json,
        '{"command":"a.command","params":{"pos":[1.5,2.0],"layer":3}}',
      );
    });

    test('answers any JSON the command replies with', () async {
      for (final Object? reply in <Object?>[
        null,
        4,
        'x',
        <Object?>[1],
        true,
      ]) {
        final (EffectsEngine engine, _) = engineAnswering(reply);
        expect(await engine.exec('a.command'), reply);
      }
    });

    test('refuses a value that is not JSON, naming its path', () async {
      await expectRefused(
        (EffectsEngine engine) => engine.exec(
          'a.command',
          params: <String, Object?>{
            'points': <Object?>[1, DateTime(2026)],
          },
        ),
        'params.points[1] is not JSON: DateTime',
      );
    });
  });

  group('run', () {
    test('sends every step as a command and its parameters', () async {
      final (
        EffectsEngine engine,
        RecordingTransport transport,
      ) = engineAnswering(<Object?>[
        <String, Object?>{'command': 'a.command', 'result': 1},
      ]);
      final List<Object?> reply = await engine.run(const <RunStep>[
        RunStep('a.command', params: <String, Object?>{'n': 1}),
        RunStep('b.command'),
      ]);
      expect(reply, hasLength(1));
      expectSent(transport, (
        'run',
        <String, Object?>{
          'steps': <Object?>[
            <String, Object?>{
              'command': 'a.command',
              'params': <String, Object?>{'n': 1},
            },
            <String, Object?>{
              'command': 'b.command',
              'params': <String, Object?>{},
            },
          ],
        },
      ));
    });

    test('a step writes itself as the envelope a command is read in, so a list '
        'of steps is JSON a call carries as it is', () {
      const RunStep step = RunStep(
        'a.command',
        params: <String, Object?>{'n': 1},
      );
      expect(step.toJson(), <String, Object?>{
        'command': 'a.command',
        'params': <String, Object?>{'n': 1},
      });
      const List<RunStep> steps = <RunStep>[step, RunStep('b.command')];
      checkJson(<String, Object?>{'steps': steps});
      expect(jsonDecode(jsonEncode(steps)), <Object?>[
        <String, Object?>{
          'command': 'a.command',
          'params': <String, Object?>{'n': 1},
        },
        <String, Object?>{
          'command': 'b.command',
          'params': <String, Object?>{},
        },
      ]);
    });

    test('refuses a value that is not JSON, naming its step', () async {
      await expectRefused(
        (EffectsEngine engine) => engine.run(<RunStep>[
          const RunStep('a.command'),
          RunStep('b.command', params: <String, Object?>{'x': Object()}),
        ]),
        'steps[1].params.x is not JSON: Object',
      );
    });

    test('a reply that is not a list is an internal failure', () async {
      await expectBadReply(
        (EffectsEngine engine) => engine.run(const <RunStep>[RunStep('a')]),
        <String, Object?>{},
        '`run`: the engine replied with an object where a list was expected',
      );
    });

    test('an object with a key that is not text is not an object', () async {
      await expectBadReply(
        (EffectsEngine engine) =>
            engine.props(layer: const ItemReference.number(1)),
        <Object?, Object?>{1: 2},
        '`props`: the engine replied with an object whose keys are not all '
        'text where an object was expected',
      );
    });

    test(
      'a map whose keys are text is an object, whatever its type arguments',
      () async {
        for (final Object reply in <Object>[
          // The reply as `dart:convert` reads it, which is what the engine's transport answers.
          jsonDecode('{"value": 1}') as Object,
          <dynamic, dynamic>{},
          <Object?, Object?>{'value': 1},
        ]) {
          final (EffectsEngine engine, _) = engineAnswering(reply);
          expect(
            await engine.get(path: 'p', layer: const ItemReference.number(1)),
            reply,
          );
        }
        await expectBadReply(
          (EffectsEngine engine) => engine.run(const <RunStep>[RunStep('a')]),
          <Object?, Object?>{'value': 1},
          '`run`: the engine replied with an object where a list was expected',
        );
      },
    );
  });

  group('props', () {
    test('sends every key it is given', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering(<String, Object?>{'properties': <Object?>[]});
      await engine.props(
        layer: const ItemReference.name('Title'),
        comp: const ItemReference.number(2),
        flat: true,
        time: 1.5,
        depth: 2,
      );
      expectSent(transport, (
        'props',
        <String, Object?>{
          'comp': 2,
          'layer': 'Title',
          'flat': true,
          'time': 1.5,
          'depth': 2,
        },
      ));
    });

    test('leaves out every key it is not given', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering(<String, Object?>{});
      await engine.props(layer: ItemReference.place(1));
      expectSent(transport, ('props', <String, Object?>{'layer': '#1'}));
    });

    test('sends a flat of false, which the caller named', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering(<String, Object?>{});
      await engine.props(layer: const ItemReference.number(1), flat: false);
      expectSent(transport, (
        'props',
        <String, Object?>{'layer': 1, 'flat': false},
      ));
    });

    test('refuses a time that is not a number, naming it', () async {
      await expectRefused(
        (EffectsEngine engine) => engine.props(
          layer: const ItemReference.number(1),
          time: double.nan,
        ),
        'time is not JSON: NaN',
      );
    });

    test('refuses an id no double holds, naming the layer', () async {
      await expectRefused(
        (EffectsEngine engine) =>
            engine.props(layer: const ItemReference.number(9007199254740993)),
        'layer is not JSON: no double holds 9007199254740993 exactly',
      );
    });

    test('a reply that is not an object is an internal failure', () async {
      await expectBadReply(
        (EffectsEngine engine) =>
            engine.props(layer: const ItemReference.number(1)),
        <Object?>[],
        '`props`: the engine replied with a list where an object was expected',
      );
    });
  });

  group('get', () {
    test('sends every key it is given', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering(<String, Object?>{'value': 1});
      final Map<String, Object?> reply = await engine.get(
        path: 'transform/opacity',
        layer: const ItemReference.name('Title'),
        comp: const ItemReference.number(4),
        time: 0.25,
      );
      expect(reply, <String, Object?>{'value': 1});
      expectSent(transport, (
        'get',
        <String, Object?>{
          'comp': 4,
          'layer': 'Title',
          'path': 'transform/opacity',
          'time': 0.25,
        },
      ));
    });

    test('leaves out the comp and the time it is not given', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering(<String, Object?>{});
      await engine.get(path: 'p', layer: const ItemReference.number(1));
      expectSent(transport, (
        'get',
        <String, Object?>{'layer': 1, 'path': 'p'},
      ));
    });

    test('a reply that is not an object is an internal failure', () async {
      await expectBadReply(
        (EffectsEngine engine) =>
            engine.get(path: 'p', layer: const ItemReference.number(1)),
        'text',
        '`get`: the engine replied with text where an object was expected',
      );
    });
  });

  group('set', () {
    test('sends every key it is given', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering(<String, Object?>{'value': 5});
      await engine.set(
        path: 'transform/position',
        layer: const ItemReference.name('Title'),
        comp: const ItemReference.number(4),
        value: const Vec2(1, 2),
        expression: 'time*90',
        time: 2,
      );
      expectSent(transport, (
        'set',
        <String, Object?>{
          'comp': 4,
          'layer': 'Title',
          'path': 'transform/position',
          'value': <Object?>[1.0, 2.0],
          'expression': 'time*90',
          'time': 2.0,
        },
      ));
    });

    test(
      'leaves out the value, the expression, the comp and the time',
      () async {
        final (EffectsEngine engine, RecordingTransport transport) =
            engineAnswering(<String, Object?>{});
        await engine.set(
          path: 'p',
          layer: const ItemReference.number(1),
          value: 0,
        );
        expectSent(transport, (
          'set',
          <String, Object?>{'layer': 1, 'path': 'p', 'value': 0},
        ));
        transport.requests.clear();
        await engine.set(
          path: 'p',
          layer: const ItemReference.number(1),
          expression: 'e',
        );
        expectSent(transport, (
          'set',
          <String, Object?>{'layer': 1, 'path': 'p', 'expression': 'e'},
        ));
      },
    );

    test('refuses a value that is not JSON, naming its path', () async {
      await expectRefused(
        (EffectsEngine engine) => engine.set(
          path: 'p',
          layer: const ItemReference.number(1),
          value: <String, Object?>{'a': Object()},
        ),
        'value.a is not JSON: Object',
      );
    });

    test('a reply that is not an object is an internal failure', () async {
      await expectBadReply(
        (EffectsEngine engine) =>
            engine.set(path: 'p', layer: const ItemReference.number(1)),
        null,
        '`set`: the engine replied with null where an object was expected',
      );
    });
  });

  group('timings', () {
    test('sends every key it is given', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering(<String, Object?>{'runs': 3});
      await engine.timings(
        comp: const ItemReference.name('Main'),
        time: 1.5,
        scale: 0.5,
        runs: 3,
        play: 10,
        gpu: true,
      );
      expectSent(transport, (
        'timings',
        <String, Object?>{
          'comp': 'Main',
          'time': 1.5,
          'scale': 0.5,
          'runs': 3,
          'play': 10,
          'gpu': true,
        },
      ));
    });

    test('sends nothing for a call with no arguments', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering(<String, Object?>{});
      await engine.timings();
      expectSent(transport, ('timings', <String, Object?>{}));
    });

    test('a reply that is not an object is an internal failure', () async {
      await expectBadReply(
        (EffectsEngine engine) => engine.timings(),
        3,
        '`timings`: the engine replied with a number where an object was expected',
      );
    });
  });

  group('replay', () {
    test('sends the script and the keepGoing it is given', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering(<String, Object?>{'ok': true});
      await engine.replay('{"command":"a.command"}', keepGoing: true);
      expectSent(transport, (
        'replay',
        <String, Object?>{
          'script': '{"command":"a.command"}',
          'keepGoing': true,
        },
      ));
    });

    test('leaves out a keepGoing it is not given', () async {
      final (EffectsEngine engine, RecordingTransport transport) =
          engineAnswering(<String, Object?>{});
      await engine.replay('s');
      expectSent(transport, ('replay', <String, Object?>{'script': 's'}));
    });

    test('a reply that is not an object is an internal failure', () async {
      await expectBadReply(
        (EffectsEngine engine) => engine.replay('s'),
        true,
        '`replay`: the engine replied with a bool where an object was expected',
      );
    });
  });

  group('mcp', () {
    test('passes the line as it is and answers the engine\'s line', () async {
      // Spaces around the message, so a line trimmed or rewritten on its way is told apart.
      const String line = ' {"jsonrpc":"2.0","id":1,"method":"ping"} ';
      final RecordingTransport transport = RecordingTransport(mcpReply: 'out');
      expect(await EffectsEngine(transport).mcp(line), 'out');
      expect(transport.lines, <String>[line]);
      expect(transport.requests, isEmpty);
    });

    test('answers null for a line that needs no reply', () async {
      expect(await EffectsEngine(RecordingTransport()).mcp('in'), isNull);
    });
  });

  group('mcpJson', () {
    const Map<String, Object?> message = <String, Object?>{
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'ping',
    };

    test('hands the message to the transport as it is, and answers the '
        'engine\'s reply decoded', () async {
      final RecordingTransport transport = RecordingTransport(
        mcpReply: '{"id":1,"result":{"ok":true}}',
      );
      expect(await EffectsEngine(transport).mcpJson(message), <String, Object?>{
        'id': 1,
        'result': <String, Object?>{'ok': true},
      });
      expect(transport.lines, <String>[
        '{"jsonrpc":"2.0","id":1,"method":"ping"}',
      ]);
      expect(transport.requests, isEmpty);
    });

    test('answers what the second parse makes of the reply', () async {
      final RecordingTransport transport = RecordingTransport(
        mcpReply: '{"result":{"text":"[1,2]"}}',
      );
      expect(
        await EffectsEngine(transport).mcpJson(
          message,
          thenParse: (Object? reply) => switch (reply) {
            {'result': {'text': final String text}} => jsonDecode(text),
            _ => fail('the reply $reply has another shape'),
          },
        ),
        <Object?>[1, 2],
      );
    });

    test('answers null for a message that needs no reply', () async {
      expect(
        await EffectsEngine(RecordingTransport()).mcpJson(message),
        isNull,
      );
    });

    test('refuses a message that is not JSON, naming where, before anything '
        'is sent', () async {
      await expectRefused(
        (EffectsEngine engine) => engine.mcpJson(<String, Object?>{
          'params': <Object?>[1, double.nan],
        }),
        'message.params[1] is not JSON: NaN',
      );
      // A transport that fails whatever it is handed is never handed it: the refusal is the
      // engine's own, and not the transport's failure.
      await expectLater(
        EffectsEngine(
          ThrowingTransport(const NotFoundException('d', message: 'not found')),
        ).mcpJson(Object()),
        throwsA(
          isA<InvalidParamsException>().having(
            (InvalidParamsException e) => e.message,
            'message',
            'message is not JSON: Object',
          ),
        ),
      );
    });
  });

  group('recovery', () {
    test('answers the report the transport gives, as it is', () async {
      const Recovery report = Recovery(
        removed: <String>['/c/out.mp4'],
        untouched: <String>['/c/kept.mp4'],
        refused: <RecoveryNote>[
          RecoveryNote(path: '/c/link', reason: 'a link'),
        ],
        failed: <RecoveryNote>[RecoveryNote(path: '/c/busy', reason: 'busy')],
        journal: <String>['one journal read'],
      );
      final RecordingTransport transport = RecordingTransport();
      transport.life.recovered = report;
      expect(await EffectsEngine(transport).recovery(), same(report));
      expect(transport.life.recoveries, 1);
      expect(transport.life.shutDowns, 0);
      expect(transport.requests, isEmpty);
      expect(transport.lines, isEmpty);
    });
  });

  group('shutDown', () {
    test('ends the engine through the transport, once, and asks it nothing '
        'else', () async {
      final RecordingTransport transport = RecordingTransport();
      await EffectsEngine(transport).shutDown();
      expect(transport.life.shutDowns, 1);
      expect(transport.life.hasEnded, isTrue);
      expect(transport.life.recoveries, 0);
      expect(transport.requests, isEmpty);
      expect(transport.lines, isEmpty);
    });
  });

  group('frames', () {
    /// Every form of the one call, each asked for with the same arguments.
    final Map<String, Future<Object?> Function(EffectsEngine, FrameArguments)>
    forms = <String, Future<Object?> Function(EffectsEngine, FrameArguments)>{
      'bytes': (EffectsEngine e, FrameArguments a) => e.frameBytes(
        comp: a.comp,
        time: a.time,
        frame: a.frame,
        maxSide: a.maxSide,
        scale: a.scale,
        transparent: a.transparent,
      ),
      'straight RGBA': (EffectsEngine e, FrameArguments a) => e.frameRgba(
        comp: a.comp,
        time: a.time,
        frame: a.frame,
        maxSide: a.maxSide,
        scale: a.scale,
        transparent: a.transparent,
      ),
      'PNG': (EffectsEngine e, FrameArguments a) => e.framePng(
        comp: a.comp,
        time: a.time,
        frame: a.frame,
        maxSide: a.maxSide,
        scale: a.scale,
        transparent: a.transparent,
      ),
      'image': (EffectsEngine e, FrameArguments a) async {
        final ui.Image image = await e.frameImage(
          comp: a.comp,
          time: a.time,
          frame: a.frame,
          maxSide: a.maxSide,
          scale: a.scale,
          transparent: a.transparent,
        );
        image.dispose();
        return null;
      },
    };

    /// The layout each form asks the transport for.
    const Map<String, FrameLayout> layouts = <String, FrameLayout>{
      'bytes': FrameLayout.bgra8Premultiplied,
      'straight RGBA': FrameLayout.rgba8Straight,
      'PNG': FrameLayout.png,
      'image': FrameLayout.bgra8Premultiplied,
    };

    test('every form is held to the layout it asks for', () {
      expect(layouts.keys, forms.keys);
    });

    for (final MapEntry<
          String,
          Future<Object?> Function(EffectsEngine, FrameArguments)
        >
        form
        in forms.entries) {
      group('as ${form.key}', () {
        test('asks the transport for its own layout', () async {
          final RecordingTransport transport = RecordingTransport();
          await form.value(EffectsEngine(transport), const FrameArguments());
          expect(transport.life.frameLayouts, <FrameLayout>[
            layouts[form.key]!,
          ]);
        });

        test('sends every key it is given, under the name the parent\'s '
            'SDKs send it by', () async {
          final RecordingTransport transport = RecordingTransport();
          await form.value(
            EffectsEngine(transport),
            const FrameArguments(
              comp: ItemReference.name('Title'),
              time: 1.5,
              frame: 45,
              maxSide: 540,
              scale: 0.5,
              transparent: true,
            ),
          );
          expect(written(transport.life.frames.single), <String, Object?>{
            'comp': 'Title',
            'time': 1.5,
            'frame': 45,
            'maxSide': 540,
            'scale': 0.5,
            'transparent': true,
          });
          expect(transport.requests, isEmpty, reason: 'a frame is no request');
        });

        test('leaves out every key it is not given', () async {
          final RecordingTransport transport = RecordingTransport();
          await form.value(EffectsEngine(transport), const FrameArguments());
          expect(written(transport.life.frames.single), <String, Object?>{});
        });

        test('sends a transparent of false, which the caller named, and a '
            'time of zero', () async {
          final RecordingTransport transport = RecordingTransport();
          await form.value(
            EffectsEngine(transport),
            const FrameArguments(time: 0, transparent: false),
          );
          expect(written(transport.life.frames.single), <String, Object?>{
            'time': 0.0,
            'transparent': false,
          });
        });
      });
    }

    test(
      'answers the frame the transport rendered, as the bytes it has',
      () async {
        final RecordingTransport transport = RecordingTransport();
        final FrameData frame = await EffectsEngine(transport).frameBytes();
        expect(frame, same(transport.life.frame));
      },
    );

    test('answers straight pixels in their own layout, and a PNG as the bytes '
        'of its file', () async {
      final RecordingTransport transport = RecordingTransport();
      final FrameData straight = await EffectsEngine(transport).frameRgba();
      expect(straight.layout, FrameLayout.rgba8Straight);
      expect(straight.bytes, transport.life.frame.bytes);
      expect(
        await EffectsEngine(transport).framePng(),
        transport.life.frame.bytes,
      );
    });

    group('through the generic call', () {
      test(
        'sends the parameters as they are, and the layout it is given',
        () async {
          final RecordingTransport transport = RecordingTransport();
          const Map<String, Object?> params = <String, Object?>{
            'template': 'Card',
            'values': <String, Object?>{'Name': 'Sam'},
            'frame': <String, Object?>{'time': 0},
          };
          for (final FrameLayout layout in FrameLayout.values) {
            final FrameData frame = await EffectsEngine(transport)
                .frame(params, layout);
            expect(frame.layout, layout);
          }
          expect(transport.life.frames, everyElement(params));
          expect(transport.life.frameLayouts, FrameLayout.values);
          expect(transport.requests, isEmpty, reason: 'a frame is no request');
        },
      );

      test(
        'refuses what is not JSON, naming where, and sends nothing',
        () async {
          final RecordingTransport transport = RecordingTransport();
          await expectLater(
            EffectsEngine(transport).frame(<String, Object?>{
              'values': <String, Object?>{'when': DateTime(2000)},
            }, FrameLayout.png),
            throwsA(
              isA<InvalidParamsException>().having(
                (InvalidParamsException e) => e.message,
                'message',
                'params.values.when is not JSON: DateTime',
              ),
            ),
          );
          expect(transport.life.frames, isEmpty);
        },
      );
    });

    test('answers an image of the size the transport rendered', () async {
      final RecordingTransport transport = RecordingTransport();
      final ui.Image image = await EffectsEngine(transport).frameImage();
      addTearDown(image.dispose);
      expect((image.width, image.height), (1, 1));
    });
  });

  group('export', () {
    Future<StandInJob> started(
      Future<EngineJob> Function(EffectsEngine engine) start,
    ) async {
      final RecordingTransport transport = RecordingTransport();
      final EngineJob job = await start(EffectsEngine(transport));
      expect(job, same(transport.life.jobs.single));
      expect(job.method, 'export');
      expect(transport.requests, isEmpty, reason: 'an export is a job');
      return job as StandInJob;
    }

    test('sends the composition, the file and the format\'s word', () async {
      final StandInJob job = await started(
        (EffectsEngine e) => e.export(
          comp: const ItemReference.number(3),
          output: '/c/out.mp4',
          format: RenderQueueAddFormat.h264,
        ),
      );
      expect(written(job.params), <String, Object?>{
        'comp': 3,
        'output': '/c/out.mp4',
        'format': 'h264',
      });
    });

    test('leaves out the composition and the format it is not given', () async {
      final StandInJob job = await started(
        (EffectsEngine e) => e.export(output: '/c/out.mov'),
      );
      expect(written(job.params), <String, Object?>{'output': '/c/out.mov'});
    });

    test('carries the request\'s other keys, which never replace a typed one '
        'and are not lost to a typed one left out', () async {
      final StandInJob job = await started(
        (EffectsEngine e) => e.export(
          output: '/c/typed.mp4',
          extra: <String, Object?>{
            'output': '/c/stray.mp4',
            'comp': 7,
            'start': 1.5,
            'bitrate': 4000000,
          },
        ),
      );
      expect(written(job.params), <String, Object?>{
        'output': '/c/typed.mp4',
        'comp': 7,
        'start': 1.5,
        'bitrate': 4000000,
      });
    });

    test('refuses a value that is not JSON, naming its place, and starts '
        'nothing', () async {
      final RecordingTransport transport = RecordingTransport();
      await expectLater(
        EffectsEngine(transport).export(
          output: '/c/out.mp4',
          extra: <String, Object?>{'start': Object()},
        ),
        throwsA(refusedArgument('extra.start is not JSON: Object')),
      );
      expect(transport.life.jobs, isEmpty);
    });

    test('is answered by the engine\'s own typed failure, and its progress and '
        'cancel are the job\'s', () async {
      final StandInJob job = await started(
        (EffectsEngine e) => e.export(output: '/c/out.mp4'),
      );
      final List<Progress> heard = <Progress>[];
      job.progress.listen(heard.add);
      job.report(1, 2);
      expect(heard, const <Progress>[Progress(done: 1, total: 2)]);
      const CommandFailedException failure = CommandFailedException(
        'export',
        'no such composition',
        message: 'export: no such composition',
      );
      job.fail(failure);
      await expectLater(job.result, throwsA(same(failure)));
      final EngineJob cancelled = await EffectsEngine(RecordingTransport())
          .export(output: '/c/b.mp4');
      await cancelled.cancel();
      await expectLater(cancelled.result, throwsA(isA<CancelledException>()));
    });
  });

  group('a failure of the transport reaches the caller unchanged', () {
    for (final MapEntry<String, Future<Object?> Function(EffectsEngine)> call
        in everyCall.entries) {
      for (final CraftException failure in everyKind) {
        test('${call.key}: ${failure.runtimeType}', () async {
          final EffectsEngine engine = EffectsEngine(
            RecordingTransport(failure: failure),
          );
          await expectLater(call.value(engine), throwsA(same(failure)));
        });
      }
    }
  });

  group('a transport that throws at once fails the future, not the call', () {
    for (final MapEntry<String, Future<Object?> Function(EffectsEngine)> call
        in everyCall.entries) {
      test(call.key, () async {
        const CraftException failure = NotFoundException(
          'd',
          message: 'not found',
        );
        final Future<Object?> answer = call.value(
          EffectsEngine(ThrowingTransport(failure)),
        );
        await expectLater(answer, throwsA(same(failure)));
      });
    }
  });
}
