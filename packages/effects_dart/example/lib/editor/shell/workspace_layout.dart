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
  /// one pane of its own has nothing to bring front. Which sayings this layout has shown it
  /// keeps to itself, over a switch of its way: a place built at such a switch opens on a
  /// saying not shown yet, and on none already shown.
  final LeaveReveal? revealing;

  @override
  State<WorkspaceLayout> createState() => _WorkspaceLayoutState();
}

class _WorkspaceLayoutState extends State<WorkspaceLayout> {
  /// The one identity of each part's pane, held while the layout stands so that it outlives a
  /// switch between the two ways of laying it out, and stands under no one of them.
  final Map<EditorPart, GlobalKey> _identities = <EditorPart, GlobalKey>{};

  /// Which sayings of refused leaves this layout has shown. It stands here, with the identities,
  /// because a switch of the way builds every place again, and the showing of a refusal belongs
  /// to the layout that was asked, not to the tabs that happened to be standing when it was
  /// shown: a place built beside an old saying must be able to tell it from a fresh one.
  final _ShownRefusal _shown = _ShownRefusal();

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
    shown: _shown,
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
              shown: _shown,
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
    required this.shown,
  });

  final List<EditorPart> parts;
  final ProjectSession session;

  /// The one identity of [part]'s pane, the same wherever the layout places it.
  final Key Function(EditorPart part) identity;

  /// The identity of the part of these, if it is among them, whose pane to bring to the front.
  /// See [WorkspaceLayout.revealing].
  final LeaveReveal? revealing;

  /// Which sayings the layout has shown, so that a place built at a switch of the way can tell
  /// a fresh saying from an old one. See [WorkspaceLayout.revealing].
  final _ShownRefusal shown;

  @override
  State<_Panes> createState() => _PanesState();
}

/// The one record of the sayings of refused leaves a layout has shown. The sayings are numbered
/// from the project's first refusal, so the number it has last shown, 0 for none, tells every
/// saying either way: a number it holds again is the old one, and a later one is fresh.
final class _ShownRefusal {
  /// Which refusal's saying has been shown, 0 where none has been.
  int refusal = 0;
}

class _PanesState extends State<_Panes> with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: widget.parts.length,
      vsync: this,
      initialIndex: _openOn(),
    )..addListener(_toldOfTab);
  }

  /// Where the tabs are built standing: a saying of a refused leave this layout has not shown
  /// yet, and whose part is among these, is shown from the first frame and told the layout —
  /// the switch of the way builds a place and brings its saying in the one frame, and the tabs
  /// built there show it or no one does. A saying already shown moves nobody back to a pane
  /// the person has left, and the place opens where places open.
  int _openOn() {
    final LeaveReveal? reveal = widget.revealing;
    if (reveal == null || reveal.refusal == widget.shown.refusal) return 0;
    for (int place = 0; place < widget.parts.length; place++) {
      if (identical(widget.parts[place], reveal.part)) {
        widget.shown.refusal = reveal.refusal;
        return place;
      }
    }
    return 0;
  }

  void _toldOfTab() => setState(() {});

  @override
  void didUpdateWidget(_Panes oldWidget) {
    super.didUpdateWidget(oldWidget);
    final LeaveReveal? reveal = widget.revealing;
    if (reveal == null ||
        identical(reveal, oldWidget.revealing) ||
        reveal.refusal == widget.shown.refusal) {
      return;
    }
    // The look of the place turns to the pane that kept the leave, wherever among these it is;
    // a place that holds it alone has nothing to turn, and one that does not hold it leaves the
    // showing to the place that does. The turning is the showing: the layout is told, and no
    // rebuild beside this saying, here or at a switch of the way, is moved by it again.
    for (int place = 0; place < widget.parts.length; place++) {
      if (identical(widget.parts[place], reveal.part)) {
        _tabs.index = place;
        widget.shown.refusal = reveal.refusal;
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
