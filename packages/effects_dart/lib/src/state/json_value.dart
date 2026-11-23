// A JSON value held inside an immutable state value: frozen so that nothing can change it, and
// compared by what it holds, as a Dart list or map is not.

/// [value] with every list and map in it made unmodifiable, all the way down.
Object? frozenJson(Object? value) => switch (value) {
  final List<Object?> list => List<Object?>.unmodifiable(list.map(frozenJson)),
  final Map<Object?, Object?> map => Map<Object?, Object?>.unmodifiable(
    map.map(
      (Object? key, Object? held) =>
          MapEntry<Object?, Object?>(key, frozenJson(held)),
    ),
  ),
  _ => value,
};

/// Whether [a] and [b] are the same JSON: lists by their items in order, maps by their entries, and
/// everything else as `==` reads it.
bool jsonEquals(Object? a, Object? b) {
  if (identical(a, b)) {
    return true;
  }
  if (a is List<Object?> && b is List<Object?>) {
    if (a.length != b.length) {
      return false;
    }
    for (int index = 0; index < a.length; index++) {
      if (!jsonEquals(a[index], b[index])) {
        return false;
      }
    }
    return true;
  }
  if (a is Map<Object?, Object?> && b is Map<Object?, Object?>) {
    if (a.length != b.length) {
      return false;
    }
    for (final MapEntry<Object?, Object?> entry in a.entries) {
      if (!b.containsKey(entry.key) || !jsonEquals(entry.value, b[entry.key])) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}

/// A hash of [value] that agrees with [jsonEquals].
int jsonHash(Object? value) => switch (value) {
  final List<Object?> list => Object.hashAll(list.map(jsonHash)),
  final Map<Object?, Object?> map => Object.hashAllUnordered(
    map.entries.map(
      (MapEntry<Object?, Object?> entry) =>
          Object.hash(entry.key, jsonHash(entry.value)),
    ),
  ),
  _ => value.hashCode,
};
