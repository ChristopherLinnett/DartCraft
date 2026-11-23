import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// Writes every generated file of the repository in the current folder:
/// `dart run craft_gate:generate`, the one thing that writes a generated file.
/// It takes no argument, because there is nothing to name: it runs every
/// generator the repository registers, and never one of them alone.
Future<void> main(List<String> arguments) async {
  exitCode = await runGenerate(
    arguments: arguments,
    root: Directory.current,
    shell: const SystemShell(),
    say: stdout.writeln,
  );
}
