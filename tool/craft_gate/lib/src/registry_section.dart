/// The one reader of a section of the gate file that registers a list of
/// named entries, each run by a command: the shape the registries of
/// generators and of recordings share.
library;

import 'dart:io';

import 'package:yaml/yaml.dart';

import 'gate_file.dart';

/// One entry of a registry section that is a mapping: its [fields], the
/// [name] it gives, when it gives one, and the [label] every line about it
/// calls it by.
final class RegistryEntry {
  const RegistryEntry._({
    required this.fields,
    required this.name,
    required this.label,
    required this._verb,
  });

  /// The entry as the gate file writes it.
  final YamlMap fields;

  /// The name it gives, or null when it gives none, which is refused.
  final String? name;

  /// Its name, or its kind and place in the list when it gives none.
  final String label;

  /// What the command does to the entry's files, in the line that says it
  /// names none.
  final String _verb;

  /// The command the entry names, when it names a list of the words to run,
  /// or null with the line that says why it names none added to [problems].
  /// One string is refused, however it would be read: nothing the gate runs
  /// goes through a shell.
  List<String>? command(List<String> problems) {
    final Object? named = fields['command'];
    if (named is YamlList &&
        named.isNotEmpty &&
        named.every((Object? word) => word is String && word.isNotEmpty)) {
      return [for (final Object? word in named) word as String];
    }
    problems.add(
      named == null
          ? '$label: it names no command that $_verb it'
          : '$label: its command is no list of the words to run',
    );
    return null;
  }
}

/// Reads the [section] of the [gateFile] of the repository at [root] as the
/// list of entries of a registry of [kind] (`generator`), and answers what
/// makes the registry unsafe to run, one line each, in the order the entries
/// come.
///
/// A gate file that cannot be read is the one line its reader gives; a
/// section that is absent registers nothing, and nothing against it; one that
/// is no list is refused whole. Each entry that is a mapping is handed to
/// [each], with the list its own lines go into, once what every registry
/// holds of an entry is weighed: it gives a name, and holds no key but
/// [keys]. An entry that is no mapping is no [kind] of [shape] (`a name, what
/// it owns and a command`), and [verb] is what the command does to it, in
/// the line that says it names none. [after] adds what is wrong between the
/// entries, once each has been read. Every line about the entries says where
/// they are first.
List<String> readRegistrySection(
  Directory root, {
  required String section,
  required String kind,
  required String shape,
  required Set<String> keys,
  required String verb,
  required void Function(RegistryEntry entry, List<String> problems) each,
  void Function(List<String> problems)? after,
}) {
  final gate = GateFile.read(root);
  if (gate.problem case final problem?) return [problem];
  final where = '$gateFile $section:';
  final Object? entries = gate[section];
  if (entries == null) return const [];
  if (entries is! YamlList) return ['$where holds no list of ${kind}s'];
  final problems = <String>[];
  for (var place = 0; place < entries.length; place++) {
    final Object? entry = entries[place];
    final Object? named = entry is YamlMap ? entry['name'] : null;
    final name = named is String && named.isNotEmpty ? named : null;
    final label = name ?? '$kind ${place + 1}';
    if (entry is! YamlMap) {
      problems.add('$label: it is no $kind of $shape');
      continue;
    }
    if (name == null) problems.add('$label: it names no name');
    for (final Object? key in entry.keys) {
      if (key is! String || !keys.contains(key)) {
        problems.add('$label: no key of a $kind is called `$key`');
      }
    }
    each(
      RegistryEntry._(fields: entry, name: name, label: label, verb: verb),
      problems,
    );
  }
  after?.call(problems);
  return [for (final problem in problems) '$where $problem'];
}
