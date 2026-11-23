// How far a call that reports progress has got, as one report of it.

/// One report of how far a call that tells its progress has got: `done` of `total`, in the units
/// that call counts in — the frames of an export — and the seconds left when the engine can say,
/// and `null` while it cannot.
final class Progress {
  /// A report of [done] of [total], with [secondsLeft] only when the engine can estimate them.
  const Progress({required this.done, required this.total, this.secondsLeft});

  /// How much has been done, in the units the call counts in.
  final int done;

  /// How much there is to do, in the same units.
  final int total;

  /// The seconds left as the engine estimates them, and `null` while it cannot say.
  final double? secondsLeft;

  @override
  bool operator ==(Object other) =>
      other is Progress &&
      other.done == done &&
      other.total == total &&
      other.secondsLeft == secondsLeft;

  @override
  int get hashCode => Object.hash(done, total, secondsLeft);

  @override
  String toString() =>
      'Progress(done: $done, total: $total, secondsLeft: $secondsLeft)';
}
