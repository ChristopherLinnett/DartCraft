// The templates that can be opened: the ones the app carries, which it can name by itself, and the
// path a person writes for one the app does not know. What is opened is kept here as the pane's own
// list of what it has opened in this project, each with a slot of its own, where its card stands
// while the open is offered, and a line that says why it is not from then on.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../common/last_name.dart';
import '../common/project_session.dart';
import 'opened_template.dart';
import 'slice_view.dart';
import 'template_card.dart';
import 'template_offers.dart';
import 'text_calls.dart';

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

  @override
  void dispose() {
    for (final OpenedTemplate opened in _opened) {
      opened.dispose();
    }
    _path.dispose();
    super.dispose();
  }

  /// Opens the template called [name], whose path [path] answers, with the project's turn, since the
  /// open adds compositions and makes one of them the active one, and shows its card.
  Future<void> _open(String name, Future<String> Function() path) async {
    setState(() => _answer = null);
    OpenedTemplate? opened;
    final String? answer = await editInTurn(widget.session, () async {
      opened = await OpenedTemplate.open(
        widget.session.document,
        name: name,
        path: await path(),
      );
    });
    if (!mounted) return opened?.dispose();
    setState(() {
      if (opened case final OpenedTemplate made) _opened.add(made);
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
      // An open is offered while the turn to change the project is free. Typing a path is no edit,
      // and the turn does not stop it.
      ValueListenableBuilder<bool>(
        valueListenable: widget.session.edits,
        builder: (_, bool isFree, Widget? pathField) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (final TemplateOffer offer in carriedTemplates())
              ListTile(
                enabled: isFree,
                leading: const Icon(Icons.card_giftcard),
                title: Text(offer.name),
                subtitle: const Text('the card this app carries'),
                trailing: TextButton(
                  onPressed: isFree
                      ? () => unawaited(
                          _open(
                            offer.name,
                            () => offer.putIn(widget.session.folder),
                          ),
                        )
                      : null,
                  child: const Text('Open'),
                ),
              ),
            Row(
              children: <Widget>[
                Expanded(child: pathField!),
                TextButton(
                  onPressed: isFree ? _openWhatWasWritten : null,
                  child: const Text('Open by path'),
                ),
              ],
            ),
          ],
        ),
        child: TextField(
          controller: _path,
          decoration: const InputDecoration(
            labelText: 'Or the path of a template',
          ),
          onSubmitted: (_) => _openWhatWasWritten(),
        ),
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
