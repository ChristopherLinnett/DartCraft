import 'package:material_ui/material_ui.dart';

/// Asks for a text in a sheet, which stands over the keyboard as a pane does not, and answers what
/// was given, or `null` when nothing was: the sheet was dismissed, or the text left as it was.
///
/// The sheet is called [title] and begins with [text], all of it selected, so that what is typed
/// takes its place. With [lines] the text may hold several.
Future<String?> askForText(
  BuildContext context, {
  required String title,
  required String text,
  TextInputType? keyboardType,
  bool lines = false,
}) async {
  final String? given = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _TypeSheet(
      title: title,
      text: text,
      keyboardType: keyboardType,
      lines: lines,
    ),
  );
  return given == text ? null : given;
}

class _TypeSheet extends StatefulWidget {
  const _TypeSheet({
    required this.title,
    required this.text,
    required this.keyboardType,
    required this.lines,
  });

  final String title;
  final String text;
  final TextInputType? keyboardType;
  final bool lines;

  @override
  State<_TypeSheet> createState() => _TypeSheetState();
}

class _TypeSheetState extends State<_TypeSheet> {
  late final TextEditingController _field = TextEditingController(
    text: widget.text,
  )..selection = TextSelection(baseOffset: 0, extentOffset: widget.text.length);

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _give() => Navigator.of(context).pop(_field.text);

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
                decoration: InputDecoration(labelText: widget.title),
                onSubmitted: widget.lines ? null : (_) => _give(),
              ),
            ),
            TextButton(onPressed: _give, child: const Text('Set')),
          ],
        ),
      ),
    ),
  );
}
