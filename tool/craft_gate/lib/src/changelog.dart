import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';

import 'gate.dart';
import 'packages.dart';
import 'parent.dart';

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
/// change, so each is said, and none passes in silence. So are the lines of a
/// changelog the change brings, which has none before it to be read against and
/// passes unread. What the change was read against is said too; and where that
/// cannot be told the answer is no.
///
/// Git alone reads a changelog here, and no file is opened: its diff gives the
/// lines as a commit would hold them, both as they were and as they are. Read
/// beside it, the file on the disk would be another text wherever a filter of
/// git's changes one into the other, and wherever a link stands at its place,
/// a file git never told of.
Future<bool> changelogsStand(Gate gate) async {
  final changelogs = <String, Package>{};
  var passed = true;
  for (final package in gate.published) {
    final path = pathFrom(
      gate.root,
      p.join(package.directory.path, changelogFile),
    );
    if (!isHeld(gate.root, path)) continue;
    // Asked before git is, so that no way through this passes one by.
    if (linkOnTheWay(gate.root, path) case final way?) {
      gate.say(
        'gate: publish: $path: `$way` is a symbolic link, beyond which git '
        'tells no line a change adds: the changelog has to lie here itself',
      );
      passed = false;
      continue;
    }
    changelogs[path] = package;
  }
  if (changelogs.isEmpty) return passed;
  try {
    final (:commit, :words) = await _since(gate);
    gate.say('gate: publish: $words');
    if (commit == null) return passed;
    for (final MapEntry(key: path, value: package) in changelogs.entries) {
      if (!await _stands(gate, package, path, commit)) passed = false;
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
typedef _Untold = GitUntold;

/// [gitRead] in the repository [gate] is over.
Future<String> _git(Gate gate, List<String> arguments) =>
    gitRead(gate.root, gate.shell, arguments);

/// [gitId] in the repository [gate] is over.
Future<String?> _idOf(Gate gate, String name) =>
    gitId(gate.root, gate.shell, name);

/// [gitHolds] in the repository [gate] is over.
Future<bool> _holds(Gate gate, String commit, String path) =>
    gitHolds(gate.root, gate.shell, commit, path);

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
/// meanwhile. The hosted run of `main` comes here with nothing changed, since
/// all that its steps and the stages before this one write lies in folders git
/// ignores; a person's tree at the same commit, with work on it that is not
/// committed yet, is a branch about to be, which answers for its own lines and
/// not for the last ones of `main`. The first commit of all has none before
/// it, and the null then answered says that no changelog held a line for it to
/// add to.
Future<({String? commit, String words})> _since(Gate gate) async {
  if (await _idOf(gate, _main) == null) {
    throw _Untold(
      'this clone holds no origin/main to read it against: '
      'git fetch origin main:$_main',
    );
  }
  final head = await _idOf(gate, 'HEAD');
  if (head == null) {
    throw _Untold(
      'the branch HEAD is on has no commit yet to read against origin/main',
    );
  }
  final left = (await gate.shell.read('git', [
    'merge-base',
    'HEAD',
    _main,
  ], directory: gate.root))?.trim();
  if (left == null) {
    // Nor has git an answer where it cannot read a commit on the way, so it is
    // asked first for one that needs them all.
    await _git(gate, ['rev-list', '--count', 'HEAD', _main]);
    throw _Untold(
      'HEAD and origin/main have no commit in common here'
      '${await _ifShallow(gate)}',
    );
  }
  final changed = await _git(gate, ['status', '--porcelain']);
  if (changed.isNotEmpty || left != head) {
    return (
      commit: left,
      words:
          'the changelogs are read for the lines added since '
          '${shortCommitOf(left)}, where this change left origin/main',
    );
  }
  final before = await _beforeHead(gate);
  return before == null
      ? (
          commit: null,
          words:
              'HEAD is the first commit of origin/main, so it added no line to '
              'a changelog that stood before it',
        )
      : (
          commit: before,
          words:
              'HEAD is a commit of origin/main with no change made since, so '
              'the changelogs are read for the lines it added to '
              '${shortCommitOf(before)}, the commit before it',
        );
}

/// The commit before HEAD, the first it names as its parent, or null where it
/// names none, as the first commit of all does. HEAD is asked itself: in a
/// clone that holds only the newest commits, and in one that lost a commit,
/// git resolves a name for the commit before no more than it does where there
/// is none.
Future<String?> _beforeHead(Gate gate) async {
  final commit = await _git(gate, ['cat-file', 'commit', 'HEAD']);
  // A blank line ends what git holds of a commit beside its message.
  final parent = _parent.firstMatch(commit.split('\n\n').first)?.group(1);
  if (parent == null) return null;
  final read = await gate.shell.read('git', [
    'cat-file',
    '-e',
    '$parent^{commit}',
  ], directory: gate.root);
  if (read != null) return parent;
  throw _Untold(
    'HEAD is a commit of origin/main, and the commit before it, '
    '${shortCommitOf(parent)}, cannot be read here${await _ifShallow(gate)}',
  );
}

/// The line of a commit that names a parent of it, the first one first.
final _parent = RegExp(r'^parent (\S+)$', multiLine: true);

/// Whether the lines added since [commit] to the changelog of [package], at
/// [path] from the repository's root, stand where [changelogsStand] says they
/// must.
Future<bool> _stands(
  Gate gate,
  Package package,
  String path,
  String commit,
) async {
  void say(String line) => gate.say('gate: publish: $path$line');
  if (!await _holds(gate, commit, path)) {
    say(
      ': the change brings this changelog, so there is none to read its lines '
      'against: they are for the review to read',
    );
    return true;
  }
  // The diff is of what the index holds of the tree, and tells of any other
  // file as one that is gone.
  if ((await _git(gate, ['ls-files', '--cached', '--', path])).isEmpty) {
    throw _Untold(
      "git's index does not hold $path, which the tree does: git add $path",
    );
  }
  // Whatever the machine's git, or an attribute of the file, would make of a
  // diff beside the lines themselves is told not to be made; and the lines
  // that did not change are asked for with the rest, by a context no
  // changelog is as long as.
  final runs = _runsOf(
    await _git(gate, [
      'diff',
      '--no-ext-diff',
      '--no-textconv',
      '--no-color',
      '--text',
      '--unified=1000000',
      commit,
      '--',
      path,
    ]),
  );
  if (runs.isEmpty) return true;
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
  return _judged(
    runs,
    declared: declared,
    declaredBefore: await _holds(gate, commit, manifest)
        ? versionIn(await _git(gate, ['show', '$commit:$manifest']))
        : null,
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
  // one that went elsewhere leaves no room for a new one where it stood. A
  // line at home stands there whatever it was, and one elsewhere only as the
  // line it was, so those elsewhere are asked first, wherever in the changelog
  // they are.
  final added = [for (final run in runs) ...run.added];
  final wasBefore = {
    for (final line in [
      ...added.where((line) => !isAtHome(line)),
      ...added.where(isAtHome),
    ])
      line: movedFrom(line),
  };
  var passed = true;
  for (final (:taken, :added) in runs) {
    final strays = [
      for (final line in added)
        if (!isAtHome(line) && wasBefore[line] == null) line,
    ];
    for (final line in added) {
      if (isAtHome(line)) continue;
      if (wasBefore[line] case final was?) {
        if (was.section == line.section) continue;
        say(
          ':${line.number}: moved word for word from '
          '${_place(was.section)} to ${_place(line.section)}',
        );
        continue;
      }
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
      if (strays.where(alike).length <= taken.where(alike).length) {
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

/// The runs of changed lines in [diff], git's own of a changelog with every
/// line of it, in the order they stand in, and among them, as a run of its
/// own, every line that git found in both and that is in another section now.
/// None in a diff of nothing.
///
/// Git tells a few lines moved past a heading by the shorter way, which is the
/// heading moved past them: it then says nothing of the lines, though what
/// changed is the version each of them tells of.
List<_Run> _runsOf(String diff) {
  final runs = <_Run>[];
  final (was, now) = (_Side(), _Side());
  // The run the lines read last are of, until one that did not change ends it.
  _Run? open;
  final lines = diff.split('\n').skipWhile((line) => !line.startsWith('@@ '));
  for (final line in lines.skip(1)) {
    // Git may be set to leave its mark out of a blank line that did not change.
    final (mark, words) = line.isEmpty
        ? (' ', '')
        : (line[0], line.substring(1));
    switch (mark) {
      case ' ':
        open = null;
        final (before, after) = (was.next(words), now.next(words));
        if (before.section != after.section && !_isBlank(after)) {
          runs.add((taken: [before], added: [after]));
        }
      case '-' || '+':
        if (open == null) runs.add(open = (taken: [], added: []));
        final read = mark == '-' ? was.next(words) : now.next(words);
        if (_isBlank(read)) continue;
        (mark == '-' ? open.taken : open.added).add(read);
      // Git's word that the line before it, the last of a side, is not ended.
      case r'\':
    }
  }
  return runs;
}

/// One run of changed lines, those taken out and those added in their place,
/// without the blank ones.
typedef _Run = ({List<_Line> taken, List<_Line> added});

/// A line of a changelog: its number, its words, and what the heading of its
/// section names, null above the first. A heading stands in the section it
/// opens.
typedef _Line = ({int number, String words, String? section});

bool _isBlank(_Line line) => line.words.isEmpty;

/// One side of a diff, the changelog as it was or as it is, read line by line
/// from its first.
final class _Side {
  var _number = 0;
  String? _section;

  /// The next line, which holds [words].
  _Line next(String words) => (
    number: ++_number,
    words: words.trimRight(),
    section: _section = _sectionNamed(words) ?? _section,
  );
}
