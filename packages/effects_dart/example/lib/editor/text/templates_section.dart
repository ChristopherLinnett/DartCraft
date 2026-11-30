// The templates that can be opened: the ones the app carries, which it can name by itself, and the
// path a person writes for one the app does not know. What is opened is kept here as the pane's own
// list of what it has opened in this project, and what the engine answers of each one is shown by
// its card.
//
// The engine names an instance by the ids of its composition and its layer, and it gives those
// ids out again once the document is taken back past the state the open made, and once the
// project is found at another path: a call on such an instance then may answer or fill whatever
// else holds those ids, with no refusal. So the pane remembers where each open landed, in the
// history's own steps and at the path the project was found at, and offers a card only while
// both still say the open stands behind the document's present state.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/last_name.dart';
import '../common/project_session.dart';
import 'failure_words.dart';
import 'template_card.dart';
import 'template_fill.dart';
import 'template_offers.dart';

/// One template this pane has opened, and what it is called on the pane.
///
/// The open landed at the history's step [landedAt], called [landedLabel], with the project at
/// [landedPath]. Where no round had read the history by the time the open was made, [landedAt]
/// is null: the pane cannot say the open stands behind anything, and offers no card.
typedef OpenedTemplate = ({
  String name,
  TemplateInstance instance,
  int? landedAt,
  String? landedLabel,
  String? landedPath,
});

/// A card the pane offers no more, said in a line of its own: it makes no call at all, because
/// what its instance names now may be another state's work or another project's.
String _withdrawnWords(OpenedTemplate opened) =>
    '${opened.name}: the open that made it no longer stands behind this document\'s '
    'present state, so nothing here reads or fills it';

/// The templates that can be opened, the one way the shell has of taking a file by its path, and the
/// cards of the ones that have been opened.
class TemplatesSection extends StatefulWidget {
  /// The section of the templates of the project [session] holds open.
  const TemplatesSection({super.key, required this.session});

  /// The project the templates are opened in.
  final ProjectSession session;

  @override
  State<TemplatesSection> createState() => _TemplatesSectionState();
}

class _TemplatesSectionState extends State<TemplatesSection> {
  final TextEditingController _path = TextEditingController();
  final List<OpenedTemplate> _opened = <OpenedTemplate>[];
  String? _answer;
  bool _busy = false;

  /// Counted again whenever the pane is handed another document: an answer owed the document
  /// before belongs to it and says nothing on this one's pane.
  int _generation = 0;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(TemplatesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // What was opened belongs to the project it was opened in. Another project, or the same one
    // opened again, is another document, and its pane has nothing open yet; and whatever is
    // still awaited of the document before is that one's answer, no part of this one's.
    if (widget.session.document != oldWidget.session.document) {
      _generation++;
      _opened.clear();
      _answer = null;
      _busy = false;
      _path.clear();
    }
  }

  /// Opens the template at [path], called [name] on the pane, and shows its card.
  Future<void> _open(String name, Future<String> path) async {
    if (_busy) return;
    final int generation = _generation;
    setState(() {
      _busy = true;
      _answer = null;
    });
    try {
      final TemplateInstance instance = await openTemplate(
        widget.session.document,
        await path,
      );
      // The state of the history the open landed in is what the card is offered against from
      // then on, and no round has read it yet: the pane waits for the round the open makes,
      // and remembers where that one found the history and the project.
      await widget.session.document.refresh();
      if (!mounted || generation != _generation) return;
      final HistoryState? landed = widget.session.document.history.value;
      final int? at = landed?.current;
      setState(() {
        _opened.add((
          name: name,
          instance: instance,
          landedAt: at,
          landedLabel: at == null ? null : landed!.steps[at].label,
          landedPath: widget.session.document.project.value?.path,
        ));
        _answer = null;
      });
    } on Object catch (failure) {
      if (!mounted || generation != _generation) return;
      setState(() => _answer = wordsOf(failure));
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  /// Opens the template whose path the field holds, as it stands, wherever it lies.
  Future<void> _openWhatWasWritten() async {
    // The path goes to the engine exactly as it was written: spaces are characters of a
    // name like any others, and whether the path stands is the engine's to answer. Only
    // the question of whether anything was written at all ignores the spaces.
    final String path = _path.text;
    if (path.trim().isEmpty || _busy) return;
    await _open(lastNameOf(path), Future<String>.value(path));
  }

  @override
  Widget build(BuildContext context) {
    // What each card is offered against is the document's own state: the history says which
    // step the document stands in, and the project the path it is found at. Where either read
    // failed, the answer it last gave stands here beside the refusal, as a failed read stands
    // wherever it is shown.
    final EffectsDocument document = widget.session.document;
    final DocumentSlice<HistoryState> history = document.history;
    final DocumentSlice<ProjectState> project = document.project;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        history,
        history.error,
        project,
        project.error,
      ]),
      builder: (_, _) {
        final HistoryState? state = history.value;
        final String? path = project.value?.path;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (final TemplateOffer offer in carriedTemplates())
              ListTile(
                enabled: !_busy,
                leading: const Icon(Icons.card_giftcard),
                title: Text(offer.name),
                subtitle: const Text('the card this app carries'),
                trailing: TextButton(
                  onPressed: _busy
                      ? null
                      : () => unawaited(
                          _open(offer.name, offer.putIn(widget.session.folder)),
                        ),
                  child: const Text('Open'),
                ),
              ),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _path,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'Or the path of a template',
                    ),
                    onSubmitted: (_) => unawaited(_openWhatWasWritten()),
                  ),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => unawaited(_openWhatWasWritten()),
                  child: const Text('Open by path'),
                ),
              ],
            ),
            if (_answer case final String words)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  words,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            // Where a read that says where the document stands failed, what it last answered
            // stands on as what the cards are offered against, and the refusal of the read
            // that failed is told beside it, as a failed read stands wherever it is shown.
            if (history.error.value case final CraftException failure)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(wordsOf(failure)),
              ),
            if (project.error.value case final CraftException failure)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(wordsOf(failure)),
              ),
            for (final OpenedTemplate opened in _opened)
              if (_offers(opened, state, path))
                TemplateInstanceCard(
                  key: ObjectKey(opened.instance),
                  instance: opened.instance,
                  name: opened.name,
                  onForgotten: () => setState(() => _opened.remove(opened)),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(_withdrawnWords(opened)),
                ),
          ],
        );
      },
    );
  }

  /// Whether the document still stands where this open landed: its history has that very step
  /// at or behind the state it is in, and the project is still the one found at the path the
  /// open was made in. Those are the document's own words for the two calls after which an
  /// instance must not be used: a history stepped back over the open, and a project found at
  /// another path, which is how an opened or replaced project shows. Past either the engine
  /// may name the instance's ids with another card's, so the card makes no call any more.
  bool _offers(OpenedTemplate opened, HistoryState? state, String? path) {
    final int? landedAt = opened.landedAt;
    if (landedAt == null) return false;
    if (opened.landedPath != path) return false;
    if (state == null || landedAt >= state.steps.length) return false;
    final HistoryStep landed = state.steps[landedAt];
    return landed.depth == 0 &&
        landed.label == opened.landedLabel &&
        state.current >= landedAt;
  }
}
