// A stopped run must end the tool it has running through the handle that
// tool's start answered, whatever the signal that stopped it was, and must
// then exit with a failure. These runs are the gate's own program: the signal
// reaches the gate as it reaches a person's Ctrl-C, through the handle the
// test's own Process.start gave, and the gate ends its tool through the handle
// the gate's own start gave it. Nothing is listed, and no number of a process
// that was not started here is sent a signal.
//
// A second run of each signal keeps the ask asked again: the gate's own
// program in miniature, `test/unanswered_start_program.dart`, gives a tool
// back whose start never answers, which is a wait no ask may be owed the
// sitting-out of. The ask after the first ends the program at once, with the
// stopped run's failure: the end of the process is the one ending such an
// unanswered start leaves certain, and it gives the operating system back
// whatever lock the program held.
//
// The stand-in tool writes into its record that it started, and how it ended:
// a stand-in that was never asked takes its own time out and writes `ran-on`,
// which is the bug this file keeps a proof against: a gate that falls to the
// signal itself leaves its tool running, and the record says `ran-on` after
// the gate's handle has ended. The stand-in ends itself within half a minute
// however it is asked, so none of these runs leaves a process behind.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'test_tree.dart';

/// A stand-in for the `dart` a package's test stage runs. A `pub get` answers
/// clean at once. A `test` sets its answer to SIGTERM, and only then writes
/// `started`, so a signal the test sends once it reads that mark always meets
/// the answer; then it waits. Asked to end with SIGTERM, it spends six seconds
/// ending what it started — longer than the five-second wait that bounds
/// everything else the shell waits for, so a run that kills as soon as that
/// old bound runs out is told — and writes `ended`; if nobody asks it for half
/// a minute it writes `ran-on` and ends by itself.
const _standIn = r'''#!/bin/sh
case "$1 $2" in
  'pub get') exit 0 ;;
esac
if [ "$1" = test ]; then
  finish() {
    n=0
    while [ $n -lt 60 ]; do sleep 0.1; n=$((n+1)); done
    echo ended >> "$OPS30_STANDIN_RECORD"
    exit 143
  }
  trap finish TERM
  echo started >> "$OPS30_STANDIN_RECORD"
  n=0
  while [ $n -lt 300 ]; do sleep 0.1; n=$((n+1)); done
  echo ran-on >> "$OPS30_STANDIN_RECORD"
  exit 0
fi
exit 0
''';

/// How long one run waits for the stand-in to write that it started.
const _stoodUpWithin = Duration(seconds: 60);

/// How long one run waits for the gate to end after its signal.
const _endedWithin = Duration(seconds: 90);

/// How long one run waits, after the gate has ended, for the stand-in to
/// write how it ended, and then for the last of the gate's output, which the
/// stand-in shares while it lives: an ask the gate sends shows within seconds,
/// and being left to run on shows within the stand-in's own half minute.
const _howItEndedWithin = Duration(seconds: 75);

/// How long one run waits for the second ask to be answered: a run not made
/// to wait on what may never answer answers it within a second, and a run
/// that is so waited on has nothing else to tell.
const _answeredWithin = Duration(seconds: 20);

List<String> _lines(File record) =>
    record.existsSync() ? record.readAsLinesSync() : const [];

Future<bool> _eventually(
  bool Function() condition, {
  required Duration within,
}) async {
  final deadline = DateTime.now().add(within);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return true;
}

void main() {
  // On Windows a process sent any signal through its handle is terminated
  // outright, which nothing in it can watch, so these runs, which is where
  // watching is held to, are this machine's.
  final watchable = !Platform.isWindows;

  for (final (name, signal) in [
    ('SIGINT', ProcessSignal.sigint),
    ('SIGTERM', ProcessSignal.sigterm),
    ('SIGHUP', ProcessSignal.sighup),
  ]) {
    test(
      'a run of the test stage stopped by $name ends the tool that is '
      'running through its handle and exits with a failure',
      () async {
        final tree = TestTree();
        addTearDown(() => tree.root.deleteSync(recursive: true));
        final standIn = Directory.systemTemp.createTempSync(
          'craft-gate-stop-stand-in-',
        );
        addTearDown(() => standIn.deleteSync(recursive: true));
        final tool = File(p.join(standIn.path, 'dart'))
          ..writeAsStringSync(_standIn);
        Process.runSync('chmod', ['+x', tool.path]);
        final record = File(p.join(standIn.path, 'record'));

        final gate = await Process.start(
          Platform.resolvedExecutable,
          [
            '--packages=${packageConfigFile()}',
            p.join(Directory.current.path, 'bin', 'gate.dart'),
            'test',
          ],
          workingDirectory: tree.root.path,
          environment: {
            'PATH':
                '${standIn.path}:'
                '${Platform.environment['PATH']}',
            'OPS30_STANDIN_RECORD': record.path,
          },
        );
        // Each line is kept as it comes, for what the run says before its
        // end; the gate's last word is read only once its output has closed,
        // which its exit code does not wait for. What it warns is drained, so
        // a full pipe never holds it.
        final printed = <String>[];
        final printedAll = gate.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(printed.add)
            .asFuture<void>();
        final warned = gate.stderr.transform(utf8.decoder).join();

        final started = await _eventually(
          () => _lines(record).contains('started'),
          within: _stoodUpWithin,
        );
        expect(
          started,
          isTrue,
          reason:
              'the stand-in tool never stood up: '
              'the gate said: ${printed.join(' | ')}',
        );

        gate.kill(signal);
        final code = await gate.exitCode.timeout(_endedWithin);

        // Read after the gate's handle ended: the run that stops by falling to
        // the signal leaves its tool running until the tool's own bound ends
        // it, and only a tool the gate asked through its handle writes `ended`.
        final told = await _eventually(() {
          final lines = _lines(record);
          return lines.contains('ended') || lines.contains('ran-on');
        }, within: _howItEndedWithin);
        final lines = _lines(record);
        await printedAll.timeout(
          _howItEndedWithin,
          onTimeout: () => fail(
            "the gate's output was still open after "
            '${_howItEndedWithin.inSeconds} s; it said: '
            '${printed.join(' | ')}',
          ),
        );
        final warnings = await warned;
        expect(
          told,
          isTrue,
          reason:
              'the stand-in wrote nothing of how it '
              'ended; the gate said: ${printed.join(' | ')} $warnings',
        );
        expect(
          lines,
          contains('ended'),
          reason:
              'the tool was left running: '
              'its own record says how it ended: ${lines.join(', ')}',
        );
        expect(lines, isNot(contains('ran-on')));
        expect(code, 1, reason: 'warned: $warnings');
        expect(
          printed,
          contains('gate: test: FAILED'),
          reason: 'said: ${printed.join(' | ')}',
        );
        expect(printed.last, 'gate: failed: test');
      },
      skip: watchable
          ? false
          : 'a signal sent to a process on Windows terminates it',
      timeout: Timeout(Duration(minutes: 4)),
    );

    // The program this run starts is `test/unanswered_start_program.dart`:
    // the gate's own run of a stage that gives a tool back whose start never
    // answers. That wait has no bound, so no ask is owed the sitting-out of
    // it, and the second ask — the same ask asked again, as it is when a
    // person repeats Ctrl-C seeing nothing move — ends the program where it
    // stands, with the failure a stopped run answers with. What the first
    // stop could not end stands running: the end is the one ending such an
    // unanswered start leaves certain, and it is the end that gives the
    // operating system back whatever lock the program held.
    test(
      'a run asked again by $name while a tool it gave back still waits for '
      'its start ends the program at once, with a failure, and says so',
      () async {
        final tree = TestTree();
        addTearDown(() => tree.root.deleteSync(recursive: true));
        final gate = await Process.start(Platform.resolvedExecutable, [
          '--packages=${packageConfigFile()}',
          p.join(
            Directory.current.path,
            'test',
            'unanswered_start_program.dart',
          ),
        ], workingDirectory: tree.root.path);
        // The run owns this process to its end, and an ask that was waited on
        // has no end but this one.
        addTearDown(() => gate.kill(ProcessSignal.sigkill));
        final printed = <String>[];
        gate.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(printed.add);
        final standing = await _eventually(
          () => printed.contains(
            'gate: stand: a tool it gives back whose start does not answer',
          ),
          within: _stoodUpWithin,
        );
        expect(
          standing,
          isTrue,
          reason:
              'the give-back was never asked: '
              'the program said: ${printed.join(' | ')}',
        );
        gate.kill(signal);
        final heard = await _eventually(
          () => printed.contains(
            'gate: stopped: ending the tool that is running.',
          ),
          within: _stoodUpWithin,
        );
        expect(
          heard,
          isTrue,
          reason:
              'the first ask was never heard: '
              'the program said: ${printed.join(' | ')}',
        );
        gate.kill(signal);
        final answered = await _eventually(
          () => printed.contains(
            'gate: stopped again: the run has not ended, so it ends now.',
          ),
          within: _answeredWithin,
        );
        expect(
          answered,
          isTrue,
          reason:
              'the second ask was waited on, and what it waits for may '
              'never answer: the program said: ${printed.join(' | ')}',
        );
        expect(await gate.exitCode.timeout(_answeredWithin), 1);
      },
      skip: watchable
          ? false
          : 'a signal sent to a process on Windows terminates it',
      timeout: Timeout(Duration(minutes: 4)),
    );
  }
}
