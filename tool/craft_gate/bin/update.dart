import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// Moves the repository in the current folder to another commit of its
/// parent, CraftBridge: `dart run craft_gate:update <craftbridge-commit>`.
/// The one command that does it, so the diff of a move is the pin, the
/// generated files, the package's version and its changelog.
///
/// A release's question to git has a deadline, and a git that could not be
/// ended at it is named and ends the program without waiting for it, since
/// its process would otherwise hold the program open for as long as it lives.
///
/// Ctrl-C is handed to the gate, as `bin/gate.dart` hands it.
Future<void> main(List<String> arguments) async {
  final shell = SystemShell();
  exitCode = await runUpdate(
    arguments,
    root: Directory.current,
    shell: shell,
    say: stdout.writeln,
    interrupts: ProcessSignal.sigint.watch(),
  );
  await shell.exitIfHeldOpen();
}
