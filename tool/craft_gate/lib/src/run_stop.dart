import 'dart:async';
import 'dart:io';

import 'shell.dart';

/// Whether a run of the gate has been stopped, and what became of the tool the
/// stop ended: the one answer every part of the run reads, made once by
/// [hearStops] from the signals the run is handed.
///
/// The gate reads [stopped] before and after each stage, and the `ios` stage
/// before each step of its own, so none of them starts after the stop; a tool
/// any part asks for after it is refused ([Shell.endRunning]), but for what
/// is given back ([Shell.giveBack]). A part with something to say when the
/// stop comes waits on [came], and one that would shut down or give back what
/// the stopped tool may still be at work in reads [ended] first. No part
/// listens to the signals itself: a stream may take one listener, and one
/// that is listened to late hands its listener nothing that came before.
final class RunStop {
  RunStop._();

  /// The stop of a run that nothing stops: it never comes.
  static final never = RunStop._();

  final _came = Completer<void>();

  Future<ToolEnding>? _ended;

  /// Whether the stop has come.
  bool get stopped => _came.isCompleted;

  /// Completes when the stop comes, and at once for a part that asks after it
  /// has come.
  Future<void> get came => _came.future;

  /// What became of the tool the stop ended, as [Shell.endRunning] answers it
  /// once that tool has gone as far as it will; null until the stop comes. A
  /// tool that is not [ToolGone] may still write where it wrote, and still
  /// work under the lock it was started under.
  Future<ToolEnding>? get ended => _ended;
}

/// The stop of a run, heard on [signals] by their one listener, which the
/// answered subscription is, until the run cancels it at its end: the first
/// event ends the tool [shell] has running ([Shell.endRunning]), whose answer
/// the stop keeps ([RunStop.ended]), makes the stop come, and has [said] say
/// so, once. A later event can only come while the run is still waiting to
/// end, and every wait of a stopped run is bounded — except the wait of a
/// tool given back for a start that has not answered ([Shell.awaitingStart]),
/// which has no bound and may never answer. Such a second ask is therefore
/// not waited on: [askedAgain] says it, and the program ends where it
/// stands, with the failure a stopped run answers with, as a signal that
/// finds nothing watching ends a program at once. The operating system gives
/// the program's locks back when it ends; what that first stop could not end
/// runs on of its own, unseen and no longer the run's to end. A second ask
/// with no such wait standing is the impatient typing of a run already on
/// its way out, and passes unheard, as it ever did. With no [signals] there
/// is no subscription, and the stop never comes.
(RunStop, StreamSubscription<void>?) hearStops(
  Stream<void>? signals, {
  required Shell shell,
  required void Function() said,
  required void Function() askedAgain,
}) {
  final stop = RunStop._();
  final heard = signals?.listen((_) {
    if (!stop.stopped) {
      stop._ended = shell.endRunning();
      stop._came.complete();
      said();
      return;
    }
    if (!shell.awaitingStart) return;
    askedAgain();
    unawaited(() async {
      try {
        // The words reach whoever asked before the end, a pipe holding
        // them until it is read.
        await stdout.flush();
      } finally {
        exit(1);
      }
    }());
  });
  return (stop, heard);
}

/// The signals a run of the gate is stopped by, as one stream for [hearStops]:
/// Ctrl-C, the ask of a terminal that closed, and the ask a timeout or a
/// supervising program sends. Dart watches the first two on every system and
/// SIGTERM on every one but Windows, where it keeps its default. How the stop
/// then ends the tool that is running, Windows included, is
/// [Shell.endRunning]'s.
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
