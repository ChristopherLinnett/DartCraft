import 'dart:async';
import 'dart:math';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'bar_places.dart';
import 'finger_drag.dart';
import 'layer_listenables.dart';
import 'one_finger.dart';
import 'row_lift.dart';
import 'time_scale.dart';
import 'timeline_scope.dart';

/// How tall a row is: a finger's height, and room between two.
const double rowHeight = fingerSize + 8;

/// How wide the part of a row that starts a reorder is: a finger's width.
const double handleWidth = fingerSize;

/// What a drag on a row does to its layer.
enum _Grab { move, trimIn, trimOut }

/// A finger's drag of a layer, which moves its gesture as far as the finger moves.
final class _LayerDrag extends FingerDrag {
  _LayerDrag(
    TimelineScope scope,
    super.of,
    this.grab,
    this.origin, {
    required super.gesture,
    required this._secondsAt,
  }) : super(document: scope.document, report: scope.report);

  final _Grab grab;

  /// The layer as it was when the drag began, which the gesture's `pending` is added to.
  final LayerState origin;

  /// How long a movement along the row is, as the row is laid out now.
  final double Function(double pixels) _secondsAt;

  double _seconds = 0;

  @override
  void move(Offset by, Offset at) =>
      gesture.update(_seconds += _secondsAt(by.dx));

  /// Takes the drag back, and tells when it may not: another call was made beside the drag's, and
  /// undoing would take that one's step back instead, so what the drag did stands.
  @override
  Future<void> takeAway() async {
    if (!gesture.isLive) return ended(gesture.end);
    await ended(() async {
      if (await gesture.cancel() || wasDropped) return;
      report(
        'The drag was taken away, and what it had moved could not be undone.',
      );
    });
  }
}

/// One layer of the composition as a row of the timeline: a handle to reorder it by, and a bar over
/// time that moves, and trims at either end, by touch.
///
/// The row is built again when its layer changes, while a drag of it goes on, and when its layer is
/// selected or let go; and not when another layer changes.
class LayerRow extends StatefulWidget {
  /// The row of [layer], which [slice] holds, the [index]th of the list it is in.
  const LayerRow({
    super.key,
    required this.scope,
    required this.layer,
    required this.slice,
    required this.index,
    required this.scale,
    required this.width,
    required this.frameRate,
    this.onBuilt,
  });

  /// What the row shares with the timeline it is in.
  final TimelineScope scope;

  /// The layer's id.
  final int layer;

  /// What the document holds of the layer. A layer that takes an id that an undo gave back has a
  /// slice of its own, and so a row of its own, with a key of its own.
  final DocumentSlice<LayerState> slice;

  /// The row's place in the list it is reordered in.
  final int index;

  /// How time is laid out along the row.
  final TimeScale scale;

  /// How wide the row is beside its handle: as wide as the composition is long.
  final double width;

  /// The composition's frame rate, which a drag keeps to whole frames of.
  final double frameRate;

  /// Called with the layer's id each time the row's picture is built, so that a test can count
  /// what an edit builds again.
  final void Function(int layer)? onBuilt;

  @override
  State<LayerRow> createState() => _LayerRowState();
}

class _LayerRowState extends State<LayerRow> {
  late final TimelineScope _scope = widget.scope;
  late final DocumentSlice<LayerState> _slice = widget.slice;
  late final Derived<SelectionState, bool> _selected =
      Derived<SelectionState, bool>(
        _scope.document.selection,
        (SelectionState? held) =>
            held?.active.layers.contains(widget.layer) ?? false,
      );

  /// The last drag of the row, which shows a value until the document has read what it did.
  _LayerDrag? _drag;

  @override
  void dispose() {
    _selected.dispose();
    super.dispose();
  }

  _LayerDrag? _begin(_Grab grab) {
    final LayerState? origin = _slice.value;
    if (origin == null) return null;
    final begin = switch (grab) {
      _Grab.move => _scope.timeline.beginMove,
      _Grab.trimIn => _scope.timeline.beginTrimIn,
      _Grab.trimOut => _scope.timeline.beginTrimOut,
    };
    final _LayerDrag drag = _LayerDrag(
      _scope,
      _slice,
      grab,
      origin,
      gesture: begin(
        composition: _scope.composition,
        layers: <int>[widget.layer],
        frameRate: widget.frameRate,
      ),
      secondsAt: (double pixels) => widget.scale.secondsAt(pixels),
    );
    _scope.drag = drag;
    setState(() => _drag = drag);
    return drag;
  }

  void _select() => unawaited(
    _scope.edit(
      _slice,
      () => _scope.document.engine.layer.select(layers: <int>[widget.layer]),
    ),
  );

  /// Makes [call], a move or a trim of the layer, with the time the playhead is at and the layer
  /// as it is.
  VoidCallback _atPlayhead(
    Future<void> Function(double seconds, LayerState layer) call,
  ) => () {
    final LayerState? layer = _slice.value;
    if (layer == null) return _scope.reportStale();
    unawaited(_scope.edit(_slice, () => call(_scope.playhead.value, layer)));
  };

  /// Takes a finger that comes down on the handle for one that lifts the row, while no edit has the
  /// turn: one that comes down meanwhile lifts nothing, then or later.
  void _press(PointerDownEvent down) {
    if (!_scope.edits.value) return;
    SliverReorderableList.maybeOf(context)?.startItemDragReorder(
      index: widget.index,
      event: down,
      recognizer: RowLift(_scope, () => mounted)
        ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge(<Listenable>[
      _slice,
      _selected,
      ?_drag?.gesture.pending,
    ]),
    builder: (BuildContext context, _) {
      widget.onBuilt?.call(widget.layer);
      final LayerState? layer = _slice.value;
      return SizedBox(
        height: rowHeight,
        child: Stack(
          children: <Widget>[
            if (layer != null)
              Positioned.fill(left: handleWidth, child: _bar(context, layer)),
            Positioned.fill(child: _handle(context, layer?.name ?? '')),
          ],
        ),
      );
    },
  );

  /// The handle, which stays where it is as the rows are scrolled along time: it is also where a
  /// finger can always scroll them from, since a bar takes the drag that starts on it.
  Widget _handle(BuildContext context, String name) => _AtTheLeft(
    across: _scope.across,
    from: 0,
    width: handleWidth,
    child: Listener(
      onPointerDown: _press,
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: Icon(Icons.drag_handle, semanticLabel: 'Reorder $name'),
      ),
    ),
  );

  Widget _bar(BuildContext context, LayerState layer) {
    // While a drag shows a value the layer is as it was when the drag began, and the value is the
    // whole of the drag so far: the slice may hold some of it already.
    final _LayerDrag? drag = _drag;
    final double? shift = drag?.gesture.pending.value;
    final LayerState shown = shift == null ? layer : drag!.origin;
    double inPoint = shown.inPoint;
    double outPoint = shown.outPoint;
    if (shift != null) {
      if (drag!.grab != _Grab.trimOut) inPoint += shift;
      if (drag.grab != _Grab.trimIn) outPoint += shift;
      // A start that is dragged past the end stops at it, as an end does at the start its bar is
      // drawn from: no layer ends before it starts.
      if (drag.grab == _Grab.trimIn) inPoint = min(inPoint, outPoint);
    }
    final BarPlaces places = BarPlaces(
      start: widget.scale.xOf(inPoint),
      end: widget.scale.xOf(outPoint),
      row: widget.width,
    );
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool selected = _selected.value;
    return ClipRect(
      child: Stack(
        children: <Widget>[
          Positioned(
            left: places.left,
            width: places.right - places.left,
            top: 4,
            bottom: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: selected
                    ? colors.primaryContainer
                    : colors.surfaceContainerHighest,
                border: Border.all(
                  color: selected ? colors.primary : colors.outline,
                  width: selected ? 2 : 1,
                ),
                borderRadius: BorderRadius.circular(6),
              ),
              child: _AtTheLeft(
                across: _scope.across,
                from: places.left,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ExcludeSemantics(
                      child: Text(
                        layer.name,
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        softWrap: false,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          _place(
            _Grab.move,
            from: places.moveFrom,
            to: places.moveTo,
            child: Semantics(
              container: true,
              label: layer.name,
              selected: selected,
              onTap: _select,
              customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
                const CustomSemanticsAction(
                  label: 'Move to the playhead',
                ): _atPlayhead(
                  (double seconds, LayerState layer) => _scope.timeline.move(
                    composition: _scope.composition,
                    layers: <int>[widget.layer],
                    by: seconds - layer.inPoint,
                  ),
                ),
                const CustomSemanticsAction(
                  label: 'Trim the start to the playhead',
                ): _atPlayhead(
                  (double seconds, _) => _scope.timeline.trim(
                    composition: _scope.composition,
                    layers: <int>[widget.layer],
                    inPoint: seconds,
                  ),
                ),
                const CustomSemanticsAction(
                  label: 'Trim the end to the playhead',
                ): _atPlayhead(
                  (double seconds, _) => _scope.timeline.trim(
                    composition: _scope.composition,
                    layers: <int>[widget.layer],
                    outPoint: seconds,
                  ),
                ),
              },
              child: const SizedBox.expand(),
            ),
          ),
          _place(
            _Grab.trimIn,
            from: places.trimInFrom,
            to: places.moveFrom,
            child: _grip(colors, places.left - places.trimInFrom),
          ),
          _place(
            _Grab.trimOut,
            from: places.moveTo,
            to: places.trimOutTo,
            child: _grip(colors, places.right - places.moveTo),
          ),
        ],
      ),
    );
  }

  /// What shows that a bar's end is trimmed by a drag: a line at the end, [at] pixels into the
  /// place that takes the drag, or at that place's own end where the bar's is off it.
  Widget _grip(ColorScheme colors, double at) => CustomSingleChildLayout(
    delegate: _GripLayout(at),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: colors.primary,
        borderRadius: BorderRadius.circular(3),
      ),
    ),
  );

  /// A place on the row that [grab] is dragged from, and a tap on which selects the layer.
  Widget _place(
    _Grab grab, {
    required double from,
    required double to,
    required Widget child,
  }) => Positioned(
    left: from,
    width: to - from,
    top: 0,
    bottom: 0,
    child: OneFinger(
      scope: _scope,
      onTap: (_) => _select(),
      onDrag: () => _begin(grab),
      child: child,
    ),
  );
}

/// Keeps [child] at the left of what is shown of the rows: a row's handle, and the name of a bar
/// that starts before it. It is painted there anew as the rows are scrolled, which builds nothing.
class _AtTheLeft extends StatelessWidget {
  const _AtTheLeft({
    required this.across,
    required this.from,
    this.width,
    required this.child,
  });

  /// What the rows are scrolled by.
  final ScrollController across;

  /// Where this starts along the rows, which [child] is never left of.
  final double from;

  /// How wide [child] is, where it is not as wide as this.
  final double? width;

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Flow(delegate: _LeftDelegate(this), children: <Widget>[child]);
}

final class _LeftDelegate extends FlowDelegate {
  _LeftDelegate(this.of) : super(repaint: of.across);

  final _AtTheLeft of;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tightFor(
        width: of.width ?? constraints.maxWidth,
        height: constraints.maxHeight,
      );

  @override
  void paintChildren(FlowPaintingContext context) {
    final double shown = of.across.hasClients ? of.across.offset : 0;
    context.paintChild(
      0,
      transform: Matrix4.translationValues(max(shown - of.from, 0), 0, 0),
    );
  }

  @override
  bool shouldRelayout(_LeftDelegate old) => old.of.width != of.width;

  @override
  bool shouldRepaint(_LeftDelegate old) =>
      old.of.across != of.across || old.of.from != of.from;
}

/// Lays a grip out in the place it is in, its middle [at] pixels from the place's left.
final class _GripLayout extends SingleChildLayoutDelegate {
  _GripLayout(this.at);

  final double at;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tight(Size(min(6, constraints.maxWidth), 28));

  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
    (at - child.width / 2).clamp(0, size.width - child.width),
    (size.height - child.height) / 2,
  );

  @override
  bool shouldRelayout(_GripLayout old) => old.at != at;
}
