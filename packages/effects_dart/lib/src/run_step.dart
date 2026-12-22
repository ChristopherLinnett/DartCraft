// One step of the engine's `run`, written in the envelope the engine reads a command in.

import 'package:dart_craft/dart_craft.dart';

import 'command_envelope.dart';

/// One step of an `EffectsEngine.run`: the id of a command and the parameters it takes.
///
/// It writes itself as the envelope the engine reads a command in, its id under `command` and its
/// parameters under `params`, which is what an `exec` sends, what each step of a `run` is, and
/// what each step of the engine's own batch command is, so a list of steps is passed to that
/// command as it is.
///
/// Each command of the facade has a typed step beside its call, a static method of its namespace's
/// class, which makes one from the keys the call is typed by: the same keys as the call, written
/// the same way, with no call made.
///
/// ```dart
/// await engine.run(<RunStep>[
///   LayerCommands.newTextStep(text: 'Hello', name: 'Title'),
///   const RunStep('a.command', params: <String, Object?>{'name': 'Title'}),
/// ]);
/// ```
///
/// A step made by hand, from a command's id and its parameters, is for a command no typed step
/// covers, and the two mix in one list.
final class RunStep implements JsonRepresentable {
  /// The step that runs [command] with [params].
  const RunStep(this.command, {this.params = const <String, Object?>{}});

  /// The id of the command, as the engine names it.
  final String command;

  /// The command's parameters: JSON, or values that are `JsonRepresentable`.
  final Map<String, Object?> params;

  /// The step as the engine takes it: the command's id and its parameters.
  @override
  Map<String, Object?> toJson() => commandEnvelope(command, params);
}
