// How a call names a project item, a layer, an effect or a property.

import 'package:dart_craft/dart_craft.dart';

/// A reference to an item, such as a composition or a layer, by id, by name or by place.
///
/// ```dart
/// await engine.props(layer: const ItemReference.name('Title'));
/// ```
final class ItemReference implements JsonRepresentable {
  /// The item whose id is [id].
  const ItemReference.id(int id) : _json = id;

  /// The item named [name], or whose uid is [name].
  const ItemReference.name(String name) : _json = name;

  /// The item at [place], counted from one, as the engine's `#n` names a layer's place in its
  /// composition.
  ///
  /// The engine reads a place as text, so the reference is written as `#place`.
  const ItemReference.index(int place) : _json = '#$place';

  final Object _json;

  /// The reference as the engine takes it: a number for an id, text for a name or a place.
  @override
  Object toJson() => _json;

  @override
  bool operator ==(Object other) =>
      other is ItemReference && other._json == _json;

  @override
  int get hashCode => _json.hashCode;

  @override
  String toString() => 'ItemReference($_json)';
}
