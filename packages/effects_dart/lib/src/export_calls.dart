// The typed export of the engine's method table. It is an extension of the engine rather than a member
// of it, because its format is a generated type, and the engine's own source is what the generated
// files import.

import 'package:dart_craft/dart_craft.dart';

import 'effects_engine.dart';
import 'engine_job.dart';
import 'generated/engine_methods.dart';
import 'generated/render_queue_commands.dart' show RenderQueueAddFormat;
import 'generated/item_reference.dart';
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
  /// the job's result, in the engine's words. What stands at [output] once the export has ended
  /// is said once, here, in the order of time, at the four moments `CraftJob.cancel`'s docs give
  /// for the job:
  ///
  /// - Before the export's call reaches the host the bridge refuses it: nothing of the export is
  ///   written, and a file that stood at [output] stands untouched.
  /// - While the call runs a cancel read then ends the export cancelled, and the engine removes
  ///   what the export had written — even a file it finished writing as the cancel was read — so
  ///   the output holds none of it. A file that stood there stays as it was until the export
  ///   begins to write over it, and goes with the export from then on: the engine's own encoders
  ///   begin once the whole render has finished, for a movie and for each picture of a sequence,
  ///   but as the render begins where [extra] holds `allowMissing`, and the device's hardware
  ///   encoder (`hardware` in [extra]) begins before the first frame renders. A sequence's
  ///   pictures where no file stands are written as they render. An export the engine had failed
  ///   by then ends failed, its output left in the same way.
  /// - In the instant the engine's answer is on its way to the call the export ends cancelled all
  ///   the same, and the parent deletes the finished file before the job ends: the export's own
  ///   alone, never one that another export has finished at the same path since. An earlier file
  ///   it replaced does not come back.
  /// - Once the call has answered the cancel changes nothing: the export ends done and its file
  ///   stands.
  ///
  /// The rule in one sentence: an export that is cancelled or fails leaves none of what it wrote,
  /// and a file that stood at [output] before it and was never written over stands untouched. A
  /// file the disk will not let go of stays, and fails a cancelled export with an [IoException]
  /// that names it, or is named in the failure the export already had. Nothing here deletes
  /// anything. An export of the project's own render queue (`queue` in [extra]) writes to the
  /// outputs its items name, and keeps the files of the items it finished however it ends, those
  /// too of one that is cancelled in the instant its answer is on its way.
  ///
  /// So an app renders to a path where nothing stands, and finds its finished file there once the
  /// export has ended done, and nothing after any other ending. One that replaces a file renders
  /// to an empty path all the same, since an export that is cancelled or fails once it has begun
  /// to write over the earlier file takes that with it, and moves the finished file over the
  /// earlier one once the job has answered.
  ///
  /// An export that lacks something it needs goes on only where [extra] says it may. One that
  /// would run an effect nothing provides, as of a project made with a plug-in this app has not
  /// loaded, is refused before anything is written, as a [CommandFailedException] that names the
  /// effects, unless `allowMissingEffects` is `true`, which renders without them. One whose
  /// footage is missing is refused in the same way, and one that meets a movie or a vector that
  /// gives no picture fails part way, unless `allowMissing` is `true`, which renders without
  /// those pictures.
  ///
  /// An app the system ends while it exports has no ending to read: the next start of an engine
  /// in the same folders removes what the export had written at its output, and
  /// [EffectsEngine.recovery] names it; an earlier file the export had not begun to write over
  /// stands as it was. That start leaves what the engine's exporter keeps for itself while it
  /// runs, which `recovery` does not name: an empty folder beside the output, whose name begins
  /// `.effectcraft-cleanup-`, or, for an export over an earlier file, a file whose name begins
  /// `effectcraft-recovery-`, in the folder above the output's or in the output's own.
  ///
  /// The engine renders one export at a time: of two started together it takes either first, and
  /// the other reports nothing until it begins. The job's answer overtakes the reports sent just
  /// before it, so the last report heard need not count every frame done. An export the engine
  /// has begun makes an undo step, a cancelled one too.
  ///
  /// An export through the engine's own encoders is refused while such an export of another
  /// engine writes into the same folder, as the failure of the job's result, so an app that
  /// exports from two engines at once gives each a folder of its own.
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
    EngineMethods.export_,
    requestFields(<String, Object?>{
      ExportMethodKeys.comp: comp,
      ExportMethodKeys.output: output,
      ExportMethodKeys.format: format,
    }, over: extra),
  );
}
