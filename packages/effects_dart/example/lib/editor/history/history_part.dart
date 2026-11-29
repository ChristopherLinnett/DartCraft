import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/pane_placeholder.dart';
import '../common/project_session.dart';

/// The History part: a place the layout holds until the part is built.
const EditorPart historyPart = EditorPart(
  title: 'History',
  pane: EditorPane(
    region: PaneRegion.details,
    icon: Icons.history,
    builder: _build,
  ),
);

Widget _build(BuildContext context, ProjectSession session) =>
    const PanePlaceholder(
      title: 'History',
      coming: 'The steps taken, and a way back to each',
    );
