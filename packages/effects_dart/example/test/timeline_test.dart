// The timeline of the example editor over an engine that stands in for one: the rows it makes, what
// a finger does to them, and what an edit builds again. `integration_test/timeline_test.dart` runs
// it over a real engine.

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/edit_turn.dart';
import 'package:effects_dart_example/editor/common/project_session.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/history/history_calls.dart';
import 'package:effects_dart_example/editor/history/history_pane.dart';
import 'package:effects_dart_example/editor/history/history_part.dart';
import 'package:effects_dart_example/editor/timeline/bar_places.dart';
import 'package:effects_dart_example/editor/timeline/layer_row.dart';
import 'package:effects_dart_example/editor/timeline/playhead.dart';
import 'package:effects_dart_example/editor/timeline/row_lift.dart';
import 'package:effects_dart_example/editor/timeline/time_ruler.dart';
import 'package:effects_dart_example/editor/timeline/time_scale.dart';
import 'package:effects_dart_example/editor/timeline/timeline_pane.dart';
import 'package:effects_dart_example/editor/timeline/timeline_scope.dart';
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
      closeTo(2e6, 1e-3),
      reason: 'a million seconds is a rounding short of the width',
    );
  });

  test('a ruler\'s gap is at least what a mark needs, and the one below it is '
      'not, at any scale', () {
    final Random random = Random(204);
    // Scales that lie anywhere, and those where a step is as wide as a mark needs, or a last bit
    // to either side of it, which is where a rounding shows.
    final List<double> scales = <double>[
      for (int made = 0; made < 20000; made++)
        pow(10, random.nextDouble() * 18 - 9).toDouble(),
      for (int decade = -9; decade <= 9; decade++)
        for (final int step in <int>[1, 2, 5])
          for (final double nudge in <double>[-1e-16, 0, 1e-16])
            64 / (step * pow(10.0, decade)) * (1 + 2 * nudge),
    ];
    for (final double perSecond in scales) {
      final TimeScale scale = TimeScale(perSecond);
      final double gap = scale.markGap();
      expect(scale.xOf(gap), greaterThanOrEqualTo(64), reason: '$scale');
      final double decade = pow(
        10,
        (log(gap) / ln10 + 1e-9).floor(),
      ).toDouble();
      final int step = (gap / decade).round();
      final double below = switch (step) {
        1 => decade / 2,
        2 => decade,
        5 => decade * 2,
        _ => throw TestFailure('$scale has a gap of $gap'),
      };
      expect(scale.xOf(below), lessThan(64), reason: '$scale, $gap');
    }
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
  late EditTurn edits;
  late List<int> built;

  /// Shows the timeline of [over], a composition of three layers, A on top, unless a test says
  /// otherwise, on a screen of [size], and waits until its rows are there.
  Future<(EffectsDocument, FakeComposition)> show(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    FakeComposition? over,
    Widget Function(Widget pane)? around,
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
    edits = EditTurn();
    built = <int>[];
    final Widget pane = TimelinePane(
      document: document,
      edits: edits,
      onRowBuilt: built.add,
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey<String>('the screen'),
        child: MaterialApp(home: Scaffold(body: around?.call(pane) ?? pane)),
      ),
    );
    await settle(tester);
    expect(find.byType(LayerRow), findsWidgets);
    return (document, fake);
  }

  /// Shows the timeline of [show] beside the history part's own paths of the
  /// same project: undo and redo in the bar, and the steps under them. The
  /// project opened for the files it needs is what both are shown of, and its
  /// turn is the one the timeline edits are made in, as it is in the app.
  Future<ProjectSession> showWithHistory(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    fake = FakeComposition.named(<String>['A', 'B', 'C']);
    final Directory root = Directory.systemTemp.createTempSync('timeline-');
    addTearDown(() => root.deleteSync(recursive: true));
    final ProjectStore store = ProjectStore(Directory('${root.path}/projects'));
    final ProjectSession session =
        await tester.runAsync(() async {
          final ProjectFolder folder = await store.create('Trim');
          return ProjectSession.begin(
            folder,
            () async => document = EffectsDocument(fake.engine()),
          );
        }) ??
        (throw StateError('the project never opened'));
    // Told to let go of the document this show made, as [show] is for its own.
    addTearDown(() => tester.runAsync(session.document.dispose));
    edits = session.edits;
    built = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: <Widget>[
              Expanded(
                child: TimelinePane(
                  document: document,
                  edits: edits,
                  onRowBuilt: built.add,
                ),
              ),
              HistoryButtons(session: session),
              Expanded(child: HistoryPane(session: session)),
            ],
          ),
        ),
      ),
    );
    await settle(tester);
    expect(find.byType(LayerRow), findsWidgets);
    return session;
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

  /// The row that is lifted, as it is carried over the others.
  final Finder carried = find.descendant(
    of: find.byWidgetPredicate(
      (Widget widget) => widget is Material && widget.elevation == 6,
    ),
    matching: find.byType(LayerRow),
  );

  /// The names of the layers, from the top one down, as the engine has them.
  List<String> namesOf(FakeComposition fake) => <String>[
    for (final FakeLayer layer in fake.layers) layer.name,
  ];

  /// Puts the row standing at [from] again at [to], or at the bottom: a test moves a row as a
  /// command's answer comes, as one whole new list set through the fake.
  void moveRow(FakeComposition fake, int from, int to) {
    final List<FakeLayer> rows = <FakeLayer>[
      for (int at = 0; at < fake.layers.length; at++)
        if (at != from) fake.layers[at],
    ];
    rows.insert(to, fake.layers[from]);
    fake.layers = rows;
  }

  /// Takes out the row with the id [id], or the one standing at [at], whole as well.
  void dropRow(FakeComposition fake, {int? id, int? at}) {
    final List<FakeLayer> rows = <FakeLayer>[...fake.layers];
    if (id case final int one) {
      rows.removeWhere((FakeLayer layer) => layer.id == one);
    } else {
      rows.removeAt(at!);
    }
    fake.layers = rows;
  }

  /// Puts [layer] among the rows of [fake] at [at], whole as well.
  void putRow(FakeComposition fake, int at, FakeLayer layer) {
    fake.layers = <FakeLayer>[
      ...fake.layers.take(at),
      layer,
      ...fake.layers.skip(at),
    ];
  }

  /// The names the rows show, in the order they stand on the screen.
  List<String> namesShown(WidgetTester tester) => <String>[
    for (final Text text in tester.widgetList<Text>(
      find.descendant(of: find.byType(LayerRow), matching: find.byType(Text)),
    ))
      text.data!,
  ];

  /// Holds that [names] are the rows the timeline shows, top first, and nothing else: a count
  /// of rows is only worth what it counts, so every row a test counts by is named at its place.
  void expectRows(WidgetTester tester, List<String> names) {
    expect(
      namesShown(tester),
      names,
      reason: 'the rows named stand, in that order, and no others',
    );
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

  Future<void> zoomIn(WidgetTester tester) =>
      pressZoomIn(tester, () => settle(tester));

  /// The semantics under the timeline, each label with what can be done with it.
  Map<String, SemanticsNode> nodesOf(WidgetTester tester) {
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

  Future<void> letGo(WidgetTester tester, TestGesture finger) async {
    await finger.up();
    await settle(tester);
  }

  group('the rows', () {
    for (final MapEntry<String, Size> screen in screens.entries) {
      testWidgets('on ${screen.key} each layer is a row, from the top one '
          'down, as wide as the layer is long', (WidgetTester tester) async {
        await show(tester, size: screen.value);
        expect(namesShown(tester), <String>['A', 'B', 'C']);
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

    testWidgets(
      'that were scrolled out of view come back as they are by then',
      (WidgetTester tester) async {
        await show(
          tester,
          over: FakeComposition.named(<String>[
            for (int layer = 0; layer < 100; layer++) 'L$layer',
          ]),
        );
        downOf(tester).jumpTo(3000);
        await settle(tester);
        expect(find.text('L1'), findsNothing);
        await elsewhere(
          tester,
          () => fake.replace(fake.layer(28).withInPoint(2)),
        );
        downOf(tester).jumpTo(0);
        await settle(tester);
        expect(
          barOf(tester, 'L1').left,
          closeTo(handleWidth + 2 * pixelsPerSecond(tester), 0.01),
        );
      },
    );

    testWidgets('that was scrolled out is dragged where it came back to, with '
        'the values the layer took while it was away', (
      WidgetTester tester,
    ) async {
      await show(
        tester,
        over: FakeComposition.named(<String>[
          for (int layer = 0; layer < 40; layer++) 'L$layer',
        ]),
      );
      downOf(tester).jumpTo(3000);
      await settle(tester);
      expect(find.text('L1'), findsNothing, reason: 'the row is away');
      await elsewhere(
        tester,
        () => fake.replace(fake.layer(28).withInPoint(2)),
      );
      downOf(tester).jumpTo(0);
      await settle(tester);
      final Rect start = barOf(tester, 'L1');
      expect(
        start.left,
        closeTo(handleWidth + 2 * pixelsPerSecond(tester), 0.01),
        reason: 'the row shows where the layer stands by now',
      );
      final TestGesture finger = await holdFinger(
        tester,
        start.center,
        Offset(pixelsPerSecond(tester), 0),
      );
      await letGo(tester, finger);
      expect(span(28), <double>[
        3,
        11,
      ], reason: 'the drag moves the layer from where it came back at');
      expect(
        barOf(tester, 'L1').left,
        closeTo(start.left + pixelsPerSecond(tester), 0.01),
      );
    });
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

        expect(namesOf(fake), <String>['A', 'B', 'B', 'C']);
        expect(
          <double>[fake.layers[1].inPoint, fake.layers[1].outPoint],
          <double>[4, 10],
        );
        expect(
          <double>[fake.layers[2].inPoint, fake.layers[2].outPoint],
          <double>[0, 4],
        );
        expectRows(tester, <String>['A', 'B', 'B', 'C']);
        expect(fake.steps, 1);
      });

      testWidgets('a layer is reordered by a long press on its handle and a '
          'drag to its new place', (WidgetTester tester) async {
        await show(tester, size: screen.value);
        await reorderBy(tester, 0, 2);
        await settle(tester);

        expect(namesOf(fake), <String>['B', 'C', 'A']);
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

        expect(namesOf(fake), <String>['C', 'A', 'B']);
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
      await elsewhere(tester, () => dropRow(fake, id: 28));
      expectRows(tester, <String>['A', 'C']);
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
      await elsewhere(tester, () => moveRow(fake, 1, fake.layers.length - 1));
      await finger.moveBy(Offset(pixelsPerSecond(tester), 0));
      await letGo(tester, finger);
      expect(span(28), <double>[2, 12]);
    });

    testWidgets('a row that is lifted is put back when the layers change, and '
        'nothing is reordered', (WidgetTester tester) async {
      for (final VoidCallback change in <VoidCallback>[
        () => moveRow(fake, 0, fake.layers.length - 1),
        () => dropRow(fake, at: fake.layers.length - 1),
        () => fake.layers = <FakeLayer>[
          ...fake.layers,
          FakeLayer(fake.nextLayer, 'D'),
        ],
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
        final FakeLayer gone = fake.layers[1];
        dropRow(fake, at: 1);
        await document.refresh();
        putRow(fake, 1, FakeLayer(gone.id, 'New'));
        await document.refresh();
      });
      await settle(tester);
      expectRows(tester, <String>['A', 'New', 'C']);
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
        await settle(tester);
        expect(edits.value, isFalse, reason: '$command: the call is out');
        fake.refusing[command] = CommandFailedException(
          command,
          'late',
          message: 'late',
        );
        answer.complete();
        await settle(tester);
        expect(edits.value, isTrue, reason: '$command: it was answered');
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
      expectRows(tester, <String>['A', 'B', 'C']);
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
          home: Scaffold(
            body: TimelinePane(document: other, edits: EditTurn()),
          ),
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
      expect(span(4), <double>[1, 11], reason: 'and so does the other call');
      expect(fake.steps, 2, reason: 'each of the two is a step of its own');
      expect(
        find.text(
          'The drag was taken away, and what it had moved could not be undone.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('of an end, with another call at that same end beside it, sends nothing '
        'more and says why', (WidgetTester tester) async {
      await show(tester);
      final double second = pixelsPerSecond(tester);
      final Rect start = barOf(tester, 'A');
      final TestGesture finger = await holdFinger(
        tester,
        Offset(start.right - 4, start.center.dy),
        Offset(-second * 2, 0),
      );
      await settle(tester);
      expect(span(4), <double>[0, 8]);

      // Another client of the same engine puts its own value at the end the drag is trimming
      // while the drag holds it. From its making to its end the document is the gesture's, and
      // a change made beside it stops the gesture: its next call is not made, the value beside
      // it stands, and the drag says, as it ends, that another change was made beside it. Its
      // cancel answers that the document may not be as it was, and undoes nothing: the gesture
      // had nothing of its own above the change to take back.
      await tester.runAsync(
        () => document.engine.layer.timing(layers: <int>[4], out: 6),
      );
      await settle(tester);
      expect(span(4), <double>[0, 6]);

      await finger.moveBy(Offset(second, 0));
      await settle(tester);
      expect(
        span(4),
        <double>[0, 6],
        reason: 'the value beside the drag stands: the drag sends nothing more',
      );
      expect(
        find.text(
          'another change was made in the document beside the gesture: '
          'it sent nothing more',
        ),
        findsOneWidget,
      );
      await finger.cancel();
      await settle(tester);
      expect(
        span(4),
        <double>[0, 6],
        reason: 'the cancel takes back neither the drag nor the call beside it',
      );
      expect(
        fake.steps,
        2,
        reason: 'the drag\'s step before the change, and the change\'s own',
      );
      expect(
        find.text(
          'The drag was taken away, and what it had moved could not be undone.',
        ),
        findsNothing,
        reason:
            'the drag had ended at the change before the finger left: no take-away is '
            'asked of it',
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
        expect(
          fake.commands,
          <String>[EngineCommandIds.layerTiming],
          reason: 'the one call out at the lift waits alone; going away sends no other',
        );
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
      await elsewhere(
        tester,
        () => fake.replace(fake.layer(4).withOutPoint(5)),
      );
      final Rect start = barOf(tester, 'A');
      TestGesture finger = await holdFinger(
        tester,
        Offset(start.left + 4, start.center.dy),
        Offset(pixelsPerSecond(tester) * 8, 0),
      );
      expect(
        barOf(tester, 'A').left,
        closeTo(start.right - pixelsPerSecond(tester) / 30, 0.01),
        reason: 'a frame short of the other end, where the engine stops it',
      );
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
          () =>
              fake.replace(FakeLayer(4, 'A', inPoint: at.$1, outPoint: at.$2)),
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

  group('one edit at a time', () {
    /// The platforms a recognizer follows several fingers on one place in another way on.
    const TargetPlatformVariant bothPlatforms = TargetPlatformVariant(
      <TargetPlatform>{TargetPlatform.android, TargetPlatform.iOS},
    );

    for (final String where in <String>['the same grip', 'another row']) {
      testWidgets(
        'a drag goes by its own finger\'s movement while others are down on '
        '$where, and what they do begins nothing',
        (WidgetTester tester) async {
          await show(tester);
          final double second = pixelsPerSecond(tester);
          final Offset grip = barOf(tester, 'B').center;
          final Offset beside = where == 'the same grip'
              ? grip
              : barOf(tester, 'A').center;
          final TestGesture own = await tester.startGesture(grip);

          // One that comes down before the first has gone far enough for a drag begins none of its
          // own, and not the first one's either.
          final TestGesture before = await tester.startGesture(beside);
          await before.moveBy(Offset(3 * second, 0));
          await settle(tester);
          expect(fake.commands, isEmpty);
          expect(barOf(tester, 'B').center, grip);

          await own.moveBy(Offset(second, 0));
          await settle(tester);
          expect(span(28), <double>[1, 11]);
          await before.moveBy(Offset(-2 * second, 0));
          await own.moveBy(Offset(second, 0));
          await settle(tester);
          expect(span(28), <double>[2, 12]);

          // One that comes down while the first drags.
          final TestGesture after = await tester.startGesture(beside);
          await own.moveBy(Offset(second / 2, 0));
          await after.moveBy(Offset(-3 * second, 0));
          await own.moveBy(Offset(second / 2, 0));
          await settle(tester);
          expect(span(28), <double>[3, 13]);
          expect(
            barOf(tester, 'B').center.dx,
            closeTo(grip.dx + 3 * second, 1e-6),
          );

          // Their going is no end of the first one's drag, and no tap of theirs.
          await after.up();
          await before.cancel();
          await settle(tester);
          expect(edits.value, isFalse);
          await own.moveBy(Offset(second, 0));
          await letGo(tester, own);
          expect(span(28), <double>[4, 14]);
          expect(span(4), <double>[0, 10]);
          expect(fake.steps, 1, reason: 'one drag, one undo step');
          expect(fake.commands.toSet(), <String>{EngineCommandIds.layerTiming});
          expect(find.byType(SnackBar), findsNothing);
          expect(edits.value, isTrue);
        },
        variant: bothPlatforms,
      );
    }

    testWidgets(
      'a finger that came down while the turn was taken begins no drag '
      'of one that comes down after it',
      (WidgetTester tester) async {
        await show(tester);
        final Offset grip = barOf(tester, 'B').center;
        final EditHold hold = edits.take()!;
        final TestGesture before = await tester.startGesture(grip);
        hold.giveBack();
        await settle(tester);
        final TestGesture after = await tester.startGesture(grip);
        await before.moveBy(Offset(3 * pixelsPerSecond(tester), 0));
        // Too little for a drag of its own.
        await after.moveBy(const Offset(10, 0));
        await settle(tester);
        expect(fake.commands, isEmpty);
        expect(barOf(tester, 'B').center, grip);
        await before.up();
        await letGo(tester, after);
        expect(edits.value, isTrue);
      },
      variant: bothPlatforms,
    );

    testWidgets('a drag counts what its finger went before it was one', (
      WidgetTester tester,
    ) async {
      await show(tester);
      final Rect start = barOf(tester, 'B');
      final TestGesture finger = await tester.startGesture(start.center);
      // Less than a finger has to go for a drag, so nothing shows yet.
      for (int step = 0; step < 3; step++) {
        await finger.moveBy(const Offset(5, 1));
        await tester.pump();
        expect(barOf(tester, 'B'), start);
      }
      await finger.moveBy(const Offset(5, 1));
      await tester.pump();
      final double frame = pixelsPerSecond(tester) / fake.frameRate;
      expect(
        barOf(tester, 'B').left - start.left,
        closeTo((20 / frame).round() * frame, 1e-6),
        reason: 'the bar is under the finger, to the frame',
      );
      await letGo(tester, finger);
    });

    testWidgets('a drag in a row laid out anew meanwhile goes on as the row is '
        'now', (WidgetTester tester) async {
      await show(tester);
      final double second = pixelsPerSecond(tester);
      final TestGesture finger = await holdFinger(
        tester,
        barOf(tester, 'B').center,
        Offset(second, 0),
      );
      await zoomIn(tester);
      await finger.moveBy(Offset(2 * second, 0));
      await letGo(tester, finger);
      expect(span(28), <double>[
        2,
        12,
      ], reason: 'twice as many pixels a second');
    });

    testWidgets('a trackpad\'s pan over a bar scrolls the rows and drags no '
        'layer', (WidgetTester tester) async {
      await show(tester);
      await zoomIn(tester);
      final double at = acrossOf(tester).pixels;
      // A finger was here before: a pan has no finger of its own, and goes by none that was.
      await letGo(
        tester,
        await holdFinger(tester, barOf(tester, 'A').center, const Offset(1, 0)),
      );
      fake.commands.clear();
      final TestGesture pad = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      final Offset over = Offset(200, barOf(tester, 'A').center.dy);
      await pad.panZoomStart(over);
      for (double pan = -20; pan >= -100; pan -= 20) {
        await pad.panZoomUpdate(over, pan: Offset(pan, 0));
      }
      await pad.panZoomEnd();
      await settle(tester);
      expect(acrossOf(tester).pixels, greaterThan(at + 50));
      expect(fake.commands, isEmpty);
      expect(edits.value, isTrue);
    });

    testWidgets('the rows are scrolled from a bar while a call has the turn', (
      WidgetTester tester,
    ) async {
      await show(
        tester,
        over: FakeComposition.named(<String>[
          for (int layer = 0; layer < 100; layer++) 'L$layer',
        ]),
      );
      // Also once a finger was down to change something, and has gone.
      for (final double drags in <double>[0, 60]) {
        await letGo(
          tester,
          await holdFinger(
            tester,
            barOf(tester, 'L5').center,
            Offset(drags, 0),
          ),
        );
        fake.commands.clear();
        final EditHold hold = edits.take()!;
        await tester.dragFrom(
          barOf(tester, 'L5').center,
          const Offset(0, -200),
        );
        await settle(tester);
        expect(downOf(tester).pixels, greaterThan(100));
        hold.giveBack();
        await settle(tester);
        expect(fake.commands, isEmpty);
        expect(edits.value, isTrue);
        downOf(tester).jumpTo(0);
        await settle(tester);
      }
    });

    /// What a finger is put on, the way it is moved there, and the command it changes something by.
    final Map<String, (Offset Function(WidgetTester tester), Offset, String)>
    places = <String, (Offset Function(WidgetTester), Offset, String)>{
      'a bar': (
        (WidgetTester tester) => barOf(tester, 'A').center,
        const Offset(40, 0),
        EngineCommandIds.layerTiming,
      ),
      'a bar\'s start': (
        (WidgetTester tester) =>
            barOf(tester, 'A').centerLeft + const Offset(4, 0),
        const Offset(40, 0),
        EngineCommandIds.layerTiming,
      ),
      'a bar\'s end': (
        (WidgetTester tester) =>
            barOf(tester, 'A').centerRight - const Offset(4, 0),
        const Offset(-40, 0),
        EngineCommandIds.layerTiming,
      ),
      'a handle': (
        (WidgetTester tester) => tester.getCenter(handleOf(0)),
        const Offset(0, rowHeight * 1.5),
        EngineCommandIds.layerArrange,
      ),
      'the ruler': (
        (WidgetTester tester) => rulerAt(tester, 5),
        const Offset(40, 0),
        EngineCommandIds.timeSet,
      ),
    };

    places.forEach((
      String name,
      (Offset Function(WidgetTester tester), Offset, String) place,
    ) {
      final (
        Offset Function(WidgetTester tester) at,
        Offset by,
        String command,
      ) = place;
      testWidgets(
        'a finger that comes down on $name while an edit has the turn '
        'begins nothing, then or later',
        (WidgetTester tester) async {
          await show(tester);

          /// Presses [finger], long enough for a row to lift, moves it and lifts it.
          Future<void> whole(TestGesture finger) async {
            await tester.pump(kLongPressTimeout + const Duration(seconds: 1));
            await finger.moveBy(by);
            await tester.pump(const Duration(milliseconds: 50));
            await finger.moveBy(by / 8);
            await letGo(tester, finger);
            await tester.pumpAndSettle();
          }

          // The whole of it while the turn is taken.
          EditHold hold = edits.take()!;
          await whole(await tester.startGesture(at(tester)));
          // A tap that ends once the turn is free, and a drag that begins then: before the frame that
          // shows it is, and after it.
          final TestGesture tap = await tester.startGesture(at(tester));
          hold.giveBack();
          await letGo(tester, tap);
          for (final bool shown in <bool>[false, true]) {
            hold = edits.take()!;
            if (shown) await tester.pump();
            final TestGesture finger = await tester.startGesture(at(tester));
            hold.giveBack();
            if (shown) await tester.pump();
            expect(carried, findsNothing);
            await whole(finger);
          }
          expect(fake.commands, isEmpty);
          expect(edits.value, isTrue);
          expect(find.byType(SnackBar), findsNothing);

          // And one that comes down while it is free is as any.
          await whole(await tester.startGesture(at(tester)));
          expect(fake.commands.toSet(), <String>{command});
          expect(edits.value, isTrue);
        },
      );
    });

    testWidgets('a handle lifts no row while a bar is dragged, and a bar is not '
        'dragged while a row is lifted', (WidgetTester tester) async {
      await show(tester);
      final double second = pixelsPerSecond(tester);
      final TestGesture drag = await holdFinger(
        tester,
        barOf(tester, 'B').center,
        Offset(second, 0),
      );
      await settle(tester);
      TestGesture other = await lift(tester, 0, rowHeight * 0.75);
      expect(carried, findsNothing);
      await letGo(tester, other);
      await drag.moveBy(Offset(second, 0));
      await letGo(tester, drag);
      expect(span(28), <double>[2, 12]);
      expect(namesOf(fake), <String>['A', 'B', 'C']);
      expect(fake.steps, 1, reason: 'no other step came between its calls');

      final TestGesture row = await lift(tester, 0, rowHeight * 0.75);
      expect(carried, findsOneWidget);
      other = await holdFinger(
        tester,
        barOf(tester, 'C').center,
        Offset(second, 0),
      );
      await letGo(tester, other);
      expect(span(52), <double>[0, 10]);
      // A finger on another handle does not let go of the row that is carried.
      other = await lift(tester, 1, 0);
      expect(carried, findsOneWidget);
      await other.up();
      await tester.pump();
      expect(carried, findsOneWidget);
      await row.up();
      await tester.pumpAndSettle();
      await settle(tester);
      expect(namesOf(fake), <String>['B', 'A', 'C']);
      expect(edits.value, isTrue);
    });

    testWidgets('a press on a handle lifts nothing once an edit has begun, the '
        'layers are in another order, or the row is out of view', (
      WidgetTester tester,
    ) async {
      for (final (String what, Future<void> Function() meanwhile)
          in <(String, Future<void> Function())>[
            ('an edit', () async => addTearDown(edits.take()!.giveBack)),
            // No frame comes before the press is long enough.
            (
              'another order',
              () => tester.runAsync(() {
                moveRow(fake, fake.layers.length - 1, 0);
                return document.refresh();
              }),
            ),
            (
              'a layer less',
              () => elsewhere(tester, () => dropRow(fake, at: 0)),
            ),
            (
              'out of view',
              () {
                downOf(tester).jumpTo(3000);
                return tester.pump();
              },
            ),
          ]) {
        await show(
          tester,
          over: FakeComposition.named(<String>[
            for (int layer = 0; layer < 100; layer++) 'L$layer',
          ]),
        );
        final TestGesture finger = await tester.startGesture(
          tester.getCenter(handleOf(0)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await meanwhile();
        final bool isFree = edits.value;
        expect(isFree, what != 'an edit');
        await tester.pump(kLongPressTimeout);
        expect(carried, findsNothing, reason: what);
        await finger.moveBy(const Offset(0, rowHeight * 0.75));
        await finger.up();
        await tester.pumpAndSettle();
        await settle(tester);
        expect(tester.takeException(), isNull, reason: what);
        expect(fake.commands, isEmpty, reason: what);
        expect(edits.value, isFree, reason: what);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('what would change something is shown to be out of reach while '
        'an edit has the turn, and no row is built again by it', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await show(tester);
      await tester.tapAt(barOf(tester, 'A').center);
      await settle(tester);

      /// What a screen reader is offered of each, by its label.
      Map<String, (bool enabled, Set<SemanticsAction>)> offered() =>
          nodesOf(tester).map((String label, SemanticsNode node) {
            final SemanticsData data = node.getSemanticsData();
            return MapEntry<String, (bool, Set<SemanticsAction>)>(label, (
              data.flagsCollection.isEnabled != ui.Tristate.isFalse,
              <SemanticsAction>{
                for (final SemanticsAction action in SemanticsAction.values)
                  if (data.hasAction(action)) action,
              },
            ));
          });
      VoidCallback? split() => tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Split'))
          .onPressed;
      final Map<String, (bool, Set<SemanticsAction>)> free = offered();
      expect(split(), isNotNull);
      expect(free['Split']!.$1, isTrue);
      const Set<SemanticsAction> changes = <SemanticsAction>{
        SemanticsAction.tap,
        SemanticsAction.increase,
        SemanticsAction.decrease,
        SemanticsAction.customAction,
      };
      const List<String> labels = <String>[
        'Playhead',
        'A',
        'Reorder A',
        'B',
        'Reorder B',
        'Split',
      ];
      for (final String label in labels) {
        expect(
          free[label]!.$2.intersection(changes),
          isNotEmpty,
          reason: label,
        );
      }
      built.clear();
      final Set<int> inRows = <int>{};
      final VoidCallback stop = countRows(inRows);
      addTearDown(stop);

      final EditHold hold = edits.take()!;
      await tester.pump();
      await tester.pump();
      final Map<String, (bool, Set<SemanticsAction>)> taken = offered();
      expect(split(), isNull);
      expect(taken['Split']!.$1, isFalse, reason: 'told as disabled');
      for (final String label in labels) {
        expect(taken[label]!.$2.intersection(changes), isEmpty, reason: label);
      }

      hold.giveBack();
      await tester.pump();
      await tester.pump();
      stop();
      expect(split(), isNotNull);
      expect(
        offered().map(
          (String label, (bool, Set<SemanticsAction>) of) =>
              MapEntry<String, String>(label, '$of'),
        ),
        free.map(
          (String label, (bool, Set<SemanticsAction>) of) =>
              MapEntry<String, String>(label, '$of'),
        ),
      );
      expect(built, isEmpty);
      expect(inRows, isEmpty);
      handle.dispose();
    });

    testWidgets('a trim drag holds the turn, what would move its end meanwhile '
        'is refused, and the trim and its cancel end where they say', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = await showWithHistory(tester);
      final double second = pixelsPerSecond(tester);
      await tester.tapAt(barOf(tester, 'A').center);
      await tester.tapAt(rulerAt(tester, 5));
      await settle(tester);
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
            .onPressed,
        isNotNull,
        reason: 'the undo of the bar stands ready while nothing holds the turn',
      );
      final Rect start = barOf(tester, 'A');
      final TestGesture finger = await holdFinger(
        tester,
        Offset(start.right - 4, start.center.dy),
        Offset(second * 3, 0),
      );
      await settle(tester);
      expect(
        span(4),
        <double>[0, 10],
        reason: 'the end stands at the composition end, where the drag has no room out',
      );
      expect(
        edits.value,
        isFalse,
        reason: 'the drag holds the project\'s turn',
      );
      await finger.moveBy(Offset(-second * 4, 0));
      await settle(tester);
      expect(
        span(4),
        <double>[0, 9],
        reason: 'back off the stop and past where it began, the end follows the finger',
      );

      // The app's own paths of changing this very end, asked while the drag holds the turn,
      // reach nothing: Split cuts what the finger has trimmed, and a second finger on the
      // same end would trim it again.
      fake.commands.clear();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Split'))
            .onPressed,
        isNull,
        reason:
            'Split is shown to be out of reach while the trim holds the turn',
      );
      await tester.tap(find.text('Split'));
      await settle(tester);
      expect(
        fake.commands,
        isEmpty,
        reason: 'Split is refused while the drag holds the turn',
      );
      expect(span(4), <double>[0, 9]);

      // The history part's own paths ask to move what this drag is about to
      // write: the undo and the redo of the bar, and a jump back to an earlier
      // step. While the trim holds the turn they show out of reach, and asked
      // anyway they send the engine nothing and say it is another edit's turn.
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
            .onPressed,
        isNull,
        reason:
            'the undo of the bar is shown out of reach while the trim holds '
            'the turn',
      );
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.redo))
            .onPressed,
        isNull,
        reason:
            'the redo of the bar is shown out of reach while the trim holds '
            'the turn',
      );
      final HistoryRow backRow = tester.widget<HistoryRow>(
        find.widgetWithText(HistoryRow, 'Original'),
      );
      expect(
        backRow.onGo,
        isNull,
        reason:
            'the row of an earlier step is shown out of reach while the trim '
            'holds the turn',
      );
      final HistoryCalls calls = HistoryCalls(session);
      expect(
        await calls.undo(),
        anotherEdit,
        reason:
            'the undo asked anyway is refused with the words for another edit',
      );
      expect(
        await calls.redo(),
        anotherEdit,
        reason:
            'the redo asked anyway is refused with the words for another edit',
      );
      expect(
        await calls.goTo(backRow.step),
        anotherEdit,
        reason:
            'the jump asked anyway is refused with the words for another edit',
      );
      expect(
        fake.commands,
        isEmpty,
        reason: 'nothing of what the history asked reached the engine',
      );
      expect(span(4), <double>[
        0,
        9,
      ], reason: 'the end the drag writes stays where the finger is');

      // The end follows the finger, so the second finger takes it where it now
      // stands: a finger at where the end was before the drag brought it here
      // stands past the bar and comes to nothing on its own.
      final Rect current = barOf(tester, 'A');
      final TestGesture beside = await tester.startGesture(
        Offset(current.right - 4, current.center.dy),
      );
      await beside.moveBy(Offset(second, 0));
      await settle(tester);
      expect(
        span(4),
        <double>[0, 9],
        reason: 'a finger on the end the drag trims begins nothing of its own',
      );
      await beside.up();
      await settle(tester);

      // The drag ends where it says, either way: taken away by the system, its cancel stands
      // the end back where the drag found it, since nothing ran beside it to tell apart; let
      // go, it stays under the finger, at the stop wherever it passed it.
      await finger.cancel();
      await settle(tester);
      expect(span(4), <double>[
        0,
        10,
      ], reason: 'the cancel ends where the drag began');
      expect(
        find.byType(SnackBar),
        findsNothing,
        reason: 'nothing was made beside the drag, so its own step gave itself back',
      );
      expect(
        edits.value,
        isTrue,
        reason: 'the turn is given back once the document has read what the cancel did',
      );

      final TestGesture again = await holdFinger(
        tester,
        Offset(start.right - 4, start.center.dy),
        Offset(second * 3, 0),
      );
      await settle(tester);
      await again.moveBy(Offset(-second * 5, 0));
      await letGo(tester, again);
      expect(
        span(4),
        <double>[0, 8],
        reason: 'the trim ends where the finger stands, at the stop wherever it went past it',
      );
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets(
      'a press that comes before the frame that shows it out of reach '
      'makes no edit, and says so',
      (WidgetTester tester) async {
        final SemanticsHandle handle = tester.ensureSemantics();
        await show(tester);
        await tester.tapAt(barOf(tester, 'A').center);
        await settle(tester);
        await elsewhere(tester, () => fake.time = 4);
        fake.commands.clear();
        final VoidCallback split = tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Split'))
            .onPressed!;
        final Map<String, SemanticsNode> nodes = nodesOf(tester);
        const String busy = 'Another change is still being made.';
        for (final VoidCallback press in <VoidCallback>[
          split,
          () => act(nodes['A']!, SemanticsAction.tap),
          () => act(
            nodes['B']!,
            SemanticsAction.customAction,
            'Move to the playhead',
          ),
          () =>
              act(nodes['Reorder B']!, SemanticsAction.customAction, 'Move up'),
          () => act(nodes['Playhead']!, SemanticsAction.increase),
        ]) {
          final EditHold hold = edits.take()!;
          press();
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(find.text(busy), findsOneWidget);
          hold.giveBack();
          await settle(tester);
          ScaffoldMessenger.of(tester.element(find.byType(TimelinePane)))
              .clearSnackBars();
          await tester.pumpAndSettle();
        }
        expect(fake.commands, isEmpty);
        expect(namesOf(fake), <String>['A', 'B', 'C']);

        // Two presses of one frame are one edit.
        split();
        split();
        await settle(tester);
        expectRows(tester, <String>['A', 'A', 'B', 'C']);
        expect(fake.steps, 1);
        handle.dispose();
      },
    );

    testWidgets('a row that is lifted keeps the turn from an action that comes '
        'before the frame that shows it', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await show(tester);
      final SemanticsNode reorder = nodesOf(tester)['Reorder C']!;
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(handleOf(0)),
      );
      await tester.binding.delayed(kLongPressTimeout);
      expect(edits.value, isFalse, reason: 'it is lifted');
      act(reorder, SemanticsAction.customAction, 'Move up');
      await settle(tester);
      expect(find.text('Another change is still being made.'), findsOneWidget);
      expect(fake.commands, isEmpty);
      expect(carried, findsOneWidget);
      await finger.moveBy(const Offset(0, rowHeight * 0.75));
      await finger.up();
      await tester.pumpAndSettle();
      await settle(tester);
      expect(namesOf(fake), <String>['B', 'A', 'C']);
      expect(edits.value, isTrue);
      handle.dispose();
    });

    testWidgets(
      'a press that comes before the frame that shows other layers, or '
      'another project, does nothing to them, and says so',
      (WidgetTester tester) async {
        final SemanticsHandle handle = tester.ensureSemantics();
        const String stale =
            'The project has changed meanwhile: nothing was done.';
        VoidCallback? split() => tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Split'))
            .onPressed;
        for (final (String what, VoidCallback change, List<String> presses)
            in <(String, VoidCallback, List<String>)>[
              (
                'the project is another',
                () => fake.path = '/projects/other.ecproj',
                <String>[
                  'Split',
                  'A',
                  'Move',
                  'Reorder',
                  'Playhead',
                  'ruler',
                  'bar',
                ],
              ),
              (
                'the layers are in another order',
                () => moveRow(fake, fake.layers.length - 1, 0),
                <String>['Reorder'],
              ),
            ]) {
          for (final String press in presses) {
            await show(tester);
            await elsewhere(
              tester,
              () => fake
                ..time = 4
                ..selected = <int>[28],
            );
            final VoidCallback pressed = split()!;
            final Map<String, SemanticsNode> nodes = nodesOf(tester);
            final TestGesture? finger = switch (press) {
              'ruler' => await tester.startGesture(rulerAt(tester, 5)),
              'bar' => await tester.startGesture(barOf(tester, 'A').center),
              _ => null,
            };
            change();
            await tester.runAsync(document.refresh);
            switch (press) {
              case 'Split':
                pressed();
              case 'A':
                act(nodes['A']!, SemanticsAction.tap);
              case 'Move':
                act(
                  nodes['B']!,
                  SemanticsAction.customAction,
                  'Move to the playhead',
                );
              case 'Reorder':
                act(
                  nodes['Reorder B']!,
                  SemanticsAction.customAction,
                  'Move up',
                );
              case 'Playhead':
                act(nodes['Playhead']!, SemanticsAction.increase);
              case _:
                await finger!.up();
            }
            await settle(tester);
            expect(fake.commands, isEmpty, reason: '$what: $press');
            expect(find.text(stale), findsOneWidget, reason: '$what: $press');
            expect(edits.value, isTrue, reason: '$what: $press');
            expect(tester.takeException(), isNull, reason: '$what: $press');
            await tester.pumpWidget(const SizedBox());
          }
        }
        handle.dispose();
      },
    );

    testWidgets(
      'a drag that begins before the frame that shows another project '
      'changes nothing of that',
      (WidgetTester tester) async {
        for (final Offset Function() at in <Offset Function()>[
          () => rulerAt(tester, 5),
          () => barOf(tester, 'A').center,
        ]) {
          await show(tester);
          final TestGesture finger = await tester.startGesture(at());
          fake.path = '/projects/other.ecproj';
          await tester.runAsync(document.refresh);
          await finger.moveBy(const Offset(40, 0));
          // The frame a drag would send its first value in.
          await settle(tester);
          await finger.moveBy(const Offset(40, 0));
          await letGo(tester, finger);
          expect(fake.commands, isEmpty);
          expect(edits.value, isTrue);
          await tester.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets('a tap on a layer whose id another has taken selects none', (
      WidgetTester tester,
    ) async {
      await show(tester);
      final TestGesture finger = await tester.startGesture(
        barOf(tester, 'B').center,
      );
      await tester.runAsync(() async {
        dropRow(fake, at: 1);
        await document.refresh();
        putRow(fake, 1, FakeLayer(28, 'New'));
        await document.refresh();
      });
      await letGo(tester, finger);
      expect(fake.commands, isEmpty);
      expect(edits.value, isTrue);
    });

    testWidgets(
      'Split cuts what is selected as it is pressed, and an action to '
      'the playhead moves the layer from where it is',
      (WidgetTester tester) async {
        final SemanticsHandle handle = tester.ensureSemantics();
        await show(tester);
        await elsewhere(
          tester,
          () => fake
            ..time = 4
            ..selected = <int>[4],
        );
        final VoidCallback split = tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Split'))
            .onPressed!;
        // Read by the document, and not shown yet.
        fake.selected = <int>[28];
        await tester.runAsync(document.refresh);
        split();
        await settle(tester);
        expect(namesOf(fake), <String>['A', 'B', 'B', 'C']);

        final SemanticsNode row = nodesOf(tester)['C']!;
        fake.replace(fake.layer(52).withInPoint(1));
        await tester.runAsync(document.refresh);
        act(row, SemanticsAction.customAction, 'Move to the playhead');
        await settle(tester);
        expect(span(52), <double>[4, 13]);
        handle.dispose();
      },
    );

    testWidgets(
      'a tap has the turn until the selection it makes has been read',
      (WidgetTester tester) async {
        await show(tester);
        await elsewhere(
          tester,
          () => fake
            ..time = 4
            ..selected = <int>[4],
        );
        final Completer<void> answer = Completer<void>();
        fake.slow[EngineCommandIds.layerSelect] = answer.future;
        await tester.tapAt(barOf(tester, 'B').center);
        await settle(tester);
        expect(edits.value, isFalse);
        await tester.tap(
          find.widgetWithText(TextButton, 'Split'),
          warnIfMissed: false,
        );
        await settle(tester);
        expect(fake.commands, <String>[
          EngineCommandIds.layerSelect,
        ], reason: 'the press the turn holds back made no call of its own');
        answer.complete();
        await settle(tester);
        expect(edits.value, isTrue);
        await tester.tap(find.widgetWithText(TextButton, 'Split'));
        await settle(tester);
        expect(namesOf(fake), <String>['A', 'B', 'B', 'C']);
      },
    );
  });

  group('the turn is given back', () {
    /// Holds that no edit has the turn, and that the next one is made.
    Future<void> expectFree(WidgetTester tester, {String layer = 'A'}) async {
      expect(edits.value, isTrue);
      fake
        ..refusing.clear()
        ..slow.clear()
        ..commands.clear();
      final int layerId = fake.layers
          .firstWhere((FakeLayer held) => held.name == layer)
          .id;
      final List<double> was = span(layerId);
      // A quarter of the way from its left, not at the centre: a layer whose end
      // hangs past the composition's has its centre in the trim of that end, and a
      // trim there is a real drag the measured clamp leaves where it was.
      final Rect bar = barOf(tester, layer);
      await letGo(
        tester,
        await holdFinger(
          tester,
          bar.centerLeft + Offset(bar.width / 4, 0),
          Offset(pixelsPerSecond(tester), 0),
        ),
      );
      expect(
        fake.commands,
        contains(EngineCommandIds.layerTiming),
        reason: 'the next drag is as any, and times a layer',
      );
      expect(
        span(layerId),
        isNot(was),
        reason:
            'and it moves the layer, which is what an undo of it can take back',
      );
      expect(edits.value, isTrue);
      expect(tester.takeException(), isNull);
    }

    /// Puts a finger on the bar of B, and has it drag for a second when [drags].
    Future<TestGesture> fingerOnB(
      WidgetTester tester, {
      required bool drags,
    }) async {
      final TestGesture finger = await tester.startGesture(
        barOf(tester, 'B').center,
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (drags) {
        await finger.moveBy(Offset(pixelsPerSecond(tester), 0));
        await settle(tester);
        expect(span(28), <double>[1, 11]);
      }
      expect(edits.value, isFalse);
      return finger;
    }

    testWidgets('by a press that became no drag, wherever it was', (
      WidgetTester tester,
    ) async {
      await show(tester);
      for (final Offset at in <Offset>[
        barOf(tester, 'B').center,
        barOf(tester, 'B').centerLeft + const Offset(4, 0),
        barOf(tester, 'B').centerRight - const Offset(4, 0),
        rulerAt(tester, 4),
      ]) {
        final TestGesture finger = await tester.startGesture(at);
        await tester.pump(kLongPressTimeout);
        expect(edits.value, isFalse);
        await letGo(tester, finger);
        await expectFree(tester);
      }
      // A press of a handle that lifts nothing takes no turn at all.
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(handleOf(0)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(edits.value, isTrue);
      await letGo(tester, finger);
      await expectFree(tester);
    });

    testWidgets('by a finger that scrolls the list from a bar', (
      WidgetTester tester,
    ) async {
      await show(
        tester,
        over: FakeComposition.named(<String>[
          for (int layer = 0; layer < 100; layer++) 'L$layer',
        ]),
      );
      final TestGesture finger = await tester.startGesture(
        barOf(tester, 'L5').center,
      );
      await finger.moveBy(const Offset(0, -30));
      await finger.moveBy(const Offset(0, -30));
      await tester.pump();
      expect(downOf(tester).pixels, greaterThan(0));
      expect(edits.value, isFalse);
      await letGo(tester, finger);
      await expectFree(tester, layer: 'L5');
    });

    testWidgets('by a drag once its last call has been answered and read', (
      WidgetTester tester,
    ) async {
      await show(tester);
      final Completer<void> answer = Completer<void>();
      fake.slow[EngineCommandIds.layerTiming] = answer.future;
      final TestGesture finger = await holdFinger(
        tester,
        barOf(tester, 'B').center,
        Offset(pixelsPerSecond(tester), 0),
      );
      await settle(tester);
      await finger.moveBy(Offset(pixelsPerSecond(tester), 0));
      await letGo(tester, finger);
      expect(edits.value, isFalse);
      final Completer<void> read = Completer<void>();
      fake.slowRead = read.future;
      answer.complete();
      await settle(tester);
      expect(span(28), <double>[2, 12]);
      expect(edits.value, isFalse, reason: 'the document has not read it yet');
      read.complete();
      await settle(tester);
      expect(fake.steps, 1);
      await expectFree(tester);
    });

    for (final bool drags in <bool>[true, false]) {
      final String what = drags ? 'a drag' : 'a press';

      testWidgets('by $what the system takes away', (
        WidgetTester tester,
      ) async {
        await show(tester);
        final TestGesture finger = await fingerOnB(tester, drags: drags);
        await finger.cancel();
        await settle(tester);
        expect(span(28), <double>[0, 10]);
        await expectFree(tester);
      });

      testWidgets('by $what whose layer goes', (WidgetTester tester) async {
        await show(tester);
        final TestGesture finger = await fingerOnB(tester, drags: drags);
        await elsewhere(tester, () => dropRow(fake, id: 28));
        expect(edits.value, isTrue, reason: 'the finger is still down');
        await finger.moveBy(Offset(pixelsPerSecond(tester), 0));
        await letGo(tester, finger);
        await expectFree(tester);
      });

      for (final bool framed in <bool>[true, false]) {
        testWidgets('by $what whose layer another has taken the id of, '
            '${framed ? 'with a frame' : 'with no frame'} before the finger '
            'moves on, and the new layer takes none of it', (
          WidgetTester tester,
        ) async {
          await show(tester);
          final TestGesture finger = await fingerOnB(tester, drags: drags);
          await tester.runAsync(() async {
            final FakeLayer gone = fake.layers[1];
            dropRow(fake, at: 1);
            await document.refresh();
            putRow(fake, 1, FakeLayer(gone.id, 'New'));
            await document.refresh();
          });
          fake.commands.clear();
          if (framed) await settle(tester);
          await finger.moveBy(Offset(2 * pixelsPerSecond(tester), 0));
          await settle(tester);
          expect(find.text('New'), findsOneWidget);
          expect(edits.value, isTrue, reason: 'the finger is still down');
          expect(
            barOf(tester, 'New').left,
            closeTo(handleWidth, 0.01),
            reason: 'drawn where the new layer is',
          );
          await finger.moveBy(Offset(pixelsPerSecond(tester), 0));
          await letGo(tester, finger);
          expect(fake.commands, isEmpty);
          expect(span(28), <double>[0, 10]);
          await expectFree(tester, layer: 'New');
        });
      }

      testWidgets('by $what whose pane goes', (WidgetTester tester) async {
        await show(tester);
        final TestGesture finger = await fingerOnB(tester, drags: drags);
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
        expect(edits.value, isTrue, reason: 'the finger is still down');
        await finger.moveBy(const Offset(60, 0));
        await letGo(tester, finger);
        expect(edits.value, isTrue);
        expect(tester.takeException(), isNull);
      });

      for (final bool taken in <bool>[false, true]) {
        testWidgets('by $what whose document ends before its finger is '
            '${taken ? 'taken away' : 'lifted'}', (WidgetTester tester) async {
          await show(tester);
          final TestGesture finger = await fingerOnB(tester, drags: drags);
          fake.commands.clear();
          await tester.runAsync(document.dispose);
          await tester.pump();
          await finger.moveBy(const Offset(60, 0));
          await (taken ? finger.cancel() : finger.up());
          await settle(tester);
          expect(edits.value, isTrue);
          expect(fake.commands, isEmpty);
          expect(find.byType(SnackBar), findsNothing);
          expect(tester.takeException(), isNull);
        });
      }
    }

    for (final bool inView in <bool>[true, false]) {
      testWidgets('by a drag whose finger was lifted before another layer took '
          'the id of its own, ${inView ? 'in view' : 'out of view'}, so that '
          'a late call reaches a layer that took the place of the one it was '
          'made for, and nothing of the drag after it', (
        WidgetTester tester,
      ) async {
        await show(
          tester,
          over: FakeComposition.named(<String>[
            'A',
            'B',
            for (int layer = 0; layer < 100; layer++) 'L$layer',
          ]),
        );
        final Completer<void> answer = Completer<void>();
        fake.slow[EngineCommandIds.layerTiming] = answer.future;
        final TestGesture finger = await holdFinger(
          tester,
          barOf(tester, 'B').center,
          Offset(pixelsPerSecond(tester), 0),
        );
        await settle(tester);
        // The last value waits for the answer of the call before it.
        await finger.moveBy(Offset(pixelsPerSecond(tester), 0));
        await letGo(tester, finger);
        expect(edits.value, isFalse);
        if (!inView) {
          downOf(tester).jumpTo(3000);
          await settle(tester);
        }
        await tester.runAsync(() async {
          dropRow(fake, at: 1);
          await document.refresh();
          putRow(fake, 1, FakeLayer(28, 'New'));
          await document.refresh();
        });
        await settle(tester);
        expect(edits.value, isFalse, reason: 'the call is out');
        answer.complete();
        await settle(tester);
        expect(
          fake.commands,
          <String>[EngineCommandIds.layerTiming],
          reason:
              'the one call that was out when the finger lifted, and '
              'nothing of the drag after it',
        );
        // The engine resolves a call's layers when it works through it: a call that was made
        // for the old layer is worked through after the new one took the id, and moves the
        // new one — measured on the engine with a call sent to the id an undo gave back.
        expect(span(28), <double>[
          1,
          11,
        ], reason: 'the late call reaches its layers by id');
        if (!inView) {
          downOf(tester).jumpTo(0);
          await settle(tester);
        }
        await expectFree(tester);
      });
    }

    testWidgets(
      'by a drag that ended with its layer, once its call that was out has '
      'been answered and read',
      (WidgetTester tester) async {
        await show(tester);
        final TestGesture finger = await fingerOnB(tester, drags: true);
        final Completer<void> answer = Completer<void>();
        fake.slow[EngineCommandIds.layerTiming] = answer.future;
        await finger.moveBy(const Offset(60, 0));
        await letGo(tester, finger);
        expect(edits.value, isFalse);
        // The round that finds the layer gone is answered while the drag's last call is out.
        await elsewhere(tester, () => dropRow(fake, at: 1));
        expectRows(tester, <String>['A', 'C']);
        expect(edits.value, isFalse, reason: 'the call is out');
        final Completer<void> read = Completer<void>();
        fake.slowRead = read.future;
        answer.complete();
        await settle(tester);
        expect(
          edits.value,
          isFalse,
          reason: 'the read of what the call did is out',
        );
        read.complete();
        await settle(tester);
        await expectFree(tester);
      },
    );

    testWidgets('by a drag taken away before its layer goes, of which there is '
        'nothing to tell', (WidgetTester tester) async {
      await show(tester);
      final Completer<void> answer = Completer<void>();
      fake.slow[EngineCommandIds.layerTiming] = answer.future;
      final TestGesture finger = await holdFinger(
        tester,
        barOf(tester, 'B').center,
        Offset(pixelsPerSecond(tester), 0),
      );
      await settle(tester);
      // The take-back waits for the answer.
      await finger.cancel();
      await settle(tester);
      expect(edits.value, isFalse);
      await elsewhere(tester, () => dropRow(fake, at: 1));
      await elsewhere(tester, () => putRow(fake, 1, FakeLayer(28, 'New')));
      expect(edits.value, isFalse, reason: 'the call is out');
      answer.complete();
      await settle(tester);
      expect(find.byType(SnackBar), findsNothing);
      await expectFree(tester);
    });

    testWidgets('by a drag whose pane goes as a call of it is out, once the '
        'document has read what that did', (WidgetTester tester) async {
      await show(tester);
      final TestGesture finger = await fingerOnB(tester, drags: true);
      // The drag's own call is held back as it goes out: the turn of a pane that goes is only
      // given back once what the call did has been answered and read, not as soon as the call
      // of it is out of the pane's hands.
      final Completer<void> call = Completer<void>();
      fake.slow[EngineCommandIds.layerTiming] = call.future;
      final int called = fake.commands.length;
      await finger.moveBy(const Offset(60, 0));
      await settle(tester);
      expect(
        fake.commands.length,
        called + 1,
        reason: 'the call is with the engine, waiting to answer',
      );
      final Completer<void> read = Completer<void>();
      fake.slowRead = read.future;
      // Something reads the composition when the pane no longer does.
      final DocumentSlice<CompositionState> settings = document
          .composition(FakeComposition.id)
          .settings;
      void listen() {}
      settings.addListener(listen);
      addTearDown(() => settings.removeListener(listen));
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
      expect(edits.value, isFalse, reason: 'the call is out');
      // A read asked after the pane went is answered while the call is still out: the turn waits
      // for the call itself, and then for the read of what it did.
      read.complete();
      await settle(tester);
      expect(
        edits.value,
        isFalse,
        reason: 'the call is out, though a read after it has been answered',
      );
      final Completer<void> after = Completer<void>();
      fake.slowRead = after.future;
      call.complete();
      await settle(tester);
      expect(
        edits.value,
        isFalse,
        reason: 'the read of what the call did is out',
      );
      after.complete();
      await settle(tester);
      expect(edits.value, isTrue);
      await letGo(tester, finger);
      expect(tester.takeException(), isNull);
    });

    testWidgets('by a drag the engine refuses, once its finger is lifted', (
      WidgetTester tester,
    ) async {
      await show(tester);
      final TestGesture finger = await fingerOnB(tester, drags: true);
      fake.refusing[EngineCommandIds.layerTiming] =
          const CommandFailedException(
            EngineCommandIds.layerTiming,
            'no such layer',
            message: 'layer.timing: no such layer',
          );
      await finger.moveBy(Offset(pixelsPerSecond(tester), 0));
      await settle(tester);
      expect(find.text('layer.timing: no such layer'), findsOneWidget);
      expect(edits.value, isFalse, reason: 'the finger is still down');
      await finger.moveBy(Offset(pixelsPerSecond(tester), 0));
      await letGo(tester, finger);
      expect(span(28), <double>[1, 11]);
      await expectFree(tester);
    });

    /// What is pressed or dropped and made by one call, and the call's command.
    final Map<String, Future<void> Function(WidgetTester tester)> calls =
        <String, Future<void> Function(WidgetTester tester)>{
          EngineCommandIds.engineBatch: (WidgetTester tester) async {
            await elsewhere(
              tester,
              () => fake
                ..time = 4
                ..selected = <int>[28],
            );
            await tester.tap(find.widgetWithText(TextButton, 'Split'));
          },
          EngineCommandIds.layerArrange: (WidgetTester tester) =>
              reorderBy(tester, 0, 2),
          EngineCommandIds.layerSelect: (WidgetTester tester) =>
              tester.tapAt(barOf(tester, 'B').center),
          EngineCommandIds.timeSet: (WidgetTester tester) =>
              tester.tapAt(rulerAt(tester, 4)),
        };
    calls.forEach((
      String command,
      Future<void> Function(WidgetTester tester) make,
    ) {
      testWidgets('by $command once it has been answered and read, or refused, '
          'though the pane goes meanwhile', (WidgetTester tester) async {
        for (final (bool refused, bool gone) in <(bool, bool)>[
          (false, false),
          (true, false),
          (false, true),
          (true, true),
        ]) {
          final String how = 'refused $refused, gone $gone';
          await show(tester);
          await make(tester);
          await settle(tester);
          // The same with the engine holding its answer back, and then the read.
          if (refused) {
            fake.refusing[command] = CommandFailedException(
              command,
              'no',
              message: '$command: no',
            );
          }
          final Completer<void> answer = Completer<void>();
          fake.slow[command] = answer.future;
          await make(tester);
          await settle(tester);
          expect(edits.value, isFalse, reason: how);
          if (gone) {
            await tester.pumpWidget(const SizedBox());
            await settle(tester);
            expect(edits.value, isFalse, reason: '$how: the call is out');
          }
          final Completer<void> read = Completer<void>();
          if (!gone) fake.slowRead = read.future;
          answer.complete();
          await settle(tester);
          if (!gone) {
            expect(edits.value, isFalse, reason: '$how: it is not read yet');
          }
          read.complete();
          await settle(tester);
          expect(edits.value, isTrue, reason: how);
          expect(
            find.text('$command: no'),
            refused && !gone ? findsOneWidget : findsNothing,
          );
          if (!gone) await expectFree(tester);
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 10));
        }
      });
    });

    testWidgets(
      'by a row that is dropped where it was, taken away by the system, '
      'or put back as the layers change or its pane goes',
      (WidgetTester tester) async {
        for (final (String how, Future<void> Function(TestGesture finger) end)
            in <(String, Future<void> Function(TestGesture finger))>[
              ('dropped', (TestGesture finger) => finger.up()),
              ('taken away', (TestGesture finger) => finger.cancel()),
              (
                'the layers change',
                (_) => elsewhere(
                  tester,
                  () => moveRow(fake, 0, fake.layers.length - 1),
                ),
              ),
              (
                'a layer goes',
                (_) => elsewhere(
                  tester,
                  () => dropRow(fake, at: fake.layers.length - 1),
                ),
              ),
              ('the pane goes', (_) => tester.pumpWidget(const SizedBox())),
              ('the document ends', (_) => tester.runAsync(document.dispose)),
            ]) {
          await show(tester);
          // Before the first frame it is carried in, and after some.
          for (final double by in <double>[0, 10]) {
            if (how != 'dropped' && how != 'taken away' && by > 0) continue;
            final TestGesture finger = await lift(tester, 0, by);
            expect(carried, findsOneWidget, reason: how);
            expect(edits.value, isFalse, reason: how);
            await end(finger);
            await tester.pumpAndSettle();
            await settle(tester);
            if (how == 'the document ends') {
              await finger.up();
              await tester.pumpAndSettle();
            }
            expect(edits.value, isTrue, reason: how);
            expect(fake.commands, isEmpty, reason: how);
            expect(carried, findsNothing, reason: how);
            if (how == 'dropped' || how == 'taken away') {
              await expectFree(tester);
              fake.commands.clear();
            }
          }
          expect(tester.takeException(), isNull, reason: how);
          await tester.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets(
      'by a row that is lifted and let go of with no frame in between',
      (WidgetTester tester) async {
        await show(tester);
        final TestGesture finger = await tester.startGesture(
          tester.getCenter(handleOf(0)),
        );
        await tester.pump(kLongPressTimeout - const Duration(milliseconds: 1));
        expect(edits.value, isTrue);
        await tester.binding.delayed(const Duration(milliseconds: 2));
        expect(edits.value, isFalse, reason: 'it is lifted');
        await finger.cancel();
        expect(edits.value, isTrue);
        await settle(tester);
        expect(carried, findsNothing);
        await expectFree(tester);
      },
    );

    testWidgets('by a press that the list lifts nothing for', (
      WidgetTester tester,
    ) async {
      await show(tester);
      final TimelineScope scope = TimelineScope(
        document: document,
        edits: edits,
        composition: FakeComposition.id,
        report: (_) {},
      );
      addTearDown(scope.dispose);
      for (final Drag? Function(Offset at) lift in <Drag? Function(Offset at)>[
        (_) => null,
        (_) => throw StateError('the list has no such row'),
      ]) {
        bool? isFree;
        final RowLift press = RowLift(scope, () => true)
          ..onStart = (Offset at) {
            isFree = edits.value;
            return lift(at);
          };
        press.addPointer(const PointerDownEvent(pointer: 100));
        GestureBinding.instance.gestureArena.close(100);
        await tester.pump(kLongPressTimeout);
        expect(isFree, isFalse);
        expect(edits.value, isTrue);
        press.dispose();
      }
      expect(tester.takeException(), isStateError);
    });

    testWidgets('by a drag along the ruler, however it ends', (
      WidgetTester tester,
    ) async {
      for (final (String how, Future<void> Function(TestGesture finger) end)
          in <(String, Future<void> Function(TestGesture finger))>[
            ('lifted', (TestGesture finger) => finger.up()),
            ('taken away', (TestGesture finger) => finger.cancel()),
            (
              'refused',
              (TestGesture finger) async {
                fake.refusing[EngineCommandIds.timeSet] =
                    const CommandFailedException(
                      EngineCommandIds.timeSet,
                      'no',
                      message: 'time.set: no',
                    );
                await finger.moveBy(const Offset(40, 0));
                await settle(tester);
                expect(find.text('time.set: no'), findsOneWidget);
                expect(edits.value, isFalse, reason: 'the finger is down');
                await finger.up();
              },
            ),
            ('the pane goes', (_) => tester.pumpWidget(const SizedBox())),
            (
              'the document ends',
              (TestGesture finger) async {
                await tester.runAsync(document.dispose);
                await finger.up();
              },
            ),
            (
              'the project is another',
              (TestGesture finger) async {
                fake.path = '/projects/other.ecproj';
                await tester.runAsync(document.refresh);
                // Before the frame that shows the other project's timeline, and after it.
                await finger.moveBy(const Offset(40, 0));
                await settle(tester);
                expect(edits.value, isTrue, reason: 'the finger is still down');
                await finger.moveBy(const Offset(40, 0));
                await finger.up();
              },
            ),
          ]) {
        await show(tester);
        final TestGesture finger = await holdFinger(
          tester,
          rulerAt(tester, 5),
          Offset(pixelsPerSecond(tester) * 2, 0),
        );
        await settle(tester);
        expect(fake.time, closeTo(7, 0.001), reason: how);
        expect(edits.value, isFalse, reason: how);
        await end(finger);
        await settle(tester);
        expect(edits.value, isTrue, reason: how);
        expect(fake.time, closeTo(7, 0.001), reason: how);
        if (how != 'the pane goes' && how != 'the document ends') {
          await expectFree(tester);
        }
        expect(tester.takeException(), isNull, reason: how);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      }
    });
  });

  group('a row that is dropped', () {
    testWidgets(
      'stays where it was dropped while the engine has not answered, and no '
      'other is lifted until it has',
      (WidgetTester tester) async {
        await show(tester);
        final Completer<void> answer = Completer<void>();
        fake.slow[EngineCommandIds.layerArrange] = answer.future;
        await reorderBy(tester, 0, 2);
        await settle(tester);
        List<String> shown() => <String>['A', 'B', 'C']
          ..sort(
            (String a, String b) =>
                barOf(tester, a).top.compareTo(barOf(tester, b).top),
          );
        expect(shown(), <String>['B', 'C', 'A']);

        // The place a second row would go to is one of an order the engine may refuse.
        final TestGesture other = await lift(tester, 0, rowHeight * 0.75);
        expect(carried, findsNothing);
        answer.complete();
        await settle(tester);
        await letGo(tester, other);
        expect(shown(), <String>['B', 'C', 'A']);

        await reorderBy(tester, 0, 1);
        await settle(tester);
        expect(shown(), <String>['C', 'B', 'A']);
        expect(namesOf(fake), <String>['C', 'B', 'A']);
        expect(fake.commands, <String>[
          EngineCommandIds.layerArrange,
          EngineCommandIds.layerArrange,
        ]);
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
      await elsewhere(tester, () => dropRow(fake, at: fake.layers.length - 1));
      // Which the two rows are while the reorder waits: the one that goes is gone, and the
      // order shown is the one the last read gave, the engine's answer not having come.
      expectRows(tester, <String>['A', 'B']);
      answer.complete();
      await settle(tester);
      // And after: the reorder took its place among the two that stand, and the layers the
      // fake holds are the rows the pane shows, neither more nor other ones.
      expectRows(tester, <String>['B', 'A']);
      expect(namesOf(fake), <String>['B', 'A']);
    });

    testWidgets('is carried over its own pane alone', (
      WidgetTester tester,
    ) async {
      // The pane is part of the screen, so that there is a place beside it on each side.
      const Rect area = Rect.fromLTRB(40, 200, 350, 600);
      await show(
        tester,
        around: (Widget pane) => ColoredBox(
          color: const Color(0xFF00FF00),
          child: Stack(
            children: <Widget>[Positioned.fromRect(rect: area, child: pane)],
          ),
        ),
      );
      await zoomIn(tester);

      /// Where the picture of the screen differs from [other], as what is seen of it.
      Future<ByteData> picture() async => (await tester.runAsync(() async {
        final ui.Image image = await tester
            .renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey<String>('the screen')),
            )
            .toImage();
        final ByteData? bytes = await image.toByteData();
        image.dispose();
        return bytes;
      }))!;
      final ByteData before = await picture();
      final TestGesture finger = await lift(tester, 1, 0);
      expect(carried, findsOneWidget);

      for (final Offset to in <Offset>[
        Offset(195, area.top - 60),
        Offset(195, area.bottom + 60),
      ]) {
        await finger.moveTo(to);
        await tester.pump(const Duration(milliseconds: 400));
        final Rect row = tester.getRect(carried);
        expect(area.contains(row.topLeft), isFalse, reason: '$to');
        expect(row.width, greaterThan(area.width), reason: 'as wide as a zoom');
        final ByteData now = await picture();
        bool changed(int x, int y) =>
            now.getUint32((y * 390 + x) * 4) !=
            before.getUint32((y * 390 + x) * 4);
        bool inside = false;
        for (int y = 0; y < 844; y++) {
          for (int x = 0; x < 390; x++) {
            if (!changed(x, y)) continue;
            expect(
              area.contains(Offset(x.toDouble(), y.toDouble())),
              isTrue,
              reason: 'painted at $x, $y with the finger at $to',
            );
            inside = true;
          }
        }
        expect(inside, isTrue, reason: 'the rows make room for it');
      }
      await finger.up();
      await tester.pumpAndSettle();
      await settle(tester);
    });
  });

  group('a screen reader', () {
    testWidgets('does each of the operations, with what names its layer and '
        'its place', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await show(tester);
      expect(
        nodesOf(tester).keys,
        containsAll(<String>['Playhead', 'A', 'Reorder A', 'B', 'Reorder B']),
      );
      final SemanticsNode playhead = nodesOf(tester)['Playhead']!;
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
      expect(nodesOf(tester)['Playhead']!.value, '2.00 seconds');

      const SemanticsAction custom = SemanticsAction.customAction;
      act(nodesOf(tester)['A']!, custom, 'Trim the start to the playhead');
      await settle(tester);
      expect(span(4), <double>[2, 10]);
      act(nodesOf(tester)['B']!, custom, 'Trim the end to the playhead');
      await settle(tester);
      expect(span(28), <double>[0, 2]);
      await elsewhere(
        tester,
        () => fake.replace(FakeLayer(52, 'C', inPoint: 1, outPoint: 11)),
      );
      act(nodesOf(tester)['C']!, custom, 'Move to the playhead');
      await settle(tester);
      expect(span(52), <double>[2, 12]);

      act(nodesOf(tester)['C']!, SemanticsAction.tap);
      await settle(tester);
      expect(fake.selected, <int>[52]);
      expect(
        nodesOf(tester)['C'],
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
      final SemanticsNode split = nodesOf(tester)['Split']!;
      expect(
        split.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
        reason: 'a press a screen reader can make',
      );
      act(split, SemanticsAction.tap);
      await settle(tester);
      expect(namesOf(fake), <String>['A', 'B', 'C', 'C']);

      act(nodesOf(tester)['Reorder A']!, custom, 'Move down');
      await settle(tester);
      expect(namesOf(fake), <String>['B', 'A', 'C', 'C']);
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
        nodesOf(tester)['A']!,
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
        await zoomInToTheMost(tester, () => settle(tester));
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
            over: FakeComposition(<FakeLayer>[
              FakeLayer(4, 'A', outPoint: seconds),
              FakeLayer(28, 'B', outPoint: seconds),
            ])..duration = seconds,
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
        () => fake.replace(FakeLayer(4, 'A', inPoint: 5, outPoint: 5 + 1 / 30)),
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
      await zoomInToTheMost(tester, () => settle(tester));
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
          ..time = 3599.5,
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
