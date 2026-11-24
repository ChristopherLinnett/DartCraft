// What kind of JSON a reply is, and the one sentence a reply of the wrong shape fails with.

import 'package:dart_craft/dart_craft.dart';

/// What stands for a value a reply does not hold at all, where one was expected.
const Object absentFromReply = _Absent();

/// The type of [absentFromReply]: a field that is not there, which is not the same as one that is
/// `null`.
final class _Absent {
  const _Absent();
}

/// Whether every key of [map] is text, which makes it a JSON object.
bool keyedByText(Map<Object?, Object?> map) =>
    map.keys.every((Object? key) => key is String);

/// [value] as a JSON object, or `null` when it is not one.
///
/// A JSON object is a map whose keys are all text, whatever its type arguments, as `checkJson`
/// reads one.
Map<String, Object?>? asJsonObject(Object? value) => switch (value) {
  final Map<String, Object?> object => object,
  final Map<Object?, Object?> map when keyedByText(map) =>
    Map<String, Object?>.from(map),
  _ => null,
};

/// What kind of JSON [value] is, as a phrase for a sentence.
String describeJson(Object? value) => switch (value) {
  null => 'null',
  _Absent() => 'nothing',
  bool() => 'a bool',
  num() => 'a number',
  String() => 'text',
  List<Object?>() => 'a list',
  final Map<Object?, Object?> map when keyedByText(map) => 'an object',
  Map<Object?, Object?>() => 'an object whose keys are not all text',
  _ => 'a value of type ${value.runtimeType}',
};

/// The failure of a [method] whose [reply] is not [expected]: found by this package rather than
/// answered by the engine, so its words are its own, as the core's own internal failure reads.
///
/// [field] names where in the reply the value sits, when it is not the reply as a whole.
InternalErrorException answeredBadly(
  String method,
  Object? reply,
  String expected, {
  String? field,
}) {
  final String where = field == null ? '' : ' for `$field`';
  final String words =
      '`$method`: the engine replied with ${describeJson(reply)}$where where $expected was expected';
  return InternalErrorException(words, message: words);
}
