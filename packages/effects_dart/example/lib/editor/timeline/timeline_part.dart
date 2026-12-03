import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/project_session.dart';
import 'timeline_pane.dart';

/// The Timeline part: the layers of the active composition as rows over time, which move, trim,
/// split and reorder by touch.
const EditorPart timelinePart = EditorPart(
  title: 'Timeline',
  pane: EditorPane(
    region: PaneRegion.timeline,
    icon: Icons.view_timeline,
    builder: _build,
  ),
);

Widget _build(BuildContext context, ProjectSession session, EditorPart part) =>
    TimelinePane(document: session.document, edits: session.edits);
