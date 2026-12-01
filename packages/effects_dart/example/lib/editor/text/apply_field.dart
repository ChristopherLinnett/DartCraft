// A field of the pane that writes to the project when the person finishes with it, and never while
// they are still typing: what they wrote is sent once, on the keyboard's done, on the check, or when
// the field is left, and what the engine answers of it is what the field then shows.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../common/failure_words.dart';
import 'slice_view.dart';

/// Whose the text of an [ApplyField] is, which is one state and never a weighing of what the field
/// shows against what was last heard.
enum _Whose {
  /// What the engine answers, shown as it is told.
  engine,

  /// What the person typed, from the first keystroke that differs from what the engine holds until
  /// they finish it or type it back. No read writes over it, not one that answers its very text:
  /// the read of a text the engine has never been told answers nobody.
  person,

  /// A write the engine took, not heard read back yet. It shows what was written until the next
  /// read that is told, which it then shows though its text be the very one it shows already, and
  /// the text is the engine's again.
  written,
}

/// A field whose text belongs to the project and is written to it once per finished edit.
///
/// Whose the text is — [_Whose] — says what a read may do to it. What the engine answers is shown as
/// it is told. The first keystroke that differs from what the engine holds makes the text the
/// person's, and no read writes it over meanwhile: not a read that answers something else, and not
/// one that answers the very text typed, which tells nothing the engine has ever been told. It is
/// theirs until they finish it, or type it back to what the engine holds, which is nobody's to
/// write.
///
/// Finishing is the keyboard's done, the check, or leaving the field: what the field holds is sent
/// once, by [finish], and the field is left, so that the keyboard that held it says nothing more.
/// What [finish] answers is what the field shows from there, and the text is the engine's again.
/// What [finish] answers with nothing, because the engine took the write and the read after it
/// failed, leaves the field showing what was written, awaiting the read that was not heard: the
/// next one told — a changed [engineText], or [refused] lifting though the text be unchanged — is
/// shown as it answers, and the text is the engine's again. What [finish] throws is told under the
/// field, which is put back to [engineText], since nothing was changed.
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

  /// Whether the text may take more than one line.
  final bool multiline;

  @override
  State<ApplyField> createState() => _ApplyFieldState();
}

class _ApplyFieldState extends State<ApplyField> {
  final TextEditingController _field = TextEditingController();
  final FocusNode _focus = FocusNode();
  String? _refusal;

  /// Whose the field's text is. See [_Whose].
  _Whose _whose = _Whose.engine;

  /// What the engine was last heard to hold. What the person types is weighed against it, and what
  /// a read answers is shown beside it.
  late String _held;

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
    _held = widget.engineText;
    _field.value = TextEditingValue(
      text: _held,
      selection: TextSelection.collapsed(offset: _held.length),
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
    switch (_whose) {
      case _Whose.engine:
        if (heard) _show(widget.engineText);
      case _Whose.person:
        // What was typed is written over by no read. It is weighed against what the engine holds
        // now: typed back to what the engine holds now, it is the person's no longer.
        if (heard) _held = widget.engineText;
      case _Whose.written:
        // The write is told what was read: the answer itself when it differs, and the lifting of
        // the refusal when it does not — a read succeeded again either way, and the text the field
        // shows gives way to it and is the engine's again.
        if (heard || told) _show(widget.engineText);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_leftTheField);
    _field.removeListener(_typed);
    _focus.dispose();
    _field.dispose();
    super.dispose();
  }

  void _show(String text) {
    _held = text;
    _whose = _Whose.engine;
    _field.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// What is typed is the person's, until it is typed back to what the engine holds: then nothing
  /// of it is left to write, and what the engine answers next is the engine's to show.
  void _typed() {
    final _Whose whose = _field.text == _held ? _Whose.engine : _Whose.person;
    if (whose != _whose) setState(() => _whose = whose);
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
    if (_sending || _whose != _Whose.person) return;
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
        // Where nothing was read, what was written stands until a read is told: [_Whose.written].
        _whose = _Whose.written;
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
              suffixIcon: _whose == _Whose.person && !_sending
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
