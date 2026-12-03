import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/project_session.dart';
import 'inspector_pane.dart';

/// The Inspector part: the properties of the layers that are selected, with their values and their
/// keyframes, and the effects on them.
const EditorPart inspectorPart = EditorPart(
  title: 'Inspector',
  pane: EditorPane(
    region: PaneRegion.details,
    icon: Icons.tune,
    builder: _build,
  ),
);

Widget _build(BuildContext context, ProjectSession session, EditorPart part) =>
    InspectorPane(session: session);
