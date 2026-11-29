import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import 'time_scale.dart';

/// Where a composition's playhead is, in seconds: where a finger has put it, while the engine has
/// not answered that yet, and where the engine has it otherwise.
final class Playhead extends ValueNotifier<double> {
  /// The playhead of [composition], the active one of [_document], whose moves the engine refuses
  /// are told to [_onFailure].
  Playhead(this._document, this.composition, this._onFailure) : super(0) {
    _document.playhead.addListener(_show);
    _show();
  }

  final EffectsDocument _document;
  final void Function(CraftException failure) _onFailure;

  /// The composition's id.
  final int composition;

  /// The gesture of the finger that is down, and the last one there was, which shows a value for
  /// as long as the engine has not answered it.
  DocumentGesture<double>? _down, _last;

  void _show() => value =
      _last?.pending.value ??
      _document.playhead.value?.secondsOf(composition) ??
      0;

  DocumentGesture<double> _begin() {
    _last?.pending.removeListener(_show);
    return _last = DocumentGesture<double>(
      _document,
      send: (double seconds) => _document.engine.time.set_(time: seconds),
    )..pending.addListener(_show);
  }

  /// Puts the playhead at [seconds], as a finger that is down does on each event.
  void put(double seconds) => (_down ??= _begin()).update(seconds);

  /// Ends what the finger does: the playhead is where it was last put.
  Future<void> letGo() async {
    final DocumentGesture<double>? gesture = _down;
    _down = null;
    try {
      await gesture?.end();
    } on CraftException catch (failure) {
      _onFailure(failure);
    }
  }

  @override
  void dispose() {
    _down?.dispose();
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
