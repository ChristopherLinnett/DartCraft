import 'dart:math';

/// The least a place that a finger is put on measures.
const double fingerSize = 48;

/// The least of a layer's bar that a row shows, however short the layer is and wherever it lies.
const double leastBar = 4;

/// Where a layer's bar lies along its row, and the three places a finger takes it by: one that
/// moves the layer and one at each end that trims it, in pixels from the row's start.
///
/// The bar lies where the layer does, and one wholly outside the row leaves a line at the row's
/// end it is beyond, so that a layer moved past the composition's end can be taken back.
///
/// The place that moves is a finger wide at least, however short the layer is, and never without
/// the bar. Those that trim are a finger wide each, half of it beside the bar: more of it where the
/// bar is too short to give the half, and less where the row ends. A short bar at the row's end
/// leaves its trim there less than a finger, and one shorter than a finger none: a zoom makes it
/// longer.
final class BarPlaces {
  const BarPlaces._({
    required this.left,
    required this.right,
    required this.moveFrom,
    required this.moveTo,
    required this.row,
  });

  /// The places of a bar from [start] to [end] on a row [row] wide.
  factory BarPlaces({
    required double start,
    required double end,
    required double row,
  }) {
    final double left = min(start, row - leastBar);
    final double right = max(max(end, leastBar), left + leastBar);
    // Of the bar, what is on the row.
    final double from = max(left, 0);
    final double to = min(right, row);
    // How much of it each trim takes: half a finger, and what the row has no room for outside.
    final double inside = fingerSize - min(from, fingerSize / 2);
    final double outside = fingerSize - min(row - to, fingerSize / 2);
    final double room = max(to - from - fingerSize, 0);
    final double share = min(room / (inside + outside), 1);
    double moveFrom = from + inside * share;
    double moveTo = to - outside * share;
    if (to - from < fingerSize) {
      moveFrom = ((from + to - fingerSize) / 2).clamp(
        0,
        max(row - fingerSize, 0),
      );
      moveTo = min(moveFrom + fingerSize, row);
    }
    return BarPlaces._(
      left: left,
      right: right,
      moveFrom: moveFrom,
      moveTo: moveTo,
      row: row,
    );
  }

  /// Where the bar starts and where it stops, which may be off the row.
  final double left, right;

  /// The place that moves the layer.
  final double moveFrom, moveTo;

  /// How wide the row is.
  final double row;

  /// Where the place that trims the layer's start begins: it ends at [moveFrom].
  double get trimInFrom => max(moveFrom - fingerSize, 0);

  /// Where the place that trims the layer's end ends: it begins at [moveTo].
  double get trimOutTo => min(moveTo + fingerSize, row);
}
