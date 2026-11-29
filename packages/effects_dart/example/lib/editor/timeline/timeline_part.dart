import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/pane_placeholder.dart';
import '../common/project_session.dart';

/// The Timeline part: a place the layout holds until the part is built.
const EditorPart timelinePart = EditorPart(
  title: 'Timeline',
  pane: EditorPane(
    region: PaneRegion.timeline,
    icon: Icons.view_timeline,
    builder: _build,
  ),
);

Widget _build(BuildContext context, ProjectSession session) =>
    const PanePlaceholder(
      title: 'Timeline',
      coming: 'The layers of the composition over time',
    );
