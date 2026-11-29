// Puts the parent's conformance corpus where the example's integration tests read it,
// `example/assets/conformance/`, which git ignores, so the corpus is never committed and the
// package never publishes it.
//
//   dart run tool/conformance_corpus.dart
//
// The corpus is the parent's own, and no copy of it is kept here. A built parent holds the
// libraries and what its scripts make, and none of the parent's source folders, so the corpus is read
// from the clone of the parent the gate's `parent build` keeps under the folder of built parents: out
// of git, as the pinned commit holds it, and never from the files that stand checked out there. That
// clone is one for every pin of the machine, so what stands in it is whatever commit was built last,
// and a parent that stands built is never checked out again. The pinned parent's commit is written
// beside the corpus, and the integration tests refuse a corpus that names another.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;

import '../example/integration_test/conformance/corpus_files.dart';
import 'put_tool.dart';

/// The parent's conformance corpus as the pinned commit holds it.
final class PinnedCorpus {
  const PinnedCorpus._(this.corpus, this.fixtures);

  /// Reads the corpus at the pin [pin] from the clone of the parent the folder of built parents
  /// [environment] names keeps ([ownedCheckoutIn]). Git is only asked: nothing of the clone changes.
  ///
  /// Throws a [PinRefusal] when [environment] names no folder of built parents, when that folder holds
  /// no clone of the parent or one without the pinned commit, each with the command that mends it,
  /// when the commit holds no corpus, and when a fixture of it is anything but a file.
  factory PinnedCorpus.read({
    required Parent pin,
    required Map<String, String> environment,
  }) {
    final String? parents = parentsFolder(environment);
    if (parents == null) throw const PinRefusal(parentsNotSet);
    final Directory clone = ownedCheckoutIn(parents, pin.repository);
    if (!clone.existsSync()) {
      throw PinRefusal(
        'the folder of built parents holds no clone of the parent in ${clone.path}, which '
        '$parentBuildCommand makes as it builds one; make it with: '
        'git clone ${pin.repository} "${clone.path}"',
      );
    }
    final _Commit commit = _Commit(clone, pin.commit);
    if (!commit.isThere) {
      throw PinRefusal(
        '${clone.path} holds no commit ${pin.commit}, which the repository pins; fetch it with: '
        'git -C "${clone.path}" fetch origin',
      );
    }
    const String file = '$parentCorpusFolder/$corpusFile';
    final Uint8List? corpus = commit.file(file);
    if (corpus == null) {
      throw PinRefusal(
        '${clone.path} holds no $file at the pinned commit ${pin.commit}',
      );
    }
    const String folder = '$parentCorpusFolder/$fixturesFolder';
    return PinnedCorpus._(corpus, <String, Uint8List>{
      for (final String path in commit.entriesOf(folder))
        p.posix.basename(path):
            commit.file(path) ??
            (throw PinRefusal(
              '$path is no file at the pinned commit ${pin.commit}: the fixtures of the corpus are '
              'the files of one folder',
            )),
    });
  }

  /// The corpus's own file.
  final Uint8List corpus;

  /// The files of the corpus's fixtures folder, by name.
  final Map<String, Uint8List> fixtures;
}

/// A commit of the clone in [clone], read out of git and never from what stands checked out there.
final class _Commit {
  const _Commit(this.clone, this.id);

  final Directory clone;
  final String id;

  /// Whether the clone holds the commit.
  bool get isThere => _git(<String>['cat-file', '-e', '$id^{commit}']) != null;

  /// The paths of what the folder [path] holds in the commit, from the repository's root.
  List<String> entriesOf(String path) => utf8
      .decode(
        _git(<String>['ls-tree', '-z', '--name-only', id, '$path/']) ??
            const <int>[],
      )
      .split('\u0000')
      .where((String entry) => entry.isNotEmpty)
      .toList();

  /// The bytes of the file [path] in the commit, or null when it holds none there: no entry, a folder,
  /// or a link, whose bytes would be the name of what it leads to.
  Uint8List? file(String path) {
    final Uint8List? mode = _git(<String>[
      'ls-tree',
      '--format=%(objectmode)',
      id,
      path,
    ]);
    if (mode == null || !utf8.decode(mode).startsWith('100')) return null;
    return _git(<String>['cat-file', 'blob', '$id:$path']);
  }

  /// What git answers to [arguments] in the clone, or null when it fails.
  Uint8List? _git(List<String> arguments) {
    final ProcessResult result = Process.runSync('git', <String>[
      '-C',
      clone.path,
      ...arguments,
    ], stdoutEncoding: null);
    return result.exitCode == 0
        ? Uint8List.fromList(result.stdout as List<int>)
        : null;
  }
}

/// Writes the corpus of the parent at the pin of [repository], as [environment] names the folder of
/// built parents, into the example of [package]: its file, the files of its fixtures folder, and the
/// file beside them that names the parent they were put there for, the last written and the first
/// removed, so a put that did not end leaves a corpus the tests refuse. What an earlier put left of a
/// fixture the parent no longer has is removed. Throws a [PinRefusal] where [PinnedCorpus.read] does,
/// and where the pin cannot be read, with what stands there as it was.
void putCorpus({
  required Directory repository,
  required Directory package,
  required Map<String, String> environment,
}) {
  final Parent pin = Parent.read(repository);
  final PinnedCorpus held = PinnedCorpus.read(
    pin: pin,
    environment: environment,
  );
  final String target = p.join(package.path, 'example', corpusFolder);
  final Directory fixtures = Directory(p.join(target, fixturesFolder))
    ..createSync(recursive: true);
  final File stamp = File(p.join(target, corpusStamp));
  for (final File old in <File>[
    stamp,
    for (final FileSystemEntity entry in fixtures.listSync())
      if (entry is File && p.basename(entry.path) != '.gitignore') entry,
  ]) {
    if (old.existsSync()) old.deleteSync();
  }
  File(p.join(target, corpusFile)).writeAsBytesSync(held.corpus);
  for (final MapEntry<String, Uint8List> fixture in held.fixtures.entries) {
    File(p.join(fixtures.path, fixture.key)).writeAsBytesSync(fixture.value);
  }
  writeStamp(pin, stamp.path);
}

void main(List<String> arguments) =>
    runPutTool('conformance_corpus', arguments, putCorpus);
