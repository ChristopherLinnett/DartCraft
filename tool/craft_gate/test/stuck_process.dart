import 'dart:async';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:test/test.dart';

/// A [ToolStarter] that starts each tool as [answer] says for its executable,
/// or as [Process.start] does when it says null.
ToolStarter startsAs(Future<Process>? Function(String executable) answer) =>
    (
      executable,
      arguments, {
      workingDirectory,
      environment,
      mode = ProcessStartMode.normal,
    }) =>
        answer(executable) ??
        Process.start(
          executable,
          arguments,
          workingDirectory: workingDirectory,
          environment: environment,
          mode: mode,
        );

/// Matches the answer that the tool of [process] did not end, by its number.
Matcher notEnded(Process process) =>
    isA<ToolNotEnded>().having((left) => left.process, 'process', process.pid);

/// A handle on a process that never ends, as one the system holds in a call
/// that cannot be interrupted, which no real process can be made to do. It
/// stands for no process: [kill] only records what it was sent, and [pid] is
/// a number nothing is ever sent to.
final class StuckProcess implements Process {
  /// What the handle was asked to send, in order.
  final signals = <ProcessSignal>[];

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    return true;
  }

  @override
  final Future<int> exitCode = Completer<int>().future;

  @override
  int get pid => 4242;

  @override
  final Stream<List<int>> stdout = StreamController<List<int>>().stream;

  @override
  final Stream<List<int>> stderr = StreamController<List<int>>().stream;

  /// Closed by a run with a limit, as it closes every tool's, and written to
  /// by nothing.
  @override
  final IOSink stdin = IOSink(StreamController<List<int>>());
}
