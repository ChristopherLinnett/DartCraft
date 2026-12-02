import 'dart:async';
import 'dart:math';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
import 'bar_places.dart';
import 'layer_listenables.dart';
import 'layer_row.dart';
import 'playhead.dart';
import 'time_ruler.dart';
import 'time_scale.dart';
import 'timeline_scope.dart';

/// How much one press of a zoom button zooms by.
const double zoomStep = 2;

/// The layers of the composition that is active in [document], as rows over time.
class TimelinePane extends StatelessWidget {
  /// The timeline of [document], which it changes as [edits] says. [onRowBuilt] is called with a
  /// layer's id each time its row is built, which a test counts rebuilds with.
  const TimelinePane({
    super.key,
    required this.document,
    required this.edits,
    this.onRowBuilt,
  });

  /// The document of the project that is open.
  final EffectsDocument document;

  /// The turn to change the project.
  final EditTurn edits;

  /// Called each time a row's picture is built.
  final void Function(int layer)? onRowBuilt;

  @override
  Widget build(BuildContext context) => _ActiveTimeline(
    // What it listens to is the document's.
    key: ObjectKey(document),
    document: document,
    edits: edits,
    onRowBuilt: onRowBuilt,
  );
}

class _ActiveTimeline extends StatefulWidget {
  const _ActiveTimeline({
    super.key,
    required this.document,
    required this.edits,
    this.onRowBuilt,
  });

  final EffectsDocument document;
  final EditTurn edits;
  final void Function(int layer)? onRowBuilt;

  @override
  State<_ActiveTimeline> createState() => _ActiveTimelineState();
}

class _ActiveTimelineState extends State<_ActiveTimeline> {
  late final Derived<ActiveCompositionState, int?> _active =
      Derived<ActiveCompositionState, int?>(
        widget.document.activeComposition,
        (ActiveCompositionState? held) => held?.active,
      );

  /// How many timelines were left for another: the one of now has its own state.
  int _left = 0;

  @override
  void dispose() {
    _active.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int?>(
    valueListenable: _active,
    builder: (BuildContext context, int? composition, _) => composition == null
        ? _Unread(
            slice: widget.document.activeComposition,
            empty: 'No composition in this project yet',
          )
        : CompositionTimeline(
            key: ValueKey<(int, int)>((composition, _left)),
            document: widget.document,
            edits: widget.edits,
            composition: composition,
            onClosed: () => setState(() => _left++),
            onRowBuilt: widget.onRowBuilt,
          ),
  );
}

/// What stands where a timeline does while [slice] gives none: what its read failed with, that it
/// is read, or [empty], once it was and holds nothing to show.
class _Unread extends StatelessWidget {
  const _Unread({required this.slice, this.empty = ''});

  final DocumentSlice<Object> slice;
  final String empty;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge(<Listenable>[slice, slice.error]),
    builder: (BuildContext context, _) => Center(
      child: switch (slice.error.value) {
        final CraftException failure => Text(failure.message),
        null when slice.value == null => const CircularProgressIndicator(),
        null => Text(empty),
      },
    ),
  );
}

/// One composition's timeline: a toolbar, a ruler with the playhead over it, and a row for each
/// layer.
class CompositionTimeline extends StatefulWidget {
  /// The timeline of [composition] in [document], which it changes as [edits] says.
  const CompositionTimeline({
    super.key,
    required this.document,
    required this.edits,
    required this.composition,
    required this.onClosed,
    this.onRowBuilt,
  });

  /// The document the composition is in.
  final EffectsDocument document;

  /// The turn to change the project.
  final EditTurn edits;

  /// The composition's id.
  final int composition;

  /// Called when the composition's slices have closed, which they do for good: what replaces them
  /// is asked for by another timeline.
  final VoidCallback onClosed;

  /// Called each time a row's picture is built.
  final void Function(int layer)? onRowBuilt;

  @override
  State<CompositionTimeline> createState() => _CompositionTimelineState();
}

class _CompositionTimelineState extends State<CompositionTimeline> {
  late final TimelineScope _scope = TimelineScope(
    document: widget.document,
    edits: widget.edits,
    composition: widget.composition,
    report: _report,
  );
  final GlobalKey<SliverReorderableListState> _list =
      GlobalKey<SliverReorderableListState>();
  double _zoom = 1;

  /// The row the list was last given for a layer, as the layers are ordered now.
  final Map<int, LayerRow> _rowsMade = <int, LayerRow>{};

  @override
  void initState() {
    super.initState();
    _scope.settings.addListener(_tellClosed);
    _scope.order.addListener(_layersChanged);
  }

  @override
  void dispose() {
    _scope.settings.removeListener(_tellClosed);
    _scope.dispose();
    super.dispose();
  }

  void _tellClosed() {
    if (_scope.settings.isClosed) widget.onClosed();
  }

  /// Lets go of what was of the layers as they were ordered before: a row that is lifted is put
  /// back, since the place it was lifted from and the ones it passes are another layer's now.
  void _layersChanged() {
    _rowsMade.clear();
    _list.currentState?.cancelReorder();
  }

  void _report(String line) {
    // A refusal can come after the pane has gone: a call's answer outlives the screen.
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(line)));
  }

  /// Zooms from [zoom] to [to], of rows of which [pixels] are shown: what is in the middle of them
  /// stays there.
  void _zoomTo(double to, {required double zoom, required double pixels}) {
    final ScrollPosition across = _scope.across.position;
    final double middle = (across.pixels + pixels / 2) * to / zoom;
    setState(() => _zoom = to);
    // The rows take their new width with the frame that shows them at the new place.
    across.jumpTo((middle - pixels / 2).clamp(0, pixels * (to - 1)));
  }

  /// The turn as the row that is being dropped has it, or the one that was dropped last had it.
  EditHold? _dropped;

  /// Puts the layer of the row at [from] of [shown] at [place], and shows it there meanwhile.
  Future<void> _reorder(List<int> shown, int from, int place) async {
    // The list says which rows it was asked of by their places as it was built.
    if (!identical(shown, _scope.order.value)) return _scope.reportStale();
    // A row that was lifted hands the turn on to the call its drop is.
    _dropped?.giveBack();
    final int layer = shown[from];
    await _scope.edit(
      _scope.settings,
      () {
        _scope.order.show(
          <int>[...shown]
            ..removeAt(from)
            ..insert(place, layer),
        );
        return _scope.timeline.reorder(
          composition: _scope.composition,
          layers: <int>[layer],
          index: place + 1,
        );
      },
      onRead: () {
        if (mounted) _scope.order.follow();
      },
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Timebase?>(
    valueListenable: _scope.timebase,
    builder: (BuildContext context, Timebase? timebase, _) => timebase == null
        ? _Unread(slice: _scope.settings)
        : LayoutBuilder(
            builder: (BuildContext context, BoxConstraints box) =>
                _timeline(timebase, max(box.maxWidth - handleWidth, 1)),
          ),
  );

  /// The timeline over rows of which [pixels] are shown.
  Widget _timeline(Timebase timebase, double pixels) {
    final double frames = max(timebase.duration * timebase.frameRate, 1);
    final double most = TimeScale.mostZoom(pixels: pixels, frames: frames);
    final double zoom = _zoom.clamp(1, most);
    final TimeScale scale = TimeScale.fitting(
      pixels: pixels,
      seconds: frames / timebase.frameRate,
      zoom: zoom,
    );
    void zoomBy(double factor) =>
        _zoomTo((zoom * factor).clamp(1, most), zoom: zoom, pixels: pixels);
    return Column(
      children: <Widget>[
        _Toolbar(
          scope: _scope,
          zoom: zoom,
          onZoomOut: zoom > 1 ? () => zoomBy(1 / zoomStep) : null,
          onZoomIn: zoom < most ? () => zoomBy(zoomStep) : null,
        ),
        Expanded(
          // A screen reader is offered nothing that would be no edit while another has the turn.
          child: ValueListenableBuilder<bool>(
            valueListenable: _scope.edits,
            builder: (BuildContext context, bool isFree, Widget? rows) =>
                Semantics(blockUserActions: !isFree, child: rows),
            // A row that is lifted is carried over this pane alone, however wide the zoom makes it.
            child: Overlay.wrap(
              child: SingleChildScrollView(
                controller: _scope.across,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: handleWidth + pixels * zoom,
                  child: Stack(
                    children: <Widget>[
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Padding(
                            padding: const EdgeInsets.only(left: handleWidth),
                            child: TimeRuler(
                              scope: _scope,
                              duration: timebase.duration,
                              scale: scale,
                            ),
                          ),
                          Expanded(
                            child: _rows(
                              scale,
                              pixels * zoom,
                              timebase.frameRate,
                            ),
                          ),
                        ],
                      ),
                      PlayheadLine(
                        playhead: _scope.playhead,
                        scale: scale,
                        offset: handleWidth,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _rows(TimeScale scale, double width, double frameRate) =>
      CustomScrollView(
        slivers: <Widget>[
          ValueListenableBuilder<List<int>>(
            valueListenable: _scope.order,
            builder: (BuildContext context, List<int> ids, _) =>
                SliverReorderableList(
                  key: _list,
                  itemExtent: rowHeight,
                  itemCount: ids.length,
                  onReorderEnd: (_) => _dropped = _scope.lift,
                  onReorderItem: (int from, int place) =>
                      unawaited(_reorder(ids, from, place)),
                  proxyDecorator: (Widget row, _, _) =>
                      Material(elevation: 6, child: row),
                  itemBuilder: (BuildContext context, int index) =>
                      _row(ids[index], index, scale, width, frameRate),
                ),
          ),
        ],
      );

  /// The row of [layer], the one the list was given before when nothing about it is new: the list
  /// asks for all the rows that show again as a handle is touched, and on every event that a row
  /// is carried by.
  Widget _row(
    int layer,
    int index,
    TimeScale scale,
    double width,
    double frameRate,
  ) {
    if (_rowsMade[layer] case final LayerRow made
        when made.index == index &&
            made.scale == scale &&
            made.width == width &&
            made.frameRate == frameRate &&
            made.onBuilt == widget.onRowBuilt) {
      return made;
    }
    final DocumentSlice<LayerState> slice = _scope.row(layer);
    return _rowsMade[layer] = LayerRow(
      key: _RowKey(_scope, slice),
      scope: _scope,
      layer: layer,
      slice: slice,
      index: index,
      scale: scale,
      width: width,
      frameRate: frameRate,
      onBuilt: widget.onRowBuilt,
    );
  }
}

/// The key of a layer's row in one timeline, which the row keeps its state by as it is lifted, and
/// as it comes to stand at another place. It is the layer's slice, which is the layer's alone: the
/// engine gives a gone layer's id out again after an undo, in a new project and in an opened
/// one, though not after a deletion.
@optionalTypeArgs
final class _RowKey extends GlobalObjectKey {
  const _RowKey(this.scope, super.slice);

  final TimelineScope scope;

  @override
  bool operator ==(Object other) =>
      other is _RowKey &&
      identical(other.scope, scope) &&
      identical(other.value, value);

  @override
  int get hashCode =>
      Object.hash(identityHashCode(scope), identityHashCode(value));
}

/// A button as big as a finger, which an icon button is not by its size alone.
final ButtonStyle _fingerSized = IconButton.styleFrom(
  minimumSize: const Size.square(fingerSize),
);

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.scope,
    required this.zoom,
    required this.onZoomOut,
    required this.onZoomIn,
  });

  final TimelineScope scope;
  final double zoom;
  final VoidCallback? onZoomOut;
  final VoidCallback? onZoomIn;

  @override
  Widget build(BuildContext context) => Row(
    children: <Widget>[
      IconButton(
        tooltip: 'Zoom out',
        style: _fingerSized,
        icon: const Icon(Icons.zoom_out),
        onPressed: onZoomOut,
      ),
      Text('${zoom.toStringAsFixed(zoom < 10 ? 1 : 0)}x'),
      IconButton(
        tooltip: 'Zoom in',
        style: _fingerSized,
        icon: const Icon(Icons.zoom_in),
        onPressed: onZoomIn,
      ),
      // The time gives way when the bar is narrow, where the buttons must not.
      Expanded(
        child: Align(
          alignment: Alignment.centerRight,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: ValueListenableBuilder<double>(
              valueListenable: scope.playhead,
              builder: (BuildContext context, double seconds, _) =>
                  Text('${seconds.toStringAsFixed(2)} s'),
            ),
          ),
        ),
      ),
      ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[
          scope.document.selection,
          scope.edits,
        ]),
        builder: (BuildContext context, _) => TextButton.icon(
          style: TextButton.styleFrom(
            minimumSize: const Size.square(fingerSize),
          ),
          onPressed: _selected.isEmpty || !scope.edits.value ? null : _split,
          icon: const Icon(Icons.content_cut),
          label: const Text('Split'),
        ),
      ),
    ],
  );

  List<int> get _selected =>
      scope.document.selection.value?.active.layers ?? const <int>[];

  void _split() => unawaited(
    scope.edit(
      scope.settings,
      () => scope.timeline.split(
        composition: scope.composition,
        layers: _selected,
      ),
    ),
  );
}
