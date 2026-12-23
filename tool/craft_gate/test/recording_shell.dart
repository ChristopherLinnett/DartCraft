import 'dart:async';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// What `java -version` answers for a JDK of [major], where the real one
/// prints it: on standard error.
RunResult javaVersion(String major) =>
    RunResult(0, '', 'openjdk version "$major.0.1" 2026-01-20\n');

/// A [Shell] that records every command it is asked to run, read or capture
/// and answers what a test scripts, so a test can see that a rule stopped the
/// tools from running. Git is left to the machine's own, read or captured,
/// unless a test scripts its reads: the gate asks git which files a tree holds,
/// and a stand-in for that would be the test agreeing with itself.
///
/// Once the run has asked it to end its tool ([endRunning]) it answers as the
/// shell it stands in for does ([Shell.endRunning]): a run, capture or
/// conversation it scripts is refused, as a start that fails is, and a read
/// it scripts answers null; only a give-back ([giveBack]) still runs. Each
/// ask is still recorded.
final class RecordingShell implements Shell {
  /// A shell whose runs answer as [exitCodeOf] scripts them and whose
  /// captures answer as [captureOf] scripts them, each defaulting to a clean
  /// zero, and which records both. Its reads are the machine's own, or
  /// answer as [readOf] scripts them when it is given. A tool named in
  /// [real] is the machine's own for a run, a read and a capture alike,
  /// whatever is scripted, run through [system] when it is given.
  RecordingShell({
    this.exitCodeOf,
    this.captureOf,
    this.readOf,
    this.converseOf,
    this.giveBackOf,
    this.real = const {},
    this.scriptedToo,
    SystemShell? system,
  }) : _machine = system ?? SystemShell();

  /// The exit code to answer a command with, by what it was. A test stands
  /// in for what a tool would have written by writing it here.
  final int Function(
    String executable,
    List<String> arguments,
    Directory directory,
  )?
  exitCodeOf;

  /// What a [Shell.capture] of this command line answers.
  final RunResult Function(
    String executable,
    List<String> arguments,
    Directory directory,
  )?
  captureOf;

  /// What a [Shell.read] of this command line answers: null for a tool that
  /// failed or is not on the machine.
  final String? Function(
    String executable,
    List<String> arguments,
    Directory directory,
  )?
  readOf;

  /// What the tool of a [Shell.converse] prints in answer to what is said to
  /// it. A conversation is the machine's own where a test gives none.
  final Stream<List<int>> Function(
    String executable,
    List<String> arguments,
    Stream<List<int>> said,
  )?
  converseOf;

  /// What a [Shell.giveBack] of this command line answers. Where a test gives
  /// none, it answers as a run of it does: the exit code [exitCodeOf] scripts,
  /// with nothing printed.
  final RunResult Function(
    String executable,
    List<String> arguments,
    Directory directory,
  )?
  giveBackOf;

  /// The executables that run as the machine's own.
  final Set<String> real;

  /// The machine's own tools, one instance, so ending a real tool ends the
  /// one that is running.
  final SystemShell _machine;

  /// How many times the run was asked to end the tool it had started.
  int endings = 0;

  /// Whether the run has asked for its tool to be ended: from then on every
  /// tool but a give-back is refused.
  var _stopped = false;

  /// What a start asked for after the stop throws, as the shell's own does.
  static ProcessException _refused(String executable, List<String> arguments) =>
      ProcessException(
        executable,
        arguments,
        'not started: the run was stopped',
      );

  /// What an ending answers in place of the machine's, for a test of a
  /// process that would not end.
  ToolEnding? endingLeaves;

  /// Which commands of a tool in [real] answer as scripted all the same: a
  /// command that would reach beyond the machine, or one a test stops in.
  final bool Function(String executable, List<String> arguments)? scriptedToo;

  /// Whether this command line is the machine's own: a tool of [real] that
  /// [scriptedToo] does not script all the same.
  bool _isMachines(String executable, List<String> arguments) =>
      real.contains(executable) &&
      !(scriptedToo?.call(executable, arguments) ?? false);

  /// Every command asked to run, in order, with the folder it was asked to
  /// run in and the variables it was handed.
  final List<
    ({String command, Directory directory, Map<String, String>? environment})
  >
  ran = [];

  /// The time a command was given to end in, by its command line, for every
  /// run that was given one.
  final Map<String, Duration> timeouts = {};

  /// Every command asked to be captured, in the same shape.
  final List<
    ({String command, Directory directory, Map<String, String>? environment})
  >
  captured = [];

  /// Every command asked to be read, in the same shape.
  final List<({String command, Directory directory})> asked = [];

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
    Duration? timeout,
  }) async {
    ran.add((
      command: '$executable ${arguments.join(' ')}',
      directory: directory,
      environment: environment,
    ));
    if (timeout != null) {
      timeouts['$executable ${arguments.join(' ')}'] = timeout;
    }
    if (_isMachines(executable, arguments)) {
      return _machine.run(
        executable,
        arguments,
        directory: directory,
        environment: environment,
        timeout: timeout,
      );
    }
    if (_stopped) throw _refused(executable, arguments);
    return exitCodeOf?.call(executable, arguments, directory) ?? 0;
  }

  @override
  Future<String?> read(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) async {
    asked.add((
      command: '$executable ${arguments.join(' ')}',
      directory: directory,
    ));
    final scripted = readOf;
    if (scripted == null || _isMachines(executable, arguments)) {
      return _machine.read(executable, arguments, directory: directory);
    }
    if (_stopped) return null;
    return scripted(executable, arguments, directory);
  }

  @override
  Future<RunResult> capture(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
  }) async {
    captured.add((
      command: '$executable ${arguments.join(' ')}',
      directory: directory,
      environment: environment,
    ));
    // The one capture of git asks what a read cannot tell, which exit code it
    // ended with, so it is git's own wherever a read is.
    final asRead = executable == 'git' && readOf == null;
    if (asRead || _isMachines(executable, arguments)) {
      return _machine.capture(
        executable,
        arguments,
        directory: directory,
        environment: environment,
      );
    }
    if (_stopped) throw _refused(executable, arguments);
    return captureOf?.call(executable, arguments, directory) ??
        const RunResult(0, '', '');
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
  }) async {
    asked.add((
      command: '$executable ${arguments.join(' ')}',
      directory: directory,
    ));
    final scripted = converseOf;
    if (scripted == null) {
      return _machine.converse(
        executable,
        arguments,
        directory: directory,
        timeout: timeout,
        talk: talk,
      );
    }
    if (_stopped) throw _refused(executable, arguments);
    final said = StreamController<List<int>>();
    try {
      return await talk(scripted(executable, arguments, said.stream), said.add);
    } finally {
      unawaited(said.close());
    }
  }

  @override
  Future<RunResult> giveBack(
    String executable,
    List<String> arguments, {
    required Directory directory,
    required Duration timeout,
  }) async {
    ran.add((
      command: '$executable ${arguments.join(' ')}',
      directory: directory,
      environment: null,
    ));
    timeouts['$executable ${arguments.join(' ')}'] = timeout;
    if (_isMachines(executable, arguments)) {
      return _machine.giveBack(
        executable,
        arguments,
        directory: directory,
        timeout: timeout,
      );
    }
    return giveBackOf?.call(executable, arguments, directory) ??
        RunResult(
          exitCodeOf?.call(executable, arguments, directory) ?? 0,
          '',
          '',
        );
  }

  @override
  Future<ToolEnding> endRunning() {
    endings++;
    _stopped = true;
    final leaves = endingLeaves;
    return leaves == null ? _machine.endRunning() : Future.value(leaves);
  }

  /// Its gives back are answered as soon as they are asked, so no wait for
  /// a start of one ever stands.
  @override
  bool get awaitingStart => false;
}
