// A library whose docs name an issue in each way GitHub links one, beside an engine's path that names none: the
// test of what the package's docs name reads this one to show that it would find them.

/// A library that waits on #5.
library;

/// Waits on parent#12 and on #34.
class Waiting {
  /// Counted once owner/name#56 is merged.
  int counted = 0;

  /// The engine's path `effects/#1/blurriness`, which names no issue.
  void path() {}
}
