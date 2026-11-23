import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// Moves the repository in the current folder to another commit of its
/// parent, CraftBridge: `dart run craft_gate:update <craftbridge-commit>`.
/// The one command that does it, so the diff of a move is the pin, the
/// generated files, the package's version and its changelog.
Future<void> main(List<String> arguments) async {
  exitCode = await runUpdate(
    arguments,
    root: Directory.current,
    shell: const SystemShell(),
    say: stdout.writeln,
  );
}
