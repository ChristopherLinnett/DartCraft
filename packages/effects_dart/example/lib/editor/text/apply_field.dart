// A field of the pane that writes to the project when the person finishes with it, and never while
// they are still typing: what they wrote is sent once, on the check or when the field is left, which
// the keyboard's done of a field of one line does, and a tap elsewhere, with the project's turn, and
// what the engine answers of it is what the field then shows.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
import '../common/failure_words.dart';
import '../common/leave_finishes.dart';
import 'outside_tap.dart';
import 'slice_view.dart';
import 'unfinished_fields.dart';

/// What is told under a field that takes a file while a path stands written in it that a leaving
/// will not write: a file is what the person's own finish of the field imports, never what a
/// leaving copies behind it, and these words ask which way the person means to take the path.
const String unwrittenFileWords =
    'The file is yours to write, not the leave\'s: press Write it to import the '
    'file and fill the control, or type the path back to let it go.';

/// A field whose text belongs to the project and is written to it once per finished edit.
///
/// The field keeps one base — the text last heard from the engine, or last taken by a write — and
/// one verdict the person's hands alone set: whether the text in the field is theirs. Every event
/// does one thing to those:
///
/// | Event | What it does |
/// |---|---|
/// | a keystroke that changes the text | the text is the person's while it differs from the base, and nobody's once typed back to it |
/// | a cursor moved, a composition underlined | nothing: neither carries a text of its own |
/// | a read told — a changed [engineText], or [refused] lifting though the text be unchanged | the base becomes what it answers, and is shown — unless the person holds a draft, which no read writes over, not one answering its very text: the read of a text the engine has never been told answers nobody |
/// | [finish] answered | the base becomes the answer, and is shown |
/// | [finish] answered with nothing, the write taken but its text not heard | the base becomes what was written, which the field shows already, until a read is told |
/// | [finish] thrown | nothing of the write stands, and the refusal is told under the field: the base stays what it was and is shown — asked by a leave, what was typed stands the person's draft under the refusal, so the next back asks the field again |
/// | finished while another edit has the project's turn | nothing is sent: the text stays the person's, with why told under the field |
/// | a key handed to the field while a leaving of the project is on its way | the field puts it back to what that leaving is weighing: what arrived after the weighing would stand dropped when the leaving went on, and standing dropped is nobody's verdict — the workspace's exclusion keeps no keyboard away from a field that already held one, so it is the field that refuses, from the leaving's first line |
/// | the project left while it holds a draft | the same finish, asked of it by the pane: whether the pane's fields all stand finished is what the leave is told; the asking runs once through, because from its first line the fields refuse what the keyboard hands them, as the row above says, so what that asking did not weigh is nothing the person could still be sending |
/// | the project left while a field that takes a file ([writesOnLeave] false) holds a draft | the asking writes nothing: the field answers unfinished, with [unwrittenFileWords] told under it, and the engine is asked for neither a copy nor an import — the leave that copies a file behind the person leaves it there whatever they next answer |
///
/// Finishing is the check or leaving the field, which the keyboard's done of a field of one line
/// does, and a tap elsewhere ([OutsideTap]): what the field holds is sent once, by [finish], and the
/// field is left, so that the keyboard that held it says nothing more. A field of several lines
/// ([multiline]) needs its line breaks, so its keyboard's action is a new line, and it finishes by
/// its check or by being left.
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
    this.writesOnLeave = true,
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

  /// Whether the leaving of the project finishes this field by writing what it holds, as it does
  /// every field but one that takes a file. What such a field holds is a file's path, and a file
  /// is only ever written by the person's own finish of the field: the copy into the project and
  /// the engine's import of it belong to no leaving, which has no way back from what the engine
  /// makes of a file. Asked by a leave while such a field holds a draft, the field answers
  /// unfinished and asks the engine for nothing, and [unwrittenFileWords] is told under it — the
  /// person writes it, or types it back and lets it go, as for any other draft.
  final bool writesOnLeave;

  @override
  State<ApplyField> createState() => _ApplyFieldState();
}

class _ApplyFieldState extends State<ApplyField> {
  final TextEditingController _field = TextEditingController();
  final FocusNode _focus = FocusNode();
  String? _refusal;

  /// What the text is weighed against: what the engine was last heard to hold, or last took. See
  /// the table in the class doc.
  late String _base;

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

  /// A tap elsewhere leaves the field.
  late final OutsideTap _outside = OutsideTap(_focus.unfocus);

  /// The pane gathering this field for the leaving of the project, while it stands in one, and
  /// the call that takes it off the gathering again. Beside them the saying of whether a
  /// leaving is on its way, which the field refuses typing by; a field under no gathering pane
  /// has none and refuses nothing, as it finishes on its own alone.
  LeaveFinishes? _pane;
  VoidCallback? _offThePane;
  ValueListenable<bool>? _leaveOnItsWay;

  /// The finish of this field that is on its way, if one is: a second ask waits for it and answers
  /// what it answers, asking the engine for nothing beside.
  Future<FinishAnswer>? _finishing;

  /// Whether the leaving of the project has asked this field and waits on it. A refusal that
  /// meets such a finish keeps what was typed even where it was the field's own leaving that
  /// first sent the writing — it is the leave that stands waiting on the answer now.
  bool _leaveAsked = false;

  /// Whether it was the layout's switch, and no person, that last ended this field's focus.
  /// The workspace stands a pane it does not show off the face of the screen, and a field of
  /// that pane which held a focus walks behind with it still holding one: the exclusion of the
  /// hidden pane refuses focus coming, none already standing there when the pane went behind.
  /// A keyboard left answering a field nobody sees could change its draft from no one's doing,
  /// and the next fair finish would send what no one typed. So the field lays its own focus
  /// down with the pane — a switch is no leaving, no finish, nothing written — and this says
  /// the laying down to the telling of the focus, so no finish counts it as anyone's leaving.
  bool _switchedAway = false;

  @override
  void initState() {
    super.initState();
    _refusing = widget.refused.value != null;
    _base = widget.engineText;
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
    // when it does not — a read succeeded again either way, and says what the engine holds.
    _base = widget.engineText;
    // A person's draft gives way to no read, not one answering its very text; it is weighed
    // against what the engine holds now all the same, so typing back to it is typing back to the
    // base. Where the field shows something else, the read is what it answers.
    if (!_person && _field.text != widget.engineText) _show(widget.engineText);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_focus.hasFocus && !TickerMode.valuesOf(context).enabled) {
      // The layout laid this field's pane off the face of the screen while the keyboard still
      // stood on the field — the stopped tickers say where a pane stands unseen. It lays its
      // focus down with the pane, before awoke dependencies or anything else of the new
      // standing: the keyboard goes down, nothing is written, and the draft stands for the
      // person's own finish when they show the pane again.
      _switchedAway = true;
      _focus.unfocus();
    }
    final LeaveFinishes? pane = UnfinishedFieldsScope.maybeOf(context);
    final ValueListenable<bool>? way = UnfinishedFieldsScope.leavingOf(context);
    if (identical(pane, _pane) && identical(way, _leaveOnItsWay)) return;
    _offThePane?.call();
    _pane = pane;
    _offThePane = pane?.add(_finishForLeave);
    _leaveOnItsWay = way;
  }

  @override
  void dispose() {
    _offThePane?.call();
    _outside.dispose();
    _focus.removeListener(_leftTheField);
    _field.removeListener(_typed);
    _focus.dispose();
    _field.dispose();
    super.dispose();
  }

  /// Puts [text] in the field as the engine's own: it is the base now, and no draft is left over it.
  void _show(String text) {
    _base = text;
    _putBack();
  }

  /// Puts the base in the field, and leaves no draft over it.
  void _putBack() {
    _person = false;
    // Weighed before the field is told, so the listener this change wakes counts it no typing.
    _lastText = _base;
    _field.value = TextEditingValue(
      text: _base,
      selection: TextSelection.collapsed(offset: _base.length),
    );
  }

  /// Only a change of the text is typing. What the person types is theirs while it differs from the
  /// base — what the engine last was heard or took, not what the field happened to show before the
  /// last write was read: the text of a taken write typed back is still the engine's until it is
  /// heard otherwise — and what is typed back to the base is nobody's to write.
  void _typed() {
    final String text = _field.text;
    if (text == _lastText) return;
    if (_leaveOnItsWay?.value ?? false) {
      // A leaving of the project has asked and is weighing what the fields held. What it
      // weighs is all the person had to say: a text that stood through the weighing would
      // be dropped when the leaving went on, and standing dropped is no verdict of anyone's.
      // So the key is refused at the field, which keeps what was weighed; the exclusion of
      // the workspace holds no keyboard away from a field that already held one, and holds
      // only from its build, while this refusal stands from the leaving's first line. The
      // telling of the field back to itself wakes this listener as no typing: what comes
      // back is the very text it weighs against.
      _field.value = TextEditingValue(
        text: _lastText,
        selection: TextSelection.collapsed(offset: _lastText.length),
      );
      return;
    }
    _lastText = text;
    final bool person = text != _base;
    if (person != _person) setState(() => _person = person);
  }

  void _leftTheField() {
    final bool left = _focused && !_focus.hasFocus;
    _focused = _focus.hasFocus;
    if (!left) {
      if (_focus.hasFocus) _switchedAway = false;
      return;
    }
    if (_switchedAway) {
      // The field laid its own focus down as the layout laid the pane aside: nobody left the
      // field, so nobody finishes in it. What it holds stays the person's draft, untouched.
      _switchedAway = false;
      return;
    }
    _outside.focusLost();
    unawaited(_finish());
  }

  /// The finish as the leaving of the project asks it: what the engine will not take stands the
  /// person's draft under the refusal it was refused with, so the next back asks the field again.
  Future<FinishAnswer> _finishForLeave() => _finish(byLeave: true);

  /// Sends what the field holds, once, and only while it is the person's. Whatever else says the
  /// edit is finished in the same moment finds it sent already or nothing to send, and asks the
  /// engine for nothing.
  ///
  /// It is sent with the project's turn: while another edit has it nothing is sent, and what the
  /// field holds stays the person's, with why, to be finished again.
  ///
  /// Answers how the field stands afterwards: `finished` where it held nothing to send, `written`
  /// where the write stood, and `unfinished` where the turn held it back or the engine refused it
  /// — each told under the field, for the person to finish again in the project they have not
  /// left. A refusal met by the leave's asking ([byLeave]) is answered with the draft kept, so
  /// the leave that was refused did not take the typing it came for.
  Future<FinishAnswer> _finish({bool byLeave = false}) {
    if (byLeave) _leaveAsked = true;
    if (_finishing case final Future<FinishAnswer> onTheWay) return onTheWay;
    final Future<FinishAnswer> finishing = _finishNow().whenComplete(() {
      _finishing = null;
      _leaveAsked = false;
    });
    _finishing = finishing;
    return finishing;
  }

  Future<FinishAnswer> _finishNow() async {
    if (_sending || !_person) {
      // A path typed back is nobody's to write, and the asking it stood under goes with it: the
      // field has let it go, so nothing stands to be written or told again.
      if (_refusal == unwrittenFileWords && mounted) {
        setState(() => _refusal = null);
      }
      return FinishAnswer.finished;
    }
    if (_leaveAsked && !widget.writesOnLeave) {
      // The file is the person's to write, not the leaving's to send off: neither the copy nor
      // the import is asked — the leave would leave them in the project whatever the person
      // answered the save with — and the field answers unfinished, the words under it asking
      // which way the person means to take the path.
      if (mounted) setState(() => _refusal = unwrittenFileWords);
      return FinishAnswer.unfinished;
    }
    final String written = _field.text;
    if (!await widget.edits.run(() => _write(written))) {
      if (mounted) setState(() => _refusal = anotherEdit);
      return FinishAnswer.unfinished;
    }
    // What the write left behind says whether it stood: a refusal told under the field, and the
    // person's text still over the base once the engine has taken nothing, are both a not yet.
    if (_refusal != null || _person) return FinishAnswer.unfinished;
    return FinishAnswer.written;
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
        // and nobody's to write meanwhile.
        _base = written;
        _person = false;
      }
    } on Object catch (failure) {
      if (!mounted) return;
      if (!_leaveAsked) {
        // Nothing of this write stands, and the engine holds what it held before it: the base,
        // which may be a write it took that no read has told since, or what a read told meanwhile.
        _putBack();
      }
      // Asked by the leave — the leave's own asking, or one already under way that the leave
      // now waits on — what was typed stands the person's all the same, under the refusal: a
      // refused leave keeps the draft it was refused rather than erase the typing it came for,
      // so the next back finds the field waiting and asks it again.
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
                _outside.fell(fell, MediaQuery.maybeGestureSettingsOf(context)),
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
