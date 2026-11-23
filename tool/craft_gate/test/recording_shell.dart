import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// A [Shell] that records every command it is asked to run or capture and
/// answers what a test scripts, so a test can see that a rule stopped the
/// tools from running. Git is left to the machine's own: the gate asks git
/// which files a tree holds, and a stand-in for that would be the test
/// agreeing with itself.
final class RecordingShell implements Shell {
  /// A shell whose runs answer as [exitCodeOf] scripts them and whose
  /// captures answer as [captureOf] scripts them, each defaulting to a clean
  /// zero, and which records both.
  RecordingShell({this.exitCodeOf, this.captureOf});

  /// The exit code to answer a command with, by what it was.
  final int Function(
    String executable,
    List<String> arguments,
    Directory directory,
  )?
  exitCodeOf;

  /// What a [Shell.capture] of this command line answers.
  final RunResult Function(
    String executable,
    List<String> arguments,
    Directory directory,
  )?
  captureOf;

  /// Every command asked to run, in order, with the folder it was asked to
  /// run in.
  final List<({String command, Directory directory})> ran = [];

  /// Every command asked to be captured, in the same shape.
  final List<({String command, Directory directory})> captured = [];

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) async {
    ran.add((
      command: '$executable ${arguments.join(' ')}',
      directory: directory,
    ));
    return exitCodeOf?.call(executable, arguments, directory) ?? 0;
  }

  @override
  Future<String?> read(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) => const SystemShell().read(executable, arguments, directory: directory);

  @override
  Future<RunResult> capture(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) async {
    captured.add((
      command: '$executable ${arguments.join(' ')}',
      directory: directory,
    ));
    return captureOf?.call(executable, arguments, directory) ??
        const RunResult(0, '', '');
  }
}
