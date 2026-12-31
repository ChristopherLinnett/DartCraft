// The calls an export screen is built from: start an export, follow it, stop it.

import 'dart:async';

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart';

import '../engine_job.dart';
import '../export_calls.dart';
import '../export_ending.dart';
import '../generated/render_queue_commands.dart' show RenderQueueAddFormat;
import '../generated/item_reference.dart';
import '../own_words.dart';
import '../state/document_slice.dart' show tellListeners;
import '../state/jobs_values.dart' show ExportPhase;
import '../state/json_value.dart';
import 'document_controller.dart';
import 'export_values.dart';

/// What an export screen does: start an export of a composition in a format, show how far it has
/// got, stop it, say whether a task of the system holds the app for it, and say how it ended.
///
/// ```dart
/// final ExportController exporter = ExportController(document);
/// final ExportStatus ended = await exporter.start(
///   comp: card.comp,
///   output: '$folder/card.mp4',
///   format: RenderQueueAddFormat.h264,
/// );
/// ```
///
/// It holds no UI and is no widget: [status] is what the screen shows, a value that moves from
/// [ExportStage.starting] through [ExportStage.running], with the engine's progress, to
/// [ExportStage.done], [ExportStage.failed] or [ExportStage.cancelled]. It holds one export at a
/// time, the one the screen shows. The document's `jobs` slice shows the same export, beside every
/// other that was started through the document. An export the engine has begun makes an undo step,
/// a cancelled one too.
///
/// **How an export ends is its status and the answer of [start], never a throw:** what the engine
/// refuses or fails it with is `ExportStatus.failure`, so a screen has one place to read it from.
///
/// **Nothing here deletes a file:** what stands at the output of an export that has ended, a
/// cancelled one too, and at which moment, is told once in `EffectsEngine.export`'s docs. Moving the
/// finished file on, to the gallery for one, is the app's.
///
/// **How an export ended is read from the answer or from [status], and nowhere else:** an app that
/// awaits [start] and ignores what it answers is not told that the export failed.
final class ExportController extends DocumentController {
  /// An export controller over [document], whose engine renders the exports.
  ExportController(super.document);

  final ValueNotifier<ExportStatus> _status = ValueNotifier<ExportStatus>(
    ExportStatus.idle,
  );

  /// The export being followed, from its start until it has ended.
  _Run? _run;

  /// What the export stands at, as a value that is replaced at each step: [ExportStatus.idle]
  /// until the first [start], and the last export's end after it, until the next [start].
  ValueListenable<ExportStatus> get status => _status;

  /// Starts an export of [comp], the active composition when left out, to the file [output] as
  /// [format], and answers its end: the status once it is [ExportStage.done],
  /// [ExportStage.failed] or [ExportStage.cancelled]. [status] shows it on the way. [extra] is
  /// the request's other keys, as `EffectsEngine.export` takes them, and [systemHeld] says that the
  /// app already runs under a task of the system that holds it for the export, as it does there.
  ///
  /// An export the engine refuses, one asked of an engine that has ended, and one whose request
  /// holds something that is not JSON, which is refused before anything is started, end as
  /// [ExportStage.failed] as one that fails while it runs does: the answer's `failure` says why.
  /// When the controller is disposed of before the export ends, the answer is the status as it
  /// then stands, and the export runs on.
  ///
  /// Throws an [InvalidParamsException] for a call that is no export at all: one made while an
  /// export is starting or running, and one made after [dispose]. Nothing is started then, and
  /// [status] is as it was.
  Future<ExportStatus> start({
    ItemReference? comp,
    required String output,
    RenderQueueAddFormat? format,
    Map<String, Object?> extra = const <String, Object?>{},
    bool systemHeld = false,
  }) async {
    if (isDisposed) {
      throw argumentRefusal('ExportController.start was called after dispose');
    }
    final ExportStatus now = _status.value;
    if (now.isActive) {
      throw argumentRefusal(
        'ExportController.start takes no export while one is ${now.stage.name}',
      );
    }
    // The run holds its job before anyone is told of it, since a listener may cancel it at once.
    final _Run run = _Run(
      engine.export(
        comp: comp,
        output: output,
        format: format,
        extra: extra,
        systemHeld: systemHeld,
      ),
    );
    _run = run;
    unawaited(_follow(run));
    _show(ExportStatus(stage: ExportStage.starting, output: output));
    return run.ending.future;
  }

  /// Asks the engine to stop the export. The export then ends as [ExportStage.cancelled],
  /// [ExportStage.done] or [ExportStage.failed], whichever ending the stop met, as [start]'s
  /// answer and [status] tell; what each leaves at the output is told once in
  /// `EffectsEngine.export`'s docs, not here, and this controller deletes no file. For an export
  /// still starting it waits for the engine's job and stops that. It does nothing while no export
  /// is starting or running, nor once the controller is disposed of.
  ///
  /// Throws a `CraftException` when the engine could not be told. A start the engine refused is
  /// told by [start]'s answer: this answers quietly then.
  Future<void> cancel() => _tell((EngineJob job) => job.cancel());

  /// Says that a task of the system holds the app for the export from here on, as
  /// [EngineJob.systemHeld] says it of a job. For an export still starting it waits for the
  /// engine's job, and it does nothing where [cancel] does nothing.
  ///
  /// Throws a `CraftException` when the engine could not be told.
  Future<void> systemHeld() => _tell((EngineJob job) => job.systemHeld());

  /// Takes back the word that a task of the system holds the app for the export, as
  /// [EngineJob.systemHeldNoLonger] does of a job: an app whose task the system takes back calls
  /// [cancel] first, and this once that has answered. It waits and does nothing as [systemHeld]
  /// does.
  ///
  /// Throws a `CraftException` when the engine could not be told.
  Future<void> systemHeldNoLonger() =>
      _tell((EngineJob job) => job.systemHeldNoLonger());

  /// Tells the job of the export being followed [word], once the engine has answered the job:
  /// nothing where there is no such export or its start was refused.
  Future<void> _tell(Future<void> Function(EngineJob job) word) async {
    final _Run? run = _run;
    if (run == null) {
      return;
    }
    final EngineJob? job = await run.job.then<EngineJob?>(
      (EngineJob started) => started,
      onError: (Object _) => null,
    );
    if (job != null) {
      await word(job);
    }
  }

  /// Shows [run] from the engine's answer of its job to its end, unless the controller lets go of
  /// it before: one way for an export that could not be started and for one that ended.
  Future<void> _follow(_Run run) async {
    try {
      final EngineJob job = await run.job;
      if (!identical(_run, run)) {
        return;
      }
      run.progress = job.progress.listen((Progress progress) {
        _show(_status.value.copyWith(progress: progress));
      });
      _show(_status.value.copyWith(stage: ExportStage.running, jobId: job.id));
      _end(run, ExportPhase.succeeded, result: await job.result);
    } on Object catch (failure) {
      final (ExportPhase phase, CraftException? why) = exportEnding(failure);
      _end(run, phase, failure: why);
    }
  }

  void _end(
    _Run run,
    ExportPhase phase, {
    Object? result,
    CraftException? failure,
  }) {
    if (!identical(_run, run)) {
      return;
    }
    _run = null;
    final ExportStatus ended = _status.value.copyWith(
      stage: ExportStage.of(phase),
      result: frozenJson(result),
      failure: failure,
    );
    // The answer is this export's own end: a listener that is told of it may start the next
    // export, which the status then shows.
    run.finish(ended);
    _show(ended);
  }

  void _show(ExportStatus status) =>
      tellListeners(() => _status.value = status);

  /// Ends the controller: it listens to its export no more, and [start]'s pending answer is given.
  ///
  /// A running export is not stopped. [status] keeps what it last said, and nothing here follows
  /// or stops that export any more: the document's `jobs` slice shows it to its end. So an app
  /// that wants it stopped calls [cancel] first, and one that wants to follow it keeps the
  /// controller for as long as it runs.
  @override
  void dispose() {
    final _Run? run = _run;
    _run = null;
    run?.finish(_status.value);
    super.dispose();
  }
}

/// One export the controller follows: its [job], what listens to its progress, and the answer its
/// start waits for.
final class _Run {
  _Run(this.job);

  final Future<EngineJob> job;
  StreamSubscription<Progress>? progress;
  final Completer<ExportStatus> ending = Completer<ExportStatus>();

  /// Answers the start with [status], once: the controller lets go of a run as it finishes it.
  void finish(ExportStatus status) {
    unawaited(progress?.cancel());
    ending.complete(status);
  }
}
