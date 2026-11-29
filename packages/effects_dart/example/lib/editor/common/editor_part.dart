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

  /// Builds the pane over [session], the project that is open.
  final Widget Function(BuildContext context, ProjectSession session) builder;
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
