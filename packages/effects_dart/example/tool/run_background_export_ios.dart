// Runs the proof of `background_export.dart` on an iOS simulator, by one command, from the example's folder:
//
//   dart run tool/run_background_export_ios.dart -d <simulator> [finish] [killed]
//
// With none named it proves both. It drives `flutter run --machine` as `run_background_export.dart` does, and
// the simulator through `xcrun simctl`. In both the app asks the system for its task, which the system refuses on every
// simulator, and the driver reads the refusal, since an app that asked for nothing would look the same otherwise.
// `finish`: the app starts an export, the driver sends the app to the background by opening another app over it, and
// the app says the export wrote every frame and that it was in the background when it ended. `killed` is two runs: the
// first ends its own process while the export has rendered part of its files, and the second starts the engine again,
// finds that the engine's journal removed the folder they were rendered in, is offered the export again, and takes the
// offer up. What a simulator does not do, and so what these runs do not hold, is in `AGENTS.md` (§12). It ends 0 only
// when every proof held.

import 'dart:async';
import 'dart:io';

import 'background_export_lines.dart';
import 'proof_app.dart';

/// The proofs of an iOS run, in the order a run with none named makes them: the ones of
/// `background_export_lines.dart` that need no notification, no service and no restart of the Dart.
const List<String> iosProofs = <String>[finishFlavor, killedProof];

/// The seconds of the composition [finishFlavor] exports on a simulator. A simulator gives no continued processing
/// task, so the engine's own grace, under half a minute, is all that keeps the export going once another app covers
/// this one: the 40 seconds of the other driver's could take longer than that. A much shorter one is written on a
/// fast Mac before the other app is in front, and proves nothing of the background.
const int simulatorSeconds = 30;

/// What every simulator refuses the request for a continued processing task with, so what the app of a run says when
/// it has asked for one: unavailable.
const String simulatorRefusal = 'BGTaskSchedulerErrorDomain 1';

/// The app whose coming to the front sends the example to the background: it is on every simulator.
const String coverApp = 'com.apple.Preferences';

Future<void> main(List<String> arguments) async => exit(
  await proveBackgroundExports(
    arguments,
    program: 'tool/run_background_export_ios.dart',
    proofs: iosProofs,
    run: (String simulator, String flavor) => runProofApp(
      device: simulator,
      flavor: flavor,
      defines: <String, String>{
        if (flavor == finishFlavor) secondsDefine: '$simulatorSeconds',
      },
      drive: (ProofApp app, _) => _drive(simulator, flavor, app),
    ),
  ),
);

/// Opens [app] on [simulator], which puts whatever was in front of it in the background.
Future<void> _cover(String simulator, String app) async {
  final ProcessResult result = await Process.run('xcrun', <String>[
    'simctl',
    'launch',
    simulator,
    app,
  ]);
  if (result.exitCode != 0) {
    throw StateError('simctl could not open $app: ${result.stderr}');
  }
}

/// Drives the run of [flavor], whose [app] says how far it is, and answers whether it held.
Future<bool> _drive(String simulator, String flavor, ProofApp app) async {
  if (flavor != recoverFlavor) {
    final String started = await app.says(underWay);
    if (!started.contains('$systemTask$simulatorRefusal')) {
      throw StateError(
        'the system did not refuse the app a task as a simulator does',
      );
    }
    await _cover(simulator, coverApp);
  }
  if (flavor == killFlavor) {
    await app.endsItself();
    return true;
  }
  return (await app.says(proofDone)).contains(proofHeld(flavor));
}
