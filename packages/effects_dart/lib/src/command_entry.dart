// The one entry every generated command and every generated step calls. It lives in a library the
// package does not export, so an app never sees it, while the generated files of this package
// import it.

import 'effects_engine.dart';
import 'run_step.dart';

/// The door the generated command facade runs its commands through, and makes its steps through.
///
/// Generated code calls it as `GeneratedCommandEntry.command(engine, id, params, extra: extra)`,
/// and a generated step as `GeneratedCommandEntry.step(id, params, extra: extra)`. It is
/// no member of `EffectsEngine`, nor of an extension on it, because Dart finds a member by its name
/// alone and the facade gives the engine a member for every namespace: the `command` namespace is
/// `engine.command`, so an entry of that name, or of any name a namespace may come to take, could not
/// be called beside it. A static member is reached through its class's name, which no namespace,
/// command or key the facade generates takes.
///
/// It is built on the engine's public `exec` and on `RunStep` alone, and `effects_dart.dart` does
/// not export this library: generated code imports it, an app does not get it.
abstract final class GeneratedCommandEntry {
  /// Runs the command [id] on [engine] with [params], the keys its typed parameters name, over
  /// [extra], the keys they do not cover, as an `exec`.
  ///
  /// A typed parameter that is `null` is one the caller left out, and is not sent. One that is
  /// `jsonNull` is kept, and is written as JSON `null` where the request is written, whether its
  /// key is required or optional: no method of the facade repeats that. A typed key replaces an
  /// [extra] one, so a typed value is never lost to a stray key.
  static Future<Object?> command(
    EffectsEngine engine,
    String id,
    Map<String, Object?> params, {
    Map<String, Object?> extra = const <String, Object?>{},
  }) => engine.exec(id, params: _given(params, extra));

  /// The step of the command [id] over [params] and [extra], for `EffectsEngine.run` or the
  /// engine's batch command: the keys [command] would send for the same arguments, joined the same
  /// way, with no call made.
  static RunStep step(
    String id,
    Map<String, Object?> params, {
    Map<String, Object?> extra = const <String, Object?>{},
  }) => RunStep(id, params: _given(params, extra));

  /// The keys a command is sent with: [extra], with every typed key that is not `null` over it.
  static Map<String, Object?> _given(
    Map<String, Object?> params,
    Map<String, Object?> extra,
  ) => <String, Object?>{
    ...extra,
    for (final MapEntry<String, Object?> typed in params.entries)
      if (typed.value != null) typed.key: typed.value,
  };
}
