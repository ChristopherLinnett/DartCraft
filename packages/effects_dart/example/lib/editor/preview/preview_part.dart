import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/pane_placeholder.dart';
import '../common/project_session.dart';

/// The Preview part: a place the layout holds until the part is built.
const EditorPart previewPart = EditorPart(
  title: 'Preview',
  pane: EditorPane(
    region: PaneRegion.stage,
    icon: Icons.preview,
    builder: _build,
  ),
);

Widget _build(BuildContext context, ProjectSession session, EditorPart part) =>
    const PanePlaceholder(
      title: 'Preview',
      coming: 'The picture of the composition at the playhead',
    );
