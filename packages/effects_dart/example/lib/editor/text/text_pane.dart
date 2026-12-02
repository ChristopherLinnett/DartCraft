// The pane of the part: what is written in the composition, and the templates that can be opened in
// the project and filled in, one under the other, in the pane's own scroll.

import 'package:material_ui/material_ui.dart';

import '../common/project_session.dart';
import 'templates_section.dart';
import 'text_layers.dart';

/// The pane this part puts in the workspace: the text layers of the composition that is active, and
/// the templates that can be opened.
class TextPane extends StatefulWidget {
  /// The pane of the project [session] holds open.
  const TextPane({super.key, required this.session});

  /// The project whose text and templates this pane shows.
  final ProjectSession session;

  @override
  State<TextPane> createState() => _TextPaneState();
}

// What has been opened and what is typed and not written yet is nowhere but in the pane: it is kept
// while another tab of its region is looked at, and it scrolls as one, since a list drops what is
// scrolled out of its reach.
class _TextPaneState extends State<TextPane>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return SingleChildScrollView(
      // Nothing of one document's is another's: what was opened and typed in it, and whatever is
      // still awaited of it, goes with it.
      key: ObjectKey(widget.session.document),
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const SectionTitle('Text'),
          TextLayers(session: widget.session),
          const SectionTitle('Templates'),
          TemplatesSection(session: widget.session),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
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
