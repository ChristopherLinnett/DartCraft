import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// Runs the gate over the repository in the current folder:
/// `dart run craft_gate:gate [stage…]`, every stage when none is named.
Future<void> main(List<String> arguments) async {
  exitCode = await runGate(
    arguments,
    root: Directory.current,
    shell: const SystemShell(),
    say: stdout.writeln,
  );
}
