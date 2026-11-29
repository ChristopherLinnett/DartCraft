import 'dart:io';

import 'package:yaml/yaml.dart';

import 'gate.dart';
import 'gate_file.dart';

/// A point pana is allowed to lose, named as pana's own report names it.
final class PointAllowance {
  /// The allowance for losing [point] inside pana's [section], for [reason],
  /// and where [unpublished] names a package of the repository, only while
  /// that package is not on pub.dev.
  const PointAllowance({
    required this.section,
    required this.point,
    required this.reason,
    this.unpublished,
  });

  /// The id of pana's section the points are lost in.
  final String section;

  /// The name of the point within that section.
  final String point;

  /// Why the package cannot earn the points yet.
  final String reason;

  /// The package of the repository, one the scored package takes, whose
  /// absence from pub.dev is what the allowance depends on, or null for an
  /// allowance that depends on nothing the gate can ask. Once pub.dev holds
  /// that package at the version the repository gives it, the allowance
  /// applies no longer, so a release that publishes needs no edit of the gate
  /// file.
  final String? unpublished;
}

/// A hint of the publish dry run that is allowed, named by the first line pub
/// prints for it.
final class HintAllowance {
  /// The allowance for a hint whose first line is [hint] — where a `*` names
  /// any text within the line — for [reason].
  const HintAllowance({required this.hint, required this.reason});

  /// The first line of the hint, as pub prints it.
  final String hint;

  /// Why the dry run may give this hint.
  final String reason;
}

/// Everything the gate file allows, and everything wrong with what it says.
final class Allowances {
  /// The [points] pana may lose and the [hints] the dry run may give, each by
  /// the name of the package they are allowed to, beside the [problems] of
  /// the file.
  const Allowances({
    this.points = const {},
    this.hints = const {},
    this.problems = const [],
  });

  /// The points pana may lose, by package.
  final Map<String, List<PointAllowance>> points;

  /// The hints the dry run may give, by package.
  final Map<String, List<HintAllowance>> hints;

  /// What the file says that the gate cannot use, one line per problem, each
  /// naming the file.
  final List<String> problems;

  /// The points [package] may lose, none when the file names it not.
  List<PointAllowance> pointsOf(String package) => points[package] ?? const [];

  /// The hints [package] may give, none when the file names it not.
  List<HintAllowance> hintsOf(String package) => hints[package] ?? const [];
}

/// The section of the gate file that names the points pana may lose.
const panaSection = 'pana';

/// The section of the gate file that names the hints the dry run may give.
const publishSection = 'publish';

/// Reads the allowances of the repository at [root] from its [gateFile],
/// whose packages pub.dev may hold are the keys of [published], each with the
/// names of the packages it takes.
///
/// The allowances own two sections of the file, and leave every other section
/// to the part of the gate that owns it. A repository with no file names no
/// allowances, which is how it should start. A package named under either
/// section that the repository does not publish is a problem, since no run of
/// the gate would ever use its allowances or find them stale.
Future<Allowances> readAllowances(
  Directory root, {
  required Map<String, Iterable<String>> published,
}) async {
  final file = GateFile.read(root);
  if (file.problem != null) return Allowances(problems: [file.problem!]);
  final problems = <String>[];
  return Allowances(
    points: {
      for (final (name, listed) in _named(
        panaSection,
        file[panaSection],
        published.keys,
        problems,
      ))
        name: _points(name, listed, problems, published),
    },
    hints: {
      for (final (name, listed) in _named(
        publishSection,
        file[publishSection],
        published.keys,
        problems,
      ))
        name: _hints('$gateFile $publishSection: $name', listed, problems),
    },
    problems: problems,
  );
}

/// The allowances the stage called [stage] judges by, for the packages of
/// [gate] it publishes, or null when the gate file cannot be used, having
/// said every problem with it under the stage's name.
Future<Allowances?> allowancesFor(Gate gate, String stage) async {
  final allowances = await readAllowances(
    gate.root,
    published: {
      for (final package in gate.published)
        package.name: package.directDependencies.keys,
    },
  );
  for (final problem in allowances.problems) {
    gate.say('gate: $stage: $problem');
  }
  return allowances.problems.isEmpty ? allowances : null;
}

/// What a stage found, judged against the allowances that may name it.
///
/// Each allowance names one finding at most, so two findings alike need two
/// allowances. A finding no allowance names fails its stage, and so does an
/// allowance that names no finding: it is stale, and the file must not keep
/// it.
final class Judgement<F, A> {
  const Judgement._(this.allowed, this.unallowed, this.stale);

  /// Each finding an allowance names, with that allowance.
  final List<(F, A)> allowed;

  /// The findings no allowance names.
  final List<F> unallowed;

  /// The allowances that name no finding.
  final List<A> stale;

  /// Whether the stage may pass on what it found.
  bool get passes => unallowed.isEmpty && stale.isEmpty;
}

/// Judges what a stage [found] against its [allowances], an allowance naming
/// a finding when [names] says so; the first allowance that names a finding
/// is the one it takes.
Judgement<F, A> judge<F, A>(
  Iterable<F> found,
  Iterable<A> allowances,
  bool Function(F finding, A allowance) names,
) {
  final spare = [...allowances];
  final allowed = <(F, A)>[];
  final unallowed = <F>[];
  for (final finding in found) {
    final named = spare.indexWhere((allowance) => names(finding, allowance));
    if (named < 0) {
      unallowed.add(finding);
    } else {
      allowed.add((finding, spare.removeAt(named)));
    }
  }
  return Judgement._(allowed, unallowed, spare);
}

/// The packages one key of the file names, each with its list, or the
/// problems with the key when it holds no such mapping or names a package
/// the repository does not publish.
List<(String, Object?)> _named(
  String key,
  Object? listed,
  Iterable<String> published,
  List<String> problems,
) {
  if (listed == null) return const [];
  if (listed is! YamlMap) {
    problems.add('$gateFile $key: holds no mapping of package to list.');
    return const [];
  }
  final named = <(String, Object?)>[];
  for (final entry in listed.entries) {
    final name = '${entry.key}';
    if (!published.contains(name)) {
      problems.add(
        '$gateFile $key: $name is no package this repository publishes, so '
        'no run would use its allowances or find them stale: take them out.',
      );
      continue;
    }
    named.add((name, entry.value));
  }
  return named;
}

/// The points pana may lose of the package [name], or the problems with the
/// entry.
List<PointAllowance> _points(
  String name,
  Object? listed,
  List<String> problems,
  Map<String, Iterable<String>> published,
) {
  final where = '$gateFile $panaSection: $name:';
  final words = _entries(
    where,
    listed,
    problems,
    const ['section', 'point', 'reason'],
    optional: const ['unpublished'],
  );
  return [
    for (final entry in words)
      if (_depends(where, name, entry, published, problems))
        PointAllowance(
          section: entry['section']!,
          point: entry['point']!,
          reason: entry['reason']!,
          unpublished: entry['unpublished'],
        ),
  ];
}

/// Whether the package an allowance of the package [name] says it depends on,
/// if it says one, is a published package of this repository that [name]
/// takes. pub.dev can only be asked about a package whose version the
/// repository gives, and a point waits on no package but one pana resolves
/// [name] with: an allowance that names another would fall away on the wrong
/// day or never, and be the hand edit the word is meant to spare.
bool _depends(
  String where,
  String name,
  Map<String, String?> entry,
  Map<String, Iterable<String>> published,
  List<String> problems,
) {
  final named = entry['unpublished'];
  if (named == null) return true;
  final taken = [
    for (final package in published.keys)
      if (published[name]!.contains(package)) package,
  ];
  if (taken.contains(named)) return true;
  final why = published.containsKey(named)
      ? '$name does not take $named'
      : '$named is no package this repository publishes';
  final fix = taken.isEmpty
      ? '$name takes none, so take the word out'
      : 'name one of ${taken.join(', ')}';
  problems.add(
    '$where the allowance for ${entry['point']} depends on $named being '
    'unpublished, and $why: $fix.',
  );
  return false;
}

/// One package's hints the dry run may give, or the problems with the entry.
List<HintAllowance> _hints(
  String where,
  Object? listed,
  List<String> problems,
) {
  final words = _entries('$where:', listed, problems, const ['hint', 'reason']);
  return [
    for (final entry in words)
      HintAllowance(hint: entry['hint']!, reason: entry['reason']!),
  ];
}

/// The mappings of one list, each holding a word for every name it must, or
/// the problems found on the way.
List<Map<String, String?>> _entries(
  String where,
  Object? listed,
  List<String> problems,
  List<String> names, {
  List<String> optional = const [],
}) {
  if (listed == null) return const [];
  if (listed is! YamlList) {
    problems.add('$where holds no list of allowances.');
    return const [];
  }
  final entries = <Map<String, String?>>[];
  for (final (number, entry) in listed.indexed) {
    final each = '$where entry ${number + 1}';
    if (entry is! YamlMap) {
      problems.add('$each is no mapping of ${names.join(', ')} and a reason.');
      continue;
    }
    final extra = [
      for (final key in entry.keys)
        if (!names.contains('$key') && !optional.contains('$key')) '$key',
    ];
    if (extra.isNotEmpty) {
      problems.add('$each says ${extra.join(', ')}, which it does not need.');
      continue;
    }
    final words = {
      for (final name in names)
        name:
            entry[name] is String && (entry[name]! as String).trim().isNotEmpty
            ? (entry[name]! as String).trim()
            : null,
    };
    if (words.values.any((word) => word == null)) {
      problems.add('$each does not word its ${names.join(', ')} well.');
      continue;
    }
    // An optional word is left out, or worded as any other is.
    final spoken = [
      for (final name in optional)
        if (entry.containsKey(name)) name,
    ];
    var wellWorded = true;
    for (final name in spoken) {
      final word = entry[name];
      if (word is String && word.trim().isNotEmpty) {
        words[name] = word.trim();
      } else {
        problems.add('$each does not word its $name well.');
        wellWorded = false;
      }
    }
    if (wellWorded) entries.add(words);
  }
  return entries;
}

final _hintSection = RegExp(
  r'^Package validation found the following (?:\d+ )?hints?:$',
);

/// The line the dry run ends with, counting what it found:
/// `Package has 0 warnings and 1 hint.`, the hints left out when there are
/// none.
final _dryRunCount = RegExp(
  r'^Package has \d+ warnings?(?: and (\d+) hints?)?\.$',
);

/// Every hint the dry run's [output] holds, as pub printed them, bullet off
/// and indentation kept off, in the order pub gave them.
///
/// pub prints its hints as one block per hint: a first line after a bullet,
/// and indented lines after it, blank lines between the blocks and the
/// section ending with its own words after the last.
List<String> dryRunHints(String output) {
  final lines = output.split('\n');
  var start = -1;
  for (var line = 0; line < lines.length; line++) {
    if (_hintSection.hasMatch(lines[line])) {
      start = line;
      break;
    }
  }
  if (start < 0) return const [];
  final hints = <String>[];
  var block = <String>[];
  var open = false;
  void flush() {
    if (block.isNotEmpty) hints.add(block.join('\n'));
    block = [];
    open = false;
  }

  for (final line in lines.sublist(start + 1)) {
    if (line.isEmpty) {
      flush();
    } else if (line.startsWith('* ')) {
      flush();
      block.add(line.substring(2));
      open = true;
    } else if (open && line.startsWith('  ')) {
      block.add(line.substring(2));
    } else {
      break;
    }
  }
  flush();
  return hints;
}

/// How many hints the dry run's [output] counts in its last line, or null
/// when it prints no count the gate can read.
///
/// pub prints its hints as words with no structure of their own, so the
/// stage holds what [dryRunHints] reads to pub's own count: words pub
/// changes make the two disagree, and the stage fails rather than let a hint
/// pass unread.
int? dryRunHintCount(String output) {
  int? counted;
  for (final line in output.split('\n')) {
    final found = _dryRunCount.firstMatch(line.trim());
    if (found != null) counted = int.parse(found.group(1) ?? '0');
  }
  return counted;
}

/// The line a hint is named by: the first of the lines pub prints for it.
String hintFirstLine(String hint) => hint.split('\n').first;

/// Whether the hint whose first line is [line] is what the allowance [name]
/// names. A `*` in a name stands for any text within the line, for the words
/// of a hint that name a file whose way differs from one run to the next.
bool hintMatches(String line, String name) {
  if (!name.contains('*')) return line == name;
  final pattern = name.split('*').map(RegExp.escape).join('.*');
  return RegExp('^$pattern\$').hasMatch(line);
}
