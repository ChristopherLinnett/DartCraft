// The measuring program's own rules, run on the host with stand-in calls: one deadline ends it however a call
// it waits on stands, naming that call; its last word is the last thing it says, whatever answers late and however
// its end was written; and the call in flight across a freeze is told by its own times.

import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:flutter_test/flutter_test.dart';

import '../../tool/measure_lifecycle.dart'
    show MeasuringRun, beat, callAcross, doneWord, endMeasuring;

/// The rows and the lines a run of [endMeasuring] wrote, each in its order and all of them in one.
final class Written {
  final List<Map<String, Object?>> rows = <Map<String, Object?>>[];
  final List<String> lines = <String>[];

  /// Every row and every line, in the order they were written.
  final List<Object> all = <Object>[];

  /// A row of [kind], kept with its kind.
  void row(String kind, Map<String, Object?> row) {
    final Map<String, Object?> kept = <String, Object?>{'kind': kind, ...row};
    rows.add(kept);
    all.add(kept);
  }

  /// A line said.
  void say(String line) {
    lines.add(line);
    all.add(line);
  }
}

/// A call made by a measuring run, as `_freeze` keeps it: from [start] to [end], in milliseconds of the wall clock.
Map<String, Object?> call(int n, int start, int end) => <String, Object?>{
  'n': n,
  'startMillis': start,
  'endMillis': end,
  'outcome': 'answered',
};

void main() {
  group('one deadline', () {
    const Duration limit = Duration(milliseconds: 300);

    test('ends a run whose call never answers at the deadline, naming the call '
        'it was waiting on, and says the last word', () async {
      final Written written = Written();
      final Stopwatch took = Stopwatch()..start();
      await endMeasuring(
        limit,
        (MeasuringRun run) async {
          await run.on('the engine\'s start', Future<void>.value);
          await run.on(
            'the part freeze',
            () => run.on('frameBytes call 7', () => Completer<void>().future),
          );
        },
        row: written.row,
        say: written.say,
      ).timeout(limit * 10);
      expect(took.elapsed, greaterThanOrEqualTo(limit));
      expect(written.rows, <Map<String, Object?>>[
        <String, Object?>{
          'kind': 'overdue',
          'limitSeconds': limit.inMilliseconds / 1000,
          'waitingOn': <String>['the part freeze', 'frameBytes call 7'],
        },
      ]);
      expect(written.lines, <String>[doneWord]);
    });

    test('waits for a long call to its end within the deadline, as for a call '
        'across a freeze, and ends done', () async {
      final Written written = Written();
      bool answered = false;
      await endMeasuring(
        limit * 4,
        (MeasuringRun run) async {
          await run.on(
            'frameBytes call 7',
            () => Future<void>.delayed(limit, () => answered = true),
          );
          expect(run.pending, isEmpty);
        },
        row: written.row,
        say: written.say,
      ).timeout(limit * 20);
      expect(answered, isTrue);
      expect(written.rows, <Map<String, Object?>>[
        <String, Object?>{'kind': 'done'},
      ]);
      expect(written.lines, <String>[doneWord]);
    });

    test(
      'ends a run that fails with what it threw, and says the last word',
      () async {
        final Written written = Written();
        await endMeasuring(
          limit,
          (MeasuringRun run) async {
            await run.on('the show after the thaw', Future<void>.value);
            throw StateError('the preview went away');
          },
          row: written.row,
          say: written.say,
        ).timeout(limit * 10);
        expect(written.rows, <Map<String, Object?>>[
          <String, Object?>{
            'kind': 'failed',
            'error': 'Bad state: the preview went away',
          },
        ]);
        expect(written.lines, <String>[doneWord]);
      },
    );
  });

  group('the last word', () {
    const Duration limit = Duration(milliseconds: 300);

    test('comes after every row: a show that answers after the deadline, as in '
        'the moments before the program exits, writes nothing after it, and a '
        'call answered before the deadline stands', () async {
      final Written written = Written();
      final Completer<void> show = Completer<void>();
      final Completer<void> tried = Completer<void>();
      await endMeasuring(
        limit,
        (MeasuringRun run) async {
          run.row('call', <String, Object?>{'n': 1});
          await run.on('the show after the thaw', () => show.future);
          run.row('thawed', <String, Object?>{'showAfter': 2});
          tried.complete();
        },
        row: written.row,
        say: written.say,
      ).timeout(limit * 10);
      show.complete();
      await tried.future.timeout(limit * 10);
      expect(written.all, <Object>[
        <String, Object?>{'kind': 'call', 'n': 1},
        <String, Object?>{
          'kind': 'overdue',
          'limitSeconds': limit.inMilliseconds / 1000,
          'waitingOn': <String>['the show after the thaw'],
        },
        doneWord,
      ]);
    });

    test('is said when writing the failure throws, and that throw comes after '
        'it', () async {
      final Written written = Written();
      await expectLater(
        endMeasuring(
          limit,
          (_) async => throw StateError('the preview went away'),
          row: (String kind, Map<String, Object?> row) {
            if (kind == 'failed') {
              throw const FileSystemException('the disk is full');
            }
            written.row(kind, row);
          },
          say: written.say,
        ).timeout(limit * 10),
        throwsA(isA<FileSystemException>()),
      );
      expect(written.all, <Object>[doneWord]);
    });
  });

  group('the call across a freeze', () {
    // The beat that last ran on time, and the late one, 50 s later: the process stood still between.
    const (int, int) gap = (10000, 60000);
    final int beatMillis = beat.inMilliseconds;

    test(
      'is the frozen call when its answer was kept before the late beat ran',
      () {
        expect(
          callAcross(gap, <Map<String, Object?>>[
            call(0, 9900, 9950),
            call(1, 9950, gap.$2 - 5),
            call(2, gap.$2 - 4, gap.$2 + 40),
          ]),
          1,
        );
      },
    );

    test(
      'is the frozen call when the late beat ran before its answer was kept',
      () {
        expect(
          callAcross(gap, <Map<String, Object?>>[
            call(0, 9900, 9950),
            call(1, 9950, gap.$2 + 10),
            call(2, gap.$2 + 11, gap.$2 + 50),
          ]),
          1,
        );
      },
    );

    test(
      'is the frozen call when it began in the last beat before the standstill',
      () {
        expect(
          callAcross(gap, <Map<String, Object?>>[
            call(0, 9900, gap.$1 + beatMillis - 1),
            call(1, gap.$1 + beatMillis - 1, gap.$2 + 10),
            call(2, gap.$2 + 11, gap.$2 + 50),
          ]),
          1,
        );
      },
    );

    test('is none when no call was in flight across the standstill', () {
      expect(
        callAcross(gap, <Map<String, Object?>>[
          call(0, 9000, 9100),
          call(1, gap.$2 + 1000, gap.$2 + 1050),
        ]),
        -1,
      );
    });
  });
}
