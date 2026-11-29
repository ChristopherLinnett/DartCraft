import 'dart:async';
import 'dart:math';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'bar_places.dart';
import 'layer_listenables.dart';
import 'time_scale.dart';
import 'timeline_scope.dart';

/// How tall a row is: a finger's height, and room between two.
const double rowHeight = fingerSize + 8;

/// How wide the part of a row that starts a reorder is: a finger's width.
const double handleWidth = fingerSize;

/// What a drag on a row does to its layer.
enum _Grab { move, trimIn, trimOut }

/// A drag of a layer: what it does, the gesture that sends it, and the layer as it was when the
/// drag began, which the gesture's `pending` is added to.
typedef _Drag = ({
  _Grab grab,
  DocumentGesture<double> gesture,
  LayerState origin,
});

/// A finger that is down on a row: the place it took the bar by, how far it has gone since, and
/// the drag it makes, once it makes one.
final class _Finger {
  _Finger(this.grab);

  final _Grab grab;
  double seconds = 0;
  _Drag? drag;
}

/// One layer of the composition as a row of the timeline: a handle to reorder it by, and a bar over
/// time that moves, and trims at either end, by touch.
///
/// The row is built again when its layer changes, while a drag of it goes on, and when its layer is
/// selected or let go; and not when another layer changes.
class LayerRow extends StatefulWidget {
  /// The row of [layer], the [index]th of the list it is in.
  const LayerRow({
    super.key,
    required this.scope,
    required this.layer,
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
  late DocumentSlice<LayerState> _slice = _scope.row(widget.layer);
  late final Derived<SelectionState, bool> _selected =
      Derived<SelectionState, bool>(
        _scope.document.selection,
        (SelectionState? held) =>
            held?.active.layers.contains(widget.layer) ?? false,
      );

  /// The finger that drags the bar, while one does.
  _Finger? _finger;

  /// The last drag of the row, which shows a value until the document has read what it did.
  _Drag? _drag;

  @override
  void didUpdateWidget(LayerRow old) {
    super.didUpdateWidget(old);
    // The engine gives the id of a layer that is gone to the next one it makes, and the row may
    // not have left the list in between: the slice of the one that is gone has closed for good.
    if (_slice.isClosed) _slice = _scope.row(widget.layer);
  }

  @override
  void dispose() {
    // A drag whose finger has been lifted ends by itself, with its last value sent.
    if (_drag?.gesture case final gesture? when gesture.isLive) {
      gesture.dispose();
    }
    _selected.dispose();
    super.dispose();
  }

  void _down(_Grab grab) {
    if (!_scope.isDragging) _finger = _Finger(grab);
  }

  void _move(_Grab grab, double pixels) {
    final _Finger? finger = _finger;
    if (finger == null || finger.grab != grab) return;
    finger.seconds += widget.scale.secondsAt(pixels);
    // A finger that comes down before the drag before it has ended makes its own once it has.
    (finger.drag ??= _begin(grab))?.gesture.update(finger.seconds);
  }

  _Drag? _begin(_Grab grab) {
    final LayerState? origin = _slice.value;
    if (origin == null || !_scope.isFree) return null;
    final begin = switch (grab) {
      _Grab.move => _scope.timeline.beginMove,
      _Grab.trimIn => _scope.timeline.beginTrimIn,
      _Grab.trimOut => _scope.timeline.beginTrimOut,
    };
    final DocumentGesture<double> gesture = begin(
      composition: _scope.composition,
      layers: <int>[widget.layer],
      frameRate: widget.frameRate,
    );
    // The gesture ends when the engine refuses a call of it, wherever the finger is then: the
    // refusal is told when it comes, and not when the finger is lifted.
    final void Function(CraftException failure) report = _scope.report;
    gesture.error.addListener(() {
      if (gesture.error.value case final CraftException failure) {
        report(failure);
      }
    });
    _scope.begin(gesture);
    final _Drag drag = (grab: grab, gesture: gesture, origin: origin);
    setState(() => _drag = drag);
    return drag;
  }

  /// Ends what the finger at [grab] does, as [how] says: a drag the engine's refusal has ended has
  /// ended already, and has told it.
  Future<void> _lift(
    _Grab grab,
    Future<void> Function(DocumentGesture<double> gesture) how,
  ) async {
    final _Finger? finger = _finger;
    if (finger == null || finger.grab != grab) return;
    _finger = null;
    if (finger.drag?.gesture case final gesture? when gesture.isLive) {
      try {
        await how(gesture);
      } on CraftException {
        // The gesture's `error` has told it.
      }
    }
  }

  void _select() => unawaited(
    _scope.run(
      () => _scope.document.engine.layer.select(layers: <int>[widget.layer]),
    ),
  );

  /// Makes [call], a move or a trim of the layer, with the time the playhead is at.
  VoidCallback _atPlayhead(Future<void> Function(double seconds) call) =>
      () => unawaited(_scope.run(() => call(_scope.playhead.value)));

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
    child: ReorderableDelayedDragStartListener(
      index: widget.index,
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: Icon(Icons.drag_handle, semanticLabel: 'Reorder $name'),
      ),
    ),
  );

  Widget _bar(BuildContext context, LayerState layer) {
    // While a drag shows a value the layer is as it was when the drag began, and the value is the
    // whole of the drag so far: the slice may hold some of it already.
    final _Drag? drag = _drag;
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
                  (double seconds) => _scope.timeline.move(
                    composition: _scope.composition,
                    layers: <int>[widget.layer],
                    by: seconds - layer.inPoint,
                  ),
                ),
                const CustomSemanticsAction(
                  label: 'Trim the start to the playhead',
                ): _atPlayhead(
                  (double seconds) => _scope.timeline.trim(
                    composition: _scope.composition,
                    layers: <int>[widget.layer],
                    inPoint: seconds,
                  ),
                ),
                const CustomSemanticsAction(
                  label: 'Trim the end to the playhead',
                ): _atPlayhead(
                  (double seconds) => _scope.timeline.trim(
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
    // The system takes the touch away for a call or the app's going to the background, which a
    // recognizer that has started tells as the drag's end.
    child: Listener(
      onPointerCancel: (_) => unawaited(
        _lift(grab, (DocumentGesture<double> gesture) => gesture.cancel()),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // A drag told to a screen reader as a scroll would name no place: the bar's own semantics
        // are what it moves and trims the layer by.
        excludeFromSemantics: true,
        // A drag measures from where the finger came down, so that what the finger crossed before
        // the drag was told is not lost. It adds up what the finger moves by, since a second finger
        // on the bar is elsewhere.
        dragStartBehavior: DragStartBehavior.down,
        onTap: _select,
        onHorizontalDragStart: (_) => _down(grab),
        onHorizontalDragUpdate: (DragUpdateDetails details) =>
            _move(grab, details.delta.dx),
        onHorizontalDragEnd: (_) => unawaited(
          _lift(grab, (DocumentGesture<double> gesture) => gesture.end()),
        ),
        child: child,
      ),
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
