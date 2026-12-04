// The pane of the part: what is written in the composition, and the templates that can be opened in
// the project and filled in, one under the other, in the pane's own scroll.

import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/leave_finishes.dart';
import '../common/project_session.dart';
import 'templates_section.dart';
import 'text_layers.dart';
import 'unfinished_fields.dart';

/// The pane this part puts in the workspace: the text layers of the composition that is active, and
/// the templates that can be opened.
class TextPane extends StatefulWidget {
  /// The pane of the project [session] holds open, standing as the pane of [part].
  const TextPane({super.key, required this.session, required this.part});

  /// The project whose text and templates this pane shows.
  final ProjectSession session;

  /// The part this is the pane of: the identity this pane's asking of the leaving stands under,
  /// so that a leave this pane keeps can be answered back as this pane's doing.
  final EditorPart part;

  @override
  State<TextPane> createState() => _TextPaneState();
}

// What has been opened and what is typed and not written yet is nowhere but in the pane: a switch of
// the workspace's layout places this pane rather than building it again, so what stands here stands
// on both sides of the switch; a host of lazy tabs is asked to keep the pane while it is not the
// one shown; and it scrolls as one, since a list drops what is scrolled out of its reach. What a
// field of it holds when the project is left the pane finishes for it — the field's own way of
// finishing, asked as the project is told of the leave, before the project is asked what it owes.
class _TextPaneState extends State<TextPane>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  /// The fields of the pane that can hold a draft of the person's, gathered for the finishing the
  /// pane does for them when the project is left: the shared asking, asked here a floor under the
  /// session's asking of the parts.
  final LeaveFinishes _unfinished = LeaveFinishes();

  /// Takes the pane's asking of the project off again, as the pane goes.
  late final VoidCallback _takesOff;

  @override
  void initState() {
    super.initState();
    // The pane's asking of its fields stands under the part's identity, so that the leave that
    // this pane keeps is answered back as this pane's: the shell brings this pane to the front
    // of it, where what was typed and why it stands there can be seen and finished.
    _takesOff = widget.session.onLeaving(
      () async => (await _unfinished.finishAll()).how,
      part: widget.part,
    );
  }

  @override
  void dispose() {
    _takesOff();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return UnfinishedFieldsScope(
      fields: _unfinished,
      leaving: widget.session.leaveOnItsWay,
      child: SingleChildScrollView(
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
