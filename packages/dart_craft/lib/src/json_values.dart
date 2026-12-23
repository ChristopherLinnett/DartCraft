// The JSON a call is made of: the one check that a value is JSON, the one writer of the bytes that
// cross, and the typed values that write themselves as JSON.

import 'dart:convert';
import 'dart:typed_data';

import 'craft_exception.dart';

/// A value that is passed to an engine as JSON: not JSON itself, but knowing how to write itself
/// as it.
///
/// [checkJson] accepts such a value by asking it, and [encodeJson] writes one that stands in the
/// parameters of a call by calling this same method on it.
abstract interface class JsonRepresentable {
  /// The value as the engine takes it: data made of JSON alone, which [encodeJson] writes.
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
/// a map or a typed value that holds itself, which no JSON can write, and a value nested more than
/// 512 levels deep, among them a typed value that answers a new typed value each time it is asked,
/// which no walk would reach the end of: what is sent must be exactly what an engine reads.
///
/// A [JsonRepresentable] is accepted by asking it to write itself, and the JSON it writes is
/// checked in its place.
///
/// A value that is not JSON is refused with an [InvalidParamsException] naming where it sits:
/// [path] is the value's name among a call's parameters, and a value inside another is named
/// through it — `params.points[2].x` — so the refusal says which value to fix.
void checkJson(Object? value, {String path = 'params'}) =>
    _asWritten(value, path, Set<Object>.identity());

/// The one writer of the JSON that crosses to an engine: [value] as UTF-8 JSON text, checked as
/// [checkJson] checks it, with the same refusal and the same [path].
///
/// **A whole number is written whole**, with no decimal point and no exponent, whether an [int] or
/// a [double] holds it: `3.0` is written `3`, and `[1.0, 2.0, 2.5]` as `[1,2,2.5]`. An engine
/// may read an id, a count or an index only as an integer, and `3.0` is none to it then, while a
/// number written whole answers every call that reads its parameter as a real one too. This is the
/// rule the parent's own Kotlin and Swift writers hold, so a value reaches the engine as the same
/// text from every platform. In full:
///
/// - an [int] is written as it is;
/// - a [double] that is whole and no further from zero than 9.0e18 is written as the whole number
///   it is, every digit of it (`1e17` is `100000000000000000`, and `-0.0` is `0`);
/// - any other [double], one with a fraction or one beyond 9.0e18, is written as `dart:convert`
///   writes a double, which is a real number to an engine (`2.5`, `1e+22`);
/// - NaN and the infinities are refused, as [checkJson] refuses them.
///
/// A [JsonRepresentable] is written as what it says it is, by the same rule. Every caller that
/// sends JSON to an engine writes it with this, so no caller, and no method generated from the
/// parent, has to hold a whole number in an [int] to be read as one.
Uint8List encodeJson(Object? value, {String path = 'params'}) {
  final List<int> bytes = _utf8Json.convert(
    _asWritten(value, path, Set<Object>.identity()),
  );
  return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
}

final JsonUtf8Encoder _utf8Json = JsonUtf8Encoder();

/// The furthest from zero a whole [double] is written whole. An [int] holds every whole number to
/// this and a little beyond, and the parent's Kotlin writer draws its line at this same number.
const double _writtenWhole = 9.0e18;

/// [value] at [path] as it is written: the same JSON, with each typed value replaced by what it
/// says it is and each whole [double] by the [int] of the same number, so that `dart:convert`
/// writes it whole. Refuses what is not JSON, as [checkJson] documents.
///
/// [enclosing] holds the lists, maps and typed values the walk is inside of, by identity, so a
/// value met again among its own contents is a cycle refused by name rather than a walk with no
/// end.
Object? _asWritten(Object? value, String path, Set<Object> enclosing) {
  switch (value) {
    case null || bool() || String():
      return value;
    case final int number:
      if (!_heldExactly(number)) {
        throw _notJson(path, 'no double holds $number exactly');
      }
      return number;
    case final double number:
      if (!number.isFinite) {
        throw _notJson(path, '$number');
      }
      return number == number.truncateToDouble() &&
              number.abs() <= _writtenWhole
          ? number.toInt()
          : number;
    case final JsonRepresentable typed:
      return _inside(
        typed,
        path,
        enclosing,
        () => _asWritten(typed.toJson(), path, enclosing),
      );
    case final List<Object?> list:
      return _inside(
        list,
        path,
        enclosing,
        () => <Object?>[
          for (var index = 0; index < list.length; index++)
            _asWritten(list[index], '$path[$index]', enclosing),
        ],
      );
    case final Map<Object?, Object?> map:
      return _inside(map, path, enclosing, () {
        final written = <String, Object?>{};
        for (final MapEntry<Object?, Object?> entry in map.entries) {
          final Object? key = entry.key;
          if (key is! String) {
            throw _notJson(path, 'its key $key is not text');
          }
          written[key] = _asWritten(entry.value, '$path.$key', enclosing);
        }
        return written;
      });
    default:
      throw _notJson(path, '${value.runtimeType}');
  }
}

/// The most levels the walk goes down. Identity finds a value that holds itself but not one that
/// answers a new value each time, so depth is what ends that walk, with a refusal that names its
/// place before the stack ends it with an error no app can read: the walk overflowed Dart's stack
/// between 1,000 and 5,000 levels. An engine's own JSON reader stops at 128, so nothing it would
/// read is refused here.
const int _deepestWritten = 512;

/// What [write] makes of the contents of [holder], which sits at [path]: a holder the walk is
/// already inside of holds itself, and is refused rather than walked again, and one deeper than
/// [_deepestWritten] is refused too.
Object? _inside(
  Object holder,
  String path,
  Set<Object> enclosing,
  Object? Function() write,
) {
  if (!enclosing.add(holder)) {
    throw _notJson(path, 'it holds itself');
  }
  if (enclosing.length > _deepestWritten) {
    throw _notJson(path, 'it is nested more than $_deepestWritten levels deep');
  }
  final Object? written = write();
  enclosing.remove(holder);
  return written;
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
