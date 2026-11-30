// When the document reads: after every call an app makes through its door that can change it,
// one round, with the reads in the decided order.

import 'dart:async';
import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_door.dart';
import 'package:effects_dart/src/state/document_jobs.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/expectations.dart';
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
    final Map<String, Future<Object?> Function(EffectsEngine)> calls =
        <String, Future<Object?> Function(EffectsEngine)>{
          'exec': (EffectsEngine e) => e.exec('a.command'),
          'run': (EffectsEngine e) => e.run(const <RunStep>[RunStep('a')]),
          'set': (EffectsEngine e) =>
              e.set(path: 'p', layer: const ItemReference.id(1), value: 1),
          'replay': (EffectsEngine e) => e.replay('s'),
          'mcp': (EffectsEngine e) => e.mcp(setOpacityLine),
        };
    calls.forEach((String name, Future<Object?> Function(EffectsEngine) call) {
      test(name, () async {
        h.transport.reply = name == 'run' ? <Object?>[] : <String, Object?>{};
        await call(h.document.engine);
        await settle();
        expect(rounds(), <String>[eagerLine]);
      });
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
        test('a frame, $name, as $form, failed or not, and the door counts '
            'it', () async {
          final DocumentDoor door = DocumentDoor.of(h.document);
          final int before = door.changesMade;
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
          expect(door.changesMade, before + 2);
          h.transport
            ..failure = null
            ..answerHeld();
          await settle();
        });
      });
    });
  });

  group('no round follows', () {
    final Map<String, Future<Object?> Function(EffectsEngine)> reads =
        <String, Future<Object?> Function(EffectsEngine)>{
          'props': (EffectsEngine e) =>
              e.props(layer: const ItemReference.id(1)),
          'get': (EffectsEngine e) =>
              e.get(path: 'p', layer: const ItemReference.id(1)),
          'timings': (EffectsEngine e) => e.timings(),
        };
    reads.forEach((String name, Future<Object?> Function(EffectsEngine) read) {
      test('$name, one of the bridge\'s own reads', () async {
        await read(h.document.engine);
        await settle();
        expect(h.transport.requests.single.method, name);
        expect(h.transport.lines, isEmpty);
      });
    });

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
              comp: const ItemReference.id(1),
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
          'get_layer {"comp":1,"layer":91,"depth":1}',
          'get_property {"comp":1,"layer":91,"path":"transform/position"}',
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

  group('a read of the jobs alone', () {
    final String oneFinished = entryOf(
      recorded('jobline.line_first.2.batch'),
      0,
    );
    final String twoFinished = entryOf(
      recorded('jobline.line_last.2.batch'),
      2,
    );

    test('is one line, and is followed by no round while it shows no task '
        'finished', () async {
      h.engine.jobs(recorded('facts.job_list.6.exec-jobs.list'));
      await DocumentJobs.readAlone(h.document);
      await settle();
      expect(h.transport.lines, <String>[jobsAloneLine]);
      expect(DocumentJobs.last(h.document)!.runningIds, <String>['task:1']);
    });

    test('is followed by one round when it shows a task finished, which the '
        'engine applied as it answered', () async {
      h.engine.jobs(oneFinished);
      await DocumentJobs.readAlone(h.document);
      await settle();
      expect(h.transport.lines, <String>[jobsAloneLine, eagerLine]);
      expect(DocumentJobs.last(h.document)!.finishedIds, <String>['task:1']);

      // The same task again is no news, from a read alone or from a round.
      await DocumentJobs.readAlone(h.document);
      await settle();
      expect(h.transport.lines, hasLength(3));

      // Another task finished is.
      h.engine.jobs(twoFinished);
      await DocumentJobs.readAlone(h.document);
      await settle();
      expect(h.transport.lines, hasLength(5));
      expect(h.transport.lines.last, eagerLine);
    });

    test('is followed by none for a task a round already showed finished: '
        'every read after the jobs in that round saw what it made', () async {
      h.engine.jobs(oneFinished);
      await h.document.refresh();
      expect(h.transport.lines, <String>[eagerLine]);
      // Written again by the engine, so the text differs and is read anew.
      h.engine.jobs(
        changed(oneFinished, (Map<String, Object?> json) {
          json['note'] = 'the same task';
        }),
      );
      await DocumentJobs.readAlone(h.document);
      await settle();
      expect(h.transport.lines, <String>[eagerLine, jobsAloneLine]);
    });

    test('fails with the typed error of a read that fails', () async {
      h.transport.failure = const IoException('gone', message: 'gone');
      await expectLater(
        DocumentJobs.readAlone(h.document),
        throwsA(isA<IoException>()),
      );
      h.transport.failure = null;
      h.engine.jobs(asToolResult('{"finished":7,"running":[]}'));
      await expectLater(
        DocumentJobs.readAlone(h.document),
        throwsA(
          internalError(
            '`command_run`: the engine replied with a number for `finished` '
            'where a list was expected',
          ),
        ),
      );
      await settle();
      expect(h.transport.lines, hasLength(2), reason: 'no round was asked for');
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
        h.document.engine.set(path: 'p', layer: const ItemReference.id(1)),
        throwsA(same(failure)),
      );
      await expectLater(
        h.document.engine.get(path: 'p', layer: const ItemReference.id(1)),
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
      unawaited(h.document.engine.props(layer: const ItemReference.id(1)));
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
