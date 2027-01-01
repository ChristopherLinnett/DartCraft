// The Preview part: the picture of the composition that is active, and the playhead that says
// where its frames are taken from.
//
// The picture is Flutter's own `Texture` over the preview texture the library hands out, sized to
// the composition, and the pane puts its own background behind it because the composition shows
// through with its alpha. The library keeps no widget: everything the pane shows is built from the
// preview handle's data and the document's slices.
//
// The frame shown is the one at the document's playhead. It is shown again when the playhead
// moves — wherever it was moved, by this pane's own drag, by the timeline's ruler, by a play
// standing at its end — when the project changes, and when an edit gives the project's turn back,
// since a drag's writes after its first fold into its first step and change no step the history
// shows: so an edit in another pane is in the picture as its last write left it, without anyone
// asking the preview again. The newest ask always outranks the one before
// it: an ask for a place the finger has left never becomes the frame last shown. A scrub's picture
// runs to where the finger is, which may lie between two frames; the engine puts the playhead on
// one, and once the document has read which, that is the frame the picture ends on. While the engine
// renders an export the picture stands, and the newest ask is drawn once the export has ended. A
// frame the preview refused, as it does one the engine cannot draw, is asked for once more as the
// scrub or the play that asked for it settles, or as the refusal comes where that is later.
//
// Playing and pausing go through the library's `PlaybackController`, and the play's clock moves
// the document's playhead as it runs, so the timeline's playhead moves with it. A pause leaves the
// playhead at the frame the preview last drew, the frame on the screen. A play and a drag of the
// bar each hold the project's turn until the document has read where they left the playhead, so
// no other edit starts from a place that is not the document's yet. A drag the system takes away
// ends as a lifted one does, where its last move put the playhead: the engine keeps no step of
// where the playhead is, so there is nothing to take back, as with the timeline's ruler.
//
// A pane that goes away ends its preview, and a pane given another project starts over with it.

import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/project_session.dart';
import 'preview_pane.dart';

/// The Preview part: the composition at the playhead, and what moves the playhead.
const EditorPart previewPart = EditorPart(
  title: 'Preview',
  pane: EditorPane(
    region: PaneRegion.stage,
    icon: Icons.play_circle_outline,
    builder: _previewPane,
  ),
);

Widget _previewPane(
  BuildContext context,
  ProjectSession session,
  EditorPart part,
) => PreviewPane(session: session);
