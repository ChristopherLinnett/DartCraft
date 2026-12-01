import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
import 'property_calls.dart';

/// What one finger drags sideways: it has the project's turn to be changed ([EditTurn]) from where it
/// comes down, and a finger that does not get it drags nothing, then or later.
class FingerDrag extends StatefulWidget {
  /// [child], with the drag that [begin] begins and [moved] moves.
  const FingerDrag({
    super.key,
    required this.edits,
    required this.begin,
    required this.moved,
    required this.child,
  });

  /// The turn the finger takes.
  final EditTurn edits;

  /// Begins the drag, which has the turn from then on, or answers `null` when there is none to make
  /// now.
  final PropertyDrag<Object>? Function(EditHold hold) begin;

  /// How far the finger has moved since it was last told, in logical pixels.
  final ValueChanged<double> moved;

  /// What the finger is on.
  final Widget child;

  @override
  State<FingerDrag> createState() => _FingerDragState();
}

class _FingerDragState extends State<FingerDrag> {
  /// The finger that took the turn, until it is lifted or taken away.
  int? _finger;

  /// The turn, until a drag begins and has it.
  EditHold? _hold;

  /// The drag, until the finger no longer makes it.
  PropertyDrag<Object>? _drag;

  void _down(PointerDownEvent event) {
    if (_finger != null) return;
    _hold = widget.edits.take();
    if (_hold != null) _finger = event.pointer;
  }

  void _up(PointerUpEvent event) {
    if (event.pointer != _finger) return;
    _finger = null;
    // A drag ends as the recognizer tells of it, which comes after this.
    _giveBack();
  }

  // A touch that is taken away ends the recognizer's drag as one that was lifted does, so it is told
  // of here, which is before that.
  void _cancel(PointerCancelEvent event) {
    if (event.pointer != _finger) return;
    _finger = null;
    _giveBack();
    if (_takeDrag() case final PropertyDrag<Object> drag) {
      unawaited(drag.cancel());
    }
  }

  void _giveBack() {
    _hold?.giveBack();
    _hold = null;
  }

  PropertyDrag<Object>? _takeDrag() {
    final PropertyDrag<Object>? drag = _drag;
    _drag = null;
    return drag;
  }

  void _begin(DragStartDetails _) {
    if (_hold case final EditHold hold) {
      _drag = widget.begin(hold);
      if (_drag != null) _hold = null;
    }
  }

  void _move(DragUpdateDetails drag) {
    if (_drag != null) widget.moved(drag.delta.dx);
  }

  void _end(DragEndDetails _) {
    if (_takeDrag() case final PropertyDrag<Object> drag) {
      unawaited(drag.end());
    }
  }

  @override
  void dispose() {
    _giveBack();
    _takeDrag()?.drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    excludeFromSemantics: true,
    gestures: <Type, GestureRecognizerFactory>{
      _OneFinger: GestureRecognizerFactoryWithHandlers<_OneFinger>(
        () => _OneFinger((int pointer) => pointer == _finger),
        (_OneFinger recognizer) => recognizer
          ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
          ..onStart = _begin
          ..onUpdate = _move
          ..onEnd = _end,
      ),
    },
    // Inside the recognizer, so that a finger has taken the turn when the recognizer asks of it.
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _down,
      onPointerUp: _up,
      onPointerCancel: _cancel,
      child: widget.child,
    ),
  );
}

/// A sideways drag of the one finger [_isTheFinger] names: the recognizer it extends would go on by
/// whichever finger came last, or by the mean of two.
final class _OneFinger extends HorizontalDragGestureRecognizer {
  _OneFinger(this._isTheFinger);

  final bool Function(int pointer) _isTheFinger;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      _isTheFinger(event.pointer) && super.isPointerAllowed(event);

  // The recognizer it extends would give up the drag of the finger that is allowed.
  @override
  void handleNonAllowedPointer(PointerDownEvent event) {}
}
