// The bar under the picture: the playhead a finger can drag over the composition's time, told in
// seconds at its ends. The bar only measures where the finger is and paints where the playhead
// stands; what a drag does to the document is the pane's.

import 'package:material_ui/material_ui.dart';

/// The playhead between the moment the picture is of and the composition's whole, with [enabled]
/// saying whether a finger may take it, and [onDragStart], [onDrag] and [onDragEnd] telling the
/// pane what the finger does.
///
/// A drag starts only where [onDragStart] agrees: one that says no, and everything the finger does
/// after it, goes unanswered — the pane's handlers for a drag it never began answer nothing.
class PreviewBar extends StatelessWidget {
  /// The bar showing [position] of [duration] seconds.
  const PreviewBar({
    super.key,
    required this.position,
    required this.duration,
    required this.enabled,
    required this.onDragStart,
    required this.onDrag,
    required this.onDragEnd,
    required this.onDragCancel,
  });

  /// Where the playhead stands, in seconds.
  final double position;

  /// The composition's whole, in seconds: zero while none is read.
  final double duration;

  /// Whether a finger may take the playhead now.
  final bool enabled;

  /// Asks the pane to begin a drag, and whether it may: a drag that is not begun is never moved
  /// nor ended.
  final bool Function() onDragStart;

  /// Tells the pane the seconds the finger is over, as the drag moves.
  final void Function(double seconds) onDrag;

  /// Tells the pane the drag is over.
  final Future<void> Function() onDragEnd;

  /// Tells the pane the drag was taken away: its playhead goes back where it was.
  final VoidCallback onDragCancel;

  /// The playhead stands this far in from either end of the bar, so its whole holds inside.
  static const double _edge = 8;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Row(
      children: <Widget>[
        Expanded(
          child: IgnorePointer(
            ignoring: !enabled,
            child: Semantics(
              label: 'Playhead',
              value: seconds(position),
              container: true,
              child: SizedBox(
                key: const Key('preview-scrub'),
                height: 32,
                child: LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints bar) =>
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragStart: (DragStartDetails start) {
                          if (onDragStart()) {
                            _tell(start.localPosition.dx, bar.maxWidth);
                          }
                        },
                        onHorizontalDragUpdate: (DragUpdateDetails move) =>
                            _tell(move.localPosition.dx, bar.maxWidth),
                        onHorizontalDragEnd: (_) => onDragEnd(),
                        onHorizontalDragCancel: onDragCancel,
                        child: CustomPaint(
                          painter: _HeadPainter(
                            track: scheme.outlineVariant,
                            played: scheme.primary,
                            head: scheme.primary,
                            seconds: duration == 0
                                ? 0
                                : (position / duration).clamp(0.0, 1.0),
                          ),
                        ),
                      ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          key: const Key('preview-time'),
          '${seconds(position)} / ${seconds(duration)}',
        ),
      ],
    );
  }

  /// [value] told as the bar tells seconds.
  static String seconds(double value) => '${value.toStringAsFixed(2)} s';

  /// The seconds of a finger at [x] over a bar [width] wide.
  void _tell(double x, double width) {
    final double track = width - 2 * _edge;
    final double part = track <= 0 ? 0 : ((x - _edge) / track).clamp(0.0, 1.0);
    onDrag(part * duration);
  }
}

/// The bar's own drawing: the time it holds as a line, the part of it the playhead has passed as
/// another colour, and the playhead itself as a circle.
final class _HeadPainter extends CustomPainter {
  _HeadPainter({
    required this.track,
    required this.played,
    required this.head,
    required this.seconds,
  });

  final Color track;
  final Color played;
  final Color head;

  /// How far along the whole of the composition the playhead stands, from 0 to 1.
  final double seconds;

  @override
  void paint(Canvas canvas, Size size) {
    final double x =
        PreviewBar._edge + (size.width - 2 * PreviewBar._edge) * seconds;
    final double middle = size.height / 2;
    final Paint line = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawLine(
      Offset(PreviewBar._edge, middle),
      Offset(size.width - PreviewBar._edge, middle),
      line,
    );
    line.color = played;
    canvas.drawLine(Offset(PreviewBar._edge, middle), Offset(x, middle), line);
    canvas.drawCircle(Offset(x, middle), 6, Paint()..color = head);
  }

  @override
  bool shouldRepaint(_HeadPainter before) =>
      before.seconds != seconds ||
      before.track != track ||
      before.played != played ||
      before.head != head;
}
