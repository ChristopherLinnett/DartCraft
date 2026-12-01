/// What a call would have named is not there any more, so the call was not made.
final class Gone implements Exception {
  /// What [words] say is gone.
  const Gone(this.words);

  /// What is gone, as it is told.
  final String words;

  @override
  String toString() => words;
}
