// What the engine's background work holds, as the document's `jobs` slice gives it: the engine's
// own tasks, and the exports, which are jobs of the bridge.

import 'package:dart_craft/dart_craft.dart' show Progress;
import 'package:flutter/foundation.dart';

import 'json_value.dart';

/// A background task of the engine that is running, such as an import: one entry of the engine's
/// `jobs.list` under `running`.
@immutable
final class EngineTask {
  /// The task [id], of [kind], called [label].
  const EngineTask({
    required this.id,
    required this.kind,
    required this.label,
    required this.done,
    required this.total,
    required this.fraction,
    required this.cancellable,
    required this.message,
  });

  /// The engine's name for the task, such as `task:1`: what its `jobs.cancel` takes.
  final String id;

  /// What kind of work the task is, in the engine's word for it: `import`.
  final String kind;

  /// What the task is doing, in the engine's words.
  final String label;

  /// How many units of work are done.
  final int done;

  /// How many units there are, or 0 while the task does not know yet.
  final int total;

  /// How far the task has got, from 0 to 1, or `null` while it does not know.
  final double? fraction;

  /// Whether `jobs.cancel` can stop the task.
  final bool cancellable;

  /// What the task says it is at, in the engine's words; empty when it says nothing.
  final String message;

  @override
  bool operator ==(Object other) =>
      other is EngineTask &&
      other.id == id &&
      other.kind == kind &&
      other.label == label &&
      other.done == done &&
      other.total == total &&
      other.fraction == fraction &&
      other.cancellable == cancellable &&
      other.message == message;

  @override
  int get hashCode =>
      Object.hash(id, kind, label, done, total, fraction, cancellable, message);

  @override
  String toString() => 'EngineTask($id, $kind, $done of $total)';
}

/// A background task of the engine that has ended and been applied to the document: one entry of
/// the engine's `jobs.list` under `finished`. The engine lists the last 50.
@immutable
final class FinishedTask {
  /// The task [id], of [kind], called [label], which ended as [status].
  const FinishedTask({
    required this.id,
    required this.kind,
    required this.label,
    required this.status,
    required this.message,
    required this.seconds,
    required this.result,
  });

  /// The engine's name for the task.
  final String id;

  /// What kind of work the task was, in the engine's word for it.
  final String kind;

  /// What the task did, in the engine's words.
  final String label;

  /// How the task ended, in the engine's word for it: `done`.
  final String status;

  /// What the task says of how it ended, in the engine's words: an import that found no file says
  /// so here.
  final String message;

  /// How long the task took, counted to when the engine applied it to the document, and not to when
  /// it ended.
  final double seconds;

  /// What the task made, as JSON: for an import, the ids of the project items it added under
  /// `items`. It cannot be changed.
  final Object? result;

  @override
  bool operator ==(Object other) =>
      other is FinishedTask &&
      other.id == id &&
      other.kind == kind &&
      other.label == label &&
      other.status == status &&
      other.message == message &&
      other.seconds == seconds &&
      jsonEquals(other.result, result);

  @override
  int get hashCode =>
      Object.hash(id, kind, label, status, message, seconds, jsonHash(result));

  @override
  String toString() => 'FinishedTask($id, $kind, $status)';
}

/// How an export stands.
enum ExportPhase {
  /// It runs: [ExportState.progress] says how far it has got, once the engine has reported. The
  /// engine renders one export at a time and takes either of two started together first, so the one
  /// it has not begun is running with no progress until it does, as is one that waits for the
  /// engine's GPU to start. The answer of the one before crosses on a call of its own and can arrive
  /// just after the next one's first report, so both can show as running with progress then. One
  /// whose frames the engine still counts, or that waits for the memory of another engine's export,
  /// is running too, with a progress of 0 of 0.
  running,

  /// It ended with the engine's answer: the files are written.
  succeeded,

  /// The engine refused it, or it failed as it ran: [ExportState.failure] says why.
  failed,

  /// It was stopped, by its job's `cancel` or by the end of its engine: `EffectsEngine.export`'s
  /// docs say what stands at its output.
  cancelled,
}

/// An export the document's engine was asked for: a job of the bridge, whose progress is the only
/// thing the engine pushes, and not a task of the engine's own.
@immutable
final class ExportState {
  /// The export of the job [id], in [phase].
  const ExportState({
    required this.id,
    required this.phase,
    this.progress,
    this.failure,
  });

  /// The bridge's number for the export's job, the one `EngineJob.id` answers. It names the export
  /// for as long as the document holds it, and is not used again by this engine.
  final int id;

  /// Whether the export runs, and how it ended.
  final ExportPhase phase;

  /// The engine's last report of how far the export has got, or `null` before the first. It is the
  /// last one an ended export made, and the job's answer overtakes the reports sent just before it,
  /// so an export that succeeded need not have reported every frame done.
  final Progress? progress;

  /// Why the export failed, in the failure's own words, or `null` for an export that did not.
  final String? failure;

  /// Whether the export is still running.
  bool get isRunning => phase == ExportPhase.running;

  @override
  bool operator ==(Object other) =>
      other is ExportState &&
      other.id == id &&
      other.phase == phase &&
      other.progress == progress &&
      other.failure == failure;

  @override
  int get hashCode => Object.hash(id, phase, progress, failure);

  @override
  String toString() => 'ExportState($id, ${phase.name}, $progress)';
}

/// The engine's background work: its own tasks, and the exports the document follows.
@immutable
final class JobsState {
  /// The state with the engine's [tasks] running, the [finished] ones it listed, and the
  /// [exports].
  const JobsState({
    required this.tasks,
    required this.finished,
    required this.exports,
  });

  /// The engine's tasks that run, in the order the engine lists them.
  final List<EngineTask> tasks;

  /// The engine's tasks that have ended and been applied to the document: its last 50.
  final List<FinishedTask> finished;

  /// The exports started through the document or found running with its engine, the oldest first:
  /// the running ones, and the last
  /// [keptExports] that ended.
  final List<ExportState> exports;

  /// How many ended exports a document keeps, the number of ended tasks the engine lists.
  static const int keptExports = 50;

  /// Whether anything runs: a task of the engine, or an export.
  bool get isBusy =>
      tasks.isNotEmpty || exports.any((ExportState export) => export.isRunning);

  @override
  bool operator ==(Object other) =>
      other is JobsState &&
      listEquals(other.tasks, tasks) &&
      listEquals(other.finished, finished) &&
      listEquals(other.exports, exports);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(tasks),
    Object.hashAll(finished),
    Object.hashAll(exports),
  );

  @override
  String toString() =>
      'JobsState(${tasks.length} tasks, ${finished.length} finished, '
      '${exports.length} exports)';
}
