// The pane of the part: what is written in the composition, and the templates that can be opened in
// the project and filled in, one under the other, in the pane's own scroll.

import 'package:material_ui/material_ui.dart';

import '../common/project_session.dart';
import 'templates_section.dart';
import 'text_layers.dart';

/// The pane this part puts in the workspace: the text layers of the composition that is active, and
/// the templates that can be opened.
class TextPane extends StatelessWidget {
  /// The pane of the project [session] holds open.
  const TextPane({super.key, required this.session});

  /// The project whose text and templates this pane shows.
  final ProjectSession session;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(8),
    children: <Widget>[
      const SectionTitle('Text'),
      TextLayers(session: session),
      const SectionTitle('Templates'),
      TemplatesSection(session: session),
      const SizedBox(height: 8),
    ],
  );
}

/// The title of one section of the pane.
class SectionTitle extends StatelessWidget {
  /// The title [title].
  const SectionTitle(this.title, {super.key});

  /// What the section is called.
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );
}
