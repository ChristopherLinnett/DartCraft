// What the project holds, as the document's slices give it: the project itself, its items and its
// compositions.

import 'package:flutter/foundation.dart';

/// The size of an item, in pixels.
@immutable
final class ItemSize {
  /// The size of [width] by [height] pixels.
  const ItemSize(this.width, this.height);

  /// The width, in pixels.
  final int width;

  /// The height, in pixels.
  final int height;

  @override
  bool operator ==(Object other) =>
      other is ItemSize && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => 'ItemSize($width, $height)';
}

/// One item of the project: a composition, a folder, a solid, a piece of footage.
@immutable
final class ProjectItem {
  /// The item with the given [id].
  const ProjectItem({
    required this.id,
    required this.name,
    required this.type,
    required this.label,
    required this.missing,
    this.parent,
    this.size,
    this.duration,
    this.frameRate,
    this.layerCount,
  });

  /// The item's id, which names it in a call for as long as the project lists it.
  final int id;

  /// The item's name.
  final String name;

  /// What kind of item it is, in the engine's word for it.
  final String type;

  /// The name of the item's label colour.
  final String label;

  /// Whether the file behind the item is missing.
  final bool missing;

  /// The id of the folder the item is in, or `null` at the top of the project.
  final int? parent;

  /// The item's size, or `null` for an item that has none, such as a folder.
  final ItemSize? size;

  /// The item's duration in seconds, or `null` for an item that has none.
  final double? duration;

  /// The item's frame rate in frames a second, or `null` for an item that has none.
  final double? frameRate;

  /// How many layers the item holds, or `null` for an item that is no composition.
  final int? layerCount;

  @override
  bool operator ==(Object other) =>
      other is ProjectItem &&
      other.id == id &&
      other.name == name &&
      other.type == type &&
      other.label == label &&
      other.missing == missing &&
      other.parent == parent &&
      other.size == size &&
      other.duration == duration &&
      other.frameRate == frameRate &&
      other.layerCount == layerCount;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    type,
    label,
    missing,
    parent,
    size,
    duration,
    frameRate,
    layerCount,
  );

  @override
  String toString() => 'ProjectItem(id: $id, name: $name, type: $type)';
}

/// The project: where it is saved, whether it has unsaved changes, and its items.
@immutable
final class ProjectState {
  /// The project saved at [path], holding [items].
  const ProjectState({
    required this.path,
    required this.dirty,
    required this.bitDepth,
    required this.items,
  });

  /// The file the project is saved in, or `null` for a project never saved.
  final String? path;

  /// Whether the project has changes it has not saved.
  final bool dirty;

  /// The project's colour depth, in the engine's words for it.
  final String bitDepth;

  /// Every item of the project, in the engine's order.
  final List<ProjectItem> items;

  @override
  bool operator ==(Object other) =>
      other is ProjectState &&
      other.path == path &&
      other.dirty == dirty &&
      other.bitDepth == bitDepth &&
      listEquals(other.items, items);

  @override
  int get hashCode => Object.hash(path, dirty, bitDepth, Object.hashAll(items));

  @override
  String toString() =>
      'ProjectState(path: $path, dirty: $dirty, bitDepth: $bitDepth, '
      'items: $items)';
}

/// One composition of the project, as the project lists it.
@immutable
final class CompositionSummary {
  /// The composition with the given [id].
  const CompositionSummary({
    required this.id,
    required this.name,
    required this.size,
    required this.duration,
    required this.frameRate,
    required this.layerCount,
  });

  /// The composition's id, which names it in a call and asks the document for its slices, for as
  /// long as the project lists it.
  final int id;

  /// The composition's name.
  final String name;

  /// The composition's size.
  final ItemSize size;

  /// The composition's duration, in seconds.
  final double duration;

  /// The composition's frame rate, in frames a second.
  final double frameRate;

  /// How many layers the composition holds.
  final int layerCount;

  @override
  bool operator ==(Object other) =>
      other is CompositionSummary &&
      other.id == id &&
      other.name == name &&
      other.size == size &&
      other.duration == duration &&
      other.frameRate == frameRate &&
      other.layerCount == layerCount;

  @override
  int get hashCode =>
      Object.hash(id, name, size, duration, frameRate, layerCount);

  @override
  String toString() => 'CompositionSummary(id: $id, name: $name)';
}

/// The compositions of the project.
@immutable
final class CompositionsState {
  /// The project's [compositions].
  const CompositionsState(this.compositions);

  /// Every composition of the project, in the engine's order.
  final List<CompositionSummary> compositions;

  @override
  bool operator ==(Object other) =>
      other is CompositionsState &&
      listEquals(other.compositions, compositions);

  @override
  int get hashCode => Object.hashAll(compositions);

  @override
  String toString() => 'CompositionsState($compositions)';
}
