// A field of the pane that writes to the project when the person finishes with it, and never while
// they are still typing: what they wrote is sent once, on the check or when the field is left, which
// the keyboard's done of a field of one line does, with the project's turn, and what the engine
// answers of it is what the field then shows.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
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
/// | finished while another edit has the project's turn | nothing is sent: the text stays the person's, with why told under the field |
///
/// Finishing is the check or leaving the field, which the keyboard's done of a field of one line
/// does: what the field holds is sent once, by [finish], and the field is left, so that the keyboard
/// that held it says nothing more. A field of several lines ([multiline]) needs its line breaks, so
/// its keyboard's action is a new line, and it finishes by its check or by being left.
///
/// A write is an edit of the project, made with its turn ([edits]), which it holds until [finish]
/// has completed: the check is shown disabled while another edit has the turn, and a field left
/// meanwhile writes nothing and keeps what it holds. Typing is no edit, and the turn does not stop
/// it.
class ApplyField extends StatefulWidget {
  /// A field called [label], holding [engineText] until the person changes it, finished by
  /// [finish], and told of a read of [engineText] by [refused].
  const ApplyField({
    super.key,
    required this.label,
    required this.engineText,
    required this.finish,
    required this.refused,
    required this.edits,
    this.busy = false,
    this.multiline = false,
  });

  /// What the field is called.
  final String label;

  /// What the engine answers the value is now.
  final String engineText;

  /// Writes [text] to the project, and answers what the engine answers the value is then, or `null`
  /// where the write was taken and its text was not read: what was written stands until a read is
  /// told. Throws what the engine refuses the write with. It is made with the project's turn, which
  /// is kept until it completes, so it completes once the document has read what it changed.
  final Future<String?> Function(String text) finish;

  /// The refusal of the read that [engineText] is taken from, as the part holding the field now has
  /// it, and the signal that it changed: the part passes what it listens to of that read itself —
  /// a text row its layer's tree. One that lifts is a read that succeeded again, which the field is
  /// told of, where its text is an accepted write awaiting its read, even where the text it answers
  /// is the very one the field shows.
  final ValueListenable<CraftException?> refused;

  /// The turn to change the project, which a write takes.
  final EditTurn edits;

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

  /// Whether the field held the focus when its focus node last told of a change. The node tells of
  /// more than its focus, of its being switched off and on again too, and only the focus going is
  /// the field being left.
  bool _focused = false;

  /// The press now down outside the field, while one is: its pointer, and where it fell. The region
  /// is told of a press as it falls and again as it rises, whichever gesture it turns out to be:
  /// where one finger fell and where the same finger rose tell a tap completed elsewhere from the
  /// pane being scrolled. It is one finger's: one that comes down while another is down is no tap
  /// of the field's to weigh, so a second finger set down where the first ended a drag is never
  /// taken for where the first fell.
  ({int pointer, Offset at})? _pressedOutside;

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
    _forgetThePress();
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
    final bool left = _focused && !_focus.hasFocus;
    _focused = _focus.hasFocus;
    if (!left) return;
    // A press still held when the field lost its focus was weighed against a field that is gone:
    // the finger fell while this focus was the field's, and whatever is typed after the focus
    // went and came back is not what that finger meant to leave behind. Only a press that fell
    // while the field holds the focus again may say the field was left.
    _forgetThePress();
    unawaited(_finish());
  }

  void _fellOutside(PointerDownEvent fell) {
    if (_pressedOutside != null) return;
    _pressedOutside = (pointer: fell.pointer, at: fell.position);
    // The region tells one rise for each fall the field was focused for, whichever finger's, and
    // nothing of a touch the system takes away: so the press is forgotten as its own pointer ends,
    // however it ends, which the pointer's route is told of after the region.
    GestureBinding.instance.pointerRouter.addRoute(fell.pointer, _pressEnded);
  }

  void _roseOutside(PointerUpEvent rose) {
    // A press that fell elsewhere and rose where it fell is a tap completed elsewhere: the field is
    // left, and what it held is finished. One that travelled is the pane being scrolled, and a
    // scroll is no leaving: the field keeps its draft and focus, and owes the engine nothing.
    if (_pressedOutside case (:final int pointer, :final Offset at)
        when pointer == rose.pointer &&
            (rose.position - at).distance <= kTouchSlop) {
      _focus.unfocus();
    }
  }

  void _pressEnded(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _forgetThePress();
    }
  }

  void _forgetThePress() {
    if (_pressedOutside case (:final int pointer, at: _)) {
      _pressedOutside = null;
      GestureBinding.instance.pointerRouter.removeRoute(pointer, _pressEnded);
    }
  }

  /// Sends what the field holds, once, and only while it is the person's. Whatever else says the
  /// edit is finished in the same moment finds it sent already or nothing to send, and asks the
  /// engine for nothing.
  ///
  /// It is sent with the project's turn: while another edit has it nothing is sent, and what the
  /// field holds stays the person's, with why, to be finished again.
  Future<void> _finish() async {
    if (_sending || !_person) return;
    final String written = _field.text;
    if (!await widget.edits.run(() => _write(written)) && mounted) {
      setState(() => _refusal = anotherEdit);
    }
  }

  /// Writes [written], and shows what the engine answers of it.
  ///
  /// Saying the edit is finished also leaves the field: what it held has been said, and a keyboard
  /// still holding it can answer some text of its own back over what the engine is being told.
  Future<void> _write(String written) async {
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
            onTapOutside: _fellOutside,
            onTapUpOutside: _roseOutside,
            decoration: InputDecoration(
              labelText: widget.label,
              // What was typed says itself that it is waiting to be written to the project, and
              // whether it can be now.
              suffixIcon: _person && !_sending
                  ? ValueListenableBuilder<bool>(
                      valueListenable: widget.edits,
                      builder: (_, bool isFree, _) => IconButton(
                        icon: const Icon(Icons.check),
                        tooltip: 'Write it',
                        onPressed: busy || !isFree
                            ? null
                            : () => unawaited(_finish()),
                      ),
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
