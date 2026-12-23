// What the editor's own state holds, as the document's slices give it: the active composition, the
// selection and the playhead.

import 'package:flutter/foundation.dart';

import '../generated/facade_counts.dart';

/// The engine's unit of time, and how a count of it becomes seconds.
///
/// The engine counts time in whole ticks, [perSecond] of them to a second, and answers some times
/// as that count.
abstract final class EngineTicks {
  /// How many ticks make one second, as the engine this package is built against counts them.
  static const int perSecond = FacadeCounts.ticksPerSecond;

  /// [ticks] as seconds: the count divided by [perSecond], as one division of two doubles.
  ///
  /// It is the division the engine itself makes when it answers a time in seconds, so the result
  /// is the same double the engine gives for the same time: 762,048,000,000 ticks are `3.0`, and
  /// the 2,531,692,800,000 ticks of frame 299 at 30 frames a second are `9.966666666666667`, which
  /// is `299 / 30`. Both numbers are held exactly by a double up to 2^53 ticks, which is 9.8
  /// hours.
  ///
  /// What the double keeps of a tick: at an hour two doubles are 2^-41 of a second apart, under
  /// an eighth of a tick, so every tick has a double of its own and
  /// `(seconds * perSecond).round()` gives the tick back. The ticks themselves are whole numbers,
  /// and are what to compare and to count with.
  static double toSeconds(int ticks) => ticks / perSecond;
}

/// Which composition is active, and which are open.
@immutable
final class ActiveCompositionState {
  /// The state in which [active] is the active composition.
  const ActiveCompositionState({
    required this.active,
    required this.open,
    required this.recent,
  });

  /// The id of the active composition, or `null` when there is none.
  final int? active;

  /// The ids of the open compositions, in the order of their tabs.
  final List<int> open;

  /// The ids of the compositions that were active before this one, the latest first.
  final List<int> recent;

  @override
  bool operator ==(Object other) =>
      other is ActiveCompositionState &&
      other.active == active &&
      listEquals(other.open, open) &&
      listEquals(other.recent, recent);

  @override
  int get hashCode =>
      Object.hash(active, Object.hashAll(open), Object.hashAll(recent));

  @override
  String toString() =>
      'ActiveCompositionState(active: $active, open: $open, recent: $recent)';
}

/// A selected property or property group: the layer it is on and its uid.
@immutable
final class PropertyReference {
  /// The property with [uid] on [layer].
  const PropertyReference({required this.layer, required this.uid});

  /// The id of the layer.
  final int layer;

  /// The uid of the property or group.
  final int uid;

  @override
  bool operator ==(Object other) =>
      other is PropertyReference && other.layer == layer && other.uid == uid;

  @override
  int get hashCode => Object.hash(layer, uid);

  @override
  String toString() => 'PropertyReference(layer: $layer, uid: $uid)';
}

/// A selected keyframe: the layer and the property it is on, and its time.
@immutable
final class KeyReference {
  /// The keyframe of [property] on [layer] at [ticks].
  const KeyReference({
    required this.layer,
    required this.property,
    required this.ticks,
  });

  /// The id of the layer.
  final int layer;

  /// The uid of the property.
  final int property;

  /// The keyframe's time in the layer, in the engine's ticks.
  final int ticks;

  /// The keyframe's time in the layer, in seconds: [EngineTicks.toSeconds] of [ticks].
  double get seconds => EngineTicks.toSeconds(ticks);

  @override
  bool operator ==(Object other) =>
      other is KeyReference &&
      other.layer == layer &&
      other.property == property &&
      other.ticks == ticks;

  @override
  int get hashCode => Object.hash(layer, property, ticks);

  @override
  String toString() =>
      'KeyReference(layer: $layer, property: $property, ticks: $ticks)';
}

/// A selected vertex of a mask: the layer and the mask it is on, and its place in the path.
@immutable
final class VertexReference {
  /// The vertex at [index] of [mask] on [layer].
  const VertexReference({
    required this.layer,
    required this.mask,
    required this.index,
  });

  /// The id of the layer.
  final int layer;

  /// The uid of the mask's group.
  final int mask;

  /// The vertex's place in the mask's path, counted from zero.
  final int index;

  @override
  bool operator ==(Object other) =>
      other is VertexReference &&
      other.layer == layer &&
      other.mask == mask &&
      other.index == index;

  @override
  int get hashCode => Object.hash(layer, mask, index);

  @override
  String toString() =>
      'VertexReference(layer: $layer, mask: $mask, index: $index)';
}

/// What is selected in one composition.
@immutable
final class CompositionSelection {
  /// The selection of [layers], [properties], [keys] and [vertices].
  const CompositionSelection({
    this.layers = const <int>[],
    this.properties = const <PropertyReference>[],
    this.keys = const <KeyReference>[],
    this.vertices = const <VertexReference>[],
  });

  /// The ids of the selected layers, in the order the engine keeps them: that of the composition
  /// after everything was selected, and that of the command which selected them otherwise.
  final List<int> layers;

  /// The selected properties and property groups.
  final List<PropertyReference> properties;

  /// The selected keyframes.
  final List<KeyReference> keys;

  /// The selected mask vertices.
  final List<VertexReference> vertices;

  @override
  bool operator ==(Object other) =>
      other is CompositionSelection &&
      listEquals(other.layers, layers) &&
      listEquals(other.properties, properties) &&
      listEquals(other.keys, keys) &&
      listEquals(other.vertices, vertices);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(layers),
    Object.hashAll(properties),
    Object.hashAll(keys),
    Object.hashAll(vertices),
  );

  @override
  String toString() =>
      'CompositionSelection(layers: $layers, properties: $properties, '
      'keys: $keys, vertices: $vertices)';
}

/// What is selected: in the active composition, in each other composition that keeps a selection
/// of its own, and in the Project panel.
@immutable
final class SelectionState {
  /// The selection of [active] in the active composition, [others] elsewhere and [projectItems] in
  /// the Project panel.
  const SelectionState({
    this.active = const CompositionSelection(),
    this.others = const <int, CompositionSelection>{},
    this.projectItems = const <int>[],
  });

  /// What is selected in the active composition.
  final CompositionSelection active;

  /// What is selected in each other composition, by the composition's id. A composition with
  /// nothing selected is not listed.
  final Map<int, CompositionSelection> others;

  /// The ids of the items selected in the Project panel.
  final List<int> projectItems;

  @override
  bool operator ==(Object other) =>
      other is SelectionState &&
      other.active == active &&
      mapEquals(other.others, others) &&
      listEquals(other.projectItems, projectItems);

  @override
  int get hashCode => Object.hash(
    active,
    Object.hashAllUnordered(
      others.entries.map(
        (MapEntry<int, CompositionSelection> entry) =>
            Object.hash(entry.key, entry.value),
      ),
    ),
    Object.hashAll(projectItems),
  );

  @override
  String toString() =>
      'SelectionState(active: $active, others: $others, '
      'projectItems: $projectItems)';
}

/// Where the playhead is: the active composition's current time, and each other composition's.
@immutable
final class PlayheadState {
  /// The playhead of the active composition [composition], with the time of each composition whose
  /// time has moved in [times], in ticks by the composition's id.
  const PlayheadState({required this.composition, required this.times});

  /// The id of the active composition, or `null` when there is none.
  final int? composition;

  /// The current time of each composition whose time has ever moved, in the engine's ticks, by the
  /// composition's id. Moving a composition's time moves the time of the compositions nested in it.
  final Map<int, int> times;

  /// The current time of the active composition in the engine's ticks: 0 for a composition whose
  /// time never moved, and when there is no active composition.
  int get ticks => ticksOf(composition);

  /// The current time of the active composition in seconds: [EngineTicks.toSeconds] of [ticks].
  double get seconds => EngineTicks.toSeconds(ticks);

  /// The current time of [composition] in the engine's ticks: 0 for one whose time never moved.
  int ticksOf(int? composition) => times[composition] ?? 0;

  /// The current time of [composition] in seconds: [EngineTicks.toSeconds] of its ticks.
  double secondsOf(int? composition) =>
      EngineTicks.toSeconds(ticksOf(composition));

  @override
  bool operator ==(Object other) =>
      other is PlayheadState &&
      other.composition == composition &&
      mapEquals(other.times, times);

  @override
  int get hashCode => Object.hash(
    composition,
    Object.hashAllUnordered(
      times.entries.map(
        (MapEntry<int, int> entry) => Object.hash(entry.key, entry.value),
      ),
    ),
  );

  @override
  String toString() =>
      'PlayheadState(composition: $composition, times: $times)';
}
