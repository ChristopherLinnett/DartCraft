// A field of the pane that writes to the project when the person finishes with it, and never while
// they are still typing: what they wrote is sent once, on the keyboard's done, on the check, or when
// the field is left, and what the engine answers of it is what the field then shows.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../common/failure_words.dart';
import 'slice_view.dart';

/// A field whose text belongs to the project and is written to it once per finished edit.
///
/// It shows [engineText] while it holds nothing of the person's. What they type stays, whatever is
/// read meanwhile, until they say it is finished or leave the field, by a tap anywhere else among
/// others: it is sent then, by [finish], and the field is left, so that the keyboard that held it
/// says nothing more. What [finish] answers is what the field shows from there, and what it throws
/// is told under the field, which is put back to [engineText], since nothing was changed.
class ApplyField extends StatefulWidget {
  /// A field called [label], holding [engineText] until the person changes it, finished by
  /// [finish].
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

  /// Writes [text] to the project, and answers what the engine answers the value is then, or `null`
  /// where it was not read: what was written stands until it is. Throws what the engine refuses the
  /// write with.
  final Future<String?> Function(String text) finish;

  /// Whether the pane is making a call, for which the field takes no typing.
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

  /// What the engine was last heard to hold. What the field holds beside it is the person's.
  late String _held;

  /// Whether a finished edit is on its way.
  bool _sending = false;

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
    if (_isWaiting) {
      // What was typed is written over by no read. It is weighed against what the engine holds now:
      // typed back to what the engine held before, it is the person's still.
      _held = widget.engineText;
    } else {
      _show(widget.engineText);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_leftTheField);
    _focus.dispose();
    _field.dispose();
    super.dispose();
  }

  void _show(String text) {
    _held = text;
    _field.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _leftTheField() {
    if (!_focus.hasFocus) unawaited(_finish());
  }

  /// Whether the field holds something of the person's, on its way to the project or not yet.
  bool get _isWaiting => _field.text != _held;

  /// Sends what the field holds, once. Whatever else says the edit is finished in the same moment
  /// finds it already sent and asks the engine for nothing.
  ///
  /// Saying the edit is finished also leaves the field: what it held has been said, and a keyboard
  /// still holding it can answer some text of its own back over what the engine is being told.
  Future<void> _finish() async {
    if (_sending || !_isWaiting) return;
    final String written = _field.text;
    setState(() {
      _sending = true;
      _refusal = null;
    });
    _focus.unfocus();
    String? refusal;
    try {
      final String? answer = await widget.finish(written);
      if (!mounted) return;
      _show(answer ?? written);
    } on Object catch (failure) {
      if (!mounted) return;
      _show(widget.engineText);
      refusal = wordsOf(failure);
    }
    setState(() {
      _sending = false;
      _refusal = refusal;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool busy = _sending || widget.busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _field,
          builder: (_, _, _) => TextField(
            controller: _field,
            focusNode: _focus,
            enabled: !busy,
            maxLines: widget.multiline ? null : 1,
            onTapOutside: (_) => _focus.unfocus(),
            decoration: InputDecoration(
              labelText: widget.label,
              // What was written says itself that it is waiting to be written to the project.
              suffixIcon: _isWaiting && !_sending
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
        RefusalSlot(words: _refusal),
      ],
    );
  }
}
