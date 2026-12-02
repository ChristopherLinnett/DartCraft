import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// The path of the group that holds a layer's effects, from the layer.
const String effectsPath = 'effects';

/// The path of the group that holds a layer's transform, from the layer.
const String transformPath = 'transform';

/// What a layer's property tree is made of, with none of the values: the nodes, their names,
/// types and choices, and which are groups.
///
/// A tree's values change with every edit, so a view that is built from the tree itself would be
/// built again by each. A view built from the outline is built again only when a group or a
/// property comes or goes or is renamed, and each property's own slice tells of its value.
@immutable
final class OutlineNode {
  /// The node at [path] that [node] is, without what changes with a value.
  OutlineNode.of(PropertyNode node)
    : path = node.path,
      name = node.name,
      uid = node.uid,
      type = node.type,
      effect = node.effect,
      options = node.options,
      truncated = node.truncated,
      children = node.children == null
          ? null
          : <OutlineNode>[
              for (final PropertyNode child in node.children!)
                OutlineNode.of(child),
            ];

  /// The node's path from the layer, which names it in a call.
  final String path;

  /// The node's name, as it is shown.
  final String name;

  /// The node's uid, which a call names an effect's instance by.
  final int uid;

  /// The type of a property's value, in the engine's word, or `null` for a group.
  final String? type;

  /// The id of the effect a group is an instance of, or `null` for any other node.
  final String? effect;

  /// The choices of a property that is a menu.
  final List<PropertyOption> options;

  /// Whether the node is a group whose children the tree was not read deep enough to list.
  final bool truncated;

  /// A group's children, in order, or `null` for a property.
  final List<OutlineNode>? children;

  /// Whether the node is a group.
  bool get isGroup => children != null;

  @override
  bool operator ==(Object other) =>
      other is OutlineNode &&
      other.path == path &&
      other.name == name &&
      other.uid == uid &&
      other.type == type &&
      other.effect == effect &&
      listEquals(other.options, options) &&
      other.truncated == truncated &&
      listEquals(other.children, children);

  @override
  int get hashCode => Object.hash(
    path,
    name,
    uid,
    type,
    effect,
    Object.hashAll(options),
    truncated,
    children == null ? null : Object.hashAll(children!),
  );
}

/// Builds what shows a layer's property tree from its outline, and builds it again only when the
/// outline changes: not when a value in the tree does.
class PropertyOutline extends StatefulWidget {
  /// A view of the layer whose property tree is [tree], made by [builder]: the outline is `null`
  /// until the tree has been read.
  const PropertyOutline({super.key, required this.tree, required this.builder});

  /// The layer's property tree.
  final ValueListenable<LayerPropertiesState?> tree;

  /// Builds the view of [outline], the root of the layer's tree.
  final Widget Function(BuildContext context, OutlineNode? outline) builder;

  @override
  State<PropertyOutline> createState() => _PropertyOutlineState();
}

class _PropertyOutlineState extends State<PropertyOutline> {
  OutlineNode? _outline;

  OutlineNode? _read() => switch (widget.tree.value) {
    final LayerPropertiesState tree => OutlineNode.of(tree.root),
    null => null,
  };

  @override
  void initState() {
    super.initState();
    _outline = _read();
    widget.tree.addListener(_changed);
  }

  @override
  void dispose() {
    widget.tree.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final OutlineNode? now = _read();
    if (now != _outline) setState(() => _outline = now);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _outline);
}
