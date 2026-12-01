// One template that has been opened in the project: the controls the engine answers for it, each
// filled by the type the engine gives it, and what the engine answers when it no longer holds the
// instance at all.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import 'apply_field.dart';
import 'failure_words.dart';
import 'refusal_slot.dart';
import 'template_fill.dart';
import 'value_words.dart';

/// One opened template, as the engine answers it.
///
/// Its controls are read when the card is first shown and again whenever the person asks, and are
/// left as the engine answered them: a read that fails leaves what it last answered standing, with
/// its refusal told beside it, and nothing of the card moves. Where the answer is that the engine
/// no longer holds the instance at all, the card says so in the words it answered it with and asks
/// the pane to let the open go: what those ids name now is the engine's to say, and the card that
/// would read or fill them is offered no more.
class TemplateInstanceCard extends StatefulWidget {
  /// The card of the opened [instance], called [name], which [onForgotten] takes off the pane and
  /// [onGone] tells the pane the engine does not hold any more.
  const TemplateInstanceCard({
    super.key,
    required this.instance,
    required this.name,
    this.onForgotten,
    this.onGone,
  });

  /// The opened template, as the engine answered it when it was opened.
  final TemplateInstance instance;

  /// What the pane calls it.
  final String name;

  /// Called when the person takes the card off the pane. Nothing of the project is changed: what the
  /// engine holds of the instance is the engine's.
  final VoidCallback? onForgotten;

  /// Called with what the engine answered, once, when a read says the engine no longer holds the
  /// instance. The card cannot let the open go of its own accord: what stood behind it is the
  /// pane's to say, and it is the pane that drops the instance for good.
  final void Function(String words)? onGone;

  @override
  State<TemplateInstanceCard> createState() => _TemplateInstanceCardState();
}

class _TemplateInstanceCardState extends State<TemplateInstanceCard> {
  List<TemplateControl>? _controls;
  String? _answer;
  bool _busy = false;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_asked) {
      _asked = true;
      unawaited(_read());
    }
  }

  /// Asks the engine what its controls are now, and shows what it answers, either way. The
  /// card is busy for the whole of the asking, so no second read answers over this one.
  Future<void> _read() async {
    setState(() => _busy = true);
    try {
      await _ask();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The asking itself. Whoever awaits it holds the card busy for its length.
  Future<void> _ask() async {
    try {
      final List<TemplateControl> controls = await readControls(
        widget.instance,
      );
      if (!mounted) return;
      setState(() {
        _controls = controls;
        _answer = null;
      });
    } on Object catch (failure) {
      if (!mounted) return;
      // What the engine says of the instance is said here as it says it, with nothing put in its
      // place. What the read last answered stands on beside the refusal: a read that failed has
      // answered nothing of the controls, so nothing of them is lost by it. Where the engine says
      // it does not hold the instance, what its ids name now is the engine's to say, and the pane
      // is told to let the open go rather than the card being kept up beside words.
      if (failure is NotFoundException) {
        widget.onGone?.call(wordsOf(failure));
        return;
      }
      setState(() => _answer = wordsOf(failure));
    }
  }

  Future<void> _write(
    TemplateControl control,
    Future<void> Function() fill,
  ) async {
    // The card is busy from the fill's start to the end of the read that shows what the engine
    // took: a read answered from before the fill is nobody's to show after it, and no second
    // call may start beside a fill on its way.
    setState(() => _busy = true);
    try {
      await fill();
      if (!mounted) return;
      // What the engine now answers the control holds is what the pane shows, so the controls
      // are read again after a fill that the engine took.
      await _ask();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<TemplateControl> controls = _controls ?? <TemplateControl>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                widget.name,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Read its controls',
              onPressed: _busy ? null : () => unawaited(_read()),
            ),
            if (widget.onForgotten case final void Function() forgotten)
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Take it off this pane',
                onPressed: forgotten,
              ),
          ],
        ),
        // The refusal in its own slot, and the controls in theirs, so that a read that failed
        // moves no field of what it answered before.
        RefusalSlot(words: _answer),
        if (_busy && _controls == null)
          const Padding(
            padding: EdgeInsets.all(8),
            child: CircularProgressIndicator(),
          ),
        for (final TemplateControl control in controls)
          _ControlRow(
            control: control,
            busy: _busy,
            write: (Object? value) => _write(
              control,
              () => fillControl(widget.instance, control, value),
            ),
            writeMedia: (String path) => _write(
              control,
              () => fillMediaControl(widget.instance, control, path),
            ),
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
    required this.write,
    required this.writeMedia,
  });

  final TemplateControl control;
  final bool busy;
  final Future<void> Function(Object? value) write;
  final Future<void> Function(String path) writeMedia;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('${control.name} (${control.kind})'),
        _wayToFill(),
      ],
    ),
  );

  /// How this control is filled: the field the type the engine gives it says, or the words that say
  /// there is no way of filling it here, with that type.
  ///
  /// A control whose value the engine does not answer in the shape its type says is shown as the
  /// engine answers it, and left for the engine to be asked about.
  Widget _wayToFill() {
    final Key key = ValueKey<String>(control.name);
    final String? type = control.type;
    final String? text = textOf(control.value);
    final String? number = numberOf(control.value);
    final String? colour = colourOf(control.value);
    if (type == textControlType && text != null) {
      // A text control's value may take more than one line: a field of one line takes
      // every line break out of the text it is given, and finishing it would write that
      // loss back. The engine keeps every line break a control is given.
      return ApplyField(
        key: key,
        label: textFieldLabel,
        engineText: text,
        multiline: true,
        busy: busy,
        finish: (String written) => write(written),
      );
    }
    if (type == colourControlType && colour != null) {
      return ApplyField(
        key: key,
        label: colourFieldLabel,
        engineText: colour,
        busy: busy,
        finish: (String written) => write(colourFromText(written)),
      );
    }
    if (type == numberControlType && number != null) {
      return ApplyField(
        key: key,
        label: numberFieldLabel,
        engineText: number,
        busy: busy,
        finish: (String written) => write(numberFromText(written)),
      );
    }
    if (type == mediaControlType) {
      // What the engine answers a media control holds is the item it made of the file, which it
      // counts rather than spells: the field shows that answer, and asks for the file's path.
      return ApplyField(
        key: key,
        label: mediaFieldLabel,
        engineText: text ?? valueWords(control.value),
        busy: busy,
        finish: (String path) => writeMedia(path),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(cannotFillWords(control)),
          Text(valueWords(control.value)),
        ],
      ),
    );
  }
}
