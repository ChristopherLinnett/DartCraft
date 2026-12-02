import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import 'add_effect_sheet.dart';
import '../common/held_slice.dart';
import 'layer_scope.dart';
import 'property_outline.dart';
import 'property_group.dart';
import 'refusal.dart';
import 'said.dart';
import '../common/when_free.dart';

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
                  edits: scope.edits,
                  add: (String effect) => scope.change(
                    () => scope.inspector.addEffect(
                      composition: scope.composition,
                      layer: scope.layer,
                      effect: effect,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // While the tree cannot be read its effects are the ones it listed before, and none of them
        // can be moved or removed.
        ValueListenableBuilder<CraftException?>(
          valueListenable: tree.failure,
          builder: (BuildContext context, CraftException? failure, Widget? _) =>
              failure == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Said(failure.message),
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

  /// The layer's property tree, whose order the buttons are made of, and which the effect's own group
  /// tells of a refusal of as it does.
  final HeldSlice<LayerPropertiesState> tree;

  /// The instance, as the layer's outline lists it.
  final OutlineNode effect;

  /// Where the instance is among the layer's effects, from the top, counted from 0.
  final int index;

  /// How many effects the layer has.
  final int count;

  /// Has the layer's tree read deeper, for a group the read did not reach into.
  final VoidCallback onDeeper;

  /// Makes [call], and says what there is to say of it.
  Future<void> _change(
    BuildContext context,
    Future<Object?> Function() call,
  ) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    sayBelow(messenger, await scope.change(call));
  }

  /// The button that moves the instance to the [place]th of the layer's effects, counted from 1.
  Widget _move(BuildContext context, String where, IconData icon, int place) =>
      _button(
        context,
        tooltip: 'Move ${effect.name} $where',
        icon: icon,
        call: place < 1 || place > count
            ? null
            : () => scope.inspector.reorderEffect(
                composition: scope.composition,
                layer: scope.layer,
                effect: effect.uid,
                index: place,
              ),
      );

  Widget _button(
    BuildContext context, {
    required String tooltip,
    required IconData icon,
    required Future<Object?> Function()? call,
  }) => WhenFree(
    edits: scope.edits,
    read: tree,
    builder: (BuildContext _, bool mayPress, Widget? _) => IconButton(
      tooltip: tooltip,
      icon: Icon(icon),
      iconSize: 20,
      onPressed: call == null || !mayPress
          ? null
          : () => unawaited(_change(context, call)),
    ),
  );

  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: Text(effect.name),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _move(context, 'up', Icons.arrow_upward, index),
        _move(context, 'down', Icons.arrow_downward, index + 2),
        _button(
          context,
          tooltip: 'Remove ${effect.name}',
          icon: Icons.delete_outline,
          call: () => scope.inspector.removeEffect(
            composition: scope.composition,
            layer: scope.layer,
            effect: effect.uid,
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
