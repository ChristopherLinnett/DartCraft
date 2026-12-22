// The card of one opened template: the controls the engine answers for it, each filled by the type
// the engine gives it.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
import '../common/failure_words.dart';
import '../common/media_importer.dart';
import '../common/media_source.dart';
import '../common/project_session.dart';
import 'apply_field.dart';
import 'gone.dart';
import 'opened_template.dart';
import 'slice_view.dart';
import 'template_fill.dart';
import 'value_words.dart';

/// One opened template, as the engine answers it.
///
/// Its controls are read when the card is first shown, after each fill, and whenever the person asks.
/// A read that fails leaves what was last answered where it is, with its refusal beside it. One the
/// engine refuses because it does not hold the instance lets the open go, in those words.
class TemplateInstanceCard extends StatefulWidget {
  /// The card of [opened], which [onForgotten] takes off the pane, in the project [session] holds
  /// open: a file a media control is filled with is imported into it before the control is told.
  const TemplateInstanceCard({
    super.key,
    required this.opened,
    required this.session,
    required this.onForgotten,
  });

  /// The opened template.
  final OpenedTemplate opened;

  /// The open project, whose media folder takes the copy of a file the engine then imports.
  final ProjectSession session;

  /// Called when the person takes the card off the pane. Nothing of the project is changed: what the
  /// engine holds of the instance is the engine's.
  final VoidCallback onForgotten;

  @override
  State<TemplateInstanceCard> createState() => _TemplateInstanceCardState();
}

class _TemplateInstanceCardState extends State<TemplateInstanceCard> {
  List<TemplateControl>? _controls;
  String? _answer;

  /// The refusal of the last read of the controls, and the signal of its changes: while it holds
  /// one, nothing the engine answers of a control has been told; a read told lets it go.
  final ValueNotifier<CraftException?> _refused =
      ValueNotifier<CraftException?>(null);

  /// How many of the card's calls have not ended, and the end of the last of them.
  int _calls = 0;
  Future<void> _lastCall = Future<void>.value();

  /// A file this card imported whose control the engine refused: the path and the item made of it,
  /// one value, so a second try of the same file can set again without importing twice for it —
  /// while the project still lists that item, which says the import it made still stands. It is
  /// forgotten by the next fill of the file that succeeds, and by any fill of another path.
  ({String path, Object item})? _stands;

  @override
  void initState() {
    super.initState();
    unawaited(_inOrder(_read));
  }

  @override
  void dispose() {
    _refused.dispose();
    super.dispose();
  }

  /// Makes [calls] once those asked for before them have ended, so that no read lands beside a fill:
  /// a fill, which has the project's turn, waits for a read of the card's on its way, which takes
  /// none. The card is busy from the asking to the end.
  Future<T> _inOrder<T>(Future<T> Function() calls) async {
    final Future<void> before = _lastCall;
    final Completer<void> ended = Completer<void>();
    _lastCall = ended.future;
    setState(() => _calls++);
    try {
      await before;
      return await calls();
    } finally {
      ended.complete();
      if (mounted) setState(() => _calls--);
    }
  }

  /// Asks the engine what the controls are now, and answers them, or `null` where it did not.
  Future<List<TemplateControl>?> _read() async {
    String? answer;
    try {
      final List<TemplateControl> controls = await widget.opened.ask(
        (TemplateInstance instance) => instance.controls(),
      );
      if (mounted) {
        setState(() {
          _controls = controls;
          _answer = null;
          _refused.value = null;
        });
      }
      return controls;
    } on Gone catch (gone) {
      answer = gone.words;
    } on NotFoundException catch (gone) {
      answer = wordsOf(gone);
      widget.opened.goneIn(answer);
    } on CraftException catch (failure) {
      answer = wordsOf(failure);
      // The refusal is what the fields beside it weigh their reads against; a card that is gone
      // when the read ends has none of them left to tell, and its notifier has gone with it.
      if (mounted) _refused.value = failure;
    } on Object catch (failure) {
      answer = wordsOf(failure);
    }
    if (mounted) setState(() => _answer = answer);
    return null;
  }

  /// Fills [control] with what was [written] in [field], and answers what the engine answers the
  /// control holds then, or `null` where it was not read.
  Future<String?> _fill(
    TemplateControl control,
    ControlField field,
    String written,
  ) => _inOrder(() async {
    try {
      if (field.takesFile) {
        await _fillMedia(control, written);
      } else {
        await widget.opened.ask(
          (TemplateInstance instance) => field.fill(instance, control, written),
        );
      }
    } on Object {
      // A fill that stopped partway may have changed the project, as an import that stands has:
      // the document reads it before the turn the fill has is given back.
      await widget.session.document.refresh();
      rethrow;
    }
    for (final TemplateControl now
        in await _read() ?? const <TemplateControl>[]) {
      if (now.name == control.name) return ControlField.of(now)?.holds;
    }
    return null;
  });

  /// Fills the media control [control] with the file whose path was [written]: the editor's copy of
  /// the file and the engine's import of it come first, and only the item the engine made of it is
  /// what the control is then given. The import and the set each go through the open's one gate
  /// ([OpenedTemplate.ask]) — the import once the copy has ended — so an open that was let go while
  /// the file was copied imports nothing, and one let go between the import and the set sends no
  /// set, and the line that replaced the card says what the import stands in the project.
  ///
  /// Throws a refusal of the import as it is, which says nothing stands. Throws one of the set
  /// beside the import that stands: the item is kept, one value, so a second try sets again without
  /// importing again for it while the project lists the item.
  Future<void> _fillMedia(TemplateControl control, String written) async {
    Object? item;
    final ({String path, Object item})? stands = _stands;
    if (stands != null &&
        stands.path == written &&
        _projectLists(stands.item)) {
      item = stands.item;
    } else {
      _stands = null;
      final ImportMade made = await importMedia(
        widget.session,
        MediaOffer.file(written),
        through: (Future<Object?> Function() call) =>
            widget.opened.ask((_) => call()),
      );
      if (made.merged) throw _ProjectMerged(written);
      item = made.items.first;
    }
    try {
      await widget.opened.ask(
        (TemplateInstance instance) =>
            widget.session.document.engine.essential.set_(
              // The control was listed by the instance's own read, which an instance with no
              // identity makes none of, so this instance has one.
              instance: instance.instance!,
              control: ItemReference.name(control.name),
              item: item,
            ),
      );
    } on Gone {
      widget.opened.saidWhereTheCardWas(_importStands);
      rethrow;
    } on CraftException catch (refusal) {
      _stands = (path: written, item: item!);
      throw _SetRefused(refusal);
    }
    _stands = null;
  }

  /// Whether the project's own reading lists [item], the one the engine made of an imported file:
  /// one the import was undone is no longer listed, and the same file written again is then a fresh
  /// import rather than the naming of an item that has gone.
  bool _projectLists(Object item) {
    final ProjectState? project = widget.session.document.project.value;
    return switch ((project, item)) {
      (final ProjectState project, final num id) => project.items.any(
        (ProjectItem each) => each.id == id.toInt(),
      ),
      _ => false,
    };
  }

  @override
  Widget build(BuildContext context) {
    final bool busy = _calls > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                widget.opened.name,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Read its controls',
              onPressed: busy ? null : () => unawaited(_inOrder(_read)),
            ),
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: 'Take it off this pane',
              // A field that is left by this very tap is written first.
              onPressed: busy ? null : widget.onForgotten,
            ),
          ],
        ),
        RefusalSlot(words: _answer),
        if (_controls case final List<TemplateControl> controls)
          for (final TemplateControl control in controls)
            _ControlRow(
              control: control,
              busy: busy,
              refused: _refused,
              edits: widget.session.edits,
              fill: (ControlField field, String written) =>
                  _fill(control, field, written),
            )
        else if (busy)
          const Padding(
            padding: EdgeInsets.all(8),
            child: CircularProgressIndicator(),
          ),
      ],
    );
  }
}

/// One control of an opened template, filled the way its type says, or shown as one this editor has
/// no way of filling, with the type the engine gives it.
class _ControlRow extends StatelessWidget {
  const _ControlRow({
    required this.control,
    required this.busy,
    required this.refused,
    required this.edits,
    required this.fill,
  });

  final TemplateControl control;
  final bool busy;

  /// The refusal of the last read of the controls, passed to the field beside them.
  final ValueListenable<CraftException?> refused;

  /// The turn to change the project, which a fill takes.
  final EditTurn edits;

  final Future<String?> Function(ControlField field, String written) fill;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('${control.name} (${control.kind})'),
        if (ControlField.of(control) case final ControlField field)
          ApplyField(
            key: ValueKey<String>(control.name),
            label: field.label,
            engineText: field.holds,
            refused: refused,
            edits: edits,
            multiline: field.multiline,
            busy: busy,
            // A control that takes a file is filled by an import, and an import is what the
            // person's own finish of the field does — a leaving asks for no file: it has no way
            // back from what the engine makes of one.
            writesOnLeave: !field.takesFile,
            finish: (String written) => fill(field, written),
          )
        else ...<Widget>[
          Text(cannotFillWords(control)),
          Text(valueWords(control.value)),
        ],
      ],
    ),
  );
}

/// What is said wherever a file stands imported and nothing points it at a control: under the field
/// of a card that stands, in the line of one that has gone.
const String _importStands =
    'The file is imported in the project as a step of its own and stands '
    'there until it is undone.';

/// A media control's refusal of the item it was given after its file had imported: the engine keeps
/// the import as a step of the undo history of its own, so the refusal is told beside what stands.
final class _SetRefused implements Exception {
  /// The control's refusal, in [refusal].
  const _SetRefused(this.refusal);

  /// What the control answered the set with.
  final CraftException refusal;

  @override
  String toString() => '${wordsOf(refusal)}. $_importStands';
}

/// What was written in a media field was a whole project: the engine merged it into this one and
/// made no item, so there is nothing that a control could be given.
final class _ProjectMerged implements Exception {
  /// The project file, at [path].
  const _ProjectMerged(this.path);

  /// Where the file was.
  final String path;

  @override
  String toString() =>
      '$path is a whole project: the engine merged it into this one, so it '
      'made nothing to put in the control.';
}
