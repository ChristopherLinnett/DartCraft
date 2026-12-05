import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// What a captured run answers: the exit code beside what it printed.
final class RunResult {
  /// The run that ended with [exitCode], having printed [stdout] and
  /// [stderr].
  const RunResult(this.exitCode, this.stdout, this.stderr);

  /// How the process ended.
  final int exitCode;

  /// What it printed where the findings go.
  final String stdout;

  /// What it printed where its own progress and warnings go.
  final String stderr;
}

/// How the gate runs the tools it judges by, so a test can stand in for them.
///
/// A command is always an executable and a list of words, never a string a
/// shell would split, so what a test records is exactly what would have run.
abstract interface class Shell {
  /// Runs [executable] with [arguments] in [directory], its output going to
  /// the gate's own, and answers its exit code. Each entry of [environment]
  /// is added to the variables the process itself has, or stands in place of
  /// the one of its name. A process still running after [timeout] is ended as
  /// [endRunning] ends a tool, through its own handle and no other, and the run
  /// throws a [ToolTimedOut] that says what became of it; what the process
  /// started in turn is not signalled, and cannot hold the gate's output open,
  /// since the words reach it through pipes of the gate's own. With no
  /// [timeout], the run waits as long as the process does.
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
    Duration? timeout,
  });

  /// Runs [executable] with [arguments] in [directory] and answers what it
  /// printed, or null when it failed or could not start: a tool that is not
  /// on the machine answers as one that failed, and so does every read once
  /// [endRunning] has been asked, which ends a read as it ends every other
  /// tool: a tool asked to end may answer with success, having printed only
  /// part of what it would have.
  Future<String?> read(
    String executable,
    List<String> arguments, {
    required Directory directory,
  });

  /// Runs [executable] with [arguments] in [directory] holding its two
  /// streams apart, and answers both with the exit code.
  ///
  /// A tool whose verdict lives in what it prints is judged through this:
  /// the stage reads the tool's own lines, and shows them to whoever runs
  /// the gate, unchanged. [environment] joins the run as it does for [run].
  Future<RunResult> capture(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
  });

  /// Starts [executable] with [arguments] in [directory] and answers what
  /// [talk] makes of a conversation with it: [talk] is handed what the process
  /// prints as it prints it, and what says words to the process's input. The
  /// input is closed once [talk] has answered, and a process that has not
  /// ended within [timeout], the conversation and the end together, is ended
  /// through its own handle, as [endRunning] ends a tool, and the conversation
  /// throws a [ToolTimedOut] that says what became of it.
  Future<T> converse<T>(
    String executable,
    List<String> arguments, {
    required Directory directory,
    required Duration timeout,
    required Future<T> Function(
      Stream<List<int>> printed,
      void Function(List<int> words) say,
    )
    talk,
  });

  /// Runs [executable] with [arguments] in [directory] as what a stage gives
  /// back once its work is over, a simulator it booted among it, or as a
  /// step that finishes what is complete, a built parent made read-only, and
  /// answers its exit code beside what it printed. It is the one tool
  /// [endRunning] neither ends nor refuses, so a stopped run still gives back
  /// what its stage took, and it is waited for as [run] waits: as long as it
  /// takes, or, with a [timeout], ended at it through its own handle, as
  /// [endRunning] ends a tool, throwing a [ToolTimedOut] that says what
  /// became of it. The [timeout], where it is given, bounds the whole of it:
  /// the wait for its start is waited for under the same bound, and a start
  /// that has not answered at it throws a [ToolTimedOut] that says the start
  /// did not answer — never a refusal, which would say the give-back did not
  /// happen — and the shell is held open for it as it is for a start
  /// [endRunning] gave up on, so a handle that answers later is ended through
  /// it and the program stays for its ending.
  Future<RunResult> giveBack(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Duration? timeout,
  });

  /// Ends the tool this shell started with [run], [read], [capture] or
  /// [converse] that has not ended, through its own handle: asked to end, then
  /// killed. A tool whose start is under way is waited for and ended as soon
  /// as it stands. From here on every one of those four calls is refused, as
  /// a start that fails is, and starts nothing: only [giveBack] still starts
  /// a tool. A run stopped by a signal ends its tool with itself, so it goes
  /// on writing no longer than the lock is held. Answers what became of it;
  /// the [run] or [capture] of a tool that is not [ToolGone] stops waiting
  /// for it and answers a failure, and the [converse] of one throws. A start
  /// that answers after it was given up on is ended through the handle it
  /// gives. Nothing the tool started in turn is looked for or signalled: that
  /// is the tool's to end. On Windows the ask is itself the end: Dart's kill
  /// terminates a process outright there, so a tool has no grace to end what
  /// it started. A shell that stands in for tools ends nothing.
  Future<ToolEnding> endRunning();
}

/// What became of the tool [Shell.endRunning] was asked to end.
///
/// A type of its own because a process number is what a signal is aimed by:
/// an answer that is no process must never be able to travel as a number,
/// since the system reads a negative one as many processes at once.
sealed class ToolEnding {
  const ToolEnding();
}

/// No tool is left: the one that was running has gone, or none was.
final class ToolGone extends ToolEnding {
  /// The answer for a shell with nothing left at work.
  const ToolGone();
}

/// The tool did not end, whatever it was sent, and may still be at work.
final class ToolNotEnded extends ToolEnding {
  /// The tool of [process], which its handle reported.
  const ToolNotEnded(this.process);

  /// Its process number, for a person to look it up by.
  final int process;
}

/// The tool's start did not answer within the wait: no handle came, so there
/// is no number to name, and a process it may have started is at work unseen.
final class ToolStartUnanswered extends ToolEnding {
  /// The answer for a start that was given up on.
  const ToolStartUnanswered();
}

/// What a [Shell.run] or a [Shell.giveBack] with a limit, or a
/// [Shell.converse], throws when its tool was still running at the limit, once
/// the tool has been ended as [Shell.endRunning] ends one.
final class ToolTimedOut extends TimeoutException {
  /// The run of [executable] that outlived [limit] and left [left].
  ToolTimedOut(String executable, Duration limit, this.left)
    : super('$executable did not end', limit);

  /// What became of the tool: [ToolGone], or [ToolNotEnded] when it may still
  /// be at work, for whoever ran it to name. A run whose start had answered
  /// leaves one of these two; only a give-back given a timeout whose start
  /// never answered leaves [ToolStartUnanswered].
  final ToolEnding left;

  /// The words that end a sentence which says the tool did not end: none where
  /// it has gone since, the process that may still be at work where it would
  /// not end, and the start that never answered where that is what is known.
  String get atWork => switch (left) {
    ToolNotEnded(:final process) =>
      ', and process $process may still be at work',
    ToolStartUnanswered() => ', and its start did not answer',
    _ => '',
  };
}

/// How a process is started, in the shape of [Process.start], so a test can
/// hand [SystemShell] a process that never ends, which no real one can be
/// made to be once it is killed.
typedef ToolStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Map<String, String>? environment,
  ProcessStartMode mode,
});

/// How long a timed run waits, once its process has ended, for what that
/// process printed last to come through the pipes.
const _lastWordsGrace = Duration(seconds: 1);

/// The machine's own tools.
final class SystemShell implements Shell {
  /// The tool last started and not ended, from the moment its start is asked
  /// for, which a run stopped by a signal ends with itself, so no tool goes
  /// on writing after its run has gone. What a stage gives back is never it.
  Future<_Tool>? _running;

  /// Completed once the run has been stopped ([endRunning]): no tool starts
  /// from then on but what a stage gives back, and a wait for a tool's pipes
  /// lasts no longer than [endingWait] from then.
  final _stopped = Completer<void>();

  /// Whether the run has been stopped.
  bool get _ending => _stopped.isCompleted;

  /// Whether a tool this shell could not end may still be running.
  var _heldOpen = false;

  /// Completed once the wait for a start that never answered is given up, so
  /// the run that asked for it stops waiting as well.
  final _startGivenUp = Completer<void>();

  /// The ending of a tool whose start answered after it was given up on, which
  /// the program stays for: leaving sooner would leave it unkilled.
  Future<ToolEnding>? _lateEnding;

  /// The machine's own tools. [endingWait] is the one bound on every wait a
  /// stopped run makes for the tool its stop reached, except the wait between
  /// asking that tool to end and killing it, which [endGrace] bounds by
  /// itself; what a stage gives back is waited for as [giveBack] says.
  /// [starter] is what starts each tool.
  SystemShell({
    this.endingWait = const Duration(seconds: 5),
    this.endGrace = defaultEndGrace,
    this.starter = Process.start,
  });

  /// The grace [endGrace] gives by default, asked for and kept here so every
  /// program of the gate stops with the same one.
  ///
  /// A tool asked to end is given [endGrace], not [endingWait], because a
  /// tool that ends its own children needs longer than a signalled process
  /// needs to drop dead: `flutter test` runs each test file in its own
  /// tester, and its own handler for the ask ends every tester and waits
  /// before the tool itself exits. Three measured rounds of a real
  /// `flutter test -j 4` over eight test files that each hold an exclusive
  /// lock on their own scratch file and wait ended their live testers and
  /// exited 16, 18 and 24 ms after the ask, and freed every held lock at
  /// once after that. `xcodebuild test` is the tool that must end the most
  /// of a simulator's session besides its own run, and no proof of its end
  /// is had without a simulator to end in. Ten seconds is hundreds of times
  /// what the one tool whose end was measured took, so a tool slower than
  /// that on a loaded machine still goes by asking; and a run stopped at a
  /// tool that never ends waits fifteen seconds at it in all — this grace
  /// and [endingWait] after each signal — which is bounded and named. On
  /// Windows the ask ends a tool outright ([Shell.endRunning]), so no tool
  /// there has the grace to use.
  static const defaultEndGrace = Duration(seconds: 10);

  /// How long a stopped run waits for a tool: after each signal, for a start
  /// that has not answered, and for the output it or a helper of it holds
  /// open. A signalled process goes at once unless the system is holding it
  /// in a call that cannot be interrupted.
  final Duration endingWait;

  /// How long a stopped run waits after asking a tool to end before it kills
  /// the tool: long enough for a tool that ends what it started to be done
  /// with that before force follows the ask. The wait after the kill is
  /// [endingWait], as every other wait is.
  final Duration endGrace;

  /// What starts each tool: [Process.start], but in a test of a tool that
  /// will not end.
  final ToolStarter starter;

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
    Duration? timeout,
  }) => _whileRunning(
    executable,
    arguments,
    directory,
    environment,
    mode: timeout == null
        ? ProcessStartMode.inheritStdio
        : ProcessStartMode.normal,
    until: timeout == null
        ? (tool) => tool.ended
        : (tool) => _awaited(
            tool,
            executable,
            timeout,
            _Reading(tool, findings: stdout.add, warnings: stderr.add),
          ),
  );

  /// Waits for [tool], its input closed and its pipes read by [reading], and
  /// answers its exit code: [run] with a limit, and [giveBack]. The tool
  /// writes into pipes of this one and never into the streams this process
  /// inherited: a helper that outlives its tool would hold those open, and
  /// whoever reads the gate's output would wait on it after the gate had
  /// ended. A tool still running at [timeout], where one is given, is ended
  /// the one way every tool is, through its own handle, and a [ToolTimedOut]
  /// says what became of it. What it started in turn is left alone, so the
  /// wait for its last words is bounded instead.
  Future<int> _awaited(
    _Tool tool,
    String executable,
    Duration? timeout,
    _Reading reading,
  ) async {
    unawaited(tool.process.stdin.close().then<void>((_) {}, onError: (_) {}));
    final int code;
    if (timeout == null) {
      code = await tool.ended;
    } else {
      try {
        code = await tool.ended.timeout(timeout);
      } on TimeoutException {
        final left = await _ended(tool);
        await reading.end((_) async {});
        throw ToolTimedOut(executable, timeout, left);
      }
    }
    await reading.end(
      (closed) => closed.timeout(_lastWordsGrace, onTimeout: () {}),
    );
    return code;
  }

  @override
  Future<String?> read(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) async {
    // A capture, so a read is held for [endRunning] as every other tool is.
    try {
      final result = await capture(executable, arguments, directory: directory);
      // A tool the stop ended may answer the ask with success, so its exit
      // code cannot tell a whole answer from one cut short.
      return result.exitCode == 0 && !_ending ? result.stdout : null;
    } on ProcessException {
      return null;
    }
  }

  @override
  Future<RunResult> capture(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
  }) => _whileRunning(
    executable,
    arguments,
    directory,
    environment,
    mode: ProcessStartMode.normal,
    until: (tool) async {
      final printed = _Printed(tool);
      final exitCode = await tool.ended;
      // A tool that would not end, or a helper it left, holds its pipes open
      // while it lives, so a stopped run is owed no more of what was printed
      // than comes within its wait, whenever the stop comes.
      await printed.reading.end(_untilStopped);
      final (findings, warnings) = printed.taken;
      return RunResult(exitCode, findings, warnings);
    },
  );

  /// Waits for [closed] as long as it takes, but no longer than [endingWait]
  /// from the stop of the run, whether the stop came before this wait or
  /// comes during it.
  Future<void> _untilStopped(Future<void> closed) => Future.any([
    closed,
    _stopped.future.then((_) => closed.timeout(endingWait, onTimeout: () {})),
  ]);

  @override
  Future<RunResult> giveBack(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Duration? timeout,
  }) async {
    // Never held for [endRunning], so a stop neither refuses nor ends it.
    // Where a bound is given it is the bound of the whole of the give-back:
    // a run that has stopped to give something back has that bound to give it
    // in, and a start that never answers would otherwise wait forever.
    final starting = _started(
      executable,
      arguments,
      directory,
      null,
      ProcessStartMode.normal,
    );
    final begun = Stopwatch()..start();
    final _Tool tool;
    try {
      tool = timeout == null ? await starting : await starting.timeout(timeout);
    } on TimeoutException {
      // Nothing stands to end: there is no handle. What may stand once one
      // answers is a tool whose end is not known, so it is held for as it is
      // by [endRunning] when a stopped tool's start does not answer: should
      // the handle answer while the program is still here it is ended through
      // it, and the program's exit waits for that ending. The ask is answered
      // as the timing out it is, and not as a refusal: a give-back is what a
      // stopped run still does, and a refusal would say it did not.
      _heldOpen = true;
      unawaited(
        starting.then<void>((late) {
          _owedByExit(late);
        }, onError: (Object _) {}),
      );
      // The bound that just ran out: a give-back is only timed out here when
      // it was given one to run out of.
      throw ToolTimedOut(executable, timeout!, const ToolStartUnanswered());
    }
    begun.stop();
    final printed = _Printed(tool);
    final int exitCode;
    try {
      exitCode = await _awaited(
        tool,
        executable,
        timeout == null ? null : timeout - begun.elapsed,
        printed.reading,
      );
    } on ToolTimedOut catch (timed) {
      // The bound named is the whole one the give-back was given, of which
      // the start has spent its part: what a stage says is the minute it
      // gave, not what stood left when the start answered.
      throw ToolTimedOut(executable, timeout!, timed.left);
    }
    final (findings, warnings) = printed.taken;
    return RunResult(exitCode, findings, warnings);
  }

  @override
  Future<T> converse<T>(
    String executable,
    List<String> arguments, {
    required Directory directory,
    required Duration timeout,
    required Future<T> Function(
      Stream<List<int>> printed,
      void Function(List<int> words) say,
    )
    talk,
  }) => _whileRunning(
    executable,
    arguments,
    directory,
    null,
    mode: ProcessStartMode.normal,
    until: (tool) async {
      final words = tool.process.stdin;
      // A tool that has gone breaks the pipe, which its silence says already.
      unawaited(words.done.then<void>((_) {}, onError: (_) {}));
      unawaited(tool.process.stderr.drain<void>());
      Future<T> conversation() async {
        try {
          return await talk(tool.process.stdout, words.add);
        } finally {
          unawaited(words.close().then<void>((_) {}, onError: (_) {}));
        }
      }

      // The tool may outlive what is made of it, however that went, and one a
      // stopped run could not end may never answer.
      final ended = Future.any([
        conversation().whenComplete(() => tool.ended),
        tool._givenUp.future.then<T>(
          (_) => throw ToolTimedOut(
            executable,
            timeout,
            ToolNotEnded(tool.process.pid),
          ),
        ),
      ]);
      try {
        return await ended.timeout(timeout);
      } on ToolTimedOut {
        rethrow;
      } on TimeoutException {
        throw ToolTimedOut(executable, timeout, await _ended(tool));
      }
    },
  );

  @override
  Future<ToolEnding> endRunning() async {
    if (!_stopped.isCompleted) _stopped.complete();
    final starting = _running;
    if (starting == null) return const ToolGone();
    final _Tool tool;
    try {
      tool = await starting.timeout(endingWait);
    } on ProcessException {
      // It never stood, so there is nothing to end.
      return const ToolGone();
    } on TimeoutException {
      // Without a handle nothing can be ended yet, and a tool may stand after
      // this: the lock is kept for it, and the run no longer waits. Should the
      // handle come while the program is still here, it is ended through it;
      // a start that fails by then has left nothing to end.
      _heldOpen = true;
      if (!_startGivenUp.isCompleted) _startGivenUp.complete();
      unawaited(
        starting.then<void>((late) {
          _owedByExit(late);
        }, onError: (Object _) {}),
      );
      return const ToolStartUnanswered();
    }
    return _ended(tool);
  }

  /// Takes the ending of a start that answered past its bound as what the
  /// program's exit owes, behind whatever ending an earlier given-up start
  /// owed before it: a stopped run may give up on the tool it ends and on a
  /// give-back whose start stays silent past its minute, and none of what
  /// those starts finally start may still be at work when the program ends.
  void _owedByExit(_Tool answer) {
    final owed = _lateEnding;
    _lateEnding = owed == null
        ? _ended(answer)
        : owed.then((_) => _ended(answer));
  }

  /// Ends the program now, with the [exitCode] already set, when a tool could
  /// not be ended: its process would hold the program open for as long as it
  /// lives, after the run has said so and left the lock for it. Each late
  /// late start has answered by then is seen ended first, which takes a
  /// bounded time. A run with no such tool ends by itself, and this does
  /// nothing.
  Future<void> exitIfHeldOpen() async {
    if (!_heldOpen) return;
    // A terminal that has closed fails this as it fails every other write.
    await stdout.flush().then<void>((_) {}, onError: (Object _) {});
    await _lateEnding;
    exit(exitCode);
  }

  /// Ends [tool], noting when it could not be ended.
  Future<ToolEnding> _ended(_Tool tool) async {
    final left = await tool.end(grace: endGrace, kill: endingWait);
    if (left is! ToolGone) _heldOpen = true;
    return left;
  }

  /// The start of [executable] with [arguments] in [directory], through
  /// [starter], as the tool it stands as.
  Future<_Tool> _started(
    String executable,
    List<String> arguments,
    Directory directory,
    Map<String, String>? environment,
    ProcessStartMode mode,
  ) => starter(
    executable,
    arguments,
    workingDirectory: directory.path,
    environment: environment,
    mode: mode,
  ).then(_Tool.new);

  /// Starts a tool and answers what [until] makes of it, holding it for
  /// [endRunning] from the moment its start is asked for until it is done.
  /// Once the run is stopped nothing is started: the stop ends what runs, and
  /// a tool that stands after it would be one more for it to end.
  Future<T> _whileRunning<T>(
    String executable,
    List<String> arguments,
    Directory directory,
    Map<String, String>? environment, {
    required ProcessStartMode mode,
    required Future<T> Function(_Tool tool) until,
  }) async {
    if (_ending) {
      throw ProcessException(
        executable,
        arguments,
        'not started: the run was stopped',
      );
    }
    final starting = _started(
      executable,
      arguments,
      directory,
      environment,
      mode,
    );
    _running = starting;
    try {
      final tool = await Future.any([
        starting,
        _startGivenUp.future.then<_Tool>(
          (_) => throw ProcessException(
            executable,
            arguments,
            'its start did not answer within ${endingWait.inMilliseconds} ms '
            'of the run being stopped, and is no longer waited for',
          ),
        ),
      ]);
      // A stop that came while the start was under way ends this tool as it
      // stands ([endRunning]), so what it prints as it ends is read from now.
      return await until(tool);
    } finally {
      if (identical(_running, starting)) _running = null;
    }
  }
}

/// The reading of a tool's two pipes, from its start so neither fills, each
/// chunk handed to [findings] or [warnings] as it comes, until the reading is
/// ended ([end]).
final class _Reading {
  _Reading(
    _Tool tool, {
    required void Function(List<int> chunk) findings,
    required void Function(List<int> chunk) warnings,
  }) : _findings = tool.process.stdout.listen(findings),
       _warnings = tool.process.stderr.listen(warnings) {
    _closed = Future.wait([
      _findings.asFuture<void>(),
      _warnings.asFuture<void>(),
    ]).then<void>((_) {}, onError: (Object _) {});
  }

  final StreamSubscription<List<int>> _findings;
  final StreamSubscription<List<int>> _warnings;

  /// Completed once both pipes have closed.
  late final Future<void> _closed;

  /// Waits for what [wait] makes of the closing of both pipes, and then stops
  /// reading them: a pipe still read keeps this program alive, and what a
  /// tool left running may hold its pipes open for as long as it lives.
  Future<void> end(Future<void> Function(Future<void> closed) wait) async {
    await wait(_closed);
    await _findings.cancel();
    await _warnings.cancel();
  }
}

/// What a tool prints where findings go and where warnings go, kept as it
/// comes by its [reading]. What a tool prints is judged as it is, and bytes no
/// encoding names are kept as they came: a verdict must not rest on how one
/// line decodes.
final class _Printed {
  _Printed(_Tool tool) {
    reading = _Reading(tool, findings: _findings.add, warnings: _warnings.add);
  }

  final _findings = BytesBuilder();
  final _warnings = BytesBuilder();

  /// The reading of the tool's pipes, which whoever waits for the tool ends.
  late final _Reading reading;

  /// What was printed where findings go and where warnings go, once the
  /// [reading] has ended.
  (String, String) get taken {
    const decode = Utf8Decoder(allowMalformed: true);
    return (
      decode.convert(_findings.takeBytes()),
      decode.convert(_warnings.takeBytes()),
    );
  }
}

/// What the run of a tool that could not be ended answers: it has no exit
/// code, and a run that stops waiting for it has failed. An exit code only: it
/// names no process and is never handed to a signal.
const _notEnded = -1;

/// A tool this shell started, ended through its own handle and no other. What
/// it started itself is the tool's to end, and is neither looked for nor
/// signalled from here.
final class _Tool {
  _Tool(this.process);

  /// The handle [Process.start] gave for this tool.
  final Process process;

  /// Completed when [end] has given up on the tool.
  final _givenUp = Completer<int>();

  /// The one ending of this tool, however many ask for it.
  Future<ToolEnding>? _ending;

  /// How the tool ended, or [_notEnded] once [end] has given up on it, since
  /// its exit code may never come.
  Future<int> get ended => Future.any([process.exitCode, _givenUp.future]);

  /// Asks the tool to end, then kills it when it does not, waiting [grace]
  /// after the ask for a tool that ends what it started, and [kill] after
  /// the kill. Answers [ToolGone] once it has gone, and [ToolNotEnded] when
  /// it has not, so a lock is kept for it.
  Future<ToolEnding> end({required Duration grace, required Duration kill}) =>
      _ending ??= _signalled(grace: grace, kill: kill);

  Future<ToolEnding> _signalled({
    required Duration grace,
    required Duration kill,
  }) async {
    for (final ask in {
      ProcessSignal.sigterm: grace,
      ProcessSignal.sigkill: kill,
    }.entries) {
      process.kill(ask.key);
      final gone = await process.exitCode
          .then((_) => true)
          .timeout(ask.value, onTimeout: () => false);
      if (gone) return const ToolGone();
    }
    _givenUp.complete(_notEnded);
    return ToolNotEnded(process.pid);
  }
}
