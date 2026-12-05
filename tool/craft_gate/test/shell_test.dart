import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'stuck_process.dart';

/// A program of its own that makes one timed run of the script it is handed,
/// so a test can read that program's output as whoever runs the gate does.
const _timedRun = r'''
import 'dart:async';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

Future<void> main(List<String> arguments) async {
  try {
    final code = await SystemShell().run(
      'sh',
      ['-c', arguments[0]],
      directory: Directory.current,
      timeout: Duration(seconds: int.parse(arguments[1])),
    );
    stdout.writeln('ended $code');
  } on TimeoutException {
    stdout.writeln('timed out');
  }
}
''';

/// A helper that stands for what a tool leaves running: it holds the output
/// of whatever started it until the test creates `release` in its folder, and
/// ends itself some fifteen seconds after it started when nothing does, so no
/// test needs a process number to be rid of it. It writes `ended` as it goes.
const _helper =
    r'(n=0; while [ ! -e release ] && [ $n -lt 150 ]; do sleep 0.1; '
    r'n=$((n+1)); done; echo done > ended) &';

/// A tool that waits until the test creates `go` in its folder, and then
/// says `given` and ends; it ends by itself some fifteen seconds after it
/// started when nothing does, so no test needs a process number to be rid of
/// it. A test holds by this, and not by how long the tool takes, that the
/// tool is still at work when the test acts on it.
const _waitsForGo =
    r'n=0; while [ ! -e go ] && [ $n -lt 150 ]; do sleep 0.1; '
    r'n=$((n+1)); done; echo given';

/// A tool of the machine's that is started through the shell's own starter,
/// recorded, so a test reads what the shell asked and what became of the
/// process it was given.
final class _Recorded {
  /// The mode each tool was started in.
  final modes = <ProcessStartMode>[];

  /// The handle each tool's start answered.
  final processes = <Process>[];

  /// The shell's way of starting a tool, in the shape it takes.
  Future<Process> start(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    ProcessStartMode mode = ProcessStartMode.normal,
  }) async {
    modes.add(mode);
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
      mode: mode,
    );
    processes.add(process);
    return process;
  }
}

/// How long a test reads the output of a program that made a timed run before
/// it fails, by name, as held open: past the life of every stand-in, so a
/// read the stand-ins hold ends before it, and the test says what held it.
const _readBound = Duration(seconds: 60);

/// Matches what a timed run of [executable] throws when its tool outlived
/// [limit] and was ended.
Matcher _endedAtTheLimit(String executable, Duration limit) =>
    isA<ToolTimedOut>()
        .having((e) => e.message, 'message', '$executable did not end')
        .having((e) => e.duration, 'limit', limit)
        .having((e) => e.left, 'left', isA<ToolGone>());

/// Waits until [condition] holds, polling, so a test leans on what happened
/// and never on how long the machine took to make it happen.
Future<bool> _eventually(bool Function() condition) async {
  for (var wait = 0; wait < 300; wait++) {
    if (condition()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return condition();
}

void main() {
  group('a run with a time limit', () {
    late Directory folder;
    setUp(
      () => folder = Directory.systemTemp.createTempSync('craft-gate-shell'),
    );
    tearDown(() => folder.deleteSync(recursive: true));

    /// Releases the helper of a test and waits for it to end, which it does
    /// by itself within a moment of being released.
    Future<void> release() async {
      File(p.join(folder.path, 'release')).writeAsStringSync('');
      await _eventually(() => File(p.join(folder.path, 'ended')).existsSync());
    }

    bool exists(String name) => File(p.join(folder.path, name)).existsSync();

    /// Runs [script] in [_timedRun] and reads its output to its end, as a
    /// pipe's reader does, which a process still holding the pipe would hold.
    Future<ProcessResult> readToItsEnd(String script, int seconds) async {
      final program = File(p.join(folder.path, 'timed_run.dart'))
        ..writeAsStringSync(_timedRun);
      final config = await Isolate.packageConfig;
      return Process.run(Platform.resolvedExecutable, [
        '--packages=${config!.toFilePath()}',
        program.path,
        script,
        '$seconds',
      ], workingDirectory: folder.path).timeout(
        _readBound,
        onTimeout: () => fail(
          'the output of a program that made a timed run was still held open '
          'after ${_readBound.inSeconds} s',
        ),
      );
    }

    test('answers the exit code of a process that ends in time', () async {
      expect(
        await SystemShell().run(
          'sh',
          ['-c', 'exit 3'],
          directory: folder,
          timeout: const Duration(seconds: 30),
        ),
        3,
      );
    });

    test('with no limit lets the tool write where the gate does', () async {
      final recorded = _Recorded();
      final shell = SystemShell(starter: recorded.start);
      await shell.run('sh', ['-c', 'exit 0'], directory: folder);
      await shell.run(
        'sh',
        ['-c', 'exit 0'],
        directory: folder,
        timeout: const Duration(seconds: 30),
      );
      expect(recorded.modes, [
        ProcessStartMode.inheritStdio,
        ProcessStartMode.normal,
      ]);
    });

    test('ends a process that does not end, through its handle', () async {
      final recorded = _Recorded();
      await expectLater(
        SystemShell(starter: recorded.start).run(
          'sh',
          ['-c', 'exec sleep 30'],
          directory: folder,
          timeout: const Duration(seconds: 2),
        ),
        throwsA(_endedAtTheLimit('sh', const Duration(seconds: 2))),
      );
      // Asked to end, it went.
      expect(await recorded.processes.single.exitCode, -15);
    });

    test('ends one that ignores SIGTERM with SIGKILL', () async {
      final recorded = _Recorded();
      await expectLater(
        SystemShell(
          starter: recorded.start,
          endingWait: const Duration(seconds: 1),
          endGrace: const Duration(seconds: 1),
        ).run(
          'sh',
          ['-c', 'trap "" TERM; sleep 4; sleep 4'],
          directory: folder,
          timeout: const Duration(seconds: 2),
        ),
        throwsA(_endedAtTheLimit('sh', const Duration(seconds: 2))),
      );
      expect(await recorded.processes.single.exitCode, -9);
    });

    test('waits its own grace, not the ending wait, for a tool that ends '
        'what it started after the ask', () async {
      // The gap between the ask and the kill is a bound of its own beside
      // the ending wait, and the longer one: a tool that ends what it
      // started is given that whole gap to finish the ending in, and is
      // killed only when the gap itself runs out at it. This tool ends
      // itself well past the ending wait and within the grace, so it goes
      // by asking and the kill never follows.
      final recorded = _Recorded();
      await expectLater(
        SystemShell(
          starter: recorded.start,
          endingWait: const Duration(milliseconds: 200),
          endGrace: const Duration(seconds: 5),
        ).run(
          'sh',
          [
            '-c',
            'trap "sleep 1.5; exit 143" TERM; i=0; '
                'while [ \$i -lt 150 ]; do i=\$((i+1)); sleep 0.1; done',
          ],
          directory: folder,
          timeout: const Duration(seconds: 1),
        ),
        throwsA(_endedAtTheLimit('sh', const Duration(seconds: 1))),
      );
      expect(
        await recorded.processes.single.exitCode,
        143,
        reason: 'the ask ended it; a kill would leave -9, and none came',
      );
    });

    test('names a process that will not end, and goes no further', () async {
      final stuck = StuckProcess();
      await expectLater(
        SystemShell(
          endingWait: const Duration(milliseconds: 200),
          endGrace: const Duration(milliseconds: 200),
          starter: startsAs((_) async => stuck),
        ).run(
          'tool',
          const [],
          directory: folder,
          timeout: const Duration(seconds: 1),
        ),
        throwsA(
          isA<ToolTimedOut>()
              .having((e) => e.message, 'message', 'tool did not end')
              .having((e) => e.left, 'left', notEnded(stuck)),
        ),
      );
      // Its own handle was sent the two signals, and nothing more was.
      expect(stuck.signals, [ProcessSignal.sigterm, ProcessSignal.sigkill]);
    });

    test('leaves a daemon the tool shares on purpose running', () async {
      // A daemon that keeps its own streams and beats until released, as
      // Gradle's does between builds.
      final daemon =
          '(n=0; while [ ! -e release ] && [ \$n -lt 150 ]; do '
          'n=\$((n+1)); echo \$n > beat; sleep 0.1; done; echo done > ended) '
          '</dev/null >/dev/null 2>&1 &';
      addTearDown(release);
      await expectLater(
        SystemShell().run(
          'sh',
          [
            '-c',
            '$daemon n=0; while [ ! -e beat ] && [ \$n -lt 40 ]; do '
                'sleep 0.1; n=\$((n+1)); done; exec sleep 30',
          ],
          directory: folder,
          timeout: const Duration(seconds: 4),
        ),
        throwsA(_endedAtTheLimit('sh', const Duration(seconds: 4))),
      );
      String beat() => File(p.join(folder.path, 'beat')).readAsStringSync();
      final first = beat();
      expect(await _eventually(() => beat() != first), isTrue);
      expect(exists('ended'), isFalse);
    });

    test('is not held by a process the tool left holding its output', () async {
      addTearDown(release);
      final result = await readToItsEnd('$_helper exec sleep 30', 2);
      expect(result.stdout, contains('timed out'));
      // The helper still lives, and nothing signalled it.
      expect(
        exists('ended'),
        isFalse,
        reason: 'the read of the output ended only after the helper had',
      );
    });

    test('hands on what it printed, past a process it left running', () async {
      addTearDown(release);
      final result = await readToItsEnd(
        'echo said; echo warned >&2; $_helper exit 4',
        20,
      );
      expect(result.stdout, allOf(contains('said'), contains('ended 4')));
      expect(result.stderr, contains('warned'));
      expect(
        exists('ended'),
        isFalse,
        reason: 'the read of the output ended only after the helper had',
      );
    });
    // A failure here is named only once a bound of the test's own has passed,
    // [_readBound] or a stand-in's life, which the default half a minute does
    // not leave room for.
  }, timeout: const Timeout(Duration(minutes: 2)));

  group('a conversation', () {
    late Directory folder;
    setUp(
      () => folder = Directory.systemTemp.createTempSync('craft-gate-shell'),
    );
    tearDown(() => folder.deleteSync(recursive: true));

    /// Says two lines to [script], run by `sh`, one once the other is answered,
    /// and answers what came back.
    Future<List<String>> talk(
      String script, {
      required Duration timeout,
      SystemShell? shell,
    }) => (shell ?? SystemShell()).converse(
      'sh',
      ['-c', script],
      directory: folder,
      timeout: timeout,
      talk: (printed, say) async {
        final lines = StreamIterator(
          printed.transform(utf8.decoder).transform(const LineSplitter()),
        );
        final answers = <String>[];
        for (final word in ['one', 'two']) {
          say(utf8.encode('$word\n'));
          if (!await lines.moveNext()) break;
          answers.add(lines.current);
        }
        await lines.cancel();
        return answers;
      },
    );

    test('is made of what the tool answers to each thing said, in the folder '
        'asked for, and ends the tool by closing its input', () async {
      final recorded = _Recorded();
      expect(
        await talk(
          r'while read -r w; do echo "got $w" | tee -a heard; done; '
          'echo closed >> heard; echo fault >&2',
          timeout: const Duration(seconds: 20),
          shell: SystemShell(starter: recorded.start),
        ),
        ['got one', 'got two'],
      );
      expect(File(p.join(folder.path, 'heard')).readAsLinesSync(), [
        'got one',
        'got two',
        'closed',
      ]);
      expect(await recorded.processes.single.exitCode, 0);
    });

    test('with a tool that ends at once is over, whatever was said', () async {
      expect(
        await talk('exit 3', timeout: const Duration(seconds: 20)),
        isEmpty,
      );
    });

    test('with a tool that answers nothing, or goes on once its input is '
        'closed, ends the tool through its handle at the limit', () async {
      for (final script in [
        'exec sleep 30',
        'read -r a; echo a; read -r b; echo b; exec sleep 30',
      ]) {
        final recorded = _Recorded();
        await expectLater(
          talk(
            script,
            timeout: const Duration(seconds: 2),
            shell: SystemShell(starter: recorded.start),
          ),
          throwsA(_endedAtTheLimit('sh', const Duration(seconds: 2))),
        );
        expect(await recorded.processes.single.exitCode, -15);
      }
    });

    test('throws what the talk throws, once the tool has ended', () async {
      final recorded = _Recorded();
      await expectLater(
        SystemShell(starter: recorded.start).converse<void>(
          'sh',
          ['-c', 'read -r a; echo gone > gone'],
          directory: folder,
          timeout: const Duration(seconds: 20),
          talk: (printed, say) async => throw const FormatException('no'),
        ),
        throwsFormatException,
      );
      expect(File(p.join(folder.path, 'gone')).existsSync(), isTrue);
    });

    test('names a tool that will not end, at the limit and when the run is '
        'stopped, and waits for it no longer', () async {
      for (final stopped in [false, true]) {
        final stuck = StuckProcess();
        final shell = SystemShell(
          endingWait: const Duration(milliseconds: 200),
          endGrace: const Duration(milliseconds: 200),
          starter: startsAs((_) async => stuck),
        );
        final talking = expectLater(
          talk(
            '',
            timeout: Duration(seconds: stopped ? 60 : 1),
            shell: shell,
          ),
          throwsA(
            isA<ToolTimedOut>()
                .having((e) => e.message, 'message', 'sh did not end')
                .having((e) => e.left, 'left', notEnded(stuck)),
          ),
        );
        if (stopped) expect(await shell.endRunning(), notEnded(stuck));
        await talking.timeout(const Duration(seconds: 20));
        expect(stuck.signals, [ProcessSignal.sigterm, ProcessSignal.sigkill]);
      }
    });

    test('with a tool that is not on the machine does not start', () async {
      await expectLater(
        SystemShell().converse<void>(
          p.join(folder.path, 'no-such-tool'),
          const [],
          directory: folder,
          timeout: const Duration(seconds: 20),
          talk: (printed, say) async {},
        ),
        throwsA(isA<ProcessException>()),
      );
    });

    test('is one of the things a stopped run ends', () async {
      final recorded = _Recorded();
      final shell = SystemShell(starter: recorded.start);
      final talking = talk(
        'exec sleep 30',
        timeout: const Duration(seconds: 25),
        shell: shell,
      );
      expect(await _eventually(() => recorded.processes.isNotEmpty), isTrue);
      expect(await shell.endRunning(), isA<ToolGone>());
      expect(await talking, isEmpty);
    });
  });

  group('a read', () {
    late Directory folder;
    setUp(
      () => folder = Directory.systemTemp.createTempSync('craft-gate-shell'),
    );
    tearDown(() => folder.deleteSync(recursive: true));

    test('is one of the things a stopped run ends, at work or asked after '
        'the stop', () async {
      final recorded = _Recorded();
      final shell = SystemShell(starter: recorded.start);
      final reading = shell.read('sh', ['-c', _waitsForGo], directory: folder);
      expect(
        await _eventually(() => recorded.processes.isNotEmpty),
        isTrue,
        reason: "the read is started through the shell's own starter",
      );
      expect(await shell.endRunning(), isA<ToolGone>());
      File(p.join(folder.path, 'go')).writeAsStringSync('');
      expect(await reading, isNull);
      expect(
        await shell.read('sh', ['-c', _waitsForGo], directory: folder),
        isNull,
        reason: 'a read asked after the stop is ended as it starts',
      );
    });
  });

  group('what a stage gives back', () {
    late Directory folder;
    setUp(
      () => folder = Directory.systemTemp.createTempSync('craft-gate-shell'),
    );
    tearDown(() => folder.deleteSync(recursive: true));

    test('runs to its end after the run is stopped, in the folder asked for, '
        'and answers its exit code and what it printed', () async {
      final shell = SystemShell();
      expect(await shell.endRunning(), isA<ToolGone>());
      final given = await shell.giveBack(
        'sh',
        ['-c', 'pwd; echo warned >&2; exit 3'],
        directory: folder,
        within: const Duration(seconds: 30),
      );
      expect(given.exitCode, 3);
      expect(given.stdout.trim(), folder.resolveSymbolicLinksSync());
      expect(given.stderr, 'warned\n');
    });

    test('is never the tool a stop ends', () async {
      final recorded = _Recorded();
      final shell = SystemShell(starter: recorded.start);
      final giving = shell.giveBack(
        'sh',
        ['-c', _waitsForGo],
        directory: folder,
        within: const Duration(seconds: 30),
      );
      expect(await _eventually(() => recorded.processes.isNotEmpty), isTrue);
      expect(
        await shell.endRunning(),
        isA<ToolGone>(),
        reason: 'nothing but what is given back is at work',
      );
      File(p.join(folder.path, 'go')).writeAsStringSync('');
      final given = await giving;
      expect(given.exitCode, 0);
      expect(given.stdout, 'given\n');
    });

    test('is ended through its own handle past its bound, and says what '
        'became of it', () async {
      final recorded = _Recorded();
      final shell = SystemShell(starter: recorded.start);
      const within = Duration(milliseconds: 500);
      await expectLater(
        shell.giveBack(
          'sh',
          ['-c', 'exec sleep 30'],
          directory: folder,
          within: within,
        ),
        throwsA(_endedAtTheLimit('sh', within)),
      );
      expect(
        await recorded.processes.single.exitCode,
        -ProcessSignal.sigterm.signalNumber,
      );
    });
  });
}
