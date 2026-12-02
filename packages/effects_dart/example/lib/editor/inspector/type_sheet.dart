import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
import 'close_sheet.dart';
import '../common/when_free.dart';

/// What is said of a text whose place is not on the screen any more.
const String notShown = 'Not changed: what it was for is not shown any more.';

/// Asks for a text in a sheet, which stands over the keyboard as a pane does not, and hands it to
/// [give]. That makes the edit and answers `null`, or why it was not made: the sheet then stays, and
/// says so under what was typed. Nothing is handed on when the sheet is dismissed, nor when the text
/// is left as it was.
///
/// The sheet is called [title] and begins with [text], all of it selected, so that what is typed
/// takes its place. With [lines] the text may hold several.
Future<void> askForText(
  BuildContext context, {
  required String title,
  required String text,
  required EditTurn edits,
  required Future<String?> Function(String typed) give,
  TextInputType? keyboardType,
  bool lines = false,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (_) => _TypeSheet(
    title: title,
    text: text,
    edits: edits,
    // The sheet stands over the pane, which may let go of what the text is for meanwhile.
    give: (String typed) async => context.mounted ? give(typed) : notShown,
    keyboardType: keyboardType,
    lines: lines,
  ),
);

class _TypeSheet extends StatefulWidget {
  const _TypeSheet({
    required this.title,
    required this.text,
    required this.edits,
    required this.give,
    required this.keyboardType,
    required this.lines,
  });

  final String title;
  final String text;
  final EditTurn edits;
  final Future<String?> Function(String typed) give;
  final TextInputType? keyboardType;
  final bool lines;

  @override
  State<_TypeSheet> createState() => _TypeSheetState();
}

class _TypeSheetState extends State<_TypeSheet> {
  late final TextEditingController _field = TextEditingController(
    text: widget.text,
  )..selection = TextSelection(baseOffset: 0, extentOffset: widget.text.length);

  String? _notGiven;

  /// Whether the text has been handed on, so that it is not handed on twice: the keyboard gives it
  /// too, and a sheet that has closed is there until it has slid away.
  bool _given = false;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _give() async {
    if (_given) return;
    _given = true;
    final String typed = _field.text;
    final String? words = typed == widget.text
        ? null
        : await widget.give(typed);
    _given = words == null;
    if (!mounted) return;
    if (words == null) {
      closeSheet(context);
    } else {
      setState(() => _notGiven = words);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
        left: 16,
        right: 16,
        top: 8,
      ),
      child: SingleChildScrollView(
        child: Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _field,
                autofocus: true,
                keyboardType: widget.lines
                    ? TextInputType.multiline
                    : widget.keyboardType,
                textInputAction: widget.lines
                    ? TextInputAction.newline
                    : TextInputAction.done,
                minLines: 1,
                maxLines: widget.lines ? 5 : 1,
                decoration: InputDecoration(
                  labelText: widget.title,
                  errorText: _notGiven,
                  errorMaxLines: 3,
                ),
                onSubmitted: widget.lines ? null : (_) => unawaited(_give()),
              ),
            ),
            WhenFree(
              edits: widget.edits,
              builder: (BuildContext context, bool mayPress, Widget? _) =>
                  TextButton(
                    onPressed: mayPress ? () => unawaited(_give()) : null,
                    child: const Text('Set'),
                  ),
            ),
          ],
        ),
      ),
    ),
  );
}
