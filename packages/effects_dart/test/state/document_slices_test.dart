// What the slices hold and whom they tell: each equals the engine's recorded answer after each
// kind of edit that can change it, and only the slices whose value changed are told.

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/reply_parsers.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/reads.dart';
import '../support/recorded_engine.dart';
import '../support/reply_changes.dart';

void main() {
  late Harness h;

  setUp(() => h = Harness());

  tearDown(() => h.expectAllAnswered());

  group('after each kind of edit, as the engine recorded it', () {
    test('the playhead is the active composition\'s time: 0 before it ever '
        'moved, and the engine\'s ticks as seconds after', () async {
      final DocumentSlice<PlayheadState> playhead = h.document.playhead;
      final Calls calls = Calls(playhead);
      final Calls selection = Calls(h.document.selection);
      final Calls active = Calls(h.document.activeComposition);
      await settle();
      expect(playhead.value!.composition, 1);
      expect(playhead.value!.ticks, 0);
      expect(playhead.value!.seconds, 0.0);

      // time.set to 3 seconds
      h.engine.state(recorded('facts.playhead.1.get_state'));
      await h.edit();
      expect(playhead.value!.ticks, 762048000000);
      expect(playhead.value!.seconds, 3.0);
      expect(playhead.value!.ticksOf(177), 762048000000, reason: 'nested');

      // time.go to the end
      h.engine.state(recorded('facts.time.go.5.get_state'));
      await h.edit();
      expect(playhead.value!.seconds, 9.966666666666667);
      expect(
        playhead.value,
        parse(
          const ReadState(),
          recorded('facts.time.go.5.get_state'),
        ).playhead,
      );

      // another composition made active: its own time
      h.engine.state(recorded('facts2.start.1.get_state'));
      await h.edit();
      expect(playhead.value!.composition, 382);
      expect(playhead.value!.ticks, 0, reason: 'its time never moved');
      expect(playhead.value!.secondsOf(1), 4.966666666666667);

      // no composition
      h.engine.state(recorded('facts.reopen.7.get_state'));
      await h.edit();
      expect(
        playhead.value,
        const PlayheadState(composition: null, times: <int, int>{}),
      );
      expect(playhead.value!.seconds, 0.0);

      expect(calls.count, 5);
      expect(selection.count, 3, reason: 'first read, new composition, reopen');
      expect(active.count, 3);
    });

    test(
      'the selection is the layers, properties and items the engine lists',
      () async {
        final DocumentSlice<SelectionState> selection = h.document.selection;
        final Calls calls = Calls(selection);
        final Calls playhead = Calls(h.document.playhead);
        await settle();

        Future<void> after(String state, SelectionState expected) async {
          h.engine.state(recorded(state));
          await h.edit();
          expect(selection.value, expected, reason: state);
          expect(
            selection.value,
            parse(const ReadState(), recorded(state)).selection,
            reason: state,
          );
        }

        const Map<int, CompositionSelection> other =
            <int, CompositionSelection>{
              177: CompositionSelection(
                layers: <int>[314],
                properties: <PropertyReference>[
                  PropertyReference(layer: 242, uid: 341),
                ],
              ),
            };
        // layer.select
        await after(
          'facts.layer.select.5.get_state',
          const SelectionState(
            active: CompositionSelection(layers: <int>[138]),
            others: other,
            projectItems: <int>[177],
          ),
        );
        // edit.selectAll
        await after(
          'facts.edit.selectAll.5.get_state',
          const SelectionState(
            active: CompositionSelection(
              layers: <int>[345, 138, 115, 91, 67, 43, 2],
            ),
            others: other,
            projectItems: <int>[177],
          ),
        );
        // edit.deselectAll
        await after(
          'facts.edit.deselectAll.5.get_state',
          const SelectionState(others: other, projectItems: <int>[177]),
        );
        // comp.activateRecent: the other composition's own selection becomes the active one's
        await after(
          'facts.comp.activateRecent.5.get_state',
          const SelectionState(
            active: CompositionSelection(
              layers: <int>[314],
              properties: <PropertyReference>[
                PropertyReference(layer: 242, uid: 341),
              ],
            ),
            projectItems: <int>[177],
          ),
        );
        // project.delete: the Project panel's selection
        await after('facts.ids_comp.5.get_state', const SelectionState());
        // comp.new: each other open composition keeps its own
        await after(
          'facts2.start.1.get_state',
          const SelectionState(
            others: <int, CompositionSelection>{
              1: CompositionSelection(layers: <int>[370]),
              ...other,
            },
            projectItems: <int>[382],
          ),
        );
        expect(calls.count, 7);
        expect(
          playhead.count,
          5,
          reason:
              'the first read, the time the recorded selection was made at, '
              'and each of the three other compositions made active',
        );
      },
    );

    test('the active composition is the one the engine names, with the open '
        'ones and the recent ones', () async {
      final DocumentSlice<ActiveCompositionState> active =
          h.document.activeComposition;
      final Calls calls = Calls(active);
      await settle();
      expect(
        active.value,
        const ActiveCompositionState(
          active: 1,
          open: <int>[1, 177],
          recent: <int>[177],
        ),
      );
      Future<void> after(String state, ActiveCompositionState expected) async {
        h.engine.state(recorded(state));
        await h.edit();
        expect(active.value, expected, reason: state);
      }

      await after(
        'facts.comp.activateRecent.5.get_state',
        const ActiveCompositionState(
          active: 177,
          open: <int>[1, 177],
          recent: <int>[1],
        ),
      );
      await after(
        'facts.ids_comp.5.get_state',
        const ActiveCompositionState(
          active: 1,
          open: <int>[1],
          recent: <int>[1],
        ),
      );
      await after(
        'facts.reopen.7.get_state',
        const ActiveCompositionState(
          active: null,
          open: <int>[],
          recent: <int>[],
        ),
      );
      await after(
        'facts2.start.1.get_state',
        const ActiveCompositionState(
          active: 382,
          open: <int>[1, 177, 382],
          recent: <int>[1, 177],
        ),
      );
      // A selection alone changes nothing here.
      h.engine.state(
        withField(
          recorded('facts2.start.1.get_state'),
          <Object>['state', 'selected_layers'],
          <int>[5],
        ),
      );
      await h.edit();
      expect(calls.count, 5);
    });

    test(
      'the project and its compositions are the items the engine lists',
      () async {
        final DocumentSlice<ProjectState> project = h.document.project;
        final DocumentSlice<CompositionsState> compositions =
            h.document.compositions;
        final Calls projectCalls = Calls(project);
        final Calls compositionCalls = Calls(compositions);
        await settle();

        Future<void> after(String line, List<int> ids) async {
          h.engine.project(line);
          await h.edit();
          final ProjectAnswer answer = parse(const ReadProject(), line);
          expect(project.value, answer.project);
          expect(compositions.value, answer.compositions);
          expect(
            compositions.value!.compositions.map(
              (CompositionSummary c) => c.id,
            ),
            ids,
          );
        }

        // project.delete of a composition
        await after(recorded('facts.ids_comp.6.get_project'), <int>[1]);
        // its undo
        await after(recorded('facts.ids_comp.11.get_project'), <int>[1, 177]);
        // comp.new
        await after(recorded('facts2.start.2.get_project'), <int>[1, 177, 382]);
        expect(
          compositions.value!.compositions.last,
          isA<CompositionSummary>()
              .having((CompositionSummary c) => c.name, 'name', 'S2')
              .having((CompositionSummary c) => c.layerCount, 'layerCount', 0),
        );
        // a background import the jobs read applied
        await after(entryOf(recorded('jobline.line_first.2.batch'), 1), <int>[
          1,
          177,
        ]);
        expect(
          project.value!.items.last,
          const ProjectItem(
            id: 370,
            name: 'photo.png',
            type: 'Image',
            label: 'Lavender',
            missing: false,
            size: ItemSize(64, 48),
          ),
        );
        expect((projectCalls.count, compositionCalls.count), (5, 5));
        // a save: the path and the dirty flag, which are not the compositions'
        h.engine.project(
          savedAt(
            entryOf(recorded('jobline.line_first.2.batch'), 1),
            'a.ecproj',
          ),
        );
        // Nothing holds an id here, so the changed path closes nothing.
        await h.edit();
        expect(project.value!.path, 'a.ecproj');
        expect(project.value!.dirty, isFalse);
        expect((projectCalls.count, compositionCalls.count), (6, 5));
        // another project opened, with nothing in it
        await after(recorded('facts.reopen.8.get_project'), <int>[]);
        expect(project.value!.items, isEmpty);
        expect((projectCalls.count, compositionCalls.count), (7, 6));
      },
    );

    test('a composition\'s layers, figures and work area are those the engine '
        'answers, and each is told apart from the others', () async {
      final CompositionSlices composition = h.document.composition(1);
      final Calls layers = Calls(composition.layers);
      final Calls settings = Calls(composition.settings);
      final Calls workArea = Calls(composition.workArea);
      h.engine
        ..composition(recorded('facts2.ids_layer.2.get_comp'))
        ..project(recorded('facts2.ids_layer.1.get_project'));
      await settle();

      Future<void> after(String name) async {
        final String line = recorded(name);
        h.engine.composition(line);
        await h.edit();
        final CompositionAnswer answer = parse(const ReadComposition(1), line);
        expect(composition.layers.value, answer.layers, reason: name);
        expect(composition.settings.value, answer.settings, reason: name);
        expect(composition.workArea.value, answer.workArea, reason: name);
      }

      List<int> ids() => <int>[
        for (final LayerState layer in composition.layers.value!.layers)
          layer.id,
      ];

      // edit.clear of a layer
      await after('facts2.ids_layer.7.get_comp');
      expect(ids(), <int>[345, 138, 115, 91, 43, 2]);
      // its undo
      await after('facts2.ids_layer.12.get_comp');
      expect(ids(), <int>[345, 138, 115, 91, 67, 43, 2]);
      // layer.newNull
      await after('facts2.ids_reuse.3.get_comp');
      expect(ids(), <int>[370, 345, 138, 115, 91, 67, 43, 2]);
      expect(composition.layers.value!.layers.first.type, 'Null');
      expect((layers.count, settings.count, workArea.count), (4, 1, 1));
      // its undo, and another made in its place
      await after('facts2.ids_reuse.8.get_comp');
      await after('facts2.ids_reuse.13.get_comp');
      expect(composition.layers.value!.layers.first.name, 'R2');
      expect((layers.count, settings.count, workArea.count), (6, 1, 1));
      // comp.workArea
      await after('facts2.workarea.7.get_comp');
      expect(composition.workArea.value, const WorkArea(start: 1, end: 5));
      expect((layers.count, settings.count, workArea.count), (6, 1, 2));
      // view.res.half, which changes nothing but the composition's resolution
      await after('facts2.resolution.7.get_comp');
      expect(composition.settings.value!.resolution, 'Half');
      expect((layers.count, settings.count, workArea.count), (6, 2, 2));
    });

    test(
      'a property is the value and the keyframes the engine answers',
      () async {
        const String path = 'transform/opacity';
        final DocumentSlice<PropertyState> opacity = h.document
            .composition(1)
            .layer(43)
            .property(path);
        h.engine.property(
          recorded('b2facts.stale.0.get_property'),
          comp: 1,
          path: path,
        );
        final Calls calls = Calls(opacity);
        await settle();
        expect(
          opacity.value,
          const PropertyState(
            uid: 54,
            type: 'scalar',
            value: 100.0,
            animated: false,
            time: 0,
            keys: <PropertyKeyframe>[],
          ),
        );

        // set_property: the engine answers the edit with the property as a read of it answers.
        h.engine.property(
          recorded('b2facts.stale.1.set_property'),
          comp: 1,
          path: path,
        );
        await h.edit();
        expect(opacity.value!.value, 77.0);

        // undo
        h.engine.property(
          recorded('b2facts.stale.3.get_property'),
          comp: 1,
          path: path,
        );
        await h.edit();
        expect(opacity.value!.value, 100.0);

        // add_keyframe
        h.engine.property(
          recorded('facts.replies.1.add_keyframe'),
          comp: 1,
          path: path,
        );
        await h.edit();
        expect(
          opacity.value,
          const PropertyState(
            uid: 54,
            type: 'scalar',
            value: 10.0,
            animated: true,
            time: 9.966666666666667,
            keys: <PropertyKeyframe>[
              PropertyKeyframe(
                time: 1,
                compTime: 1,
                layerTime: 1,
                value: 10.0,
                inInterpolation: 'Linear',
                outInterpolation: 'Linear',
              ),
            ],
          ),
        );
        expect(calls.count, 4);
      },
    );

    test('a layer\'s property tree is the groups at depth 1 and what is in '
        'them deeper', () async {
      final LayerSlices layer = h.document.composition(1).layer(91);
      final String whole = treeAtThePlayhead;
      h.engine
        ..layer(truncatedAt(whole, 1), comp: 1, depth: 1)
        ..layer(whole, comp: 1, depth: 16);
      final DocumentSlice<LayerPropertiesState> groups = layer.properties();
      final DocumentSlice<LayerPropertiesState> tree = layer.properties(
        depth: 16,
      );
      final Calls groupCalls = Calls(groups);
      final Calls treeCalls = Calls(tree);
      await settle();
      expect(h.rounds.single.sublist(4), <String>[
        'get_layer {"comp":1,"layer":"@91","depth":1}',
        'get_layer {"comp":1,"layer":"@91","depth":16}',
      ]);
      expect(
        groups.value!.root.children!.map(
          (PropertyNode group) => '${group.name}: ${group.truncated}',
        ),
        <String>[
          'Masks: false',
          'Effects: false',
          'Transform: true',
          'Material Options: true',
        ],
      );
      expect(tree.value, parse(const ReadLayerProperties(1, 91, 16), whole));
      expect(tree.value!.root.children![2].children, hasLength(8));

      // A property deep in the tree set: the deep tree shows it, the groups hold nothing of it.
      const List<Object> position = <Object>[
        'properties',
        'children',
        2,
        'children',
        1,
        'value',
      ];
      h.engine.layer(
        withField(whole, position, <double>[1, 2, 3]),
        comp: 1,
        depth: 16,
      );
      await h.edit();
      expect(tree.value!.root.children![2].children![1].value, <double>[
        1,
        2,
        3,
      ]);
      expect((groupCalls.count, treeCalls.count), (1, 2));
    });

    test('a layer\'s property tree shows a mask\'s mode, an effect and a '
        'property\'s expression, and tells of a change of each', () async {
      final String whole = treeAtThePlayhead;
      // The layer with a mask and an effect, each as a group not opened yet, as the engine
      // answers a tree two groups deep.
      String tree({
        String mode = 'Add',
        bool inverted = false,
        String? expression,
      }) {
        final String line = withEffect(
          withMask(
            whole,
            name: 'Mask 1',
            mode: mode,
            inverted: inverted,
            uid: 120,
          ),
          effect: 'ec.blur.gaussian',
          name: 'Gaussian Blur',
          uid: 130,
        );
        return expression == null
            ? line
            : withField(line, <Object>[
                'properties',
                'children',
                2,
                'children',
                1,
                'expression',
              ], expression);
      }

      h.engine.layer(tree(), comp: 1, depth: 2);
      final DocumentSlice<LayerPropertiesState> properties = h.document
          .composition(1)
          .layer(91)
          .properties(depth: 2);
      final Calls calls = Calls(properties);
      await settle();
      PropertyNode mask() => properties.value!.root.children![0].children![0];
      PropertyNode position() =>
          properties.value!.root.children![2].children![1];
      expect(mask().mask, const PropertyMask(mode: 'Add', inverted: false));
      expect(
        properties.value!.root.children![1].children![0].effect,
        'ec.blur.gaussian',
      );
      expect(position().expression, isNull);

      // The mask's mode is changed, then it is inverted, then the position is given an expression.
      h.engine.layer(tree(mode: 'Subtract'), comp: 1, depth: 2);
      await h.edit();
      expect(
        mask().mask,
        const PropertyMask(mode: 'Subtract', inverted: false),
      );
      h.engine.layer(tree(mode: 'Subtract', inverted: true), comp: 1, depth: 2);
      await h.edit();
      expect(mask().mask, const PropertyMask(mode: 'Subtract', inverted: true));
      h.engine.layer(
        tree(mode: 'Subtract', inverted: true, expression: 'time*90'),
        comp: 1,
        depth: 2,
      );
      await h.edit();
      expect(position().expression, 'time*90');
      expect(calls.count, 4);
      // The same again tells nobody.
      await h.edit();
      expect(calls.count, 4);
    });

    test('a property shows what its expression gives and why it failed, and '
        'tells of a change of each', () async {
      const String path = 'transform/position';
      final String own = recorded('facts.same.2.get_property');
      void answer(String line) => h.engine.property(line, comp: 1, path: path);

      answer(own);
      final DocumentSlice<PropertyState> property = h.document
          .composition(1)
          .layer(91)
          .property(path);
      final Calls calls = Calls(property);
      await settle();
      expect(property.value!.evaluated, isNull);
      expect(property.value!.expressionError, isNull);

      // The property is given an expression, the playhead moves on under it, and then the
      // expression is made to fail: the engine answers the property's own value again, and why.
      answer(withExpression(own, text: 'e', evaluated: <double>[100, 540, 0]));
      await h.edit();
      expect(property.value!.evaluated, <double>[100, 540, 0]);
      answer(withExpression(own, text: 'e', evaluated: <double>[190, 540, 0]));
      await h.edit();
      expect(property.value!.evaluated, <double>[190, 540, 0]);
      answer(
        withExpression(
          own,
          text: 'e',
          evaluated: property.value!.value,
          error: 'Error at line 1: no',
        ),
      );
      await h.edit();
      expect(property.value!.evaluated, property.value!.value);
      expect(property.value!.expressionError, 'Error at line 1: no');
      expect(calls.count, 4);
      // The same again tells nobody.
      await h.edit();
      expect(calls.count, 4);
      expect(property.error.value, isNull);
    });
  });

  group('only what changed is told', () {
    test(
      'a layer\'s change tells its composition\'s layers, and not another '
      'composition\'s, nor the project\'s when the project did not change',
      () async {
        final String first = recorded('facts.fields.2.get_comp');
        h.engine.composition(asComposition(first, 177));
        final Calls layers = Calls(h.document.composition(1).layers);
        final Calls others = Calls(h.document.composition(177).layers);
        final Calls project = Calls(h.document.project);
        final Calls compositions = Calls(h.document.compositions);
        await settle();
        expect(
          (layers.count, others.count, project.count, compositions.count),
          (1, 1, 1, 1),
        );

        // One layer of the first composition renamed, which the project's reply holds nothing of.
        h.engine.composition(
          withField(first, <Object>['layers', 3, 'name'], 'Renamed'),
        );
        await h.edit();
        expect(
          (layers.count, others.count, project.count, compositions.count),
          (2, 1, 1, 1),
        );
        expect(
          h.document.composition(1).layers.value!.layers[3].name,
          'Renamed',
        );

        // A layer deleted, as recorded: the project counts the composition's layers, so it changed.
        h.engine
          ..composition(recorded('facts2.ids_layer.7.get_comp'))
          ..project(recorded('facts2.ids_layer.6.get_project'));
        await h.edit();
        expect(
          (layers.count, others.count, project.count, compositions.count),
          (3, 1, 2, 2),
        );
      },
    );

    test('a listener of a layer is told when that layer changes and not when '
        'another does', () async {
      final CompositionSlices composition = h.document.composition(1);
      h.engine
        ..composition(recorded('facts2.ids_layer.2.get_comp'))
        ..project(recorded('facts2.ids_layer.1.get_project'));
      final Map<int, DocumentSlice<LayerState>> rows =
          <int, DocumentSlice<LayerState>>{
            for (final int id in <int>[345, 91, 67, 43])
              id: composition.layer(id).row,
          };
      final Map<int, Calls> calls = rows.map(
        (int id, DocumentSlice<LayerState> row) =>
            MapEntry<int, Calls>(id, Calls(row)),
      );
      await settle();
      expect(h.transport.lines, hasLength(1));
      expect(
        rows[43]!.value,
        isA<LayerState>()
            .having((LayerState l) => l.name, 'name', 'L0_1')
            .having((LayerState l) => l.index, 'index', 6),
      );
      Map<int, int> counts() =>
          calls.map((int id, Calls c) => MapEntry<int, int>(id, c.count));
      expect(counts(), <int, int>{345: 1, 91: 1, 67: 1, 43: 1});

      // Layer 67 deleted, as recorded: the layer below it moves up a place, the ones above it
      // stay as they were, and its own row is gone.
      final String deleted = recorded('facts2.ids_layer.7.get_comp');
      h.engine
        ..composition(deleted)
        ..project(recorded('facts2.ids_layer.6.get_project'));
      await h.edit();
      expect(counts(), <int, int>{345: 1, 91: 1, 67: 2, 43: 2});
      expect(rows[43]!.value!.index, 5);
      expect(rows[67]!.isClosed, isTrue);
      expect(rows[67]!.value, isNull);

      // One layer renamed: its row alone.
      h.engine.composition(
        withField(deleted, <Object>['layers', 3, 'name'], 'Renamed'),
      );
      await h.edit();
      expect(counts(), <int, int>{345: 1, 91: 2, 67: 2, 43: 2});
      expect(rows[91]!.value!.name, 'Renamed');
    });

    test(
      'a property\'s listener is not told of an edit to another property',
      () async {
        final LayerSlices solid = h.document.composition(1).layer(43);
        final LayerSlices other = h.document.composition(1).layer(91);
        h.engine
          ..property(
            recorded('b2facts.stale.0.get_property'),
            comp: 1,
            path: 'transform/opacity',
          )
          ..property(
            recorded('facts.same.2.get_property'),
            comp: 1,
            path: 'transform/position',
          );
        final Calls opacity = Calls(solid.property('transform/opacity'));
        final Calls position = Calls(other.property('transform/position'));
        await settle();
        expect((opacity.count, position.count), (1, 1));

        h.engine.property(
          recorded('b2facts.stale.1.set_property'),
          comp: 1,
          path: 'transform/opacity',
        );
        await h.edit();
        expect((opacity.count, position.count), (2, 1));
        expect(h.rounds.last.sublist(4), <String>[
          'get_property {"comp":1,"layer":"@43","path":"transform/opacity"}',
          'get_property {"comp":1,"layer":"@91","path":"transform/position"}',
        ], reason: 'both were read');
      },
    );

    test('a round that reads what the last one read tells nobody, and the '
        'values stay the objects they were', () async {
      h.engine.property(
        recorded('facts.same.2.get_property'),
        comp: 1,
        path: 'transform/position',
      );
      final CompositionSlices composition = h.document.composition(1);
      final List<DocumentSlice<Object>> slices = <DocumentSlice<Object>>[
        h.document.project,
        h.document.compositions,
        h.document.activeComposition,
        h.document.selection,
        h.document.playhead,
        composition.settings,
        composition.layers,
        composition.workArea,
        composition.layer(91).row,
        composition.layer(91).property('transform/position'),
      ];
      final List<Calls> calls = slices.map(Calls.new).toList();
      await settle();
      final List<Object?> values = <Object?>[
        for (final DocumentSlice<Object> slice in slices) slice.value,
      ];
      expect(values, everyElement(isNotNull));
      await h.edit();
      // Written again by the engine with nothing in it changed, so that it is parsed anew.
      h.engine
        ..state(
          changed(recorded('facts.fields.0.get_state'), (
            Map<String, Object?> json,
          ) {
            json['unread'] = 1;
          }),
        )
        ..project(
          withField(recorded('facts.fields.1.get_project'), <Object>[
            'time',
          ], 4.5),
        )
        ..composition(
          changed(recorded('facts.fields.2.get_comp'), (
            Map<String, Object?> json,
          ) {
            json['unread'] = 1;
          }),
        );
      await h.edit();
      expect(h.transport.lines, hasLength(3));
      expect(calls.map((Calls c) => c.count), everyElement(1));
      for (int index = 0; index < slices.length; index++) {
        expect(slices[index].value, same(values[index]));
      }
    });

    test(
      'a change of the project that is no change of its compositions tells '
      'the project alone, and a change of the selection the selection alone',
      () async {
        final Calls project = Calls(h.document.project);
        final Calls compositions = Calls(h.document.compositions);
        final Calls selection = Calls(h.document.selection);
        final Calls playhead = Calls(h.document.playhead);
        final Calls active = Calls(h.document.activeComposition);
        await settle();
        h.engine
          ..project(
            withField(recorded('facts.fields.1.get_project'), <Object>[
              'dirty',
            ], false),
          )
          ..state(recorded('facts.layer.select.5.get_state'));
        await h.edit();
        expect(
          (
            project.count,
            compositions.count,
            selection.count,
            playhead.count,
            active.count,
          ),
          (2, 1, 2, 2, 1),
          reason: 'the recorded selection was made at another time',
        );
      },
    );
  });

  group('a property set, then changed again before the round', () {
    const String path = 'transform/opacity';
    test('shows the later value, and never the one the first call answered', () async {
      h
        ..answerRecordedEdits()
        ..engine.property(
          recorded('b2facts.stale.0.get_property'),
          comp: 1,
          path: path,
        );
      final DocumentSlice<PropertyState> opacity = h.document
          .composition(1)
          .layer(43)
          .property(path);
      final List<Object?> shown = <Object?>[];
      opacity.addListener(() => shown.add(opacity.value?.value));
      await settle();
      expect(shown, <Object?>[100.0]);

      // The set is answered with 77, and the undo after it is answered before any round reads:
      // the round that follows them both is answered as the engine recorded it after the undo.
      h.transport.holdLines = true;
      final Future<String?> set = h.document.engine.mcp(setOpacityLine);
      final Future<String?> undo = h.document.engine.mcp(undoLine);
      await settle();
      h.transport
        ..answerHeld()
        ..answerHeld();
      expect(textOf((await set)!), contains('"value":77.0'));
      await undo;
      await settle();
      h.engine.property(
        recorded('b2facts.stale.3.get_property'),
        comp: 1,
        path: path,
      );
      while (h.transport.held.isNotEmpty) {
        h.transport.answerHeld();
        await settle();
      }
      expect(opacity.value!.value, 100.0);
      expect(shown, <Object?>[100.0], reason: '77 was never shown');
      expect(
        h.rounds.last.last,
        'get_property {"comp":1,"layer":"@43","path":"transform/opacity"}',
        reason: 'the round read the property though the set answered it',
      );

      // Set to 77 again, and then to 33, as the recordings set it, before any round reads: a
      // read of the property then answers what the engine answered the later set with.
      const String setTo33 =
          '{"jsonrpc":"2.0","id":425,"method":"tools/call","params":{"name":"set_property",'
          '"arguments":{"comp":"C0","layer":"L0_1","path":"transform/opacity","value":33.0}}}';
      h.engine.answers('set_property', <String, Object?>{
        'comp': 'C0',
        'layer': 'L0_1',
        'path': path,
        'value': 33.0,
      }, recorded('facts2.uids.1.set_property'));
      final Future<String?> first = h.document.engine.mcp(setOpacityLine);
      final Future<String?> later = h.document.engine.mcp(setTo33);
      await settle();
      h.transport
        ..answerHeld()
        ..answerHeld();
      expect(textOf((await first)!), contains('"value":77.0'));
      expect(textOf((await later)!), contains('"value":33.0'));
      await settle();
      h.engine.property(
        recorded('facts2.uids.1.set_property'),
        comp: 1,
        path: path,
      );
      while (h.transport.held.isNotEmpty) {
        h.transport.answerHeld();
        await settle();
      }
      expect(opacity.value!.value, 33.0);
      expect(shown, <Object?>[100.0, 33.0], reason: '77 was never shown');
    });
  });
}
