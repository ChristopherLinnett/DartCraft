import 'dart:convert';
import 'dart:io';

/// How the gate runs the tools it judges by, so a test can stand in for them.
abstract interface class Shell {
  /// Runs [executable] with [arguments] in [directory], its output going to
  /// the gate's own, and answers its exit code.
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory directory,
  });

  /// Runs [executable] with [arguments] in [directory] and answers what it
  /// printed, or null when it failed.
  Future<String?> read(
    String executable,
    List<String> arguments, {
    required Directory directory,
  });
}

/// The machine's own tools.
final class SystemShell implements Shell {
  /// The machine's own tools.
  const SystemShell();

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) async {
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: directory.path,
      mode: ProcessStartMode.inheritStdio,
    );
    return process.exitCode;
  }

  @override
  Future<String?> read(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) async {
    final result = await Process.run(
      executable,
      arguments,
      workingDirectory: directory.path,
      stdoutEncoding: utf8,
    );
    return result.exitCode == 0 ? result.stdout as String : null;
  }
}
