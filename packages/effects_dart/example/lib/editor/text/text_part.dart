// The part of what is written in a project: the text layers of the composition that is active, and
// the templates that can be opened in the project and filled in. Its pane is the whole of it.

import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/project_session.dart';
import 'text_pane.dart';

/// What is written in a project: its text, and the templates it is filled from.
const EditorPart textPart = EditorPart(
  title: 'Text',
  pane: EditorPane(
    region: PaneRegion.library,
    icon: Icons.title,
    builder: _pane,
  ),
);

Widget _pane(BuildContext context, ProjectSession session, EditorPart part) =>
    TextPane(session: session, part: part);
