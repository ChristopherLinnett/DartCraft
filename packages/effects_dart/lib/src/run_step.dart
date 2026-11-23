// One step of the engine's `run`.

/// One step of an `EffectsEngine.run`: the id of a command and the parameters it takes.
final class RunStep {
  /// The step that runs [command] with [params].
  const RunStep(this.command, {this.params = const <String, Object?>{}});

  /// The id of the command, as the engine names it.
  final String command;

  /// The command's parameters: JSON, or values that are `JsonRepresentable`.
  final Map<String, Object?> params;
}
