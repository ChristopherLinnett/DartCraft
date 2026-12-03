// What a person does on the timeline, as the widget test of it over a stand-in engine and the
// integration test of it over a real one both do it: with a finger, on what the screen shows.

import 'package:effects_dart_example/editor/timeline/layer_row.dart';
import 'package:effects_dart_example/editor/timeline/time_ruler.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';
import 'package:material_ui/material_ui.dart';

/// The box of the bar of the [row]th row from the top.
Rect barAt(WidgetController screen, int row) => screen.getRect(
  find
      .descendant(
        of: find.byType(LayerRow).at(row),
        matching: find.byType(DecoratedBox),
      )
      .first,
);

/// The box of the bar of the layer called [name].
Rect barOf(WidgetController screen, String name) => screen.getRect(
  find.ancestor(of: find.text(name), matching: find.byType(DecoratedBox)).first,
);

/// How many pixels a second of the composition is, as the ruler lays it out.
double pixelsPerSecond(WidgetController screen) =>
    screen.widget<TimeRuler>(find.byType(TimeRuler)).scale.pixelsPerSecond;

/// Where [seconds] is on the ruler.
Offset rulerAt(WidgetController screen, double seconds) =>
    screen.getTopLeft(find.byType(TimeRuler)) +
    Offset(pixelsPerSecond(screen) * seconds, rulerHeight / 2);

/// The handle of the [row]th row from the top, which a reorder is begun on.
Finder handleOf(int row) => find.byIcon(Icons.drag_handle).at(row);

/// Puts a finger down at [from] and moves it by [by], and leaves it there for the caller to lift,
/// after the screen has drawn what the move shows.
Future<TestGesture> holdFinger(
  WidgetController screen,
  Offset from,
  Offset by,
) async {
  final TestGesture finger = await screen.startGesture(from);
  await finger.moveBy(by);
  await pumpFrame(screen, 'the frame that shows the finger moved by $by');
  return finger;
}

/// Taps the bar of the layer called [name], in its middle.
Future<void> tapBar(WidgetController screen, String name) =>
    screen.tapAt(barOf(screen, name).center);

/// Presses the handle of the [row]th row from the top until the row lifts, and carries it [rows]
/// rows down (up for a negative number), and lets go.
Future<void> reorderBy(WidgetController screen, int row, int rows) async {
  final TestGesture finger = await screen.startGesture(
    screen.getCenter(handleOf(row)),
  );
  await pumpFrame(
    screen,
    'the frame after the press that lifts row $row',
    after: kLongPressTimeout + const Duration(milliseconds: 100),
  );
  const int steps = 6;
  for (int step = 0; step < steps; step++) {
    await finger.moveBy(Offset(0, rows * rowHeight / steps));
    await pumpFrame(
      screen,
      'the frame of step $step of carrying row $row',
      after: const Duration(milliseconds: 50),
    );
  }
  await finger.up();
  await settleFrames(screen, 'the rest after row $row was let go');
}

/// Presses Zoom in once, and lets what that changes settle by [settled].
Future<void> pressZoomIn(
  WidgetController screen,
  Future<void> Function() settled,
) async {
  await screen.tap(find.byTooltip('Zoom in'));
  await answered(settled(), 'what pressing Zoom in changes, at rest');
}

/// Presses Zoom in until it is shown disabled, none at all where it is from the start. A zoom has a
/// most, which an hour reaches in fewer than twenty presses: one still enabled after twenty fails
/// by name, where a loop with no bound would run until the test timed out.
Future<void> zoomInToTheMost(
  WidgetController screen,
  Future<void> Function() settled,
) async {
  VoidCallback? more() => screen
      .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.zoom_in))
      .onPressed;
  for (int presses = 0; more() != null; presses++) {
    expect(
      presses,
      lessThan(20),
      reason: 'Zoom in is still enabled after $presses presses',
    );
    await pressZoomIn(screen, settled);
  }
}
