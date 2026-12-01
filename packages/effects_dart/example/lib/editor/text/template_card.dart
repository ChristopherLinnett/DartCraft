// The card of one opened template: the controls the engine answers for it, each filled by the type
// the engine gives it.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../common/failure_words.dart';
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
  /// The card of [opened], which [onForgotten] takes off the pane.
  const TemplateInstanceCard({
    super.key,
    required this.opened,
    required this.onForgotten,
  });

  /// The opened template.
  final OpenedTemplate opened;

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

  /// How many turns have not ended, and the end of the last of them.
  int _turns = 0;
  Future<void> _lastTurn = Future<void>.value();

  @override
  void initState() {
    super.initState();
    unawaited(_inTurn(_read));
  }

  @override
  void dispose() {
    _refused.dispose();
    super.dispose();
  }

  /// Makes [calls] once those asked for before them have ended, so that no read lands beside a fill:
  /// a field that is left writes itself whatever the card is doing then. The card is busy from the
  /// asking to the end.
  Future<T> _inTurn<T>(Future<T> Function() calls) async {
    final Future<void> before = _lastTurn;
    final Completer<void> ended = Completer<void>();
    _lastTurn = ended.future;
    setState(() => _turns++);
    try {
      await before;
      return await calls();
    } finally {
      ended.complete();
      if (mounted) setState(() => _turns--);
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
      _refused.value = failure;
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
  ) => _inTurn(() async {
    await widget.opened.ask(
      (TemplateInstance instance) => field.fill(instance, control, written),
    );
    for (final TemplateControl now
        in await _read() ?? const <TemplateControl>[]) {
      if (now.name == control.name) return ControlField.of(now)?.holds;
    }
    return null;
  });

  @override
  Widget build(BuildContext context) {
    final bool busy = _turns > 0;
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
              onPressed: busy ? null : () => unawaited(_inTurn(_read)),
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
    required this.fill,
  });

  final TemplateControl control;
  final bool busy;

  /// The refusal of the last read of the controls, passed to the field beside them.
  final ValueListenable<CraftException?> refused;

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
            multiline: field.multiline,
            busy: busy,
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
