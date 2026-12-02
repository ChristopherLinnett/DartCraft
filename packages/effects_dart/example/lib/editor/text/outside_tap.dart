// What a tap outside a field of this part is: the one press elsewhere that leaves the field.

import 'package:flutter/gestures.dart';

/// Tells, by [onTap], of a tap that fell outside a field while it held the focus: one pointer's
/// press of the primary button that never went farther from where it fell than a tap may travel,
/// with no other pointer coming down while it was down, and the field keeping its focus throughout.
///
/// Flutter tells a field of each press outside it as it falls and as it rises, whatever its button,
/// however far it went and whichever pointer it was, and of none the system takes away
/// (`TapRegion`'s `onTapOutside` and `onTapUpOutside`); a tap recognizer given the pointer would lose
/// it to whatever button lies under the finger. So the presses are followed here, through the
/// pointer router's global route, from the first that falls outside until every pointer that came
/// down meanwhile has ended.
final class OutsideTap {
  /// What tells [onTap] of a tap outside the field.
  OutsideTap(this.onTap);

  /// What a tap outside the field does.
  final void Function() onTap;

  /// The pointers down since the first press outside fell, each until it ends; empty while nothing
  /// is followed.
  final Set<int> _down = <int>{};

  /// The press that may still be a tap: its pointer, where it fell, and how far a tap may travel.
  ({int pointer, Offset at, double slop})? _maybe;

  /// Weighs [event], a press that fell outside the field while it held the focus, travelling no
  /// farther than [settings] let a tap travel. One that falls while others are followed is no tap of
  /// one pointer, and is followed with them.
  void fell(PointerDownEvent event, DeviceGestureSettings? settings) {
    if (_down.isNotEmpty) return;
    _down.add(event.pointer);
    _maybe = event.buttons == kPrimaryButton
        ? (
            pointer: event.pointer,
            at: event.position,
            slop: computeHitSlop(event.kind, settings),
          )
        : null;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_follow);
  }

  /// The field lost its focus: what is followed was weighed against a field that has been left, and
  /// no tap of it says the field is left again.
  void focusLost() => _maybe = null;

  /// Stops following, as the field goes away.
  void dispose() {
    if (_down.isNotEmpty) _stop();
  }

  void _follow(PointerEvent event) {
    switch (event) {
      case PointerDownEvent(:final int pointer):
        if (_down.add(pointer)) _maybe = null;
      case PointerMoveEvent(:final int pointer, :final Offset position):
        if (_maybe case (pointer: final int maybe, :final at, :final slop)
            when maybe == pointer && (position - at).distance > slop) {
          _maybe = null;
        }
      case PointerUpEvent(:final int pointer) ||
          PointerCancelEvent(:final int pointer):
        if (!_down.remove(pointer) || _down.isNotEmpty) return;
        // The last pointer has ended: a press that may still be a tap is the only one there was.
        final bool tapped = event is PointerUpEvent && _maybe != null;
        _stop();
        if (tapped) onTap();
    }
  }

  void _stop() {
    _down.clear();
    _maybe = null;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_follow);
  }
}
