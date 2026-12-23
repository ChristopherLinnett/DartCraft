// The one value that means JSON `null` in a call, and the one place that writes it as such.

import 'package:dart_craft/dart_craft.dart';

/// The type of [jsonNull]: the one value that is sent as JSON `null`.
///
/// There is a single instance, [jsonNull], and an app never makes one.
final class JsonNull implements JsonRepresentable {
  const JsonNull._();

  /// What an encoder writes in its place: `null`, wherever the value stands in a call.
  @override
  Object? toJson() => null;

  @override
  String toString() => 'jsonNull';
}

/// JSON `null` as a value of a call.
///
/// A typed call leaves out every parameter that is Dart `null`, because for an optional key that
/// is what `null` means. A few keys of the engine take JSON `null` as an answer of their own, and
/// this is how a call sends one: it is written as `null` under its key, whether the key is
/// required or optional, and every other value is written as it was.
///
/// ```dart
/// // Point a Set Matte effect at no layer. The engine refuses the same call with no `value` at
/// // all as missing `value`, and an undo gives the layer back.
/// await engine.prop.set_(
///   layer: const ItemReference.number(28),
///   path: 'effects/#1/takeMatteFromLayer',
///   value: jsonNull,
/// );
/// ```
///
/// It takes the place of a value only where a typed parameter accepts any `Object`, and as a
/// value of `extra`, which holds `null` as JSON `null` already. Inside a list or a map an app
/// writes Dart `null`, which is `null` there too; a [jsonNull] put there, or handed to
/// `EffectsEngine.exec`, `run` or `RunStep` directly, is written as `null` as well, and is never
/// refused.
///
/// The engine decides where none is a value: it refuses it for a property that cannot hold none,
/// such as a scalar, with a [CommandFailedException] that names the command.
const JsonNull jsonNull = JsonNull._();
