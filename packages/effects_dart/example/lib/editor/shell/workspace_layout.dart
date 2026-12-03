import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/project_session.dart';

/// The width from which the workspace puts its regions side by side, in logical pixels.
const double wideLayoutFrom = 900;

/// Lays out the panes of the [parts] over an open project: the regions side by side where there is
/// room, and the stage over tabs for every other pane where there is not, as a phone's screen asks.
///
/// Crossing between the two is a place, not a building again: the layout keeps one identity for
/// every part's pane, and a pane that the other layout shows elsewhere stands there with the same
/// state it had on the side it came from — what is opened, typed, scrolled or selected in it
/// included, since it is nowhere but in that state.
class WorkspaceLayout extends StatefulWidget {
  /// The layout of the panes of [parts] over [session], with the pane of the part a refused
  /// leave says to show — [revealing], if one of these parts is it — brought to the front.
  const WorkspaceLayout({
    super.key,
    required this.parts,
    required this.session,
    this.revealing,
  });

  /// The parts of the workspace. Each region has at least one pane among them.
  final List<EditorPart> parts;

  /// The open project.
  final ProjectSession session;

  /// The saying of a refused leave: which part's pane to show rather than whatever place is
  /// looked at, in that part's keeping. Every new saying shows its pane — one the layout has
  /// already heard of, standing unchanged beside a rebuild, moves it nothing, and a place with
  /// one pane of its own has nothing to bring front.
  final LeaveReveal? revealing;

  @override
  State<WorkspaceLayout> createState() => _WorkspaceLayoutState();
}

class _WorkspaceLayoutState extends State<WorkspaceLayout> {
  /// The one identity of each part's pane, held while the layout stands so that it outlives a
  /// switch between the two ways of laying it out, and stands under no one of them.
  final Map<EditorPart, GlobalKey> _identities = <EditorPart, GlobalKey>{};

  /// The parts whose pane is in one of [regions], in the order of the parts.
  List<EditorPart> _in(Set<PaneRegion> regions) => <EditorPart>[
    for (final EditorPart part in widget.parts)
      if (part.pane case final EditorPane pane
          when regions.contains(pane.region))
        part,
  ];

  /// The identity of [part]'s pane: the one this layout keeps for it, made the first time a
  /// place asks, and the same for every place after.
  Key _identityOf(EditorPart part) =>
      _identities.putIfAbsent(part, GlobalKey.new);

  Widget _panes(Set<PaneRegion> regions) => _Panes(
    parts: _in(regions),
    session: widget.session,
    identity: _identityOf,
    revealing: widget.revealing,
  );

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
            child: _Panes(
              parts: _in(const <PaneRegion>{
                PaneRegion.library,
                PaneRegion.timeline,
                PaneRegion.details,
              }),
              session: widget.session,
              identity: _identityOf,
              revealing: widget.revealing,
            ),
          ),
        ],
      );
    },
  );
}

/// The panes of [parts] in one place: the one there is, or one at a time under tabs.
///
/// Every pane stands in the place, the one looked at and the others alike — each carries the
/// [identity] the layout keeps for its part, and a place built at a switch claims every pane it
/// is to hold there and then, in that one frame, which is the frame a moved identity can be
/// claimed in.
class _Panes extends StatefulWidget {
  const _Panes({
    required this.parts,
    required this.session,
    required this.identity,
    required this.revealing,
  });

  final List<EditorPart> parts;
  final ProjectSession session;

  /// The one identity of [part]'s pane, the same wherever the layout places it.
  final Key Function(EditorPart part) identity;

  /// The identity of the part of these, if it is among them, whose pane to bring to the front.
  /// See [WorkspaceLayout.revealing].
  final LeaveReveal? revealing;

  @override
  State<_Panes> createState() => _PanesState();
}

class _PanesState extends State<_Panes> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: widget.parts.length,
    vsync: this,
  )..addListener(_toldOfTab);

  void _toldOfTab() => setState(() {});

  @override
  void didUpdateWidget(_Panes oldWidget) {
    super.didUpdateWidget(oldWidget);
    final LeaveReveal? reveal = widget.revealing;
    if (reveal == null || identical(reveal, oldWidget.revealing)) return;
    // The look of the place turns to the pane that kept the leave, wherever among these it is;
    // a place that holds it alone has nothing to turn, and one that does not hold it leaves the
    // showing to the place that does.
    for (int place = 0; place < widget.parts.length; place++) {
      if (identical(widget.parts[place], reveal.part)) {
        _tabs.index = place;
        break;
      }
    }
  }

  @override
  void dispose() {
    _tabs.removeListener(_toldOfTab);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> panes = <Widget>[
      for (final EditorPart part in widget.parts)
        if (part.pane case final EditorPane pane)
          Card(
            key: widget.identity(part),
            margin: const EdgeInsets.all(4),
            clipBehavior: Clip.antiAlias,
            child: pane.builder(context, widget.session, part),
          ),
    ];
    if (panes case <Widget>[final Widget only]) return only;
    return Column(
      children: <Widget>[
        TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.center,
          tabs: <Widget>[
            for (final EditorPart part in widget.parts)
              Tab(icon: Icon(part.pane?.icon), text: part.title),
          ],
        ),
        Expanded(
          child: Stack(
            children: <Widget>[
              for (int place = 0; place < panes.length; place++)
                Positioned.fill(
                  // The panes beside the one looked at are laid out and stand, but are out of
                  // all else's way, each wrapper giving its own promise: ExcludeFocus keeps what
                  // is out of sight from the focus, by the walk of a keyboard or by any ask, so
                  // no field of a hidden pane is ever answered to; Offstage takes it out of the
                  // painting, out of a tap's reach and out of what a reader is told; and the
                  // TickerMode within stills its animations while it is not the one seen.
                  child: ExcludeFocus(
                    excluding: place != _tabs.index,
                    child: Offstage(
                      offstage: place != _tabs.index,
                      // A hidden pane is paused in all of it, its animations included, as a
                      // tab view keeps the pages it has built beside the looked-at one quiet.
                      child: TickerMode(
                        enabled: place == _tabs.index,
                        child: panes[place],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
