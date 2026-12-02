import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/widgets.dart';

/// What a finger drags: [gesture], which the finger's movement gives its values and the finger's
/// end ends. Each of the ways it ends completes once nothing of it is left to be answered or read.
abstract base class FingerDrag {
  /// A drag of [gesture] over [document], which changes what [_of] holds. What the engine refuses it
  /// with is told to [report] as it comes, which may be long before the finger is lifted.
  FingerDrag(
    this._of, {
    required this.document,
    required this.gesture,
    required this.report,
  }) {
    _of.addListener(_endWithIt);
    gesture.error.addListener(() {
      if (gesture.error.value case final CraftException failure) {
        report(failure.message);
      }
    });
  }

  /// The document that is changed.
  final EffectsDocument document;

  /// The gesture that sends what the finger moves.
  final DocumentGesture<double> gesture;

  /// Told a line to show the person.
  final void Function(String line) report;

  final DocumentSlice<Object> _of;
  Future<void>? _dropped;

  /// Whether what the finger came down on, or what it changed, has gone.
  @protected
  bool get wasDropped => _dropped != null;

  /// The finger has moved [by] that much, and is [at] that place of what it came down on.
  void move(Offset by, Offset at);

  /// The finger was lifted: the last value is sent.
  Future<void> lift() => ended(gesture.end);

  /// The system took the finger away.
  Future<void> takeAway();

  /// What the finger came down on went away: nothing more is sent, and what the engine took stays.
  /// It completes once the engine has answered what the drag sent, and the document has read what
  /// came of it.
  Future<void> drop() => _dropped ??= _drop();

  Future<void> _drop() async {
    _of.removeListener(_endWithIt);
    final bool wasOpen = !gesture.hasEnded;
    gesture.dispose();
    // A call of the drag may still be out, and what it changes can come after whatever is asked
    // next. A read asked now is no sign of its answer, since the native side answers calls on many
    // threads, so the drag's own calls are waited for.
    await gesture.callsAnswered;
    if (wasOpen) await document.refresh();
  }

  /// What the drag changes may have gone with its finger down, or with its last value not sent yet.
  /// It ends at once, and not with the next frame: the engine gives an id out again after an
  /// undo, in a new project and in an opened one, and one more call could change what such an
  /// id names.
  void _endWithIt() {
    if (_of.isClosed) drop();
  }

  /// Ends the drag by [how], unless it was dropped.
  @protected
  Future<void> ended(Future<void> Function() how) async {
    try {
      await how();
    } on CraftException {
      // The gesture's `error` has told it.
    }
    _of.removeListener(_endWithIt);
    await _dropped;
  }
}
