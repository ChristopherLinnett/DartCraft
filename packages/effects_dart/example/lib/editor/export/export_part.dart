import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/editor_environment.dart';
import '../common/project_session.dart';
import 'export_pane.dart';

/// The Export part of the editor: the pane that renders a movie of the open project to a
/// temporary file of its own and brings it, once done, to the environment's gallery.
const EditorPart exportPart = EditorPart(
  title: 'Export',
  pane: EditorPane(
    region: PaneRegion.details,
    icon: Icons.upload,
    builder: _pane,
  ),
);

Widget _pane(BuildContext context, ProjectSession session, EditorPart part) =>
    ExportPane(session: session, gallery: EditorScope.of(context).gallery);
