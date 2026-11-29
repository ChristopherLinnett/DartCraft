// Runs the real restart of `editor_restart.dart` on a simulator or an emulator, by one command,
// from the example's folder:
//
//   dart run tool/run_editor_restart.dart -d <device>
//
// It builds and installs the app with no data of its own, taking away the one that is there, and
// starts it: the editor makes a project with media in it and saves it. It ends the app's process and starts it again, and the editor must
// reopen the project with its media present. Then it installs the app over itself, as an update
// does, and starts it once more: on iOS that gives the app's data another path, so no path the saved
// project names is there any more. It ends 0 only when all of it held, and uninstalls the app.
//
// The app is ended by the platform's own tools, by its name on this one device; no process is
// looked up, and none is signalled.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import '../integration_test/editor_samples.dart';
import 'editor_restart_lines.dart';

/// How long one start may take to tell what it did: an emulator on a busy machine takes minutes.
const Duration startLimit = Duration(minutes: 10);

/// The app's name on each platform, as its own project files give it.
const String androidApp =
    'io.github.christopherlinnett.effectsdart.effects_dart_example';
const String iosApp =
    'io.github.christopherlinnett.effectsdart.effectsDartExample';

/// The entry point the app is built from.
const String entryPoint = 'tool/editor_restart.dart';

/// A step of the driver that failed, with what its tool said.
final class ProofFailed implements Exception {
  const ProofFailed(this.words);

  final String words;

  @override
  String toString() => words;
}

/// Runs [tool] with [arguments] to its end, and answers what it wrote.
///
/// Throws a [ProofFailed] with what it said when it fails.
Future<String> run(String tool, List<String> arguments) async {
  final ProcessResult result = await Process.run(tool, arguments);
  if (result.exitCode != 0) {
    throw ProofFailed(
      '$tool ${arguments.join(' ')} ended ${result.exitCode}: '
      '${result.stdout}${result.stderr}',
    );
  }
  return '${result.stdout}';
}

/// A simulator or an emulator the app is run on.
abstract interface class Device {
  /// Builds the app.
  Future<void> build();

  /// Installs the app that was built, over the one that is there with its data when one is.
  Future<void> install();

  /// Starts the app.
  Future<void> start();

  /// Ends the app's process.
  Future<void> end();

  /// The lines the app has told, or none while it has told none.
  Future<List<String>> told();

  /// Takes the app and its data away.
  Future<void> uninstall();
}

final class Simulator implements Device {
  const Simulator(this.id);

  final String id;

  Future<String> _simctl(List<String> arguments) =>
      run('xcrun', <String>['simctl', ...arguments]);

  @override
  Future<void> build() => run('flutter', <String>[
    'build',
    'ios',
    '--simulator',
    '--debug',
    '-t',
    entryPoint,
  ]);

  @override
  Future<void> install() =>
      _simctl(<String>['install', id, 'build/ios/iphonesimulator/Runner.app']);

  @override
  Future<void> start() => _simctl(<String>['launch', id, iosApp]);

  @override
  Future<void> end() => _simctl(<String>['terminate', id, iosApp]);

  @override
  Future<List<String>> told() async {
    final String data = (await _simctl(<String>[
      'get_app_container',
      id,
      iosApp,
      'data',
    ])).trim();
    final File report = File('$data/Library/Application Support/$reportName');
    return report.existsSync() ? report.readAsLinesSync() : const <String>[];
  }

  @override
  Future<void> uninstall() => _simctl(<String>['uninstall', id, iosApp]);
}

final class Emulator implements Device {
  const Emulator(this.id);

  final String id;

  static String get _adb {
    final String? sdk = Platform.environment['ANDROID_HOME'];
    return sdk == null ? 'adb' : '$sdk/platform-tools/adb';
  }

  Future<String> _run(List<String> arguments) =>
      run(_adb, <String>['-s', id, ...arguments]);

  @override
  Future<void> build() =>
      run('flutter', <String>['build', 'apk', '--debug', '-t', entryPoint]);

  @override
  Future<void> install() => _run(<String>[
    'install',
    '-r',
    '-t',
    'build/app/outputs/flutter-apk/app-debug.apk',
  ]);

  @override
  Future<void> start() =>
      _run(<String>['shell', 'am', 'start', '-n', '$androidApp/.MainActivity']);

  @override
  Future<void> end() => _run(<String>['shell', 'am', 'force-stop', androidApp]);

  @override
  Future<List<String>> told() async {
    // The app's own files are read as the app, which a debug build lets adb do; a file that is not
    // there yet is an empty answer.
    final String report = await _run(<String>[
      'shell',
      'run-as $androidApp sh -c "cat files/$reportName 2>/dev/null || true"',
    ]);
    return const LineSplitter()
        .convert(report)
        .where((String line) => line.isNotEmpty)
        .toList();
  }

  @override
  Future<void> uninstall() => _run(<String>['uninstall', androidApp]);
}

/// The device [id] names, as `flutter devices` lists it.
Future<Device> deviceCalled(String id) async {
  final Object? listed = jsonDecode(
    await run('flutter', <String>['devices', '--machine']),
  );
  if (listed is List<Object?>) {
    for (final Object? device in listed) {
      if (device
          case {
            'id': final String listedId,
            'emulator': true,
            'targetPlatform': final String platform,
          }
          when listedId == id) {
        if (platform == 'ios') return Simulator(id);
        if (platform.startsWith('android')) return Emulator(id);
      }
    }
  }
  throw ProofFailed('flutter lists no simulator and no emulator called $id');
}

/// What start [number] of [device] told, counted from 1.
Future<Map<String, Object?>> startsAndTells(Device device, int number) async {
  await device.start();
  final Stopwatch waited = Stopwatch()..start();
  while (waited.elapsed < startLimit) {
    final List<String> lines = await device.told();
    if (lines.length >= number) {
      print('$proofWord start $number: ${lines[number - 1]}');
      final Object? report = jsonDecode(lines[number - 1]);
      if (report is Map<String, Object?>) return report;
    }
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  throw ProofFailed('start $number told nothing within $startLimit');
}

/// Throws a [ProofFailed] unless [report] says that its start did [step] and that the engine found
/// every file.
void expectTold(Map<String, Object?> report, String step) {
  if (report[failureKey] case final Object failure) {
    throw ProofFailed('the start failed: $failure');
  }
  if (report[stepKey] != step) {
    throw ProofFailed('the start told "${report[stepKey]}" and not "$step"');
  }
  final Object? media = report[mediaKey];
  if (jsonEncode(media) != jsonEncode(samples)) {
    throw ProofFailed('the media pane said $media and not $samples');
  }
  if (report[missingKey] case <Object?>[]) return;
  throw ProofFailed('the engine does not find ${report[missingKey]}');
}

Future<void> prove(Device device) async {
  try {
    await device.uninstall();
  } on ProofFailed {
    // There was no app to take away.
  }
  await device.install();
  final Map<String, Object?> made = await startsAndTells(device, 1);
  expectTold(made, madeStep);

  await device.end();
  final Map<String, Object?> reopened = await startsAndTells(device, 2);
  expectTold(reopened, reopenedStep);
  if (reopened[pidKey] == made[pidKey]) {
    throw ProofFailed('both starts were of process ${made[pidKey]}');
  }

  await device.end();
  await device.install();
  final Map<String, Object?> updated = await startsAndTells(device, 3);
  expectTold(updated, reopenedStep);
  print(
    '$proofWord after the update the project\'s folder is '
    '${updated[folderKey] == made[folderKey] ? 'the same' : 'another'}: '
    '${updated[folderKey]}',
  );
}

Future<void> main(List<String> arguments) async {
  if (arguments case <String>['-d', final String id]) {
    bool held = false;
    try {
      final Device device = await deviceCalled(id);
      await device.build();
      try {
        await prove(device);
        held = true;
      } finally {
        await device.uninstall();
      }
    } on ProofFailed catch (failure) {
      print('$proofWord FAIL $failure');
    }
    print('$proofWord ${held ? 'held' : 'FAILED'}');
    exit(held ? 0 : 1);
  }
  stderr.writeln('usage: dart run tool/run_editor_restart.dart -d <device>');
  exit(64);
}
