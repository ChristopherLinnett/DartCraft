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

  /// Says that a task of the system holds the app for the job from here on, until
  /// [systemHeldNoLonger]: what lets an export of minutes go on once an iOS app has left the
  /// foreground, under a continued processing task the app asked iOS 26 or later for. A job started
  /// under such a task is started with `systemHeld: true` instead.
  ///
  /// The docs of `CraftJob.systemHeld` say what the word changes, what stays the app's to do, and
  /// where it changes nothing, Android and a job that has ended among it.
  ///
  /// Throws a `CraftException` when the engine could not be told.
  Future<void> systemHeld();

  /// Takes back the word that a task of the system holds the app for the job. An app whose task the
  /// system takes back calls [cancel] first, and this once that has answered.
  ///
  /// Throws a `CraftException` when the engine could not be told.
  Future<void> systemHeldNoLonger();
}
