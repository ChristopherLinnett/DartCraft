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
///
/// A command is always an executable and a list of words, never a string a
/// shell would split, so what a test records is exactly what would have run.
abstract interface class Shell {
  /// Runs [executable] with [arguments] in [directory], its output going to
  /// the gate's own, and answers its exit code. Each entry of [environment]
  /// is added to the variables the process itself has, or stands in place of
  /// the one of its name.
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
  });

  /// Runs [executable] with [arguments] in [directory] and answers what it
  /// printed, or null when it failed or could not start: a tool that is not
  /// on the machine answers as one that failed.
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
    Map<String, String>? environment,
  }) async {
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: directory.path,
      environment: environment,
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
    final ProcessResult result;
    try {
      result = await Process.run(
        executable,
        arguments,
        workingDirectory: directory.path,
        stdoutEncoding: utf8,
      );
    } on ProcessException {
      return null;
    }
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
