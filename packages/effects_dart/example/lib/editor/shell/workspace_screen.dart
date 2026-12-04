import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/editor_environment.dart';
import '../common/editor_part.dart';
import '../common/leave_finishes.dart';
import '../common/project_session.dart';
import '../common/project_store.dart';
import '../common/when_free.dart';
import 'parts.dart';
import 'workspace_layout.dart';

/// The screen of one open project: it starts the project's document, shows the workspace over it,
/// and saves and ends it.
class WorkspaceScreen extends StatefulWidget {
  /// The workspace of [folder], made of [parts].
  const WorkspaceScreen({
    super.key,
    required this.folder,
    this.parts = editorParts,
  });

  /// The project.
  final ProjectFolder folder;

  /// The parts of the workspace.
  final List<EditorPart> parts;

  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  Future<ProjectSession>? _opening;
  ProjectSession? _session;
  bool _leaving = false;

  /// The saying of the last refused leave, if its keeper had an identity: the layout is told to
  /// show that part's pane. A new refusal is a new saying, numbered; a refusal none was met
  /// since the last is no saying at all, and the layout stands where it stands.
  LeaveReveal? _reveal;
  int _refusals = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _opening ??= ProjectSession.begin(
      widget.folder,
      EditorScope.of(context).startDocument,
    ).then((ProjectSession session) => _session = session);
  }

  // A screen that goes away by any road ends its engine, one that is still opening as soon as it
  // has opened. The leave has ended it already when it asked, and a second end asks the engine for
  // nothing. What fails has nobody left to tell: a project that did not open has left no engine,
  // and an end that fails has ended it.
  @override
  void dispose() {
    _opening?.then((ProjectSession session) => session.close()).ignore();
    super.dispose();
  }

  Future<void> _leave() async {
    // A second back, while the first is asking or ending and while the page slides away, would pop
    // the page below too.
    if (_leaving) return;
    // The fields of the project hear of the leaving from this line, one frame ahead of any
    // build that could carry it: what the asking weighs is all the person has to say, and a
    // key must find the fields refusing before the first of the asking is under way.
    _session?.leaveOnItsWay.value = true;
    setState(() => _leaving = true);
    // One that is still opening, or did not open, has nothing to ask of.
    final ProjectSession? session = _session;
    if (session != null) {
      // The parts finish what they hold before the engine is asked about it, so that what one of
      // them writes of the person's counts among what the project has to save. What a part cannot
      // finish keeps the person in the project; the back that asked is none, and the next asks
      // again. The pane that kept it comes to the front, where what was typed and the refusal's
      // own words stand to be seen and finished.
      final LeaveAnswer stood = await session.settleForLeave();
      if (stood.how == FinishAnswer.unfinished) {
        if (mounted) {
          session.leaveOnItsWay.value = false;
          setState(() {
            _leaving = false;
            switch (stood.heldBy) {
              case final Object keptBy:
                _reveal = LeaveReveal(keptBy, ++_refusals);
              case null:
                _reveal = null;
            }
          });
        }
        return;
      }
      if (!await _mayLeave(session)) {
        if (mounted) {
          session.leaveOnItsWay.value = false;
          setState(() => _leaving = false);
        }
        return;
      }
      await _close(session);
    }
    if (mounted) Navigator.of(context).pop();
  }

  /// Ends the project's engine. An end that fails has ended it all the same, so the person leaves,
  /// and is told.
  Future<void> _close(ProjectSession session) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      await session.close();
    } on CraftException catch (failure) {
      messenger.showSnackBar(SnackBar(content: Text(failure.message)));
    }
  }

  Future<bool> _mayLeave(ProjectSession session) async {
    if (!await session.hasUnsavedChanges()) return true;
    if (!mounted) return false;
    final _Leave? choice = await showDialog<_Leave>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Unsaved changes'),
        content: Text('${widget.folder.name} has changes that are not saved.'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(_Leave.stay),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_Leave.discard),
            child: const Text('Discard'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_Leave.save),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    return switch (choice) {
      _Leave.discard => true,
      _Leave.save => await _saveWhenFree(session),
      _Leave.stay || null => false,
    };
  }

  /// Saves as the leave's choice, once the project's turn is free: what a save saves is what the
  /// project holds by the time every edit on it has ended and been read, so a choice of save that
  /// meets an edit is waited for, never made beside it.
  Future<bool> _saveWhenFree(ProjectSession session) async {
    await session.edits.free;
    return _save(session);
  }

  /// Saves in the project's turn, as every edit is taken in it, and answers whether it was saved;
  /// a refusal is shown in the words the engine gave. A save asked while an edit — a drag among
  /// them — or another save has the turn sends the engine nothing and is not kept for later: what
  /// it would save now may be half of what that edit is making.
  Future<bool> _save(ProjectSession session) async {
    try {
      return await session.edits.run(session.save);
    } on CraftException catch (refusal) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Not saved: ${refusal.message}')),
        );
      }
      return false;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (bool didPop, Object? _) {
      if (!didPop) unawaited(_leave());
    },
    child: FutureBuilder<ProjectSession>(
      future: _opening,
      builder: (BuildContext context, AsyncSnapshot<ProjectSession> snapshot) {
        final ProjectSession? session = snapshot.data;
        return AbsorbPointer(
          // What is asked of a project while it is left would be asked of an engine that ends.
          absorbing: _leaving,
          child: ExcludeFocus(
            // The whole workspace takes no typing while the leave is on its way: no tap
            // reaches a control and no field asks for the keyboard, from the first ask of
            // the parts to the end of the leave or its refusal. A field already typing is
            // kept in none's reach this way — an excluded pane takes the keyboard from no
            // one — so it refuses what it is handed itself, as every field of the panes
            // does; and it hears of the leaving from its first line, before this build.
            // What the asking weighed is all the person had to say; nothing may arrive
            // after it was weighed and stand dropped when the leave goes on.
            excluding: _leaving,
            child: Scaffold(
              // The keyboard covers the panes, which have no room to give it on a phone held sideways;
              // what the person types in stands over it.
              resizeToAvoidBottomInset: false,
              appBar: AppBar(
                title: Text(widget.folder.name),
                actions: <Widget>[
                  if (session != null) ...<Widget>[
                    for (final EditorPart part in widget.parts)
                      ...?part.actions?.call(context, session),
                    ValueListenableBuilder<ProjectState?>(
                      valueListenable: session.document.project,
                      builder: (_, ProjectState? project, _) => WhenFree(
                        edits: session.edits,
                        builder: (BuildContext context, bool mayPress, _) =>
                            IconButton(
                              tooltip: 'Save',
                              icon: const Icon(Icons.save),
                              // The save reads the turn as the history's buttons do: shut
                              // while a drag or another save holds it, open beside a free
                              // turn when the project has changes to write.
                              onPressed: project?.dirty == true && mayPress
                                  ? () => unawaited(_save(session))
                                  : null,
                            ),
                      ),
                    ),
                  ],
                ],
              ),
              body: switch (snapshot) {
                AsyncSnapshot(hasError: true, :final Object error) => Center(
                  child: Text(
                    error is CraftException ? error.message : '$error',
                  ),
                ),
                _ when session == null => const Center(
                  child: CircularProgressIndicator(),
                ),
                _ => WorkspaceLayout(
                  parts: widget.parts,
                  session: session,
                  revealing: _reveal,
                ),
              },
            ),
          ),
        );
      },
    ),
  );
}

enum _Leave { stay, discard, save }
