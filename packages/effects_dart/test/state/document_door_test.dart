// When the document reads: after every call an app makes through its door that can change it,
// one round, with the reads in the decided order.

import 'dart:async';
import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:effects_dart/src/state/document_door.dart';
import 'package:effects_dart/src/state/round_line.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/recorded_engine.dart';
import '../support/recording_transport.dart';
import '../support/reply_changes.dart';

/// A round with no listener, as the line it is.
const String eagerLine =
    '[{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"command_run",'
    '"arguments":{"id":"jobs.list","params":{}}}},'
    '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_state",'
    '"arguments":{}}},'
    '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"history",'
    '"arguments":{}}}]';

void main() {
  late Harness h;

  setUp(() => h = Harness()..answerRecordedEdits());

  tearDown(() => h.expectAllAnswered());

  /// The lines the transport was sent that are rounds, and not the app's own line.
  List<String> rounds() => <String>[
    for (final String line in h.transport.lines)
      if (line != setOpacityLine) line,
  ];

  group('a call an app makes that can change the document is followed by one '
      'round, the jobs first', () {
    test('a line the engine\'s recordings change the document with', () async {
      await h.document.engine.mcp(setOpacityLine);
      await settle();
      expect(rounds(), <String>[eagerLine]);
    });

    test('the way in for a call that does not go through the engine', () async {
      DocumentDoor.of(h.document).changeAnswered();
      await settle();
      expect(rounds(), <String>[eagerLine]);
    });

    test('a line handed over as JSON, which is a line all the same: it '
        'reaches the transport as that line, and the door answers what the '
        'second parse made of the reply', () async {
      final Object? answer = await DocumentDoor.of(h.document).mcpJson(
        jsonDecode(setOpacityLine),
        thenParse: (Object? reply) => <Object?>['parsed', reply],
      );
      expect(answer, <Object?>[
        'parsed',
        jsonDecode(recorded('b2facts.stale.1.set_property')),
      ]);
      await settle();
      expect(h.transport.lines, <String>[setOpacityLine, eagerLine]);
    });

    test(
      'a call that fails, since what it did before it failed stays done',
      () async {
        h.transport
          ..holdLines = true
          ..failure = const CommandFailedException(
            'a.command',
            'no',
            step: 1,
            message: 'a.command: no (step 1)',
          );
        await expectLater(
          h.document.engine.run(const <RunStep>[RunStep('a'), RunStep('b')]),
          throwsA(isA<CommandFailedException>()),
        );
        await settle();
        expect(rounds(), <String>[eagerLine]);
        h.transport
          ..failure = null
          ..answerHeld();
        await settle();
        expect(h.document.error.value, isNull);
      },
    );

    test('a line that fails', () async {
      h.transport.failure = const InternalErrorException('d', message: 'm');
      await expectLater(
        h.document.engine.mcp(setOpacityLine),
        throwsA(isA<InternalErrorException>()),
      );
      await settle();
      expect(rounds(), <String>[eagerLine]);
    });

    // The engine makes a template's instance in the document before it renders the instance's frame,
    // and a key this package does not know may be another such way.
    const Map<String, Map<String, Object?>> changingFrames =
        <String, Map<String, Object?>>{
          'a template\'s': <String, Object?>{
            'template': 'Card.ectemplate',
            'values': <String, Object?>{'Name': 'Sam'},
            'frame': <String, Object?>{'time': 0},
          },
          'a template\'s with no more than its file': <String, Object?>{
            'template': 'Card.ectemplate',
          },
          'one asked for with a key no typed frame call sends':
              <String, Object?>{'time': 0, 'later': 1},
        };
    changingFrames.forEach((String name, Map<String, Object?> params) {
      final Map<String, Future<void> Function()> forms =
          <String, Future<void> Function()>{
            for (final FrameLayout layout in FrameLayout.values)
              layout.name: () => h.document.engine.frame(params, layout),
            'image': () async =>
                (await DocumentDoor.of(h.document).frameImage(params))
                    .dispose(),
          };
      forms.forEach((String form, Future<void> Function() frame) {
        test('a frame, $name, as $form, failed or not', () async {
          await frame();
          await settle();
          expect(h.transport.life.frames, <Map<String, Object?>>[params]);
          expect(rounds(), <String>[eagerLine]);
          h.transport
            ..holdLines = true
            ..failure = const InternalErrorException('d', message: 'm');
          await expectLater(frame(), throwsA(isA<InternalErrorException>()));
          await settle();
          expect(rounds(), <String>[eagerLine, eagerLine]);
          h.transport
            ..failure = null
            ..answerHeld();
          await settle();
        });
      });
    });
  });

  group('a call is followed by one round where the engine\'s surface marks '
      'what it calls as able to change the document, and by none where it '
      'marks it as changing nothing, answered or failed', () {
    /// What a call this group makes fails with, while [failing] says so.
    const InternalErrorException refused = InternalErrorException(
      'd',
      message: 'm',
    );
    bool failing = false;

    setUp(() {
      failing = false;
      h.transport.answerRequest = (String method, _) {
        if (failing) {
          throw refused;
        }
        return method == EngineMethods.run ? <Object?>[] : <String, Object?>{};
      };
    });

    /// Has the transport answer each of [own], the lines a test sends, with an empty batch, or
    /// fail it while [failing] says so, and every round's line as the stand-in engine does.
    void answerOwn(List<String> own) => h.transport.answerLine = (String sent) {
      if (!own.contains(sent)) {
        return h.engine.answer(sent);
      }
      if (failing) {
        throw refused;
      }
      return '[]';
    };

    /// Expects [call] to be followed by one round where [changes], and by none otherwise, both
    /// when it is answered and when it fails: the lines sent from here on that are not [own].
    Future<void> expectRounds(
      Future<Object?> Function() call, {
      required bool changes,
      List<String> own = const <String>[],
    }) async {
      final int from = h.transport.lines.length;
      List<String> rounds() => <String>[
        for (final String line in h.transport.lines.skip(from))
          if (!own.contains(line)) line,
      ];
      await call();
      await settle();
      expect(rounds(), changes ? <String>[eagerLine] : isEmpty);
      failing = true;
      await expectLater(call(), throwsA(same(refused)));
      failing = false;
      await settle();
      expect(
        rounds(),
        changes ? <String>[eagerLine, eagerLine] : isEmpty,
        reason: 'after a failure',
      );
    }

    /// Whether the engine's surface marks [method] as able to change the document.
    bool methodChanges(String method) =>
        !EngineMethods.changingNothing.contains(method);

    /// Whether the engine's surface marks [tool] as able to change the document.
    bool toolChanges(String tool) =>
        !EngineTools.changingNothing.contains(tool);

    /// A tool the engine's surface marks as changing nothing, which the tests of a line call.
    final String aReadingTool = EngineTools.all.firstWhere(
      (String tool) => !toolChanges(tool),
    );

    test('the marks hold both kinds, of methods and of tools, so the tests '
        'below hold both', () {
      expect(EngineMethods.all.where(methodChanges), isNotEmpty);
      expect(
        EngineMethods.all.where((String method) => !methodChanges(method)),
        isNotEmpty,
      );
      expect(EngineTools.all.where(toolChanges), isNotEmpty);
      expect(
        EngineTools.all.where((String tool) => !toolChanges(tool)),
        isNotEmpty,
      );
    });

    for (final String method in EngineMethods.all) {
      final String marked = methodChanges(method)
          ? 'able to change the document'
          : 'changing nothing';
      if (EngineMethods.reportingProgress.contains(method)) {
        test('`$method`, marked as $marked, through a job', () async {
          // A job's start answers once it is under way; its end is the document's to follow.
          await h.document.engine.job(
            method,
            const <String, Object?>{},
            systemHeld: true,
          );
          await settle();
          expect(h.transport.life.jobs.single.method, method);
          expect(h.transport.life.jobs.single.startedHeld, isTrue);
          expect(
            h.transport.lines,
            methodChanges(method) ? <String>[eagerLine] : isEmpty,
          );
        });
      } else {
        test('`$method`, marked as $marked, through a request', () async {
          await expectRounds(
            () => h.document.engine.request(method),
            changes: methodChanges(method),
          );
          expect(
            <String>[for (final Sent sent in h.transport.requests) sent.method],
            <String>[method, method],
          );
        });
      }
    }

    final Map<String, Future<Object?> Function(EffectsEngine)> typed =
        <String, Future<Object?> Function(EffectsEngine)>{
          'exec': (EffectsEngine e) => e.exec('a.command'),
          'run': (EffectsEngine e) => e.run(const <RunStep>[RunStep('a')]),
          'props': (EffectsEngine e) =>
              e.props(layer: const ItemReference.number(1)),
          'get': (EffectsEngine e) =>
              e.get(path: 'p', layer: const ItemReference.number(1)),
          'set': (EffectsEngine e) =>
              e.set(path: 'p', layer: const ItemReference.number(1), value: 1),
          'timings': (EffectsEngine e) => e.timings(),
          'replay': (EffectsEngine e) => e.replay('s'),
        };
    typed.forEach((String name, Future<Object?> Function(EffectsEngine) call) {
      test('the typed `$name`, by the mark of the method it sends', () async {
        final RecordingTransport probe = RecordingTransport(
          answerRequest: h.transport.answerRequest,
        );
        await call(EffectsEngine(probe));
        await expectRounds(
          () => call(h.document.engine),
          changes: methodChanges(probe.requests.single.method),
        );
      });
    });

    for (final String tool in EngineTools.all) {
      final String marked = toolChanges(tool)
          ? 'able to change the document'
          : 'changing nothing';
      test('`$tool`, marked as $marked, through a line, a batch of one as '
          'JSON and a call as JSON', () async {
        final List<Object?> message = roundMessage(<ToolCall>[
          ToolCall(tool, const <String, Object?>{}),
        ]);
        final List<String> own = <String>[
          jsonEncode(message),
          jsonEncode(message.single),
        ];
        answerOwn(own);
        for (final Future<Object?> Function() call
            in <Future<Object?> Function()>[
              () => h.document.engine.mcp(own.first),
              () => h.document.engine.mcpJson(message),
              () => h.document.engine.mcpJson(message.single),
            ]) {
          await expectRounds(call, changes: toolChanges(tool), own: own);
        }
      });
    }

    /// A line that calls [tools] in order.
    String lineOf(Iterable<String> tools) => jsonEncode(
      roundMessage(<ToolCall>[
        for (final String tool in tools)
          ToolCall(tool, const <String, Object?>{}),
      ]),
    );

    test('a line that calls tools of both marks changes the document, and one '
        'that calls only tools that change nothing does not', () async {
      final Iterable<String> reading = EngineTools.all.where(
        (String tool) => !toolChanges(tool),
      );
      final List<String> own = <String>[
        lineOf(reading),
        lineOf(<String>[...reading, EngineTools.all.firstWhere(toolChanges)]),
      ];
      answerOwn(own);
      await expectRounds(
        () => h.document.engine.mcp(own.first),
        changes: false,
        own: own,
      );
      await expectRounds(
        () => h.document.engine.mcp(own.last),
        changes: true,
        own: own,
      );
    });

    test(
      'a line that calls no tool, or not tools alone, or is no JSON, is '
      'taken to change the document, since nothing tells what it does',
      () async {
        final List<String> own = <String>[
          '{"jsonrpc":"2.0","id":1,"method":"tools/list"}',
          jsonEncode(<Object?>[
            ...roundMessage(<ToolCall>[
              ToolCall(aReadingTool, const <String, Object?>{}),
            ]),
            <String, Object?>{'jsonrpc': '2.0', 'id': 2, 'method': 'ping'},
          ]),
          '[]',
          'not json',
        ];
        answerOwn(own);
        for (final String line in own) {
          await expectRounds(
            () => h.document.engine.mcp(line),
            changes: true,
            own: own,
          );
        }
      },
    );

    test(
      'a line of more bytes than a line the core decodes on the UI isolate '
      'is taken to change the document, whatever it calls, and one of as '
      'many bytes is read, whether its characters are a byte each or more',
      () async {
        /// A line that calls [aReadingTool] padded to [bytes] of UTF-8 with [filler], and with `x`
        /// for what the bytes of [filler] do not divide.
        String padded(int bytes, String filler) {
          final int over =
              bytes -
              utf8.encode(lineOf(<String>[aReadingTool])).length -
              '"pad":""'.length;
          final int each = utf8.encode(filler).length;
          return jsonEncode(
            roundMessage(<ToolCall>[
              ToolCall(aReadingTool, <String, Object?>{
                'pad': filler * (over ~/ each) + 'x' * (over % each),
              }),
            ]),
          );
        }

        // A character of three bytes makes a line of fewer characters than bytes: a bound weighed
        // in characters would read here a line the core would not read on that isolate.
        for (final (String filler, bool fewerCharacters) in <(String, bool)>[
          ('x', false),
          ('\u4e00', true),
        ]) {
          final List<String> own = <String>[
            padded(mcpLineInlineLimit, filler),
            padded(mcpLineInlineLimit + 1, filler),
          ];
          expect(
            <(int, bool)>[
              for (final String line in own)
                (
                  utf8.encode(line).length,
                  line.length < utf8.encode(line).length,
                ),
            ],
            <(int, bool)>[
              (mcpLineInlineLimit, fewerCharacters),
              (mcpLineInlineLimit + 1, fewerCharacters),
            ],
            reason: filler,
          );
          answerOwn(own);
          await expectRounds(
            () => h.document.engine.mcp(own.first),
            changes: false,
            own: own,
          );
          await expectRounds(
            () => h.document.engine.mcp(own.last),
            changes: true,
            own: own,
          );
        }
      },
    );
  });

  group('no round follows', () {
    final Map<String, Future<Object?> Function(EffectsEngine)> frames =
        <String, Future<Object?> Function(EffectsEngine)>{
          'frameBytes': (EffectsEngine e) => e.frameBytes(),
          'frameRgba': (EffectsEngine e) => e.frameRgba(),
          'framePng': (EffectsEngine e) => e.framePng(),
          'frame': (EffectsEngine e) =>
              e.frame(const <String, Object?>{}, FrameLayout.png),
          'frameImage': (EffectsEngine e) async =>
              (await e.frameImage()).dispose(),
          'frame, with every key a typed call sends': (EffectsEngine e) async {
            final RecordingTransport typed = RecordingTransport();
            await EffectsEngine(typed).frameBytes(
              comp: const ItemReference.number(1),
              time: 1,
              frame: 2,
              maxSide: 3,
              scale: 0.5,
              transparent: true,
            );
            return e.frame(typed.life.frames.single, FrameLayout.png);
          },
        };
    frames.forEach((
      String name,
      Future<Object?> Function(EffectsEngine) frame,
    ) {
      test('$name, a frame the engine renders and leaves the document as it '
          'was, failed or not', () async {
        await frame(h.document.engine);
        await settle();
        expect(h.transport.life.frames, hasLength(1));
        expect(h.transport.requests, isEmpty);
        expect(h.transport.lines, isEmpty);
        h.transport.failure = const InternalErrorException('d', message: 'm');
        await expectLater(
          frame(h.document.engine),
          throwsA(isA<InternalErrorException>()),
        );
        await settle();
        expect(h.transport.life.frames, hasLength(2));
        expect(h.transport.lines, isEmpty);
      });
    });

    test('the way in, told of a call that changes nothing', () async {
      DocumentDoor.of(h.document).readAnswered();
      await settle();
      expect(h.transport.lines, isEmpty);
    });

    test('a call refused before anything is sent', () async {
      await expectLater(
        h.document.engine.exec(
          'a.command',
          params: <String, Object?>{'when': DateTime(2026)},
        ),
        throwsA(isA<InvalidParamsException>()),
      );
      await settle();
      expect(h.transport.requests, isEmpty);
      expect(h.transport.lines, isEmpty);
    });

    test('a round, whose own reads are no call of an app', () async {
      final Calls project = Calls(h.document.project);
      final Calls layers = Calls(h.document.composition(1).layers);
      await settle();
      await h.document.refresh();
      await settle();
      expect(
        h.transport.lines,
        hasLength(2),
        reason: 'the two that were asked',
      );
      expect((project.count, layers.count), (1, 1));
    });
  });

  group('a round reads', () {
    test('each listened slice after the jobs, the state and the history: the '
        'project, then each composition, layer and property', () async {
      h.engine
        ..layer(treeAtThePlayhead, comp: 1, depth: 1)
        ..property(
          recorded('facts.same.2.get_property'),
          comp: 1,
          path: 'transform/position',
        )
        ..composition(asComposition(recorded('facts.fields.2.get_comp'), 177));
      // Asked for in another order than a round reads them in.
      final LayerSlices layer = h.document.composition(1).layer(91);
      final List<Calls> listeners = <Calls>[
        Calls(layer.property('transform/position')),
        Calls(layer.properties()),
        Calls(h.document.composition(177).workArea),
        Calls(h.document.composition(1).layers),
        Calls(h.document.compositions),
      ];
      await settle();
      expect(h.rounds, <List<String>>[
        <String>[
          ...eagerReads,
          'get_project {}',
          'get_comp {"comp":177}',
          'get_comp {"comp":1}',
          'get_layer {"comp":1,"layer":"@91","depth":1}',
          'get_property {"comp":1,"layer":"@91","path":"transform/position"}',
        ],
      ]);
      expect(
        listeners.map((Calls calls) => calls.count),
        everyElement(1),
        reason: 'each was read',
      );
    });

    test('the project while a slice that holds an id is listened to, though '
        'nobody listens to the project', () async {
      final Calls workArea = Calls(h.document.composition(1).workArea);
      await settle();
      expect(h.rounds.single, <String>[
        ...eagerReads,
        'get_project {}',
        'get_comp {"comp":1}',
      ]);
      workArea.stop();
    });

    test('nothing for a slice nobody listens to', () async {
      // Asked for, and never listened to.
      h.document.project;
      h.document.composition(1).layers;
      h.document.composition(1).layer(91).property('transform/position');
      h.document.composition(1).layer(91).properties(depth: 2);
      await h.document.refresh();
      expect(h.transport.lines, <String>[eagerLine]);
    });

    test('a slice no more once its last listener has left', () async {
      final Calls project = Calls(h.document.project);
      final Calls second = Calls(h.document.project);
      await settle();
      project.stop();
      await h.document.refresh();
      expect(h.rounds.last, <String>[...eagerReads, 'get_project {}']);
      second.stop();
      await h.document.refresh();
      expect(h.rounds.last, eagerReads);
    });
  });

  group('the first listener of a slice starts its read', () {
    test('with a round of its own', () async {
      final Calls compositions = Calls(h.document.compositions);
      await settle();
      expect(h.rounds, <List<String>>[
        <String>[...eagerReads, 'get_project {}'],
      ]);
      expect(compositions.count, 1);
      expect(h.document.compositions.value!.compositions, hasLength(2));
    });

    test('and listeners that come together share one round', () async {
      Calls(h.document.project);
      Calls(h.document.selection);
      Calls(h.document.composition(1).settings);
      await settle();
      expect(h.transport.lines, hasLength(1));
    });

    test('but a slice that already holds what the last round read asks for '
        'none', () async {
      await h.document.refresh();
      expect(h.document.playhead.value, isNotNull);
      Calls(h.document.playhead);
      Calls(h.document.selection);
      await settle();
      expect(h.transport.lines, hasLength(1));
    });
  });

  group('refresh', () {
    test('asks for a round and completes when it has ended, saying that it '
        'made every read', () async {
      h.transport.holdLines = true;
      final List<RefreshOutcome> ended = <RefreshOutcome>[];
      unawaited(h.document.refresh().then(ended.add));
      await settle();
      expect(h.transport.lines, <String>[eagerLine]);
      expect(ended, isEmpty);
      h.transport.answerHeld();
      await settle();
      expect(ended, <RefreshOutcome>[RefreshOutcome.readEverything]);
      expect(h.document.activeComposition.value!.active, 1);
    });

    test('completes though the round failed: it made every read, and the '
        'failure is the document\'s', () async {
      h.transport.failure = const IoException('gone', message: 'gone');
      expect(await h.document.refresh(), RefreshOutcome.readEverything);
      expect(h.document.error.value, isA<IoException>());
    });

    test(
      'says that everything was read inside a burst too, when nothing is '
      'over the length: a burst keeps back those slices and no other',
      () async {
        final Completer<void> ends = Completer<void>();
        unawaited(h.document.burst(() => ends.future));
        final Calls layers = Calls(h.document.composition(1).layers);
        expect(await h.document.refresh(), RefreshOutcome.readEverything);
        expect(layers.count, 1);
        ends.complete();
        await settle();
      },
    );

    test('says that the document was disposed of to whoever waited when it '
        'was, and to whoever asks afterwards', () async {
      h.transport.holdLines = true;
      final List<RefreshOutcome> ended = <RefreshOutcome>[];
      unawaited(h.document.refresh().then(ended.add));
      await settle();
      expect(h.transport.held, hasLength(1), reason: 'its round is in flight');
      await h.document.dispose();
      await settle();
      expect(ended, <RefreshOutcome>[RefreshOutcome.disposed]);
      // The round's line is answered after all, and tells nobody anything else.
      h.transport.answerHeld();
      await settle();
      expect(ended, hasLength(1));
      expect(await h.document.refresh(), RefreshOutcome.disposed);
      expect(h.transport.lines, hasLength(1));
    });
  });

  group('a burst of calls', () {
    test('makes one round in flight and one queued, and ends with every '
        'listened slice read after the last call was answered', () async {
      final DocumentSlice<CompositionLayers> layers = h.document
          .composition(1)
          .layers;
      final Calls layerCalls = Calls(layers);
      final Calls projectCalls = Calls(h.document.project);
      await settle();
      expect(h.transport.lines, hasLength(1));

      h.transport.holdLines = true;
      for (int call = 0; call < 100; call++) {
        if (call == 99) {
          // What the last call did: a layer more.
          h.engine
            ..composition(recorded('facts2.ids_reuse.3.get_comp'))
            ..project(recorded('facts2.ids_reuse.2.get_project'));
        }
        await h.document.engine.exec('a.command');
        await settle();
        expect(h.transport.held, hasLength(1), reason: 'one round in flight');
        expect(h.transport.lines, hasLength(2));
      }
      h.transport.answerHeld();
      await settle();
      expect(h.transport.lines, hasLength(3), reason: 'the one queued');
      expect(h.transport.held, hasLength(1));
      h.transport.answerHeld();
      await settle();
      expect(h.transport.lines, hasLength(3), reason: 'and no more');
      expect(h.transport.held, isEmpty);

      expect(
        h.transport.order.lastIndexOf(RecordingTransport.lineSent),
        greaterThan(
          h.transport.order.lastIndexOf(RecordingTransport.requestSent),
        ),
        reason: 'the last round started after the last call',
      );
      expect(h.rounds.last, <String>[
        ...eagerReads,
        'get_project {}',
        'get_comp {"comp":1}',
      ]);
      expect(layers.value!.layers.first.name, 'R1');
      expect(layers.value!.layers, hasLength(8));
      expect(h.document.project.value!.items.first.layerCount, 8);
      expect((layerCalls.count, projectCalls.count), (2, 2));
    });
  });

  test(
    'after dispose no round starts, and a refresh completes at once',
    () async {
      final Calls project = Calls(h.document.project);
      await settle();
      h.transport.holdLines = true;
      unawaited(h.document.engine.exec('a.command'));
      await settle();
      expect(h.transport.held, hasLength(1));
      h.engine.project(
        savedAt(recorded('facts.fields.1.get_project'), 'saved.ecproj'),
      );
      await h.document.dispose();
      h.transport.answerHeld();
      await settle();
      await h.document.engine.exec('a.command');
      expect(
        await h.document.refresh(),
        RefreshOutcome.disposed,
        reason: 'nothing is read',
      );
      await settle();
      expect(h.transport.lines, hasLength(2));
      expect(
        project.count,
        1,
        reason: 'nobody was told of the round in flight',
      );
      expect(h.document.project.value!.path, isNull);
    },
  );

  group('the door hands back what the transport answers', () {
    test(
      'a reply as it came, and a line that needs no reply as none',
      () async {
        h.transport.reply = <String, Object?>{'layer': 370};
        expect(await h.document.engine.exec('a.command'), <String, Object?>{
          'layer': 370,
        });
        h.transport.answerLine = (String line) =>
            line.startsWith('[') ? h.engine.answer(line) : null;
        expect(
          await h.document.engine.mcp(
            '{"jsonrpc":"2.0","method":"notifications/x"}',
          ),
          isNull,
        );
        await settle();
        expect(h.document.error.value, isNull);
      },
    );

    test('and fails with what it failed with', () async {
      const GpuException failure = GpuException('d', message: 'm');
      h.transport.failure = failure;
      await expectLater(
        h.document.engine.set(path: 'p', layer: const ItemReference.number(1)),
        throwsA(same(failure)),
      );
      await expectLater(
        h.document.engine.get(path: 'p', layer: const ItemReference.number(1)),
        throwsA(same(failure)),
      );
      await settle();
      expect(h.transport.lines, hasLength(1), reason: 'the set asked for one');
    });
  });

  group('what a slice holds is what the last round read, or nothing', () {
    test('a slice no round reads any more holds nothing, rather than what it '
        'last read', () async {
      final Calls project = Calls(h.document.project);
      final Calls compositions = Calls(h.document.compositions);
      await settle();
      project.stop();
      compositions.stop();
      expect(h.document.project.value, isNotNull, reason: 'no round since');
      await h.document.refresh();
      expect(h.rounds.last, eagerReads);
      expect(h.document.project.value, isNull);
      expect(h.document.compositions.value, isNull);
      expect(h.document.project.isClosed, isFalse);
      // It is read again for whoever listens.
      Calls(h.document.project);
      await settle();
      expect(h.document.project.value, isNotNull);
    });

    test('a slice of a composition that is being read holds what the last '
        'round read from the start, and asks for no round', () async {
      final CompositionSlices composition = h.document.composition(1);
      Calls(composition.layers);
      await settle();
      expect(h.transport.lines, hasLength(1));
      expect(composition.workArea.value, const WorkArea(start: 0, end: 10));
      expect(composition.settings.value!.width, 1920);
      expect(composition.layer(91).row.value!.name, 'L0_3');
      final Calls row = Calls(composition.layer(91).row);
      Calls(composition.workArea);
      Calls(composition.settings);
      await settle();
      expect(h.transport.lines, hasLength(1));
      expect(row.count, 0);
    });

    test('listening to a slice\'s error alone starts no read', () async {
      Calls(h.document.project.error);
      Calls(h.document.composition(1).layers.error);
      Calls(h.document.error);
      await settle();
      expect(h.transport.lines, isEmpty);
    });
  });

  group('a call made through the way in', () {
    test(
      'is followed by one round when it is answered, and is unanswered until '
      'then',
      () async {
        final DocumentDoor door = DocumentDoor.of(h.document);
        final Completer<int> call = Completer<int>();
        expect(door.isChangeUnanswered, isFalse);
        final Future<int> made = door.changing(() => call.future);
        await settle();
        expect(door.isChangeUnanswered, isTrue);
        expect(h.transport.lines, isEmpty, reason: 'nothing is answered yet');
        call.complete(7);
        expect(await made, 7);
        await settle();
        expect(door.isChangeUnanswered, isFalse);
        expect(h.transport.lines, <String>[eagerLine]);
      },
    );

    test(
      'is followed by one round when it fails, with what it failed with',
      () async {
        final DocumentDoor door = DocumentDoor.of(h.document);
        const GpuException failure = GpuException('d', message: 'm');
        await expectLater(
          door.changing<void>(() async => throw failure),
          throwsA(same(failure)),
        );
        await settle();
        expect(door.isChangeUnanswered, isFalse);
        expect(h.transport.lines, <String>[eagerLine]);
      },
    );

    test('as a burst is open until it ends, with a value or an error, is '
        'counted apart from a call, and is followed by one round', () async {
      final DocumentDoor door = DocumentDoor.of(h.document);
      final Completer<int> ends = Completer<int>();
      expect((door.isBurstOpen, door.isChangeUnanswered), (false, false));
      final Future<int> burst = door.burst(() => ends.future);
      final Future<void> failing = door.burst<void>(
        () async => throw const GpuException('d', message: 'm'),
      );
      expect((door.isBurstOpen, door.isChangeUnanswered), (true, false));
      await expectLater(failing, throwsA(isA<GpuException>()));
      await settle();
      expect(door.isBurstOpen, isTrue, reason: 'the other is open still');
      expect(h.transport.lines, <String>[eagerLine]);
      ends.complete(7);
      expect(await burst, 7);
      await settle();
      expect((door.isBurstOpen, door.isChangeUnanswered), (false, false));
      expect(h.transport.lines, <String>[eagerLine, eagerLine]);
    });

    test('counts each call of the engine that can change the document while it '
        'is unanswered, and none of the bridge\'s own reads', () async {
      final DocumentDoor door = DocumentDoor.of(h.document);
      h.transport
        ..holdRequests = true
        ..holdLines = true;
      unawaited(h.document.engine.props(layer: const ItemReference.number(1)));
      await settle();
      expect(door.isChangeUnanswered, isFalse);
      unawaited(h.document.engine.exec('a.command'));
      unawaited(h.document.engine.mcp(setOpacityLine));
      await settle();
      expect(door.isChangeUnanswered, isTrue);
      h.transport
        ..answerHeldRequest()
        ..answerHeldRequest();
      await settle();
      expect(door.isChangeUnanswered, isTrue, reason: 'the line is unanswered');
      h.transport.answerHeld();
      await settle();
      expect(door.isChangeUnanswered, isFalse);
      while (h.transport.held.isNotEmpty) {
        h.transport.answerHeld();
        await settle();
      }
    });
  });
}
