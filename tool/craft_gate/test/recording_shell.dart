import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// A [Shell] that records every command it is asked to run and answers what a
/// test scripts, so a test can see that a rule stopped the tools from running.
/// Git is left to the machine's own: the gate asks git which files a tree
/// holds, and a stand-in for that would be the test agreeing with itself.
final class RecordingShell implements Shell {
  /// A shell that answers [exitCodeOf], or 0 for everything, and records.
  RecordingShell({this.exitCodeOf});

  /// The exit code to answer a command with, by what it was.
  final int Function(
    String executable,
    List<String> arguments,
    Directory directory,
  )?
  exitCodeOf;

  /// Every command asked for, in order, with the folder it was asked to run in.
  final List<({String command, Directory directory})> ran = [];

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
}
