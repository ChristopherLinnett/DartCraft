import 'dart:convert';
import 'dart:io';

/// What a captured run answers: the exit code beside what it printed.
final class RunResult {
  /// The run that ended with [exitCode], having printed [stdout] and
  /// [stderr].
  const RunResult(this.exitCode, this.stdout, this.stderr);

  /// How the process ended.
  final int exitCode;

  /// What it printed where the findings go.
  final String stdout;

  /// What it printed where its own progress and warnings go.
  final String stderr;
}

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

  /// Runs [executable] with [arguments] in [directory] holding its two
  /// streams apart, and answers both with the exit code.
  ///
  /// A tool whose verdict lives in what it prints is judged through this:
  /// the stage reads the tool's own lines, and shows them to whoever runs
  /// the gate, unchanged.
  Future<RunResult> capture(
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

  @override
  Future<RunResult> capture(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) async {
    final result = await Process.run(
      executable,
      arguments,
      workingDirectory: directory.path,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    return RunResult(
      result.exitCode,
      result.stdout as String,
      result.stderr as String,
    );
  }
}
