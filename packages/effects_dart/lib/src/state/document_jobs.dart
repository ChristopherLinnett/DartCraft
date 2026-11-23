// The seam the jobs slice and its paced poll are built on. It lives in a library the package does
// not export.

import 'document_core.dart';
import 'effects_document.dart';
import 'reply_parsers.dart';

/// What a document reads of the background jobs, for what follows them.
///
/// Every round reads the jobs first, which is also what applies a finished task to the document.
/// While a task runs, whoever follows it reads the jobs alone with [readAlone], one read at a
/// time.
abstract final class DocumentJobs {
  /// What [document]'s last read of the jobs answered, a round's or one made alone, or `null`
  /// before the first.
  static JobsAnswer? last(EffectsDocument document) =>
      DocumentCore.of(document).lastJobs;

  /// Reads the jobs of [document] alone, outside any round.
  ///
  /// The read asks for no round, with one exception: when it lists a finished task the read before
  /// it did not, the engine applied that task to the document as it answered, so a round follows.
  ///
  /// Throws a `CraftException` when the read fails.
  static Future<void> readAlone(EffectsDocument document) =>
      DocumentCore.of(document).readJobsAlone();
}
