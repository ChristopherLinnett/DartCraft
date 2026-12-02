import 'package:effects_dart/effects_dart.dart';

import '../common/edit_turn.dart';
import '../common/project_session.dart';

/// What a person asks of the history, and the words to tell them of the engine's answer.
///
/// Every ask is an edit of the project like any other: it is made in the project's one turn
/// ([EditTurn]) and keeps it until the document has read what came of it, so no jump runs beside
/// an edit that has read what it is about to change and has not made it. One asked while another
/// edit has the turn sends the engine nothing and says [anotherEdit], and it is the buttons and
/// the rows that are shown disabled that keep a person from asking one. What the engine makes of
/// an ask that reaches it is the engine's to say: an undo in the first state, or one asked while
/// an export runs, is neither held back nor made up for here, and what the engine answers or
/// refuses with is what is said.
final class HistoryCalls {
  /// The calls of the history of the project of [session].
  const HistoryCalls(this.session);

  /// The open project whose history is asked.
  final ProjectSession session;

  /// Takes the last step back, and says which the engine took.
  Future<String> undo() => _asked('Undone', session.document.undo);

  /// Takes the step an undo took back, and says which the engine took.
  Future<String> redo() => _asked('Redone', session.document.redo);

  /// Takes the document to [step] of the history as it is shown, and says where the engine went.
  Future<String> goTo(HistoryStep step) =>
      _asked('Went to', () => session.document.goTo(step));

  /// Makes [call] in the project's turn, telling what the engine answered it with under [did],
  /// or saying [anotherEdit] where another edit has the turn and the engine was asked nothing.
  Future<String> _asked(String did, Future<String> Function() call) async {
    String words = anotherEdit;
    await session.edits.run(() async {
      words = await _said(did, call);
    });
    return words;
  }

  Future<String> _said(String did, Future<String> Function() call) async {
    // What the jobs say at the asking is that an export was running then. Whether the answer
    // came only once it ended is not known here, and these words claim no such order: the
    // suffix says the one thing known at the asking, and no more.
    final bool duringExport =
        session.document.jobs.value?.exports.any(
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
