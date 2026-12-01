// The templates that can be opened: the ones the app carries, which it can name by itself, and the
// path a person writes for one the app does not know. What is opened is kept here as the pane's own
// list of what it has opened in this project, and what the engine answers of each one is shown by
// its card.
//
// The engine names an instance by the ids of its composition and its layer, and it gives those ids
// out again once the document is taken back past the state the open made, once the project is
// found at another path, and once the same project is opened again from its file: a call on such
// an instance then may answer or fill whatever else holds those ids, with no refusal. Nothing of
// this is the library's to guard, so the contract is the pane's: an open is offered against the
// step of the history its own round read back, and against the path the project was found at then,
// and is let go the moment the document's answers cannot say that step stands behind the state the
// document is in now.
//
// A step is named by its place and its label, which name a place and not a step. Another branch can
// hold this very label at this very index, and a project opened again from its file stands at this
// very path with its own steps from the first. So whether an open stands is never asked of one
// answer on its own, which a replacement could look exactly like; it is asked of what the pane
// watched between one answer and the next, and whatever it cannot account for is taken as the open
// being gone. Once an open is let go it is gone for good: a redo that comes back over the very
// state comes back having passed the work that was made beside it, and nothing here offers the
// instance again.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/last_name.dart';
import '../common/project_session.dart';
import 'failure_words.dart';
import 'refusal_slot.dart';
import 'template_card.dart';
import 'template_fill.dart';
import 'template_offers.dart';

/// One template this pane has opened, and everything it watched of the document while it offered
/// the card that open made.
///
/// The open is let go, for good and by [words], the first moment the answers the pane is watching
/// cannot say the step it landed on stands behind the state the document is in: an undo or a jump
/// that took it back, the place it landed on held by another step, a project found where it was
/// not, a read of either that failed or has not landed, and any change of the history that the
/// pane did not see happen. Failing closed is the rule: no read, no card.
final class _OpenedTemplate {
  /// The open of [name], which made [instance] and is waiting for the round after it.
  _OpenedTemplate({required this.name, required this.instance});

  /// What the open is called on the pane.
  final String name;

  /// What the open made, while the pane still offers its card: null from the moment the open was
  /// let go, so that nothing here can name an instance to the engine again.
  TemplateInstance? instance;

  /// The step the open's own round read the document standing in, called what it was called then,
  /// in a project found at this path. The pane cannot say any of it until that round answered.
  int? _landedAt;
  String? _landedLabel;
  String? _landedPath;

  /// The same three answers as the last one the pane accepted, and the counts the history gave
  /// with them: where the document stood in it, how many branches it kept, and how many states it
  /// listed. What the pane watched is weighed against these, and they are kept only once what
  /// came beside them is accounted for.
  int? _stoodAt;
  int? _keptBranches;
  int? _keptStates;

  /// Whether the pane watched the document step back since its last accepted answer without
  /// taking the open's step back with it. That is the one change of the history's branch count it
  /// can account for, and it is spent by the branch it explains.
  bool _stepWatched = false;

  /// Why this open is no longer offered, in one line, or null while it is.
  String? words;

  /// Whether the card this open made is still offered.
  bool get offered => instance != null;

  /// What the round after the open told it: [landed] is what the history read, and [path] where
  /// the project was found, both from that one read, and both null where that round read nothing.
  ///
  /// The open made its steps whether or not anything read them back, and a card is offered against
  /// the state the open left rather than against no state at all: where the read is missing, the
  /// open is let go at once.
  void landed(HistoryState? landed, String? path) {
    if (landed == null ||
        path == null ||
        landed.current >= landed.steps.length) {
      _letGo('the state its open left was never read back');
      return;
    }
    _landedAt = landed.current;
    _landedLabel = landed.steps[landed.current].label;
    _landedPath = path;
    _stoodAt = landed.current;
    _keptBranches = landed.branches;
    _keptStates = landed.steps.length;
  }

  /// What the pane watched of the document between the answer it accepted and this one: the
  /// history's [state], refused as [historyFailure] where it was refused, the project as [project]
  /// in the same way, and whether any of what came in says the open is gone.
  ///
  /// Whether the answer says so is not asked of the open's step alone, which a step of another
  /// branch can wear. What tells is the history's own count of what it keeps: an undo past the
  /// open followed by a new edit leaves the open's very place and label behind, and the branch it
  /// made beside them, which is a branch the pane never saw an undo make.
  bool watch(
    HistoryState? state,
    Object? historyFailure,
    ProjectState? project,
    Object? projectFailure,
  ) {
    if (!offered) return false;
    if (historyFailure != null || projectFailure != null) {
      return _letGo('this document could not be read');
    }
    if (state == null || project == null) {
      return _letGo('this document has nothing to say where it stands');
    }
    if (project.path != _landedPath) {
      return _letGo('the project is not the one its open was made in');
    }
    final int at = _landedAt!;
    final List<HistoryStep> steps = state.steps;
    // Which came first is asked in the order the two say different things: a history that no
    // longer holds the step at all, which is how a project opened again from its file shows,
    // says nothing of an undo, and only a history that holds the step and stands behind it
    // says the document was stepped back.
    if (steps.length <= at ||
        steps[at].depth != 0 ||
        steps[at].label != _landedLabel) {
      return _letGo('the step it landed on is another step now');
    }
    if (state.current < at) return _letGo('an undo took it back');
    // The branch count and the count of states are the document's own telling of what it kept
    // while nobody was looking. A branch the pane did not see an undo make, or states that went
    // without the pane seeing them go, is a moment it was handed over: what the open stood through
    // and what it did not cannot be told apart afterwards.
    if (state.branches != _keptBranches || state.steps.length < _keptStates!) {
      if (state.branches > _keptBranches! &&
          state.steps.length > _keptStates! &&
          _stepWatched) {
        _stepWatched = false;
      } else {
        return _letGo('the history moved between two of its reads');
      }
    }
    _stepWatched = state.current < _stoodAt!;
    _stoodAt = state.current;
    _keptBranches = state.branches;
    _keptStates = state.steps.length;
    return false;
  }

  /// Says this open is gone, lets go of what it made, and answers that it is now gone.
  bool _letGo(String why) {
    instance = null;
    words = '$name: $why, so nothing here reads or fills it';
    return true;
  }

  /// Says this open is gone in the engine's own words, which is how a refusal that names the
  /// instance is told: the engine does not hold what the open made any more.
  bool goneIn(String words) {
    instance = null;
    this.words = '$name: $words, so nothing here reads or fills it';
    return true;
  }
}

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
  final List<_OpenedTemplate> _opened = <_OpenedTemplate>[];
  String? _answer;
  bool _busy = false;

  /// Counted again whenever the pane is handed another document: an answer owed the document
  /// before belongs to it and says nothing on this one's pane.
  int _generation = 0;

  /// What the pane watches the document through, and its same listening taken down again.
  Listenable? _watched;

  @override
  void initState() {
    super.initState();
    _startWatching();
  }

  @override
  void dispose() {
    _stopWatching();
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
      _startWatching();
    }
  }

  /// The answers this pane watches: the history and the project, each with its refusal.
  ///
  /// The listening that paints the pane is not enough for these. It is given the answers, but a
  /// frame that folds two of the document's changes into one painting folds the moment an open was
  /// taken back in with them, and a card handed only the answer after that moment cannot tell it
  /// from a state its open stood through. What is heard per change is what can tell.
  void _startWatching() {
    _stopWatching();
    final EffectsDocument document = widget.session.document;
    _watched = Listenable.merge(<Listenable>[
      document.history,
      document.history.error,
      document.project,
      document.project.error,
    ])..addListener(_letGoOfWhatMoved);
  }

  void _stopWatching() {
    _watched?.removeListener(_letGoOfWhatMoved);
    _watched = null;
  }

  /// Asks every open still offered what the document's fresh answers say of it, and paints the
  /// cards it let go of as the lines they are.
  void _letGoOfWhatMoved() {
    if (!mounted) return;
    final EffectsDocument document = widget.session.document;
    bool gone = false;
    for (final _OpenedTemplate opened in _opened) {
      gone |= opened.watch(
        document.history.value,
        document.history.error.value,
        document.project.value,
        document.project.error.value,
      );
    }
    if (gone) setState(() {});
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
      final EffectsDocument document = widget.session.document;
      final TemplateInstance instance = await openTemplate(
        document,
        await path,
      );
      // The card stands on what the round after the open read back: the step the open landed in,
      // and the path the project was found at. A round that left its reads over for a burst, or
      // was refused, or answered nothing, tells where the open landed as little as no round at all,
      // and the open is let go rather than offered against a guess.
      final RefreshOutcome read = await document.refresh();
      if (!mounted || generation != _generation) return;
      final _OpenedTemplate opened = _OpenedTemplate(
        name: name,
        instance: instance,
      );
      opened.landed(
        read == RefreshOutcome.readEverything &&
                document.history.error.value == null
            ? document.history.value
            : null,
        read == RefreshOutcome.readEverything &&
                document.project.error.value == null
            ? document.project.value?.path
            : null,
      );
      setState(() {
        _opened.add(opened);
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
            // What a read answered, and the refusal of the one that failed, each in a slot of its
            // own that is there whether it has anything to say or not: a line coming and going
            // would otherwise move everything below it, and a field moved is a field begun again.
            RefusalSlot(words: _answer),
            RefusalSlot(
              words: switch (history.error.value) {
                final CraftException failure => wordsOf(failure),
                null => null,
              },
            ),
            RefusalSlot(
              words: switch (project.error.value) {
                final CraftException failure => wordsOf(failure),
                null => null,
              },
            ),
            // One slot per open, and the slot stays whether the card stands in it or the line
            // saying the open is gone: what an open made is never taken back out of the list, and
            // nothing that answers later puts it back.
            for (final _OpenedTemplate opened in _opened)
              Padding(
                key: ObjectKey(opened),
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: switch (opened.instance) {
                  final TemplateInstance instance => TemplateInstanceCard(
                    key: ObjectKey(instance),
                    instance: instance,
                    name: opened.name,
                    onForgotten: () => setState(() => _opened.remove(opened)),
                    onGone: (String words) =>
                        setState(() => opened.goneIn(words)),
                  ),
                  null => Text(opened.words!),
                },
              ),
          ],
        );
      },
    );
  }
}
