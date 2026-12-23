// Where the engine puts a time it is given: on a frame of the composition. Held once for the
// stand-ins of the engine that answer a write of a time.

/// The time of the frame nearest [seconds], of [frameRate] frames a second.
double nearestFrame(double seconds, {required double frameRate}) =>
    (seconds * frameRate).round() / frameRate;

/// Where the playhead stands after `time.set` of [seconds], in a composition of [frameRate] frames
/// a second and [duration] seconds: on the nearest frame, and never before the first or past the
/// last, measured.
double playheadPutAt(
  double seconds, {
  required double frameRate,
  required double duration,
}) => nearestFrame(
  seconds.clamp(0, duration - 1 / frameRate).toDouble(),
  frameRate: frameRate,
);
