import 'dart:async';
import 'dart:collection';

/// Code run with its microtasks held back, each batch of them let through by hand.
///
/// The state layer holds no timer and no clock, so everything it does after a call returns, or after
/// the engine tells that a task landed, is a microtask: a test that holds the microtasks back
/// decides, event by event, what happens between an ask and the round it starts, and can walk
/// through a great many orders of events in no time at all.
final class Turns {
  final Queue<void Function()> _held = Queue<void Function()>();

  /// Runs [body] with every microtask it schedules, and every one those schedule, held until
  /// [turn].
  R run<R>(R Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      scheduleMicrotask: (
        Zone self,
        ZoneDelegate parent,
        Zone zone,
        void Function() task,
      ) => _held.add(() => zone.run(task)),
    ),
  );

  /// Whether a microtask waits for [turn].
  bool get isPending => _held.isNotEmpty;

  /// Runs every microtask that waits, and every one they schedule: what happens once the code that
  /// is running has finished.
  void turn() {
    while (_held.isNotEmpty) {
      _held.removeFirst()();
    }
  }
}
