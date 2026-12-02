import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import 'effects_section.dart';
import '../common/held_slice.dart';
import 'layer_scope.dart';
import 'property_outline.dart';
import 'property_row.dart';

/// What a group of a layer's property tree shows of its nodes: a property as a row, the group of
/// the layer's effects as them, and any other group as a tile that opens on its own nodes.
///
/// A group is built only while it is open, so only the properties a person looks at are read.
class PropertyNodes extends StatelessWidget {
  /// The view of what [group] holds, on [scope]'s layer, of the tree [tree] read.
  const PropertyNodes({
    super.key,
    required this.scope,
    required this.tree,
    required this.group,
    required this.onDeeper,
  });

  /// The layer.
  final LayerScope scope;

  /// The layer's property tree, whose reading deeper than the outline answers nothing of itself:
  /// a group still off the end of the outline tells of that reading turning to a refusal, in the
  /// engine's own words, without the whole tree being built again.
  final HeldSlice<LayerPropertiesState> tree;

  /// The group whose nodes are shown, in order.
  final OutlineNode group;

  /// Has the layer's tree read deeper, for a group the read did not reach into.
  final VoidCallback onDeeper;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      if (group.truncated)
        ListenableBuilder(
          listenable: tree,
          builder: (BuildContext context, Widget? _) => Padding(
            padding: const EdgeInsets.all(12),
            child: Text(tree.failure.value?.message ?? 'Reading…'),
          ),
        ),
      for (final OutlineNode node in group.children ?? <OutlineNode>[])
        if (!node.isGroup)
          PropertyRow(
            key: ValueKey<String>('${node.path}#${node.uid}'),
            scope: scope,
            node: node,
          )
        else if (node.path == effectsPath)
          EffectsSection(
            key: ValueKey<String>(node.path),
            scope: scope,
            tree: tree,
            effects: node,
            onDeeper: onDeeper,
          )
        else
          ExpansionTile(
            key: ValueKey<String>('${node.path}#${node.uid}'),
            title: Text(node.name),
            initiallyExpanded: node.path == transformPath,
            onExpansionChanged: (bool open) {
              if (open && node.truncated) onDeeper();
            },
            children: <Widget>[
              PropertyNodes(
                scope: scope,
                tree: tree,
                group: node,
                onDeeper: onDeeper,
              ),
            ],
          ),
    ],
  );
}
