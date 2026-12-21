/// The one place a repository's recordings of the engine are named and made
/// again.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'gate_file.dart';
import 'generators.dart';
import 'registry_section.dart';
import 'shell.dart';

/// The section of the [gateFile] a plugin registers how its recordings are
/// made in: the replies of the engine's own command line that its tests read
/// instead of an engine. A repository whose gate file holds no such section
/// has no recordings, and a move of its pin makes none again.
///
/// It is one list, one entry per set of recordings:
///
/// ```yaml
/// recordings:
///   - name: engine-sessions
///     folder: packages/my_plugin/test/fixtures
///     command: [dart, run, packages/my_plugin/tool/record.dart]
/// ```
///
/// A set is a [Recording.name], the `folder` its files live in, and the
/// [Recording.command] that makes them again from the engine's command line.
/// The command is a list of the words to run, never a shell string. A move of
/// the pin that changes the engine commit (the `pin` of the parent's API
/// surface) runs it in the repository's root before the generators and the
/// gate, since a generator may read the recordings, with the folder of the
/// built parent of the new pin as the argument before the last and the
/// absolute path of the folder to write as the last, for each set that does
/// not stand at the new engine ([Recording.notMadeFrom]). The programs it
/// makes them with, the engine's command line and the host command line of
/// the SDKs' answers, are the built parent's own ([builtParentRecordingParts]),
/// which the command finds through `Parent.madePart`, so no command holds a
/// path of the parent. A move that keeps the engine commit runs none: the
/// recordings are still the engine's.
const recordingsSection = 'recordings';

/// The file a set's command writes in the set's folder last, once every
/// other file of the set is whole: a JSON object whose [recordingEngineKey]
/// names the commit of the engine the set was made from. So a set whose
/// index names an engine was made whole from it, and one its command left
/// half made still names the engine it was made from before.
const recordingIndex = 'index.json';

/// The key of a set's [recordingIndex] that names the commit of the engine
/// the set was made from.
const recordingEngineKey = 'engine';

/// One set of recordings of a repository's registry.
final class Recording {
  /// The set [name], whose files lie in the folder at [path] and are made
  /// again by [command].
  const Recording({
    required this.name,
    required this.path,
    required this.command,
  });

  /// What every message calls this set by.
  final String name;

  /// The folder its files live in, by its path from the repository's root.
  final String path;

  /// The words to run, to which the gate hands the built parent and the
  /// folder.
  final List<String> command;

  /// The set's [recordingIndex], by its path from the repository's root.
  String get index => p.posix.join(path, recordingIndex);

  /// Why this set, in the repository at [root], does not stand at the engine
  /// commit [engine], in words that name its [index], or null where it
  /// stands: where its index names [engine] under [recordingEngineKey]. An
  /// index that is missing, cannot be read, is no JSON object or names no
  /// engine as text names none.
  String? notMadeFrom(Directory root, String engine) {
    String? named;
    try {
      if (jsonDecode(File(p.join(root.path, index)).readAsStringSync()) case {
        recordingEngineKey: final String made,
      }) {
        named = made;
      }
    } on FormatException {
      // Not JSON: it names no engine.
    } on FileSystemException {
      // Not there, or not text: it names no engine.
    }
    if (named == engine) return null;
    final names = named == null
        ? 'no engine under `$recordingEngineKey`'
        : 'the engine $named';
    return '$index names $names, not $engine';
  }

  /// Makes this set again with [command], in [root], handed the folder of the
  /// built parent [parent], whose engine is the commit [engine], and the
  /// folder to write. Answers nothing when it ended well and the set stands
  /// at [engine] ([notMadeFrom]), and the words that say how it did not
  /// otherwise: a command that cannot start is one, never a crash, and so is
  /// one that ends well and leaves an index that does not name [engine],
  /// since such a set would never be seen to stand.
  Future<String?> record({
    required Directory root,
    required Shell shell,
    required Directory parent,
    required String engine,
  }) async {
    final int code;
    try {
      code = await shell.run(command.first, [
        ...command.skip(1),
        parent.path,
        Directory(p.join(root.path, path)).absolute.path,
      ], directory: root);
    } on ProcessException catch (error) {
      return '${command.join(' ')} could not start: ${error.message}';
    }
    if (code != 0) return '${command.join(' ')} failed with exit code $code';
    final unmade = notMadeFrom(root, engine);
    return unmade == null
        ? null
        : '${command.join(' ')} ended well, and $unmade';
  }
}

/// The recordings a repository registers, and what makes the registry unsafe
/// to run.
final class RecordingRegistry {
  /// The registry of [recordings], or of nothing, holding [problems].
  const RecordingRegistry({
    this.recordings = const [],
    this.problems = const [],
  });

  /// Reads the registry of the repository at [root] from the
  /// [recordingsSection] of its [gateFile], and leaves every other section to
  /// the part of the gate that owns it. A repository whose gate file names no
  /// recordings registers none, and nothing against it.
  factory RecordingRegistry.read(Directory root) {
    final recordings = <Recording>[];
    final problems = readRegistrySection(
      root,
      section: recordingsSection,
      kind: 'recording',
      shape: 'a name, a folder and a command',
      keys: _keys,
      verb: 'makes',
      each: (entry, problems) {
        final folder = _folderOf(
          entry.label,
          entry.fields['folder'],
          root,
          problems,
        );
        final command = entry.command(problems);
        if (entry.name case final name?
            when folder != null && command != null) {
          if (recordings.any((other) => other.name == name)) {
            problems.add('$name: a second recording of that name');
          }
          recordings.add(Recording(name: name, path: folder, command: command));
        }
      },
    );
    return RecordingRegistry(recordings: recordings, problems: problems);
  }

  /// The keys one entry of the registry holds.
  static const _keys = {'name', 'folder', 'command'};

  /// The sets the registry holds.
  final List<Recording> recordings;

  /// What makes the registry unsafe to run, one line each, said before
  /// anything of it runs.
  final List<String> problems;

  /// Whether the registry may be run at all.
  bool get isSound => problems.isEmpty;
}

/// The folder [named] says a set lives in, in its normal spelling, or null
/// with the line that says why it names none added to [problems]. It is a place
/// the way a generator's is ([placeOf]), and lies in no folder named
/// [generatedFolder], where only a generator writes.
String? _folderOf(
  String label,
  Object? named,
  Directory root,
  List<String> problems,
) {
  if (named == null) {
    problems.add('$label: it names no folder its files live in');
    return null;
  }
  final (:path, :wrong) = placeOf(named, root);
  if (path == null) {
    problems.add('$label: its folder `$named` $wrong');
    return null;
  }
  if (inGeneratedFolder(p.posix.join(path, 'x'))) {
    problems.add(
      '$label: its folder `$named` lies in a folder named '
      '`$generatedFolder`, which only a generator writes',
    );
    return null;
  }
  return path;
}
