// The seam the jobs slice and its paced poll are built on. It lives in a library the package does
// not export.

import 'document_core.dart';
import 'effects_document.dart';
import 'reply_parsers.dart';

/// What a document reads of the background jobs, for what follows them.
///
/// Every round reads the jobs first, so the round's other reads see what every task it lists as
/// finished made. While a task runs, the document itself reads them alone, one read at a time:
/// [readAlone] is that read, for a library that makes one of its own.
abstract final class DocumentJobs {
  /// What [document]'s last read of the jobs answered, a round's or one made alone, or `null`
  /// before the first.
  static JobsAnswer? last(EffectsDocument document) =>
      DocumentCore.of(document).lastJobs;

  /// Makes [document] wait out the gap between two reads of the jobs with [pause] instead of a
  /// timer: [pause] is called with the gap only once the read before it was answered, and the next
  /// read is sent when the future it answers has completed. It is for a test that holds the time.
  static void pauseBetweenReads(
    EffectsDocument document,
    Future<void> Function(Duration gap) pause,
  ) => DocumentCore.of(document).pauseJobsPollWith(pause);

  /// Reads the jobs of [document] alone, outside any round.
  ///
  /// The read asks for no round, with one exception: when it lists a finished task the read before
  /// it did not, that task has landed in the engine's document since, so a round follows.
  /// It is never in flight beside a round or another read alone: asked for while a round runs or
  /// is about to, it is that round's read and is not sent, and asked for while another read alone
  /// is in flight, it completes with that one.
  ///
  /// Throws a `CraftException` when the read fails.
  static Future<void> readAlone(EffectsDocument document) =>
      DocumentCore.of(document).readJobsAlone();
}
