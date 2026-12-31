// A read that fails leaves the last good state and surfaces a typed error, and the next round
// recovers. Nothing a round meets reaches an app as anything but a `CraftException`.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_core.dart';
import 'package:effects_dart/src/state/document_door.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/engine_life.dart';
import '../support/expectations.dart';
import '../support/mcp_json.dart';
import '../support/recorded_engine.dart';
import '../support/reply_changes.dart';

/// A transport that breaks its contract: its line throws what is no `CraftException`.
final class BrokenTransport implements EngineTransport {
  final EngineLife _life = EngineLife();

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async =>
      <String, Object?>{};

  @override
  Future<String?> mcp(String line) async => throw StateError('no engine');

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
  }) => answerStartJob(_life, method, params, systemHeld: systemHeld);

  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      answerFrame(_life, params, layout);

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      answerFrameImage(_life, params);

  @override
  Future<Recovery> recovery() => answerRecovery(_life);

  @override
  Future<void> shutDown() => answerShutDown(_life);
}

void main() {
  late Harness h;

  setUp(() => h = Harness());

  group('a round that fails as a whole', () {
    test('leaves every slice its last value, gives each the typed error, and '
        'the next round recovers', () async {
      final DocumentSlice<ProjectState> project = h.document.project;
      final DocumentSlice<CompositionLayers> layers = h.document
          .composition(1)
          .layers;
      final DocumentSlice<SelectionState> selection = h.document.selection;
      final List<Calls> values = <Calls>[
        Calls(project),
        Calls(layers),
        Calls(selection),
      ];
      final List<Calls> errors = <Calls>[
        Calls(project.error),
        Calls(layers.error),
        Calls(selection.error),
        Calls(h.document.error),
      ];
      await settle();
      final List<Object?> before = <Object?>[
        project.value,
        layers.value,
        selection.value,
      ];
      expect(before, everyElement(isNotNull));

      // The engine changed, and cannot be reached.
      const IoException gone = IoException('no engine', message: 'no engine');
      h.engine
        ..composition(recorded('facts2.ids_reuse.3.get_comp'))
        ..project(recorded('facts2.ids_reuse.2.get_project'))
        ..state(recorded('facts2.ids_reuse.1.get_state'));
      h.transport.failure = gone;
      await expectLater(
        h.document.engine.exec('a.command'),
        throwsA(same(gone)),
      );
      await settle();
      expect(h.transport.lines, hasLength(2), reason: 'the round was tried');
      expect(project.value, same(before[0]));
      expect(layers.value, same(before[1]));
      expect(selection.value, same(before[2]));
      expect(values.map((Calls c) => c.count), everyElement(1));
      expect(project.error.value, same(gone));
      expect(layers.error.value, same(gone));
      expect(selection.error.value, same(gone));
      expect(h.document.error.value, same(gone));
      expect(errors.map((Calls c) => c.count), everyElement(1));
      expect(layers.isClosed, isFalse);

      // The engine is back: the next round reads what it holds now.
      h.transport.failure = null;
      await h.edit();
      expect(layers.value!.layers.first.name, 'R1');
      expect(project.value!.items.first.layerCount, 8);
      expect(selection.value!.active.layers, <int>[370]);
      expect(values.map((Calls c) => c.count), everyElement(2));
      expect(project.error.value, isNull);
      expect(layers.error.value, isNull);
      expect(selection.error.value, isNull);
      expect(h.document.error.value, isNull);
      expect(errors.map((Calls c) => c.count), everyElement(2));
    });

    final Map<String, (String?, String)>
    unreadable = <String, (String?, String)>{
      'answered with no line': (
        null,
        '`mcp`: the engine replied with null where a line was expected',
      ),
      'answered with what is no JSON': (
        '[{"id":1',
        'the engine answered with text that is not JSON: Unexpected end of input',
      ),
      'answered with what is no batch of replies': (
        '{"id":1,"jsonrpc":"2.0","result":{}}',
        '`mcp`: the engine replied with an object where a list was expected',
      ),
    };
    unreadable.forEach((String how, (String?, String) line) {
      test('$how is a typed error in the document\'s own words', () async {
        final Calls selection = Calls(h.document.selection);
        await settle();
        h.transport.answerLine = (_) => line.$1;
        await h.edit();
        expect(h.document.error.value, internalError(line.$2));
        expect(h.document.selection.error.value, internalError(line.$2));
        expect(h.document.selection.value, isNotNull);
        expect(selection.count, 1);
        h.transport.answerLine = h.engine.answer;
        await h.edit();
        expect(h.document.error.value, isNull);
      });
    });

    test('through a transport that throws what is no CraftException is a typed '
        'error still', () async {
      final EffectsDocument document = EffectsDocument(BrokenTransport());
      await document.refresh();
      expect(
        document.error.value,
        internalError(
          '`mcp`: a round failed with StateError, which is no CraftException: '
          'Bad state: no engine',
        ),
      );
    });

    test('through a transport that answers something else than the second '
        'parse made is a typed error', () async {
      final Harness other = Harness(
        decode: (_, _) async => <String>['not the replies'],
      );
      await other.document.refresh();
      expect(
        other.document.error.value,
        internalError(
          '`mcp`: the transport did not answer what the second parse of a '
          'round\'s line made',
        ),
      );
      final Harness failing = Harness(
        decode: (_, _) => throw const GpuException('d', message: 'm'),
      );
      await failing.document.refresh();
      expect(failing.document.error.value, isA<GpuException>());
    });
  });

  group('one read that fails', () {
    late DocumentSlice<CompositionLayers> layers;
    late DocumentSlice<ProjectState> project;
    late Calls layerCalls;
    late Calls projectCalls;
    late CompositionLayers before;

    setUp(() async {
      layers = h.document.composition(1).layers;
      project = h.document.project;
      layerCalls = Calls(layers);
      projectCalls = Calls(project);
      await settle();
      before = layers.value!;
      // What the rest of the round reads has changed.
      h.engine.project(recorded('facts.layer.select.6.get_project'));
    });

    /// Makes the composition's read answer [line], and fails unless that leaves the layers as they
    /// were with [failure] as their error, while the project, read in the same round, is read.
    Future<void> expectKept(String line, Matcher failure) async {
      h.engine
        ..composition(line, id: 1)
        ..project(
          withField(recorded('facts.fields.1.get_project'), <Object>[
            'dirty',
          ], false),
        );
      await h.edit();
      expect(layers.value, same(before));
      expect(layers.isClosed, isFalse);
      expect(layerCalls.count, 1);
      expect(layers.error.value, failure);
      expect(h.document.error.value, same(layers.error.value));
      expect(project.error.value, isNull);
      expect(project.value!.dirty, isFalse, reason: 'the other read was read');
      expect(projectCalls.count, 2);

      // The next round recovers.
      h.engine.composition(recorded('facts2.ids_reuse.3.get_comp'));
      await h.edit();
      expect(layers.value!.layers, hasLength(8));
      expect(layerCalls.count, 2);
      expect(layers.error.value, isNull);
      expect(h.document.error.value, isNull);
    }

    test('with a reply of the wrong shape names the read and the field, and is '
        'never a cast error', () async {
      await expectKept(
        withField(recorded('facts.fields.2.get_comp'), <Object>[
          'layers',
          2,
          'id',
        ], 'three'),
        internalError(
          '`get_comp`: the engine replied with text for `layers[2].id` where '
          'a whole number was expected',
        ),
      );
    });

    test('with text that is no JSON names the read', () async {
      await expectKept(
        asToolResult('{"layers":'),
        internalError(
          '`get_comp`: the engine answered with text that is not JSON: '
          'Unexpected end of input',
        ),
      );
    });

    test('because the tool answered that it failed is the failed command, in '
        'the engine\'s words', () async {
      await expectKept(
        recorded('facts.reopen.9.get_comp'),
        isA<CommandFailedException>()
            .having(
              (CommandFailedException e) => e.command,
              'command',
              'get_comp',
            )
            .having(
              (CommandFailedException e) => e.detail,
              'detail',
              'no composition "C0"',
            )
            .having((CommandFailedException e) => e.step, 'step', isNull)
            .having(
              (CommandFailedException e) => e.message,
              'message',
              'get_comp: no composition "C0"',
            ),
      );
    });

    test(
      'because the engine refused the call names the read, with the engine\'s '
      'words',
      () async {
        await expectKept(
          '{"id":0,"jsonrpc":"2.0","error":{"code":-32602,"message":"unknown tool"}}',
          internalError(
            '`get_comp`: the engine refused the call: unknown tool',
          ),
        );
      },
    );

    final Map<String, (String, String)> malformed = <String, (String, String)>{
      'a result that holds no content': (
        '{"id":0,"jsonrpc":"2.0","result":{"content":[],"isError":false}}',
        '`get_comp`: the engine replied with nothing for `result.content[0]` '
            'where an object was expected',
      ),
      'a result whose content is no text': (
        '{"id":0,"jsonrpc":"2.0","result":{"content":[{"type":"image"}],"isError":false}}',
        '`get_comp`: the engine replied with nothing for '
            '`result.content[0].text` where text was expected',
      ),
      'a result that does not say whether it failed': (
        '{"id":0,"jsonrpc":"2.0","result":{"content":[{"text":"{}","type":"text"}]}}',
        '`get_comp`: the engine replied with nothing for `result.isError` '
            'where a bool was expected',
      ),
      'a reply that holds neither a result nor a refusal': (
        '{"id":0,"jsonrpc":"2.0"}',
        '`get_comp`: the engine replied with nothing for `result` where an '
            'object was expected',
      ),
      'a refusal that holds no words': (
        '{"id":0,"jsonrpc":"2.0","error":{"code":1}}',
        '`get_comp`: the engine replied with nothing for `error.message` '
            'where text was expected',
      ),
    };
    malformed.forEach((String what, (String, String) reply) {
      test('with $what names the read and the field', () async {
        await expectKept(reply.$1, internalError(reply.$2));
      });
    });

    test(
      'because the round\'s reply holds no answer to it names the read',
      () async {
        h.engine.project(
          withField(recorded('facts.fields.1.get_project'), <Object>[
            'dirty',
          ], false),
        );
        // The engine answers every call of the line but the last.
        h.transport.answerLine = (String line) {
          final String all = h.engine.answer(line);
          return '${all.substring(0, all.lastIndexOf(',{"id":'))}]';
        };
        await h.edit();
        expect(layers.value, same(before));
        expect(
          layers.error.value,
          internalError(
            '`get_comp`: the engine replied with nothing where an answer was '
            'expected',
          ),
        );
        expect(project.value!.dirty, isFalse);
        h.transport.answerLine = h.engine.answer;
        await h.edit();
        expect(layers.error.value, isNull);
      },
    );
  });

  test('a read that fails before it was ever answered leaves its slice with '
      'nothing, and its error says why', () async {
    h.transport.failure = const NotFoundException('gone', message: 'gone');
    final DocumentSlice<ProjectState> project = h.document.project;
    final Calls calls = Calls(project);
    await settle();
    expect(project.value, isNull);
    expect(project.error.value, isA<NotFoundException>());
    expect(calls.count, 0);
    h.transport.failure = null;
    await h.document.refresh();
    expect(project.value, isNotNull);
    expect(project.error.value, isNull);
    expect(calls.count, 1);
  });

  group('a listener that throws stops neither the round nor the other slices\' '
      'listeners:', () {
    test('where nothing reports it, it reaches the zone as the uncaught error '
        'it is', () async {
      final List<Object> uncaught = <Object>[];
      late Calls selection;
      late Calls playhead;
      late Calls active;
      await runZonedGuarded(() async {
        h.document.selection.addListener(() => throw StateError('a listener'));
        selection = Calls(h.document.selection);
        playhead = Calls(h.document.playhead);
        active = Calls(h.document.activeComposition);
        await settle();
        h.engine.state(recorded('facts.comp.activateRecent.5.get_state'));
        await h.edit();
      }, (Object error, StackTrace stack) => uncaught.add(error));
      expect(uncaught, hasLength(2), reason: 'one for each time it was told');
      expect(uncaught, everyElement(isA<StateError>()));
      expect((playhead.count, active.count), (2, 2));
      expect(h.document.selection.value!.active.layers, <int>[314]);
      expect(h.document.error.value, isNull);
      expect(h.transport.lines, hasLength(2));
      // The notifier stops telling a slice's own listeners at the one that throws, where its
      // errors are thrown on.
      expect(selection.count, 0);
    });

    test('where the notifier\'s errors are reported, as an app\'s binding '
        'reports them, every listener is told', () async {
      final List<Object> reported = <Object>[];
      final handler = Listenable.onError;
      Listenable.onError = (error, _, _) => reported.add(error);
      addTearDown(() => Listenable.onError = handler);
      h.document.selection.addListener(() => throw StateError('a listener'));
      final Calls selection = Calls(h.document.selection);
      final Calls playhead = Calls(h.document.playhead);
      await settle();
      h.engine.state(recorded('facts.layer.select.5.get_state'));
      await h.edit();
      expect((selection.count, playhead.count), (2, 2));
      expect(reported, hasLength(2));
      expect(h.document.error.value, isNull);
    });
  });

  test('a listener of the document\'s error that throws does not end the round '
      'in its place: a round that left reads to the next still keeps its '
      'refresh waiting for them', () async {
    final Harness small = Harness(heavyReadLength: 1000);
    final List<Object> uncaught = <Object>[];
    bool refreshed = false;
    late final Calls layers;
    late final Object? errorOfTheFirstRound;
    late final bool refreshedByTheFirstRound;
    await runZonedGuarded(() async {
      layers = Calls(small.document.composition(1).layers);
      await settle();
      small.document.error.addListener(() => throw StateError('a listener'));
      // The round's first line meets a failure, which the document's error tells of, while a call
      // is unanswered: the composition, over this document's budget, is left to the next round.
      small.engine.state(asToolResult('{"state":7}'));
      small.transport.holdRequests = true;
      unawaited(small.document.engine.exec('a.command'));
      unawaited(small.document.refresh().then((_) => refreshed = true));
      await settle();
      errorOfTheFirstRound = small.document.error.value;
      refreshedByTheFirstRound = refreshed;
      small.engine.composition(recorded('facts2.ids_reuse.3.get_comp'));
      small.transport.answerHeldRequest();
      await settle();
    }, (Object error, StackTrace stack) => uncaught.add(error));
    // What was seen is weighed out here: an expectation that fails inside the guarded zone goes
    // to its handler and leaves the test waiting for its time limit, instead of saying what failed.
    expect(errorOfTheFirstRound, isA<InternalErrorException>());
    expect(
      refreshedByTheFirstRound,
      isFalse,
      reason: 'the composition was not read yet',
    );
    expect(refreshed, isTrue);
    expect(small.rounds.last, <String>['get_comp {"comp":1}']);
    expect(layers.count, 2);
    // Each of the two rounds failed anew, and told of it.
    expect(uncaught, <Matcher>[isA<StateError>(), isA<StateError>()]);
  });

  group('a listener that disposes of the document as it is told ends the '
      'telling:', () {
    test('the slice that tells reaches the rest of its own listeners, and no '
        'other slice tells anyone', () async {
      final List<String> told = <String>[];
      h.document.activeComposition.addListener(() {
        told.add('the active composition');
        unawaited(h.document.dispose());
      });
      h.document.activeComposition.addListener(() => told.add('its second'));
      h.document.selection.addListener(() => told.add('the selection'));
      h.document.playhead.addListener(() => told.add('the playhead'));
      await settle();
      expect(told, <String>['the active composition', 'its second']);
    });

    test('of a failure, and neither a value nor the document\'s error is told '
        'after it', () async {
      final List<String> told = <String>[];
      h.document.activeComposition.error.addListener(() {
        told.add('the active composition\'s error');
        unawaited(h.document.dispose());
      });
      h.document.playhead.error.addListener(() => told.add('the playhead\'s'));
      h.document.error.addListener(() => told.add('the document\'s'));
      h.document.playhead.addListener(() => told.add('the playhead'));
      h.transport.failure = const IoException('gone', message: 'gone');
      await settle();
      expect(told, <String>['the active composition\'s error']);
      expect(h.document.error.value, isNull);
    });

    test('that a slice it let go of holds no error any more: no other slice '
        'let go of tells anyone, and the round that was starting sends '
        'nothing', () async {
      h.engine.composition(
        asComposition(recorded('facts.fields.2.get_comp'), 177),
      );
      final DocumentSlice<CompositionLayers> layers = h.document
          .composition(1)
          .layers;
      final DocumentSlice<CompositionLayers> others = h.document
          .composition(177)
          .layers;
      final Calls calls = Calls(layers);
      final Calls otherCalls = Calls(others);
      await settle();
      // Both were read, and then the read of each fails.
      h.engine
        ..composition(asToolResult('{}'), id: 1)
        ..composition(asToolResult('{}'), id: 177);
      await h.edit();
      expect(layers.error.value, isA<InternalErrorException>());
      expect(others.error.value, isA<InternalErrorException>());
      // Nobody listens to either any more: the round that starts next lets go of both, in the
      // order they were asked for, and the first to be told ends the document.
      calls.stop();
      otherCalls.stop();
      layers.error.addListener(() => unawaited(h.document.dispose()));
      final Calls otherErrors = Calls(others.error);
      final int sent = h.transport.lines.length;
      await h.document.refresh();
      await settle();
      expect(layers.isClosed, isTrue);
      expect(layers.error.value, isNull);
      expect(otherErrors.count, 0, reason: 'the telling ended at the dispose');
      expect(h.transport.lines, hasLength(sent));
    });
  });

  test(
    'a round whose line is decoded on another isolate reads what one decoded '
    'in place reads: the second parse a round hands its transport, and what '
    'it answers, can be sent',
    () async {
      int decoded = 0;
      final Harness off = Harness(
        decode: (String line, Object? Function(Object?)? thenParse) {
          decoded++;
          return decodeLineOffIsolate(line, thenParse);
        },
      );
      off.engine
        ..layer(treeAtThePlayhead, comp: 1, depth: 16)
        ..property(
          recorded('facts.same.2.get_property'),
          comp: 1,
          path: 'transform/position',
        );
      final LayerSlices offLayer = off.document.composition(1).layer(91);
      h.engine
        ..layer(treeAtThePlayhead, comp: 1, depth: 16)
        ..property(
          recorded('facts.same.2.get_property'),
          comp: 1,
          path: 'transform/position',
        );
      final LayerSlices layer = h.document.composition(1).layer(91);
      List<DocumentSlice<Object>> slicesOf(EffectsDocument d, LayerSlices l) =>
          <DocumentSlice<Object>>[
            d.project,
            d.compositions,
            d.activeComposition,
            d.selection,
            d.playhead,
            d.composition(1).settings,
            d.composition(1).layers,
            d.composition(1).workArea,
            l.row,
            l.properties(depth: 16),
            l.property('transform/position'),
          ];
      final List<DocumentSlice<Object>> here = slicesOf(h.document, layer);
      final List<DocumentSlice<Object>> there = slicesOf(
        off.document,
        offLayer,
      );
      here.forEach(Calls.new);
      there.forEach(Calls.new);
      await h.document.refresh();
      await off.document.refresh();
      expect(decoded, greaterThan(0));
      for (int index = 0; index < here.length; index++) {
        expect(there[index].value, isNotNull, reason: '$index');
        expect(there[index].value, here[index].value, reason: '$index');
      }
      expect(off.document.error.value, isNull);
      // A reply the other isolate cannot read comes back as the typed error it is.
      off.engine.project(
        withField(recorded('facts.fields.1.get_project'), <Object>['dirty'], 3),
      );
      await off.document.refresh();
      expect(
        off.document.project.error.value,
        internalError(
          '`get_project`: the engine replied with a number for `dirty` where a '
          'bool was expected',
        ),
      );
      off.expectAllAnswered();
      h.expectAllAnswered();
    },
  );

  test('a transport that answers the replies of other reads gives each read a '
      'typed error, never a cast error', () async {
    final Harness other = Harness(
      decode: (String line, Object? Function(Object?)? thenParse) async =>
          ((await decodeLineInPlace(line, thenParse))! as List<Object?>)
              .reversed
              .toList(),
    );
    final Calls selection = Calls(other.document.selection);
    await other.document.refresh();
    // The jobs were answered with the history's reply and the history with the jobs': only the
    // state, in the middle, was answered with its own.
    expect(
      other.document.error.value,
      internalError(
        '`command_run`: the transport did not answer what the second parse '
        'of a round\'s line made',
      ),
    );
    expect(other.document.selection.error.value, isNull);
    expect(selection.count, 1);
  });

  test('a depth below 0 is no depth, and is refused by its name: the engine '
      'would take it for the whole tree', () {
    final LayerSlices layer = h.document.composition(1).layer(91);
    for (final int below in <int>[-1, -16]) {
      expect(
        () => layer.properties(depth: below),
        throwsA(refusedArgument('depth is $below: a depth is 0 or more')),
      );
    }
    // 0 is a depth: the layer's own group, not opened.
    expect(layer.properties(depth: 0).isClosed, isFalse);
    expect(h.transport.lines, isEmpty);
  });

  test('what is no document of this package has no state layer to reach', () {
    expect(
      () => DocumentCore.of(Object()),
      throwsA(
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          'Instance of \'Object\' is no document of this package',
        ),
      ),
    );
    expect(DocumentCore.of(h.document).door, same(DocumentDoor.of(h.document)));
  });
}
