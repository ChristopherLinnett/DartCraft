// The templates that can be opened: the ones the app carries, which it can name by itself, and the
// path a person writes for one the app does not know. What is opened is kept here as the pane's own
// list of what it has opened in this project, and what the engine answers of each one is shown by
// its card.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/last_name.dart';
import '../common/project_session.dart';
import 'failure_words.dart';
import 'template_card.dart';
import 'template_fill.dart';
import 'template_offers.dart';

/// One template this pane has opened, and what it is called on the pane.
typedef OpenedTemplate = ({String name, TemplateInstance instance});

/// The templates that can be opened, the one way the shell has of taking a file by its path, and the
/// cards of the ones that have been opened.
class TemplatesSection extends StatefulWidget {
  /// The section of the templates of the project [session] holds open.
  const TemplatesSection({super.key, required this.session});

  /// The project the templates are opened in.
  final ProjectSession session;

  @override
  State<TemplatesSection> createState() => _TemplatesSectionState();
}

class _TemplatesSectionState extends State<TemplatesSection> {
  final TextEditingController _path = TextEditingController();
  final List<OpenedTemplate> _opened = <OpenedTemplate>[];
  String? _answer;
  bool _busy = false;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(TemplatesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // What was opened belongs to the project it was opened in. Another project, or the same one
    // opened again, is another document, and its pane has nothing open yet.
    if (widget.session.document != oldWidget.session.document) {
      _opened.clear();
      _answer = null;
      _path.clear();
    }
  }

  /// Opens the template at [path], called [name] on the pane, and shows its card.
  Future<void> _open(String name, Future<String> path) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _answer = null;
    });
    try {
      final TemplateInstance instance = await openTemplate(
        widget.session.document,
        await path,
      );
      if (!mounted) return;
      setState(() {
        _opened.add((name: name, instance: instance));
        _answer = null;
      });
    } on Object catch (failure) {
      if (!mounted) return;
      setState(() => _answer = wordsOf(failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Opens the template whose path the field holds, as it stands, wherever it lies.
  Future<void> _openWhatWasWritten() async {
    // The path goes to the engine exactly as it was written: spaces are characters of a
    // name like any others, and whether the path stands is the engine's to answer. Only
    // the question of whether anything was written at all ignores the spaces.
    final String path = _path.text;
    if (path.trim().isEmpty || _busy) return;
    await _open(lastNameOf(path), Future<String>.value(path));
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      for (final TemplateOffer offer in carriedTemplates())
        ListTile(
          enabled: !_busy,
          leading: const Icon(Icons.card_giftcard),
          title: Text(offer.name),
          subtitle: const Text('the card this app carries'),
          trailing: TextButton(
            onPressed: _busy
                ? null
                : () => unawaited(
                    _open(offer.name, offer.putIn(widget.session.folder)),
                  ),
            child: const Text('Open'),
          ),
        ),
      Row(
        children: <Widget>[
          Expanded(
            child: TextField(
              controller: _path,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Or the path of a template',
              ),
              onSubmitted: (_) => unawaited(_openWhatWasWritten()),
            ),
          ),
          TextButton(
            onPressed: _busy ? null : () => unawaited(_openWhatWasWritten()),
            child: const Text('Open by path'),
          ),
        ],
      ),
      if (_answer case final String words)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            words,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      for (final OpenedTemplate opened in _opened)
        TemplateInstanceCard(
          key: ObjectKey(opened.instance),
          instance: opened.instance,
          name: opened.name,
          onForgotten: () => setState(() => _opened.remove(opened)),
        ),
    ],
  );
}
