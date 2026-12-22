// The methods of the engine's method table this package sends, named once for the engine that sends
// them and for the document that watches them go by, and the envelope a command goes in. The
// generator writes the engine's tools and its command ids, and not its method table, so no
// generated constant holds these. It imports nothing, so `tool/record_sessions.dart`, which sends a
// session's commands to the parent's host command line as an `exec` sends them, runs on the plain
// Dart VM.

/// The methods of the engine's method table an `EffectsEngine` sends.
abstract final class EngineMethods {
  /// Runs one command.
  static const String exec = 'exec';

  /// Runs steps in order.
  static const String run = 'run';

  /// Lists a layer's properties.
  static const String props = 'props';

  /// Reads one property.
  static const String get = 'get';

  /// Sets one property.
  static const String set = 'set';

  /// Exports a composition, as a job.
  static const String export = 'export';

  /// Times a render.
  static const String timings = 'timings';

  /// Replays a repro script.
  static const String replay = 'replay';

  /// Opens a template as a live instance: answers the wrapper composition, the instance layer in it
  /// and the font warnings.
  static const String templateOpen = 'template.open';

  /// Sets a media control of an opened instance from a file, importing it in the same step.
  static const String templateSetMedia = 'template.setMedia';

  /// Renders a template to a file, as a job.
  static const String templateRender = 'template.render';

  /// The call that passes one line of the MCP transport, as a failure names it.
  static const String mcp = 'mcp';

  /// The methods that change nothing in the document: the bridge's own reads.
  ///
  /// Every other method may change it, one this package does not know yet included, so a document
  /// reads again after it.
  static const Set<String> reads = <String>{props, get, timings};
}

/// The key a command's id stands under in [commandEnvelope].
const String envelopeCommandKey = 'command';

/// The key a command's parameters stand under in [commandEnvelope].
const String envelopeParamsKey = 'params';

/// The envelope the engine reads a command in, [command]'s id under [envelopeCommandKey] and its
/// [params] under [envelopeParamsKey]: what an [EngineMethods.exec] sends, what each step of an
/// [EngineMethods.run] is, and what each step of the engine's own batch command is.
Map<String, Object?> commandEnvelope(String command, Object? params) =>
    <String, Object?>{envelopeCommandKey: command, envelopeParamsKey: params};
