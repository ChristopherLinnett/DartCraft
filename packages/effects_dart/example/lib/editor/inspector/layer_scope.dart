import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

import 'property_calls.dart';

/// The layer an inspector's widgets are about, and what their calls are made through.
@immutable
final class LayerScope {
  /// The layer [layer] of [composition], reached through [inspector] and its document.
  const LayerScope({
    required this.inspector,
    required this.drag,
    required this.composition,
    required this.layer,
  });

  /// What the calls are made through.
  final InspectorController inspector;

  /// The one drag of every property of [inspector].
  final OneDrag drag;

  /// The id of the layer's composition.
  final int composition;

  /// The id of the layer.
  final int layer;

  /// The document the layer's slices are asked of.
  EffectsDocument get document => inspector.document;

  /// The slices of the layer.
  LayerSlices get slices => document.composition(composition).layer(layer);

  @override
  bool operator ==(Object other) =>
      other is LayerScope &&
      other.inspector == inspector &&
      other.drag == drag &&
      other.composition == composition &&
      other.layer == layer;

  @override
  int get hashCode => Object.hash(inspector, drag, composition, layer);
}
