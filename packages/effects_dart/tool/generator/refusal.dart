/// What the generator refuses to write, in words that name what it found.
///
/// A refusal is the generator's own answer, never a crash: the entry point
/// prints it and exits with a failure, and nothing is written.
final class Refusal implements Exception {
  /// A refusal that says [message].
  const Refusal(this.message);

  /// What was found, naming it.
  final String message;

  @override
  String toString() => message;
}
