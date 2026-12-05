import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/project_session.dart';
import '../common/when_free.dart';
import 'history_calls.dart';
import 'history_pane.dart';
import 'history_words.dart';

/// The part of the editor's history: the way back and forward by the bar, and the list of every
/// step the engine holds, which a tap goes to.
const EditorPart historyPart = EditorPart(
  title: 'History',
  pane: EditorPane(
    region: PaneRegion.details,
    icon: Icons.history,
    builder: _pane,
  ),
  actions: _bar,
);

Widget _pane(BuildContext context, ProjectSession session, EditorPart part) =>
    HistoryPane(session: session);

List<Widget> _bar(BuildContext context, ProjectSession session) => <Widget>[
  HistoryButtons(session: session),
];

/// Undo and redo, each named by the step the engine would take.
class HistoryButtons extends StatelessWidget {
  /// The buttons of the history of the project of [session].
  const HistoryButtons({super.key, required this.session});

  /// The open project.
  final ProjectSession session;

  @override
  Widget build(BuildContext context) {
    final DocumentSlice<HistoryState> history = session.document.history;
    // The jobs slice is read only while something listens to it, and a call of the history says
    // only that an export was running when it was asked; its changes rebuild nothing here.
    return ValueListenableBuilder<JobsState?>(
      valueListenable: session.document.jobs,
      child: _buttons(history),
      builder: (_, _, Widget? buttons) => buttons!,
    );
  }

  Widget _buttons(DocumentSlice<HistoryState> history) =>
      ValueListenableBuilder<HistoryState?>(
        valueListenable: history,
        builder: (BuildContext context, HistoryState? state, _) => WhenFree(
          edits: session.edits,
          builder: (BuildContext context, bool mayPress, _) {
            final HistoryCalls calls = HistoryCalls(session);
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                IconButton(
                  icon: const Icon(Icons.undo),
                  tooltip: switch (state?.undoName) {
                    final String name => 'Undo $name',
                    null => 'Nothing to undo',
                  },
                  onPressed: state == null || !mayPress
                      ? null
                      : () => unawaited(tellOf(context, calls.undo())),
                ),
                IconButton(
                  icon: const Icon(Icons.redo),
                  tooltip: switch (state?.redoName) {
                    final String name => 'Redo $name',
                    null => 'Nothing to redo',
                  },
                  onPressed: state == null || !mayPress
                      ? null
                      : () => unawaited(tellOf(context, calls.redo())),
                ),
              ],
            );
          },
        ),
      );
}
