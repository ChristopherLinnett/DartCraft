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
/// The gate a move or a release runs last is stopped as `bin/gate.dart` stops
/// a run: watched for that step by Ctrl-C, the ask a timeout or a supervising
/// program sends, and the ask of a closed terminal, it ends the tool it has
/// running through that tool's own handle, and the command ends with the gate
/// named as failed. Before that step none of them is watched, and each ends
/// the program at once. Windows keeps what Dart can watch there: Ctrl-C and
/// the ask of a closed terminal.
Future<void> main(List<String> arguments) async {
  final shell = SystemShell();
  exitCode = await runUpdate(
    arguments,
    root: Directory.current,
    shell: shell,
    say: stdout.writeln,
    interrupts: stopSignals(),
  );
  await shell.exitIfHeldOpen();
}
