import 'dart:async';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// Makes the built parent of a CraftBridge commit in the folder of built
/// parents, the commit `parent.yaml` pins when none is named:
/// `dart run craft_gate:parent build [<commit>] [--checkout <folder>]`.
///
/// Ctrl-C is watched rather than left to end the program at once, so an
/// interrupted build removes what it half wrote and gives its lock back.
/// A termination by SIGTERM or SIGHUP is watched the same way, and ends the
/// tool the build had started with it, through that tool's own handle: the
/// tool is ended before the lock is free, and what the tool started in turn is
/// the tool's to end. A tool that will not end is named, keeps the lock, and
/// ends the program without waiting for it, since its process would otherwise
/// hold the program open for as long as it lives.
Future<void> main(List<String> arguments) async {
  // A terminal that has closed fails every write to it, and that failure
  // would end the program with its tool running, its lock held and its
  // temporary folder standing: the run has more to do than to tell anyone.
  unawaited(stdout.done.then<void>((_) {}, onError: (Object _) {}));
  final shell = SystemShell();
  exitCode = await runParentBuild(
    arguments,
    root: Directory.current,
    shell: shell,
    say: stdout.writeln,
    interrupts: ProcessSignal.sigint.watch(),
    terminations: parentTerminations(),
  );
  await shell.exitIfHeldOpen();
}
