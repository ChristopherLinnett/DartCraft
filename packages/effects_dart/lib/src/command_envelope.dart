// The envelope a command goes in, written with the keys of the engine's `exec`, which the generated
// method table holds. It imports that table alone, which imports nothing, so
// `tool/record_sessions.dart`, which sends a session's commands to the parent's host command line as
// an `exec` sends them, runs on the plain Dart VM.

import 'generated/engine_methods.dart';

/// The envelope the engine reads a command in, [command]'s id under [ExecMethodKeys.command] and
/// its [params] under [ExecMethodKeys.params]: what an [EngineMethods.exec] sends, what each step
/// of an [EngineMethods.run] is, and what each step of the engine's own batch command is.
Map<String, Object?> commandEnvelope(String command, Object? params) =>
    <String, Object?>{
      ExecMethodKeys.command: command,
      ExecMethodKeys.params: params,
    };
