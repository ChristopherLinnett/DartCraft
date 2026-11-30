import 'package:effects_dart/effects_dart.dart';

/// What a person asks of the history, and the words to tell them of the engine's answer.
///
/// Each call is made as it is asked, and the engine decides: an undo in the first state, during a
/// drag that has not ended or during an export is neither held back nor made up for here, and
/// what the engine answers or refuses with is what is said.
final class HistoryCalls {
  /// The calls of [document].
  const HistoryCalls(this.document);

  /// The document whose history is asked.
  final EffectsDocument document;

  /// Takes the last step back, and says which the engine took.
  Future<String> undo() => _said('Undone', document.undo);

  /// Takes the step an undo took back, and says which the engine took.
  Future<String> redo() => _said('Redone', document.redo);

  /// Takes the document to [step] of the history as it is shown, and says where the engine went.
  Future<String> goTo(HistoryStep step) =>
      _said('Went to', () => document.goTo(step));

  Future<String> _said(String did, Future<String> Function() call) async {
    // What the jobs say at the asking is that an export was running then; whether the answer
    // came only once it ended is not known here, and the wait is not what these words may
    // claim. The engine answers nothing while it renders, so the wait is often the reason a
    // call is slow: the words say the one thing that is known when it is slow, and no more.
    final bool duringExport =
        document.jobs.value?.exports.any(
          (ExportState export) => export.isRunning,
        ) ??
        false;
    try {
      final String label = await call();
      return duringExport
          ? '$did: $label, an export was running'
          : '$did: $label';
    } on CraftException catch (refusal) {
      return refusal.message;
    }
  }
}
