import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/machine_run.dart';

/// A run that ends and prints when the test says so, and in that order: which of the two a driver is
/// told first is the system's to choose for a real one.
final class ToldRun implements Process {
  ToldRun() {
    _asked.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(asked.add);
  }

  final StreamController<List<int>> _out = StreamController<List<int>>();
  final StreamController<List<int>> _errors = StreamController<List<int>>();
  final StreamController<List<int>> _asked = StreamController<List<int>>();
  final Completer<int> _exit = Completer<int>();

  /// The lines written to the run.
  final List<String> asked = <String>[];

  /// What the run was sent.
  final List<ProcessSignal> signals = <ProcessSignal>[];

  void prints(String line) => _out.add(utf8.encode('$line\n'));

  void printsBytes(List<int> bytes) => _out.add(bytes);

  void complains(String line) => _errors.add(utf8.encode('$line\n'));

  void exits() => _exit.complete(0);

  void closesOutput() => unawaited(_out.close());

  void closesErrors() => unawaited(_errors.close());

  @override
  Future<int> get exitCode => _exit.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    return true;
  }

  @override
  int get pid => throw UnsupportedError('it stands for no process');

  @override
  late final IOSink stdin = IOSink(_asked);

  @override
  Stream<List<int>> get stderr => _errors.stream;

  @override
  Stream<List<int>> get stdout => _out.stream;
}

/// What the driver says on its own errors, where it hands a run's on.
final class Words implements Stdout {
  final List<String> lines = <String>[];

  @override
  void writeln([Object? object = '']) => lines.add('$object');

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A message of the protocol that tells [event] with [params].
String message(String event, Map<String, Object?> params) =>
    jsonEncode(<Object?>[
      <String, Object?>{'event': event, 'params': params},
    ]);

/// A proof of a [ToldRun] under way, by the clock of [tester], which stands until the test moves it:
/// nothing here waits, and no machine is too slow for it.
final class Told {
  Told(
    this.tester, {
    this.onLine,
    void Function(MachineRun run, Object? reason)? onAppStop,
  }) {
    IOOverrides.runZoned(
      () => unawaited(
        proveOnDevice(
          device: 'emulator-1',
          target: 'tool/app.dart',
          defines: const <String, String>{},
          label: 'one',
          failedLine: 'FAIL',
          limit: limit,
          onLog: (String log, MachineRun run) {
            heard.add(log);
            onLine?.call(log, run);
          },
          onAppStop: onAppStop,
          start: (String executable, List<String> arguments) async => run,
        ).then((bool held) => this.held = held),
      ),
      stderr: () => words,
    );
  }

  /// Longer than every wait of the driver's together, so that what a test sees is none of it.
  static const Duration limit = Duration(minutes: 10);

  final WidgetTester tester;
  final void Function(String line, MachineRun run)? onLine;
  final ToldRun run = ToldRun();
  final Words words = Words();

  /// The lines the driver handed on.
  final List<String> heard = <String>[];

  /// How the proof ended, once it has.
  bool? held;

  /// Lets what was said arrive, with no time of the test's clock passing but [time]. A subscription's
  /// cancel is answered outside the test's zone, so the zone it is answered in runs in between.
  Future<void> settle([Duration time = Duration.zero]) async {
    await tester.pump(time);
    for (int round = 0; round < 8; round++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
  }
}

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
    start: (String executable, List<String> arguments) =>
        Process.start(standIn(script), arguments),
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
    'what a program the run started prints after the run has ended is heard, '
    'and ends the proof as it says',
    () async {
      // The program waits for the run's end and for nothing else: the run holds the pipe it reads from.
      expect(
        await prove(
          'pipe="${scratch.path}/held"\n'
          'mkfifo "\$pipe"\n$started\n'
          '(cat "\$pipe" > /dev/null; ${said('last')}) &\n'
          'exec 3> "\$pipe"\nexit 0',
          onLog: (String log, MachineRun run) => run.end(log == 'last'),
        ),
        isTrue,
      );
    },
  );

  testWidgets('a run whose end is told before what it printed is read is heard '
      'to its last line', (WidgetTester tester) async {
    final Told told = Told(tester);
    told.run.exits();
    await told.settle();
    expect(told.held, isNull);

    told.run
      ..prints('a plain line')
      ..prints(message('app.log', <String, Object?>{'log': 'an event'}))
      ..prints('the last');
    await told.settle();
    expect(told.heard, <String>['a plain line', 'an event', 'the last']);
    expect(told.held, isNull);

    told.run
      ..closesOutput()
      ..closesErrors();
    await told.settle();
    expect(told.held, isFalse);
  });

  testWidgets(
    'a line that is read after the run\'s end was told ends the proof '
    'as it says, and the end of the output changes nothing of it',
    (WidgetTester tester) async {
      for (final bool says in <bool>[true, false]) {
        final Told told = Told(
          tester,
          onLine: (String line, MachineRun run) => run.end(says),
        );
        told.run.exits();
        await told.settle();
        told.run
          ..prints('done')
          ..closesOutput()
          ..closesErrors();
        await told.settle();
        expect(told.held, says);
      }
    },
  );

  testWidgets('what a run complained of last is handed on before its proof '
      'ends', (WidgetTester tester) async {
    final Told told = Told(tester);
    told.run
      ..exits()
      ..closesOutput();
    await told.settle();
    expect(told.held, isNull);

    told.run.complains('why it failed');
    await told.settle();
    told.run.closesErrors();
    await told.settle();
    expect(told.held, isFalse);
    expect(told.words.lines, <String>['why it failed']);
  });

  testWidgets('what a run complains of after its proof has ended is handed on '
      'too', (WidgetTester tester) async {
    final Told told = Told(
      tester,
      onLine: (String line, MachineRun run) => run.end(true),
    );
    told.run.prints('done');
    await told.settle();
    told.run.exits();
    await told.settle();
    expect(told.held, isNull);
    told.run
      ..complains('the app did not stop')
      ..closesOutput()
      ..closesErrors();
    await told.settle();
    expect(told.held, isTrue);
    expect(told.words.lines, <String>['the app did not stop']);
  });

  testWidgets(
    'a program that holds the output of a run that has ended is waited '
    'for no longer than the bound, and what it prints then is not heard',
    (WidgetTester tester) async {
      for (final bool holdsErrors in <bool>[false, true]) {
        final Told told = Told(tester);
        told.run.exits();
        holdsErrors ? told.run.closesOutput() : told.run.closesErrors();
        await told.settle(drainLimit - const Duration(milliseconds: 1));
        expect(told.held, isNull);
        await told.settle(const Duration(milliseconds: 1));
        expect(told.held, isFalse);
        expect(told.words.lines, <String>[
          '`flutter run` ended, and its output was still open $drainLimit later: '
              'what is printed from here on is not heard',
        ]);

        holdsErrors
            ? told.run.complains('too late')
            : told.run.prints('too late');
        await told.settle();
        expect(told.heard, isEmpty);
        expect(told.words.lines, hasLength(1));
      }
    },
  );

  testWidgets(
    'a proof a stop holds past the bound hears nothing more, what a run '
    'prints after the bound is neither handed on nor ends it, and the stop '
    'alone ends it',
    (WidgetTester tester) async {
      MachineRun? stopped;
      final Told told = Told(
        tester,
        onLine: (String line, MachineRun run) => run.end(line == 'late hold'),
        onAppStop: (MachineRun run, Object? reason) => stopped = run,
      );
      told.run.exits();
      await told.settle();
      told.run.prints(message('app.stop', <String, Object?>{'error': 'gone'}));
      await told.settle();
      expect(stopped, isNotNull, reason: 'the stop was told');
      expect(told.held, isNull, reason: 'the stop is the proof to end');

      await told.settle(drainLimit);
      expect(told.words.lines, <String>[
        '`flutter run` ended, and its output was still open $drainLimit later: '
            'what is printed from here on is not heard',
      ]);
      expect(told.held, isNull);

      // The cutoff says the whole of it: nothing past it reaches the proof, or ends it.
      told.run
        ..prints('late hold')
        ..complains('late complaint');
      await told.settle();
      expect(told.heard, isEmpty, reason: 'the bound does not hear');
      expect(told.words.lines, hasLength(1));
      expect(
        told.held,
        isNull,
        reason: 'what the bound does not hear ends nothing',
      );

      // The proof past the bound remains the stop's to end, with no line more heard.
      stopped!.end(true);
      await told.settle();
      expect(told.held, isTrue);
    },
  );

  testWidgets(
    'a stop that is read after the run\'s end was told is told to what '
    'drives the run, which then ends the proof and nothing else does',
    (WidgetTester tester) async {
      MachineRun? stopped;
      final Told told = Told(
        tester,
        onAppStop: (MachineRun run, Object? reason) => stopped = run,
      );
      told.run.exits();
      await told.settle();
      told.run
        ..prints(message('app.stop', <String, Object?>{'error': 'gone'}))
        ..closesOutput()
        ..closesErrors();
      await told.settle();
      expect(stopped, isNotNull);
      await told.settle(drainLimit * 2);
      expect(told.held, isNull);

      stopped!.end(true);
      await told.settle();
      expect(told.held, isTrue);
    },
  );

  testWidgets(
    'a stop that nothing drives fails the proof, before the run\'s end '
    'and after it',
    (WidgetTester tester) async {
      for (final bool exitFirst in <bool>[true, false]) {
        final Told told = Told(tester);
        if (exitFirst) {
          told.run.exits();
          await told.settle();
        }
        told.run.prints(
          message('app.stop', <String, Object?>{'error': 'gone'}),
        );
        await told.settle();
        if (!exitFirst) {
          told.run.exits();
        }
        told.run
          ..closesOutput()
          ..closesErrors();
        await told.settle();
        expect(told.held, isFalse);
      }
    },
  );

  testWidgets(
    'a run whose proof does not end by itself ends at its limit, a run '
    'that has ended and is still heard among them',
    (WidgetTester tester) async {
      final Told told = Told(
        tester,
        onAppStop: (MachineRun run, Object? reason) {},
      );
      told.run.prints(message('app.stop', <String, Object?>{}));
      await told.settle(Told.limit - const Duration(seconds: 1));
      told.run.exits();
      await told.settle(const Duration(seconds: 1));
      expect(told.held, isNull, reason: 'its output is still open');
      await told.settle(drainLimit - const Duration(seconds: 1));
      expect(told.held, isFalse);
    },
  );

  testWidgets('a run that does not end when it is asked to is killed, and one '
      'that does not end then is named and left alone', (
    WidgetTester tester,
  ) async {
    for (final bool ends in <bool>[true, false]) {
      final Told told = Told(
        tester,
        onLine: (String line, MachineRun run) => run.end(true),
      );
      told.run
        ..prints(message('app.start', <String, Object?>{'appId': 'one'}))
        ..prints('done');
      await told.settle();
      expect(told.run.asked, <String>[
        '[{"id":0,"method":"app.stop","params":{"appId":"one"}}]',
      ]);
      expect(told.run.signals, isEmpty);
      await told.settle(stopLimit);
      expect(told.run.signals, <ProcessSignal>[ProcessSignal.sigterm]);
      if (ends) {
        told.run
          ..closesOutput()
          ..closesErrors()
          ..exits();
        await told.settle();
      } else {
        await told.settle(stopLimit);
      }
      expect(told.held, isTrue);
      expect(told.words.lines, <String>[
        if (!ends) '`flutter run` did not end when told to: left alone',
      ]);
    }
  });

  testWidgets('a line that no encoding reads is a line all the same', (
    WidgetTester tester,
  ) async {
    final Told told = Told(tester);
    told.run
      ..printsBytes(<int>[0x68, 0xff, 0x0a])
      ..prints('the next')
      ..closesOutput()
      ..closesErrors()
      ..exits();
    await told.settle();
    expect(told.heard, <String>['h\u{FFFD}', 'the next']);
    expect(told.held, isFalse);
  });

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
