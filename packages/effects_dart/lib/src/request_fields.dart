// The one writer of the request a typed call of the engine's method table makes.

import 'package:dart_craft/dart_craft.dart';

/// The request [typed] makes: its entries that hold a value, over the keys of [over], each checked
/// to be JSON under its own key, so a refusal names the argument to fix, and a key of [over]
/// never replaces a typed one: the engine reads a key it does not find as not named, which a key
/// sent as `null` is not.
Map<String, Object?> requestFields(
  Map<String, Object?> typed, {
  Map<String, Object?> over = const <String, Object?>{},
}) {
  for (final MapEntry<String, Object?> field in over.entries) {
    checkJson(field.value, path: 'extra.${field.key}');
  }
  final Map<String, Object?> params = <String, Object?>{
    ...over,
    for (final MapEntry<String, Object?> field in typed.entries)
      if (field.value != null) field.key: field.value,
  };
  for (final MapEntry<String, Object?> field in typed.entries) {
    if (field.value != null) {
      checkJson(field.value, path: field.key);
    }
  }
  return params;
}
