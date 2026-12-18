// How ids are held: a slice whose id a round no longer lists is closed for good, because the
// engine gives an id out again after an undo, in a new project and in an opened one, though
// not after a deletion.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/recorded_engine.dart';
import '../support/reply_changes.dart';

void main() {
  late Harness h;

  setUp(() => h = Harness());

  tearDown(() => h.expectAllAnswered());

  /// Fails unless [slice] is closed and holds nothing.
  void expectClosed(DocumentSlice<Object> slice, {String? reason}) {
    expect(slice.isClosed, isTrue, reason: reason);
    expect(slice.value, isNull, reason: reason);
  }

  /// The property tree and one property of the layer [layer] of the composition [comp], answered
  /// with the recorded ones of another layer as that layer's own.
  ({
    DocumentSlice<LayerPropertiesState> tree,
    DocumentSlice<PropertyState> property,
  })
  heldOf(int comp, int layer) {
    h.engine
      ..layer(asLayer(treeAtThePlayhead, layer), comp: comp, depth: 1)
      ..property(
        onLayer(recorded('facts.same.2.get_property'), layer),
        comp: comp,
        layer: layer,
        path: 'transform/position',
      );
    final LayerSlices slices = h.document.composition(comp).layer(layer);
    return (
      tree: slices.properties(),
      property: slices.property('transform/position'),
    );
  }

  group('a layer', () {
    test('whose id a round no longer lists is closed, its listeners are told, '
        'and it is not revived when the id is listed again: the engine gave '
        'the id of the undone layer to the next one made', () async {
      // A null layer named R1 was made, and took the id 370.
      h.engine
        ..composition(recorded('facts2.ids_reuse.3.get_comp'))
        ..project(recorded('facts2.ids_reuse.2.get_project'))
        ..state(recorded('facts2.ids_reuse.1.get_state'))
        ..history(recorded('facts2.ids_reuse.4.history'));
      final CompositionSlices composition = h.document.composition(1);
      final DocumentSlice<LayerState> row = composition.layer(370).row;
      final ({
        DocumentSlice<LayerPropertiesState> tree,
        DocumentSlice<PropertyState> property,
      })
      held = heldOf(1, 370);
      final Calls rowCalls = Calls(row);
      final Calls treeCalls = Calls(held.tree);
      final Calls propertyCalls = Calls(held.property);
      final Calls layers = Calls(composition.layers);
      await settle();
      expect(row.value!.name, 'R1');
      expect(row.isClosed, isFalse);
      expect((rowCalls.count, treeCalls.count, propertyCalls.count), (1, 1, 1));

      // Its making is undone: no layer has the id. What the engine answers the reads of the
      // layer with does not matter any more, a reply that cannot be read included.
      h.engine
        ..composition(recorded('facts2.ids_reuse.8.get_comp'))
        ..project(recorded('facts2.ids_reuse.7.get_project'))
        ..state(recorded('facts2.ids_reuse.6.get_state'))
        ..history(recorded('facts2.ids_reuse.9.history'))
        ..layer(asToolResult('{}'), comp: 1, depth: 1, id: 370);
      await h.edit();
      expect(h.document.error.value, isNull, reason: 'a closing is no failure');
      expect(held.tree.error.value, isNull);
      expectClosed(row);
      expectClosed(held.tree);
      expectClosed(held.property);
      expect(
        (rowCalls.count, treeCalls.count, propertyCalls.count),
        (2, 2, 2),
        reason: 'each was told once that it is gone',
      );
      expect(composition.layers.isClosed, isFalse);
      expect(layers.count, 2);

      // Another null layer, R2, is made, and the engine gives it the id 370.
      h.engine
        ..composition(recorded('facts2.ids_reuse.13.get_comp'))
        ..project(recorded('facts2.ids_reuse.12.get_project'))
        ..state(recorded('facts2.ids_reuse.11.get_state'))
        ..history(recorded('facts2.ids_reuse.14.history'));
      await h.edit();
      expect(composition.layers.value!.layers.first.id, 370);
      expectClosed(row, reason: 'the id is listed again, for another layer');
      expectClosed(held.tree);
      expectClosed(held.property);
      expect((rowCalls.count, treeCalls.count, propertyCalls.count), (2, 2, 2));
      expect(h.rounds.last, <String>[
        ...eagerReads,
        'get_project {}',
        'get_comp {"comp":1}',
      ], reason: 'what is closed is not read');

      // What replaces it is taken from the slice that lists it, and is another slice.
      final DocumentSlice<LayerState> again = composition.layer(370).row;
      expect(again, isNot(same(row)));
      expect(again.isClosed, isFalse);
      expect(again.value!.name, 'R2');
    });

    test('is closed by a listing that no longer holds it even in a round that '
        'read no identity, so that a layer made later under the same id never '
        'reaches it', () async {
      h.engine
        ..composition(recorded('facts2.ids_reuse.3.get_comp'))
        ..project(recorded('facts2.ids_reuse.2.get_project'))
        ..state(recorded('facts2.ids_reuse.1.get_state'))
        ..history(recorded('facts2.ids_reuse.4.history'));
      final CompositionSlices composition = h.document.composition(1);
      final DocumentSlice<LayerState> row = composition.layer(370).row;
      final ({
        DocumentSlice<LayerPropertiesState> tree,
        DocumentSlice<PropertyState> property,
      })
      held = heldOf(1, 370);
      for (final DocumentSlice<Object> slice in <DocumentSlice<Object>>[
        row,
        held.tree,
        held.property,
        composition.layers,
      ]) {
        Calls(slice);
      }
      await settle();
      expect(row.value!.name, 'R1');

      // Its making is undone, and the round reads neither identity: the listing alone says the
      // layer is gone, which is true whichever project it was read in.
      h.engine
        ..composition(recorded('facts2.ids_reuse.8.get_comp'))
        ..state(asToolResult('no state', isError: true))
        ..project(asToolResult('no project', isError: true))
        ..layer(asToolResult('{}'), comp: 1, depth: 1, id: 370);
      await h.edit();
      expectClosed(row);
      expectClosed(held.tree);
      expectClosed(held.property);
      expect(composition.layers.isClosed, isFalse);
      expect(composition.layers.error.value, isNotNull);

      // A row asked for in the gap holds nothing of the retired layer and no error, and listening
      // to it starts a read, which finds the layer is not listed and closes it.
      final DocumentSlice<LayerState> asked = composition.layer(370).row;
      expect(asked.value, isNull);
      expect(asked.error.value, isNull);
      final int lines = h.transport.lines.length;
      Calls(asked);
      await settle();
      expect(h.transport.lines.length, greaterThan(lines));
      expectClosed(asked);

      // Another layer takes the id; the identities are read again and are the same.
      h.engine
        ..composition(recorded('facts2.ids_reuse.13.get_comp'))
        ..project(recorded('facts2.ids_reuse.12.get_project'))
        ..state(recorded('facts2.ids_reuse.11.get_state'));
      await h.edit();
      final DocumentSlice<LayerState> successor = composition.layer(370).row;
      Calls(successor);
      await settle();
      expect(
        successor.value!.name,
        'R2',
        reason: 'the successor, never the removed layer',
      );
      expectClosed(asked, reason: 'what was retired stays retired');
      expectClosed(row, reason: 'what was retired stays retired');
      expectClosed(held.tree);
      expectClosed(held.property);
      expect(composition.layers.error.value, isNull);
    });

    test('a deleted layer gives its id to no one: the next one made has '
        'another, while an undone layer\'s goes to the next one made', () {
      int idNamed(String reply, String name) {
        final List<Object?> layers =
            jsonOf(recorded(reply))['layers']! as List<Object?>;
        return (layers.cast<Map<String, Object?>>().firstWhere(
              (Map<String, Object?> one) => one['name']! as String == name,
            )['id']!
            as int);
      }

      // What the two cases made: ids_deleted made D1, deleted it and made D2;
      // ids_reuse made R1, undid that and made R2, so the undo gave R1's id back.
      final int deleted = idNamed('facts2.ids_deleted.4.get_comp', 'D1');
      expect(
        idNamed('facts2.ids_deleted.14.get_comp', 'D2'),
        isNot(deleted),
        reason: 'a deletion gives its id to nothing made after it',
      );
      expect(
        idNamed('facts2.ids_reuse.13.get_comp', 'R2'),
        idNamed('facts2.ids_reuse.3.get_comp', 'R1'),
        reason: 'an undo gives the undone layer\'s id to the next one made',
      );
    });

    test('that its composition never listed is closed by the round that reads '
        'for it', () async {
      final DocumentSlice<LayerState> row = h.document
          .composition(1)
          .layer(999)
          .row;
      final Calls calls = Calls(row);
      await settle();
      expectClosed(row);
      expect(calls.count, 1);
    });

    test('made since its composition was last read keeps its slices though '
        'the composition\'s read fails: a listing no round read closes '
        'nothing', () async {
      final CompositionSlices composition = h.document.composition(1);
      final Calls layers = Calls(composition.layers);
      await settle();
      expect(
        composition.layers.value!.layers.map((LayerState layer) => layer.id),
        isNot(contains(370)),
      );

      // A layer is made and takes the id 370, which an app has from the call's reply. The round
      // after it cannot read the composition.
      h.engine
        ..layer(asLayer(treeAtThePlayhead, 370), comp: 1, depth: 1)
        ..composition(asToolResult('{"layers":'), id: 1)
        ..project(recorded('facts2.ids_reuse.2.get_project'));
      final DocumentSlice<LayerState> row = composition.layer(370).row;
      final DocumentSlice<LayerPropertiesState> tree = composition
          .layer(370)
          .properties();
      final Calls rowCalls = Calls(row);
      final Calls treeCalls = Calls(tree);
      await h.edit();
      expect(composition.layers.error.value, isA<InternalErrorException>());
      expect(row.isClosed, isFalse, reason: 'the old listing never held it');
      expect(tree.isClosed, isFalse);
      expect(tree.value, isNotNull, reason: 'its own read was answered');
      expect((rowCalls.count, treeCalls.count), (0, 1));

      // The composition is read again, and lists the layer.
      h.engine.composition(recorded('facts2.ids_reuse.3.get_comp'));
      await h.edit();
      expect(row.value!.name, 'R1');
      expect((rowCalls.count, treeCalls.count, layers.count), (1, 1, 2));

      // A listing that was read closes what it does not hold: the layer's making is undone.
      h.engine
        ..composition(recorded('facts2.ids_reuse.8.get_comp'))
        ..project(recorded('facts2.ids_reuse.7.get_project'));
      await h.edit();
      expectClosed(row);
      expectClosed(tree);
    });

    test('that is listed keeps its slices while another layer goes', () async {
      h.engine
        ..composition(recorded('facts2.ids_layer.2.get_comp'))
        ..project(recorded('facts2.ids_layer.1.get_project'));
      final ({
        DocumentSlice<LayerPropertiesState> tree,
        DocumentSlice<PropertyState> property,
      })
      kept = heldOf(1, 91);
      final ({
        DocumentSlice<LayerPropertiesState> tree,
        DocumentSlice<PropertyState> property,
      })
      gone = heldOf(1, 67);
      final List<Calls> calls = <Calls>[
        Calls(kept.tree),
        Calls(kept.property),
        Calls(gone.tree),
        Calls(gone.property),
        Calls(h.document.composition(1).layers),
      ];
      await settle();
      // Layer 67 is deleted.
      h.engine
        ..composition(recorded('facts2.ids_layer.7.get_comp'))
        ..project(recorded('facts2.ids_layer.6.get_project'));
      await h.edit();
      expect(kept.tree.isClosed, isFalse);
      expect(kept.property.isClosed, isFalse);
      expectClosed(gone.tree);
      expectClosed(gone.property);
      expect(calls.map((Calls c) => c.count), <int>[1, 1, 2, 2, 2]);
    });
  });

  group('a composition', () {
    test('the project no longer lists closes everything held of it, and '
        'nothing is revived when its deletion is undone', () async {
      h.engine
        ..project(recorded('facts.ids_comp.1.get_project'))
        ..state(recorded('facts.ids_comp.0.get_state'))
        ..history(recorded('facts.ids_comp.3.history'))
        ..composition(recorded('facts.ids_comp.2.get_comp'))
        ..composition(asComposition(recorded('facts.fields.2.get_comp'), 177));
      final CompositionSlices deleted = h.document.composition(177);
      final ({
        DocumentSlice<LayerPropertiesState> tree,
        DocumentSlice<PropertyState> property,
      })
      held = heldOf(177, 91);
      final Map<String, DocumentSlice<Object>> slices =
          <String, DocumentSlice<Object>>{
            'settings': deleted.settings,
            'layers': deleted.layers,
            'work area': deleted.workArea,
            'row': deleted.layer(91).row,
            'tree': held.tree,
            'property': held.property,
          };
      final Map<String, Calls> calls = slices.map(
        (String name, DocumentSlice<Object> slice) =>
            MapEntry<String, Calls>(name, Calls(slice)),
      );
      final DocumentSlice<CompositionLayers> kept = h.document
          .composition(1)
          .layers;
      final Calls keptCalls = Calls(kept);
      final Calls compositions = Calls(h.document.compositions);
      await settle();
      for (final MapEntry<String, DocumentSlice<Object>> slice
          in slices.entries) {
        expect(slice.value.value, isNotNull, reason: slice.key);
      }

      // The composition 177 is deleted, as recorded.
      h.engine
        ..project(recorded('facts.ids_comp.6.get_project'))
        ..state(recorded('facts.ids_comp.5.get_state'))
        ..history(recorded('facts.ids_comp.8.history'))
        ..composition(recorded('facts.ids_comp.7.get_comp'));
      await h.edit();
      for (final MapEntry<String, DocumentSlice<Object>> slice
          in slices.entries) {
        expectClosed(slice.value, reason: slice.key);
        expect(calls[slice.key]!.count, 2, reason: slice.key);
      }
      expect(kept.isClosed, isFalse);
      expect(
        kept.value!.layers,
        hasLength(6),
        reason: 'it lost its nested layer',
      );
      expect((keptCalls.count, compositions.count), (2, 2));

      // The deletion is undone, and the project lists 177 again.
      h.engine
        ..project(recorded('facts.ids_comp.11.get_project'))
        ..history(recorded('facts.ids_comp.13.history'))
        ..composition(recorded('facts.ids_comp.12.get_comp'));
      await h.edit();
      expect(
        h.document.compositions.value!.compositions.map(
          (CompositionSummary c) => c.id,
        ),
        <int>[1, 177],
      );
      for (final MapEntry<String, DocumentSlice<Object>> slice
          in slices.entries) {
        expectClosed(slice.value, reason: slice.key);
        expect(calls[slice.key]!.count, 2, reason: slice.key);
      }
      expect(h.rounds.last, <String>[
        ...eagerReads,
        'get_project {}',
        'get_comp {"comp":1}',
      ]);

      // It is taken again from the slice that lists it.
      final DocumentSlice<CompositionLayers> again = h.document
          .composition(177)
          .layers;
      expect(again, isNot(same(slices['layers'])));
      final Calls againCalls = Calls(again);
      await settle();
      expect(again.isClosed, isFalse);
      expect(again.value!.layers, hasLength(7));
      expect(againCalls.count, 1);
    });

    test(
      'the project never listed is closed by the round that reads for it',
      () async {
        final DocumentSlice<CompositionState> settings = h.document
            .composition(5000)
            .settings;
        h.engine.composition(recorded('facts.reopen.9.get_comp'), id: 5000);
        final Calls calls = Calls(settings);
        await settle();
        expectClosed(settings);
        expect(calls.count, 1);
        expect(settings.error.value, isNull);
        expect(h.document.error.value, isNull);
      },
    );
  });

  group('every slice that holds an id is closed', () {
    late Map<String, DocumentSlice<Object>> held;
    late Map<String, Calls> calls;
    late Calls project;
    late Calls selection;

    /// Listens to one of each kind of slice that holds an id, and to two that hold none.
    Future<void> listen() async {
      h.engine.composition(
        asComposition(recorded('facts.fields.2.get_comp'), 177),
      );
      final ({
        DocumentSlice<LayerPropertiesState> tree,
        DocumentSlice<PropertyState> property,
      })
      ofLayer = heldOf(1, 91);
      held = <String, DocumentSlice<Object>>{
        'settings': h.document.composition(1).settings,
        'layers': h.document.composition(1).layers,
        'work area': h.document.composition(1).workArea,
        'row': h.document.composition(1).layer(91).row,
        'tree': ofLayer.tree,
        'property': ofLayer.property,
        'the other composition': h.document.composition(177).layers,
      };
      calls = held.map(
        (String name, DocumentSlice<Object> slice) =>
            MapEntry<String, Calls>(name, Calls(slice)),
      );
      project = Calls(h.document.project);
      selection = Calls(h.document.selection);
      await settle();
      for (final MapEntry<String, DocumentSlice<Object>> slice
          in held.entries) {
        expect(slice.value.value, isNotNull, reason: slice.key);
      }
    }

    void expectAllClosed() {
      for (final MapEntry<String, DocumentSlice<Object>> slice
          in held.entries) {
        expectClosed(slice.value, reason: slice.key);
        expect(calls[slice.key]!.count, 2, reason: slice.key);
      }
    }

    void expectAllOpen() {
      for (final MapEntry<String, DocumentSlice<Object>> slice
          in held.entries) {
        expect(slice.value.isClosed, isFalse, reason: slice.key);
        expect(calls[slice.key]!.count, 1, reason: slice.key);
      }
    }

    test('when the engine answers another project identity: the project was '
        'replaced', () async {
      await listen();
      h.engine.replaceProject();
      await h.edit();
      expectAllClosed();
      // The slices that hold no id go on, and are not told: what they hold is the same.
      expect(h.document.project.isClosed, isFalse);
      expect((project.count, selection.count), (1, 1));
      // The round after reads nothing of what closed.
      await h.edit();
      expect(h.rounds.last, <String>[...eagerReads, 'get_project {}']);

      // What is asked for now is read in the new project, and stays.
      final DocumentSlice<CompositionLayers> again = h.document
          .composition(1)
          .layers;
      expect(again, isNot(same(held['layers'])));
      Calls(again);
      await settle();
      await h.edit();
      expect(again.isClosed, isFalse);
      expect(again.value!.layers, hasLength(7));
    });

    test('again by each replacement, a second new project in a row among them, '
        'whose replies are the first one\'s word for word', () async {
      await listen();
      h.engine.replaceProject();
      await h.edit();
      expectAllClosed();

      final DocumentSlice<CompositionLayers> first = h.document
          .composition(1)
          .layers;
      final Calls told = Calls(first);
      await settle();
      expect(first.value, isNotNull);
      expect(told.count, 1);
      // Nothing in what the engine answers differs but the identity.
      h.engine.replaceProject();
      await h.edit();
      expectClosed(first);
      expect(told.count, 2);
    });

    test('and one asked for after the call that replaced the project has '
        'answered and before the round that finds it has ended, since it '
        'holds an id of the document as it was', () async {
      await listen();
      h.engine.replaceProject();
      // A tree no round has read yet, at a depth nothing listened to.
      h.engine.layer(asLayer(treeAtThePlayhead, 91), comp: 1, depth: 2);
      await h.document.engine.exec('a.command');
      final DocumentSlice<LayerPropertiesState> early = h.document
          .composition(1)
          .layer(91)
          .properties(depth: 2);
      final Calls told = Calls(early);
      await settle();
      expectClosed(early);
      expect(told.count, greaterThan(0));

      // Asked for once that round has ended, it is read in the new project and stays.
      await h.document.refresh();
      final DocumentSlice<LayerPropertiesState> again = h.document
          .composition(1)
          .layer(91)
          .properties(depth: 2);
      expect(again, isNot(same(early)));
      Calls(again);
      await settle();
      await h.edit();
      expect(again.isClosed, isFalse);
      expect(again.value, isNotNull);

      // An app that awaits the refresh straight after the call asks for the slice of the document
      // as it is, and never meets the closing.
      h.engine.replaceProject();
      await h.document.engine.exec('a.command');
      await h.document.refresh();
      final DocumentSlice<LayerPropertiesState> late = h.document
          .composition(1)
          .layer(91)
          .properties(depth: 2);
      Calls(late);
      await settle();
      await h.edit();
      expect(late.isClosed, isFalse);
      expect(late.value, isNotNull);
    });

    test(
      'and a round that reads no identity takes in no answer that carries an '
      'id: what was held stays, with the round\'s error, and the replacement '
      'that reused the ids meanwhile is found by the first identity read '
      'after',
      () async {
        await listen();
        final CompositionLayers before =
            (held['layers']!.value! as CompositionLayers);
        h.engine.replaceProject();
        h.engine.state(asToolResult('no state', isError: true));
        h.engine.project(asToolResult('no project', isError: true));
        // The replacement's composition, under the same id, with other layers.
        h.engine.composition(
          withLayers(recorded('facts.fields.2.get_comp'), 3),
        );
        await h.edit();
        // What the listing of the replacement no longer holds is retired, whichever project it
        // was read in; every other slice keeps what it held and shows why.
        const Set<String> ofTheLayer = <String>{'row', 'tree', 'property'};
        for (final MapEntry<String, DocumentSlice<Object>> slice
            in held.entries) {
          if (ofTheLayer.contains(slice.key)) {
            expectClosed(slice.value, reason: slice.key);
          } else {
            expect(slice.value.isClosed, isFalse, reason: slice.key);
            expect(slice.value.error.value, isNotNull, reason: slice.key);
          }
        }
        expect(held['layers']!.value, before, reason: 'the old answer stays');

        h.engine.state(recorded('facts.fields.0.get_state'));
        h.engine.project(recorded('facts.fields.1.get_project'));
        await h.edit();
        expectAllClosed();
      },
    );

    test('and the slices a burst holds back are given the error too, and no '
        'read of them is sent', () async {
      final Harness big = Harness(heavyReadLength: 0);
      final DocumentSlice<CompositionLayers> layers = big.document
          .composition(1)
          .layers;
      Calls(layers);
      await settle();
      expect(layers.value, isNotNull);
      final CompositionLayers before = layers.value!;
      final Completer<void> dragEnded = Completer<void>();
      final Future<void> burst = big.document.burst(() => dragEnded.future);
      big.engine
        ..state(asToolResult('no state', isError: true))
        ..project(asToolResult('no project', isError: true));
      await big.edit();
      expect(layers.error.value, isNotNull);
      expect(layers.value, before);
      expect(layers.isClosed, isFalse);
      expect(big.rounds.last, isNot(contains(readComposition)));
      dragEnded.complete();
      await burst;
    });

    test(
      'and so is a round whose whole line fails in the transport: a slice '
      'a burst holds back carries that failure, and keeps its value',
      () async {
        final Harness big = Harness(heavyReadLength: 0);
        final DocumentSlice<CompositionLayers> layers = big.document
            .composition(1)
            .layers;
        Calls(layers);
        await settle();
        final CompositionLayers before = layers.value!;
        final Completer<void> dragEnded = Completer<void>();
        final Future<void> burst = big.document.burst(() => dragEnded.future);
        const GpuException failure = GpuException('d', message: 'm');
        big.transport.failure = failure;
        await expectLater(
          big.document.engine.exec('a.command'),
          throwsA(same(failure)),
        );
        await settle();
        expect(layers.error.value, same(failure));
        expect(layers.value, before);
        expect(layers.isClosed, isFalse);
        big.transport.failure = null;
        dragEnded.complete();
        await burst;
      },
    );

    test('and a transport whose replies omit the identity is told what it owes', () async {
      final Harness bare = Harness();
      bare.engine.asBridge = false;
      Calls(bare.document.project);
      await settle();
      expect(
        bare.document.project.error.value,
        isA<InternalErrorException>().having(
          (InternalErrorException failure) => failure.message,
          'message',
          '`get_project`: the engine replied with nothing for `projectEpoch` '
              'where a whole number was expected; a transport must pass on the '
              "engine's project identity, which it answers with every read of "
              'the state',
        ),
      );
    });

    test('and before any identity was read, none: a slice asked for holds '
        'nothing and shows why, until a round reads one', () async {
      final Harness fresh = Harness();
      fresh.engine
        ..state(asToolResult('no state', isError: true))
        ..project(asToolResult('no project', isError: true));
      final DocumentSlice<CompositionLayers> layers = fresh.document
          .composition(1)
          .layers;
      Calls(layers);
      await settle();
      expect(layers.value, isNull);
      expect(layers.error.value, isNotNull);
      expect(layers.isClosed, isFalse);

      fresh.engine
        ..state(recorded('facts.fields.0.get_state'))
        ..project(recorded('facts.fields.1.get_project'));
      await fresh.edit();
      expect(layers.value, isNotNull);
      expect(layers.error.value, isNull);
      expect(layers.isClosed, isFalse);
    });

    test(
      'once, whichever read of the round finds the replacement first: one '
      'whose state read failed closes what was held, and the round that '
      'reads the state again closes nothing that was asked for since',
      () async {
        await listen();
        h.engine.replaceProject();
        h.engine.state(asToolResult('refused', isError: true));
        await h.edit();
        expect(h.document.selection.error.value, isNotNull);
        // The read of the project found it.
        expectAllClosed();

        final DocumentSlice<CompositionLayers> asked = h.document
            .composition(1)
            .layers;
        Calls(asked);
        await settle();
        h.engine.state(recorded('facts.fields.0.get_state'));
        await h.edit();
        expect(h.document.selection.error.value, isNull);
        expect(asked.isClosed, isFalse);
        expect(asked.value, isNotNull);
      },
    );

    test('and by the read of the state when the read of the project is the one '
        'that failed in the round', () async {
      await listen();
      h.engine.replaceProject();
      h.engine.project(asToolResult('refused', isError: true));
      await h.edit();
      expect(h.document.project.error.value, isNotNull);
      expectAllClosed();
    });

    test(
      'but not by a save, under another name or for the first time: the '
      'project is the same one, and its ids still name what they named',
      () async {
        await listen();
        h.engine.project(
          savedAt(recorded('facts.fields.1.get_project'), 'folder/a.ecproj'),
        );
        await h.edit();
        expectAllOpen();
        expect(h.document.project.value!.path, 'folder/a.ecproj');
        h.engine.project(
          savedAt(recorded('facts.fields.1.get_project'), 'folder/b.ecproj'),
        );
        await h.edit();
        expectAllOpen();
        expect(h.document.project.value!.path, 'folder/b.ecproj');
      },
    );

    test('but not by a history, whatever it holds: not by one found back at '
        'its single first state, nor by one that grows', () async {
      await listen();
      h.engine.history(recorded('facts.reopen.4.history'));
      await h.edit();
      expectAllOpen();
      h.engine.history(recorded('facts.reopen.10.history'));
      await h.edit();
      h.engine.history(recorded('facts.fields.3.history'));
      await h.edit();
      h.engine.history(recorded('facts2.ids_reuse.4.history'));
      await h.edit();
      expectAllOpen();
    });

    test('but not by a project whose read failed, which lists nothing to close '
        'by', () async {
      await listen();
      h.engine.project(
        withField(recorded('facts.reopen.8.get_project'), <Object>[
          'items',
        ], 'none'),
      );
      // A composition made meanwhile, which the last project that was read does not list.
      h.engine.composition(
        asComposition(recorded('facts.fields.2.get_comp'), 382),
      );
      final DocumentSlice<CompositionLayers> made = h.document
          .composition(382)
          .layers;
      Calls(made);
      await h.edit();
      expectAllOpen();
      expect(h.document.project.error.value, isA<InternalErrorException>());
      expect(made.isClosed, isFalse, reason: 'an old listing closes nothing');
      expect(made.value!.layers, hasLength(7));
      // The same project read again as it is: with no composition in it.
      h.engine.project(recorded('facts.reopen.8.get_project'));
      await h.edit();
      expectAllClosed();
      expect(made.isClosed, isTrue);
    });
  });

  group('a slice that holds an id is kept only while it is read', () {
    test('once nobody listens to it, the next round closes it, and the next '
        'ask answers another', () async {
      final CompositionSlices composition = h.document.composition(1);
      final DocumentSlice<CompositionLayers> layers = composition.layers;
      final DocumentSlice<LayerState> row = composition.layer(91).row;
      final Calls layerCalls = Calls(layers);
      final Calls rowCalls = Calls(row);
      await settle();
      layerCalls.stop();
      rowCalls.stop();
      expect(layers.isClosed, isFalse, reason: 'no round has started since');
      await h.document.refresh();
      expect(h.rounds.last, eagerReads);
      expectClosed(layers);
      expectClosed(row);

      // Listening to a closed slice starts nothing.
      final Calls late = Calls(layers);
      await settle();
      expect(h.transport.lines, hasLength(2));
      expect(late.count, 0);

      final DocumentSlice<CompositionLayers> again = composition.layers;
      expect(again, isNot(same(layers)));
      Calls(again);
      await settle();
      expect(again.value!.layers, hasLength(7));
    });

    test('a listener that leaves and one that comes before a round starts '
        'keep it', () async {
      final DocumentSlice<CompositionLayers> layers = h.document
          .composition(1)
          .layers;
      final Calls first = Calls(layers);
      await settle();
      // As a widget does that listens through a new merged listenable on every build.
      first.stop();
      final Calls second = Calls(layers);
      await h.document.refresh();
      expect(layers.isClosed, isFalse);
      expect(h.document.composition(1).layers, same(layers));
      expect(second.count, 0, reason: 'it held what the last round read');
      expect(h.rounds.last.last, 'get_comp {"comp":1}');
    });

    test('one of a composition that is still read stays, though nobody listens '
        'to it', () async {
      final CompositionSlices composition = h.document.composition(1);
      final Calls layers = Calls(composition.layers);
      final DocumentSlice<WorkArea> workArea = composition.workArea;
      final Calls workAreaCalls = Calls(workArea);
      await settle();
      workAreaCalls.stop();
      h.engine.composition(recorded('facts2.workarea.7.get_comp'));
      await h.edit();
      expect(workArea.isClosed, isFalse);
      expect(workArea.value, const WorkArea(start: 1, end: 5));
      expect(composition.workArea, same(workArea));
      expect(layers.count, 2);
    });

    test('one that was asked for and never listened to stays open, and is read '
        'when someone listens', () async {
      final DocumentSlice<CompositionLayers> layers = h.document
          .composition(1)
          .layers;
      await h.document.refresh();
      await h.document.refresh();
      expect(layers.isClosed, isFalse);
      expect(layers.value, isNull);
      Calls(layers);
      await settle();
      expect(layers.value!.layers, hasLength(7));
    });
  });

  group('a layer\'s property tree and a property', () {
    test('close when the engine answers that there is none', () async {
      final ({
        DocumentSlice<LayerPropertiesState> tree,
        DocumentSlice<PropertyState> property,
      })
      held = heldOf(1, 91);
      final Calls tree = Calls(held.tree);
      final Calls property = Calls(held.property);
      await settle();
      // The engine's recorded words for something that is not there, as the answer to each read.
      final String refusal = recorded('facts.reopen.9.get_comp');
      h.engine
        ..layer(refusal, comp: 1, depth: 1, id: 91)
        ..property(refusal, comp: 1, layer: 91, path: 'transform/position');
      await h.edit();
      expectClosed(held.tree);
      expectClosed(held.property);
      expect((tree.count, property.count), (2, 2));
      expect(held.tree.error.value, isNull);
      expect(h.document.error.value, isNull, reason: 'a closing is no failure');
      await h.edit();
      expect(h.rounds.last, eagerReads);
    });

    test('close at their first read when the engine answers for another '
        'layer: a number that is no layer\'s id is a layer\'s place in its '
        'composition to it', () async {
      // No layer has the id 4. The fourth layer from the top is L0_3, whose id is 91, and the
      // engine answers a read of the layer 4 with its recorded reply for that one.
      h.engine
        ..layer(treeAtThePlayhead, comp: 1, depth: 1, id: 4)
        ..property(
          recorded('facts.same.2.get_property'),
          comp: 1,
          layer: 4,
          path: 'transform/position',
        );
      final LayerSlices asked = h.document.composition(1).layer(4);
      final DocumentSlice<LayerPropertiesState> tree = asked.properties();
      final DocumentSlice<PropertyState> property = asked.property(
        'transform/position',
      );
      final Calls treeCalls = Calls(tree);
      final Calls propertyCalls = Calls(property);
      await settle();
      expectClosed(tree, reason: 'it never showed another layer\'s tree');
      expectClosed(property);
      expect((treeCalls.count, propertyCalls.count), (1, 1));
      expect((tree.error.value, property.error.value), (null, null));
      expect(h.document.error.value, isNull, reason: 'a closing is no failure');

      // The same replies are the layer 91's own, and are read for whoever asks for that one.
      final ({
        DocumentSlice<LayerPropertiesState> tree,
        DocumentSlice<PropertyState> property,
      })
      held = heldOf(1, 91);
      Calls(held.tree);
      Calls(held.property);
      await settle();
      expect(held.tree.isClosed, isFalse);
      expect(held.property.value!.uid, 96);
    });

    test(
      'close, in a round that read no identity, when what they read is of '
      'something else than what they held, and take in nothing otherwise',
      () async {
        final ({
          DocumentSlice<LayerPropertiesState> tree,
          DocumentSlice<PropertyState> property,
        })
        held = heldOf(1, 91);
        Calls(held.tree);
        Calls(held.property);
        await settle();
        final PropertyState before = held.property.value!;
        h.engine
          ..state(asToolResult('no state', isError: true))
          ..project(asToolResult('no project', isError: true))
          ..property(
            withField(
              recorded('facts.same.2.get_property'),
              <Object>['value'],
              <double>[1, 2, 3],
            ),
            comp: 1,
            layer: 91,
            path: 'transform/position',
          );
        await h.edit();
        expect(held.property.isClosed, isFalse);
        expect(
          held.property.value,
          before,
          reason: 'the same uid: kept, not taken in',
        );
        expect(held.property.error.value, isNotNull);

        h.engine.property(
          withField(recorded('facts.same.2.get_property'), <Object>[
            'uid',
          ], 500),
          comp: 1,
          layer: 91,
          path: 'transform/position',
        );
        await h.edit();
        expectClosed(held.property);
      },
    );

    test('close when what they read comes to be of something else: a path can '
        'come to name another property, and an id another layer', () async {
      final ({
        DocumentSlice<LayerPropertiesState> tree,
        DocumentSlice<PropertyState> property,
      })
      held = heldOf(1, 91);
      final Calls tree = Calls(held.tree);
      final Calls property = Calls(held.property);
      await settle();
      expect(held.property.value!.uid, 96);

      // The same property with another value: the same uid, so it is the slice's still.
      h.engine.property(
        withField(
          recorded('facts.same.2.get_property'),
          <Object>['value'],
          <double>[1, 2, 3],
        ),
        comp: 1,
        layer: 91,
        path: 'transform/position',
      );
      await h.edit();
      expect(held.property.isClosed, isFalse);
      expect(held.property.value!.value, <double>[1, 2, 3]);

      h.engine
        ..property(
          withField(recorded('facts.same.2.get_property'), <Object>[
            'uid',
          ], 500),
          comp: 1,
          layer: 91,
          path: 'transform/position',
        )
        ..layer(
          withField(treeAtThePlayhead, <Object>['properties', 'uid'], 600),
          comp: 1,
          depth: 1,
          id: 91,
        );
      await h.edit();
      expectClosed(held.tree);
      expectClosed(held.property);
      expect((tree.count, property.count), (2, 3));

      // Asked for again, each is of what the path and the id name now.
      final LayerSlices layer = h.document.composition(1).layer(91);
      final DocumentSlice<PropertyState> again = layer.property(
        'transform/position',
      );
      Calls(again);
      Calls(layer.properties());
      await settle();
      expect(again.value!.uid, 500);
      expect(layer.properties().value!.root.uid, 600);
    });
  });

  test('a slice that closes holds no error any more', () async {
    final DocumentSlice<CompositionLayers> layers = h.document
        .composition(1)
        .layers;
    final Calls calls = Calls(layers);
    await settle();
    h.engine.composition(asToolResult('{}'), id: 1);
    await h.edit();
    expect(layers.error.value, isA<InternalErrorException>());
    // Nobody listens to its value any more: the next round lets go of it.
    calls.stop();
    final Calls errors = Calls(layers.error);
    await h.document.refresh();
    expect(layers.isClosed, isTrue);
    expect(layers.error.value, isNull);
    expect(errors.count, 1);
    expect(h.document.error.value, isNull);
  });
}
