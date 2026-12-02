// What a tap outside a field of this part is: the one press elsewhere that leaves the field.

import 'package:flutter/gestures.dart';

/// Tells, by [onTap], of a tap that fell outside a field while it held the focus: one pointer's
/// press of the primary button alone that never went farther from where it fell than a tap may
/// travel, with no other pointer coming down while it was down, and the field keeping its focus
/// throughout.
///
/// Flutter tells a field of each press outside it as it falls, whatever its button, however far it
/// may yet go and whichever pointer it was (`TapRegion`'s `onTapOutside`); a tap recognizer given
/// the pointer would lose it to whatever button lies under the finger. So every pointer is followed
/// here, through the pointer router's global route, and the press being weighed only counts once the
/// router has seen that pointer's own down, which is routed just after the field is told of it. For
/// a press that only the telling knows of, the router keeps no account of it at all: a screen reader
/// activating a control outside the field is told to the field as a down, and no up or cancel will
/// ever answer that pointer; counted as it falls, it would leave the field always waiting for a last
/// finger that never lifts. What the router never saw come down is dropped, and the next real press
/// is weighed by itself.
final class OutsideTap {
  /// Starts following pointers for a field; [dispose] stops it, as the field goes away.
  OutsideTap(this.onTap) {
    GestureBinding.instance.pointerRouter.addGlobalRoute(_follow);
  }

  /// What tells [onTap] of a tap outside the field.
  final void Function() onTap;

  /// The pointers the router has seen come down and not yet ended; empty while nothing is followed.
  final Set<int> _down = <int>{};

  /// The press that may still be a tap: its pointer, where it fell, and how far a tap may travel.
  /// It is one for real, and its pointer among [_down], only once the router has seen that pointer's
  /// own down come down where it was told of; a telling the router never repeated waits in here
  /// until another down replaces or ends it.
  ({int pointer, Offset at, double slop})? _maybe;

  /// Weighs [event], a press that fell outside the field while it held the focus, travelling no
  /// farther than [settings] let a tap travel. One that falls while another pointer is down is no
  /// tap of one pointer, and it spoils the press being followed all the same.
  void fell(PointerDownEvent event, DeviceGestureSettings? settings) {
    if (_down.isNotEmpty) return;
    _maybe = event.buttons == kPrimaryButton
        ? (
            pointer: event.pointer,
            at: event.position,
            slop: computeHitSlop(event.kind, settings),
          )
        : null;
  }

  /// The field lost its focus: what is followed was weighed against a field that has been left, and
  /// no tap of it says the field is left again.
  void focusLost() => _maybe = null;

  /// Stops following, as the field goes away.
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_follow);
  }

  void _follow(PointerEvent event) {
    switch (event) {
      case PointerDownEvent(:final int pointer, :final Offset position):
        if (_maybe case (pointer: final int maybe, at: final Offset at, slop: _)
            when maybe == pointer && at == position && _down.isEmpty) {
          // The router's own sight of the told press: it came down for real, and is followed.
          _down.add(pointer);
        } else {
          // Another pointer than the press being weighed, or one that fell while it runs: no tap
          // of one pointer, and it ends what may still have been one.
          _maybe = null;
          _down.add(pointer);
        }
      case PointerMoveEvent(
        :final int pointer,
        :final Offset position,
        :final int buttons,
      ):
        // A move that says a second button is held says the press fell with that button under the
        // finger too, which no tap of one pointer does; a tap recognizer drops its pointer for it.
        if (_maybe case (pointer: final int maybe, :final at, :final slop)
            when maybe == pointer &&
                (buttons != kPrimaryButton ||
                    (position - at).distance > slop)) {
          _maybe = null;
        }
      case PointerUpEvent(:final int pointer) ||
          PointerCancelEvent(:final int pointer):
        if (!_down.remove(pointer) || _down.isNotEmpty) return;
        // The last pointer has ended: a press that may still be a tap is the only one there was.
        final bool tapped = event is PointerUpEvent && _maybe != null;
        _maybe = null;
        if (tapped) onTap();
    }
  }
}
