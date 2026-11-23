// The JSON a call is made of: the one check that a value is JSON before it is sent, and the
// typed values that write themselves as JSON.

import 'craft_exception.dart';

/// A value that is passed to an engine as JSON: not JSON itself, but knowing how to write itself
/// as it.
///
/// [checkJson] accepts such a value by asking it, and `dart:convert` writes a value that stands
/// in the parameters of a call by calling this same method on it.
abstract interface class JsonRepresentable {
  /// The value as the engine takes it: data made of JSON alone, which an encoder writes as it
  /// stands.
  Object? toJson();
}

/// The one check that what a call carries is JSON, before any of it is sent.
///
/// JSON is `null`, a [bool], a number a double holds exactly, a [String], a [List] of JSON, or a
/// [Map] whose keys are [String]s and whose values are JSON, whatever the list's or the map's type
/// arguments. Both parent SDKs carry every JSON number as a double, so a [double] that is NaN or
/// an infinity is refused, as JSON has no number for one, and so is an [int] no double holds
/// exactly — a whole number past 2^53 such as 2^53 + 1 — which would reach the engine as a
/// different number than the one the app wrote. Any other value is refused too, and so is a list,
/// a map or a typed value that holds itself, which no JSON can write: what is sent must be exactly
/// what an engine reads.
///
/// A [JsonRepresentable] is accepted by asking it to write itself, and the JSON it writes is
/// checked in its place.
///
/// A value that is not JSON is refused with an [InvalidParamsException] naming where it sits:
/// [path] is the value's name among a call's parameters, and a value inside another is named
/// through it — `params.points[2].x` — so the refusal says which value to fix.
void checkJson(Object? value, {String path = 'params'}) =>
    _checkJson(value, path, Set<Object>.identity());

/// [checkJson] of [value] at [path], inside the lists, maps and typed values in [enclosing]: the
/// ones the walk is inside of, by identity, so a value met again among its own contents is a cycle
/// refused by name rather than a walk with no end.
void _checkJson(Object? value, String path, Set<Object> enclosing) {
  switch (value) {
    case null || bool() || String():
      return;
    case final int number:
      if (!_heldExactly(number)) {
        throw _notJson(path, 'no double holds $number exactly');
      }
    case final double number:
      if (!number.isFinite) {
        throw _notJson(path, '$number');
      }
    case JsonRepresentable() || List<Object?>() || Map<Object?, Object?>():
      if (!enclosing.add(value)) {
        throw _notJson(path, 'it holds itself');
      }
      switch (value) {
        case final JsonRepresentable typed:
          _checkJson(typed.toJson(), path, enclosing);
        case final List<Object?> list:
          for (var index = 0; index < list.length; index++) {
            _checkJson(list[index], '$path[$index]', enclosing);
          }
        case final Map<Object?, Object?> map:
          for (final MapEntry<Object?, Object?> entry in map.entries) {
            final Object? key = entry.key;
            if (key is! String) {
              throw _notJson(path, 'its key $key is not text');
            }
            _checkJson(entry.value, '$path.$key', enclosing);
          }
      }
      enclosing.remove(value);
    default:
      throw _notJson(path, '${value.runtimeType}');
  }
}

/// 2^53: a double holds every whole number from minus this to this exactly.
const int _wholeHeldExactly = 9007199254740992;

/// Whether a double holds [number] exactly, so that it reaches the engine as the app wrote it.
bool _heldExactly(int number) =>
    (number >= -_wholeHeldExactly && number <= _wholeHeldExactly) ||
    BigInt.from(number.toDouble()) == BigInt.from(number);

/// The refusal of the value at [path], for [reason].
InvalidParamsException _notJson(String path, String reason) {
  final String words = '$path is not JSON: $reason';
  return InvalidParamsException(words, message: words);
}

/// A point or size in two dimensions, which JSON carries as `[x, y]`.
final class Vec2 implements JsonRepresentable {
  /// The vector of the given components.
  const Vec2(this.x, this.y);

  /// The first component.
  final double x;

  /// The second component.
  final double y;

  @override
  List<double> toJson() => <double>[x, y];

  @override
  bool operator ==(Object other) =>
      other is Vec2 && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'Vec2(x: $x, y: $y)';
}

/// A point or size in three dimensions, which JSON carries as `[x, y, z]`.
final class Vec3 implements JsonRepresentable {
  /// The vector of the given components.
  const Vec3(this.x, this.y, this.z);

  /// The first component.
  final double x;

  /// The second component.
  final double y;

  /// The third component.
  final double z;

  @override
  List<double> toJson() => <double>[x, y, z];

  @override
  bool operator ==(Object other) =>
      other is Vec3 && other.x == x && other.y == y && other.z == z;

  @override
  int get hashCode => Object.hash(x, y, z);

  @override
  String toString() => 'Vec3(x: $x, y: $y, z: $z)';
}

/// A colour, which JSON carries either as its channels or as a hexadecimal string, the two ways
/// an engine reads one.
sealed class CraftColor implements JsonRepresentable {
  /// A colour, which is either [RgbColor] or [HexColor].
  const CraftColor();
}

/// A colour as red, green and blue, which JSON carries as `[red, green, blue]`.
final class RgbColor extends CraftColor {
  /// The colour of the given channels.
  const RgbColor(this.red, this.green, this.blue);

  /// The red channel, as the engine reads it.
  final double red;

  /// The green channel, as the engine reads it.
  final double green;

  /// The blue channel, as the engine reads it.
  final double blue;

  @override
  List<double> toJson() => <double>[red, green, blue];

  @override
  bool operator ==(Object other) =>
      other is RgbColor &&
      other.red == red &&
      other.green == green &&
      other.blue == blue;

  @override
  int get hashCode => Object.hash(red, green, blue);

  @override
  String toString() => 'RgbColor(red: $red, green: $green, blue: $blue)';
}

/// A colour as a hexadecimal string such as `"#ff8800"`, which JSON carries as that string.
final class HexColor extends CraftColor {
  /// The colour of the given hexadecimal string.
  const HexColor(this.value);

  /// The colour as the engine reads the string.
  final String value;

  @override
  String toJson() => value;

  @override
  bool operator ==(Object other) => other is HexColor && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'HexColor($value)';
}
