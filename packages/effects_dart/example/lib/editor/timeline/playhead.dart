import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import 'time_scale.dart';

/// Where a composition's playhead is, in seconds: where it was put, while the engine has not
/// answered that yet, and where the engine has it otherwise.
final class Playhead extends ValueNotifier<double> {
  /// The playhead of [composition], the active one of [_document].
  Playhead(this._document, this.composition) : super(0) {
    _document.playhead.addListener(_show);
    _show();
  }

  final EffectsDocument _document;

  /// The composition's id.
  final int composition;

  /// The last gesture there was, which shows a value for as long as the engine has not answered it.
  DocumentGesture<double>? _last;

  void _show() => value =
      _last?.pending.value ??
      _document.playhead.value?.secondsOf(composition) ??
      0;

  /// Begins a gesture that puts the playhead at each value it is given, in seconds, and shows it
  /// there meanwhile.
  DocumentGesture<double> begin() {
    _last?.pending.removeListener(_show);
    return _last = DocumentGesture<double>(
      _document,
      send: (double seconds) async {
        await _document.engine.time.set_(time: seconds);
        // The engine has nothing to say of putting the playhead anywhere it is asked.
        return null;
      },
    )..pending.addListener(_show);
  }

  /// Puts the playhead at [seconds], and completes once the document has read where the engine has
  /// it. Throws what the engine refuses it with.
  Future<void> put(double seconds) => (begin()..update(seconds)).end();

  @override
  void dispose() {
    _last?.pending.removeListener(_show);
    _document.playhead.removeListener(_show);
    super.dispose();
  }
}

/// The line that shows where a playhead is, over the rows.
class PlayheadLine extends StatelessWidget {
  /// The line of [playhead], laid out as [scale] says, [offset] pixels from the left of what it is
  /// drawn over.
  const PlayheadLine({
    super.key,
    required this.playhead,
    required this.scale,
    required this.offset,
  });

  /// The playhead.
  final Playhead playhead;

  /// How time is laid out.
  final TimeScale scale;

  /// Where time zero is, from the left.
  final double offset;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: playhead,
    builder: (BuildContext context, double seconds, _) {
      final Color color = Theme.of(context).colorScheme.error;
      return Positioned(
        left: offset + scale.xOf(seconds) - 6,
        top: 0,
        bottom: 0,
        width: 12,
        child: IgnorePointer(
          child: Column(
            children: <Widget>[
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              Expanded(child: Container(width: 2, color: color)),
            ],
          ),
        ),
      );
    },
  );
}
