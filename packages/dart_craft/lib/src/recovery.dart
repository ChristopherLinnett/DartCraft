// What an engine's start did about the files a killed export left behind.

import 'generated/bridge.g.dart';
import 'own_words.dart';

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

  /// Listed files the killed exports wrote, now deleted, then the exports' own folders, with all they held, then the
  /// folders made for the files.
  final List<String> removed;

  /// Listed files that stay: one the export never reached, and one at an output where an earlier file stood, whether
  /// that file is there still or the finished new one. And folders made for the files that hold something the export
  /// did not write.
  final List<String> untouched;

  /// Listed paths the start refused to touch, with why.
  final List<RecoveryNote> refused;

  /// Listed files and folders that could not be deleted, with why. They stay listed, so the next start tries again.
  final List<RecoveryNote> failed;

  /// What the start found about the journal files themselves.
  final List<String> journal;
}

/// The report that crossed as [tree], the JSON of its five lists, each note an object of `path` and `reason`, in place
/// of the lists of [message], which are then empty.
///
/// Throws an [InternalErrorException] for anything else: nothing that crosses the bridge is trusted to have the shape
/// Dart expects.
Recovery carriedRecovery(RecoveryMessage message, Object? tree) {
  Never refused() => throw ownWords(
    'the bridge answered a recovery report this version cannot read',
  );
  final listsEmpty =
      message.removed.isEmpty &&
      message.untouched.isEmpty &&
      message.refused.isEmpty &&
      message.failed.isEmpty &&
      message.journal.isEmpty;
  if (!listsEmpty || tree is! Map<String, Object?>) {
    refused();
  }
  List<String> texts(String name) {
    final list = tree[name];
    if (list is! List<Object?> || list.any((text) => text is! String)) {
      refused();
    }
    return List<String>.unmodifiable(list.cast<String>());
  }

  List<RecoveryNote> notes(String name) {
    final list = tree[name];
    if (list is! List<Object?>) {
      refused();
    }
    return List<RecoveryNote>.unmodifiable(
      list.map((note) {
        if (note is! Map<String, Object?>) {
          refused();
        }
        final path = note['path'];
        final reason = note['reason'];
        if (path is! String || reason is! String) {
          refused();
        }
        return RecoveryNote(path: path, reason: reason);
      }),
    );
  }

  return Recovery(
    removed: texts('removed'),
    untouched: texts('untouched'),
    refused: notes('refused'),
    failed: notes('failed'),
    journal: texts('journal'),
  );
}
