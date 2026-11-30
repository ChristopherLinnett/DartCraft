// What an export controller shows: how far its one export has got and how it ended.

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart';

import '../state/json_value.dart';
import '../state/jobs_values.dart' show ExportPhase;

/// Where an `ExportController`'s export stands.
enum ExportStage {
  /// No export has been started yet. An export that has ended shows its end until the next start,
  /// and never this again.
  idle,

  /// The export was asked for and the engine has not yet answered its job.
  starting,

  /// Its job is under way: [ExportStatus.progress] says how far it has got, once the engine has
  /// reported. The engine renders one export at a time, so one that waits behind another runs with
  /// no progress until the engine begins it.
  running,

  /// It ended with the engine's answer, and the finished file is at the output.
  done,

  /// It was refused or failed as it ran: [ExportStatus.failure] says why, and it left no file at
  /// the output.
  failed,

  /// It was stopped, by `cancel` or by the end of its engine, and it left no file at the output, or
  /// its own finished one: the engine removes what a stopped export had written, even a file it had
  /// finished writing by the time the cancel was read, but a cancel that meets an answer already on
  /// its way from a finished export finds what the engine wrote settled, and it stays. A cancel too
  /// late to be read, once the engine's answer has settled, ends nothing: the export ends
  /// [ExportStage.done] with its finished file, which an app that does not want it removes.
  cancelled;

  /// The stage of an export that stands in [phase], as a document's `jobs` slice tells it.
  static ExportStage of(ExportPhase phase) => switch (phase) {
    ExportPhase.running => running,
    ExportPhase.succeeded => done,
    ExportPhase.failed => failed,
    ExportPhase.cancelled => cancelled,
  };
}

/// What an `ExportController` shows of its export: a value, replaced as the export moves.
@immutable
final class ExportStatus {
  /// A status in [stage] of the export to [output].
  const ExportStatus({
    required this.stage,
    this.output,
    this.jobId,
    this.progress,
    this.result,
    this.failure,
  });

  /// The status of a controller that has started nothing.
  static const ExportStatus idle = ExportStatus(stage: ExportStage.idle);

  /// The stage the export is in.
  final ExportStage stage;

  /// The file the export was asked to write, or `null` while [stage] is [ExportStage.idle].
  final String? output;

  /// The bridge's number for the export's job, the one `EngineJob.id` answers and the document's
  /// `jobs` slice knows the export by, or `null` before the engine has answered the job and for an
  /// export that was refused before it had one.
  final int? jobId;

  /// The engine's last report of how far the export has got, or `null` before the first. The job's
  /// answer overtakes the reports sent just before it, so an export that is [ExportStage.done] need
  /// not have reported every frame done.
  final Progress? progress;

  /// The engine's answer, once the export is [ExportStage.done], as JSON. It cannot be changed.
  final Object? result;

  /// Why the export failed, once it is [ExportStage.failed], and `null` otherwise: the engine's
  /// typed failure, or the refusal of a request that never reached it.
  final CraftException? failure;

  /// Whether the export is [ExportStage.starting] or [ExportStage.running].
  bool get isActive =>
      stage == ExportStage.starting || stage == ExportStage.running;

  /// This status with the given fields replaced.
  ExportStatus copyWith({
    ExportStage? stage,
    int? jobId,
    Progress? progress,
    Object? result,
    CraftException? failure,
  }) => ExportStatus(
    stage: stage ?? this.stage,
    output: output,
    jobId: jobId ?? this.jobId,
    progress: progress ?? this.progress,
    result: result ?? this.result,
    failure: failure ?? this.failure,
  );

  @override
  bool operator ==(Object other) =>
      other is ExportStatus &&
      other.stage == stage &&
      other.output == output &&
      other.jobId == jobId &&
      other.progress == progress &&
      other.failure == failure &&
      jsonEquals(other.result, result);

  @override
  int get hashCode =>
      Object.hash(stage, output, jobId, progress, failure, jsonHash(result));

  @override
  String toString() => 'ExportStatus(${stage.name}, $output, $progress)';
}
