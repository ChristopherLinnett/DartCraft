import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'bar_places.dart';
import 'playhead.dart';
import 'time_scale.dart';

/// How tall the ruler is: a finger's height, since it is where the playhead is put.
const double rulerHeight = fingerSize;

/// The marks of time over the rows. A tap on it, and a drag along it, put the composition's
/// playhead there.
class TimeRuler extends StatelessWidget {
  /// The ruler of a composition [duration] seconds long, laid out as [scale] says and scrolled by
  /// [across], that moves [playhead].
  const TimeRuler({
    super.key,
    required this.playhead,
    required this.duration,
    required this.scale,
    required this.across,
  });

  /// The playhead the ruler moves.
  final Playhead playhead;

  /// How long the composition is, in seconds.
  final double duration;

  /// How time is laid out along the ruler.
  final TimeScale scale;

  /// What the ruler is scrolled by.
  final ScrollController across;

  // What is shown while a finger is past an end of the composition is its end.
  void _put(double seconds) => playhead.put(seconds.clamp(0, duration));

  void _letGo() => unawaited(playhead.letGo());

  void _step(double seconds) {
    _put(playhead.value + seconds);
    _letGo();
  }

  @override
  Widget build(BuildContext context) {
    final double gap = scale.markGap();
    return ValueListenableBuilder<double>(
      valueListenable: playhead,
      builder: (BuildContext context, double seconds, Widget? marks) =>
          Semantics(
            container: true,
            slider: true,
            label: 'Playhead',
            value: _spoken(seconds),
            increasedValue: _spoken(min(seconds + gap, duration)),
            decreasedValue: _spoken(max(seconds - gap, 0)),
            onIncrease: () => _step(gap),
            onDecrease: () => _step(-gap),
            child: marks,
          ),
      // The semantics above are what a screen reader moves the playhead by: a drag told to it as a
      // scroll would name no place.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: (TapUpDetails details) {
          _put(scale.secondsAt(details.localPosition.dx));
          _letGo();
        },
        onHorizontalDragStart: (DragStartDetails details) =>
            _put(scale.secondsAt(details.localPosition.dx)),
        onHorizontalDragUpdate: (DragUpdateDetails details) =>
            _put(scale.secondsAt(details.localPosition.dx)),
        onHorizontalDragEnd: (_) => _letGo(),
        // The line of the playhead moves over the marks on every frame of a drag, which a boundary
        // keeps from drawing them again.
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size(scale.xOf(duration), rulerHeight),
            painter: _MarksPainter(
              scale,
              duration,
              across,
              Theme.of(context).textTheme.labelSmall,
              Theme.of(context).colorScheme.outline,
            ),
          ),
        ),
      ),
    );
  }

  static String _spoken(double seconds) =>
      '${seconds.toStringAsFixed(2)} seconds';
}

class _MarksPainter extends CustomPainter {
  _MarksPainter(this.scale, this.duration, this.across, this.style, this.color)
    : super(repaint: across);

  final TimeScale scale;
  final double duration;
  final ScrollController across;
  final TextStyle? style;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint line = Paint()
      ..color = color
      ..strokeWidth = 1;
    final double gap = scale.markGap();
    // The marks that show, and no others: an hour zoomed in to its frames has a hundred thousand.
    // A label reaches to the right of its mark, so one starts before what is shown of it.
    final ScrollPosition shown = across.position;
    final double apart = scale.xOf(gap);
    final int first = max((shown.pixels / apart).floor() - 2, 0);
    final int last = min(
      ((shown.pixels + shown.viewportDimension) / apart).ceil(),
      // A duration that is a whole number of gaps ends in a mark, rounded or not.
      (duration / gap + 1e-9).floor(),
    );
    for (int mark = first; mark <= last; mark++) {
      final double seconds = mark * gap;
      final double x = scale.xOf(seconds);
      canvas.drawLine(
        Offset(x, size.height - 12),
        Offset(x, size.height),
        line,
      );
      final TextPainter label = TextPainter(
        text: TextSpan(text: TimeScale.markLabel(seconds, gap), style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      label
        ..paint(canvas, Offset(x + 3, size.height - 14 - label.height))
        ..dispose();
    }
  }

  @override
  bool shouldRepaint(_MarksPainter old) =>
      old.scale != scale ||
      old.duration != duration ||
      old.across != across ||
      old.style != style ||
      old.color != color;
}
