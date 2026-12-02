import 'package:flutter/gestures.dart';

import '../common/edit_turn.dart';
import 'timeline_scope.dart';

/// The long press that lifts a row: it takes the project's turn as the row is lifted, and gives it
/// back when the list lets go of the row, which ends the recognizer whichever way it does.
final class RowLift extends DelayedMultiDragGestureRecognizer {
  /// The press of a finger that comes down now on the handle of a row of [_scope], which is there
  /// as long as [_isThere] says.
  RowLift(this._scope, this._isThere) : _order = _scope.order.value;

  final TimelineScope _scope;
  final bool Function() _isThere;

  /// The order the rows stood in as the finger came down.
  final List<int> _order;

  EditHold? _hold;

  @override
  set onStart(GestureMultiDragStartCallback? lift) => super.onStart =
      lift == null ? null : (Offset at) => _lift(() => lift(at));

  Drag? _lift(Drag? Function() lift) {
    // The list lifts by the place the finger came down at, which by now may be another layer's, or
    // none that shows.
    if (!_isThere() || !identical(_order, _scope.order.value)) return null;
    final EditHold? hold = _scope.edits.take();
    if (hold == null) return null;
    _scope.lift = _hold = hold;
    Drag? lifted;
    try {
      return lifted = lift();
    } finally {
      if (lifted == null) hold.giveBack();
    }
  }

  @override
  void dispose() {
    _hold?.giveBack();
    super.dispose();
  }
}
