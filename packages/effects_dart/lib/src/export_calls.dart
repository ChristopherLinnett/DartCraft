// The typed export of the engine's method table. It is an extension of the engine rather than a member
// of it, because its format is a generated type, and the engine's own source is what the generated
// files import.

import 'package:dart_craft/dart_craft.dart';

import 'effects_engine.dart';
import 'engine_job.dart';
import 'engine_methods.dart';
import 'generated/render_queue_commands.dart' show RenderQueueAddFormat;
import 'item_reference.dart';
import 'request_fields.dart';

/// The export of an engine: a composition to a movie or to still images, as a job.
extension ExportCalls on EffectsEngine {
  /// Starts an export of [comp], the active composition when left out, to the file [output] as
  /// [format], and answers the job once it is under way: [EngineJob.progress] reports how far it
  /// has got, [EngineJob.result] is the engine's answer or the failure it ended with, and
  /// [EngineJob.cancel] stops it, which fails the result with a [CancelledException].
  ///
  /// ```dart
  /// final EngineJob job = await engine.export(
  ///   comp: card.comp,
  ///   output: '$folder/card.mp4',
  ///   format: RenderQueueAddFormat.h264,
  /// );
  /// ```
  ///
  /// The export renders through the render queue, so [format] is a word the queue knows a format
  /// by, and leaving it out takes the word of the extension of [output]. [extra] carries the
  /// request's other keys as the engine's `export` takes them, `start`, `end`, `fps`, `bitrate`,
  /// `hardware` and the rest, and the engine checks every key; an entry of it never replaces one
  /// of the three typed arguments.
  ///
  /// The engine writes only inside the folders it was started in, so an [output] elsewhere fails
  /// the job's result, in the engine's words. A job that completes has written the finished file,
  /// one that fails leaves none, and one that is cancelled leaves none or its own finished file:
  /// the call looks for the cancel once more as it ends and ends the job cancelled even where the
  /// work had finished, and the engine deletes what a stopped export had written, even a file it
  /// finished writing as the cancel reached it — the settled file that a met answer finds is the
  /// one thing that deletion does not reach. A cancel too late to be read, once the finished answer
  /// has settled, changes nothing: the job completed and its file stands. A cancelled job that left
  /// a file left its finished one, and an app that does not want the file at the output removes it,
  /// of whichever ending. Nothing here deletes anything. It renders one export at a time: of two
  /// started together it takes either first, and the other reports nothing until it begins. The
  /// job's answer overtakes the reports sent just before it, so the last report heard need not
  /// count every frame done. The export makes an undo step, a cancelled one too.
  ///
  /// An engine of a document's holds the export in the document's `jobs` slice from now to its
  /// end, and the document reads again when it ends.
  ///
  /// Throws an [InvalidParamsException] that names where the request holds something that is not
  /// JSON, before anything is started. What the engine refuses the export with is the failure of
  /// the job's result.
  Future<EngineJob> export({
    ItemReference? comp,
    required String output,
    RenderQueueAddFormat? format,
    Map<String, Object?> extra = const <String, Object?>{},
  }) async => job(
    EngineMethods.export,
    requestFields(<String, Object?>{
      'comp': comp,
      'output': output,
      'format': format,
    }, over: extra),
  );
}
