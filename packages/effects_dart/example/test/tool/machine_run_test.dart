import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/machine_run.dart';

void main() {
  late Directory scratch;
  setUp(() => scratch = Directory.systemTemp.createTempSync('machine_run-'));
  tearDown(() => scratch.deleteSync(recursive: true));

  /// A stand-in for `flutter`, which does what the shell [script] says. It asks the system for an
  /// alarm before it starts and keeps it, so it ends by itself within the alarm whatever it waits for.
  String standIn(String script) {
    final File program = File('${scratch.path}/flutter')
      ..writeAsStringSync(
        '#!/usr/bin/perl\n'
        'alarm 20;\n'
        'exec "/bin/sh", "-c", do { local \$/; <DATA> }, "flutter", @ARGV;\n'
        '__DATA__\n'
        '$script\n',
      );
    final ProcessResult made = Process.runSync('chmod', <String>[
      '+x',
      program.path,
    ]);
    expect(made.exitCode, 0);
    return program.path;
  }

  const String started =
      'echo \'[{"event":"app.start","params":{"appId":"one"}}]\'';
  const String stopped =
      'echo \'[{"event":"app.stop","params":{"error":"gone"}}]\'';

  String said(String line) =>
      'echo \'[{"event":"app.log","params":{"log":"$line"}}]\'';

  // As long as the stand-in itself runs at most.
  const Duration limit = Duration(seconds: 20);

  Future<bool> prove(
    String script, {
    void Function(String log, MachineRun run)? onLog,
    void Function(MachineRun run, Object? reason)? onAppStop,
  }) => proveOnDevice(
    device: 'emulator-1',
    target: 'tool/app.dart',
    defines: const <String, String>{'flavor': 'one'},
    label: 'one',
    failedLine: 'FAIL',
    limit: limit,
    onLog: onLog ?? (String log, MachineRun run) {},
    onAppStop: onAppStop,
    flutter: standIn(script),
  );

  test('a command line names the device and the proofs, each is made whatever '
      'the ones before it came to, and all of them have to hold', () async {
    for (final (String line, List<String> made, int code)
        in <(String, List<String>, int)>[
          ('-d one', <String>['one a', 'one b', 'one c'], 0),
          ('c -d one a', <String>['one c', 'one a'], 0),
          ('-d no', <String>['no a', 'no b', 'no c'], 1),
          ('-d no b a', <String>['no b', 'no a'], 1),
          ('-d no a', <String>['no a'], 0),
          ('', <String>[], 64),
          ('a b', <String>[], 64),
          ('a -d', <String>[], 64),
          ('-d one a d', <String>[], 64),
        ]) {
      final List<String> seen = <String>[];
      final int answered = await proveEach(
        line.split(' ').where((String word) => word.isNotEmpty).toList(),
        program: 'tool/app.dart',
        proofs: const <String>['a', 'b', 'c'],
        word: 'PROOF',
        prove: (String device, String proof) async {
          seen.add('$device $proof');
          return device == 'one' || proof != 'b';
        },
      );
      expect(seen, made, reason: line);
      expect(answered, code, reason: line);
    }
  });

  test('the run is told the device, the target and the defines, and what the '
      'app prints is heard, as an event or as a plain line', () async {
    final List<String> heard = <String>[];
    await prove(
      'echo "\$@"\n$started\n${said('an event')}\necho a plain line\necho "[no message"',
      onLog: (String log, MachineRun run) => heard.add(log),
    );
    expect(heard, <String>[
      'run --machine -d emulator-1 -t tool/app.dart --dart-define=flavor=one',
      'an event',
      'a plain line',
      '[no message',
    ]);
  });

  test(
    'what a run printed last is heard though the run has ended by itself, and '
    'its last line ends the proof as it says',
    () async {
      final List<String> heard = <String>[];
      expect(
        await prove(
          // The line comes after the run itself has ended, from a program that still holds its output.
          '$started\n(sleep 0.3; ${said('last')}) &\nexit 0',
          onLog: (String log, MachineRun run) {
            heard.add(log);
            run.end(log == 'last');
          },
        ),
        isTrue,
      );
      expect(heard, <String>['last']);
    },
  );

  test(
    'a run that has ended is not waited for past the bound by a program that '
    'holds its output',
    () async {
      final Stopwatch waited = Stopwatch()..start();
      expect(await prove('$started\nsleep 15 &\nexit 0'), isFalse);
      expect(
        waited.elapsed,
        lessThan(drainLimit + const Duration(seconds: 6)),
        reason: 'the wait for what the run printed is bounded',
      );
      expect(waited.elapsed, greaterThanOrEqualTo(drainLimit));
    },
  );

  test('a run ends as its proof says, once, and one that ends by itself before '
      'that did not hold', () async {
    for (final bool says in <bool>[true, false]) {
      expect(
        await prove(
          '$started\n${said('done')}\nread line',
          onLog: (String log, MachineRun run) {
            run.end(says);
            run.end(!says);
          },
        ),
        says,
      );
    }
    final Stopwatch waited = Stopwatch()..start();
    expect(await prove(started), isFalse);
    expect(waited.elapsed, lessThan(limit), reason: 'not the limit ended it');
  });

  test('a run that was started is asked to stop its app, and one that takes no '
      'more input is not asked in vain', () async {
    final File asked = File('${scratch.path}/asked');
    expect(
      await prove(
        '$started\n${said('done')}\nread line\necho "\$line" > "${asked.path}"',
        onLog: (String log, MachineRun run) => run.end(true),
      ),
      isTrue,
    );
    expect(
      asked.readAsStringSync().trim(),
      '[{"id":0,"method":"app.stop","params":{"appId":"one"}}]',
    );
    // Its input is closed before it says it is done, so every write to it fails.
    expect(
      await prove(
        'exec 0<&-\n$started\n${said('done')}\nsleep 1',
        onLog: (String log, MachineRun run) {
          run.restart();
          run.end(true);
        },
      ),
      isTrue,
    );
  });

  test('a restart is asked for as a full one', () async {
    final File asked = File('${scratch.path}/asked');
    await prove(
      '$started\n${said('restart')}\nread line\necho "\$line" > "${asked.path}"\n${said('done')}\nread line',
      onLog: (String log, MachineRun run) =>
          log == 'restart' ? run.restart() : run.end(true),
    );
    expect(
      asked.readAsStringSync().trim(),
      '[{"id":0,"method":"app.restart","params":{"appId":"one",'
      '"fullRestart":true,"pause":false,"reason":"manual"}}]',
    );
  });

  test('an app that stops fails the run, unless what drives it says '
      'otherwise', () async {
    expect(await prove('$started\n$stopped\nread line'), isFalse);
    Object? reason;
    expect(
      await prove(
        '$started\n$stopped\nread line',
        onAppStop: (MachineRun run, Object? why) {
          reason = why;
          run.end(true);
        },
      ),
      isTrue,
    );
    expect(reason, 'gone');
    // Flutter goes with its app, and what drives the run still has to read what the app left.
    expect(
      await prove(
        '$started\n$stopped',
        onAppStop: (MachineRun run, Object? why) => unawaited(
          Future<void>.delayed(const Duration(seconds: 1), () => run.end(true)),
        ),
      ),
      isTrue,
    );
  });
}
