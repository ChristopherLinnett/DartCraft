import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// Runs the gate over the repository in the current folder:
/// `dart run craft_gate:gate [stage…]`, every stage when none is named.
///
/// Some of what the `ios` stage asks of a tool has a deadline, and a tool that
/// could not be ended at it is named and ends the program without waiting for
/// it, since its process would otherwise hold the program open for as long as
/// it lives.
///
/// A run is stopped by being watched for the whole of it: Ctrl-C, the ask a
/// timeout or a supervising program sends, and the ask of a closed terminal
/// all reach the run, which ends the tool it has running through that tool's
/// own handle and then ends itself with a failure. Windows keeps what Dart
/// can watch there: Ctrl-C and the ask of a closed terminal, so the ask a
/// timeout or a supervising program sends keeps its default on Windows, where
/// a run it stops falls to it as programs do when nothing watches.
Future<void> main(List<String> arguments) async {
  final shell = SystemShell();
  exitCode = await runGate(
    arguments,
    root: Directory.current,
    shell: shell,
    say: stdout.writeln,
    interrupts: stopSignals(),
  );
  await shell.exitIfHeldOpen();
}
