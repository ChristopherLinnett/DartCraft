import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/project_session.dart';

/// The width from which the workspace puts its regions side by side, in logical pixels.
const double wideLayoutFrom = 900;

/// Lays out the panes of the [parts] over an open project: the regions side by side where there is
/// room, and the stage over tabs for every other pane where there is not, as a phone's screen asks.
class WorkspaceLayout extends StatelessWidget {
  /// The layout of the panes of [parts] over [session].
  const WorkspaceLayout({
    super.key,
    required this.parts,
    required this.session,
  });

  /// The parts of the workspace. Each region has at least one pane among them.
  final List<EditorPart> parts;

  /// The open project.
  final ProjectSession session;

  /// The parts whose pane is in one of [regions], in the order of [parts].
  List<EditorPart> _in(Set<PaneRegion> regions) => <EditorPart>[
    for (final EditorPart part in parts)
      if (part.pane case final EditorPane pane
          when regions.contains(pane.region))
        part,
  ];

  Widget _panes(Set<PaneRegion> regions) =>
      _Panes(parts: _in(regions), session: session);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints box) {
      if (box.maxWidth >= wideLayoutFrom) {
        return Row(
          children: <Widget>[
            SizedBox(
              width: 300,
              child: _panes(const <PaneRegion>{PaneRegion.library}),
            ),
            Expanded(
              child: Column(
                children: <Widget>[
                  Expanded(
                    flex: 3,
                    child: _panes(const <PaneRegion>{PaneRegion.stage}),
                  ),
                  Expanded(
                    flex: 2,
                    child: _panes(const <PaneRegion>{PaneRegion.timeline}),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 300,
              child: _panes(const <PaneRegion>{PaneRegion.details}),
            ),
          ],
        );
      }
      return Column(
        children: <Widget>[
          Expanded(
            flex: 2,
            child: _panes(const <PaneRegion>{PaneRegion.stage}),
          ),
          Expanded(
            flex: 3,
            child: _panes(const <PaneRegion>{
              PaneRegion.library,
              PaneRegion.timeline,
              PaneRegion.details,
            }),
          ),
        ],
      );
    },
  );
}

/// The panes of [parts] in one place: the one there is, or one at a time under tabs.
class _Panes extends StatelessWidget {
  const _Panes({required this.parts, required this.session});

  final List<EditorPart> parts;
  final ProjectSession session;

  @override
  Widget build(BuildContext context) {
    final List<Widget> panes = <Widget>[
      for (final EditorPart part in parts)
        if (part.pane case final EditorPane pane)
          Card(
            margin: const EdgeInsets.all(4),
            clipBehavior: Clip.antiAlias,
            child: pane.builder(context, session),
          ),
    ];
    if (panes case <Widget>[final Widget only]) return only;
    return DefaultTabController(
      length: panes.length,
      child: Column(
        children: <Widget>[
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.center,
            tabs: <Widget>[
              for (final EditorPart part in parts)
                Tab(icon: Icon(part.pane?.icon), text: part.title),
            ],
          ),
          Expanded(child: TabBarView(children: panes)),
        ],
      ),
    );
  }
}
