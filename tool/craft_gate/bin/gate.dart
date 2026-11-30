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
/// Ctrl-C is watched only by a stage that has something to give back, the
/// `ios` stage's simulator, for as long as it does; everywhere else it ends
/// the program at once.
Future<void> main(List<String> arguments) async {
  final shell = SystemShell();
  exitCode = await runGate(
    arguments,
    root: Directory.current,
    shell: shell,
    say: stdout.writeln,
    interrupts: ProcessSignal.sigint.watch(),
  );
  await shell.exitIfHeldOpen();
}
