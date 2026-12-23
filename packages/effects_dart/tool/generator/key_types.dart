/// Which Dart type each of the model's key types takes, and the library a
/// generated file imports to name it: the one table.
library;

import 'model.dart';

/// `dart_craft`'s public library, which declares the values a call is made of
/// and what an enum type is written as.
const String coreLibrary = 'package:dart_craft/dart_craft.dart';

/// The type a reference to an item is passed as, which the generator writes
/// from the model's forms of reference.
const String referenceType = 'ItemReference';

/// The file of the generated folder that declares [referenceType], as the
/// other files of the folder import it.
const String referenceFile = 'item_reference.dart';

/// A Dart type: its name, and the library that declares it, null for a type
/// of the language's own.
typedef DartType = ({String name, String? library});

/// The Dart type a key of [type] is passed as, without the question mark an
/// optional key adds, or null for an enum key, which takes the type its enum
/// is written as.
///
/// A number is a `num`, because the model has one word for two things the
/// engine reads apart: a count, an index or an id it takes only as a whole
/// number, written with no decimal point, and a time or a size it takes as a
/// real one. So a call passes an `int` where the engine counts and a `double`
/// where it measures, each sent as it is, and an `int` an app holds needs no
/// conversion that would turn `2` into `2.0`. Both parent SDKs take a
/// `Double`, the one number their languages have for both, and write a whole
/// one without its decimal point where the request is written; how a
/// `double` that holds a whole number is written is likewise the rule of
/// whatever writes the request, and none of this table's.
///
/// The five types the SDK defines are `dart_craft`'s own (`Vec2`, `Vec3`,
/// `CraftColor`) and the one this generator writes ([referenceType]); JSON is
/// any `Object`, the language's own type for a value that is JSON. A list of
/// references is the language's own list of the type a reference takes, as
/// the parent SDKs take theirs, which the engine is sent as a JSON array.
DartType? dartTypeOf(KeyType type) => switch (type) {
  KeyType.bool => (name: 'bool', library: null),
  KeyType.number => (name: 'num', library: null),
  KeyType.string => (name: 'String', library: null),
  KeyType.enumeration => null,
  KeyType.vec2 => (name: 'Vec2', library: coreLibrary),
  KeyType.vec3 => (name: 'Vec3', library: coreLibrary),
  KeyType.color => (name: 'CraftColor', library: coreLibrary),
  KeyType.ref => (name: referenceType, library: referenceFile),
  KeyType.refList => (name: 'List<$referenceType>', library: referenceFile),
  KeyType.json => (name: 'Object', library: null),
};
