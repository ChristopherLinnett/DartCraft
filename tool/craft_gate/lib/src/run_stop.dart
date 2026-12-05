import 'dart:async';
import 'dart:io';

import 'shell.dart';

/// Whether a run has been stopped, and when: the one answer every part of the
/// run reads, made once by [runStoppable] from the signals the run is handed.
///
/// The gate reads [stopped] before each stage, an update before each step
/// from the parent's build or the pin's write on, and the `ios` stage before
/// each of its own, so none of them starts after the stop; a part that starts
/// after it finds it come already, and a tool any part starts after it is
/// ended as it starts ([Shell.endRunning]). A part with something to say when
/// the stop comes waits on [came]. No part listens to the signals itself: a
/// stream may take one listener, and one that is listened to late hands its
/// listener nothing that came before.
final class RunStop {
  RunStop._();

  /// The stop of a run that nothing stops: it never comes.
  static final never = RunStop._();

  final _came = Completer<void>();

  /// Whether the stop has come.
  bool get stopped => _came.isCompleted;

  /// Completes when the stop comes, and at once for a part that asks after it
  /// has come.
  Future<void> get came => _came.future;
}

/// Runs [run], stopped by the first event of [signals], whose one listener
/// this is from the run's first step to its last.
///
/// The stop is said once, as [command]'s, the tool that is running is ended
/// through [shell]'s one way of ending a tool ([Shell.endRunning]), and every
/// part of [run] reads the [RunStop] it is handed. Answers what [run] answers,
/// but a failure in place of a pass once the stop has come, since a stopped
/// run never answers a pass; and a failure, said, in place of what a step
/// throws once the stop has come, since a step whose tool the stop ended may
/// take what is missing for a fault of the tree. The listening ends with the
/// run, which answers only once the tool the stop ended has gone, within the
/// shell's own bounds.
Future<int> runStoppable(
  Stream<void>? signals, {
  required String command,
  required Shell shell,
  required void Function(String line) say,
  required Future<int> Function(RunStop stop) run,
}) async {
  final stop = RunStop._();
  Future<ToolEnding>? ending;
  final heard = signals?.listen((_) {
    if (stop.stopped) return;
    stop._came.complete();
    say('$command: stopped: ending the tool that is running.');
    ending = shell.endRunning();
  });
  try {
    final code = await run(stop);
    return stop.stopped && code == 0 ? 1 : code;
  } catch (error) {
    if (!stop.stopped) rethrow;
    say('$command: stopped: the step at work then threw: $error');
    return 1;
  } finally {
    await heard?.cancel();
    await ending;
  }
}

/// The signals a run of the gate or of an update is stopped by, as one stream
/// for [runStoppable]: Ctrl-C, the ask of a terminal that closed, and the ask
/// a timeout or a supervising program sends. Dart watches the first two on
/// every system and SIGTERM on every one but Windows, where it keeps its
/// default.
Stream<void> stopSignals() => watchedSignals([
  ProcessSignal.sigint,
  ProcessSignal.sighup,
  if (!Platform.isWindows) ProcessSignal.sigterm,
]);

/// [signals] as one stream of events, each signal watched only while the
/// stream has its listener. A watch holds the signal's default action back and
/// keeps the program alive, so the program stops by its own arrangement,
/// ending what it has running, and not by dropping dead. A signal that comes
/// before the listener keeps its default, so a program with nothing yet to
/// give back ends at once, and one whose run has ended holds no signal open.
Stream<void> watchedSignals(List<ProcessSignal> signals) {
  final watches = <StreamSubscription<ProcessSignal>>[];
  late final StreamController<void> events;
  events = StreamController<void>(
    onListen: () {
      for (final signal in signals) {
        watches.add(signal.watch().listen((_) => events.add(null)));
      }
    },
    onCancel: () async {
      for (final watch in watches) {
        await watch.cancel();
      }
      watches.clear();
    },
  );
  return events.stream;
}
