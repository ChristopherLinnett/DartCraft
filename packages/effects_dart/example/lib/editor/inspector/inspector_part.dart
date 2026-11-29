import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/pane_placeholder.dart';
import '../common/project_session.dart';

/// The Inspector part: a place the layout holds until the part is built.
const EditorPart inspectorPart = EditorPart(
  title: 'Inspector',
  pane: EditorPane(
    region: PaneRegion.details,
    icon: Icons.tune,
    builder: _build,
  ),
);

Widget _build(BuildContext context, ProjectSession session) =>
    const PanePlaceholder(
      title: 'Inspector',
      coming: 'The values of what is selected',
    );
