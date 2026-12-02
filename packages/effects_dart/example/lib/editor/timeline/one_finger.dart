import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../common/edit_turn.dart';
import 'finger_drag.dart';
import 'timeline_scope.dart';

/// A place that the project is changed from by a finger: by a tap, or by a drag along time.
///
/// A finger that comes down on it takes the project's turn, and it alone drags and taps here until
/// it has gone: one that comes down while an edit has the turn begins nothing, then or later.
class OneFinger extends StatefulWidget {
  /// The place of [scope]'s timeline that [child] fills.
  const OneFinger({
    super.key,
    required this.scope,
    required this.onTap,
    required this.onDrag,
    required this.child,
  });

  /// What the place shares with the timeline it is in.
  final TimelineScope scope;

  /// Called for a tap with where it was, once its finger has given the turn back.
  final void Function(Offset at) onTap;

  /// Begins what a finger drags from here, or answers `null` when there is nothing to drag.
  final FingerDrag? Function() onDrag;

  /// What shows here.
  final Widget child;

  @override
  State<OneFinger> createState() => _OneFingerState();
}

/// The finger that has the turn: which pointer it is, how far it has gone since it came down and
/// where it is, and what it drags, once it does.
final class _Finger {
  _Finger(this.pointer, this.hold, this.at);

  final int pointer;
  final EditHold hold;
  Offset moved = Offset.zero;
  Offset at;
  FingerDrag? drag;
}

class _OneFingerState extends State<OneFinger> {
  _Finger? _finger;

  @override
  void dispose() {
    _end((FingerDrag drag) => drag.drop());
    super.dispose();
  }

  bool _follows(int pointer) => _finger?.pointer == pointer;

  /// Whether another finger is down on the timeline than [pointer], to change something.
  bool _isBeside(int pointer) =>
      widget.scope.isFingerDown && !_follows(pointer);

  void _down(PointerDownEvent down) {
    if (widget.scope.edits.take() case final EditHold hold) {
      _finger = _Finger(down.pointer, hold, down.localPosition);
      widget.scope.isFingerDown = true;
    }
  }

  void _moved(PointerMoveEvent move) {
    if (!_follows(move.pointer)) return;
    _finger!
      ..moved += move.localDelta
      ..at = move.localPosition
      ..drag?.move(move.localDelta, move.localPosition);
  }

  /// Begins the drag, of a finger that has gone far enough for one. What it went until then is of
  /// the drag: what it drags is under it, where it took it.
  void _begin() {
    final _Finger? finger = _finger;
    if (finger == null) return;
    finger.drag = widget.onDrag()?..move(finger.moved, finger.at);
  }

  void _gone(PointerEvent gone, Future<void> Function(FingerDrag drag) how) {
    if (_follows(gone.pointer)) _end(how);
  }

  /// Ends what the finger does by [how], and gives the turn back once that has settled.
  void _end(Future<void> Function(FingerDrag drag) how) {
    final _Finger? finger = _finger;
    if (finger == null) return;
    _finger = null;
    widget.scope.isFingerDown = false;
    if (finger.drag case final FingerDrag drag) {
      unawaited(how(drag).whenComplete(finger.hold.giveBack));
    } else {
      finger.hold.giveBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    final DeviceGestureSettings? settings = MediaQuery.maybeGestureSettingsOf(
      context,
    );
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      // A drag told to a screen reader as a scroll would name no place, and a tap is told by what
      // shows here.
      excludeFromSemantics: true,
      gestures: <Type, GestureRecognizerFactory>{
        _Tap: GestureRecognizerFactoryWithHandlers<_Tap>(
          () => _Tap(_follows),
          (_Tap tap) => tap
            ..gestureSettings = settings
            ..onTapUp = (TapUpDetails up) => widget.onTap(up.localPosition),
        ),
        _Drag: GestureRecognizerFactoryWithHandlers<_Drag>(
          () => _Drag(_follows),
          (_Drag drag) => drag
            ..gestureSettings = settings
            ..onStart = (_) => _begin(),
        ),
        _Beside: GestureRecognizerFactoryWithHandlers<_Beside>(
          () => _Beside(_isBeside),
          (_) {},
        ),
      },
      // A recognizer says when a drag begins, and no more: what it tells of the movement says
      // nothing of which finger moved. The raw events do, and they are heard here before the
      // recognizers are told of them, so a finger has the turn by the time it is asked for.
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _down,
        onPointerMove: _moved,
        onPointerUp: (PointerUpEvent up) =>
            _gone(up, (FingerDrag drag) => drag.lift()),
        onPointerCancel: (PointerCancelEvent cancel) =>
            _gone(cancel, (FingerDrag drag) => drag.takeAway()),
        child: widget.child,
      ),
    );
  }
}

/// A recognizer of the fingers it takes, and of no other. A trackpad's pan is no finger's: the rows
/// are scrolled by it.
mixin _OfFingers on GestureRecognizer {
  /// Whether [pointer] is a finger this recognizer takes.
  bool Function(int pointer) get takes;

  @override
  void addPointer(PointerDownEvent event) {
    if (takes(event.pointer)) super.addPointer(event);
  }

  @override
  void addPointerPanZoom(PointerPanZoomStartEvent event) {}
}

final class _Tap extends TapGestureRecognizer with _OfFingers {
  _Tap(this.takes);

  @override
  final bool Function(int pointer) takes;
}

final class _Drag extends HorizontalDragGestureRecognizer with _OfFingers {
  _Drag(this.takes);

  @override
  final bool Function(int pointer) takes;
}

/// What keeps a finger that comes down beside the one that has the turn from scrolling the rows: a
/// scroll takes every finger that is on it, the first one too while that has not begun its drag.
final class _Beside extends EagerGestureRecognizer with _OfFingers {
  _Beside(this.takes);

  @override
  final bool Function(int pointer) takes;
}
