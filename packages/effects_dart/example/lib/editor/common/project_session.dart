import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

import 'edit_turn.dart';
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

  /// The parts that can hold an edit of the person's that is not finished yet, each told of the
  /// leave by [settleForLeave] before the engine is asked anything of it.
  final List<Future<bool> Function()> _leaving = <Future<bool> Function()>[];

  /// Says to [settle] that the project is about to be left, and answers the call that takes that
  /// saying off again. A part whose pane can hold an unfinished edit — a field typed and not
  /// written — registers while its pane stands and takes itself off as the pane goes, so that no
  /// part is asked of a place it no longer stands in. [settle] finishes what its part holds, in
  /// the part's own way of finishing it, and answers whether the leave may be gone on with.
  VoidCallback onLeaving(Future<bool> Function() settle) {
    _leaving.add(settle);
    return () => _leaving.remove(settle);
  }

  /// Finishes what the parts hold unfinished before the project is left, one after another, and
  /// answers `false` at the first whose finish answers false or ends in a failure: what a part
  /// could not finish keeps the person in the project, where they can finish it. Asked again, it
  /// asks everything once more; what stood finished answers so, asking nothing.
  Future<bool> settleForLeave() async {
    for (final Future<bool> Function() settle
        in List<Future<bool> Function()>.of(_leaving)) {
      try {
        if (!await settle()) return false;
      } on Object {
        return false;
      }
    }
    return true;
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
  }

  bool _ended = false;
}
