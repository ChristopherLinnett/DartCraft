// A value of a reply and where it sits, read by the type it must have: nothing a reply holds is
// trusted to have the shape Dart expects, and a refusal names the read and the field.

import 'package:dart_craft/dart_craft.dart';

import '../reply_shape.dart';
import 'json_value.dart';

/// One value of the reply of [read], at [path] in it: `items[2].id`, or nothing for the reply as a
/// whole.
///
/// Each getter answers the value as the type it names, or throws an [InternalErrorException] that
/// names the read, the field and what came instead. A field the reply does not hold is a value too,
/// which every getter refuses.
final class ReplyValue {
  /// The [value] of the reply of [read] at [path].
  const ReplyValue(this.read, this.value, [this.path = '']);

  /// The read that was answered, as the engine names it.
  final String read;

  /// Where the value sits in the reply.
  final String path;

  /// The value as JSON, or [absentFromReply] for a field the reply does not hold.
  final Object? value;

  /// Whether the reply does not hold the value at all, which is not the same as `null`.
  bool get isAbsent => identical(value, absentFromReply);

  /// Whether the value is JSON's `null`.
  bool get isNull => value == null;

  /// What [read] makes of the value, or `null` for JSON's `null`.
  T? nullOr<T>(T Function(ReplyValue value) read) => isNull ? null : read(this);

  /// The value as a whole number.
  int get integer => switch (value) {
    final int number => number,
    _ => throw _not('a whole number'),
  };

  /// The value as a whole number, whether the reply holds it as `2` or as `2.0`.
  ///
  /// The engine writes a whole number with a point (`2.0`) in some replies and without in others,
  /// and Dart holds the one as a `double` and the other as an `int`, so such a number is read as a
  /// `num` and never cast: one that is not whole, or not finite, is refused as any other value of
  /// the wrong shape is.
  int get wholeNumber => switch (value) {
    final int number => number,
    final double number
        when number.isFinite && number == number.truncateToDouble() =>
      number.toInt(),
    _ => throw _not('a whole number'),
  };

  /// The value as a number.
  double get number => switch (value) {
    final num number => number.toDouble(),
    _ => throw _not('a number'),
  };

  /// The value as text.
  String get text => switch (value) {
    final String text => text,
    _ => throw _not('text'),
  };

  /// The value as text, or `null` for JSON's `null`.
  String? get textOrNull => isNull ? null : text;

  /// The value as a bool.
  bool get flag => switch (value) {
    final bool flag => flag,
    _ => throw _not('a bool'),
  };

  /// The value as any JSON, frozen so that the state that holds it cannot change.
  Object? get json => isAbsent ? throw _not('a value') : frozenJson(value);

  /// The field [key] of the value, which must be an object. A field the object does not hold is
  /// answered as one that is absent, for the getter that reads it to refuse.
  ReplyValue operator [](String key) {
    final Map<String, Object?> fields = _fields;
    return ReplyValue(
      read,
      fields.containsKey(key) ? fields[key] : absentFromReply,
      path.isEmpty ? key : '$path.$key',
    );
  }

  /// The field [key] of the value, which must be an object, or `null` when the object does not hold
  /// it.
  ReplyValue? optional(String key) =>
      _fields.containsKey(key) ? this[key] : null;

  /// What [item] reads from each item of the value, which must be a list, in order.
  List<T> each<T>(T Function(ReplyValue item) item) {
    final Object? list = value;
    if (list is! List<Object?>) {
      throw _not('a list');
    }
    return List<T>.unmodifiable(<T>[
      for (int index = 0; index < list.length; index++)
        item(ReplyValue(read, list[index], '$path[$index]')),
    ]);
  }

  /// What [item] reads from each item of the value, which must be a list of [count], or the refusal
  /// of a list of any other length as not [expected].
  List<T> exactly<T>(
    int count,
    T Function(ReplyValue item) item,
    String expected,
  ) {
    final List<T> items = each(item);
    return items.length == count ? items : throw _not(expected);
  }

  /// What [entry] reads from each entry of the value, which must be an object whose keys are whole
  /// numbers written as text, as the engine writes a map by id.
  Map<int, T> byId<T>(T Function(ReplyValue entry) entry) {
    final Map<int, T> read = <int, T>{};
    for (final String key in _fields.keys) {
      final int? id = int.tryParse(key);
      if (id == null) {
        throw answeredBadly(
          this.read,
          key,
          'a whole number as each key',
          field: path,
        );
      }
      read[id] = entry(this[key]);
    }
    return Map<int, T>.unmodifiable(read);
  }

  /// The value as a JSON object.
  Map<String, Object?> get _fields =>
      asJsonObject(value) ?? (throw _not('an object'));

  /// The refusal of the value, which is not [expected].
  InternalErrorException _not(String expected) =>
      answeredBadly(read, value, expected, field: path.isEmpty ? null : path);
}
