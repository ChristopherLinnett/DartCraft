// Runs the real hot restart of `hot_restart.dart` on a device, by one command, from the example's
// folder:
//
//   dart run tool/run_hot_restart.dart -d <device> [succeed] [cancel] [ended]
//
// With no flavor named it proves every one. It drives `flutter run --machine`, the protocol Flutter
// gives a tool that runs an app: it asks for the full restart when the app says its export is
// under way, prints the proof's lines, and ends 0 only when every flavor ended `ok`. Nothing here
// asks which platform the device is.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'dart:io';

import 'hot_restart_lines.dart';
import 'machine_run.dart';

/// How long one flavor may take, its build included, before it counts as failed: an export on a
/// busy machine takes minutes, and nothing here is allowed to wait for good.
const Duration flavorLimit = Duration(minutes: 40);

Future<void> main(List<String> arguments) async {
  final int deviceFlag = arguments.indexOf('-d');
  if (deviceFlag < 0 || deviceFlag + 1 >= arguments.length) {
    stderr.writeln(
      'usage: dart run tool/run_hot_restart.dart -d <device> '
      '[${flavors.join('] [')}]',
    );
    exit(64);
  }
  final String device = arguments[deviceFlag + 1];
  final List<String> named = <String>[...arguments]
    ..removeRange(deviceFlag, deviceFlag + 2);
  final List<String> unknown = named
      .where((String flavor) => !flavors.contains(flavor))
      .toList();
  if (unknown.isNotEmpty) {
    stderr.writeln('no such flavor: ${unknown.join(', ')}');
    exit(64);
  }
  bool held = true;
  for (final String flavor in named.isEmpty ? flavors : named) {
    held = await _prove(device, flavor) && held;
  }
  print('$proofWord ${held ? 'all held' : 'FAILED'}');
  exit(held ? 0 : 1);
}

/// Runs one [flavor] on [device], and answers whether it ended `ok`.
Future<bool> _prove(String device, String flavor) {
  bool restarted = false;
  return proveOnDevice(
    device: device,
    target: 'tool/hot_restart.dart',
    defines: <String, String>{flavorDefine: flavor},
    label: flavor,
    failedLine: proofFailed,
    limit: flavorLimit,
    onLog: (String log, MachineRun run) {
      if (!log.contains(proofWord)) {
        return;
      }
      print(log.substring(log.indexOf(proofWord)));
      if (log.contains(restartNow) && !restarted) {
        restarted = true;
        run.restart();
      } else if (log.contains(proofDone)) {
        run.end(log.contains(proofHeld(flavor)));
      } else if (log.contains(proofFailed)) {
        run.end(false);
      }
    },
  );
}
