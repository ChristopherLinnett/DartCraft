import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// Checks every prerequisite of working on the Craft Dart repository in the
/// current folder and prints the exact fix for each one missing:
/// `dart run craft_gate:doctor`. It changes nothing on the machine.
Future<void> main(List<String> arguments) async {
  exitCode = await runDoctor(
    arguments: arguments,
    root: Directory.current,
    shell: const SystemShell(),
    say: stdout.writeln,
  );
}
