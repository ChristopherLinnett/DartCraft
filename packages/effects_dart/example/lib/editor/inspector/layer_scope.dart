import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../common/edit_turn.dart';
import 'refusal.dart';

/// The layer an inspector's widgets are about, and what their calls are made through.
@immutable
final class LayerScope {
  /// The layer [layer] of [composition], reached through [inspector] and its document.
  const LayerScope({
    required this.inspector,
    required this.edits,
    required this.composition,
    required this.layer,
  });

  /// What the calls are made through.
  final InspectorController inspector;

  /// The turn to change the project.
  final EditTurn edits;

  /// The id of the layer's composition.
  final int composition;

  /// The id of the layer.
  final int layer;

  /// The document the layer's slices are asked of.
  EffectsDocument get document => inspector.document;

  /// The slices of the layer.
  LayerSlices get slices => document.composition(composition).layer(layer);

  /// Makes [edit] in a turn of its own, and answers whether it was made: `false` while another edit
  /// has the turn.
  Future<bool> edit(Future<void> Function() edit) => edits.run(() async {
    await edit();
    await document.refresh();
    await shown;
  });

  /// Makes [call] in a turn of its own, and answers what there is to say of it, or `null`: what the
  /// engine refused it with, or that it was not made.
  Future<String?> change(Future<void> Function() call) async {
    String? refused;
    final bool made = await edit(() async => refused = await refusalOf(call));
    return made ? refused : anotherEdit;
  }

  /// Completes once what the document has read is on the screen. A turn is kept until then: what is
  /// pressed before would ask for an edit of what was there before, the keyframe next to one that
  /// was removed, or a place among the effects that another has taken. An app that is off the screen
  /// draws nothing, and nothing is pressed in it: the turn is free again once it is back.
  static Future<void> get shown => SchedulerBinding.instance.endOfFrame;

  @override
  bool operator ==(Object other) =>
      other is LayerScope &&
      other.inspector == inspector &&
      other.edits == edits &&
      other.composition == composition &&
      other.layer == layer;

  @override
  int get hashCode => Object.hash(inspector, edits, composition, layer);
}
