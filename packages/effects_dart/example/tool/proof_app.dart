// What the drivers of the background export proofs share, whatever the device is: the command line and the runs a
// proof is, one run of the app and its lines, and waiting for a condition on the device. It imports nothing of Flutter,
// since the drivers run on the plain Dart VM.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'dart:async';

import 'background_export_lines.dart';
import 'machine_run.dart';

/// How long one run may take, its build included, before it counts as failed.
const Duration runLimit = Duration(minutes: 40);

/// How long the app of a killed export is given to be gone once it has said it ends its process.
const Duration killLimit = Duration(seconds: 20);

/// Proves what the command line [arguments] asks [program] for, as [proveEach] does: each of [proofs] by one [run] of
/// the app of its flavor, or by the two a killed export is.
Future<int> proveBackgroundExports(
  List<String> arguments, {
  required String program,
  required List<String> proofs,
  required Future<bool> Function(String device, String flavor) run,
}) => proveEach(
  arguments,
  program: program,
  proofs: proofs,
  word: proofWord,
  prove: (String device, String proof) async => proof == killedProof
      ? await run(device, killFlavor) && await run(device, recoverFlavor)
      : await run(device, proof),
);

/// One run of the app of [flavor] on [device], built with [defines] beside its flavor, and whether it held, which
/// [drive] says once it has heard the app and done to the device what the proof asks.
Future<bool> runProofApp({
  required String device,
  required String flavor,
  Map<String, String> defines = const <String, String>{},
  required Future<bool> Function(ProofApp app, MachineRun run) drive,
}) async {
  final ProofApp app = ProofApp();
  Future<void>? driving;
  final bool held = await proveOnDevice(
    device: device,
    target: 'tool/background_export.dart',
    defines: <String, String>{flavorDefine: flavor, ...defines},
    label: flavor,
    failedLine: proofFailed,
    limit: runLimit,
    onLog: (String log, MachineRun run) {
      driving ??= drive(app, run).then(
        run.end,
        onError: (Object failure) {
          print('$proofFailed $flavor: $failure');
          run.end(false);
        },
      );
      app.hear(log);
    },
    onAppStop: (MachineRun run, Object? reason) {
      app.stopped();
      // The app of these two goes away by itself, and the driver weighs what it leaves.
      if (flavor != killFlavor && flavor != closedFlavor) {
        print('$proofFailed the app stopped: $reason');
        run.end(false);
      }
    },
  );
  app.over();
  // Whatever the driver was at is let end, so nothing of it reaches the device during the next run.
  await driving;
  return held;
}

/// Waits until [holds] answers `true`, within [within].
Future<bool> eventually(
  Future<bool> Function() holds, {
  Duration within = const Duration(seconds: 20),
}) async {
  final Stopwatch waited = Stopwatch()..start();
  while (waited.elapsed < within) {
    if (await holds()) {
      return true;
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  return false;
}

/// The app of one run, as the driver hears it.
final class ProofApp {
  final List<String> _lines = <String>[];
  final StreamController<String> _heard = StreamController<String>.broadcast(
    sync: true,
  );
  final Completer<void> _gone = Completer<void>();

  /// Hears [log], which is printed when it is a line of the proof.
  void hear(String log) {
    if (log.contains(proofWord)) {
      final String line = log.substring(log.indexOf(proofWord));
      print(line);
      _lines.add(line);
      _heard.add(line);
    }
  }

  /// The app's line that holds [words], said before or yet to be, [within] a time. Throws when the app
  /// says it failed, when the time has passed, and when the run is over without it.
  Future<String> says(String words, {Duration within = runLimit}) async {
    bool wanted(String line) =>
        line.contains(words) || line.contains(proofFailed);
    final String line =
        _lines.where(wanted).firstOrNull ??
        await _heard.stream
            .firstWhere(
              wanted,
              orElse: () => throw StateError('the app never said $words'),
            )
            .timeout(
              within,
              onTimeout: () =>
                  throw StateError('the app did not say $words in $within'),
            );
    return line.contains(proofFailed)
        ? throw StateError('the app said it failed')
        : line;
  }

  /// Waits until the app of a killed export has said that it ends its process, and has ended it. Throws when it does
  /// not: nothing else ends it.
  Future<void> endsItself() async {
    await says(ending, within: beforeGoing * 2);
    await gone.timeout(
      killLimit,
      onTimeout: () => throw StateError(
        'the app still runs $killLimit after it said it ends its process',
      ),
    );
  }

  /// Completes when Flutter says the app stopped.
  Future<void> get gone => _gone.future;

  /// The app stopped.
  void stopped() {
    if (!_gone.isCompleted) {
      _gone.complete();
    }
  }

  /// The run is over, and nothing more is heard.
  void over() => unawaited(_heard.close());
}
