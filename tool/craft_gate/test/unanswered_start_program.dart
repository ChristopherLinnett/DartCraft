// The gate's own program in miniature, started by test/stop_signals_test.dart
// as it starts `bin/gate.dart`: a run of one stage that gives a tool back,
// whose start stands unanswered and may never answer, as a start of `simctl`
// that the machine does not answer stands. The first ask of a stop is heard
// as it ever was; the second, which comes while the run still waits for that
// start, ends the program at once and with a failure — no ask is owed a wait
// that may never end, and the program ending is the one end such a start
// leaves certain.

import 'dart:async';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// The one tool the stage gives back, and the only start that stands.
const givenBack = 'xcrun';

/// Starts every tool as the machine starts it but [givenBack], whose start
/// never answers: no handle comes, and none can be asked to end.
Future<Process> standAllBut(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Map<String, String>? environment,
  ProcessStartMode mode = ProcessStartMode.normal,
}) => executable == givenBack
    ? Completer<Process>().future
    : Process.start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        environment: environment,
        mode: mode,
      );

Future<void> main() async {
  final outcome = await runGateStages(
    ['stand'],
    root: Directory.current,
    shell: SystemShell(starter: standAllBut),
    say: print,
    interrupts: stopSignals(),
    stages: [
      Stage('stand', 'a tool it gives back whose start does not answer', (
        gate,
      ) async {
        await gate.shell.giveBack(
          givenBack,
          ['simctl', 'list'],
          directory: Directory.current,
          timeout: const Duration(minutes: 1),
        );
        return false;
      }),
    ],
  );
  exitCode = outcome.code;
}
