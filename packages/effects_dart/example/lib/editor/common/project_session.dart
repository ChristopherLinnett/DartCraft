import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

import 'edit_turn.dart';
import 'failure_words.dart';
import 'leave_finishes.dart';
import 'project_store.dart';

/// Starts the document an editor works in, which holds its own engine.
typedef DocumentStarter = Future<EffectsDocument> Function();

/// A project that is open: its folder, and the document that holds it in an engine.
///
/// Every part of the editor reaches the engine through [document], so that each call that can
/// change the project is followed by a read of it, which is what keeps what the panes show true.
final class ProjectSession {
  ProjectSession._(this.folder, this.document);

  /// The project's folder.
  final ProjectFolder folder;

  /// The document of the engine the project is open in.
  final EffectsDocument document;

  /// The turn to change the project, which its panes share.
  final EditTurn edits = EditTurn();

  /// What a part of the editor ends with the project: a part that holds something of the open
  /// project adds its ending here, and every one of them is run by [close], before the engine is
  /// asked to end.
  final List<Future<void> Function()> endings = <Future<void> Function()>[];

  /// The finishes a leave asks: the parts that can hold an edit of the person's that is not
  /// finished yet add to it through [onLeaving], and [settleForLeave] asks it before the engine
  /// is asked anything of the project.
  final LeaveFinishes _leaving = LeaveFinishes();

  /// Whether a leaving of the project is on its way: the asking of the parts has begun and has
  /// neither ended nor been refused. From its first line the fields of this project take no
  /// typing — one handed a key while the asking stands puts it back, which is how a field of
  /// the panes honours it — for the asking is told what the fields held when it weighed them,
  /// and a text that stood through the weighing would be dropped when the leaving went on: no
  /// verdict of anyone's. The shell of the workspace sets it as it takes the back, a frame
  /// before any build can carry it, and lifts it when the leaving is refused; a leaving that
  /// goes through ends the fields along with the project.
  final ValueNotifier<bool> leaveOnItsWay = ValueNotifier<bool>(false);

  /// Says to [finish] that the project is about to be left, and answers the call that takes that
  /// saying off again. A part whose pane can hold an unfinished edit — a field typed and not
  /// written — registers while its pane stands and takes itself off as the pane goes, so that no
  /// part is asked of a place it no longer stands in. [finish] finishes what its part holds, in
  /// the part's own way of finishing it, and answers how it stands when it is done. Where the
  /// asking belongs to a whole part, it stands under the identity [part]: [settleForLeave] answers
  /// that identity when this asking is what keeps the person in the project.
  VoidCallback onLeaving(
    Future<FinishAnswer> Function() finish, {
    Object? part,
  }) => _leaving.add(finish, part: part);

  /// Finishes what the parts hold unfinished before the project is left, and answers how the
  /// one asking ended: where a finish answered unfinished or ended in a failure the person is
  /// kept in the project, where they can finish it, and the answer carries the identity that
  /// part's asking stood under, where it had one: that is the pane to bring to the front,
  /// where what held the leave stands in the refusal's own words.
  ///
  /// An asking that finished waits for the project's own turn as well, and only then answers.
  /// The preview may still be playing, or a scrub of it still settling: its last write stands
  /// for the engine to answer and the document to read, and the turn is what gives that back.
  /// What the leave asks of the engine after this — whether the project has changed, and the
  /// end — must not be asked beside a live edit of the same project, so it is asked once the
  /// turn comes back, which is where the last place a play or a drag left the playhead has
  /// been read along with everything else.
  Future<LeaveAnswer> settleForLeave() async {
    final LeaveAnswer stood = await _leaving.finishAll();
    if (stood.how != FinishAnswer.finished) return stood;
    await edits.free;
    return stood;
  }

  /// Opens the project of [folder] in a document that [start] gives. A project that has no saved
  /// document yet, as one just made, is made in it and saved, which names the file the later saves
  /// go to; so a project whose first opening did not end is made at the next one.
  ///
  /// Throws what the engine refuses with, as a [CraftException]; no engine is left running then.
  static Future<ProjectSession> begin(
    ProjectFolder folder,
    DocumentStarter start,
  ) async {
    final EffectsDocument document = await start();
    var begun = false;
    try {
      final EffectsEngine engine = document.engine;
      final String path = folder.projectFile.path;
      if (await folder.projectFile.exists()) {
        await engine.file.open(path: path);
        // A saved project names its media by whole paths, and opening it looks for none of them.
        // The check does: it says which files are gone, and finds the others again beside the
        // project wherever its folder is now, as it is elsewhere once iOS has updated the app. The
        // engine refuses to check a project with no items.
        final bool isEmpty = switch (await engine.project.summary()) {
          {'items': <Object?>[]} => true,
          _ => false,
        };
        if (!isEmpty) await engine.footage.check(wait: true);
      } else {
        await engine.file.newProject();
        await engine.file.saveAs(path: path);
      }
      begun = true;
      return ProjectSession._(folder, document);
    } finally {
      if (!begun) await document.dispose();
    }
  }

  /// Whether the project has changes it has not saved, as the engine has it now: what the
  /// document's project shows, which something must listen to, may be of a moment before the last
  /// call. A project the engine does not answer for may have them.
  Future<bool> hasUnsavedChanges() async {
    await document.refresh();
    final DocumentSlice<ProjectState> project = document.project;
    return project.error.value != null || (project.value?.dirty ?? true);
  }

  /// Saves the project where it was saved before.
  Future<void> save() => document.engine.file.save();

  /// Ends the parts the project holds and then the document and its engine. What is not saved is
  /// lost. A second end asks nothing again: the parts have ended and the document ends once.
  Future<void> close() async {
    if (_ended) return;
    _ended = true;
    for (final Future<void> Function() end in List<Future<void> Function()>.of(
      endings,
    )) {
      await end();
    }
    await document.dispose();
    leaveOnItsWay.dispose();
  }

  bool _ended = false;
}

/// Makes [edit], a change of the project [session] holds, with the project's turn, which it keeps
/// until the document has read what came of it, and answers what there is to tell of it: what it
/// failed with, in its words, or [anotherEdit] where another edit had the turn and nothing was
/// made; `null` where it was made.
Future<String?> editInTurn(
  ProjectSession session,
  Future<void> Function() edit,
) async {
  try {
    final bool made = await session.edits.run(() async {
      try {
        await edit();
      } finally {
        await session.document.refresh();
      }
    });
    return made ? null : anotherEdit;
  } on Object catch (failure) {
    return wordsOf(failure);
  }
}
