import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'allowances.dart';
import 'generators.dart';
import 'recordings.dart';

/// The one file a repository configures its gate in, by its path from the
/// root.
///
/// It is one mapping, and each of its top-level keys is the section of one
/// part of the gate, which reads its own section and leaves every other to the
/// part that owns it: [generatorsSection], [panaSection], [publishSection]
/// and [recordingsSection] are the sections there are, and a key that is none of
/// them is refused, so a misspelt section fails the gate and is never ignored
/// as a section of some part not yet written. A repository without the file
/// configures nothing, so its gate holds every stage to its strictest. It
/// lives under `tool/` because a published package needs none of it: it
/// speaks only to the people working on a repository.
const gateFile = 'tool/gate.yaml';

/// Every section the [gateFile] may hold, each named by the constant of the
/// part of the gate that reads it: the one list, so a part that adds a section
/// adds it here, and a key outside it is a mistake.
const gateSections = [
  generatorsSection,
  panaSection,
  publishSection,
  recordingsSection,
];

/// What a repository's [gateFile] holds, read the one way every part of the
/// gate reads it.
final class GateFile {
  const GateFile._(this._sections, this.problem);

  /// Reads the [gateFile] of the repository at [root]. A repository with no
  /// such file, or one that holds nothing, has every section empty; one that
  /// cannot be read, holds no mapping, or holds a key that is no section,
  /// answers its [problem].
  factory GateFile.read(Directory root) {
    final file = File(p.join(root.path, gateFile));
    if (!file.existsSync()) return const GateFile._(null, null);
    final Object? tree;
    try {
      tree = loadYaml(file.readAsStringSync(), sourceUrl: file.uri);
    } on FormatException catch (error) {
      return GateFile._(null, '$gateFile does not parse: ${error.message}');
    } on FileSystemException catch (error) {
      return GateFile._(null, '$gateFile cannot be read: ${error.message}');
    }
    if (tree == null) return const GateFile._(null, null);
    if (tree is! YamlMap) {
      return const GateFile._(
        null,
        "$gateFile holds no mapping of the gate's sections",
      );
    }
    for (final key in tree.keys) {
      if (!gateSections.contains(key)) {
        return GateFile._(
          null,
          '$gateFile holds no section called $key: its sections are '
          '${gateSections.join(', ')}',
        );
      }
    }
    return GateFile._(tree, null);
  }

  final YamlMap? _sections;

  /// Why the file cannot be read, one line naming it, or null when it can.
  final String? problem;

  /// What the file holds under its top-level key [section], or null when it
  /// holds nothing there.
  Object? operator [](String section) => _sections?[section];
}
