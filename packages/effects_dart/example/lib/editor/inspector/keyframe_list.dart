import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import 'property_calls.dart';
import 'value_words.dart';

/// How many logical pixels of a sideways drag are one second of a keyframe's time.
const double pixelsPerSecond = 60;

/// How far a step of a screen reader moves a keyframe, in seconds.
const double keyframeStep = 0.1;

/// The keyframes of a property: each shows its time and its value, is dragged sideways to move it,
/// and has a button that removes it.
class KeyframeList extends StatelessWidget {
  /// The [keys] of the property that [calls] changes.
  const KeyframeList({super.key, required this.keys, required this.calls});

  /// The property's keyframes, in the engine's order.
  final List<PropertyKeyframe> keys;

  /// What moves and removes them.
  final PropertyCalls calls;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 6,
    children: <Widget>[
      for (int at = 0; at < keys.length; at++)
        KeyframeChip(key: ValueKey<int>(at), keyframe: keys[at], calls: calls),
    ],
  );
}

/// One keyframe, as a chip a person drags and removes.
class KeyframeChip extends StatefulWidget {
  /// The chip of [keyframe], which [calls] moves and removes.
  const KeyframeChip({super.key, required this.keyframe, required this.calls});

  /// The keyframe.
  final PropertyKeyframe keyframe;

  /// What moves and removes it.
  final PropertyCalls calls;

  @override
  State<KeyframeChip> createState() => _KeyframeChipState();
}

class _KeyframeChipState extends State<KeyframeChip> {
  PropertyDrag<double>? _drag;

  /// The time the drag has brought the keyframe to, which the engine keeps to a frame and between
  /// its neighbours, and may be before the composition starts or after its end.
  double _dragged = 0;

  @override
  void dispose() {
    _drag?.drop();
    super.dispose();
  }

  void _end() => unawaited(_drag?.end());

  // A touch that is taken away ends the recognizer's drag as one that was lifted does, so it is
  // told of here, which is before that.
  void _cancel(PointerCancelEvent _) => unawaited(_drag?.cancel());

  @override
  Widget build(BuildContext context) {
    final PropertyKeyframe keyframe = widget.keyframe;
    final double at = keyframe.compTime;
    // The drag's own time is shown until the property's slice has caught up with it.
    final double time = _drag?.value ?? at;
    String words(double time) => '${shortNumber(time)} s';
    return Listener(
      onPointerCancel: _cancel,
      child: GestureDetector(
        excludeFromSemantics: true,
        onHorizontalDragStart: (_) {
          _dragged = at;
          _drag = widget.calls.beginKeyframeMove(at);
        },
        onHorizontalDragUpdate: (DragUpdateDetails drag) {
          _dragged += drag.delta.dx / pixelsPerSecond;
          _drag?.update(_dragged);
        },
        onHorizontalDragEnd: (_) => _end(),
        child: InputChip(
          label: Semantics(
            label: 'Keyframe, ${valueWords(keyframe.value)}',
            value: words(time),
            increasedValue: words(time + keyframeStep),
            decreasedValue: words(time - keyframeStep),
            onIncrease: () =>
                unawaited(widget.calls.moveKeyframe(at, at + keyframeStep)),
            onDecrease: () =>
                unawaited(widget.calls.moveKeyframe(at, at - keyframeStep)),
            excludeSemantics: true,
            child: Text('${words(time)}: ${valueWords(keyframe.value)}'),
          ),
          onDeleted: () => unawaited(widget.calls.removeKeyframe(at)),
          deleteButtonTooltipMessage: 'Remove keyframe',
        ),
      ),
    );
  }
}
