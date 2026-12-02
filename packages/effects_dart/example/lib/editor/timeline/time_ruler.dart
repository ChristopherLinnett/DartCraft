import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'bar_places.dart';
import 'finger_drag.dart';
import 'one_finger.dart';
import 'time_scale.dart';
import 'timeline_scope.dart';

/// How tall the ruler is: a finger's height, since it is where the playhead is put.
const double rulerHeight = fingerSize;

/// The marks of time over the rows. A tap on it, and a drag along it, put the composition's
/// playhead there.
class TimeRuler extends StatelessWidget {
  /// The ruler of [scope]'s composition, which is [duration] seconds long and laid out as [scale]
  /// says.
  const TimeRuler({
    super.key,
    required this.scope,
    required this.duration,
    required this.scale,
  });

  /// What the ruler shares with the timeline it is in.
  final TimelineScope scope;

  /// How long the composition is, in seconds.
  final double duration;

  /// How time is laid out along the ruler.
  final TimeScale scale;

  // What is shown while a finger is past an end of the composition is its end.
  double _kept(double seconds) => seconds.clamp(0, duration);

  void _put(double seconds) => unawaited(
    scope.inTurn(scope.settings, () => scope.playhead.put(_kept(seconds))),
  );

  @override
  Widget build(BuildContext context) {
    final double gap = scale.markGap();
    void step(double by) => _put(scope.playhead.value + by);
    return ValueListenableBuilder<double>(
      valueListenable: scope.playhead,
      builder: (BuildContext context, double seconds, Widget? marks) =>
          Semantics(
            container: true,
            slider: true,
            label: 'Playhead',
            value: _spoken(seconds),
            increasedValue: _spoken(_kept(seconds + gap)),
            decreasedValue: _spoken(_kept(seconds - gap)),
            onIncrease: () => step(gap),
            onDecrease: () => step(-gap),
            child: marks,
          ),
      child: OneFinger(
        scope: scope,
        onTap: (Offset at) => _put(scale.secondsAt(at.dx)),
        onDrag: () => scope.settings.isClosed
            ? null
            : _PlayheadDrag(
                scope,
                (Offset at) => _kept(scale.secondsAt(at.dx)),
              ),
        // The line of the playhead moves over the marks on every frame of a drag, which a boundary
        // keeps from drawing them again.
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size(scale.xOf(duration), rulerHeight),
            painter: _MarksPainter(
              scale,
              duration,
              scope.across,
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

/// A finger's drag along the ruler, which puts the playhead where the finger is.
final class _PlayheadDrag extends FingerDrag {
  _PlayheadDrag(TimelineScope scope, this._timeAt)
    : super(
        scope.settings,
        document: scope.document,
        gesture: scope.playhead.begin(),
        report: scope.report,
      );

  final double Function(Offset at) _timeAt;

  @override
  void move(Offset by, Offset at) => gesture.update(_timeAt(at));

  // Where the playhead is, is no step of the history to take back: it stays where it was put.
  @override
  Future<void> takeAway() => lift();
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
