// A field of the pane that writes to the project when the person finishes with it, and never while
// they are still typing: what they wrote is sent once, on the keyboard's done, on the check, or when
// the field loses the focus, and what the engine answers back is what the field then shows.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'failure_words.dart';

/// A field whose text belongs to the project and is written to it once per finished edit.
///
/// [engineText] is what the engine answers now. While the field holds something of the person's that
/// has not been written it keeps it, whatever else is read meanwhile; when they say it is finished, or
/// when it loses the focus, what it holds is sent by [finish] and the field leaves the focus, so that
/// the keyboard that held it says nothing more. The field is left with what was written until the
/// engine answers otherwise, which it is shown as soon as nothing of theirs is waiting. A text the
/// engine will not take is answered in its own words under the field, and the field is put back to
/// what the engine holds, since nothing was changed.
class ApplyField extends StatefulWidget {
  /// A field called [label], holding [engineText] until the person changes it, finished by
  /// [finish], which is given what was written and throws what the engine refused it with.
  const ApplyField({
    super.key,
    required this.label,
    required this.engineText,
    required this.finish,
    this.busy = false,
    this.multiline = false,
  });

  /// What the field is called.
  final String label;

  /// What the engine answers the value is now.
  final String engineText;

  /// Writes [text] to the project. It is the engine's own call, and throws what the engine refuses
  /// it with.
  final Future<void> Function(String text) finish;

  /// Whether a write is already under way, which keeps the field from starting a second one.
  final bool busy;

  /// Whether the text may take more than one line.
  final bool multiline;

  @override
  State<ApplyField> createState() => _ApplyFieldState();
}

class _ApplyFieldState extends State<ApplyField> {
  final TextEditingController _field = TextEditingController();
  final FocusNode _focus = FocusNode();
  String? _refusal;
  String? _sent;
  String _shown = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _show(widget.engineText);
    _focus.addListener(_leftTheField);
  }

  @override
  void didUpdateWidget(ApplyField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.engineText == oldWidget.engineText) return;
    // What the engine answers is what the field shows, as soon as nothing the person typed is still
    // waiting to be written: typing that was never sent is never written over by a read that came in
    // beside it, whether or not the field still has the focus.
    final bool typedAndNotWritten = _waitingToBeWritten;
    _sent = null;
    if (!typedAndNotWritten) _show(widget.engineText);
  }

  @override
  void dispose() {
    _focus.removeListener(_leftTheField);
    _focus.dispose();
    _field.dispose();
    super.dispose();
  }

  void _show(String text) {
    _shown = text;
    _field.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _leftTheField() {
    if (!_focus.hasFocus) unawaited(_finish());
  }

  /// Whether the field holds something the person put in it that the project has not been given:
  /// neither what the field was last shown with nor what was sent is what it holds now.
  bool get _waitingToBeWritten => _field.text != _shown && _field.text != _sent;

  /// Sends what the field holds, once. Whatever else says the edit is finished in the same moment
  /// finds it already sent and asks the engine for nothing.
  ///
  /// Saying the edit is finished also leaves the field: what it held has been said, and a keyboard
  /// still holding it can answer some text of its own back over what the engine is being told.
  Future<void> _finish() async {
    if (_busy || !_waitingToBeWritten) return;
    final String written = _field.text;
    setState(() {
      _busy = true;
      _refusal = null;
      _sent = written;
    });
    _focus.unfocus();
    try {
      await widget.finish(written);
      if (!mounted) return;
      // The engine has it, and the round it answered will show what it says the value is.
      _show(written);
    } on Object catch (failure) {
      if (!mounted) return;
      // Nothing was changed, so the field goes back to what the engine holds, and says why in the
      // engine's words.
      _sent = null;
      _show(widget.engineText);
      setState(() => _refusal = wordsOf(failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool busy = _busy || widget.busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _field,
          builder: (_, TextEditingValue value, _) => TextField(
            controller: _field,
            focusNode: _focus,
            enabled: !busy,
            maxLines: widget.multiline ? null : 1,
            decoration: InputDecoration(
              labelText: widget.label,
              // What was written says itself that it is waiting to be written to the project.
              suffixIcon: value.text != _shown && value.text != _sent
                  ? IconButton(
                      icon: const Icon(Icons.check),
                      tooltip: 'Write it',
                      onPressed: busy ? null : () => unawaited(_finish()),
                    )
                  : null,
            ),
            onSubmitted: (_) => unawaited(_finish()),
          ),
        ),
        if (_refusal case final String words)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              words,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}
