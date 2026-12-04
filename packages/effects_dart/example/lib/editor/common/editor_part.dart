import 'package:flutter/widgets.dart';

import 'project_session.dart';

/// Where the workspace puts a pane. A region with several panes shows one at a time, under tabs.
enum PaneRegion {
  /// What the project can be made of: its media, and what else it takes.
  library,

  /// The picture.
  stage,

  /// What happens over time.
  timeline,

  /// What is said of the picture: values, and steps taken.
  details,
}

/// A part of the workspace that shows over an open project: the region it is put in, and how it is
/// built.
@immutable
final class EditorPane {
  /// A pane in [region], shown under [icon] where the layout needs a tab, built by [builder].
  const EditorPane({
    required this.region,
    required this.icon,
    required this.builder,
  });

  /// Where the pane is put.
  final PaneRegion region;

  /// The pane's icon.
  final IconData icon;

  /// Builds the pane of [part] over [session], the project that is open. The part comes to its own
  /// pane this way, so that a pane which stands under it — in the leaving of the project, say —
  /// can say so of its own asking, and nobody has to keep a second list of which pane is whose.
  final Widget Function(
    BuildContext context,
    ProjectSession session,
    EditorPart part,
  )
  builder;
}

/// What one feature folder offers the workspace: a pane, what it puts in the workspace's bar, or
/// both. A part that is not built yet offers neither.
@immutable
final class EditorPart {
  /// A part called [title].
  const EditorPart({required this.title, this.pane, this.actions});

  /// The part's name.
  final String title;

  /// The part's pane, or `null` for a part that has none.
  final EditorPane? pane;

  /// Builds what the part puts in the workspace's bar over [session], the project that is open, or
  /// `null` for a part that puts nothing there.
  final List<Widget> Function(BuildContext context, ProjectSession session)?
  actions;
}

/// The saying of a refused leave, as the shell hands it to the layout: the identity [part] of
/// the part whose pane kept the leave, to be brought to the front where what was typed and the
/// refusal's own words stand to be seen, numbered by which [refusal] of the project's this
/// saying is. The number is what makes every refusal a fresh saying: one part keeping two
/// backs with no more than a frame between them must be heard both times, and a layout simply
/// rebuilt beside a refusal it has already heard shows it no more — as shows it no more a
/// place built at a change of how the layout lays itself out, which keeps which refusals it
/// has shown to the person, and not the tabs built that frame.
final class LeaveReveal {
  /// The saying: show [part]'s pane, of the [refusal]th refused leave.
  const LeaveReveal(this.part, this.refusal);

  /// The identity of the part whose asking kept the leave.
  final Object part;

  /// Which refusal this saying is, of the ones this project has met.
  final int refusal;
}
