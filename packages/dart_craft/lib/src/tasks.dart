// What an engine tells of its background tasks, which land with no call of an app's: the words as
// an app hears them, and the one place the bridge's messages of them are read.

import 'dart:async';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'craft_exception.dart';
import 'generated/bridge.g.dart';
import 'json_decoding.dart';

/// One word an engine says of its background tasks: [TaskLanded] for a task that landed, and [TasksMissed] for
/// tasks that may have landed untold.
///
/// A background task, such as an import started with `background: true`, lands by itself: the engine applies it to
/// its document on its own thread, with no call of the app's, and then says so. So an app that keeps anything of the
/// engine's document hears here when to read it again. Which tasks an engine has, and what a task's record holds, are
/// its Craft app's own: nothing here names one.
///
/// The type is sealed, so a `switch` that names both kinds is exhaustive.
sealed class TaskEvent {
  /// A word of one of the two kinds.
  const TaskEvent();
}

/// A task that landed: the engine has applied it to its document. A task that lands is told once, as this or within a
/// [TasksMissed] (`CraftEngine.tasks` says when), so an app holds no count of the tasks it was told of.
final class TaskLanded extends TaskEvent {
  /// The landing of the task the engine keeps [record] of.
  const TaskLanded(this.record);

  /// The engine's record of the task, as JSON: the one its Craft app keeps of every task that has ended, as that app
  /// writes it.
  final Object? record;

  @override
  String toString() => 'TaskLanded($record)';
}

/// Tasks may have landed that were not told: so many landed at once that the engine's record of its tasks may have
/// let the oldest go before they were read, which it says before the landings it kept; or the native side began to
/// send, or let landings go that waited past [maxTaskBacklogWords] or [maxTaskBacklogBytes], as `CraftEngine.tasks`
/// says. What a task that was not told did is in the engine's document, and in no record, so whoever keeps anything of
/// the document reads it again.
final class TasksMissed extends TaskEvent {
  /// The word that tasks may have landed untold.
  const TasksMissed();

  @override
  String toString() => 'TasksMissed()';
}

/// The most words of one engine's background tasks that wait natively to be sent to Dart. Past it, what waits is let
/// go and told as one [TasksMissed]: the main thread, which every word is sent on, is that far behind, and an app reads
/// its document again on that word anyway. More than an engine that keeps the records of its newest 50 tasks tells at
/// once. The native sides hold their own constant of this number, and a test holds the three to one.
const int maxTaskBacklogWords = 64;

/// The most bytes of records of one engine's background tasks that wait natively to be sent to Dart, counted as the
/// UTF-8 they cross as. Past it, what waits is let go and told as one [TasksMissed], so a record larger than this is
/// told so alone. It is [nativeReplyBytes], the most a reply crosses the channel as bytes, since every word crosses
/// so. The native sides hold their own constant of this number, and a test holds the three to one.
const int maxTaskBacklogBytes = nativeReplyBytes;

/// The task words of one bridge: the one place that listens to the native side's messages of them, and hands each to
/// the engine it names.
///
/// An app never makes one: an engine's own `CraftEngine.tasks` goes through the shared bridge's.
@internal
final class Tasks {
  /// The task words that come from [events], which is listened to once, from the first listener of any engine's words
  /// on: an event channel has one listener.
  Tasks(Stream<TaskEventMessage> Function() events)
    : _events = events().asBroadcastStream();

  final Stream<TaskEventMessage> _events;

  /// The words of the engine under [handle], in the order the native side told them.
  ///
  /// A landing's record that is not JSON is told as an [InternalErrorException], in the place of that landing. A
  /// message that cannot be read, of a shape this version does not know, is told to nobody: it names no engine to tell
  /// it to.
  Stream<TaskEvent> of(int handle) => _events
      .transform(_readable)
      .where((TaskEventMessage told) => told.handle == handle)
      .asyncMap(_wordOf);

  /// Drops what the native side's stream fails with: such a failure names no engine.
  static final StreamTransformer<TaskEventMessage, TaskEventMessage> _readable =
      StreamTransformer.fromHandlers(handleError: (_, _, _) {});

  /// The word [told] carries, its record read as JSON: on another isolate when it is long, as a reply is.
  static Future<TaskEvent> _wordOf(TaskEventMessage told) async =>
      switch (told.landed) {
        null => const TasksMissed(),
        final Uint8List record => TaskLanded(await decodeJson(record)),
      };
}
