// The one seam between this package and whatever tells of an engine's background tasks as they
// land: the transport that runs natively does, and a stand-in that only carries requests need not.

import 'package:dart_craft/dart_craft.dart';

import 'engine_transport.dart';

/// A transport whose engine tells when its background tasks land: the one that runs natively. A
/// transport of an app's own tells it by being this beside its [EngineTransport]. A document over a
/// transport that is not hears of no task, and reads again only after the calls it sees and when it
/// is asked to.
abstract interface class TaskTellingTransport {
  /// Each word the engine says of its background tasks from the moment it is listened to, as
  /// `CraftEngine.tasks` tells them: a [TaskLanded] for each task that lands, and [TasksMissed]
  /// where tasks may have landed untold. It fails with a [CraftException] alone, as every call of a
  /// transport does.
  Stream<TaskEvent> get tasks;
}
