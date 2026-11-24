// A call of the engine that runs for a while and reports how far it has got, as a transport hands
// it over.

import 'package:dart_craft/dart_craft.dart' show Progress;

/// A call of the engine that runs for a while and reports its progress, such as an export, as
/// [EngineTransport.startJob] answers it.
///
/// It is `dart_craft`'s `CraftJob` as this package's own seam: that class has no constructor an
/// app's tests can reach, so a transport of an app's own, a stand-in for the engine among them,
/// answers its own. The engine's transport answers `CraftJob` itself, member for member.
///
/// The engine runs the job, not this object: its [progress] is the one thing the engine pushes,
/// and its [result] is the one call's answer.
abstract interface class EngineJob {
  /// The number the engine's transport holds the job under, for as long as it runs and never again
  /// afterwards. It tells one job from another.
  int get id;

  /// The method of the engine's method table the job is, as it was asked for.
  String get method;

  /// How far the job has got, while it runs: closed when its [result] arrives, and carrying no
  /// error.
  Stream<Progress> get progress;

  /// The job's answer, or the `CraftException` it ended with: a `CancelledException` for a job that
  /// [cancel] stopped.
  Future<Object?> get result;

  /// Asks the engine to stop the job. Safe at any time and any number of times: one that arrives
  /// after the job has ended changes nothing.
  ///
  /// Throws a `CraftException` when the engine could not be told.
  Future<void> cancel();
}
