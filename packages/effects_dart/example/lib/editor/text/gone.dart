/// What a call would have named is not there any more, so the call was not made.
final class Gone implements Exception {
  /// What [words] say is gone.
  const Gone(this.words);

  /// What is gone, as it is told.
  final String words;

  @override
  String toString() => words;
}

/// What an ended document is owed nothing of: what it answers is what it heard while it lived,
/// and the project its engine held is closed.
const Gone projectClosed = Gone('the project has been closed');
