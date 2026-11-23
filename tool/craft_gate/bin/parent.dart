import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// Makes the built parent of a CraftBridge commit in the folder of built
/// parents, the commit `parent.yaml` pins when none is named:
/// `dart run craft_gate:parent build [<commit>] [--checkout <folder>]`.
///
/// Ctrl-C is watched rather than left to end the program at once, so an
/// interrupted build removes what it half wrote and gives its lock back.
Future<void> main(List<String> arguments) async {
  exitCode = await runParentBuild(
    arguments,
    root: Directory.current,
    shell: const SystemShell(),
    say: stdout.writeln,
    interrupts: ProcessSignal.sigint.watch(),
  );
}
