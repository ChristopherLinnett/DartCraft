import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
import 'finger_drag.dart';
import 'property_calls.dart';
import 'value_words.dart';
import '../common/when_free.dart';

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

/// One keyframe, as a chip a person drags, beside the button that removes it: the button is no part
/// of what is dragged, since the finger that presses it takes no turn until it is lifted.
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

  PropertyDrag<double>? _begin(EditHold hold) {
    _dragged = widget.keyframe.compTime;
    return _drag = widget.calls.beginKeyframeMove(_dragged, hold);
  }

  void _move(double by) {
    _dragged += by / pixelsPerSecond;
    _drag?.update(_dragged);
  }

  @override
  Widget build(BuildContext context) {
    final PropertyCalls calls = widget.calls;
    final PropertyKeyframe keyframe = widget.keyframe;
    final double at = keyframe.compTime;
    // The drag's own time is shown until the property's slice has caught up with it.
    final double time = _drag?.value ?? at;
    String words(double time) => '${shortNumber(time)} s';
    void step(double by) => unawaited(calls.moveKeyframe(at, at + by));
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Flexible(
            child: WhenFree(
              edits: calls.scope.edits,
              read: calls.read,
              builder: (BuildContext context, bool mayPress, Widget? label) =>
                  Semantics(
                    label: 'Keyframe, ${valueWords(keyframe.value)}',
                    value: words(time),
                    increasedValue: words(time + keyframeStep),
                    decreasedValue: words(time - keyframeStep),
                    onIncrease: mayPress ? () => step(keyframeStep) : null,
                    onDecrease: mayPress ? () => step(-keyframeStep) : null,
                    excludeSemantics: true,
                    child: label,
                  ),
              child: FingerDrag(
                edits: calls.scope.edits,
                begin: _begin,
                moved: _move,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: kMinInteractiveDimension,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Align(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(
                        '${words(time)}: ${valueWords(keyframe.value)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          WhenFree(
            edits: calls.scope.edits,
            read: calls.read,
            builder: (BuildContext context, bool mayPress, Widget? _) =>
                IconButton(
                  tooltip: 'Remove keyframe',
                  icon: const Icon(Icons.close),
                  iconSize: 18,
                  onPressed: mayPress
                      ? () => unawaited(calls.removeKeyframe(at))
                      : null,
                ),
          ),
        ],
      ),
    );
  }
}
