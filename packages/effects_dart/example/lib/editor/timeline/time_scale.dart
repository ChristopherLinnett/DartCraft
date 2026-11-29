import 'dart:math';

import 'package:flutter/foundation.dart';

import 'bar_places.dart';

/// How seconds of a composition's time lay out along a row: so many pixels to a second.
@immutable
final class TimeScale {
  /// A scale of [pixelsPerSecond], a number above 0.
  const TimeScale(this.pixelsPerSecond) : assert(pixelsPerSecond > 0);

  /// The scale that lays [seconds] out over [pixels], zoomed in [zoom] times.
  factory TimeScale.fitting({
    required double pixels,
    required double seconds,
    double zoom = 1,
  }) => TimeScale(pixels / seconds * zoom);

  /// The most a scale that lays [frames] out over [pixels] is zoomed in: until a frame is as wide
  /// as a finger, so that a layer can be put to the frame however long the composition is.
  static double mostZoom({required double pixels, required double frames}) =>
      max(fingerSize * frames / pixels, 1);

  /// How far a second reaches.
  final double pixelsPerSecond;

  /// Where [seconds] is, in pixels from the start of the composition.
  double xOf(double seconds) => seconds * pixelsPerSecond;

  /// The time at [x] pixels from the start of the composition, in seconds.
  double secondsAt(double x) => x / pixelsPerSecond;

  /// The gap between two marks of a ruler, in seconds, that keeps marks at least [minGap] pixels
  /// apart: the smallest of 1, 2 and 5 times a power of ten, a fraction of a second too, that does.
  double markGap({double minGap = 64}) {
    final double wanted = minGap / pixelsPerSecond;
    final double decade = pow(10, (log(wanted) / ln10).floor()).toDouble();
    return <double>[1, 2, 5]
        .map((double step) => decade * step)
        .firstWhere((double gap) => gap >= wanted, orElse: () => decade * 10);
  }

  /// The label of the mark at [seconds] of a ruler whose marks are [gap] apart, with as many
  /// decimals as tell two marks apart.
  static String markLabel(double seconds, double gap) {
    final int decimals = max(-(log(gap) / ln10 + 1e-9).floor(), 0);
    return '${seconds.toStringAsFixed(decimals)} s';
  }

  @override
  bool operator ==(Object other) =>
      other is TimeScale && other.pixelsPerSecond == pixelsPerSecond;

  @override
  int get hashCode => pixelsPerSecond.hashCode;

  @override
  String toString() => 'TimeScale($pixelsPerSecond px/s)';
}
