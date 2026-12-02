// The templates that can be opened: the ones the app carries, which it can name by itself, and the
// path a person writes for one the app does not know. What is opened is kept here as the pane's own
// list of what it has opened in this project, each with a slot of its own, where its card stands
// while the open is offered, and a line that says why it is not from then on.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../common/failure_words.dart';
import '../common/last_name.dart';
import '../common/project_session.dart';
import 'opened_template.dart';
import 'slice_view.dart';
import 'template_card.dart';
import 'template_offers.dart';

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
    for (final OpenedTemplate opened in _opened) {
      opened.dispose();
    }
    _path.dispose();
    super.dispose();
  }

  /// Opens the template called [name], whose path [path] answers, and shows its card.
  Future<void> _open(String name, Future<String> Function() path) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _answer = null;
    });
    String? answer;
    try {
      final OpenedTemplate opened = await OpenedTemplate.open(
        widget.session.document,
        name: name,
        path: await path(),
      );
      if (!mounted) return opened.dispose();
      _opened.add(opened);
    } on Object catch (failure) {
      answer = wordsOf(failure);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _answer = answer;
    });
  }

  /// Opens the template whose path the field holds, as it stands, wherever it lies: spaces are
  /// characters of a name like any others, and whether the path stands is the engine's to answer.
  /// Only the question of whether anything was written at all ignores the spaces.
  void _openWhatWasWritten() {
    final String path = _path.text;
    if (path.trim().isEmpty) return;
    unawaited(_open(lastNameOf(path), () async => path));
  }

  void _forget(OpenedTemplate opened) {
    // The card is up until the next frame, and takes a second tap till then.
    if (!_opened.remove(opened)) return;
    setState(opened.dispose);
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
                    _open(offer.name, () => offer.putIn(widget.session.folder)),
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
              onSubmitted: (_) => _openWhatWasWritten(),
            ),
          ),
          TextButton(
            onPressed: _busy ? null : _openWhatWasWritten,
            child: const Text('Open by path'),
          ),
        ],
      ),
      RefusalSlot(words: _answer),
      for (final OpenedTemplate opened in _opened)
        ListenableBuilder(
          key: ObjectKey(opened),
          listenable: opened,
          builder: (_, _) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: switch (opened.whyGone) {
              null => TemplateInstanceCard(
                opened: opened,
                session: widget.session,
                onForgotten: () => _forget(opened),
              ),
              final String words => Text(words),
            },
          ),
        ),
    ],
  );
}
