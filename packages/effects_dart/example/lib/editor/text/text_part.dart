import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/pane_placeholder.dart';
import '../common/project_session.dart';

/// The Text part: a place the layout holds until the part is built.
const EditorPart textPart = EditorPart(
  title: 'Text',
  pane: EditorPane(
    region: PaneRegion.library,
    icon: Icons.title,
    builder: _build,
  ),
);

Widget _build(BuildContext context, ProjectSession session) =>
    const PanePlaceholder(
      title: 'Text',
      coming: 'Text layers, and templates to open and fill in',
    );
