// A field of the pane that writes to the project when the person finishes with it, and never while
// they are still typing: what they wrote is sent once, on the check or when the field is left, which
// the keyboard's done of a field of one line does, and what the engine answers of it is what the
// field then shows.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../common/failure_words.dart';
import 'slice_view.dart';

/// A field whose text belongs to the project and is written to it once per finished edit.
///
/// The field keeps one base — the text last heard from the engine, or last taken by a write — and
/// whether the read that would stand a taken write up is still owed, and one verdict the person's
/// hands alone set: whether the text in the field is theirs. Every event does one thing to those:
///
/// | Event | What it does |
/// |---|---|
/// | a keystroke that changes the text | the text is the person's while it differs from the base, and nobody's once typed back to it; a read still owed stays owed |
/// | a cursor moved, a composition underlined | nothing: neither carries a text of its own |
/// | a read told — a changed [engineText], or [refused] lifting though the text be unchanged | the base becomes what it answers, owed no more, and is shown — unless the person holds a draft, which no read writes over, not one answering its very text: the read of a text the engine has never been told answers nobody |
/// | [finish] answered | the base becomes the answer, owed no more, and is shown |
/// | [finish] answered with nothing, the write taken but its text not heard | the base becomes what was written, owed a read; the field keeps what was written meanwhile |
/// | [finish] thrown | nothing of the write stands: the base is what the engine held, shown, with the refusal told under the field |
///
/// Finishing is the check or leaving the field, which the keyboard's done of a field of one line
/// does: what the field holds is sent once, by [finish], and the field is left, so that the keyboard
/// that held it says nothing more. A field of several lines ([multiline]) needs its line breaks, so
/// its keyboard's action is a new line, and it finishes by its check or by being left.
class ApplyField extends StatefulWidget {
  /// A field called [label], holding [engineText] until the person changes it, finished by
  /// [finish], and told of a read of [engineText] by [refused].
  const ApplyField({
    super.key,
    required this.label,
    required this.engineText,
    required this.finish,
    required this.refused,
    this.busy = false,
    this.multiline = false,
  });

  /// What the field is called.
  final String label;

  /// What the engine answers the value is now.
  final String engineText;

  /// Writes [text] to the project, and answers what the engine answers the value is then, or `null`
  /// where the write was taken and its text was not read: what was written stands until a read is
  /// told. Throws what the engine refuses the write with.
  final Future<String?> Function(String text) finish;

  /// The refusal of the read that [engineText] is taken from, as the part holding the field now has
  /// it, and the signal that it changed: the part passes what it listens to of that read itself —
  /// a text row its layer's tree. One that lifts is a read that succeeded again, which the field is
  /// told of, where its text is an accepted write awaiting its read, even where the text it answers
  /// is the very one the field shows.
  final ValueListenable<CraftException?> refused;

  /// Whether the pane is making a call, for which the field takes no typing.
  final bool busy;

  /// Whether the text may take more than one line, which makes the keyboard's action a new line
  /// rather than a done.
  final bool multiline;

  @override
  State<ApplyField> createState() => _ApplyFieldState();
}

class _ApplyFieldState extends State<ApplyField> {
  final TextEditingController _field = TextEditingController();
  final FocusNode _focus = FocusNode();
  String? _refusal;

  /// What the text is weighed against: what the engine was last heard to hold, or last took, and
  /// whether the read that would stand a taken write up is still owed. See the table in the class doc.
  late ({String text, bool owed}) _base;

  /// Whether the text in the field is the person's. Only a keystroke that changes the text sets it
  /// and lifts it — a cursor moved and a composition underlined own no text to be the person's — and
  /// no read lifts it: a read answering a draft the engine has never been told answers nobody.
  bool _person = false;

  /// What the field held when it was last weighed: what it holds now against this tells a text the
  /// person changed from a cursor or a composition moving without one.
  late String _lastText;

  /// Whether the read of the engine's text was refusing when last heard. Its lifting is a read
  /// told again, which the field is told of even where the text it answers is unchanged.
  late bool _refusing;

  /// Whether a finished edit is on its way.
  bool _sending = false;

  /// Where the press now down outside the field fell, while such a press is held; `null` when none
  /// is. The region is told of a press as it falls and again as it rises, whichever gesture it
  /// turns out to be: where it fell and where it rose together tell a tap completed elsewhere from
  /// the pane being scrolled.
  Offset? _pressedOutsideAt;

  @override
  void initState() {
    super.initState();
    _refusing = widget.refused.value != null;
    _base = (text: widget.engineText, owed: false);
    _lastText = widget.engineText;
    _field.value = TextEditingValue(
      text: widget.engineText,
      selection: TextSelection.collapsed(offset: widget.engineText.length),
    );
    _field.addListener(_typed);
    _focus.addListener(_leftTheField);
  }

  @override
  void didUpdateWidget(ApplyField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool told = _refusing && widget.refused.value == null;
    _refusing = widget.refused.value != null;
    final bool heard = widget.engineText != oldWidget.engineText;
    if (!heard && !told) return;
    // Either is a read told: the answer itself when it differs, and the lifting of the refusal
    // when it does not — a read succeeded again either way, and owes nothing more of a write.
    _base = (text: widget.engineText, owed: false);
    // A person's draft gives way to no read, not one answering its very text; it is weighed
    // against what the engine holds now all the same, so typing back to it is typing back to the
    // base. Where the field shows something else, the read is what it answers.
    if (!_person && _field.text != widget.engineText) _show(widget.engineText);
  }

  @override
  void dispose() {
    _focus.removeListener(_leftTheField);
    _field.removeListener(_typed);
    _focus.dispose();
    _field.dispose();
    super.dispose();
  }

  /// Puts [text] in the field as the engine's own: it is the base now, heard and stood, and no
  /// draft is left over it.
  void _show(String text) {
    _base = (text: text, owed: false);
    _person = false;
    // Weighed before the field is told, so the listener this change wakes counts it no typing.
    _lastText = text;
    _field.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// Only a change of the text is typing. What the person types is theirs while it differs from the
  /// base — what the engine last was heard or took, not what the field happened to show before the
  /// last write was read: the text of a taken write typed back is still the engine's until it is
  /// heard otherwise — and what is typed back to the base is nothing owed, a read owed or not.
  void _typed() {
    final String text = _field.text;
    if (text == _lastText) return;
    _lastText = text;
    final bool person = text != _base.text;
    if (person != _person) setState(() => _person = person);
  }

  void _leftTheField() {
    if (!_focus.hasFocus) unawaited(_finish());
  }

  /// Sends what the field holds, once, and only while it is the person's. Whatever else says the
  /// edit is finished in the same moment finds it sent already or nothing to send, and asks the
  /// engine for nothing.
  ///
  /// Saying the edit is finished also leaves the field: what it held has been said, and a keyboard
  /// still holding it can answer some text of its own back over what the engine is being told.
  Future<void> _finish() async {
    if (_sending || !_person) return;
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
      if (answer case final String told) {
        _show(told);
      } else {
        // Where nothing was read, what was written stands until a read is told: it is the base,
        // owed one, and nobody's to write meanwhile.
        _base = (text: written, owed: true);
        _person = false;
      }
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
            textInputAction: widget.multiline
                ? TextInputAction.newline
                : TextInputAction.done,
            onTapOutside: (PointerDownEvent fell) =>
                _pressedOutsideAt = fell.position,
            onTapUpOutside: (PointerUpEvent rose) {
              final Offset? fell = _pressedOutsideAt;
              _pressedOutsideAt = null;
              // A press that fell elsewhere and rose where it fell is a tap completed elsewhere:
              // the field is left, and what it held is finished. One that travelled is the pane
              // being scrolled, and a scroll is no leaving: the field keeps its draft and focus,
              // and owes the engine nothing.
              if (fell != null &&
                  (rose.position - fell).distance <= kTouchSlop) {
                _focus.unfocus();
              }
            },
            decoration: InputDecoration(
              labelText: widget.label,
              // What was typed says itself that it is waiting to be written to the project.
              suffixIcon: _person && !_sending
                  ? IconButton(
                      icon: const Icon(Icons.check),
                      tooltip: 'Write it',
                      onPressed: busy ? null : () => unawaited(_finish()),
                    )
                  : null,
            ),
          ),
        ),
        RefusalSlot(words: _refusal),
      ],
    );
  }
}
