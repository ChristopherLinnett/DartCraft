// What an engine's start did about the files a killed export left behind.

/// One path an engine's start did not delete, and why.
final class RecoveryNote {
  /// The note for [path], which was left as it was for [reason].
  const RecoveryNote({required this.path, required this.reason});

  /// The path, as text.
  final String path;

  /// Why the start did not delete it.
  final String reason;

  @override
  bool operator ==(Object other) =>
      other is RecoveryNote && other.path == path && other.reason == reason;

  @override
  int get hashCode => Object.hash(path, reason);

  @override
  String toString() => 'RecoveryNote(path: $path, reason: $reason)';
}

/// What an engine's start did about the files an export left behind when the system killed the app. The start has
/// done all of it by the time an engine is in hand: this only tells it back, and it never changes.
final class Recovery {
  /// A report of what the start [removed], [untouched], [refused] and [failed] to delete, and what it found of the
  /// [journal] files themselves.
  const Recovery({
    required this.removed,
    required this.untouched,
    required this.refused,
    required this.failed,
    required this.journal,
  });

  /// Listed files the killed exports wrote, now deleted, then the folders they made for them.
  final List<String> removed;

  /// Listed files still as they were because the export never reached them, and folders that hold something the
  /// export did not write.
  final List<String> untouched;

  /// Listed paths the start refused to touch, with why.
  final List<RecoveryNote> refused;

  /// Listed files and folders that could not be deleted, with why. They stay listed, so the next start tries again.
  final List<RecoveryNote> failed;

  /// What the start found about the journal files themselves.
  final List<String> journal;
}
