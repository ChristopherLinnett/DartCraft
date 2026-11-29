import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:craft_gate/src/foreign_processes.dart';

/// Holds the Dart code of the repository in the current folder to the process
/// rule: `dart run craft_gate:foreign_processes`, which the gate's `analyze`
/// stage runs; see [runForeignProcesses].
///
/// It is a program of its own so that only it loads the analyzer's library,
/// which takes a gigabyte of memory to read a repository with.
Future<void> main(List<String> arguments) async {
  exitCode = await runForeignProcesses(
    arguments: arguments,
    root: Directory.current,
    shell: SystemShell(),
    say: stdout.writeln,
  );
}
