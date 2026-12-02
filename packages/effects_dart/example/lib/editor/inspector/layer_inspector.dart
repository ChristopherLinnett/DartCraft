import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/held_slice.dart';
import 'layer_scope.dart';
import 'property_group.dart';
import 'property_outline.dart';

/// How deep a layer's property tree is read at first: the layer's groups, the properties and
/// effects in them, and an effect's properties. What a tree's read costs grows with its depth and
/// every round reads it, so a deeper group is read when it is opened.
const int treeDepth = 3;

/// One layer's properties: its name, and its property tree.
class LayerInspector extends StatefulWidget {
  /// The inspector of [scope]'s layer.
  const LayerInspector({super.key, required this.scope});

  /// The layer.
  final LayerScope scope;

  @override
  State<LayerInspector> createState() => _LayerInspectorState();
}

class _LayerInspectorState extends State<LayerInspector> {
  int _depth = treeDepth;

  late final HeldSlice<LayerState> _row = HeldSlice<LayerState>(
    () => widget.scope.slices.row,
  );
  late final HeldSlice<LayerPropertiesState> _tree =
      HeldSlice<LayerPropertiesState>(
        () => widget.scope.slices.properties(depth: _depth),
      );

  @override
  void dispose() {
    _row.dispose();
    _tree.dispose();
    super.dispose();
  }

  void _deeper() {
    _depth++;
    _tree.askAgain();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      ValueListenableBuilder<LayerState?>(
        valueListenable: _row,
        builder: (BuildContext context, LayerState? row, Widget? _) => Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Semantics(
            container: true,
            header: true,
            child: Text(
              row?.name ?? 'Layer ${widget.scope.layer}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
      ),
      PropertyOutline(
        tree: _tree,
        builder: (BuildContext context, OutlineNode? outline) => outline == null
            ? _Reading(tree: _tree)
            : PropertyNodes(
                scope: widget.scope,
                tree: _tree,
                group: outline,
                onDeeper: _deeper,
              ),
      ),
    ],
  );
}

/// What a tree that has not been read shows: that it is being read, or why it was not, and nothing
/// for one of a layer that is not there any more.
class _Reading extends StatelessWidget {
  const _Reading({required this.tree});

  final HeldSlice<LayerPropertiesState> tree;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: tree,
    builder: (BuildContext context, Widget? _) => Padding(
      padding: const EdgeInsets.all(12),
      child: switch (tree.failure.value) {
        final CraftException failure => Text(failure.message),
        null when tree.isGone => const SizedBox.shrink(),
        null => const LinearProgressIndicator(),
      },
    ),
  );
}
