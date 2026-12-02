// What a layer's properties hold, as the document's slices give them: the property tree an
// inspector shows, and one property with its keyframes.

import 'package:flutter/foundation.dart';

import 'json_value.dart';

/// One keyframe of a property, as a layer's property tree lists it.
@immutable
base class PropertyKey {
  /// The keyframe at [time] holding [value].
  const PropertyKey({
    required this.time,
    required this.value,
    required this.inInterpolation,
    required this.outInterpolation,
  });

  /// The keyframe's time, in seconds, as the engine answers it under `time`.
  final double time;

  /// The value the keyframe holds, as JSON: a number, a list of numbers, a bool, text, an object
  /// such as a mask's path, or `null` for a reference to a layer that names none, as its
  /// property's type has it. It cannot be changed.
  final Object? value;

  /// How the property moves into the keyframe, in the engine's word for it.
  final String inInterpolation;

  /// How the property moves out of the keyframe, in the engine's word for it.
  final String outInterpolation;

  @override
  bool operator ==(Object other) =>
      other is PropertyKey &&
      other.runtimeType == runtimeType &&
      other.time == time &&
      jsonEquals(other.value, value) &&
      other.inInterpolation == inInterpolation &&
      other.outInterpolation == outInterpolation;

  @override
  int get hashCode =>
      Object.hash(time, jsonHash(value), inInterpolation, outInterpolation);

  @override
  String toString() => 'PropertyKey(time: $time, value: $value)';
}

/// One keyframe of a property, as the property itself lists it: with where it falls in the layer's
/// time and in the composition's, and what the engine warns of about it.
@immutable
final class PropertyKeyframe extends PropertyKey {
  /// The keyframe at [time] holding [value], which the engine warns of with [warning], if it
  /// warns of anything.
  const PropertyKeyframe({
    required super.time,
    required super.value,
    required super.inInterpolation,
    required super.outInterpolation,
    required this.compTime,
    required this.layerTime,
    this.warning,
  });

  /// The keyframe's time in the composition, in seconds.
  final double compTime;

  /// The keyframe's time in the layer, in seconds.
  final double layerTime;

  /// What the engine warns of about this keyframe, in its own words, or `null` when it warns of
  /// nothing: a keyframe outside the time its layer shows, which is kept all the same. Advice
  /// that comes in a shape this package does not read is told in this package's own words, with
  /// the value as it came, so it is never dropped and never fails the read it came with.
  final String? warning;

  @override
  bool operator ==(Object other) =>
      other is PropertyKeyframe &&
      super == other &&
      other.compTime == compTime &&
      other.layerTime == layerTime &&
      other.warning == warning;

  @override
  int get hashCode => Object.hash(super.hashCode, compTime, layerTime, warning);

  @override
  String toString() =>
      'PropertyKeyframe(time: $time, compTime: $compTime, '
      'layerTime: $layerTime, value: $value'
      '${warning == null ? '' : ', warning: $warning'})';
}

/// One choice of a property that is a menu: the value that picks it and the words that show it.
@immutable
final class PropertyOption {
  /// The choice [label], which [value] picks.
  const PropertyOption({required this.value, required this.label});

  /// The value that sets the property to this choice, as JSON.
  final Object? value;

  /// The words that show the choice.
  final String label;

  @override
  bool operator ==(Object other) =>
      other is PropertyOption &&
      jsonEquals(other.value, value) &&
      other.label == label;

  @override
  int get hashCode => Object.hash(jsonHash(value), label);

  @override
  String toString() => 'PropertyOption(value: $value, label: $label)';
}

/// What a group that is a mask holds beside its properties: its mode, and whether it is inverted.
@immutable
final class PropertyMask {
  /// The mask of the given [mode].
  const PropertyMask({required this.mode, required this.inverted});

  /// The mask's mode, in the engine's word for it.
  final String mode;

  /// Whether the mask is inverted.
  final bool inverted;

  @override
  bool operator ==(Object other) =>
      other is PropertyMask && other.mode == mode && other.inverted == inverted;

  @override
  int get hashCode => Object.hash(mode, inverted);

  @override
  String toString() => 'PropertyMask(mode: $mode, inverted: $inverted)';
}

/// One node of a layer's property tree: a property, or a group of them.
@immutable
final class PropertyNode {
  /// The node at [path].
  const PropertyNode({
    required this.path,
    required this.name,
    required this.match,
    required this.uid,
    this.type,
    this.value,
    this.keys = const <PropertyKey>[],
    this.options = const <PropertyOption>[],
    this.expression,
    this.children,
    this.enabled,
    this.mask,
    this.effect,
    this.truncated = false,
  });

  /// The node's path from the layer, which names it in a call: `transform/position`. The tree's
  /// root has an empty path.
  final String path;

  /// The node's name, as an inspector shows it.
  final String name;

  /// The node's match id: the engine's own name for what the node is, which its path is made of.
  final String match;

  /// The node's uid, which the selection names it by.
  final int uid;

  /// The type of a property's value, in the engine's word for it, or `null` for a group.
  final String? type;

  /// A property's value at the time the tree was read at, as JSON: a number, a list of numbers, a
  /// bool, text, an object such as a mask's path, or `null` for a reference to a layer that names
  /// none, as [type] has it. It is the property's own value, from its keyframes: an [expression]
  /// does not change it. It cannot be changed. `null` for a group too.
  final Object? value;

  /// A property's keyframes, in the engine's order; none for a property that has none, and for a
  /// group.
  final List<PropertyKey> keys;

  /// The choices of a property that is a menu; none for any other node.
  final List<PropertyOption> options;

  /// The text of a property's expression, or `null` for a property that has none, and for a
  /// group. An expression that is switched off keeps its text, and the tree does not say that it
  /// is off, what it gives or whether it failed. The property itself says what it gives and
  /// whether it failed, with [PropertyState.evaluated] and [PropertyState.expressionError]; that
  /// a command switched it off, nothing says.
  final String? expression;

  /// A group's children, in order, or `null` for a property. A group that is [truncated] lists
  /// none.
  final List<PropertyNode>? children;

  /// Whether a group is switched on, or `null` for a property.
  final bool? enabled;

  /// The mode of a group that is a mask, and whether it is inverted, or `null` for any other
  /// node. A group that is [truncated] holds it all the same.
  final PropertyMask? mask;

  /// The id of the effect a group is an instance of, in the engine's name for it, or `null` for
  /// any other node. A group that is [truncated] holds it all the same.
  final String? effect;

  /// Whether the node is a group whose children the tree was not read deep enough to list: ask the
  /// layer for its properties at a greater depth to have them.
  final bool truncated;

  /// Whether the node is a group, which holds children, rather than a property, which holds a
  /// value.
  bool get isGroup => children != null;

  @override
  bool operator ==(Object other) =>
      other is PropertyNode &&
      other.path == path &&
      other.name == name &&
      other.match == match &&
      other.uid == uid &&
      other.type == type &&
      jsonEquals(other.value, value) &&
      listEquals(other.keys, keys) &&
      listEquals(other.options, options) &&
      other.expression == expression &&
      listEquals(other.children, children) &&
      other.enabled == enabled &&
      other.mask == mask &&
      other.effect == effect &&
      other.truncated == truncated;

  @override
  int get hashCode => Object.hash(
    path,
    name,
    match,
    uid,
    type,
    jsonHash(value),
    Object.hashAll(keys),
    Object.hashAll(options),
    expression,
    children == null ? null : Object.hashAll(children!),
    enabled,
    mask,
    effect,
    truncated,
  );

  @override
  String toString() => isGroup
      ? 'PropertyNode(group $path, ${children!.length} children'
            '${truncated ? ', truncated' : ''}'
            '${mask == null ? '' : ', $mask'}'
            '${effect == null ? '' : ', effect: $effect'})'
      : 'PropertyNode($path: $value'
            '${expression == null ? '' : ', expression: $expression'})';
}

/// A layer's property tree, as deep as it was asked for.
@immutable
final class LayerPropertiesState {
  /// The tree under [root], whose values are those at [time].
  const LayerPropertiesState(this.root, {required this.time});

  /// The layer's own group, which holds every other one: the masks, the effects, the transform.
  final PropertyNode root;

  /// The composition time, in seconds, the tree's values were read at: the playhead of the layer's
  /// own composition as the round that read the tree found it, whichever composition is active.
  ///
  /// A round asks for the tree at the playhead the round before it found, and one whose answer is
  /// at another time than the playhead the same round found is shown to nobody and read again in
  /// that round, at the new one: so this is always the composition's playhead as a round found it,
  /// and at rest what a property slice of the same layer answers under [PropertyState.time].
  final double time;

  @override
  bool operator ==(Object other) =>
      other is LayerPropertiesState && other.root == root && other.time == time;

  @override
  int get hashCode => Object.hash(root, time);

  @override
  String toString() => 'LayerPropertiesState($root, time: $time)';
}

/// One property, with its value and its keyframes.
@immutable
final class PropertyState {
  /// The property with the given [uid].
  const PropertyState({
    required this.uid,
    required this.type,
    required this.value,
    required this.animated,
    required this.keys,
    required this.time,
    this.expression,
    this.evaluated,
    this.expressionError,
  });

  /// The property's uid, which the selection names it by.
  final int uid;

  /// The type of the property's value, in the engine's word for it.
  final String type;

  /// The property's value at the playhead, as JSON: a number, a list of numbers, a bool, text, an
  /// object such as a mask's path, or `null` for a reference to a layer that names none, as [type]
  /// has it. It is the property's own value, from its keyframes: an [expression] does not change
  /// it, and [evaluated] is what the expression gives. It cannot be changed.
  final Object? value;

  /// Whether the property is animated.
  final bool animated;

  /// The property's keyframes, in the engine's order.
  final List<PropertyKeyframe> keys;

  /// The composition time, in seconds, [value] and [evaluated] were read at: the playhead of the
  /// property's own composition, whichever composition is active.
  final double time;

  /// The text of the property's expression, or `null` when it has none. An expression that is
  /// switched off keeps its text.
  ///
  /// Nothing here says that a command switched an expression off: the engine does not answer it,
  /// in this read or in any other the document makes. Such an expression shows only as
  /// [evaluated] equal to [value] with no [expressionError], as one that gives the property's own
  /// value does too.
  final String? expression;

  /// What the property's [expression] gives at the playhead, as JSON of the kinds [value] has:
  /// what the engine shows in place of [value]. It is [value] itself when the expression failed,
  /// which [expressionError] then says, and when it is switched off. It cannot be changed.
  ///
  /// `null` when the engine answered none, as it does for a property with no expression. For a
  /// reference to a layer, `null` is also what an expression gives that names no layer.
  final Object? evaluated;

  /// Why the property's [expression] gives nothing of its own, in the engine's words: it failed
  /// as it was evaluated, or the engine could not read it and switched it off. `null` when the
  /// property has no expression, when its expression works, and when a command switched the
  /// expression off, which the engine's reply does not say.
  final String? expressionError;

  @override
  bool operator ==(Object other) =>
      other is PropertyState &&
      other.uid == uid &&
      other.type == type &&
      jsonEquals(other.value, value) &&
      other.animated == animated &&
      listEquals(other.keys, keys) &&
      other.time == time &&
      other.expression == expression &&
      jsonEquals(other.evaluated, evaluated) &&
      other.expressionError == expressionError;

  @override
  int get hashCode => Object.hash(
    uid,
    type,
    jsonHash(value),
    animated,
    Object.hashAll(keys),
    time,
    expression,
    jsonHash(evaluated),
    expressionError,
  );

  @override
  String toString() =>
      'PropertyState(uid: $uid, type: $type, value: $value, '
      'animated: $animated, keys: ${keys.length}'
      '${expression == null ? '' : ', expression: $expression, evaluated: $evaluated'}'
      '${expressionError == null ? '' : ', expressionError: $expressionError'})';
}
