// Runs the example editor's export-to-gallery integration tests on an iOS simulator, by one
// command, from the example's folder:
//
//   dart run tool/run_export_gallery.dart -d <simulator>
//
// The photo library's keeping cannot be answered from inside a test — the app asks the person, and
// a test is no person — so this driver grants the example's own keeping on the simulator between
// two runs, the way a person's first answer would stand:
//
//   xcrun simctl privacy <udid> grant photos-add <the example's id>
//
// The first run installs the app — a first install lays down the app's permissions and leaves none
// standing, so a grant before it would not hold — and every test that needs no keeping runs. The
// driver then grants the keeping and runs the file again, reported as JSON. Every test must have
// run: a test of the gallery that found the keeping not standing skips itself by name, and a skipped
// one here is the proof missing, not passed, so the driver ends 1 and says which. It also counts
// the movies in the simulator's own media folder before and after the second run, and asks that one
// more movie stands there than stood before: the gallery holding a movie is what the keeping is
// for, and the count is read from the simulator, not from the app's own word for it.
//
// The simulator is booted if it is shut, and shut down again at the end if this driver booted it; a
// simulator somebody else left open is left open. It ends 0 when every test ran and passed and a
// movie reached the gallery, 1 when one skipped, failed, or no movie arrived, and 64 on a command
// line it cannot take.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The example app's own id, which is what the keeping is granted to.
const String exampleApp =
    'io.github.christopherlinnett.effectsdart.effectsDartExample';

/// The test file of the editor's export, run twice: before the keeping stands, and after.
const List<String> exportFile = <String>['integration_test/export_test.dart'];

Future<void> main(List<String> arguments) async => exit(await run(arguments));

Future<int> run(List<String> arguments) async {
  if (arguments.length != 2 || arguments.first != '-d') {
    stderr.writeln('use: dart run tool/run_export_gallery.dart -d <simulator>');
    return 64;
  }
  final String? simulator = await resolve(arguments.last);
  if (simulator == null) {
    stderr.writeln('no simulator answers to ${arguments.last}');
    return 64;
  }
  final bool bootedHere = await boot(simulator);
  try {
    // Run one: the install, and everything that needs no keeping. The app is left installed —
    // an uninstalled app holds no permission to grant — and the export tests that do need the
    // keeping skip here, which is what the second run is for.
    final int first = await flutter(<String>[
      ...exportFile,
      '-d',
      simulator,
      '--no-uninstall',
    ]);
    if (first != 0) {
      stderr.writeln(
        'the installing run failed (flutter test answered $first)',
      );
      return 1;
    }
    final ProcessResult granted = await Process.run('xcrun', <String>[
      'simctl',
      'privacy',
      simulator,
      'grant',
      'photos-add',
      exampleApp,
    ]);
    if (granted.exitCode != 0) {
      stderr.writeln('the keeping could not be granted: ${granted.stderr}');
      return 1;
    }
    final int moviesBefore = await moviesInMedia(simulator);
    // Run two: the keeping now stands as a person's yes would leave it, and every test of the
    // gallery runs for real.
    final Report second = await flutterReported(<String>[
      ...exportFile,
      '-d',
      simulator,
      '-r',
      'json',
    ]);
    final int moviesAfter = await moviesInMedia(simulator);
    for (final String skipped in second.skipped) {
      stderr.writeln('the test «$skipped» skipped: the keeping did not stand');
    }
    if (second.failed > 0) {
      stderr.writeln('${second.failed} of the tests failed');
      return 1;
    }
    if (second.skipped.isNotEmpty) return 1;
    if (moviesAfter <= moviesBefore) {
      stderr.writeln(
        'the gallery holds no new movie: the photo library was asked but nothing arrived',
      );
      return 1;
    }
    stdout.writeln(
      'every test ran and passed, and ${moviesAfter - moviesBefore} movie '
      'reached the simulator’s gallery',
    );
    return 0;
  } finally {
    if (bootedHere) await shutdown(simulator);
  }
}

/// The UDID of the simulator the argument names, by UDID or by a name no second simulator shares;
/// null when none answers, or two do.
Future<String?> resolve(String wanted) async {
  final ProcessResult list = await Process.run('xcrun', <String>[
    'simctl',
    'list',
    'devices',
    '--json',
  ]);
  if (list.exitCode != 0) return null;
  final Map<String, Object?> devices =
      ((jsonDecode(list.stdout as String)! as Map<String, Object?>)['devices']!
          as Map<String, Object?>);
  final List<String> udids = <String>[
    for (final Object? section in devices.values)
      for (final Map<String, Object?> device
          in (section! as List<Object?>).cast<Map<String, Object?>>())
        if (device['name'] == wanted || device['udid'] == wanted)
          device['udid']! as String,
  ];
  return udids.length == 1 ? udids.single : null;
}

/// Boots [simulator] if it stands shut, waits for the boot, and answers whether this boot was
/// this driver's.
Future<bool> boot(String simulator) async {
  final ProcessResult state = await Process.run('xcrun', <String>[
    'simctl',
    'list',
    'devices',
    '--json',
  ]);
  final Map<String, Object?> devices =
      ((jsonDecode(state.stdout as String)! as Map<String, Object?>)['devices']!
          as Map<String, Object?>);
  final bool running = devices.values.any(
    (Object? section) =>
        (section! as List<Object?>).cast<Map<String, Object?>>().any(
          (Map<String, Object?> device) =>
              device['udid'] == simulator && device['state'] == 'Booted',
        ),
  );
  if (running) return false;
  final ProcessResult booted = await Process.run('xcrun', <String>[
    'simctl',
    'boot',
    simulator,
  ]);
  if (booted.exitCode != 0) {
    throw StateError('the simulator would not boot: ${booted.stderr}');
  }
  final ProcessResult ready = await Process.run('xcrun', <String>[
    'simctl',
    'bootstatus',
    simulator,
    '-b',
  ]);
  if (ready.exitCode != 0) {
    throw StateError('the simulator would not finish booting: ${ready.stderr}');
  }
  return true;
}

Future<void> shutdown(String simulator) async {
  await Process.run('xcrun', <String>['simctl', 'shutdown', simulator]);
}

/// What one run of the export tests answered: how many failed, and which skipped.
final class Report {
  Report(this.failed, this.skipped);

  final int failed;
  final List<String> skipped;
}

/// Runs `flutter test` over [args], printing what it prints, and answering its exit code.
Future<int> flutter(List<String> args) async {
  final ProcessResult result = await Process.run('flutter', <String>[
    'test',
    ...args,
  ]);
  stdout.write(result.stdout);
  stderr.write(result.stderr);
  return result.exitCode;
}

/// The same run of [flutter] reported as JSON, read into a [Report]. The lines
/// of `flutter test -r json` are one JSON object each; the testDone ones say how each test ended.
Future<Report> flutterReported(List<String> args) async {
  final Process process = await Process.start('flutter', <String>[
    'test',
    ...args,
  ]);
  final List<String> skipped = <String>[];
  int failed = 0;
  final Map<int, String> names = <int, String>{};
  final Future<void> read = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .forEach((String line) {
        Object? event;
        try {
          event = jsonDecode(line);
        } on FormatException {
          stdout.writeln(line);
          return;
        }
        if (event is! Map<String, Object?>) return;
        switch (event['type']) {
          case 'testStart':
            final Map<String, Object?> test =
                event['test']! as Map<String, Object?>;
            names[test['id']! as int] = test['name']! as String;
          case 'testDone':
            final int id = event['testID']! as int;
            final String name = names[id] ?? 'test $id';
            if (event['skipped'] == true) {
              skipped.add(name);
            } else if (event['result'] != 'success') {
              failed++;
              stderr.writeln('the test «$name» ${event['result']}');
            }
          default:
            if (event['type'] == 'print') {
              stdout.writeln(event['message']);
            }
        }
      });
  final Future<void> readErrors = process.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .forEach(stderr.writeln);
  // stderr is drained beside stdout and both are taken to their end before the exit code is
  // used: a pipe nobody reads fills, the writer waits on it, and a run still alive never answers
  // the exit its driver is waiting for.
  final int code = await process.exitCode;
  await read;
  await readErrors;
  if (code != 0) failed += 1;
  return Report(failed, skipped);
}

/// The movies standing in the simulator's own media folder — the photo library's shelf as the
/// Mac's disk holds it, not the app's word for what it put there. The library names what it
/// takes its own way (`IMG_0007.MP4` and its like), so every movie kind counts, in any case.
Future<int> moviesInMedia(String simulator) async {
  final Directory shelf = Directory(
    '${Platform.environment['HOME']}/Library/Developer/CoreSimulator/'
    'Devices/$simulator/data/Media/DCIM',
  );
  if (!shelf.existsSync()) {
    return 0;
  }
  const List<String> movies = <String>['.mp4', '.mov', '.m4v'];
  return shelf
      .listSync(recursive: true)
      .whereType<File>()
      .where(
        (File file) =>
            movies.any((String kind) => file.path.toLowerCase().endsWith(kind)),
      )
      .length;
}
