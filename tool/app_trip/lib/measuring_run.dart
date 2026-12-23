// How both examples' measuring programs run and end: one deadline over every call a run waits on, each named while
// it is waited on, and a last word said whatever ended it, so whoever started the program always hears its end and
// what it hung on.

// The rows are the programs' output.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The word a program's last line is, whatever ended it, which whoever started it waits for, but where a program names
/// its failure there ([endMeasuring]). A program writes it as it writes its every line, behind its own prefix.
const String doneWord = 'DONE';

/// The deadline of a program that measures one fixed thing, with no hand and no script to wait for: such a run is over
/// in a few minutes, so one that still waits after this waits on a call that never answers.
const Duration fixedRunLimit = Duration(minutes: 15);

/// A measuring run: the calls it waits on, each named while it is, so that a run its deadline ends can say which it
/// was; and the one writer of its rows, which writes nothing once the run has ended, so the program's last word
/// comes after every row of it.
///
/// A run that has ended begins no call and keeps nothing more, though its program may live on for a moment before it
/// exits. A call in flight at the deadline goes on to its own answer, a call of many steps too, and may answer in that
/// moment: [on] makes no call after it and [row] writes nothing of it. Before a program does anything else with an
/// answer, as keep a file of a picture or show what is next, it asks [ended].
final class MeasuringRun {
  MeasuringRun._(this._write);

  final void Function(String kind, Map<String, Object?> row) _write;
  final List<_Wait> _pending = <_Wait>[];
  bool _ended = false;

  /// The calls waited on now, the outermost first.
  List<String> get pending => <String>[
    for (final _Wait wait in _pending) wait.what,
  ];

  /// Whether the run has ended: its measurement has, or its deadline came.
  bool get ended => _ended;

  /// Writes [row] of [kind], or nothing once the run has ended: a call that answers after the end, as a show may in
  /// the moments before the program exits, adds nothing after the last word.
  void row(String kind, Map<String, Object?> row) {
    if (!_ended) {
      _write(kind, row);
    }
  }

  /// Makes [call] and waits for it, named [what] from before it is made until it has answered, so a call it makes
  /// in its turn is named after it. Once the run has ended the call is not made, and this throws a [RunEnded], which
  /// ends a measurement that goes on after its deadline at the next call it would make.
  Future<T> on<T>(String what, Future<T> Function() call) async {
    if (_ended) {
      throw RunEnded(what);
    }
    final _Wait wait = _Wait(what);
    _pending.add(wait);
    try {
      return await call();
    } finally {
      _pending.remove(wait);
    }
  }
}

/// What [MeasuringRun.on] throws in place of the call [what], which it did not make because the run had ended.
final class RunEnded implements Exception {
  /// The refusal of the call [what].
  const RunEnded(this.what);

  /// The name of the call that was not made.
  final String what;

  @override
  String toString() => 'RunEnded: $what was not begun, since the run had ended';
}

/// One call waited on, told from another of the same name by its identity.
final class _Wait {
  _Wait(this.what);

  final String what;
}

/// Runs [measure] under one deadline, [limit], over every call it waits on, and ends as the program ends: with a
/// `done` row when it ended within it, a `failed` row with what it threw, or an `overdue` row naming the calls it
/// was still waiting on when the deadline came, the outermost first; and then, whatever came, with [doneWord], its
/// last word. A call that takes long, as one across a freeze does, is waited for to its end within the deadline.
/// [row] writes a row of the program's, the run's own and the end's alike, and [say] its last line.
///
/// Where [namesFailure], the last word of a run that failed is `FAILED` and what it threw in place of [doneWord], for a
/// program whose reader tells the two apart by its last line. A run its deadline ended says [doneWord] there too.
///
/// The run has ended from the moment its measurement ends or the deadline comes, and from then on it begins no call and
/// writes no row of its own ([MeasuringRun]). The last word is said however the end itself was written: a write of it
/// that throws is thrown after the word.
Future<void> endMeasuring(
  Duration limit,
  Future<void> Function(MeasuringRun run) measure, {
  required void Function(String kind, Map<String, Object?> row) row,
  required void Function(String line) say,
  bool namesFailure = false,
}) async {
  final MeasuringRun run = MeasuringRun._(row);
  final Completer<List<String>?> ended = Completer<List<String>?>();
  void end(void Function() how) {
    if (!ended.isCompleted) {
      run._ended = true;
      how();
    }
  }

  final Timer deadline = Timer(
    limit,
    () => end(() => ended.complete(run.pending)),
  );
  unawaited(
    measure(run).then(
      (_) => end(() => ended.complete(null)),
      onError: (Object error, StackTrace stack) =>
          end(() => ended.completeError(error, stack)),
    ),
  );
  String last = doneWord;
  try {
    final List<String>? overdue = await ended.future;
    if (overdue == null) {
      row('done', <String, Object?>{});
    } else {
      row('overdue', <String, Object?>{
        'limitSeconds': limit.inMilliseconds / 1000,
        'waitingOn': overdue,
      });
    }
  } on Object catch (error) {
    if (namesFailure) {
      last = 'FAILED $error';
    }
    row('failed', <String, Object?>{'error': '$error'});
  } finally {
    deadline.cancel();
    say(last);
  }
}

/// Runs [measure] as a program that measures one fixed thing, called [name], under one deadline, [limit]
/// ([endMeasuring]). Each row is a line `<name> <json>`, printed, and the same JSON a line of `<name>_rows.jsonl`, the
/// name in lower case, in the app's temporary folder, begun afresh. The last line, printed alone, is `<name> DONE`,
/// or `<name> FAILED` and what the measurement threw. The future completes in the very turn of the event loop that line
/// is printed in, so a program that exits as it does is answered by no call in flight between the two. [written] makes
/// the JSON of a row, which has its kind first as its `part` where none is given.
Future<void> measureFixed(
  String name,
  Future<void> Function(MeasuringRun run) measure, {
  Duration limit = fixedRunLimit,
  Map<String, Object?> Function(String kind, Map<String, Object?> row) written =
      _asPart,
}) async {
  final File rows = File(
    '${Directory.systemTemp.path}/${name.toLowerCase()}_rows.jsonl',
  );
  if (rows.existsSync()) {
    rows.deleteSync();
  }
  await endMeasuring(
    limit,
    measure,
    row: (String kind, Map<String, Object?> row) {
      final String line = jsonEncode(written(kind, row));
      print('$name $line');
      rows.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    },
    say: (String word) => print('$name $word'),
    namesFailure: true,
  );
}

Map<String, Object?> _asPart(String kind, Map<String, Object?> row) =>
    <String, Object?>{'part': kind, ...row};

/// What a program exits with once [ending], its [endMeasuring], is over: 0, or 1 when the end could not be written.
/// The last word was said all the same and nothing is printed after it, so the exit is what says so.
Future<int> exitCodeAfter(Future<void> ending) async {
  try {
    await ending;
    return 0;
  } on Object {
    return 1;
  }
}
