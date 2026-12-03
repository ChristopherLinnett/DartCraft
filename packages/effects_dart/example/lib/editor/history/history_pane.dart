import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/project_session.dart';
import '../common/when_free.dart';
import 'history_calls.dart';

/// The steps the engine has taken, one row each in the engine's order, with the one the document
/// is in marked: a tap on another goes there, and no row may be tapped while another edit of the
/// project has the turn, which is when a jump would be asked over a change that has not settled.
class HistoryPane extends StatelessWidget {
  /// The history of the project of [session].
  const HistoryPane({super.key, required this.session});

  /// The open project.
  final ProjectSession session;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      Padding(
        padding: const EdgeInsets.all(8),
        child: Text('History', style: Theme.of(context).textTheme.titleMedium),
      ),
      Expanded(child: _Steps(session: session)),
    ],
  );
}

class _Steps extends StatelessWidget {
  const _Steps({required this.session});

  final ProjectSession session;

  @override
  Widget build(BuildContext context) {
    final DocumentSlice<HistoryState> history = session.document.history;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[history, history.error]),
      builder: (BuildContext context, _) {
        final HistoryState? state = history.value;
        if (state == null) {
          return Center(
            child: switch (history.error.value) {
              final CraftException failure => Text(failure.message),
              null => const CircularProgressIndicator(),
            },
          );
        }
        final HistoryCalls calls = HistoryCalls(session);
        return WhenFree(
          edits: session.edits,
          builder: (BuildContext context, bool mayPress, _) => ListView.builder(
            itemCount: state.steps.length,
            itemBuilder: (BuildContext context, int index) {
              final HistoryStep step = state.steps[index];
              return HistoryRow(
                step: step,
                onGo: step.isCurrent || !mayPress
                    ? null
                    : () => unawaited(tellOf(context, calls.goTo(step))),
              );
            },
          ),
        );
      },
    );
  }
}

/// One step of the history: its name as the engine gives it, and where it stands.
class HistoryRow extends StatelessWidget {
  /// The row of [step], which [onGo] takes the document to, or `null` for the step it is in.
  const HistoryRow({super.key, required this.step, required this.onGo});

  /// The step.
  final HistoryStep step;

  /// What a tap does.
  final VoidCallback? onGo;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    selected: step.isCurrent,
    contentPadding: EdgeInsetsDirectional.only(
      start: 16.0 + 16 * step.depth,
      end: 16,
    ),
    leading: Icon(
      step.isCurrent
          ? Icons.radio_button_checked
          : step.isFuture
          ? Icons.redo
          : Icons.radio_button_unchecked,
    ),
    title: Text(step.label),
    subtitle: switch (step) {
      HistoryStep(isCurrent: true) => const Text('now'),
      HistoryStep(isFuture: true) => const Text('ahead'),
      HistoryStep(depth: > 0) => const Text('on a branch'),
      _ => null,
    },
    onTap: onGo,
  );
}

/// Shows what [told] answers, as a message at the foot of the screen.
Future<void> tellOf(BuildContext context, Future<String> told) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  final String words = await told;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(words)));
}
