import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import 'add_effect_sheet.dart';
import 'held_slice.dart';
import 'layer_scope.dart';
import 'property_outline.dart';
import 'property_group.dart';
import 'refusal.dart';

/// A layer's effects: the instances it has, in their order, each with buttons that move it up and
/// down and remove it, and a button that adds another.
class EffectsSection extends StatelessWidget {
  /// The section of the group [effects] of [scope]'s layer, of the tree [tree] read.
  const EffectsSection({
    super.key,
    required this.scope,
    required this.tree,
    required this.effects,
    required this.onDeeper,
  });

  /// The layer.
  final LayerScope scope;

  /// The layer's property tree, which an effect's own group tells of a refusal of as it does.
  final HeldSlice<LayerPropertiesState> tree;

  /// The layer's group of effects, as its outline lists it.
  final OutlineNode effects;

  /// Has the layer's tree read deeper, for a group the read did not reach into.
  final VoidCallback onDeeper;

  @override
  Widget build(BuildContext context) {
    final List<OutlineNode> instances = effects.children ?? <OutlineNode>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ListTile(
          title: Semantics(
            container: true,
            header: true,
            child: Text(effects.name),
          ),
          trailing: IconButton(
            tooltip: 'Add effect',
            icon: const Icon(Icons.add),
            onPressed: () => unawaited(
              showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => AddEffectSheet(
                  engine: scope.document.engine,
                  add: (String effect) => scope.inspector.addEffect(
                    composition: scope.composition,
                    layer: scope.layer,
                    effect: effect,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (instances.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text('No effects'),
          ),
        for (int at = 0; at < instances.length; at++)
          EffectTile(
            key: ValueKey<int>(instances[at].uid),
            scope: scope,
            tree: tree,
            effect: instances[at],
            index: at,
            count: instances.length,
            onDeeper: onDeeper,
          ),
      ],
    );
  }
}

/// One effect of a layer: its name and the buttons that move and remove it, and under them its
/// properties when it is opened.
class EffectTile extends StatelessWidget {
  /// The tile of the instance [effect], which is the [index]th of [count], counted from 0.
  const EffectTile({
    super.key,
    required this.scope,
    required this.tree,
    required this.effect,
    required this.index,
    required this.count,
    required this.onDeeper,
  });

  /// The layer.
  final LayerScope scope;

  /// The layer's property tree, which the effect's own group tells of a refusal of as it does.
  final HeldSlice<LayerPropertiesState> tree;

  /// The instance, as the layer's outline lists it.
  final OutlineNode effect;

  /// Where the instance is among the layer's effects, from the top, counted from 0.
  final int index;

  /// How many effects the layer has.
  final int count;

  /// Has the layer's tree read deeper, for a group the read did not reach into.
  final VoidCallback onDeeper;

  /// Tells what the engine refused a call with, in its words.
  Future<void> _told(
    BuildContext context,
    Future<Object?> Function() call,
  ) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final String? refused = await refusalOf(call);
    if (refused != null) {
      messenger?.showSnackBar(SnackBar(content: Text(refused)));
    }
  }

  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: Text(effect.name),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _Button(
          tooltip: 'Move ${effect.name} up',
          icon: Icons.arrow_upward,
          onPressed: index == 0
              ? null
              : () => _told(
                  context,
                  () => scope.inspector.reorderEffect(
                    composition: scope.composition,
                    layer: scope.layer,
                    effect: effect.uid,
                    index: index,
                  ),
                ),
        ),
        _Button(
          tooltip: 'Move ${effect.name} down',
          icon: Icons.arrow_downward,
          onPressed: index == count - 1
              ? null
              : () => _told(
                  context,
                  () => scope.inspector.reorderEffect(
                    composition: scope.composition,
                    layer: scope.layer,
                    effect: effect.uid,
                    index: index + 2,
                  ),
                ),
        ),
        _Button(
          tooltip: 'Remove ${effect.name}',
          icon: Icons.delete_outline,
          onPressed: () => _told(
            context,
            () => scope.inspector.removeEffect(
              composition: scope.composition,
              layer: scope.layer,
              effect: effect.uid,
            ),
          ),
        ),
      ],
    ),
    children: <Widget>[
      PropertyNodes(
        scope: scope,
        tree: tree,
        group: effect,
        onDeeper: onDeeper,
      ),
    ],
  );
}

class _Button extends StatelessWidget {
  const _Button({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    icon: Icon(icon),
    iconSize: 20,
    onPressed: onPressed,
  );
}
