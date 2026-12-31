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
  /// the job's result, in the engine's words.
  ///
  /// The export renders in a hidden folder of its own beside [output], and moves each file to its
  /// output once it is whole: a movie when it is finished, the pictures of a sequence one after
  /// another when all of them are rendered. So a file at [output] is a finished one, and a file
  /// that stood there is as it was until the new one takes its place, which then stays however the
  /// export ends. That holds for every format and whatever [extra] asks for, `hardware` and
  /// `allowMissing` among it. An export over earlier files needs room on the disk for both.
  ///
  /// What stands at [output] once the export has ended is said once, here, in the order of time,
  /// at the four moments `CraftJob.cancel`'s docs give for the job:
  ///
  /// - Before the export's call reaches the host the bridge refuses it: nothing of the export is
  ///   written, and a file that stood at [output] stands untouched.
  /// - While the call runs a cancel read then ends the export cancelled. One read before the first
  ///   file has moved leaves every output as it was. One read later lets the files beside it
  ///   follow, and the engine deletes those that took no earlier file's place, even a movie it had
  ///   just finished. An export the engine had failed by then ends failed, its outputs left in the
  ///   same way.
  /// - In the instant the engine's answer is on its way to the call the export ends cancelled all
  ///   the same, and before the job ends the parent deletes the finished file unless it took an
  ///   earlier one's place: the export's own alone, never one that another export has finished at
  ///   the same path since.
  /// - Once the call has answered the cancel changes nothing: the export ends done and its file
  ///   stands.
  ///
  /// The rule in one sentence: an export that is cancelled or fails leaves nothing where nothing
  /// stood, and where a file stood it leaves that file as it was or the finished new one, whole.
  /// A sequence that fails while its pictures move can leave new ones beside earlier ones, and
  /// its failure names the output it did not reach. A file the disk will not let go of stays, and
  /// fails a cancelled export with an [IoException] that names it, or is named in the failure the
  /// export already had. An output the new file cannot replace, a folder or a file the app may
  /// not write, fails the export before it renders, and one that something else changes meanwhile
  /// is left as that has it, and fails the export too. Nothing here deletes anything. An export
  /// of the project's own render queue (`queue` in [extra]) writes to the outputs its items name,
  /// and keeps the files of the items it finished however it ends, those too of one that is
  /// cancelled in the instant its answer is on its way.
  ///
  /// So an app renders to a path where nothing stands, and finds its finished file there once the
  /// export has ended done, and nothing after any other ending. One that replaces a file, and
  /// wants the earlier one after any cancel, renders to an empty path all the same and moves the
  /// finished file over the earlier one once the job has answered: a cancel that comes as the new
  /// file has just taken the place does not bring the earlier one back.
  ///
  /// An export that lacks something it needs goes on only where [extra] says it may. One that
  /// would run an effect nothing provides, as of a project made with a plug-in this app has not
  /// loaded, is refused before anything is written, as a [CommandFailedException] that names the
  /// effects, unless `allowMissingEffects` is `true`, which renders without them. One whose
  /// footage is missing is refused in the same way, and one that meets a movie or a vector that
  /// gives no picture fails part way, unless `allowMissing` is `true`, which renders without
  /// those pictures.
  ///
  /// An app the system ends while it exports has no ending to read. The next start of an engine in
  /// the same folders deletes the export's hidden folder with all it holds, and the finished files
  /// it had moved to where nothing stood, and [EffectsEngine.recovery] names them as removed. Where
  /// a file stood before the export, that file or the finished new one stands, whole, and is named
  /// as untouched. The hidden folder's name begins `.craftbridge-export-`. It is there while the
  /// export runs, and after such an end until that start, so an app that lists or shares the folder
  /// of [output] leaves out the names that begin so.
  ///
  /// An engine renders one export at a time: of two started together it takes either first, and
  /// the other reports nothing until it begins. Nor does one asked while the engine's GPU is still
  /// starting, which it waits for, and one that runs as an iOS app leaves the foreground draws what
  /// it has left on the CPU ([GpuChoice.preferred]). The job's answer overtakes the reports
  /// sent just before it, so the last report heard need not count every frame done. An export the
  /// engine has begun makes an undo step, a cancelled one too, and one more for each item it takes
  /// off the project's render queue, the export before it among them, so that it renders alone.
  ///
  /// The exports of two engines run side by side, into one folder too, where the device has the
  /// memory for both. Where it has not, the one started later waits for the other to end: it
  /// reports 0 of 0 frames meanwhile, and a cancel stops it as it stops any other. So does one
  /// whose frames the engine still counts, each at the memory that all it shows takes, its effects
  /// and nested compositions too: an hour of heavy frames takes it seconds. A frame the
  /// device has too little memory for, once the engines have let go of what they keep to draw
  /// faster, fails the export with a [CommandFailedException] that names the bytes the frame needs
  /// and those there are, before anything is written: an app then exports smaller (`resolution` or
  /// `scale` in [extra]), or again once more memory is free. An export to a file that another
  /// export is still writing fails with an [IoException] that names the file. Engines started in
  /// other folders know nothing of it, so an app never has two of those write one file.
  ///
  /// An iOS app that leaves the foreground has the seconds the system grants it: the engine asks for
  /// them, and cancels an export that has not ended when they run out. An export of minutes runs
  /// under a continued processing task, which the app asks iOS 26 or later for before it starts the
  /// export, and is started with [systemHeld] `true`, as [EffectsEngine.job] says. "An export that
  /// outlives the foreground", in this package's README, has the app's steps on both platforms.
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
    bool systemHeld = false,
  }) async => job(
    EngineMethods.export_,
    requestFields(<String, Object?>{
      ExportMethodKeys.comp: comp,
      ExportMethodKeys.output: output,
      ExportMethodKeys.format: format,
    }, over: extra),
    systemHeld: systemHeld,
  );
}
