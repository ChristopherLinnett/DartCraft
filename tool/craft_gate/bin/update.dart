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
/// A run is stopped the way `bin/gate.dart` stops one: watched for the whole
/// of it by Ctrl-C, the ask a timeout or a supervising program sends, and
/// the ask of a closed terminal, ending the tool it has running through that
/// tool's own handle and then ending itself with a failure. Windows keeps
/// what Dart can watch there: Ctrl-C and the ask of a closed terminal.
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
