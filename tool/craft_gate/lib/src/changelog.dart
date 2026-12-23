import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';

import 'gate.dart';
import 'packages.dart';

/// The file a published package's changelog is, beside its manifest.
const changelogFile = 'CHANGELOG.md';

/// The line that opens the section a changelog holds of [version]: what a
/// move of the pin writes, and what every reader of a changelog here reads.
String sectionHeading(String version) => '## $version';

/// A section's heading, wherever one stands in a changelog, with what it
/// names.
final _heading = RegExp('^${sectionHeading('(.*)')}\$', multiLine: true);

/// The changelog [text] with [entry], a section of its own form, before the
/// section of the earliest release it names: the newest entry stands first.
String changelogWith(String text, String entry) {
  final first = _heading.firstMatch(text);
  if (first == null) {
    return '${text.trimRight()}\n\n$entry';
  }
  return '${text.substring(0, first.start)}$entry\n${text.substring(first.start)}';
}

/// What the heading of the first section of the changelog [text] names, the
/// newest version it tells of, or null when it has no section.
String? newestSection(String text) => _sectionNamed(text);

/// What the first heading in [text] names, or null where none stands in it.
String? _sectionNamed(String text) =>
    _heading.firstMatch(text)?.group(1)?.trim();

/// The `main` of this repository, as a clone of it keeps what it last fetched:
/// what a branch is read against.
const _main = 'refs/remotes/origin/main';

/// Whether every line the change under the gate adds to a published package's
/// changelog stands in the section of the version the package declares, which
/// pub does not ask: only that the file names that version somewhere.
///
/// Every package takes the next change in the version its manifest declares,
/// so a line in the section of an earlier version tells an app of something
/// that version does not hold. Such a line is refused, with its file, its
/// number and the section it belongs in. Git says which lines are added, by
/// its own diff of the tree against where the change left `main` ([_since]),
/// so an entry that `main` itself holds in the wrong place is not laid to
/// every branch cut after it.
///
/// Three kinds of line stand elsewhere rightly:
///
/// - One in the section of a version the change itself raised the package
///   through: a branch that moves the pin twice raises it twice, and each
///   move's entry is of its own version.
/// - One taken word for word from another section, since putting an entry
///   right adds it to an older section when the version it was part of is not
///   the newest. Out of the section of the version `main` declares it moves
///   to a later one only: what `main` holds there, it took in that version.
/// - One in the place of a line of the same section, since a sentence of an
///   older version that is found untrue is put right where an app reads it.
///   Git does not tell a mended word from a new entry written over an old
///   one, so only as many lines as the section gives up in that place pass.
///
/// Whether a line of the last two kinds is right is for whoever reviews the
/// change, so each is said, and none passes in silence. So is what the change
/// was read against; and where that cannot be told the answer is no.
Future<bool> changelogsStand(Gate gate) async {
  final changelogs = {
    for (final package in gate.published)
      if (File(p.join(package.directory.path, changelogFile)) case final file
          when file.existsSync())
        file: package,
  };
  if (changelogs.isEmpty) return true;
  try {
    final (:commit, :words) = await _since(gate);
    gate.say('gate: publish: $words');
    if (commit == null) return true;
    var passed = true;
    for (final MapEntry(key: file, value: package) in changelogs.entries) {
      if (!await _stands(gate, package, file, commit)) passed = false;
    }
    return passed;
  } on _Untold catch (untold) {
    gate.say(
      'gate: publish: what this change adds to a changelog cannot be told: '
      '${untold.why}',
    );
    return false;
  }
}

/// Git could not answer what the change adds.
final class _Untold implements Exception {
  _Untold(this.why);

  /// Why, with what mends it where something does.
  final String why;
}

/// What git prints for [arguments] in the repository, which it answers in
/// every repository whose commits it can read.
Future<String> _git(Gate gate, List<String> arguments) async =>
    await gate.shell.read('git', arguments, directory: gate.root) ??
    (throw _Untold('git ${arguments.join(' ')} did not answer'));

/// The commit [name] names in this clone, or null where it holds none.
Future<String?> _commitOf(Gate gate, String name) async =>
    (await gate.shell.read('git', [
      'rev-parse',
      '--verify',
      '--quiet',
      '$name^{commit}',
    ], directory: gate.root))?.trim();

/// What to add to a refusal in a clone that holds only the newest commits, and
/// nothing in one that holds them all.
Future<String> _ifShallow(Gate gate) async =>
    (await _git(gate, ['rev-parse', '--is-shallow-repository'])).trim() ==
        'true'
    ? ': this clone holds only the newest commits: git fetch --unshallow'
    : '';

/// The commit the tree is read against, and the words that say which it is.
///
/// For a branch, its commits and what is not committed yet alike, that is the
/// commit where it left `main`. `main` itself left nowhere: there, HEAD being
/// a commit of it with no change made since, the last commit is what is read,
/// against the one before it. That is where an entry shows that was right on
/// its branch and wrong once merged, the pin having moved on `main`
/// meanwhile. The first commit of all has none before it, and the null then
/// answered says that no changelog held a line for it to add to.
Future<({String? commit, String words})> _since(Gate gate) async {
  if (await _commitOf(gate, _main) == null) {
    throw _Untold(
      'this clone holds no origin/main to read it against: '
      'git fetch origin main:$_main',
    );
  }
  final left = (await gate.shell.read('git', [
    'merge-base',
    'HEAD',
    _main,
  ], directory: gate.root))?.trim();
  if (left == null) {
    throw _Untold(
      'HEAD and origin/main have no commit in common here'
      '${await _ifShallow(gate)}',
    );
  }
  final changed = await _git(gate, ['status', '--porcelain']);
  if (changed.isNotEmpty || left != await _commitOf(gate, 'HEAD')) {
    return (
      commit: left,
      words:
          'the changelogs are read for the lines added since '
          '${_short(left)}, where this change left origin/main',
    );
  }
  final before = await _commitOf(gate, 'HEAD^1');
  if (before != null) {
    return (
      commit: before,
      words:
          'HEAD is a commit of origin/main with no change made since, so the '
          'changelogs are read for the lines it added to '
          '${_short(before)}, the commit before it',
    );
  }
  final shallow = await _ifShallow(gate);
  if (shallow.isNotEmpty) {
    throw _Untold(
      'HEAD is a commit of origin/main, and the commit before it is not '
      'here$shallow',
    );
  }
  return (
    commit: null,
    words:
        'HEAD is the first commit of origin/main, so it added no line to a '
        'changelog that stood before it',
  );
}

/// The first twelve characters of [commit], which tell it from every other.
String _short(String commit) => commit.substring(0, 12);

/// Whether the lines added to [file], the changelog of [package], since
/// [commit] stand where [changelogsStand] says they must.
Future<bool> _stands(
  Gate gate,
  Package package,
  File file,
  String commit,
) async {
  final path = pathFrom(gate.root, file.path);
  void say(String line) => gate.say('gate: publish: $path$line');
  if ((await _git(gate, [
    'ls-tree',
    '--name-only',
    commit,
    '--',
    path,
  ])).isEmpty) {
    say(': the change brings this changelog, so every section is its own');
    return true;
  }
  // Whatever the machine's git, or an attribute of the file, would make of a
  // diff beside the lines that changed is told not to be made.
  final diff = await _git(gate, [
    'diff',
    '--no-ext-diff',
    '--no-textconv',
    '--no-color',
    '--text',
    '--unified=0',
    '--inter-hunk-context=0',
    commit,
    '--',
    path,
  ]);
  final hunks = [
    for (final match in _hunk.allMatches(diff))
      [for (var i = 1; i <= 4; i++) int.parse(match.group(i) ?? '1')],
  ];
  if (hunks.isEmpty) return true;
  final declared = package.version;
  if (declared == null) {
    say(
      ': ${package.name} declares no version for a line of it to stand under',
    );
    return false;
  }
  final manifest = pathFrom(
    gate.root,
    p.join(package.directory.path, Package.manifest),
  );
  final was = _Changelog(await _git(gate, ['show', '$commit:$path']));
  // Read as the shell reads what git prints, so that a byte that is no text
  // cannot make another line of one that stands as it was.
  final now = _Changelog(
    utf8.decode(file.readAsBytesSync(), allowMalformed: true),
  );
  return _judged(
    _runsOf(hunks, was: was, now: now),
    declared: declared,
    declaredBefore: versionIn(
      await gate.shell.read('git', [
            'show',
            '$commit:$manifest',
          ], directory: gate.root) ??
          '',
    ),
    package: package.name,
    say: say,
  );
}

/// Whether the lines added to the changelog of [package] in [runs] stand where
/// [changelogsStand] says they must, each that does not, and each that whoever
/// reviews the change has to judge, being said. The package declares the
/// version [declared], and declared [declaredBefore] where the change began.
bool _judged(
  List<_Run> runs, {
  required String declared,
  required String? declaredBefore,
  required String package,
  required void Function(String line) say,
}) {
  /// Whether [line] stands in the section of the version the package
  /// declares, or of one the change raised it through.
  bool isAtHome(_Line line) =>
      line.section == declared ||
      _isBetween(declaredBefore, line.section, declared);

  /// The line [line] was, word for word, before it was moved, taken from among
  /// the lines taken out so that one answers for one; null for a new line, and
  /// for one of the version declared before that went to an earlier one.
  _Line? movedFrom(_Line line) {
    for (final (:taken, added: _) in runs) {
      for (final was in taken) {
        if (was.words != line.words) continue;
        if (was.section == declaredBefore &&
            was.section != line.section &&
            !isAtHome(line)) {
          continue;
        }
        taken.remove(was);
        return was;
      }
    }
    return null;
  }

  // Every moved line is found before a line is judged by its place, so that
  // one that went elsewhere leaves no room for a new one where it stood.
  final strays = <_Run>[];
  for (final (:taken, :added) in runs) {
    final left = <_Line>[];
    for (final line in added) {
      final from = movedFrom(line);
      if (isAtHome(line)) continue;
      if (from == null) {
        left.add(line);
      } else if (from.section != line.section) {
        say(
          ':${line.number}: moved word for word from '
          '${_place(from.section)} to ${_place(line.section)}',
        );
      }
    }
    strays.add((taken: taken, added: left));
  }
  var passed = true;
  for (final (:taken, :added) in strays) {
    for (final line in added) {
      // Any other line that went elsewhere was found moved above.
      if (runs.any((run) => run.taken.any((was) => was.words == line.words))) {
        say(
          ':${line.number}: moved from ${_place(declaredBefore)} to '
          '${_place(line.section)}, and belongs where it was: that is the '
          'version it was added in',
        );
        passed = false;
        continue;
      }
      bool alike(_Line other) => other.section == line.section;
      if (added.where(alike).length <= taken.where(alike).length) {
        say(
          ':${line.number}: written in the place of a line '
          '${_place(line.section)}',
        );
        continue;
      }
      say(
        ':${line.number}: added ${_place(line.section)}, and belongs '
        '${_place(declared)}, the version $package declares',
      );
      passed = false;
    }
  }
  return passed;
}

/// Whether [section] names a version later than [from] and earlier than [to],
/// as pub orders them. What pub reads as no version is between none.
bool _isBetween(String? from, String? section, String? to) {
  try {
    final version = Version.parse(section ?? '');
    return Version.parse(from ?? '') < version &&
        version < Version.parse(to ?? '');
  } on FormatException {
    return false;
  }
}

/// Where a line of [section] stands, in words.
String _place(String? section) => section == null
    ? 'above every section'
    : 'under "${sectionHeading(section)}"';

/// The header git gives each run of changed lines of a diff with no context:
/// where the run starts and how many lines it has, in the file as it was and
/// then as it is, a count of one left out.
final _hunk = RegExp(
  r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@',
  multiLine: true,
);

/// The runs of changed lines git tells in [hunks], each the four numbers of its
/// header, between a changelog as it [was] and as it is [now], in the order
/// they stand in, and between them every run of lines that git found in both,
/// in the same words, and that is in another section now.
///
/// Git tells a few lines moved past a heading by the shorter way, which is the
/// heading moved past them: it then says nothing of the lines, though what
/// changed is the version each of them tells of.
List<_Run> _runsOf(
  List<List<int>> hunks, {
  required _Changelog was,
  required _Changelog now,
}) {
  final runs = <_Run>[];
  // The lines before the next hunk that are read already, on either side.
  var (wasRead, nowRead) = (0, 0);
  void kept(int count) {
    final taken = was.lines(wasRead + 1, count);
    final added = now.lines(nowRead + 1, count);
    final moved = [
      for (final (index, line) in added.indexed)
        if (line.section != taken[index].section) index,
    ];
    if (moved.isEmpty) return;
    runs.add((
      taken: [for (final index in moved) taken[index]],
      added: [for (final index in moved) added[index]],
    ));
  }

  for (final [from, taken, to, added] in hunks) {
    // A side with no line is told by the line it stands after, and one with
    // some by the first of them.
    final before = taken == 0 ? from : from - 1;
    kept(before - wasRead);
    runs.add((taken: was.lines(from, taken), added: now.lines(to, added)));
    wasRead = before + taken;
    nowRead = (added == 0 ? to : to - 1) + added;
  }
  kept(was.length - wasRead);
  return runs;
}

/// One run of changed lines, those taken out and those added in their place,
/// without the blank ones.
typedef _Run = ({List<_Line> taken, List<_Line> added});

/// A line of a changelog that is not blank: its number, its words, and what
/// the heading of its section names, null above the first. A heading stands
/// in the section it opens.
typedef _Line = ({int number, String words, String? section});

/// A changelog by its lines, numbered as git numbers them: from one, and each
/// ended by a line feed alone.
final class _Changelog {
  _Changelog(String text) {
    String? section;
    for (final (index, line) in text.split('\n').indexed) {
      section = _sectionNamed(line) ?? section;
      _lines.add((
        number: index + 1,
        words: line.trimRight(),
        section: section,
      ));
    }
  }

  final List<_Line> _lines = [];

  /// How many lines it has.
  int get length => _lines.length;

  /// The lines that are not blank among the [count] from the one numbered
  /// [from], which git writes as none, 0, for no line of an empty file.
  List<_Line> lines(int from, int count) => [
    if (count > 0)
      for (final line in _lines.skip(from - 1).take(count))
        if (line.words.isNotEmpty) line,
  ];
}
