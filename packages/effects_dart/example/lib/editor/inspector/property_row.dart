import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/held_slice.dart';
import 'keyframe_list.dart';
import 'layer_scope.dart';
import 'property_calls.dart';
import 'property_outline.dart';
import 'said.dart';
import 'value_editor.dart';
import 'value_words.dart';
import '../common/when_free.dart';

/// One property of a layer, with its value and its keyframes, which asks the document for the
/// property's own slice, so that it is built again when this property changes and not when
/// another does, nor when the playhead moves and what the property holds is the same there.
class PropertyRow extends StatefulWidget {
  /// The row of the property that [node] is, on [scope]'s layer.
  const PropertyRow({super.key, required this.scope, required this.node});

  /// The layer the property is of.
  final LayerScope scope;

  /// The property, as the layer's outline lists it.
  final OutlineNode node;

  @override
  State<PropertyRow> createState() => _PropertyRowState();
}

class _PropertyRowState extends State<PropertyRow> {
  late final HeldSlice<PropertyState> _slice = HeldSlice<PropertyState>(
    () => widget.scope.slices.property(widget.node.path),
  );

  late final PropertyCalls _calls = PropertyCalls(
    scope: widget.scope,
    path: widget.node.path,
    read: _slice,
  );

  /// What the row was last built from.
  ({PropertyState? state, CraftException? failure})? _built;

  @override
  void initState() {
    super.initState();
    _slice.addListener(_changed);
  }

  @override
  void dispose() {
    _calls.dispose();
    _slice.dispose();
    super.dispose();
  }

  /// The property as its slice holds it, or `null` until it is read, and while the path names
  /// another property than the outline says: an effect that was moved is at another path, which a
  /// tree that is read later than the property does not say yet.
  PropertyState? get _state {
    final PropertyState? held = _slice.value;
    return held?.uid == widget.node.uid ? held : null;
  }

  void _changed() {
    final ({PropertyState? state, CraftException? failure})? built = _built;
    if (built == null ||
        built.failure != _slice.failure.value ||
        !_shownAlike(built.state, _state)) {
      setState(() {});
    }
  }

  void _addKeyframe() {
    if (_state case final PropertyState state) {
      unawaited(_calls.addKeyframe(state.time));
    }
  }

  @override
  Widget build(BuildContext context) {
    final PropertyState? state = _state;
    final CraftException? failure = _slice.failure.value;
    _built = (state: state, failure: failure);
    return ListenableBuilder(
      listenable: _calls,
      builder: (BuildContext context, Widget? _) => PropertyView(
        node: widget.node,
        state: state,
        calls: _calls,
        failure: failure,
        onAddKeyframe: _addKeyframe,
      ),
    );
  }
}

/// Whether [a] and [b] are shown alike: whether they differ, if they do, in nothing but the time
/// they were read at, which is the playhead's and so changes with each frame of a play.
bool _shownAlike(PropertyState? a, PropertyState? b) => a == null || b == null
    ? a == b
    : a ==
          PropertyState(
            uid: b.uid,
            type: b.type,
            value: b.value,
            animated: b.animated,
            keys: b.keys,
            time: a.time,
            expression: b.expression,
            evaluated: b.evaluated,
            expressionError: b.expressionError,
          );

/// What a property shows: its name, its value as a control that changes it, what its expression
/// gives, a button that adds a keyframe, the keyframes it has, and what was said of the last edit.
class PropertyView extends StatelessWidget {
  /// The view of [node] whose slice holds [state], which is `null` until it has been read.
  const PropertyView({
    super.key,
    required this.node,
    required this.state,
    required this.calls,
    required this.onAddKeyframe,
    this.failure,
  });

  /// The property, as the layer's outline lists it.
  final OutlineNode node;

  /// What the property's slice holds.
  final PropertyState? state;

  /// What changes the property, and what was said of it.
  final PropertyCalls calls;

  /// Adds a keyframe at the playhead.
  final VoidCallback onAddKeyframe;

  /// Why the property's slice could not be read, or `null`.
  final CraftException? failure;

  @override
  Widget build(BuildContext context) {
    final PropertyState? now = state;
    // A node of its own: a list's item would otherwise tell the names of all its properties at once.
    return Semantics(
      container: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(child: Text(node.name)),
                if (now != null)
                  WhenFree(
                    edits: calls.scope.edits,
                    read: calls.read,
                    builder: (BuildContext context, bool mayPress, Widget? _) =>
                        IconButton(
                          tooltip: 'Add keyframe at the playhead',
                          icon: Icon(
                            now.animated
                                ? Icons.diamond
                                : Icons.diamond_outlined,
                          ),
                          onPressed: mayPress ? onAddKeyframe : null,
                        ),
                  ),
              ],
            ),
            if (now == null)
              Text(failure?.message ?? 'Reading…')
            else ...[
              ValueEditor(
                node: node,
                value: calls.draggedValue ?? now.value,
                calls: calls,
              ),
              // The value stands as it was read before, and the words say that it is not what the
              // engine holds now.
              if (failure case final CraftException refused)
                Said(refused.message),
            ],
            // What the engine shows is what the expression gives, whatever the property itself holds.
            if (now?.expression != null)
              Text('Its expression gives ${valueWords(now?.evaluated)}'),
            if (now?.expressionError case final String words) Said(words),
            if (calls.words case final String words) Said(words),
            if (now != null && now.keys.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: KeyframeList(keys: now.keys, calls: calls),
              ),
          ],
        ),
      ),
    );
  }
}
