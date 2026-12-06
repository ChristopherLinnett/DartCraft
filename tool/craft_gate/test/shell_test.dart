import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'stuck_process.dart';

/// A program of its own that makes one call of the shell on the script it is
/// handed, so a test can read that program's output as whoever runs the gate
/// does, and see when the program ends: a timed run, a give-back, or a
/// capture that the run's stop reaches once the script has written `started`.
const _oneCall = r'''
import 'dart:async';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

Future<void> main(List<String> arguments) async {
  final [call, script, seconds] = arguments;
  final shell = SystemShell(endingWait: const Duration(seconds: 1));
  final limit = Duration(seconds: int.parse(seconds));
  final words = ['-c', script];
  switch (call) {
    case 'run':
      try {
        final code = await shell.run(
          'sh',
          words,
          directory: Directory.current,
          timeout: limit,
        );
        stdout.writeln('ended $code');
      } on TimeoutException {
        stdout.writeln('timed out');
      }
    case 'give back':
      final given = await shell.giveBack(
        'sh',
        words,
        directory: Directory.current,
        timeout: limit,
      );
      stdout.writeln('gave back ${given.exitCode}: ${given.stdout.trim()}');
    case 'stopped capture':
      final capturing = shell.capture('sh', words, directory: Directory.current);
      while (!File('started').existsSync()) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await shell.endRunning();
      final captured = await capturing;
      stdout.writeln('captured ${captured.exitCode}');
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

/// A tool that answers the ask to end (SIGTERM) by saying `asked` and exiting
/// 0, as a tool with a handler of its own may. It writes `trapped` once that
/// answer is set, so an ask that comes after the mark always meets it, and it
/// ends by itself some fifteen seconds after it started when nothing asks.
const _answersTheAskWithZero =
    r'trap "echo asked; exit 0" TERM; : > trapped; n=0; '
    r'while [ $n -lt 150 ]; do sleep 0.1; n=$((n+1)); done';

/// A tool of the machine's that is started through the shell's own starter,
/// recorded, so a test reads what the shell asked and what became of the
/// process it was given. Where [handsOverOnce] is given, the shell is handed
/// the tool's handle only once it answers true: whatever the shell does to
/// the tool as soon as it stands then comes after that.
final class _Recorded {
  _Recorded({this.handsOverOnce});

  final bool Function()? handsOverOnce;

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
    if (handsOverOnce case final handsOver?) await _eventually(handsOver);
    return process;
  }
}

/// The handle of a tool whose two pipes a test prints through: what the
/// reading of its printing and of its warnings meets — a chunk, an error of
/// the reading, its end — is what the test puts into [printing] and [warning],
/// and its exit stands where the test stands it. Nothing of the machine is
/// here: nothing was started, no number names it, and an ask to end it, which
/// the shell makes through this handle and no other, is only counted.
final class _PrintedThroughTool implements Process {
  /// The tool's printing, counted as its reader takes it.
  final _CountedPrinting printing = _CountedPrinting();

  /// The tool's warnings.
  final StreamController<List<int>> warning = StreamController();

  /// The exit code: stood, by the test, for the moment it says the tool ended.
  final Completer<int> exit = Completer<int>();

  /// How many times the shell has asked this tool to end, through the handle
  /// it holds and no other.
  int get endAsks => _endAsks;
  int _endAsks = 0;

  @override
  int get pid => 4343;

  @override
  Stream<List<int>> get stdout => printing;

  @override
  Stream<List<int>> get stderr => warning.stream;

  @override
  Future<int> get exitCode => exit.future;

  @override
  final IOSink stdin = IOSink(StreamController<List<int>>());

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    _endAsks++;
    return true;
  }
}

/// The printing pipe of a [_PrintedThroughTool]: every chunk it hands to its
/// reader is counted in [taken], and the reading they made stands as [made],
/// so a test counts what the tool's reader took and sees whether that reading
/// stands paused — through the stream's own API and no other.
final class _CountedPrinting extends Stream<List<int>> {
  /// How many chunks this pipe's reader has taken so far.
  int taken = 0;

  /// The reading a reader made of this pipe, once one stands.
  StreamSubscription<List<int>>? made;

  final StreamController<List<int>> _in = StreamController();

  /// Prints [chunk] on the pipe.
  void add(List<int> chunk) => _in.add(chunk);

  /// Fails the reading of the pipe.
  void addError(Object error, [StackTrace? stackTrace]) =>
      _in.addError(error, stackTrace);

  /// Ends the pipe.
  void close() => _in.close();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final reading = _in.stream.listen(
      (chunk) {
        taken++;
        onData?.call(chunk);
      },
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
    made = reading;
    return reading;
  }
}

/// How long a test reads the output of a program that made one call of the
/// shell before it fails, by name, as held open: past the life of every
/// stand-in, so a read the stand-ins hold ends before it, and the test says
/// what held it.
const _readBound = Duration(seconds: 60);

/// How long the program of the conversation stand-in has to end once it has
/// printed its answer: well inside the forty seconds its tool's child stands
/// by, so an end that came in time is a program whose readers ended while the
/// pipe they read was still held, and not the pipe ending under it.
const _heldEndedWithin = Duration(seconds: 10);

/// Runs [script] by [_oneCall]'s [call] in [folder], and reads the program's
/// output to its end, as a pipe's reader does: the program's own pipes close
/// only as the program ends, so a program something keeps alive holds them.
Future<ProcessResult> _readToItsEnd(
  Directory folder,
  String call,
  String script,
  int seconds,
) async {
  final program = File(p.join(folder.path, 'one_call.dart'))
    ..writeAsStringSync(_oneCall);
  final config = await Isolate.packageConfig;
  return Process.run(Platform.resolvedExecutable, [
    '--packages=${config!.toFilePath()}',
    program.path,
    call,
    script,
    '$seconds',
  ], workingDirectory: folder.path).timeout(
    _readBound,
    onTimeout: () => fail(
      'the output of a program that made one call of the shell was still '
      'held open after ${_readBound.inSeconds} s',
    ),
  );
}

/// Whether [name] stands in [folder].
bool _exists(Directory folder, String name) =>
    File(p.join(folder.path, name)).existsSync();

/// Releases the [_helper] of a test in [folder] and waits for it to end,
/// which it does by itself within a moment of being released, answering
/// whether its record of ending stood by then. A best-effort caller, such as
/// a test's teardown, lets the answer stand; whoever holds the ending to be
/// there asks for it.
Future<bool> _release(Directory folder) {
  File(p.join(folder.path, 'release')).writeAsStringSync('');
  return _eventually(() => _exists(folder, 'ended'));
}

/// Releases the stand-in child that a conversation test left in [folder] and
/// holds, by name, the record of that ending: once this answers, the one
/// helper whose record lives in that folder has ended, and nothing of it
/// stands past this point.
Future<void> _released(Directory folder) async {
  expect(
    await _release(folder),
    isTrue,
    reason:
        'the helper of ${p.basename(folder.path)} did not end, by its '
        'own record, within the moment a released helper takes',
  );
}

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
      addTearDown(() => _release(folder));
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
      expect(_exists(folder, 'ended'), isFalse);
    });

    test('is not held by a process the tool left holding its output', () async {
      addTearDown(() => _release(folder));
      final result = await _readToItsEnd(
        folder,
        'run',
        '$_helper exec sleep 30',
        2,
      );
      expect(result.stdout, contains('timed out'));
      // The helper still lives, and nothing signalled it.
      expect(
        _exists(folder, 'ended'),
        isFalse,
        reason: 'the read of the output ended only after the helper had',
      );
    });

    test('hands on what it printed, past a process it left running', () async {
      addTearDown(() => _release(folder));
      final result = await _readToItsEnd(
        folder,
        'run',
        'echo said; echo warned >&2; $_helper exit 4',
        20,
      );
      expect(result.stdout, allOf(contains('said'), contains('ended 4')));
      expect(result.stderr, contains('warned'));
      expect(
        _exists(folder, 'ended'),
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

    // A conversation whose tool ends with a helper still holding one of its
    // pipes open: the stand-in tool starts a child that keeps the stderr the
    // two of them share, answers, and ends. The reading cannot be seen from
    // here, so the conversation runs in a program of its own
    // (`test/stderr_holding_program.dart`), and its own end is what the test
    // reads: a pipe still read keeps the program that read it standing, as
    // every one-call program of this file relies, so a program still standing
    // past its answer says a reader of the tool's pipes is. The bound is
    // well inside the forty seconds the tool's child stands by, so an end
    // that came in time is readers ending while the pipe was held — and the
    // child's record, unwritten, says it was the reader that ended, not the
    // pipe. Each ending stands in a folder of its own, where one helper's
    // release and record are that helper's alone: a record seen in a folder
    // says the helper of that folder ended, and no other helper's writing
    // answers for it. Each ending's helper is released, and the wait for its
    // own record is the test's last word on it, before the next ending
    // begins: nothing the test started stands once the test is done — and a
    // test that fails partway is released folder by folder all the same, each
    // wait named for the helper it waits on.
    test('ends its reading of the tool\'s pipes however it ended: answered, '
        'refused, or ended at its limit. A child of the tool still holding '
        'the stderr open holds no program past the answer', () async {
      final program = p.join(
        Directory.current.path,
        'test',
        'stderr_holding_program.dart',
      );
      for (final (ending, seconds, answer) in [
        ('answered', 20, 'returned answered one'),
        ('threw', 20, 'refused'),
        ('silent', 2, 'timed out'),
      ]) {
        final held = Directory(p.join(folder.path, ending))..createSync();
        addTearDown(() => _released(held));
        final result =
            await Process.run(Platform.resolvedExecutable, [
              '--packages=${await Isolate.packageConfig}',
              program,
              ending,
              '$seconds',
            ], workingDirectory: held.path).timeout(
              _heldEndedWithin,
              onTimeout: () => fail(
                'the program of the $ending conversation was still standing '
                'after ${_heldEndedWithin.inSeconds} s: a reading of the tool\'s '
                'stderr is still listening past the answer',
              ),
            );
        expect(result.stdout, contains(answer));
        expect(
          _exists(held, 'ended'),
          isFalse,
          reason: 'the stand-in\'s child ended before the program did',
        );
        await _released(held);
      }
    });

    // The findings pipe of a tool is Dart's own to fail: a read of it can
    // come back faulty while the tool stands and prints no further word. The
    // talk is the one owed what the reading meets, so a failure of it is the
    // talk's — the whole answer is not taken to be what came before, and the
    // talk is not left to the limit, told of a timeout instead of the fault.
    test('hands the talk the failure of a reading of what the tool prints, '
        'and does not leave the talk to the limit or give what came before '
        'as the whole answer', () async {
      for (final pipeEnds in [false, true]) {
        final tool = _PrintedThroughTool();
        final shell = SystemShell(starter: startsAs((_) async => tool));
        final answering = shell.converse<String>(
          'faulty-pipe',
          const [],
          directory: folder,
          timeout: const Duration(seconds: 5),
          talk: (printed, say) async {
            final parts = <String>[];
            final lines = StreamIterator(
              printed.transform(utf8.decoder).transform(const LineSplitter()),
            );
            while (await lines.moveNext()) {
              parts.add(lines.current);
            }
            await lines.cancel();
            return parts.join(' ');
          },
        );
        expect(
          await _eventually(() => tool.printing.made != null),
          isTrue,
          reason: 'the conversation did not read the tool\'s printing',
        );
        tool.printing.add(utf8.encode('one\n'));
        tool.printing.addError(const FileSystemException('the pipe went'));
        if (pipeEnds) tool.printing.close();
        tool.exit.complete(0);
        await expectLater(
          answering,
          throwsA(
            isA<FileSystemException>().having(
              (e) => e.message,
              'message',
              'the pipe went',
            ),
          ),
          reason: pipeEnds
              ? 'what came before the failed reading stood as the whole answer'
              : 'the talk was left to the limit while the fault went untold',
        );
        expect(
          tool.endAsks,
          0,
          reason:
              'a conversation told of its tool\'s faulty printing has '
              'nothing to end the tool for',
        );
        await tool.warning.close();
      }
    });

    test('holds the tool\'s printing back while the talk holds its reading '
        'of the answer: what the conversation has taken of the tool\'s '
        'output stays bounded by what the talk reads, as a reader of the '
        'tool\'s own stdout bounds it', () async {
      final tool = _PrintedThroughTool();
      final shell = SystemShell(starter: startsAs((_) async => tool));
      final first = utf8.encode('one\n');
      final heldBack = List.filled(100, 0x78);
      final last = List.filled(1000, 0x65);
      final paused = Completer<void>();
      final letGo = Completer<void>();
      // Should the test fail before the last word reaches the printing, its
      // finally lets the talk go to its end without waiting on that word.
      final letEnd = Completer<void>();
      final answering = shell.converse<int>(
        'held-tool',
        const [],
        directory: folder,
        timeout: const Duration(seconds: 20),
        talk: (printed, say) async {
          final sizes = <int>[];
          final reading = printed.listen((chunk) => sizes.add(chunk.length));
          while (!sizes.contains(first.length)) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          reading.pause();
          paused.complete();
          await letGo.future;
          reading.resume();
          while (!sizes.contains(last.length) && !letEnd.isCompleted) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          await reading.cancel();
          return sizes.length;
        },
      );
      expect(
        await _eventually(() => tool.printing.made != null),
        isTrue,
        reason: 'the conversation did not read the tool\'s printing',
      );
      tool.printing.add(first);
      await paused.future;
      final takenByThen = tool.printing.taken;
      for (var held = 0; held < 500; held++) {
        tool.printing.add(heldBack);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      try {
        expect(
          tool.printing.taken - takenByThen,
          lessThan(10),
          reason:
              'the reading kept taking the tool\'s printing while the '
              'talk held its reading of the answer: a reader of the tool\'s '
              'own stdout would have held the printing back at the tool',
        );
        expect(
          tool.printing.made!.isPaused,
          isTrue,
          reason:
              'the reading of the tool\'s printing did not stand paused '
              'while the talk was paused',
        );
        letGo.complete();
        tool.exit.complete(0);
        tool.printing.add(last);
        expect(await answering, 502);
        expect(tool.printing.taken, 502);
      } finally {
        // Whatever the test found, the conversation is let to its end: the
        // talk goes on, what stands held comes to it, and the tool ends.
        if (!letGo.isCompleted) letGo.complete();
        if (!tool.exit.isCompleted) tool.exit.complete(0);
        letEnd.complete();
        unawaited(answering.catchError((_) => 0));
        unawaited(tool.warning.close());
      }
    });
  });

  group('a read', () {
    late Directory folder;
    setUp(
      () => folder = Directory.systemTemp.createTempSync('craft-gate-shell'),
    );
    tearDown(() => folder.deleteSync(recursive: true));

    // A tool asked to end may answer with success, having printed only part
    // of what it would have: a read the stop reached answers nothing, however
    // its tool answered the ask.
    test('at work when the run is stopped is ended by the stop and answers '
        'nothing, though its tool answers the ask with success', () async {
      final recorded = _Recorded();
      final shell = SystemShell(starter: recorded.start);
      final reading = shell.read('sh', [
        '-c',
        _answersTheAskWithZero,
      ], directory: folder);
      expect(
        await _eventually(() => _exists(folder, 'trapped')),
        isTrue,
        reason: "the read is started through the shell's own starter",
      );
      expect(await shell.endRunning(), isA<ToolGone>());
      expect(await reading, isNull);
      expect(
        await recorded.processes.single.exitCode,
        0,
        reason: 'the tool answered the ask with success',
      );
    });

    test('that no stop reached answers what its tool printed', () async {
      expect(
        await SystemShell().read('sh', ['-c', 'echo kept'], directory: folder),
        'kept\n',
      );
    });
  });

  group('a run that is stopped', () {
    late Directory folder;
    setUp(
      () => folder = Directory.systemTemp.createTempSync('craft-gate-shell'),
    );
    tearDown(() => folder.deleteSync(recursive: true));

    test('starts nothing it is asked for from then on, refusing it as a start '
        'that fails is refused, but what a stage gives back', () async {
      final recorded = _Recorded();
      final shell = SystemShell(starter: recorded.start);
      expect(await shell.endRunning(), isA<ToolGone>());
      const words = ['-c', 'echo started'];
      const limit = Duration(seconds: 20);
      await expectLater(
        shell.run('sh', words, directory: folder),
        throwsA(isA<ProcessException>()),
      );
      await expectLater(
        shell.run('sh', words, directory: folder, timeout: limit),
        throwsA(isA<ProcessException>()),
      );
      await expectLater(
        shell.capture('sh', words, directory: folder),
        throwsA(isA<ProcessException>()),
      );
      await expectLater(
        shell.converse<void>(
          'sh',
          words,
          directory: folder,
          timeout: limit,
          talk: (printed, say) async {},
        ),
        throwsA(isA<ProcessException>()),
      );
      expect(await shell.read('sh', words, directory: folder), isNull);
      expect(recorded.processes, isEmpty, reason: 'no tool was started');
      final given = await shell.giveBack(
        'sh',
        words,
        directory: folder,
        timeout: limit,
      );
      expect(given.stdout, 'started\n');
      expect(recorded.processes, hasLength(1));
    });
  });

  group('a capture', () {
    late Directory folder;
    setUp(
      () => folder = Directory.systemTemp.createTempSync('craft-gate-shell'),
    );
    tearDown(() => folder.deleteSync(recursive: true));

    test('whose tool has ended waits for what it printed no longer than the '
        'wait a stop that comes then sets, so a helper the tool left holding '
        'its output holds no stopped run', () async {
      addTearDown(() => _release(folder));
      final recorded = _Recorded();
      final shell = SystemShell(
        starter: recorded.start,
        endingWait: const Duration(milliseconds: 500),
      );
      final capturing = shell.capture('sh', [
        '-c',
        '$_helper echo said',
      ], directory: folder);
      expect(await _eventually(() => recorded.processes.isNotEmpty), isTrue);
      expect(await recorded.processes.single.exitCode, 0);
      // A timer fires only once every microtask queued before it has run, so
      // the capture, woken by the same exit, now waits on the helper's hold
      // of its output.
      await Future<void>.delayed(Duration.zero);
      expect(await shell.endRunning(), isA<ToolGone>());
      final captured = await capturing.timeout(
        const Duration(seconds: 10),
        onTimeout: () => fail(
          'the capture still waited for what was printed 10 s after the stop',
        ),
      );
      expect(captured.exitCode, 0);
      expect(captured.stdout, 'said\n');
      expect(
        _exists(folder, 'ended'),
        isFalse,
        reason: 'the helper still held the output',
      );
    });

    test('of a tool whose printing fails while it stands stops at the '
        'fault: what the tool prints after the failure of the reading is '
        'not taken, and the fault is recorded rather than handed on', () async {
      final tool = _PrintedThroughTool();
      final shell = SystemShell(starter: startsAs((_) async => tool));
      final capturing = shell.capture(
        'faulty-pipe',
        const [],
        directory: folder,
      );
      expect(
        await _eventually(() => tool.printing.made != null),
        isTrue,
        reason: 'the capture should have started reading the printing',
      );
      tool.printing.add(utf8.encode('said\n'));
      tool.printing.addError(const FileSystemException('the pipe went'));
      tool.printing.add(utf8.encode('and more\n'));
      tool.exit.complete(0);
      // The warnings pipe stands open, so the capture only waits, and every
      // chunk the printing sends is handed to a reading still listening.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tool.warning.close();
      final captured = await capturing;
      expect(captured.exitCode, 0);
      expect(captured.stderr, isEmpty);
      expect(
        captured.stdout,
        'said\n',
        reason:
            'a reading that is not a conversation\'s ends at its first '
            'failure: bytes that came after the fault stand unread',
      );
      expect(
        tool.printing.taken,
        1,
        reason:
            'the pipe handed the reading only what came before its '
            'failure',
      );
    });

    test('whose start the stop meets reads what its tool prints as it ends, '
        'so the tool ends within its grace', () async {
      var stopAsked = false;
      final recorded = _Recorded(
        handsOverOnce: () => stopAsked && _exists(folder, 'trapped'),
      );
      final shell = SystemShell(
        starter: recorded.start,
        endGrace: const Duration(seconds: 5),
      );
      // More than a pipe holds, printed only once the tool is asked to end.
      final capturing = shell.capture('sh', [
        '-c',
        r"trap 'head -c 200000 /dev/zero; exit 0' TERM; : > trapped; n=0; "
            r'while [ $n -lt 150 ]; do sleep 0.1; n=$((n+1)); done',
      ], directory: folder);
      expect(await _eventually(() => _exists(folder, 'trapped')), isTrue);
      final ending = shell.endRunning();
      stopAsked = true;
      expect(await ending, isA<ToolGone>());
      final captured = await capturing;
      expect(captured.exitCode, 0, reason: 'the tool ended at the ask');
      expect(captured.stdout.length, 200000);
    });

    test('the run stopped ends its reading of what was printed when the wait '
        'for it is over, so a helper its tool left holding its output holds '
        'no program open', () async {
      addTearDown(() => _release(folder));
      final result = await _readToItsEnd(
        folder,
        'stopped capture',
        '$_helper : > started; exec sleep 30',
        20,
      );
      expect(result.stdout, contains('captured '));
      expect(
        _exists(folder, 'ended'),
        isFalse,
        reason: 'the program ended only after the helper had',
      );
    });
  }, timeout: const Timeout(Duration(minutes: 2)));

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
        timeout: const Duration(seconds: 20),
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
        timeout: const Duration(seconds: 20),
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

    test('is ended through its own handle past its limit, and says what '
        'became of it', () async {
      final recorded = _Recorded();
      final shell = SystemShell(starter: recorded.start);
      const limit = Duration(milliseconds: 500);
      await expectLater(
        shell.giveBack(
          'sh',
          ['-c', 'exec sleep 30'],
          directory: folder,
          timeout: limit,
        ),
        throwsA(_endedAtTheLimit('sh', limit)),
      );
      expect(
        await recorded.processes.single.exitCode,
        -ProcessSignal.sigterm.signalNumber,
      );
    });

    test('waits for its start as long as it takes, past its own limit and '
        'past the wait a stop gives the start of the work, as a run with a '
        'limit waits for its own', () async {
      final stands = Completer<void>();
      final shell = SystemShell(
        endingWait: const Duration(milliseconds: 20),
        starter: startsAs(
          (executable) => switch (executable) {
            'tool' => Completer<Process>().future,
            'sh' => stands.future.then(
              (_) => Process.start('sh', ['-c', 'echo given']),
            ),
            _ => null,
          },
        ),
      );
      // The limit bounds the tool once it stands, never its start.
      const limit = Duration(milliseconds: 200);
      final giving = shell.giveBack(
        'sh',
        const [],
        directory: folder,
        timeout: limit,
      );
      final refused = expectLater(
        shell.run('tool', const [], directory: folder),
        throwsA(isA<ProcessException>()),
      );
      // The work's start is given up on once the stop's wait has passed, and
      // the give-back's start, asked before it, has not answered either.
      expect(await shell.endRunning(), isA<ToolStartUnanswered>());
      await refused;
      await Future<void>.delayed(limit * 2);
      stands.complete();
      final given = await giving;
      expect(given.exitCode, 0);
      expect(given.stdout, 'given\n');
    });

    test(
      'opens after a stop that gave up on a start that never answered',
      () async {
        // The work's start never answers, and the stop gives it up; what is
        // given back after it starts as the machine starts it.
        final shell = SystemShell(
          endingWait: const Duration(milliseconds: 200),
          starter: startsAs(
            (executable) =>
                executable == 'tool' ? Completer<Process>().future : null,
          ),
        );
        final refused = expectLater(
          shell.run('tool', const [], directory: folder),
          throwsA(isA<ProcessException>()),
        );
        expect(await shell.endRunning(), isA<ToolStartUnanswered>());
        await refused;
        final given = await shell.giveBack(
          'sh',
          ['-c', 'echo given'],
          directory: folder,
          timeout: const Duration(seconds: 20),
        );
        expect(given.exitCode, 0);
        expect(given.stdout, 'given\n');
      },
    );

    test('ends its reading of what was printed when the wait for it is over, '
        'keeping what came, so a helper its tool left holding its output '
        'holds no program open', () async {
      addTearDown(() => _release(folder));
      final result = await _readToItsEnd(
        folder,
        'give back',
        'echo said; $_helper exit 4',
        20,
      );
      expect(result.stdout, contains('gave back 4: said'));
      expect(
        _exists(folder, 'ended'),
        isFalse,
        reason: 'the program ended only after the helper had',
      );
    });
  }, timeout: const Timeout(Duration(minutes: 2)));
}
