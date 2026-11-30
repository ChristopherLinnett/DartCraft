// The timeline of the example editor over an engine that stands in for one: the rows it makes, what
// a finger does to them, and what an edit builds again. `integration_test/timeline_test.dart` runs
// it over a real engine.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/timeline/bar_places.dart';
import 'package:effects_dart_example/editor/timeline/layer_row.dart';
import 'package:effects_dart_example/editor/timeline/playhead.dart';
import 'package:effects_dart_example/editor/timeline/time_ruler.dart';
import 'package:effects_dart_example/editor/timeline/time_scale.dart';
import 'package:effects_dart_example/editor/timeline/timeline_pane.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../integration_test/timeline_steps.dart';
import 'timeline_fake.dart';

/// A phone's size, and a tablet's.
const Map<String, Size> screens = <String, Size>{
  'a phone': Size(390, 844),
  'a tablet': Size(1024, 768),
};

/// Where the first row starts: the toolbar and the ruler are above it.
const double firstRowTop = 48 + 48;

/// Counts, in [told], every layer whose row the framework builds again, and answers how to stop.
/// The element the framework names is the one it dirtied, which may be a row's own: a row given a
/// new measure is dirtied in itself, with nothing of its own dirty below it.
VoidCallback countRows(Set<int> told) {
  void count(Element at) {
    if (at.widget case LayerRow(:final int layer)) told.add(layer);
  }

  debugOnRebuildDirtyWidget = (Element element, bool _) {
    count(element);
    element.visitAncestorElements((Element above) {
      count(above);
      return above.widget is! LayerRow;
    });
  };
  return () => debugOnRebuildDirtyWidget = null;
}

void main() {
  test('the marks of a ruler are the least of 1, 2 and 5 of a power of ten '
      'seconds that keep them a finger\'s width apart', () {
    expect(const TimeScale(34.2).markGap(), 2);
    expect(const TimeScale(273.6).markGap(), 0.5);
    expect(const TimeScale(1000).markGap(), 0.1);
    expect(const TimeScale(0.5).markGap(), 200);
    expect(const TimeScale(64).markGap(), 1, reason: 'a gap just wide enough');
    expect(const TimeScale(34.2).markGap(minGap: 30), 1);
    expect(
      const TimeScale(0.00006399999999999998).markGap(),
      closeTo(1e6, 1e-3),
      reason: 'a gap whose power of ten is a rounding below it',
    );
  });

  test('the labels of a ruler tell two marks apart', () {
    for (final (double gap, String first) in <(double, String)>[
      (200, '200 s'),
      (1, '1 s'),
      (0.5, '0.5 s'),
      (0.1, '0.1 s'),
      (0.05, '0.05 s'),
      (0.005, '0.005 s'),
      (0.0002, '0.0002 s'),
    ]) {
      expect(TimeScale.markLabel(gap, gap), first);
      expect(TimeScale.markLabel(2 * gap, gap), isNot(first));
    }
  });

  group('the places a finger takes a bar by, on a row 342 wide', () {
    /// The bar, and the three places, of a layer from [start] to [end].
    List<double> places(double start, double end) {
      final BarPlaces at = BarPlaces(start: start, end: end, row: 342);
      return <double>[
        at.left,
        at.right,
        at.trimInFrom,
        at.moveFrom,
        at.moveTo,
        at.trimOutTo,
      ];
    }

    test('are a finger wide each, at the ends of the row too', () {
      expect(places(0, 342), <double>[0, 342, 0, 48, 294, 342]);
      expect(places(100, 250), <double>[100, 250, 76, 124, 226, 274]);
      expect(places(0, 150), <double>[0, 150, 0, 48, 126, 174]);
      expect(places(-170, 170), <double>[-170, 170, 0, 48, 146, 194]);
      expect(places(170, 600), <double>[170, 600, 146, 194, 294, 342]);
    });

    test('leave a bar no finger fits on its place to move by, and the trims '
        'beside it', () {
      expect(places(170, 171), <double>[170, 174, 100, 148, 196, 244]);
      expect(places(140, 200), <double>[140, 200, 98, 146, 194, 242]);
    });

    test('move a layer first where the row has no room for all three', () {
      expect(places(0, 10), <double>[0, 10, 0, 0, 48, 96]);
      expect(places(330, 342), <double>[330, 342, 246, 294, 342, 342]);
    });

    test('take a layer that is off the row by a line at its end', () {
      expect(places(400, 600), <double>[338, 600, 246, 294, 342, 342]);
      expect(places(-90, -50), <double>[-90, 4, 0, 0, 48, 96]);
    });

    test('are on the row and move by a finger at least, for any bar', () {
      for (double start = -500; start < 900; start += 7) {
        for (double length = 0.5; length < 900; length += 13) {
          final List<double> at = places(start, start + length);
          final String bar = '$start to ${start + length}: $at';
          expect(at.sublist(2), orderedEquals(at.sublist(2)..sort()));
          expect(at[2], greaterThanOrEqualTo(0), reason: bar);
          expect(at[5], lessThanOrEqualTo(342), reason: bar);
          expect(at[4] - at[3], greaterThanOrEqualTo(47.999), reason: bar);
          // What is seen of the bar is where a finger takes it.
          final double from = at[0].clamp(0, 342);
          final double to = at[1].clamp(0, 342);
          expect(to - from, greaterThanOrEqualTo(3.999), reason: bar);
          expect(at[3], lessThan(to), reason: bar);
          expect(at[4], greaterThan(from), reason: bar);
        }
      }
    });
  });

  late FakeComposition fake;
  late EffectsDocument document;
  late List<int> built;

  /// Shows the timeline of [over], a composition of three layers, A on top, unless a test says
  /// otherwise, on a screen of [size], and waits until its rows are there.
  Future<(EffectsDocument, FakeComposition)> show(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    FakeComposition? over,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    fake = over ?? FakeComposition.named(<String>['A', 'B', 'C']);
    document = EffectsDocument(fake.engine());
    // Told to let go of the document this show made, and not of whichever one the test is on: a
    // test that shows twice would else leave the first of them running.
    final EffectsDocument shown = document;
    addTearDown(() => tester.runAsync(shown.dispose));
    built = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimelinePane(document: document, onRowBuilt: built.add),
        ),
      ),
    );
    await settle(tester);
    expect(find.byType(LayerRow), findsWidgets);
    return (document, fake);
  }

  /// Makes [change] in what the engine holds, as another part of the app or the engine's own work
  /// does, and reads it.
  Future<void> elsewhere(WidgetTester tester, VoidCallback change) async {
    change();
    await tester.runAsync(document.refresh);
    await settle(tester);
  }

  /// Where the layer [id] shows, as the engine has it.
  List<double> span(int id) => <double>[
    fake.layer(id).inPoint,
    fake.layer(id).outPoint,
  ];

  /// Lifts the [row]th row by its handle and carries it [by] pixels down.
  Future<TestGesture> lift(WidgetTester tester, int row, double by) async {
    final TestGesture finger = await tester.startGesture(
      tester.getCenter(handleOf(row)),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await finger.moveBy(Offset(0, by));
    await tester.pump(const Duration(milliseconds: 50));
    return finger;
  }

  /// Where the line of the playhead is drawn.
  double lineX(WidgetTester tester) => tester
      .getCenter(
        find.descendant(
          of: find.byType(PlayheadLine),
          matching: find.byType(IgnorePointer),
        ),
      )
      .dx;

  ScrollPosition positionOf(WidgetTester tester, Axis axis) => tester
      .state<ScrollableState>(
        find.byWidgetPredicate(
          (Widget widget) => widget is Scrollable && widget.axis == axis,
        ),
      )
      .position;

  /// What the rows are scrolled along time by.
  ScrollPosition acrossOf(WidgetTester tester) =>
      positionOf(tester, Axis.horizontal);

  /// What the list of the rows is scrolled by.
  ScrollPosition downOf(WidgetTester tester) =>
      positionOf(tester, Axis.vertical);

  Future<void> zoomIn(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Zoom in'));
    await settle(tester);
  }

  /// Zooms in until no more can be.
  Future<void> zoomInToTheMost(WidgetTester tester) async {
    VoidCallback? more() => tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.zoom_in))
        .onPressed;
    for (int presses = 0; more() != null; presses++) {
      expect(presses, lessThan(20), reason: 'a zoom has a most');
      await zoomIn(tester);
    }
  }

  Future<void> letGo(WidgetTester tester, TestGesture finger) async {
    await finger.up();
    await settle(tester);
  }

  group('the rows', () {
    for (final MapEntry<String, Size> screen in screens.entries) {
      testWidgets('on ${screen.key} each layer is a row, from the top one '
          'down, as wide as the layer is long', (WidgetTester tester) async {
        await show(tester, size: screen.value);
        expect(find.byType(LayerRow), findsNWidgets(3));
        expect(
          <double>[
            for (final String name in <String>['A', 'B', 'C'])
              barOf(tester, name).top,
          ],
          <double>[
            for (int row = 0; row < 3; row++) firstRowTop + row * rowHeight + 4,
          ],
        );
        expect(
          barOf(tester, 'A').width,
          closeTo(pixelsPerSecond(tester) * 10, 0.01),
        );
        expect(barOf(tester, 'A').left, closeTo(handleWidth, 0.01));
      });
    }
  });

  for (final MapEntry<String, Size> screen in screens.entries) {
    group('by touch on ${screen.key}', () {
      testWidgets('a drag of a bar moves its layer, shows the move while the '
          'finger is down, and is one undo step', (WidgetTester tester) async {
        await show(tester, size: screen.value);
        final Rect start = barOf(tester, 'B');
        // The engine's answer is held back: what the bar shows while the finger is down can then be
        // nothing but the drag's own, and not what the engine had told in the meantime.
        final Completer<void> answer = Completer<void>();
        fake.slow[EngineCommandIds.layerTiming] = answer.future;
        final TestGesture finger = await holdFinger(
          tester,
          start.center,
          Offset(pixelsPerSecond(tester), 0),
        );
        expect(
          barOf(tester, 'B').left,
          closeTo(start.left + pixelsPerSecond(tester), 0.01),
          reason: 'the bar follows the finger before the engine answers',
        );
        expect(
          <double>[fake.layer(28).inPoint, fake.layer(28).outPoint],
          <double>[0, 10],
          reason: 'the layer is where it was until the answer comes',
        );
        answer.complete();
        await letGo(tester, finger);

        final FakeLayer layer = fake.layer(28);
        expect(<double>[layer.inPoint, layer.outPoint], <double>[1, 11]);
        expect(
          barOf(tester, 'B').left,
          closeTo(start.left + pixelsPerSecond(tester), 0.01),
        );
        expect(
          tester.getTopLeft(find.text('B')).dx,
          closeTo(barOf(tester, 'B').left + 12, 0.01),
          reason: 'the name is where the bar starts',
        );
        expect(fake.merges.toSet(), hasLength(1));
        expect(fake.merges.first, isA<String>());
        expect(fake.steps, 1, reason: 'one drag is one undo step');
        expect(
          <double>[fake.layer(4).inPoint, fake.layer(52).inPoint],
          <double>[0, 0],
          reason: 'the other layers stay',
        );
      });

      testWidgets('a drag of a bar\'s start trims where the layer starts, and '
          'of its end where it stops', (WidgetTester tester) async {
        await show(tester, size: screen.value);
        final Rect start = barOf(tester, 'A');
        TestGesture finger = await holdFinger(
          tester,
          Offset(start.left + 4, start.center.dy),
          Offset(pixelsPerSecond(tester) * 2, 0),
        );
        expect(
          barOf(tester, 'A').left,
          closeTo(start.left + pixelsPerSecond(tester) * 2, 0.01),
        );
        expect(barOf(tester, 'A').right, closeTo(start.right, 0.01));
        await letGo(tester, finger);
        expect(
          <double>[fake.layer(4).inPoint, fake.layer(4).outPoint],
          <double>[2, 10],
        );

        finger = await holdFinger(
          tester,
          Offset(start.right - 4, start.center.dy),
          Offset(-pixelsPerSecond(tester) * 3, 0),
        );
        expect(
          barOf(tester, 'A').right,
          closeTo(start.right - pixelsPerSecond(tester) * 3, 0.01),
        );
        await letGo(tester, finger);
        expect(
          <double>[fake.layer(4).inPoint, fake.layer(4).outPoint],
          <double>[2, 7],
        );
        expect(fake.steps, 2, reason: 'each drag is a step of its own');
      });

      testWidgets('a layer is split at the playhead, which a tap on the ruler '
          'puts where it was tapped', (WidgetTester tester) async {
        await show(tester, size: screen.value);
        expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, 'Split'))
              .onPressed,
          isNull,
          reason: 'nothing is selected yet',
        );
        await tester.tapAt(rulerAt(tester, 4));
        await settle(tester);
        expect(fake.time, closeTo(4, 0.001));

        for (final Offset end in <Offset>[
          barOf(tester, 'C').centerLeft + const Offset(4, 0),
          barOf(tester, 'A').centerRight - const Offset(4, 0),
        ]) {
          await tester.tapAt(end);
          await settle(tester);
          expect(fake.selected, <int>[
            end.dx < 100 ? 52 : 4,
          ], reason: 'a tap on an end of a bar selects its layer');
        }
        await tester.tapAt(barOf(tester, 'B').center);
        await settle(tester);
        expect(fake.selected, <int>[28]);
        await tester.tap(find.widgetWithText(TextButton, 'Split'));
        await settle(tester);

        expect(
          <String>[for (final FakeLayer layer in fake.layers) layer.name],
          <String>['A', 'B', 'B', 'C'],
        );
        expect(
          <double>[fake.layers[1].inPoint, fake.layers[1].outPoint],
          <double>[4, 10],
        );
        expect(
          <double>[fake.layers[2].inPoint, fake.layers[2].outPoint],
          <double>[0, 4],
        );
        expect(find.byType(LayerRow), findsNWidgets(4));
        expect(fake.steps, 1);
      });

      testWidgets('a layer is reordered by a long press on its handle and a '
          'drag to its new place', (WidgetTester tester) async {
        await show(tester, size: screen.value);
        await reorderBy(tester, 0, 2);
        await settle(tester);

        expect(
          <String>[for (final FakeLayer layer in fake.layers) layer.name],
          <String>['B', 'C', 'A'],
        );
        expect(
          <double>[
            for (final String name in <String>['B', 'C', 'A'])
              barOf(tester, name).top,
          ],
          <double>[
            for (int row = 0; row < 3; row++) firstRowTop + row * rowHeight + 4,
          ],
        );
        expect(fake.steps, 1);
      });

      testWidgets('a row carried up is reordered above the ones it passes', (
        WidgetTester tester,
      ) async {
        await show(tester, size: screen.value);
        await reorderBy(tester, 2, -2);
        await settle(tester);

        expect(
          <String>[for (final FakeLayer layer in fake.layers) layer.name],
          <String>['C', 'A', 'B'],
        );
        expect(fake.steps, 1);
      });
    });
  }

  group('the playhead', () {
    testWidgets('a drag along the ruler follows the finger, and stops at the '
        'composition\'s ends', (WidgetTester tester) async {
      await show(tester);
      TestGesture finger = await holdFinger(
        tester,
        rulerAt(tester, 5),
        Offset(pixelsPerSecond(tester) * 2, 0),
      );
      await letGo(tester, finger);
      expect(fake.time, closeTo(7, 0.001));
      expect(lineX(tester), closeTo(rulerAt(tester, 7).dx, 0.01));

      finger = await holdFinger(
        tester,
        rulerAt(tester, 5),
        Offset(pixelsPerSecond(tester) * 20, 0),
      );
      await letGo(tester, finger);
      expect(
        fake.time,
        closeTo(10 - 1 / 30, 1e-9),
        reason: 'the engine stops it at the last frame',
      );

      finger = await holdFinger(
        tester,
        rulerAt(tester, 5),
        Offset(-pixelsPerSecond(tester) * 20, 0),
      );
      await letGo(tester, finger);
      expect(fake.time, 0);
      expect(fake.steps, 0, reason: 'a time is no step of the history');
    });

    testWidgets('is shown where the finger is while the engine has not '
        'answered, and never past an end', (WidgetTester tester) async {
      await show(tester);
      final Completer<void> answer = Completer<void>();
      fake.slow[EngineCommandIds.timeSet] = answer.future;
      final TestGesture finger = await holdFinger(
        tester,
        rulerAt(tester, 5),
        Offset(pixelsPerSecond(tester) * 2, 0),
      );
      await settle(tester);
      expect(fake.time, 0);
      expect(lineX(tester), closeTo(rulerAt(tester, 7).dx, 0.01));
      expect(find.text('7.00 s'), findsOneWidget);
      await finger.moveBy(Offset(pixelsPerSecond(tester) * 9, 0));
      await tester.pump();
      expect(lineX(tester), closeTo(rulerAt(tester, 10).dx, 0.01));
      answer.complete();
      await letGo(tester, finger);
      expect(lineX(tester), closeTo(rulerAt(tester, fake.time).dx, 0.01));
    });

    testWidgets('moves over the marks without drawing them again', (
      WidgetTester tester,
    ) async {
      await show(tester);
      final RenderObject marks = tester.renderObject(
        find.descendant(
          of: find.byType(TimeRuler),
          matching: find.byType(CustomPaint),
        ),
      );
      final List<RenderObject> drawn = <RenderObject>[];
      debugOnProfilePaint = drawn.add;
      addTearDown(() => debugOnProfilePaint = null);
      final TestGesture finger = await holdFinger(
        tester,
        rulerAt(tester, 2),
        Offset(pixelsPerSecond(tester), 0),
      );
      await settle(tester);
      expect(drawn, isNotEmpty);
      expect(drawn, isNot(contains(marks)));
      debugOnProfilePaint = null;
      await letGo(tester, finger);
    });

    testWidgets(
      'a move of it the engine refuses is told, and the line is where '
      'the engine has it',
      (WidgetTester tester) async {
        await show(tester);
        fake.refusing[EngineCommandIds.timeSet] = const CommandFailedException(
          EngineCommandIds.timeSet,
          'no composition is open',
          message: 'time.set: no composition is open',
        );
        await tester.tapAt(rulerAt(tester, 4));
        await settle(tester);
        expect(find.text('time.set: no composition is open'), findsOneWidget);
        expect(lineX(tester), closeTo(rulerAt(tester, 0).dx, 0.01));
      },
    );
  });

  group('what an edit builds again', () {
    testWidgets('an edit of one layer builds one row, and a selection only '
        'the rows it changes', (WidgetTester tester) async {
      await show(tester);
      expect(built.toSet(), <int>{4, 28, 52}, reason: 'each row was built');
      built.clear();

      // What the framework itself builds again is counted beside what the rows tell of.
      final Set<int> inRows = <int>{};
      final VoidCallback stop = countRows(inRows);
      await tester.runAsync(
        () => document.engine.layer.timing(layers: <int>[28], delta: 1),
      );
      await settle(tester);
      stop();
      expect(inRows, <int>{28});
      expect(built, <int>[28]);
      built.clear();

      await tester.tapAt(barOf(tester, 'A').center);
      await settle(tester);
      expect(built, <int>[4]);
      built.clear();

      await tester.tapAt(barOf(tester, 'C').center);
      await settle(tester);
      expect(built.toList()..sort(), <int>[4, 52]);
      built.clear();

      await tester.tapAt(rulerAt(tester, 2));
      await settle(tester);
      expect(fake.time, closeTo(2, 0.001));
      expect(built, isEmpty, reason: 'the playhead is no row\'s');
    });

    testWidgets('a row built again in its own element is counted as the row it '
        'is', (WidgetTester tester) async {
      // The element the framework names may be a row's own, with nothing of it dirty below: the
      // count names the row from that element as readily as from anything under it.
      await show(tester);
      final Set<int> inRows = <int>{};
      final VoidCallback stop = countRows(inRows);
      built.clear();
      tester.element(find.byType(LayerRow).first).markNeedsBuild();
      await tester.pump();
      stop();
      expect(built, hasLength(1), reason: 'one row was built again');
      expect(
        inRows,
        built.toSet(),
        reason: 'and it is the row the framework named',
      );
    });

    testWidgets('an undo of one layer\'s edit builds its row, and nothing that '
        'a row does not show builds one', (WidgetTester tester) async {
      await show(tester);
      await tester.runAsync(
        () => document.engine.layer.timing(layers: <int>[28], delta: 1),
      );
      await settle(tester);
      built.clear();
      await tester.runAsync(document.undo);
      await settle(tester);
      expect(built, <int>[28]);
      built.clear();

      await elsewhere(tester, () => fake.resolution = 'Half');
      expect(built, isEmpty, reason: 'the composition\'s resolution');
      await elsewhere(tester, () => fake.failing = true);
      await elsewhere(tester, () => fake.failing = false);
      expect(built, isEmpty, reason: 'a read that failed, and the one after');
    });

    testWidgets('a drag builds its own row and no other', (
      WidgetTester tester,
    ) async {
      await show(tester);
      built.clear();
      final TestGesture finger = await holdFinger(
        tester,
        barOf(tester, 'B').center,
        Offset(pixelsPerSecond(tester), 0),
      );
      for (int move = 0; move < 5; move++) {
        await finger.moveBy(const Offset(10, 0));
        await tester.pump();
      }
      await letGo(tester, finger);
      expect(built.toSet(), <int>{28});
    });

    testWidgets('a row that is carried builds no other, nor does a touch of '
        'its handle', (WidgetTester tester) async {
      await show(tester);
      built.clear();
      await tester.tap(handleOf(1));
      await settle(tester);
      expect(built, isEmpty);
      final TestGesture finger = await lift(tester, 0, 10);
      for (int move = 0; move < 10; move++) {
        await finger.moveBy(const Offset(0, rowHeight / 8));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(built.toSet(), anyOf(isEmpty, <int>{4}));
      await finger.up();
      await tester.pumpAndSettle();
    });

    testWidgets('of two hundred layers, only the rows that show are built, and '
        'a scroll builds only those that come to', (WidgetTester tester) async {
      await show(
        tester,
        over: FakeComposition.named(<String>[
          for (int layer = 0; layer < 200; layer++) 'L$layer',
        ]),
      );
      const int shown = 844 ~/ rowHeight;
      expect(built.toSet().length, lessThan(shown + 8));
      built.clear();
      await tester.drag(handleOf(3), const Offset(0, -10 * rowHeight));
      await settle(tester);
      expect(built, isNotEmpty);
      expect(built.toSet().length, lessThanOrEqualTo(10));
      expect(built, hasLength(built.toSet().length), reason: 'each once');
      built.clear();
      await tester.runAsync(
        () => document.engine.layer.timing(
          layers: <int>[fake.layers.last.id],
          delta: 1,
        ),
      );
      await settle(tester);
      expect(built, isEmpty, reason: 'the layer has no row on the screen');
    });
  });

  group('what another part of the app does meanwhile', () {
    testWidgets('a layer that goes takes its row and its drag with it', (
      WidgetTester tester,
    ) async {
      await show(tester);
      final TestGesture finger = await holdFinger(
        tester,
        barOf(tester, 'B').center,
        Offset(pixelsPerSecond(tester), 0),
      );
      await settle(tester);
      await elsewhere(
        tester,
        () => fake.layers.removeWhere((FakeLayer layer) => layer.id == 28),
      );
      expect(find.byType(LayerRow), findsNWidgets(2));
      await finger.moveBy(Offset(pixelsPerSecond(tester), 0));
      await letGo(tester, finger);
      final TestGesture next = await holdFinger(
        tester,
        barOf(tester, 'A').center,
        Offset(pixelsPerSecond(tester), 0),
      );
      await letGo(tester, next);
      expect(span(4), <double>[1, 11], reason: 'the next drag is as any');
    });

    testWidgets('a drag goes on when the layers are put in another order', (
      WidgetTester tester,
    ) async {
      await show(tester);
      final TestGesture finger = await holdFinger(
        tester,
        barOf(tester, 'B').center,
        Offset(pixelsPerSecond(tester), 0),
      );
      await settle(tester);
      await elsewhere(
        tester,
        () => fake.layers = fake.layers.reversed.toList(),
      );
      expect(barOf(tester, 'A').top, greaterThan(barOf(tester, 'B').top));
      await elsewhere(tester, () => fake.layers.add(fake.layers.removeAt(1)));
      await finger.moveBy(Offset(pixelsPerSecond(tester), 0));
      await letGo(tester, finger);
      expect(span(28), <double>[2, 12]);
    });

    testWidgets('a row that is lifted is put back when the layers change, and '
        'nothing is reordered', (WidgetTester tester) async {
      for (final VoidCallback change in <VoidCallback>[
        () => fake.layers.add(fake.layers.removeAt(0)),
        () => fake.layers.removeLast(),
        () => fake.layers.add(FakeLayer(fake.nextLayer, 'D')),
      ]) {
        await show(tester);
        final TestGesture finger = await lift(tester, 0, rowHeight * 1.5);
        await elsewhere(tester, change);
        await finger.moveBy(const Offset(0, rowHeight / 2));
        await tester.pump();
        await finger.up();
        await tester.pumpAndSettle();
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(fake.commands, isEmpty);
        expect(
          <double>[
            for (final FakeLayer layer in fake.layers)
              barOf(tester, layer.name).top,
          ],
          <double>[
            for (int row = 0; row < fake.layers.length; row++)
              firstRowTop + row * rowHeight + 4,
          ],
        );
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a layer made with the id of one that went is shown, though no '
        'frame came in between', (WidgetTester tester) async {
      await show(tester);
      await tester.runAsync(() async {
        final FakeLayer gone = fake.layers.removeAt(1);
        await document.refresh();
        fake.layers.insert(1, FakeLayer(gone.id, 'New'));
        await document.refresh();
      });
      await settle(tester);
      expect(find.text('New'), findsOneWidget);
      expect(find.byType(LayerRow), findsNWidgets(3));
    });

    testWidgets('a timeline that goes while the engine has not answered leaves '
        'nothing that fails', (WidgetTester tester) async {
      for (final String command in <String>[
        EngineCommandIds.layerArrange,
        EngineCommandIds.layerTiming,
        EngineCommandIds.timeSet,
        EngineCommandIds.layerSelect,
      ]) {
        await show(tester);
        final Completer<void> answer = Completer<void>();
        fake.slow[command] = answer.future;
        switch (command) {
          case EngineCommandIds.layerArrange:
            await reorderBy(tester, 0, 2);
          case EngineCommandIds.layerTiming:
            final TestGesture finger = await holdFinger(
              tester,
              barOf(tester, 'A').center,
              const Offset(60, 0),
            );
            await letGo(tester, finger);
          case EngineCommandIds.timeSet:
            await tester.tapAt(rulerAt(tester, 3));
          case _:
            await tester.tapAt(barOf(tester, 'A').center);
        }
        await settle(tester);
        await tester.pumpWidget(const SizedBox());
        fake.refusing[command] = CommandFailedException(
          command,
          'late',
          message: 'late',
        );
        answer.complete();
        await settle(tester);
        expect(tester.takeException(), isNull, reason: command);
        expect(fake.commands, contains(command));
      }
    });

    testWidgets('a project that is saved elsewhere, or is another, has its '
        'timeline', (WidgetTester tester) async {
      await show(tester);
      await elsewhere(tester, () => fake.path = '/projects/other.ecproj');
      await settle(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LayerRow), findsNWidgets(3));
      final TestGesture finger = await holdFinger(
        tester,
        barOf(tester, 'B').center,
        Offset(pixelsPerSecond(tester), 0),
      );
      await letGo(tester, finger);
      expect(span(28), <double>[1, 11]);
    });

    testWidgets(
      'a drag that goes on as the project is replaced ends there, and '
      'does nothing to the one that replaced it',
      (WidgetTester tester) async {
        await show(tester);
        final TestGesture finger = await holdFinger(
          tester,
          barOf(tester, 'B').center,
          Offset(pixelsPerSecond(tester), 0),
        );
        await settle(tester);
        await elsewhere(tester, () {
          fake
            ..path = '/projects/other.ecproj'
            ..layers = <FakeLayer>[FakeLayer(28, 'Other')];
        });
        fake.commands.clear();
        await finger.moveBy(Offset(pixelsPerSecond(tester), 0));
        await letGo(tester, finger);
        expect(tester.takeException(), isNull);
        expect(fake.commands, isEmpty);
        expect(find.text('Other'), findsOneWidget);
        expect(span(28), <double>[0, 10]);
        final TestGesture next = await holdFinger(
          tester,
          barOf(tester, 'Other').center,
          Offset(pixelsPerSecond(tester), 0),
        );
        await letGo(tester, next);
        expect(span(28), <double>[1, 11], reason: 'the next drag is as any');
      },
    );

    testWidgets('another document that has been read already is shown as '
        'itself', (WidgetTester tester) async {
      await show(tester);
      final EffectsDocument other = EffectsDocument(
        FakeComposition.named(<String>['X', 'Y']).engine(),
      );
      addTearDown(() => tester.runAsync(other.dispose));
      for (final Listenable slice in <Listenable>[
        other.activeComposition,
        other.composition(FakeComposition.id).settings,
        other.composition(FakeComposition.id).layers,
      ]) {
        slice.addListener(() {});
      }
      await settle(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TimelinePane(document: other)),
        ),
      );
      await settle(tester);
      expect(find.text('X'), findsOneWidget);
      expect(find.text('A'), findsNothing);
    });

    testWidgets('a timeline shown twice lets go of the document each showing '
        'made', (WidgetTester tester) async {
      // Asked for first, and so told last: by then each showing has let go of what it was shown
      // with. A telling bound to whichever document the test stood on last leaves the one before it
      // running, which is seen by its rounds still being asked for.
      final List<(EffectsDocument, FakeComposition)> shown =
          <(EffectsDocument, FakeComposition)>[];
      addTearDown(() async {
        expect(shown, hasLength(2));
        for (final (EffectsDocument one, FakeComposition where) in shown) {
          final int asked = where.asked.length;
          await tester.runAsync(() => one.refresh());
          expect(
            where.asked.length,
            asked,
            reason: 'the document this showing was made with has ended',
          );
        }
      });
      shown.add(await show(tester));
      shown.add(
        await show(tester, over: FakeComposition.named(<String>['X', 'Y'])),
      );
    });
  });

  group('a drag', () {
    testWidgets('that the system takes away is taken back, and the next is as '
        'any', (WidgetTester tester) async {
      await show(tester);
      final Rect start = barOf(tester, 'B');
      final TestGesture finger = await holdFinger(
        tester,
        start.center,
        Offset(pixelsPerSecond(tester), 0),
      );
      await settle(tester);
      expect(span(28), <double>[1, 11]);
      await finger.cancel();
      await settle(tester);
      expect(span(28), <double>[0, 10]);
      expect(barOf(tester, 'B'), start);
      expect(fake.steps, 0);
      final TestGesture next = await holdFinger(
        tester,
        start.center,
        Offset(pixelsPerSecond(tester) * 2, 0),
      );
      await letGo(tester, next);
      expect(span(28), <double>[2, 12]);
    });

    testWidgets('goes by what its finger moves, whatever a second one does on '
        'the same row', (WidgetTester tester) async {
      await show(tester);
      final double second = pixelsPerSecond(tester);
      final Rect start = barOf(tester, 'B');
      final TestGesture finger = await holdFinger(
        tester,
        start.center,
        Offset(second, 0),
      );
      await settle(tester);

      final TestGesture beside = await tester.startGesture(
        start.center - Offset(2 * second, 0),
      );
      await tester.pump(const Duration(milliseconds: 20));
      await beside.up();
      await settle(tester);
      expect(span(28), <double>[1, 11], reason: 'a finger on the bar');

      for (final double by in <double>[0, 60]) {
        final TestGesture onTrim = await tester.startGesture(
          barOf(tester, 'B').centerRight - const Offset(50, 0),
        );
        await tester.pump(const Duration(milliseconds: 20));
        await onTrim.moveBy(Offset(-by, 0));
        await settle(tester);
        await onTrim.up();
        await settle(tester);
        expect(span(28), <double>[1, 11], reason: 'on a trim, moved by $by');
      }
      await finger.moveBy(Offset(second, 0));
      await letGo(tester, finger);
      expect(span(28), <double>[2, 12]);
      expect(fake.steps, 1);
    });

    testWidgets(
      'is moved and ended by its own finger alone, when two are on one grip',
      (WidgetTester tester) async {
        await show(tester);
        final double second = pixelsPerSecond(tester);
        final Offset grip = barOf(tester, 'B').center;
        final TestGesture own = await holdFinger(
          tester,
          grip,
          Offset(second, 0),
        );
        await settle(tester);
        expect(span(28), <double>[1, 11]);

        // Another finger on the very place the first one took the bar by: its own drag is refused,
        // since one drag goes on at a time, so what it moves is not more of the first finger's drag.
        final TestGesture other = await tester.startGesture(grip);
        await other.moveBy(Offset(3 * second, 0));
        await settle(tester);
        expect(span(28), <double>[
          1,
          11,
        ], reason: 'another finger moved the bar by three seconds');

        // And its going away is not the end of the drag: the bar still shows the first finger's.
        await other.up();
        await settle(tester);
        expect(
          barOf(tester, 'B').left,
          closeTo(handleWidth + second, 0.01),
          reason: 'the drag is the first finger\'s yet',
        );

        await own.moveBy(Offset(second, 0));
        await letGo(tester, own);
        expect(span(28), <double>[2, 12]);
        expect(fake.steps, 1, reason: 'one drag, one undo step');
      },
    );

    testWidgets('goes on when the system takes another finger away', (
      WidgetTester tester,
    ) async {
      await show(tester);
      final double second = pixelsPerSecond(tester);
      final Offset grip = barOf(tester, 'B').center;
      final TestGesture own = await holdFinger(tester, grip, Offset(second, 0));
      final TestGesture other = await tester.startGesture(grip);
      await tester.pump(const Duration(milliseconds: 20));
      await other.cancel();
      await settle(tester);
      expect(
        barOf(tester, 'B').left,
        closeTo(handleWidth + second, 0.01),
        reason: 'the taking away of another finger is no cancel',
      );
      await own.moveBy(Offset(second, 0));
      await letGo(tester, own);
      expect(span(28), <double>[2, 12]);
    });

    testWidgets('that comes and goes while the one before is still being answered goes as a step of '
        'its own', (WidgetTester tester) async {
      await show(tester);
      final double second = pixelsPerSecond(tester);
      final Offset grip = barOf(tester, 'B').center;
      final Completer<void> answer = Completer<void>();
      fake.slow[EngineCommandIds.layerTiming] = answer.future;
      final TestGesture first = await holdFinger(
        tester,
        grip,
        Offset(second, 0),
      );
      await letGo(tester, first);

      // The drag before is still unanswered, so no gesture can be made of this finger: it moves the
      // bar by two seconds and goes before the answer comes.
      final TestGesture next = await holdFinger(
        tester,
        grip,
        Offset(2 * second, 0),
      );
      await letGo(tester, next);
      expect(span(28), <double>[0, 10], reason: 'nothing is answered yet');

      // What the second finger moved is not lost: it goes as a call of its own once the engine is
      // free of the one before, of the layer as the engine has it then.
      answer.complete();
      await settle(tester);
      expect(span(28), <double>[3, 13], reason: 'one second, then two more');
      expect(fake.steps, 2, reason: 'each drag is one undo step');
    });

    testWidgets('that the system takes away, with another call made beside it, says what it could '
        'not take back', (WidgetTester tester) async {
      await show(tester);
      final double second = pixelsPerSecond(tester);
      final TestGesture finger = await holdFinger(
        tester,
        barOf(tester, 'B').center,
        Offset(second, 0),
      );
      await settle(tester);
      expect(span(28), <double>[1, 11]);

      // Another part of the app makes a call while the drag goes on: the step the drag made is no
      // longer the one on top of the state it began from, so the engine will not undo it.
      await tester.runAsync(
        () => document.engine.layer.timing(layers: <int>[4], delta: 1),
      );
      await settle(tester);

      await finger.cancel();
      await settle(tester);
      expect(span(28), <double>[1, 11], reason: 'what the drag moved stands');
      expect(
        find.text(
          'The drag was taken away, and what it had moved could not be undone.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('is the only one: another finger drags no other layer until it '
        'has ended', (WidgetTester tester) async {
      await show(tester);
      final double second = pixelsPerSecond(tester);
      final TestGesture first = await tester.startGesture(
        barOf(tester, 'A').center,
      );
      await first.moveBy(Offset(second, 0));
      await settle(tester);
      final TestGesture other = await tester.startGesture(
        barOf(tester, 'B').center,
      );
      for (int move = 0; move < 3; move++) {
        await other.moveBy(Offset(second, 0));
        await settle(tester);
        await first.moveBy(Offset(second, 0));
        await settle(tester);
      }
      await letGo(tester, first);
      await other.moveBy(Offset(second, 0));
      await letGo(tester, other);
      expect(span(4), <double>[4, 14]);
      expect(span(28), <double>[0, 10]);
      expect(fake.steps, 1, reason: 'one drag, one undo step');
    });

    testWidgets('that begins before the one before has ended starts from where '
        'that one left the layer', (WidgetTester tester) async {
      await show(tester);
      final double second = pixelsPerSecond(tester);
      final Completer<void> answer = Completer<void>();
      fake.slow[EngineCommandIds.layerTiming] = answer.future;
      final Offset middle = barOf(tester, 'B').center;
      final TestGesture first = await holdFinger(
        tester,
        middle,
        Offset(second, 0),
      );
      await letGo(tester, first);
      final TestGesture next = await holdFinger(
        tester,
        middle,
        Offset(second * 2, 0),
      );
      await settle(tester);
      expect(span(28), <double>[0, 10], reason: 'nothing is answered yet');
      expect(barOf(tester, 'B').left, closeTo(handleWidth + second, 0.01));
      answer.complete();
      await settle(tester);
      await next.moveBy(Offset(second, 0));
      await letGo(tester, next);
      expect(span(28), <double>[4, 14]);
      expect(fake.steps, 2);
    });

    testWidgets('whose finger has been lifted sends its last value, though its '
        'row goes or the timeline does', (WidgetTester tester) async {
      for (final bool whole in <bool>[false, true]) {
        await show(
          tester,
          over: FakeComposition.named(<String>[
            for (int layer = 0; layer < 100; layer++) 'L$layer',
          ]),
        );
        final double second = pixelsPerSecond(tester);
        final Completer<void> answer = Completer<void>();
        fake.slow[EngineCommandIds.layerTiming] = answer.future;
        final TestGesture finger = await holdFinger(
          tester,
          barOf(tester, 'L1').center,
          Offset(second, 0),
        );
        await settle(tester);
        await finger.moveBy(Offset(second, 0));
        await finger.up();
        await tester.pump();
        if (whole) {
          await tester.pumpWidget(const SizedBox());
        } else {
          downOf(tester).jumpTo(3000);
          await tester.pump();
          expect(find.text('L1'), findsNothing);
        }
        expect(fake.commands, isEmpty);
        answer.complete();
        await settle(tester);
        expect(span(28), <double>[2, 12]);
        expect(fake.steps, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('of an end is never shown past the other end, nor is the layer '
        'left without a frame', (WidgetTester tester) async {
      await show(tester);
      await elsewhere(tester, () => fake.layer(4).outPoint = 5);
      final Rect start = barOf(tester, 'A');
      TestGesture finger = await holdFinger(
        tester,
        Offset(start.left + 4, start.center.dy),
        Offset(pixelsPerSecond(tester) * 8, 0),
      );
      expect(barOf(tester, 'A').left, closeTo(start.right, 0.01));
      await letGo(tester, finger);
      expect(span(4), <Matcher>[closeTo(5 - 1 / 30, 1e-9), equals(5)]);

      await tester.runAsync(document.undo);
      await settle(tester);
      expect(barOf(tester, 'A'), start);
      finger = await holdFinger(
        tester,
        Offset(start.right - 4, start.center.dy),
        Offset(-pixelsPerSecond(tester) * 4, 0),
      );
      await finger.moveBy(Offset(-pixelsPerSecond(tester) * 4, 0));
      await tester.pump();
      expect(barOf(tester, 'A').right, closeTo(start.left + leastBar, 0.01));
      await letGo(tester, finger);
      expect(span(4), <Matcher>[equals(0), closeTo(1 / 30, 1e-9)]);
    });

    testWidgets('carries a layer past the composition\'s ends and back', (
      WidgetTester tester,
    ) async {
      for (final (double, double) at in <(double, double)>[(4, 6), (3, 8)]) {
        await show(tester);
        await elsewhere(
          tester,
          () => fake.layer(4)
            ..inPoint = at.$1
            ..outPoint = at.$2,
        );
        for (final double way in <double>[1, -1]) {
          TestGesture finger = await holdFinger(
            tester,
            barOf(tester, 'A').center,
            Offset(way * pixelsPerSecond(tester) * 12, 0),
          );
          await letGo(tester, finger);
          expect(span(4), <double>[at.$1 + way * 12, at.$2 + way * 12]);
          final Rect line = barOf(
            tester,
            'A',
          ).intersect(const Rect.fromLTRB(handleWidth, 0, 390, 844));
          expect(line.width, closeTo(leastBar, 0.01), reason: 'a line shows');
          finger = await holdFinger(
            tester,
            line.center,
            Offset(-way * pixelsPerSecond(tester) * 12, 0),
          );
          await letGo(tester, finger);
          expect(span(4), <Matcher>[
            closeTo(at.$1, 1e-9),
            closeTo(at.$2, 1e-9),
          ]);
        }
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('a row that is dropped', () {
    testWidgets(
      'stays where it was dropped while the engine has not answered',
      (WidgetTester tester) async {
        await show(tester);
        final Completer<void> first = Completer<void>();
        final Completer<void> second = Completer<void>();
        fake.slow[EngineCommandIds.layerArrange] = first.future;
        await reorderBy(tester, 0, 2);
        await settle(tester);
        List<String> shown() => <String>['A', 'B', 'C']
          ..sort(
            (String a, String b) =>
                barOf(tester, a).top.compareTo(barOf(tester, b).top),
          );
        expect(shown(), <String>['B', 'C', 'A']);
        fake.slow[EngineCommandIds.layerArrange] = second.future;
        await reorderBy(tester, 0, 1);
        await settle(tester);
        expect(shown(), <String>['C', 'B', 'A']);
        expect(fake.commands, isEmpty);
        first.complete();
        await settle(tester);
        expect(fake.commands, hasLength(1));
        expect(shown(), <String>['C', 'B', 'A'], reason: 'the second drop');
        second.complete();
        await settle(tester);
        expect(shown(), <String>['C', 'B', 'A']);
        expect(
          <String>[for (final FakeLayer layer in fake.layers) layer.name],
          <String>['C', 'B', 'A'],
        );
      },
    );

    testWidgets('goes back when the engine refuses it, which is told', (
      WidgetTester tester,
    ) async {
      await show(tester);
      fake.refusing[EngineCommandIds.layerArrange] =
          const CommandFailedException(
            EngineCommandIds.layerArrange,
            '“A” is locked',
            message: 'layer.arrange: “A” is locked',
          );
      await reorderBy(tester, 0, 2);
      await settle(tester);
      expect(find.text('layer.arrange: “A” is locked'), findsOneWidget);
      expect(barOf(tester, 'A').top, firstRowTop + 4);
    });

    testWidgets('shows a layer that goes meanwhile no more', (
      WidgetTester tester,
    ) async {
      await show(tester);
      final Completer<void> answer = Completer<void>();
      fake.slow[EngineCommandIds.layerArrange] = answer.future;
      await reorderBy(tester, 0, 2);
      await elsewhere(tester, () => fake.layers.removeLast());
      expect(find.byType(LayerRow), findsNWidgets(2));
      answer.complete();
      await settle(tester);
      expect(find.byType(LayerRow), findsNWidgets(2));
    });

    testWidgets('is carried over its own pane alone', (
      WidgetTester tester,
    ) async {
      await show(tester);
      await zoomIn(tester);
      final TestGesture finger = await lift(tester, 0, 20);
      expect(
        find.descendant(
          of: find.byType(CompositionTimeline),
          matching: find.byType(LayerRow),
        ),
        findsNWidgets(3),
      );
      await finger.up();
      await tester.pumpAndSettle();
    });
  });

  group('a screen reader', () {
    /// The semantics under the timeline, each label with what can be done with it.
    Map<String, SemanticsNode> nodes(WidgetTester tester) {
      final Map<String, SemanticsNode> found = <String, SemanticsNode>{};
      void read(SemanticsNode node) {
        final SemanticsData data = node.getSemanticsData();
        if (data.label.isNotEmpty) found[data.label] = node;
        for (final SemanticsAction scroll in <SemanticsAction>[
          SemanticsAction.scrollLeft,
          SemanticsAction.scrollRight,
        ]) {
          // The rows are as wide as the screen here, so nothing scrolls along time.
          expect(
            data.hasAction(scroll),
            isFalse,
            reason: 'a drag of "${data.label}" told as a scroll names no place',
          );
        }
        node.visitChildren((SemanticsNode child) {
          read(child);
          return true;
        });
      }

      read(tester.getSemantics(find.byType(TimelinePane)));
      return found;
    }

    void act(SemanticsNode node, SemanticsAction action, [String? custom]) =>
        node.owner!.performAction(
          node.id,
          action,
          custom == null
              ? null
              : CustomSemanticsAction.getIdentifier(
                  CustomSemanticsAction(label: custom),
                ),
        );

    testWidgets('does each of the operations, with what names its layer and '
        'its place', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await show(tester);
      expect(
        nodes(tester).keys,
        containsAll(<String>['Playhead', 'A', 'Reorder A', 'B', 'Reorder B']),
      );
      final SemanticsNode playhead = nodes(tester)['Playhead']!;
      expect(playhead.value, '0.00 seconds');
      expect(playhead.increasedValue, '2.00 seconds');
      for (int press = 0; press < 2; press++) {
        act(playhead, SemanticsAction.increase);
        await settle(tester);
      }
      expect(fake.time, closeTo(4, 1e-9));
      act(playhead, SemanticsAction.decrease);
      await settle(tester);
      expect(fake.time, closeTo(2, 1e-9));
      expect(nodes(tester)['Playhead']!.value, '2.00 seconds');

      const SemanticsAction custom = SemanticsAction.customAction;
      act(nodes(tester)['A']!, custom, 'Trim the start to the playhead');
      await settle(tester);
      expect(span(4), <double>[2, 10]);
      act(nodes(tester)['B']!, custom, 'Trim the end to the playhead');
      await settle(tester);
      expect(span(28), <double>[0, 2]);
      await elsewhere(
        tester,
        () => fake.layer(52)
          ..inPoint = 1
          ..outPoint = 11,
      );
      act(nodes(tester)['C']!, custom, 'Move to the playhead');
      await settle(tester);
      expect(span(52), <double>[2, 12]);

      act(nodes(tester)['C']!, SemanticsAction.tap);
      await settle(tester);
      expect(fake.selected, <int>[52]);
      expect(
        nodes(tester)['C'],
        matchesSemantics(
          label: 'C',
          hasSelectedState: true,
          isSelected: true,
          hasTapAction: true,
          customActions: const <CustomSemanticsAction>[
            CustomSemanticsAction(label: 'Move to the playhead'),
            CustomSemanticsAction(label: 'Trim the start to the playhead'),
            CustomSemanticsAction(label: 'Trim the end to the playhead'),
          ],
        ),
      );
      act(playhead, SemanticsAction.increase);
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Split'));
      await settle(tester);
      expect(fake.layers, hasLength(4));

      act(nodes(tester)['Reorder A']!, custom, 'Move down');
      await settle(tester);
      expect(
        <String>[for (final FakeLayer layer in fake.layers) layer.name],
        <String>['B', 'A', 'C', 'C'],
      );
      handle.dispose();
    });

    testWidgets('is told what the engine refuses', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await show(tester);
      fake.refusing[EngineCommandIds.layerTiming] =
          const CommandFailedException(
            EngineCommandIds.layerTiming,
            'no such layer',
            message: 'layer.timing: no such layer',
          );
      act(
        nodes(tester)['A']!,
        SemanticsAction.customAction,
        'Move to the playhead',
      );
      await settle(tester);
      expect(find.text('layer.timing: no such layer'), findsOneWidget);
      handle.dispose();
    });
  });

  group('with a finger', () {
    testWidgets('a zoom makes a second wider, and a scroll along the rows '
        'does not move a layer while a drag of a bar does not scroll', (
      WidgetTester tester,
    ) async {
      await show(tester);
      final double before = barOf(tester, 'A').width;
      await zoomIn(tester);
      expect(barOf(tester, 'A').width, closeTo(before * zoomStep, 0.01));

      final ScrollPosition across = acrossOf(tester);
      final double start = across.pixels;
      await tester.drag(handleOf(0), const Offset(-120, 0));
      await settle(tester);
      expect(across.pixels, greaterThanOrEqualTo(start + 100));
      expect(
        fake.commands.where((String c) => c == EngineCommandIds.layerTiming),
        isEmpty,
      );

      final double scrolled = across.pixels;
      await tester.dragFrom(barOf(tester, 'B').center, const Offset(-60, 0));
      await settle(tester);
      expect(across.pixels, scrolled, reason: 'the bar took the drag');
      expect(fake.layer(28).inPoint, lessThan(0));
    });

    testWidgets(
      'a drag on a bar goes the way it begins: along time it moves the '
      'layer, along the list it scrolls the list',
      (WidgetTester tester) async {
        await show(
          tester,
          over: FakeComposition.named(<String>[
            for (int layer = 0; layer < 100; layer++) 'L$layer',
          ]),
        );
        final ScrollPosition down = downOf(tester);
        for (final double at in <double>[195, handleWidth + 8, 390 - 8]) {
          final TestGesture finger = await tester.startGesture(
            Offset(at, barOf(tester, 'L5').center.dy),
          );
          await finger.moveBy(const Offset(6, -30));
          await finger.moveBy(const Offset(40, -60));
          await letGo(tester, finger);
          expect(down.pixels, greaterThan(50), reason: 'from $at');
          expect(fake.commands, isEmpty, reason: 'from $at');
          down.jumpTo(0);
          await settle(tester);
        }
        final TestGesture finger = await tester.startGesture(
          barOf(tester, 'L5').center,
        );
        await finger.moveBy(const Offset(30, 6));
        await finger.moveBy(const Offset(60, 40));
        await letGo(tester, finger);
        expect(down.pixels, 0);
        expect(fake.layers[5].inPoint, greaterThan(0));
      },
    );

    testWidgets(
      'a zoom keeps what is in the middle of the rows there, at once, '
      'and the handles at their left',
      (WidgetTester tester) async {
        await show(tester);
        await zoomIn(tester);
        acrossOf(tester).jumpTo(300);
        await settle(tester);

        /// The time in the middle of the rows.
        double middle() =>
            (acrossOf(tester).pixels + (390 - handleWidth) / 2) /
            pixelsPerSecond(tester);
        final double before = middle();
        for (final (String press, double times) in <(String, double)>[
          ('Zoom in', 2),
          ('Zoom in', 4),
          ('Zoom out', 2),
        ]) {
          await tester.tap(find.byTooltip(press));
          await tester.pump();
          expect(pixelsPerSecond(tester), closeTo(34.2 * 2 * times, 1e-9));
          expect(middle(), closeTo(before, 1e-9), reason: press);
          expect(tester.getTopLeft(handleOf(0)).dx, 0, reason: press);
          await settle(tester);
          expect(middle(), closeTo(before, 1e-9), reason: press);
        }
        for (int press = 0; press < 2; press++) {
          await tester.tap(find.byTooltip('Zoom out'));
          await settle(tester);
        }
        expect(acrossOf(tester).pixels, 0, reason: 'all of it is in view');
      },
    );

    testWidgets(
      'a finger can always scroll the rows along time, by the handles '
      'wherever they are scrolled to',
      (WidgetTester tester) async {
        await show(tester);
        await zoomInToTheMost(tester);
        for (final double at in <double>[900, 3000, 13000]) {
          acrossOf(tester).jumpTo(at);
          await settle(tester);
          expect(tester.getTopLeft(handleOf(1)).dx, 0);
          await tester.drag(handleOf(1), const Offset(80, 0));
          await settle(tester);
          expect(acrossOf(tester).pixels, lessThan(at - 50));
        }
        expect(fake.commands, isEmpty);
        await reorderBy(tester, 0, 2);
        await settle(tester);
        expect(
          fake.layers.last.name,
          'A',
          reason: 'a row is lifted there, however far the rows are scrolled',
        );
      },
    );

    for (final (String long, double seconds, int presses)
        in <(String, double, int)>[
          ('a frame', 1 / 30, 0),
          ('ten seconds', 10, 6),
          ('an hour', 3600, 14),
        ]) {
      testWidgets(
        'a composition of $long is zoomed in until a frame is as wide '
        'as a finger, and no further',
        (WidgetTester tester) async {
          await show(
            tester,
            over: FakeComposition.named(<String>['A', 'B'])
              ..duration = seconds
              ..layer(4).outPoint = seconds
              ..layer(28).outPoint = seconds,
          );
          expect(barOf(tester, 'A').width, closeTo(390 - handleWidth, 0.01));
          for (int press = 0; press < presses; press++) {
            await zoomIn(tester);
          }
          expect(
            tester
                .widget<IconButton>(
                  find.widgetWithIcon(IconButton, Icons.zoom_in),
                )
                .onPressed,
            isNull,
          );
          expect(
            pixelsPerSecond(tester) / 30,
            presses == 0 ? 390 - handleWidth : closeTo(fingerSize, 1e-6),
          );

          // A drag is to the frame, wherever the rows are scrolled to.
          final ScrollPosition across = acrossOf(tester);
          across.jumpTo(across.maxScrollExtent / 2);
          await settle(tester);
          final double frame = pixelsPerSecond(tester) / 30;
          final TestGesture finger = await holdFinger(
            tester,
            Offset(200, barOf(tester, 'A').center.dy),
            Offset(frame, 0),
          );
          await letGo(tester, finger);
          expect(span(4), <Matcher>[
            closeTo(1 / 30, 1e-6),
            closeTo(seconds + 1 / 30, 1e-6),
          ]);

          for (int press = 0; press < presses; press++) {
            await tester.tap(find.byTooltip('Zoom out'));
            await settle(tester);
          }
          expect(
            tester
                .widget<IconButton>(
                  find.widgetWithIcon(IconButton, Icons.zoom_out),
                )
                .onPressed,
            isNull,
            reason: 'the whole composition is the widest view',
          );
        },
      );
    }

    testWidgets('a layer of a frame is moved, and trimmed at either end', (
      WidgetTester tester,
    ) async {
      await show(tester);
      await elsewhere(
        tester,
        () => fake.layer(4)
          ..inPoint = 5
          ..outPoint = 5 + 1 / 30,
      );
      final Offset middle = barOf(tester, 'A').center;
      final double second = pixelsPerSecond(tester);
      await letGo(tester, await holdFinger(tester, middle, Offset(second, 0)));
      expect(span(4).first, closeTo(6, 1e-9));
      await letGo(
        tester,
        await holdFinger(
          tester,
          middle + Offset(second - fingerSize, 0),
          Offset(-second, 0),
        ),
      );
      expect(span(4), <Matcher>[closeTo(5, 1e-9), closeTo(6 + 1 / 30, 1e-9)]);
      final Offset now = barOf(tester, 'A').center;
      await letGo(
        tester,
        await holdFinger(
          tester,
          now + const Offset(fingerSize, 0),
          Offset(second, 0),
        ),
      );
      expect(span(4), <Matcher>[closeTo(5, 1e-9), closeTo(7 + 1 / 30, 1e-9)]);
    });

    testWidgets('a ruler draws the marks that show, however many there are', (
      WidgetTester tester,
    ) async {
      await show(
        tester,
        over: FakeComposition.named(<String>['A'])..duration = 3600,
      );
      await zoomInToTheMost(tester);
      for (final double at in <double>[0, 1000000]) {
        acrossOf(tester).jumpTo(at);
        await settle(tester);
        int marks = 0;
        expect(
          tester.renderObject(
            find.descendant(
              of: find.byType(TimeRuler),
              matching: find.byType(CustomPaint),
            ),
          ),
          paints..everything((Symbol call, _) {
            if (call == #drawLine) marks++;
            return true;
          }),
        );
        expect(marks, inInclusiveRange(390 ~/ 128, 390 ~/ 64 + 5));
      }
    });

    testWidgets('on a narrow screen the time gives way to the buttons, and is '
        'still one line', (WidgetTester tester) async {
      await show(
        tester,
        size: const Size(320, 640),
        over: FakeComposition.named(<String>['A'])
          ..duration = 3600
          ..timeSet = 3599.5,
      );
      expect(tester.takeException(), isNull);
      final Finder time = find.text('3599.50 s');
      expect(tester.getRect(time).height, lessThan(24));
      expect(
        tester.getRect(time).left,
        greaterThanOrEqualTo(tester.getRect(find.byTooltip('Zoom in')).right),
      );
      expect(
        tester.getRect(time).right,
        lessThanOrEqualTo(
          tester.getRect(find.widgetWithText(TextButton, 'Split')).left,
        ),
      );
    });

    testWidgets('every place a finger is put is at least as big as one', (
      WidgetTester tester,
    ) async {
      await show(tester);
      for (final Finder place in <Finder>[
        find.byIcon(Icons.drag_handle).first,
        find.byTooltip('Zoom in'),
        find.byTooltip('Zoom out'),
        find.widgetWithText(TextButton, 'Split'),
        find.byType(TimeRuler),
      ]) {
        final Size size = tester.getSize(place);
        expect(size.height, greaterThanOrEqualTo(48), reason: '$place');
        expect(size.width, greaterThanOrEqualTo(48), reason: '$place');
      }
      final Size handle = tester.getSize(find.byIcon(Icons.drag_handle).first);
      expect(handle.width, greaterThanOrEqualTo(48));
      expect(handle.height, greaterThanOrEqualTo(48));
    });
  });

  group('what the engine refuses', () {
    testWidgets('a refused move is told, and the layer stays where it '
        'is', (WidgetTester tester) async {
      await show(tester);
      fake.refusing[EngineCommandIds.layerTiming] = CommandFailedException(
        EngineCommandIds.layerTiming,
        'no such layer',
        message: 'layer.timing: no such layer',
      );
      final Rect start = barOf(tester, 'A');
      final TestGesture finger = await holdFinger(
        tester,
        start.center,
        Offset(pixelsPerSecond(tester), 0),
      );
      await letGo(tester, finger);
      expect(find.text('layer.timing: no such layer'), findsOneWidget);
      expect(barOf(tester, 'A'), start);
      expect(fake.layer(4).inPoint, 0);
    });
  });
}
