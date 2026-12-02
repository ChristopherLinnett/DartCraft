// The example editor's timeline on a device, over a running EffectCraft engine: each of its four
// operations is done by a finger on the rows, and then the engine is asked what it holds, which is
// what the timeline shows. An undo after each gives back the state the engine had.

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/edit_turn.dart';
import 'package:effects_dart_example/editor/timeline/bar_places.dart';
import 'package:effects_dart_example/editor/timeline/layer_row.dart';
import 'package:effects_dart_example/editor/timeline/timeline_pane.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';
import 'package:material_ui/material_ui.dart';

import '../test/timeline_fake.dart'
    show FakeComposition, expectSaid, refusalOf, sayState;
import 'editor_steps.dart';
import 'engine_questions.dart';
import 'timeline_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late EffectsDocument document;
  late EditTurn edits;
  late int composition;
  late CompositionSlices slices;

  /// A composition [duration] seconds long of a solid for each of [names], the first at the bottom,
  /// as [making] changes it, shown as a timeline.
  Future<void> show(
    WidgetTester tester, {
    List<String> names = const <String>['A', 'B', 'C'],
    double duration = 10,
    Future<void> Function()? making,
  }) async {
    document = (await tester.runAsync(
      () => made(
        EffectsDocument.start(),
        'the started document',
        end: (held) => held.dispose(),
      ),
    ))!;
    final EffectsEngine engine = document.engine;
    await tester.runAsync(() async {
      composition =
          ((await answered(
                    engine.comp.new_(
                      name: 'Main',
                      width: 640,
                      height: 360,
                      frameRate: 30,
                      duration: duration,
                    ),
                    'the made composition',
                  ))!
                  as Map<String, Object?>)['comp']!
              as int;
      for (final String name in names) {
        await answered(
          engine.layer.newSolid(name: name),
          'the solid layer $name',
        );
      }
      if (making != null) {
        await answered(making(), 'the composition, as the test changes it');
      }
    });
    slices = document.composition(composition);
    edits = EditTurn();
    await answered(
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeArea(
              child: TimelinePane(document: document, edits: edits),
            ),
          ),
        ),
      ),
      'the timeline laid out on the screen',
    );
    await waitFor(
      tester,
      () => find.byType(LayerRow).evaluate().length >= names.length,
      'rows',
    );
    await settleFrames(tester, 'the rest after the rows came');
  }

  /// What the engine holds of each layer of the composition, from the top one down: asked of the
  /// engine itself, past the document's own reads.
  Future<List<Map<String, Object?>>> engineLayers(WidgetTester tester) async {
    final Object? reply = await tester.runAsync<Object?>(
      () => askTool(document.engine.mcp, EngineTools.getComp, <String, Object?>{
        'comp': composition,
      }),
    );
    return <Map<String, Object?>>[
      for (final Object? layer
          in (reply! as Map<String, Object?>)['layers']! as List<Object?>)
        layer! as Map<String, Object?>,
    ];
  }

  /// What the engine holds of each layer itself, its keyframes and its effects among it, by its id.
  Future<Map<Object?, Object?>> engineTrees(WidgetTester tester) async =>
      <Object?, Object?>{
        for (final Map<String, Object?> layer in await engineLayers(tester))
          layer['id']: await tester.runAsync<Object?>(
            () => askTool(
              document.engine.mcp,
              EngineTools.getLayer,
              <String, Object?>{'comp': composition, 'layer': layer['id']},
            ),
          ),
      };

  /// The labels of the engine's history up to the step it is at.
  Future<List<Object?>> engineSteps(WidgetTester tester) async {
    final Map<String, Object?> history =
        (await tester.runAsync<Object?>(
              () => askTool(document.engine.mcp, EngineTools.history),
            ))!
            as Map<String, Object?>;
    return <Object?>[
      for (final Object? state in history['states']! as List<Object?>)
        if (state case {
          'line': true,
          'future': false,
          'label': final Object? it,
        })
          it,
    ];
  }

  /// The layers as the timeline holds them: the document's slice, which a row is made of.
  List<LayerState> timelineLayers() => slices.layers.value!.layers;

  /// Whether the timeline's layers are [held], the engine's own answer for each.
  bool timelineHolds(List<Map<String, Object?>> held) {
    final List<LayerState> shown = timelineLayers();
    return shown.length == held.length &&
        <bool>[
          for (int place = 0; place < shown.length; place++)
            shown[place].id == held[place]['id'] &&
                shown[place].index == held[place]['index'] &&
                shown[place].inPoint == held[place]['in'] &&
                shown[place].outPoint == held[place]['out'] &&
                shown[place].start == held[place]['start'],
        ].every((bool same) => same);
  }

  /// Holds that the timeline's layers say what the engine's do, and that each bar is drawn where
  /// its layer is.
  void expectAgree(WidgetTester tester, List<Map<String, Object?>> engineSays) {
    final List<LayerState> shown = timelineLayers();
    expect(shown, hasLength(engineSays.length));
    // The rows as they stand on the screen, the top one first. A layer shown in the list is no row
    // drawn in that place: a reorder is held by the order a person sees the rows in.
    final List<LayerRow> drawn =
        tester.widgetList<LayerRow>(find.byType(LayerRow)).toList()..sort(
          (LayerRow one, LayerRow other) => tester
              .getTopLeft(find.byWidget(one))
              .dy
              .compareTo(tester.getTopLeft(find.byWidget(other)).dy),
        );
    expect(
      <int>[for (final LayerRow row in drawn) row.layer],
      <int>[
        for (final Map<String, Object?> held in engineSays) held['id']! as int,
      ],
      reason: 'the rows stand in the order the engine has its layers',
    );
    final double perSecond = pixelsPerSecond(tester);
    final double origin = tester.getTopLeft(find.byType(LayerRow).first).dx;
    for (int place = 0; place < shown.length; place++) {
      final Map<String, Object?> held = engineSays[place];
      expect(shown[place].id, held['id'], reason: 'the layer at place $place');
      expect(shown[place].name, held['name']);
      expect(shown[place].index, held['index']);
      expect(shown[place].inPoint, held['in']);
      expect(shown[place].outPoint, held['out']);
      expect(shown[place].start, held['start']);
      final Rect bar = barAt(tester, place);
      final BarPlaces where = BarPlaces(
        start: perSecond * (held['in']! as num),
        end: perSecond * (held['out']! as num),
        row: tester.getSize(find.byType(LayerRow).first).width - handleWidth,
      );
      expect(
        bar.left,
        closeTo(origin + handleWidth + where.left, 0.5),
        reason: '${held['name']} starts where the engine says',
      );
      expect(
        bar.right,
        closeTo(origin + handleWidth + where.right, 0.5),
        reason: '${held['name']} stops where the engine says',
      );
    }
  }

  /// Waits until [done], which [reason] says of what a finger did, and until that has settled, so
  /// that the next one begins what it is for.
  Future<void> settled(
    WidgetTester tester,
    bool Function() done,
    String reason,
  ) async {
    await waitFor(tester, done, reason);
    await waitFor(tester, () => edits.value, 'the end of $reason');
    await settleFrames(tester, 'the rest after $reason');
  }

  /// Waits until the timeline holds [what] and what made it has settled, and holds that the engine's
  /// layers are what the timeline shows.
  Future<List<Map<String, Object?>>> after(
    WidgetTester tester,
    bool Function(List<LayerState> layers) what,
    String reason,
  ) async {
    await settled(tester, () => what(timelineLayers()), reason);
    final List<Map<String, Object?>> held = await engineLayers(tester);
    expectAgree(tester, held);
    return held;
  }

  /// Puts the playhead at [seconds] by a tap on the ruler.
  Future<void> putPlayhead(WidgetTester tester, double seconds) async {
    await tester.tapAt(rulerAt(tester, seconds));
    await settled(
      tester,
      () => document.playhead.value?.secondsOf(composition) == seconds,
      'the playhead at $seconds',
    );
  }

  /// Waits until the layers of [ids], which are [what], are selected and no other.
  Future<void> selected(WidgetTester tester, List<int> ids, String what) =>
      settled(
        tester,
        () => listEquals(document.selection.value?.active.layers, ids),
        'the selection of $what',
      );

  /// Takes the last step back, and holds that the engine has what it had before the step.
  Future<void> undoTo(
    WidgetTester tester,
    List<Map<String, Object?>> before,
  ) async {
    await tester.runAsync(
      () => answered(document.undo(), 'the undo, asked of the document'),
    );
    await waitFor(tester, () => timelineHolds(before), 'the undo');
    await settleFrames(tester, 'the rest after the undo');
    final List<Map<String, Object?>> held = await engineLayers(tester);
    expect(
      held,
      equals(before),
      reason: 'an undo gives the engine its state back',
    );
    expectAgree(tester, held);
  }

  boundedTestWidgets(
    'a bar dragged along the rows moves its layer, and an undo '
    'moves it back',
    (WidgetTester tester) async {
      await show(tester);
      final List<Map<String, Object?>> before = await engineLayers(tester);
      expectAgree(tester, before);
      expect(
        <Object?>[for (final Map<String, Object?> l in before) l['name']],
        <String>['C', 'B', 'A'],
      );

      final Rect start = barOf(tester, 'B');
      final TestGesture finger = await holdFinger(
        tester,
        start.center,
        Offset(pixelsPerSecond(tester), 0),
      );
      await finger.up();
      final List<Map<String, Object?>> held = await after(
        tester,
        (List<LayerState> layers) => layers[1].inPoint == 1,
        'the move',
      );
      expect(
        <Object?>[held[1]['in'], held[1]['out'], held[1]['start']],
        <num>[1, 11, 1],
      );
      expect(
        <Object?>[held[0]['in'], held[2]['in']],
        <num>[0, 0],
        reason: 'the others stay',
      );

      await undoTo(tester, before);
    },
  );

  boundedTestWidgets(
    'the ends of a bar dragged trim its layer, and an undo of each '
    'gives it back',
    (WidgetTester tester) async {
      await show(tester);
      final List<Map<String, Object?>> before = await engineLayers(tester);
      final Rect start = barOf(tester, 'A');

      TestGesture finger = await holdFinger(
        tester,
        Offset(start.left + 4, start.center.dy),
        Offset(pixelsPerSecond(tester) * 2, 0),
      );
      await finger.up();
      final List<Map<String, Object?>> trimmed = await after(
        tester,
        (List<LayerState> layers) => layers[2].inPoint == 2,
        'the trim of the start',
      );
      expect(<Object?>[trimmed[2]['in'], trimmed[2]['out']], <num>[2, 10]);

      finger = await holdFinger(
        tester,
        Offset(start.right - 4, start.center.dy),
        Offset(-pixelsPerSecond(tester) * 3, 0),
      );
      await finger.up();
      final List<Map<String, Object?>> both = await after(
        tester,
        (List<LayerState> layers) => layers[2].outPoint == 7,
        'the trim of the end',
      );
      expect(<Object?>[both[2]['in'], both[2]['out']], <num>[2, 7]);

      await undoTo(tester, trimmed);
      await undoTo(tester, before);
    },
  );

  boundedTestWidgets(
    'a layer selected is split at the playhead, which a tap on the '
    'ruler puts, and an undo joins it again',
    (WidgetTester tester) async {
      await show(tester);
      final List<Map<String, Object?>> before = await engineLayers(tester);

      await putPlayhead(tester, 4);
      await tapBar(tester, 'B');
      await selected(tester, <int>[timelineLayers()[1].id], 'B alone');
      await tester.tap(find.widgetWithText(TextButton, 'Split'));
      final List<Map<String, Object?>> held = await after(
        tester,
        (List<LayerState> layers) => layers.length == 4,
        'the split',
      );
      expect(
        <Object?>[for (final Map<String, Object?> l in held) l['name']],
        <String>['C', 'B', 'B', 'A'],
      );
      expect(<Object?>[held[1]['in'], held[1]['out']], <num>[4, 10]);
      expect(<Object?>[held[2]['in'], held[2]['out']], <num>[0, 4]);

      await undoTo(tester, before);
    },
  );

  boundedTestWidgets(
    'a row lifted by its handle and carried down is reordered, and '
    'an undo puts it back',
    (WidgetTester tester) async {
      await show(tester);
      final List<Map<String, Object?>> before = await engineLayers(tester);

      await reorderBy(tester, 0, 2);
      final List<Map<String, Object?>> held = await after(
        tester,
        (List<LayerState> layers) => layers.last.name == 'C',
        'the reorder',
      );
      expect(
        <Object?>[for (final Map<String, Object?> l in held) l['name']],
        <String>['B', 'A', 'C'],
      );

      await undoTo(tester, before);
    },
  );

  /// Where the fingers take the [row]th bar by.
  BarPlaces placesOf(WidgetTester tester, int row) {
    final Rect box = tester.getRect(find.byType(LayerRow).at(row));
    final Rect bar = barAt(tester, row);
    return BarPlaces(
      start: bar.left - box.left - handleWidth,
      end: bar.right - box.left - handleWidth,
      row: box.width - handleWidth,
    );
  }

  /// Puts a finger on the [row]th row, [at] pixels from where time starts, moves it [seconds] along
  /// the rows and lifts it.
  Future<void> dragAt(
    WidgetTester tester,
    int row,
    double at,
    double seconds,
  ) async {
    final Rect box = tester.getRect(find.byType(LayerRow).at(row));
    final TestGesture finger = await holdFinger(
      tester,
      Offset(box.left + handleWidth + at, box.center.dy),
      Offset(pixelsPerSecond(tester) * seconds, 0),
    );
    await finger.up();
  }

  boundedTestWidgets(
    'whatever a layer is, each operation leaves what the engine '
    'answers, as one step, and an undo takes all of it back',
    (WidgetTester tester) async {
      await show(
        tester,
        names: <String>['Keys', 'Nested', 'Shy', 'Locked', 'Early', 'Late'],
        making: () async {
          final EffectsEngine engine = document.engine;
          final CompositionLayers layers = await _read(
            document.composition(composition).layers,
            document,
          );
          int id(String name) => layers.layers
              .singleWhere((LayerState layer) => layer.name == name)
              .id;
          final InspectorController keys = InspectorController(document);
          for (final (double time, double value) in <(double, double)>[
            (1, 20),
            (6, 80),
          ]) {
            await answered(
              keys.addKeyframe(
                composition: composition,
                layer: id('Keys'),
                path: 'transform/opacity',
                time: time,
                clock: KeyClock.composition,
                value: value,
              ),
              'the keyframe at $time s on the layer Keys',
            );
          }
          keys.dispose();
          await answered(
            engine.effect.apply(
              layers: <int>[id('Keys')],
              effect: const ItemReference.name('ec.blur.gaussian'),
            ),
            'the blur applied to the layer Keys',
          );
          await answered(
            engine.layer.timing(layers: <int>[id('Early')], delta: -1),
            'the layer Early moved a second earlier',
          );
          await answered(
            engine.layer.timing(layers: <int>[id('Late')], in_: 7),
            'the layer Late begun at 7 s',
          );
          for (final (String name, LayerSetSwitchSwitch on)
              in <(String, LayerSetSwitchSwitch)>[
                ('Shy', LayerSetSwitchSwitch.shy),
                ('Locked', LayerSetSwitchSwitch.lock),
              ]) {
            await answered(
              engine.layer.setSwitch(
                layers: <int>[id(name)],
                switch_: on,
                value: true,
              ),
              'the switch $on set on the layer $name',
            );
          }
          await answered(
            engine.layer.precompose(
              layers: <int>[id('Nested')],
              name: 'Nested',
            ),
            'the layer Nested precomposed',
          );
        },
      );
      // Solids are made one above the other, and a layer that is nested stands where it stood.
      const List<String> order = <String>[
        'Late',
        'Early',
        'Locked',
        'Shy',
        'Nested',
        'Keys',
      ];
      final List<Map<String, Object?>> before = await engineLayers(tester);
      expect(<Object?>[
        for (final Map<String, Object?> l in before) l['name'],
      ], order);
      expectAgree(tester, before);
      final Map<Object?, Object?> trees = await engineTrees(tester);
      final List<Object?> steps = await engineSteps(tester);

      /// Waits until the timeline shows [done] of the layer at [row], holds that the engine does, in
      /// one step called [label], and takes it back.
      Future<void> oneStep(
        String what,
        String label,
        bool Function(List<LayerState> layers) done,
      ) async {
        final List<Map<String, Object?>> held = await after(tester, done, what);
        expect(await engineSteps(tester), <Object?>[...steps, label]);
        for (final Map<String, Object?> layer in held) {
          expect(
            (layer['out']! as num) - (layer['in']! as num),
            greaterThan(1 / 30 - 1e-9),
            reason: '$what: a layer is a frame long at least',
          );
        }
        await undoTo(tester, before);
        expect(await engineTrees(tester), equals(trees), reason: what);
        expect(await engineSteps(tester), steps, reason: what);
      }

      for (int row = 0; row < order.length; row++) {
        final String name = order[row];
        final double inPoint = (before[row]['in']! as num).toDouble();
        final double outPoint = (before[row]['out']! as num).toDouble();
        final BarPlaces places = placesOf(tester, row);
        bool near(double given, double wanted) => (given - wanted).abs() < 1e-6;

        await dragAt(tester, row, (places.moveFrom + places.moveTo) / 2, 1);
        await oneStep(
          'the move of $name',
          'Layer Timing',
          (List<LayerState> layers) =>
              near(layers[row].inPoint, inPoint + 1) &&
              near(layers[row].outPoint, outPoint + 1),
        );

        // A move a recognizer will begin a drag at all: none begins until the finger has gone past
        // its slop, and the engine is given the very move the test then asks for back.
        const double trim = 1;
        expect(
          trim * pixelsPerSecond(tester),
          greaterThan(kTouchSlop),
          reason:
              'a second is further than a slop at the scale the ruler is at',
        );
        await dragAt(
          tester,
          row,
          (places.trimInFrom + places.moveFrom) / 2,
          trim,
        );
        await oneStep(
          'the trim of the start of $name',
          'Layer Timing',
          (List<LayerState> layers) =>
              near(layers[row].inPoint, inPoint + trim) &&
              near(layers[row].outPoint, outPoint),
        );

        // Past the layer's other end: the engine leaves it a frame.
        await dragAt(
          tester,
          row,
          (places.moveTo + places.trimOutTo) / 2,
          inPoint - outPoint - 1,
        );
        await oneStep(
          'the trim of the end of $name past its start',
          'Layer Timing',
          (List<LayerState> layers) =>
              near(layers[row].inPoint, inPoint) &&
              near(layers[row].outPoint, inPoint + 1 / 30),
        );

        final double cut = name == 'Late' ? 9 : 5;
        await putPlayhead(tester, cut);
        await tester.tapAt(
          tester.getRect(find.byType(LayerRow).at(row)).centerLeft +
              Offset(handleWidth + (places.moveFrom + places.moveTo) / 2, 0),
        );
        await selected(tester, <int>[timelineLayers()[row].id], '$name alone');
        await tester.tap(find.widgetWithText(TextButton, 'Split'));
        final List<Map<String, Object?>> halves = await after(
          tester,
          (List<LayerState> layers) => layers.length == order.length + 1,
          'the split of $name',
        );
        expect(
          <Object?>[
            for (final Map<String, Object?> half in halves.sublist(
              row,
              row + 2,
            ))
              (half['name'], half['in'], half['out']),
          ],
          <Object?>[(name, cut, outPoint), (name, inPoint, cut)],
        );
        expect(await engineSteps(tester), <Object?>[...steps, 'Split Layer']);
        await undoTo(tester, before);

        // A key's time is told by the playhead, which a split was made at.
        await putPlayhead(tester, 0);
        expect(await engineTrees(tester), equals(trees), reason: 'a split');

        final int to = row == order.length - 1 ? row - 1 : row + 1;
        await reorderBy(tester, row, to - row);
        if (name == 'Locked') {
          await settled(
            tester,
            () => find.textContaining('is locked').evaluate().isNotEmpty,
            'what the engine refuses',
          );
          expect(await engineLayers(tester), equals(before));
          expectAgree(tester, before);
          expect(await engineSteps(tester), steps);
        } else {
          await oneStep(
            'the reorder of $name',
            'Arrange Layers',
            (List<LayerState> layers) => layers[to].name == name,
          );
        }
      }
    },
  );

  boundedTestWidgets(
    'a layer is not split at its edges, nor one the playhead does not '
    'cut',
    (WidgetTester tester) async {
      await show(
        tester,
        names: <String>['A'],
        making: () async {
          final CompositionLayers layers = await _read(
            document.composition(composition).layers,
            document,
          );
          await answered(
            document.engine.layer.timing(
              layers: <int>[layers.layers.single.id],
              in_: 2,
              out: 8,
            ),
            'the one layer\'s in and out points, 2 and 8 s',
          );
        },
      );
      final List<Map<String, Object?>> before = await engineLayers(tester);
      final List<Object?> steps = await engineSteps(tester);
      final int only = before.single['id']! as int;

      // A cut is made in what is selected, and leaves selected what it made: nothing at all when it
      // made nothing. So each attempt selects the layer again, and the engine has taken the cut once
      // the selection is another: a tap that reached nothing would leave the layer selected.
      Future<void> cutAt(double seconds) async {
        await putPlayhead(tester, seconds);
        await tester.tapAt(barOf(tester, 'A').center);
        await selected(tester, <int>[only], 'A at $seconds');
        await tester.tap(find.widgetWithText(TextButton, 'Split'));
        await settled(
          tester,
          () =>
              !listEquals(document.selection.value?.active.layers, <int>[only]),
          'the cut at $seconds',
        );
      }

      for (final double at in <double>[1, 2, 8, 9]) {
        await cutAt(at);
        expect(
          document.selection.value?.active.layers,
          isEmpty,
          reason: 'the cut at $at made no layer',
        );
        expect(await engineLayers(tester), equals(before), reason: 'at $at');
        expect(await engineSteps(tester), steps, reason: 'at $at');
        expect(find.byType(LayerRow), findsOneWidget);
      }

      // The same layer, with the playhead inside it: the one cut the engine makes, of two.
      await cutAt(5);
      expect(
        await engineLayers(tester),
        hasLength(2),
        reason: 'a cut inside a layer makes two',
      );
      expect(
        find.byType(LayerRow),
        findsNWidgets(2),
        reason: 'and both are shown',
      );
      expect(await engineSteps(tester), <Object?>[
        ...steps,
        TimelineController.splitStepName,
      ]);
    },
  );

  for (final (String long, double duration) in <(String, double)>[
    ('a frame', 1 / 30),
    ('an hour', 3600),
  ]) {
    boundedTestWidgets(
      'in a composition of $long a layer is moved by a frame, and an '
      'undo moves it back',
      (WidgetTester tester) async {
        await show(tester, names: <String>['A', 'B'], duration: duration);
        final List<Map<String, Object?>> before = await engineLayers(tester);
        expectAgree(tester, before);
        await zoomInToTheMost(
          tester,
          () => settleFrames(tester, 'the timeline after a press of Zoom in'),
        );
        final Rect row = tester.getRect(find.byType(LayerRow).first);
        final double middle = tester.getCenter(find.byType(TimelinePane)).dx;
        await dragAt(tester, 0, middle - row.left - handleWidth, 1 / 30);
        await after(
          tester,
          (List<LayerState> layers) =>
              (layers[0].inPoint - 1 / 30).abs() < 1e-6,
          'the move',
        );
        await undoTo(tester, before);
      },
    );
  }

  boundedTestWidgets(
    'a layer carried past the composition\'s end is taken back by the '
    'line it leaves there',
    (WidgetTester tester) async {
      await show(
        tester,
        names: <String>['A', 'B'],
        making: () async {
          final CompositionLayers layers = await _read(
            document.composition(composition).layers,
            document,
          );
          await answered(
            document.engine.layer.timing(
              layers: <int>[layers.layers.first.id],
              in_: 4,
              out: 6,
            ),
            'the first layer\'s in and out points, 4 and 6 s',
          );
        },
      );
      final List<Map<String, Object?>> before = await engineLayers(tester);
      BarPlaces places = placesOf(tester, 0);
      await dragAt(tester, 0, (places.moveFrom + places.moveTo) / 2, 9);
      await settled(
        tester,
        () => timelineLayers().first.inPoint == 13,
        'the layer past the end',
      );
      expect((await engineLayers(tester)).first['in'], 13);
      places = placesOf(tester, 0);
      await dragAt(tester, 0, (places.moveFrom + places.moveTo) / 2, -9);
      await after(
        tester,
        (List<LayerState> layers) => layers.first.inPoint == 4,
        'the layer back',
      );
      await undoTo(tester, <Map<String, Object?>>[
        <String, Object?>{
          ...before.first,
          'in': 13.0,
          'out': 15.0,
          'start': 9.0,
        },
        before.last,
      ]);
      await undoTo(tester, before);
    },
  );

  boundedTestWidgets(
    'the model the timeline\'s other tests run over answers what the '
    'engine does',
    (WidgetTester tester) async {
      await show(tester);
      final List<Map<String, Object?>> made = await engineLayers(tester);
      final FakeComposition fake = FakeComposition.named(<String>[
        'A',
        'B',
        'C',
      ]);
      fake
        ..selected = <int>[fake.layers.last.id]
        ..layers = fake.layers.reversed.toList();
      expect(
        <Object?>[for (final Map<String, Object?> layer in made) layer['id']],
        <int>[for (final layer in fake.layers) layer.id],
      );
      final int top = fake.layers[0].id;
      final int middle = fake.layers[1].id;

      Future<Object?> ask(String tool, [Map<String, Object?>? arguments]) =>
          tester.runAsync<Object?>(
            () => askTool(
              document.engine.mcp,
              tool,
              arguments ?? const <String, Object?>{},
            ),
          );

      final (String, Map<String, Object?>) undo = (
        EngineCommandIds.editUndo,
        const <String, Object?>{},
      );
      (String, Map<String, Object?>) timing(Map<String, Object?> by) => (
        EngineCommandIds.layerTiming,
        <String, Object?>{
          'layers': <int>[middle],
          ...by,
          'comp': composition,
        },
      );
      for (final (String command, Map<String, Object?> params)
          in <(String, Map<String, Object?>)>[
            // A layer moves where it is moved, also out of the composition.
            timing(<String, Object?>{'delta': 25}),
            timing(<String, Object?>{'delta': -50}),
            undo,
            undo,
            // A trim leaves a frame, and stops at the composition's ends.
            timing(<String, Object?>{'inDelta': 20}),
            timing(<String, Object?>{'inDelta': -15}),
            timing(<String, Object?>{'inDelta': -3}),
            timing(<String, Object?>{'outDelta': -20}),
            timing(<String, Object?>{'outDelta': 50}),
            timing(<String, Object?>{'delta': -2, 'merge': 'a'}),
            timing(<String, Object?>{'delta': 0.51, 'merge': 'a'}),
            timing(<String, Object?>{'inDelta': -3}),
            timing(<String, Object?>{'inDelta': 0.5}),
            timing(<String, Object?>{'delta': 4}),
            timing(<String, Object?>{'outDelta': 3}),
            timing(<String, Object?>{'in': 50}),
            timing(<String, Object?>{'in': 4.01, 'merge': 'b'}),
            timing(<String, Object?>{'out': 2, 'merge': 'b'}),
            undo,
            // The playhead is at a frame of the composition.
            for (final double time in <double>[4.01, 10, 12, -3, 5])
              (EngineCommandIds.timeSet, <String, Object?>{'time': time}),
            (
              EngineCommandIds.layerSelect,
              <String, Object?>{
                'layers': <int>[top, middle],
              },
            ),
            (
              EngineCommandIds.editSplitLayer,
              <String, Object?>{
                'layers': <int>[top, middle],
              },
            ),
            undo,
            for (final int place in <int>[3, 3, 1, 9])
              (
                EngineCommandIds.layerArrange,
                <String, Object?>{
                  'layers': <int>[top],
                  'to': 'front',
                  'index': place,
                  'comp': composition,
                },
              ),
            (EngineCommandIds.timeSet, <String, Object?>{'time': 0}),
            // A split that cuts nothing leaves nothing selected, and a selection no layer it was not
            // given.
            (
              EngineCommandIds.layerSelect,
              <String, Object?>{
                'layers': <int>[top, 999],
              },
            ),
            (
              EngineCommandIds.editSplitLayer,
              <String, Object?>{
                'layers': <int>[top],
              },
            ),
            // A selection list carries one unreadable element away with it and keeps the rest:
            // the engine reads a reference by its kind and drops what names nothing, no refusal.
            (
              EngineCommandIds.layerSelect,
              <String, Object?>{
                'layers': <Object?>[top, 4.0],
              },
            ),
          ]) {
        final String what = '$command $params';
        final Object? answered = await ask(
          EngineTools.commandRun,
          <String, Object?>{'id': command, 'params': params},
        );
        expectSaid(fake.run(command, params), answered, what);
        expectSaid(
          fake.read(EngineTools.getComp, const <String, Object?>{}),
          await ask(EngineTools.getComp, <String, Object?>{
            'comp': composition,
          }),
          what,
        );
        final Object? held = await ask(EngineTools.getState);
        sayState(
          (fake.read(EngineTools.getState, const <String, Object?>{})!
              as Map<String, Object?>)['state'],
          held,
          what,
        );
        expect(
          fake.steps,
          (await engineSteps(tester)).length - 5,
          reason: '$what: the steps beside those that made the composition',
        );
      }

      // What the one refuses the other does, in the words the model gives, and neither has changed.
      final Object? before = await ask(EngineTools.getComp);
      for (final (String command, Map<String, Object?> params)
          in <(String, Map<String, Object?>)>[
            timing(<String, Object?>{'outdelta': 1}),
            timing(<String, Object?>{'delta': 1, 'by': 1}),
            timing(<String, Object?>{
              'delta': 1,
              'layers': <int>[middle, 999],
            }),
            (
              EngineCommandIds.layerArrange,
              <String, Object?>{
                'layers': <int>[top, 999],
                'to': 'back',
              },
            ),
            (
              EngineCommandIds.layerTiming,
              <String, Object?>{
                'layers': <int>[top],
                'delta': 1,
                'comp': 999,
              },
            ),
            (
              EngineCommandIds.layerArrange,
              <String, Object?>{
                'layers': <int>[top],
                'place': 1,
              },
            ),
            (
              EngineCommandIds.layerSelect,
              <String, Object?>{
                'layers': <int>[top],
                'ids': top,
              },
            ),
            (EngineCommandIds.timeSet, <String, Object?>{'seconds': 1}),
            (
              EngineCommandIds.editSplitLayer,
              <String, Object?>{
                'layers': <int>[top, 999],
              },
            ),
            (
              EngineCommandIds.engineBatch,
              <String, Object?>{
                'label': 'Two',
                'steps': <RunStep>[
                  RunStep(
                    EngineCommandIds.layerTiming,
                    params: <String, Object?>{
                      'layers': <int>[top],
                      'delta': 1,
                    },
                  ),
                  RunStep(
                    EngineCommandIds.layerTiming,
                    params: <String, Object?>{
                      'layers': <int>[999],
                      'delta': 1,
                    },
                  ),
                ],
              },
            ),
            // A number with a decimal point names no layer and no composition, and a time that is
            // no number is no time: the engine reads the keys by their kind before it works, and
            // the model refuses on the same word. Measured on the engine's own command line.
            (
              EngineCommandIds.layerTiming,
              <String, Object?>{
                'layers': <int>[top],
                'delta': 1,
                'comp': 1.0,
              },
            ),
            (
              EngineCommandIds.layerArrange,
              <String, Object?>{
                'layers': <int>[top],
                'to': 'back',
                'comp': 1.0,
              },
            ),
            (
              EngineCommandIds.layerTiming,
              <String, Object?>{
                'layers': <Object?>[middle, 4.0],
                'delta': 1,
              },
            ),
            (
              EngineCommandIds.editSplitLayer,
              <String, Object?>{
                'layers': <Object?>[middle, 4.0],
              },
            ),
            (EngineCommandIds.timeSet, <String, Object?>{'time': '5'}),
            // A time that is missing, or none, is no time either.
            (EngineCommandIds.timeSet, <String, Object?>{}),
            (EngineCommandIds.timeSet, <String, Object?>{'time': null}),
          ]) {
        final String what = '$command $params';
        // Everything an attempt could leave behind, taken now and weighed again before the
        // next one, on both sides: a batch refused after a step of its own worked gives that
        // step's changes back, its undo step among them — not only the layer's times.
        final Object? compWas = await ask(EngineTools.getComp);
        final Object? heldWas = await ask(EngineTools.getState);
        final Map<String, Object?> stateWas =
            (heldWas! as Map<String, Object?>)['state']!
                as Map<String, Object?>;
        final Map<String, Object?> fakeStateWas =
            (fake.read(EngineTools.getState, const <String, Object?>{})!
                    as Map<String, Object?>)['state']!
                as Map<String, Object?>;
        // The whole history, the steps ahead of its cursor among it: a refusal that left one there,
        // to be brought back by a redo, would change it.
        final Object? historyWas = await ask(EngineTools.history);
        final Object? fakeHistoryWas = fake.read(
          EngineTools.history,
          const <String, Object?>{},
        );
        final String words = refusalOf(() => fake.run(command, params));
        final String? engine = await tester.runAsync(
          () => askRefusal(
            document.engine.mcp,
            EngineTools.commandRun,
            <String, Object?>{'id': command, 'params': params},
          ),
        );
        expect(engine, startsWith(words), reason: what);
        expect(
          await ask(EngineTools.getComp),
          compWas,
          reason: '$what: the composition',
        );
        expectSaid(
          fake.read(EngineTools.getComp, const <String, Object?>{}),
          compWas,
          "$what: the fake's composition",
        );
        final Object? held = await ask(EngineTools.getState);
        final Map<String, Object?> state =
            (held! as Map<String, Object?>)['state']! as Map<String, Object?>;
        final Map<String, Object?> fakeState =
            (fake.read(EngineTools.getState, const <String, Object?>{})!
                    as Map<String, Object?>)['state']!
                as Map<String, Object?>;
        // The whole of what the state shows, every key, each side weighed against what that same
        // side answered before: what a refusal may leave behind is not only the two figures a
        // timeline reads. The two sides then agree with each other as a state agrees with a state.
        expect(state, stateWas, reason: '$what: the state');
        expect(fakeState, fakeStateWas, reason: "$what: the fake's state");
        sayState(fakeState, held, what);
        expect(
          await ask(EngineTools.history),
          historyWas,
          reason: '$what: the history',
        );
        expect(
          fake.read(EngineTools.history, const <String, Object?>{}),
          fakeHistoryWas,
          reason: "$what: the fake's history",
        );
      }
      expect(await ask(EngineTools.getComp), before);
      expectSaid(
        fake.read(EngineTools.getComp, const <String, Object?>{}),
        before,
        'after what was refused',
      );
    },
  );
}

/// What [slice] of [document] holds, once the document has read it.
Future<T> _read<T extends Object>(
  DocumentSlice<T> slice,
  EffectsDocument document,
) async {
  void listen() {}
  slice.addListener(listen);
  try {
    await answered(document.refresh(), 'the document read again');
    return slice.value!;
  } finally {
    slice.removeListener(listen);
  }
}
