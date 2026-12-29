import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';

import 'changelog.dart';
import 'copy.dart';
import 'gate.dart';
import 'generators.dart';
import 'packages.dart';
import 'parent.dart';
import 'parent_build.dart';
import 'parent_release.dart';
import 'pins.dart';
import 'recordings.dart';
import 'shell.dart';
import 'stages.dart';

/// The command that moves a repository to another CraftBridge commit, as its
/// own usage line and every refusal that sends someone to it name it.
const updateCommand = 'dart run craft_gate:update';

/// How a release names the Maven repository its Android artifacts come from in
/// place of what the parent's release says, as the usage line and a refusal
/// that asks for it give it.
const _mavenOption = '--maven <central-or-url>';

/// How a release names the Swift package that holds its version's tag in place
/// of what the parent's release says, as the usage line and a refusal that
/// asks for it give it.
const _swiftOption = '--swift <swift-package-url>';

/// The command line of [updateCommand], in both of its forms: the move of a
/// repository to another commit, and the release of the pin as it stands.
const updateUsage =
    'usage: $updateCommand <craftbridge-commit>'
    ' | $updateCommand --release <version> [$_mavenOption] [$_swiftOption]';

/// The word a release's `maven` place takes for Maven Central, for which the
/// plugin's Gradle script adds no repository, since an app's build reaches it
/// with nothing set. It is a value a person may give, and never one the
/// command gives: the places are the parent's.
const _mavenCentral = 'central';

/// How long a host may send nothing before git or ssh gives up on it, which
/// on the transports that have such a limit answers before the deadline does.
const _swiftHostQuietSeconds = 30;

/// How long in all the question of whether a release's Swift package holds
/// its tag may take. Git has no limit of its own on a host that accepts a
/// connection and never answers: a `git://` host holds it for good, a TLS
/// handshake for minutes, and a credential program that waits on a person for
/// as long as that takes. A deadline of the command's own bounds every way a
/// host can be silent, whatever the transport.
const _swiftHostDeadline = Duration(seconds: 45);

/// Why the Swift package at [url] cannot be told to hold the tag [version], as
/// git can read it from [root], or null when it holds it. The question gets no
/// prompt and no askpass program, which a repository that does not exist would
/// call on, and no more than [_swiftHostDeadline]. A credential helper the
/// machine configures still answers, since a private package is read through
/// it as the Swift tools will read it; when one keeps git waiting, the
/// deadline ends git, and the helper, which the command did not start, is left
/// alone. A git that could not be ended is named by its number, since it may
/// still be at work once the command has gone.
Future<String?> _swiftPackageLacks(
  String url,
  String version, {
  required Shell shell,
  required Directory root,
}) async {
  try {
    final code = await shell.run(
      'git',
      [
        '-c',
        'http.lowSpeedLimit=1',
        '-c',
        'http.lowSpeedTime=$_swiftHostQuietSeconds',
        'ls-remote',
        '--exit-code',
        '--tags',
        url,
        'refs/tags/$version',
      ],
      directory: root,
      environment: const {
        'GIT_TERMINAL_PROMPT': '0',
        // Set and empty, which git takes as no program, where it would
        // otherwise run the one the machine names, in `core.askPass` or
        // `SSH_ASKPASS` too.
        'GIT_ASKPASS': '',
        'GIT_SSH_COMMAND':
            'ssh -o BatchMode=yes -o ConnectTimeout=$_swiftHostQuietSeconds',
      },
      timeout: _swiftHostDeadline,
    );
    return code == 0 ? null : 'holds no tag $version that git can read';
  } on TimeoutException catch (timedOut) {
    final atWork = switch (timedOut) {
      ToolTimedOut(left: ToolNotEnded(:final process)) =>
        ', and git, process $process, could not be ended and may still be at '
            'work',
      _ => '',
    };
    return 'did not answer within ${_swiftHostDeadline.inSeconds} seconds'
        '$atWork, so whether it holds the tag $version is not known';
  } on ProcessException {
    return 'cannot be asked for its tag $version: git could not be started';
  }
}

/// Whether the Swift package at [url] holds the tag [version], as
/// [_swiftPackageLacks] asks git: when it does not, or git cannot say, the
/// refusal is said in the one wording a release and a move to a later
/// release share, ending in the words that the tree is as it was.
Future<bool> _swiftPackageHoldsTag(
  String url,
  String version, {
  required Shell shell,
  required Directory root,
  required void Function(String line) say,
}) async {
  final lacks = await _swiftPackageLacks(
    url,
    version,
    shell: shell,
    root: root,
  );
  if (lacks == null) return true;
  say(
    'update: $url $lacks: the parent\'s own release makes that tag, and '
    'nothing here does. Nothing changed.',
  );
  return false;
}

/// Why [to] is no release later than [from], in the words that follow the
/// version [to] gives, or null when it is later. Both are read as pub reads
/// a version, so that one in another form is never compared by guesswork.
String? _notLater(String from, String to) {
  try {
    final earlier = Version.parse(from);
    final later = Version.parse(to);
    if (later > earlier) return null;
    return later == earlier
        ? 'the same version, which names one commit only'
        : 'an earlier version';
  } on FormatException {
    return 'a version pub does not read';
  }
}

/// The exit code of an update whose surface change is breaking: the parent's
/// own update ends the same way, so the next release is a major version.
const breakingExit = 2;

/// The program of the parent that says what changed between two API
/// surfaces, and whether it breaks an app: `diff <old> <new>`, built from the
/// parent's own source at the commit the pin moves to. A built parent holds
/// the surface files and no program, and is never changed after it is made,
/// so the program is built in the command's own clone of the parent, which is
/// switched to that commit anyway and keeps its build state. The program is
/// the new parent's own, so the parent's rules for what breaks an app are the
/// ones of the commit the repository moves to.
const surfaceProgram = 'craftbridge-effects-codegen';

/// Where a repository's script that runs [updateCommand] is, by its path
/// from the root.
const updateScriptFile = 'tool/update.sh';

/// The whole text of [updateScriptFile], which the repository holds,
/// executable, and which only calls the command: the command is one
/// definition here, and a script that did more would be a second one.
const updateScript = r'''#!/usr/bin/env bash
# Moves this repository, every package of it at once, to another commit of its parent, CraftBridge, or releases
# the pin as it stands:
#
#   tool/update.sh <craftbridge-commit>
#   tool/update.sh --release <version> [--maven <central-or-url>] [--swift <swift-package-url>]
#
# The command is one definition, `dart run craft_gate:update`; this script only calls it from the repository's
# root.
set -euo pipefail
cd "$(dirname "$0")/.."
exec dart run craft_gate:update "$@"
''';

/// Why the repository at [root] does not hold [updateScriptFile] as it is
/// meant to be, in a sentence, or null when it does: the file is [updateScript]
/// to the byte and is executable.
String? updateScriptProblem(Directory root) {
  final script = File(p.join(root.path, updateScriptFile));
  final String text;
  try {
    text = script.readAsStringSync();
  } on FileSystemException catch (error) {
    return '${script.path} cannot be read: ${error.message}';
  }
  if (text != updateScript) {
    return '${script.path} is not the script that only calls '
        '$updateCommand: it holds other words than craft_gate\'s '
        'updateScript';
  }
  // Any execute bit, as git keeps one for a file.
  if (script.statSync().mode & 0x49 == 0) {
    return '${script.path} is not executable';
  }
  return null;
}

/// The package manifest the version is raised in.
const _manifest = Package.manifest;

/// The lock file pub writes at the workspace's root, the one of the
/// repository, which names the Pigeon a resolution took.
const _lockFile = Package.lockFile;

/// The version after [version] with its leftmost non-zero digit raised and
/// every digit after it zero (`0.1.0` is `0.2.0`, `1.4.2` is `2.0.0`, `0.0.3`
/// is `0.0.4`), so a caret constraint never pairs two packages built on
/// different parents. A version of zeros has no such digit, and its patch is
/// raised. Null when [version] is no three numbers joined by dots: a
/// pre-release or a build suffix is never raised by guesswork.
String? raisedVersion(String version) {
  final match = RegExp(r'^(\d{1,9})\.(\d{1,9})\.(\d{1,9})$')
      .firstMatch(version);
  if (match == null) return null;
  final parts = [for (var i = 1; i <= 3; i++) int.parse(match.group(i)!)];
  final place = parts.indexWhere((part) => part != 0);
  final raised = place < 0 ? 2 : place;
  parts[raised]++;
  for (var i = raised + 1; i < parts.length; i++) {
    parts[i] = 0;
  }
  return parts.join('.');
}

/// What a text editor of one value in a YAML file does: [text] with the value
/// of [node] written as [replacement], and nothing else in the file touched,
/// since the file is edited as text and never written again from what was
/// read. Null when the node's own text does not hold the value to replace.
///
/// `package:yaml` keeps the place of every node, an anchor, a tag and the
/// quotes of a scalar among its text, so only the value inside is replaced.
String? _withValue(String text, YamlNode node, String replacement) {
  final value = node.value is String ? node.value as String : node.span.text;
  final within = node.span.text.indexOf(value);
  if (within < 0) return null;
  final start = node.span.start.offset + within;
  return text.replaceRange(start, start + value.length, replacement);
}

/// Writes [text] into [file] whole: into a file beside it that is then renamed
/// over it, so a file is never seen half written.
void _writeWhole(File file, String text) {
  final beside = File('${file.path}.update');
  try {
    beside.writeAsStringSync(text);
    beside.renameSync(file.path);
  } on FileSystemException {
    if (beside.existsSync()) beside.deleteSync();
    rethrow;
  }
}

/// The pin [text] gives, a `parent.yaml` as the command is about to write it, or
/// null where the one reader of the pin refuses it.
Parent? _pinOfText(String text) {
  try {
    return Parent.parse(text, file: File(parentFile));
  } on PinRefusal {
    return null;
  }
}

/// What the last commit of the repository at [root] holds at [file], a path from
/// there, or null where it holds no such file, as a repository with no commit
/// yet holds none. Fails as [GitUntold] where git cannot say, and where it
/// holds the file and git cannot read it.
Future<String?> _committedText(Directory root, Shell shell, String file) async {
  if (await gitId(root, shell, 'HEAD') == null) return null;
  if (!await gitHolds(root, shell, 'HEAD', file)) return null;
  return gitRead(root, shell, ['show', 'HEAD:./$file']);
}

/// What the last commit of the repository at [root] holds of what a move
/// writes, as git gives it: its pin, and each of the [published] packages'
/// version where its manifest gives one. Null where that commit holds no
/// `parent.yaml` at all. Fails as [_committedText] does, and as a [PinRefusal]
/// where the reader of the pin refuses the one it holds: neither is ever taken
/// for a pin or a version that is not there, which would raise a version a move
/// has already raised.
Future<({Parent pin, Map<String, String?> versions})?> _committedIn(
  Directory root,
  Shell shell,
  List<Package> published,
) async {
  final text = await _committedText(root, shell, parentFile);
  if (text == null) return null;
  return (
    // By its path in the repository: the file of the tree is another text.
    pin: Parent.parse(text, file: File(parentFile)),
    versions: {
      for (final package in published)
        package.name: versionIn(
          await _committedText(
                root,
                shell,
                pathFrom(root, p.join(package.directory.path, _manifest)),
              ) ??
              '',
        ),
    },
  );
}

/// Whether [a] and [b] are the same places of a release, or both none.
bool _samePlaces(ParentRelease? a, ParentRelease? b) =>
    a?.maven == b?.maven && a?.pattern == b?.pattern && a?.swift == b?.swift;

/// Moves the repository at [root], every package of it at once, to another
/// commit of its parent, CraftBridge:
/// `dart run craft_gate:update <craftbridge-commit>`, the one command that
/// does it, so the diff of a move is the pin, the generated files, and every
/// published package's version and changelog, with the constraints on the
/// core that follow its version.
///
/// [arguments] are the commit, an id as git abbreviates it or in full:
/// 1. the commit is resolved to its full form in the command's own clone and
///    refused unless CraftBridge's `main` reaches it;
/// 2. the commit that is the pin changes nothing, says so, and ends;
/// 3. the parent is built when its folder is absent, by [runParentBuild]'s
///    own code, and the parent's own program says what changed in its API
///    surface ([surfaceProgram]), never this code;
/// 4. `parent.yaml` gets the commit and the version the parent gives at it;
/// 5. where the move brings another engine commit than the one before it,
///    every set of recordings the repository registers
///    ([recordingsSection]) that does not stand at the new engine
///    ([Recording.notMadeFrom]) is made again from the new parent's programs
///    ([builtParentRecordingParts]), and a parent that lacks one, built
///    before the command made it, is refused by name before anything is
///    written; then every generator runs ([runGenerate]), after the
///    recordings, since a generator may read them;
/// 6. every published package's changelog gets its entry, and then its
///    version its leftmost non-zero digit raised, the core package last and
///    every constraint on the core following its new version, and pub
///    resolves the workspace again;
/// 7. the gate runs, on the tree the move leaves; what its stages ask of the
///    machine beforehand ([gateReady]), Xcode and a simulator named for the
///    `ios` stage, is asked before step 3, so a machine that lacks it is
///    refused with the tree untouched, and a tool a stage finds lacking only
///    when it runs fails that stage with the move whole.
///
/// The command's other form, `--release <version>`, releases the pin as it
/// stands: it names no commit and builds nothing, and [arguments] carry the
/// version the release is of. The two places the released parent stands at
/// stay as the pin gives them, or are what the parent's own release says
/// ([readParentRelease]) where the pin gives none yet, and `--maven` and
/// `--swift` override either ([_release]). A run on a pin that stands released
/// changes nothing, says so and ends 0.
///
/// A repository that stands released moves the same way, to a commit of a
/// later release of the parent: the pin's `release` block stays, so the
/// places stay the parent's, and the diff is the pin, the generated files,
/// each published package's version and changelog, and the lock file. A
/// release is of one commit at one version, so a commit that gives the
/// version the pin stands at, or an earlier one, is refused by name; and the
/// later release must hold its version's tag in the Swift package the block
/// names, which is asked as a release asks it, before a parent is built or a
/// file is written.
///
/// A failure before step 4 leaves the tree untouched. From step 4 on every
/// step runs, so the move stands whole whatever fails, and each failed step
/// is named at the end, with the command that finishes the move once the
/// cause is mended ([_failedLine]). The core's version is the last file a
/// move edits, so a move that stopped before its end (a process killed, a
/// machine that went down) leaves a pin the last commit does not hold beside
/// the version the last commit gives: a run on that pin finishes the move
/// from the last commit's pin, raising no package the stopped run had raised
/// and writing no entry twice. A run on the pin of a whole move that stands
/// uncommitted finishes it the same way where the output of a step does not
/// stand ([_notStanding]), and changes nothing otherwise. A run to any other
/// commit, or a release, is refused while a move stands in the tree
/// uncommitted, as a move is while a release does, so that every move and
/// every release is a commit of its own.
///
/// Answers 0 for an update that stands, and for one that changed nothing;
/// [breakingExit] for a surface change that breaks an app, where the next
/// release is a major version; 1 for a refusal or a step that failed; and
/// [usageError] for a command line it cannot take. A failure outranks a
/// breaking change, since 2 means a breaking change and nothing else.
///
/// The stages the gate runs are [stages], every stage by default, on
/// [operatingSystem], the process's own by default, and [interrupts] is what
/// stops that gate, handed to it for that step alone ([runGateStages]): the
/// step a stop fails is named `gate` with the stage it reached, or alone
/// where the gate names none, and a stop that comes before that step ends
/// the command at once, as it ends any program that watches no signal.
Future<int> runUpdate(
  List<String> arguments, {
  required Directory root,
  required Shell shell,
  required void Function(String line) say,
  Map<String, String>? environment,
  String? operatingSystem,
  List<Stage> stages = allStages,
  Stream<void>? interrupts,
}) async {
  String? named;
  String? release;
  String? maven;
  String? swift;
  for (var index = 0; index < arguments.length; index++) {
    final argument = arguments[index];
    if (argument == '--release') {
      if (release != null) {
        say('update: --release is given twice: $updateUsage');
        return usageError;
      }
      if (index + 1 == arguments.length ||
          arguments[index + 1].startsWith('-')) {
        say('update: --release names no version: $updateUsage');
        return usageError;
      }
      release = arguments[++index];
    } else if (argument == '--maven' || argument == '--swift') {
      final option = argument == '--maven' ? 'maven' : 'swift';
      if ((option == 'maven' ? maven : swift) != null) {
        say('update: $argument is given twice: $updateUsage');
        return usageError;
      }
      if (index + 1 == arguments.length ||
          arguments[index + 1].startsWith('-')) {
        say('update: $argument names no value: $updateUsage');
        return usageError;
      }
      final value = arguments[++index];
      final forms = option == 'maven'
          ? value == _mavenCentral || isSchemeUrl(value)
          : isSwiftPackageUrl(value);
      if (!forms) {
        say(
          'update: $argument names $value, which is '
          '${option == 'maven' ? 'neither $_mavenCentral nor a repository URL' : 'no Swift package URL that ends in a name'}'
          ': $updateUsage',
        );
        return usageError;
      }
      if (option == 'maven') {
        maven = value;
      } else {
        swift = value;
      }
    } else if (argument.startsWith('-')) {
      say('update: $argument is no option of this command: $updateUsage');
      return usageError;
    } else if (named != null) {
      say(
        'update: $named and $argument are two commits, and one is moved to '
        'at a time: $updateUsage',
      );
      return usageError;
    } else if (!RegExp(r'^[0-9a-f]{7,40}$').hasMatch(argument)) {
      say(
        'update: $argument is no commit: a commit is its id as git writes '
        'it, in lower-case hexadecimal characters, abbreviated to at least '
        'seven or in full; never a branch or a tag: $updateUsage',
      );
      return usageError;
    } else {
      named = argument;
    }
  }
  if (release != null) {
    if (named != null) {
      say(
        'update: $named is no commit of a release: --release releases the '
        'pin as it stands, with no commit to name: $updateUsage',
      );
      return usageError;
    }
  } else if (maven != null || swift != null) {
    say(
      'update: --maven and --swift name where a release comes from, and no '
      'release is named: $updateUsage',
    );
    return usageError;
  }

  final Parent pin;
  try {
    pin = Parent.read(root);
  } on PinRefusal catch (refusal) {
    say('update: ${refusal.message}');
    return 1;
  }
  final List<Package> packages;
  try {
    packages = await packagesOf(root, shell);
  } on StateError catch (error) {
    say('update: ${error.message}');
    return 1;
  } on FormatException catch (error) {
    say('update: a package manifest cannot be read: $error');
    return 1;
  }
  // Every package pub.dev may hold moves with the repository: the command
  // raises its version and dates it in its changelog. The core package goes
  // last among them, so its version is the last file a move edits.
  final published = [
    for (final one in packages)
      if (one.published) one,
  ];
  Package? core;
  for (final one in published) {
    if (one.name == corePackage) core = one;
  }
  if (core == null) {
    say(
      'update: ${root.path} holds no published $corePackage package: it is '
      'no repository to move',
    );
    return 1;
  }

  final surroundings = environment ?? Platform.environment;
  // A move builds the parent of the commit it goes to. A release builds
  // nothing, and asks what it needs of the built parents itself.
  if (release == null && parentsFolder(surroundings) == null) {
    say('update: $parentsNotSet');
    return 1;
  }
  // The gate runs last, so the machine must hold what it needs; and the
  // resolutions the move makes go the gate's own road.
  final gate = Gate(
    root: root,
    packages: packages,
    shell: shell,
    say: say,
    environment: surroundings,
    operatingSystem: operatingSystem,
  );

  // A pin the last commit does not hold is a move that stands in the tree
  // uncommitted. The version is the last file a move edits, so one that is
  // still the last commit's is a move that stopped before its end.
  final ({Parent pin, Map<String, String?> versions})? committed;
  try {
    committed = await _committedIn(root, shell, published);
  } on GitUntold catch (untold) {
    say(
      'update: what the last commit holds cannot be told: ${untold.why}: '
      'nothing changed.',
    );
    return 1;
  } on PinRefusal catch (refusal) {
    say(
      'update: the last commit holds a pin its reader refuses, so commit the '
      'change that mends it first: ${refusal.message}: nothing changed.',
    );
    return 1;
  }
  final Parent? standing =
      committed != null && committed.pin.commit != pin.commit
      ? committed.pin
      : null;
  final Parent? unfinished =
      standing != null && committed?.versions[corePackage] == core.version
      ? standing
      : null;

  // A move and a release are each a commit of their own, so neither form of
  // the command runs over a move that is not committed, and a move runs over
  // no release that is not.
  final before = release == null ? 'moving again' : 'releasing';
  bool refusedOverStanding() {
    if (unfinished != null) {
      // Committed as it stands, a move that stopped holds a pin with no entry
      // and no raised version, which a run on that pin takes for a pin
      // already: so it is never told to commit it.
      say(
        'update: ${pin.file.path} names ${pin.commit}, and the last commit '
        '${unfinished.commit}: the move to it stopped before its end. Finish '
        'it with $updateCommand ${pin.shortCommit} before $before, or put '
        'back what it wrote as the last commit holds it; committed as it '
        'stands, it would pass for a move that was made.',
      );
      return true;
    }
    if (standing != null) {
      say(
        'update: ${pin.file.path} names ${pin.commit}, and the last commit '
        '${standing.commit}: the move to it is not committed. Commit it, or '
        'put back what it wrote as the last commit holds it, before $before: '
        'each move is a commit of its own.',
      );
      return true;
    }
    if (release == null &&
        committed != null &&
        !_samePlaces(committed.pin.release, pin.release)) {
      say(
        'update: the release block of ${pin.file.path} is not the one the '
        'last commit holds. Commit what the release wrote, or put it back as '
        'the last commit holds it, before moving: each move is a commit of '
        'its own.',
      );
      return true;
    }
    return false;
  }

  if (release != null) {
    if (refusedOverStanding()) return 1;
    return await _release(
      committed: committed?.pin,
      version: release,
      maven: maven,
      swift: swift,
      pin: pin,
      root: root,
      gate: gate,
      shell: shell,
      say: say,
      surroundings: surroundings,
      operatingSystem: operatingSystem,
      stages: stages,
      interrupts: interrupts,
    );
  }
  if (named == null) {
    // Reached only without the release form: a release names no commit, and
    // every command line that is one has gone by now.
    say('update: no commit is named: $updateUsage');
    return usageError;
  }
  // The recordings a plugin registers are made again where the engine changes,
  // and a registry that cannot be run is refused with the tree as it was, as
  // a file that cannot be edited is.
  final recordings = RecordingRegistry.read(root);
  if (!recordings.isSound) {
    for (final problem in recordings.problems) {
      say('update: $problem');
    }
    say('update: nothing changed.');
    return 1;
  }

  // The text of every file the move edits is read, and its edit made in
  // memory, before any file changes: a file that cannot be edited is a
  // refusal with the tree as it was.
  final edits = _Edits.read(root, published);
  if (edits.problem case final problem?) {
    say('update: $problem');
    return 1;
  }

  if (committed != null) {
    for (final one in edits.packages) {
      one.committedVersion = committed.versions[one.package.name];
    }
  }
  // A run on the pin whose every step stood changes nothing. A move to it
  // that stands uncommitted may have stopped while the gate judged it, so the
  // gate is named.
  void unchanged() {
    say('update: ${pin.commit} is the pin already: nothing changed.');
    if (standing != null) {
      say(
        'update: the move to it from ${standing.shortCommit} is not '
        'committed: gate it before it is, as a move that stopped while the '
        'gate ran was not: $gateCommand',
      );
    }
  }

  // The pin the move goes from: the tree's, or for a move to the pin that
  // stands uncommitted and is finished, the last commit's.
  final Parent from;
  final ParentCommit to;
  final bool finishing;
  final resolved = await resolveParentCommit(
    named,
    pin: pin,
    shell: shell,
    say: say,
    environment: surroundings,
  );
  if (resolved == null) return 1;
  if (resolved.commit == pin.commit) {
    if (standing == null) {
      unchanged();
      return 0;
    }
    // A whole move is finished where the output of a step of it does not
    // stand, a step that failed and whose cause has been mended since; one
    // whose every step stood is the pin already.
    if (unfinished == null) {
      final List<String> behind;
      try {
        behind = await _notStanding(
          from: standing,
          to: pin,
          recordings: recordings.recordings,
          root: root,
          shell: shell,
          environment: surroundings,
        );
      } on PinRefusal catch (refusal) {
        say('update: ${refusal.message}: nothing changed.');
        return 1;
      }
      if (behind.isEmpty) {
        unchanged();
        return 0;
      }
      for (final line in behind) {
        say('update: $line');
      }
    }
    from = standing;
    finishing = true;
  } else {
    if (refusedOverStanding()) return 1;
    from = pin;
    finishing = false;
  }
  to = resolved;
  final moved = Parent(
    file: pin.file,
    repository: pin.repository,
    commit: to.commit,
    version: to.version,
  );
  if (pin.release != null) {
    final problem = _notLater(from.version, moved.version);
    if (problem != null) {
      say(
        'update: ${pin.file.path} stands released at ${from.version}, and a '
        'move from a release goes to a later one: ${moved.shortCommit} gives '
        '${moved.version}, $problem: nothing changed.',
      );
      return 1;
    }
  }

  // A machine that lacks what the gate's stages ask beforehand, a simulator
  // named among it, is refused before a parent is built or a file is
  // written: a move that ended in that refusal would have moved the pin for
  // nothing.
  if (!await gateReady(gate, stages)) {
    say(
      'update: the gate, which runs last, would refuse this machine: nothing '
      'changed.',
    );
    return 1;
  }

  // A released parent is the one whose Swift package holds its version's tag,
  // asked before a parent is built or a file is written, as a release asks.
  if (pin.release != null &&
      !await _swiftPackageHoldsTag(
        pin.release!.swift,
        moved.version,
        shell: shell,
        root: root,
        say: say,
      )) {
    return 1;
  }

  // The two surfaces, and what the parent's own program says of them, before
  // anything is written: a parent that is not built, or a program that cannot
  // say, is a refusal with the tree as it was. The old pin's surface is asked
  // for before a build, so a refusal comes before anything is built.
  final oldSurface = _surfaceOf(from, surroundings, say);
  if (oldSurface == null) return 1;
  if (await runParentBuild(
        ['build', to.commit],
        root: root,
        shell: shell,
        say: say,
        environment: surroundings,
        // A parent built before it held every part is moved to as it stands:
        // a move asks for a part only where it uses one.
        addMissingParts: false,
      ) !=
      0) {
    say('update: the parent was not built: nothing changed.');
    return 1;
  }
  final newSurface = _surfaceOf(moved, surroundings, say);
  if (newSurface == null) return 1;
  final surface = await _surfaceChange(
    old: oldSurface,
    new_: newSurface,
    commit: moved.commit,
    pin: pin,
    shell: shell,
    say: say,
    environment: surroundings,
  );
  if (surface == null) {
    say('update: the API surface could not be compared: nothing changed.');
    return 1;
  }

  // A plugin's recordings are the engine's own replies, so they are made
  // again from the new parent's programs when the engine the surface names is
  // another one, and each program is asked for by name before anything is
  // written: a parent that lacks one is a refusal with the tree as it was.
  ({Directory parent, String engine})? recordAt;
  if (recordings.recordings.isNotEmpty) {
    try {
      recordAt = _recordsAt(from, moved, surroundings);
      if (recordAt != null) {
        for (final part in builtParentRecordingParts) {
          moved.madePart(recordAt.parent, part);
        }
      }
    } on PinRefusal catch (refusal) {
      say('update: ${refusal.message}: nothing changed.');
      return 1;
    }
  }

  say(
    !finishing
        ? 'update: moving ${from.shortCommit} to ${moved.shortCommit}'
        : unfinished != null
        ? 'update: the move from ${from.shortCommit} to ${moved.shortCommit} '
              'stopped before its end: its pin is written, and the version '
              '${edits.version} is the last commit\'s. Finishing it.'
        : 'update: the move from ${from.shortCommit} to ${moved.shortCommit} '
              'stands uncommitted, its entries and versions written: '
              'finishing the steps whose output does not stand.',
  );
  // Step 4: the one place the commit moves. From here the move stands. A move
  // that is finished writes its pin again, as the parent gives it.
  final written = edits.pin(pin, moved);
  if (written == null) {
    say(
      'update: ${pin.file.path} could not be edited where it names the pin: '
      'it is not written.',
    );
    return 1;
  }
  try {
    _writeWhole(pin.file, written);
  } on FileSystemException catch (error) {
    say('update: ${pin.file.path} could not be written: ${error.message}');
    return 1;
  }
  say('update: wrote ${pin.file.path}');
  final failed = <String>[];
  // Whether a step failed whose output a run of this command on the pin makes
  // again once its cause is mended: a set of recordings, or the generators.
  var finishedByRunningAgain = false;

  // Step 5. The recordings are made before the generators run, since a
  // generator may read them, as one that hands a device what the recordings
  // hold does, and a recording is made from the new parent alone. A set that
  // stands at the new engine already, as one a move this run finishes made
  // does, is left as it is.
  if (recordAt case (:final parent, :final engine)?) {
    for (final recording in recordings.recordings) {
      if (recording.notMadeFrom(root, engine) == null) {
        say(
          'update: ${recording.name} stands: ${recording.index} names '
          '$engine already',
        );
        continue;
      }
      say('update: making ${recording.name} again from the new engine');
      final failure = await recording.record(
        root: root,
        shell: shell,
        parent: parent,
        engine: engine,
      );
      if (failure != null) {
        say('update: ${recording.name}: $failure');
        failed.add('record ${recording.name}');
        finishedByRunningAgain = true;
      }
    }
  }
  if (await runGenerate(
        arguments: const [],
        root: root,
        shell: shell,
        say: say,
        environment: surroundings,
      ) !=
      0) {
    failed.add('generate');
    finishedByRunningAgain = true;
  }

  // Step 6, whatever failed before: a move left without its entry and its
  // version would be found unfinished by the next run, and finished then.
  try {
    edits.writeRelease(
      from: from,
      to: moved,
      surface: surface.summary,
      finishing: finishing,
    );
  } on FileSystemException catch (error) {
    say(
      'update: ${error.path ?? 'a file'} could not be written: '
      '${error.message}: the move stands, with the changelog and the '
      'version written so far: '
      '${edits.release.isEmpty ? 'none' : edits.release.join(', ')}.',
    );
    return 1;
  }
  say(
    edits.release.isEmpty
        ? 'update: every entry and version the move writes stands: none is '
              'written again.'
        : 'update: wrote ${edits.release.join(', ')}',
  );
  // A manifest edited after its lock was written reads to pub as one not yet
  // resolved, and the first `dart run` of the gate would resolve it again
  // under a generator, which the generated stage fails for the lock it
  // rewrites: the resolution is made for the manifest the move wrote.
  if (await gate.pubGet(core) != 0) failed.add('pub get');
  // The lock file is pub's own answer of which Pigeon this tree takes, and
  // the last commit's is the one the move started from: every `dart run` of
  // a generator resolves an edited manifest before this line, so the lock
  // read just before the resolution above may already hold the new version.
  String? pigeonBefore;
  try {
    pigeonBefore = _lockPigeon(await _committedText(root, shell, _lockFile));
  } on GitUntold catch (untold) {
    say(
      'update: whether this move takes another pigeon cannot be told, so the '
      'Swift 5 line was not tried: ${untold.why}.',
    );
  }
  final pigeonAfter = _lockPigeon(
    _textOrNull(File(p.join(root.path, _lockFile))),
  );
  if (pigeonBefore != null &&
      pigeonAfter != null &&
      pigeonAfter != pigeonBefore) {
    await _trySwift5LineWithout(
      gate: gate,
      root: root,
      packages: packages,
      movedTo: pigeonAfter,
      operatingSystem: operatingSystem,
      say: say,
    );
  }

  // Step 7, last: the gate judges the tree the move leaves, the entry and the
  // version among it, which stages such as publish and pana read.
  final outcome = await runGateStages(
    const [],
    root: root,
    shell: shell,
    say: say,
    stages: stages,
    environment: surroundings,
    operatingSystem: operatingSystem,
    interrupts: interrupts,
  );
  failed.addAll(_gateFailures(outcome));

  if (failed.isNotEmpty) {
    say(
      _failedLine(
        failed,
        what: 'move',
        finishedBy: finishedByRunningAgain
            ? '$updateCommand ${moved.shortCommit}'
            : null,
      ),
    );
    return 1;
  }
  if (surface.breaking) {
    say(
      'update: the API surface change is breaking: the next release is a '
      'major version.',
    );
    return breakingExit;
  }
  say('update: moved to ${moved.commit}.');
  return 0;
}

/// The release form of the command: `dart run craft_gate:update --release` a
/// version. It releases the pinned commit as it stands: no commit moves, and
/// [version] must be the version the pin gives, since a release is of the
/// commit the pin names at the version that commit gives. [committed] is the
/// pin the last commit holds, or null where it holds none.
///
/// The two places are the parent's, and come with its release: nothing here
/// chooses one. A place the command line does not name, [maven] or [swift],
/// stays as the pin's block gives it, so the same command run again changes
/// nothing; and where the pin has no block yet, it is the one the parent's
/// release says in its own file ([readParentRelease]). Where that file cannot
/// be taken the release is refused before anything is written, in the words
/// that say why, naming each option that gives a place in its stead.
///
/// 1. A run whose every file stands as the release writes it, the generated
///    files among them, changes nothing, says so, and ends 0.
/// 2. What the run needs of the machine is asked before anything is written:
///    the built parent, where a generator reads it or the gate's stages will,
///    and what the stages ask beforehand ([gateReady]).
/// 3. The Swift package of the release must hold the version's tag, asked of
///    git just before the pin is written, so a place nobody has released to
///    is refused by name and no build waits on it.
/// 4. `parent.yaml` gets the `release` block, edited as text and read back by
///    the one reader of the pin. Every generator runs, so the pin files take
///    the released form, which reads neither `CRAFTBRIDGE_PARENTS` nor a built
///    parent's folder; and then the gate runs, last, on the tree the release
///    leaves.
///
/// A refusal ends with the tree as it was. From the pin's write on every step
/// runs whatever fails, so a release stands whole, and each failed step is
/// named, with the command that finishes the release once the cause is
/// mended ([_failedLine]). Nothing the command does publishes, tags or
/// releases anything anywhere: it writes files of this repository and asks
/// pub and the gate to judge them, `pub publish` only ever asked by the
/// gate's `publish` stage, as a dry run.
Future<int> _release({
  required Parent? committed,
  required String version,
  required String? maven,
  required String? swift,
  required Parent pin,
  required Directory root,
  required Gate gate,
  required Shell shell,
  required void Function(String line) say,
  required Map<String, String> surroundings,
  required String? operatingSystem,
  required List<Stage> stages,
  required Stream<void>? interrupts,
}) async {
  if (version != pin.version) {
    say(
      'update: --release names $version, and ${pin.file.path} gives '
      '${pin.version} at ${pin.shortCommit}: a release is of the pinned '
      'commit at the version that commit gives.',
    );
    return 1;
  }
  // Each place as the command line names it, or else as the pin's block does,
  // or else, for the first release, as the parent's own release says. The
  // parent is asked only for a place nothing nearer gives.
  final ParentRelease places;
  if (maven != null && swift != null) {
    places = ParentRelease(maven: maven, swift: swift);
  } else {
    var given = pin.release;
    if (given == null) {
      try {
        given = await readParentRelease(pin);
      } on PinRefusal catch (refusal) {
        final options = [
          if (maven == null) _mavenOption,
          if (swift == null) _swiftOption,
        ].join(' and ');
        say('update: ${refusal.message}.');
        say(
          "update: a release's two places are the parent's, and its release "
          'says them in that file: nothing here chooses one. A person who '
          'knows them gives them with $options. Nothing changed.',
        );
        return 1;
      }
    }
    places = ParentRelease(
      maven: maven ?? given.maven,
      // The pattern is of the place it came with: a Maven repository the
      // command line names has none.
      pattern: maven == null ? given.pattern : null,
      swift: swift ?? given.swift,
    );
  }

  // The text of every file the release edits is read before any file
  // changes, and the pin's edit is made in memory once its places are known:
  // a file that cannot be edited is a refusal with the tree as it was.
  final String pinText;
  try {
    pinText = pin.file.readAsStringSync();
  } on FileSystemException catch (error) {
    say('update: ${pin.file.path} cannot be read: ${error.message}');
    return 1;
  }
  final newPinText = _pinWithRelease(pinText, pin, places);
  if (newPinText == null) {
    say(
      'update: ${pin.file.path} could not be edited to name the release: it '
      'is not written.',
    );
    return 1;
  }

  // The release that stands already changes nothing, and says so, as a move
  // onto the pin does. The pin alone does not say it stands: a run that
  // stopped or failed after writing it can leave its generated files behind.
  var behind = const <String>[];
  if (newPinText == pinText) {
    behind = await checkGenerators(
      root: root,
      shell: shell,
      environment: surroundings,
    );
    if (behind.isEmpty) {
      say('update: ${pin.version} stands released already: nothing changed.');
      if (committed == null || !_samePlaces(committed.release, pin.release)) {
        say(
          'update: the release is not committed: gate it before it is, as a '
          'release that stopped while the gate ran was not: $gateCommand',
        );
      }
      return 0;
    }
  }

  // A generator that reads the built parent runs on every run, and the gate's
  // native stages read it on every run but the one that says it has none, so
  // a machine without it is refused now rather than with the release written.
  if (runWithoutParent(surroundings) == null ||
      GeneratorRegistry.read(root).generators
          .any((generator) => generator.needsParent)) {
    final (:folder, :problem) = findBuiltParent(root, surroundings);
    if (folder == null) {
      say(
        'update: $problem. The generators and the gate a release runs read '
        'the built parent: nothing changed.',
      );
      return 1;
    }
  }
  if (!await gateReady(gate, stages)) {
    say(
      'update: the gate, which runs last, would refuse this machine: nothing '
      'changed.',
    );
    return 1;
  }

  for (final line in behind) {
    say('update: $line');
  }
  if (behind.isNotEmpty) {
    say(
      'update: the pin names this release and its files do not: writing '
      'them.',
    );
  }

  if (!await _swiftPackageHoldsTag(
    places.swift,
    version,
    shell: shell,
    root: root,
    say: say,
  )) {
    return 1;
  }
  try {
    _writeWhole(pin.file, newPinText);
  } on FileSystemException catch (error) {
    say('update: ${pin.file.path} could not be written: ${error.message}');
    return 1;
  }
  say('update: wrote ${pin.file.path}');

  final failed = <String>[];
  // A pin that names the release over files a failed generator left behind is
  // no release that stands, so the release run again writes them through.
  var finishedByRunningAgain = false;
  if (await runGenerate(
        arguments: const [],
        root: root,
        shell: shell,
        say: say,
        environment: surroundings,
      ) !=
      0) {
    failed.add('generate');
    finishedByRunningAgain = true;
  }
  final outcome = await runGateStages(
    const [],
    root: root,
    shell: shell,
    say: say,
    stages: stages,
    environment: surroundings,
    operatingSystem: operatingSystem,
    interrupts: interrupts,
  );
  failed.addAll(_gateFailures(outcome));
  if (failed.isNotEmpty) {
    say(
      _failedLine(
        failed,
        what: 'release',
        finishedBy: finishedByRunningAgain
            ? '$updateCommand --release $version'
            : null,
      ),
    );
    return 1;
  }
  say('update: released at $version.');
  return 0;
}

/// The steps a move or a release names failed for the gate it runs last:
/// `gate <stage>` for each stage the gate failed, or `gate` alone for a gate
/// that failed naming none, as a gate its stop reached between stages does.
Iterable<String> _gateFailures(GateOutcome outcome) => outcome.code == 0
    ? const []
    : outcome.failed.isEmpty
    ? const ['gate']
    : outcome.failed.map((stage) => 'gate $stage');

/// The line a move or a release ends with where the steps [failed] failed,
/// [what] standing in the tree as written: it names each step, and the
/// command that finishes [what] once the cause is mended. That is
/// [finishedBy], the command run again on the same pin, where a step failed
/// whose output such a run makes again, and otherwise the gate, which judges
/// what every other step leaves.
String _failedLine(
  List<String> failed, {
  required String what,
  required String? finishedBy,
}) {
  final finish = finishedBy == null
      ? '$gateCommand judges'
      : '$finishedBy finishes';
  return 'update: FAILED: ${failed.join(', ')}. The $what stands in the tree '
      'as written: once the cause is mended, $finish it.';
}

/// Where the move from [from] to [to] makes a plugin's recordings again: the
/// built parent of [to], with the commit of its engine, where that is another
/// engine than [from]'s; null where the move keeps the engine, whose
/// recordings stand. Throws a [PinRefusal] where either parent is not built
/// or names no engine.
({Directory parent, String engine})? _recordsAt(
  Parent from,
  Parent to,
  Map<String, String> environment,
) {
  final builtFrom = from.built(environment);
  final builtTo = to.built(environment);
  final before = engineCommitIn(builtFrom);
  final engine = engineCommitIn(builtTo);
  return before == engine ? null : (parent: builtTo, engine: engine);
}

/// What does not stand of the whole move from [from] to [to], written in the
/// repository at [root] and uncommitted, one line for each output of a step
/// that does not: each of the [recordings] the move makes again
/// ([_recordsAt]) that does not stand at the new engine
/// ([Recording.notMadeFrom]); and, only where every one of them stands, each
/// line [checkGenerators] answers of the generated files, since a run that
/// makes a set again runs every generator after it anyway. None where every
/// step stood. Throws a [PinRefusal] where the move makes recordings again
/// and a parent's engine cannot be read.
Future<List<String>> _notStanding({
  required Parent from,
  required Parent to,
  required List<Recording> recordings,
  required Directory root,
  required Shell shell,
  required Map<String, String> environment,
}) async {
  if (recordings.isNotEmpty) {
    if (_recordsAt(from, to, environment) case (:final engine, parent: _)?) {
      final behind = [
        for (final recording in recordings)
          if (recording.notMadeFrom(root, engine) case final why?)
            '${recording.name}: $why',
      ];
      if (behind.isNotEmpty) return behind;
    }
  }
  return checkGenerators(root: root, shell: shell, environment: environment);
}

/// The text of a `parent.yaml` with the pin's `release` block naming
/// [places]: the values replaced where they stand when the block is there, the
/// line of a pattern [places] has none of taken out, and the block written
/// whole under the version when it is not, at the indent the pin keeps its
/// keys at, so the file and its comments stay as they are. Null unless the
/// text that comes out is a pin the one reader reads back with exactly this
/// commit and version and these places.
String? _pinWithRelease(String text, Parent pin, ParentRelease places) {
  final YamlNode document;
  try {
    document = loadYamlNode(text, sourceUrl: pin.file.uri);
  } on YamlException {
    return null;
  }
  final Object? section = document is YamlMap ? document['craftbridge'] : null;
  if (section is! YamlMap) return null;
  var edited = text;
  final YamlNode? release = section.nodes['release'];
  if (release == null) {
    final YamlNode? version = section.nodes['version'];
    if (version == null) return null;
    final indent = ' ' * section.span.start.column;
    var at = version.span.end.offset;
    while (at < edited.length && edited[at] != '\n') {
      at++;
    }
    edited = edited.replaceRange(
      at,
      at,
      [
        '',
        '${indent}release:',
        '$indent  maven: ${places.maven}',
        // Quoted, since a bare word that begins with a bracket is a list.
        if (places.pattern case final pattern?) '$indent  pattern: "$pattern"',
        '$indent  swift: ${places.swift}',
      ].join('\n'),
    );
  } else {
    if (release is! YamlMap) return null;
    final YamlNode? mavenNode = release.nodes['maven'];
    final YamlNode? swiftNode = release.nodes['swift'];
    if (mavenNode == null || swiftNode == null) return null;
    // The later place first, so the earlier one's offsets still hold.
    final nodes = <(YamlNode, String?)>[
      (swiftNode, places.swift),
      (mavenNode, places.maven),
      if (release.nodes['pattern'] case final patternNode?)
        (patternNode, places.pattern),
    ]..sort((a, b) => b.$1.span.start.offset - a.$1.span.start.offset);
    for (final (node, value) in nodes) {
      final next = value == null
          ? _withoutLineOf(edited, 'pattern', node)
          : _withValue(edited, node, value);
      if (next == null) return null;
      edited = next;
    }
  }
  final read = _pinOfText(edited);
  return read != null &&
          read.commit == pin.commit &&
          read.version == pin.version &&
          _samePlaces(read.release, places)
      ? edited
      : null;
}

/// [text] without the line [node], the value of [key], stands on, a comment
/// beside it included. Null where the line begins with anything but that key,
/// as it does in a block written on one line, whose other values it holds.
String? _withoutLineOf(String text, String key, YamlNode node) {
  final start = node.span.start.offset - node.span.start.column;
  if (text.substring(start, node.span.start.offset).trim() != '$key:') {
    return null;
  }
  final end = text.indexOf('\n', node.span.end.offset);
  return text.replaceRange(start, end < 0 ? text.length : end + 1, '');
}

/// The node of the constraint on `dart_craft` in the package manifest [text],
/// when it is a version constraint written as text.
YamlNode? _dartCraftConstraint(String text) {
  final document = loadYamlNode(text);
  if (document is! YamlMap) return null;
  for (final section in ['dependencies', 'dev_dependencies']) {
    final Object? named = document[section];
    final YamlNode? node = named is YamlMap ? named.nodes[corePackage] : null;
    if (node != null && node.value is String) return node;
  }
  return null;
}

/// What [file] holds, or null where it cannot be read.
String? _textOrNull(File file) {
  try {
    return file.readAsStringSync();
  } on FileSystemException {
    return null;
  }
}

/// The version of Pigeon the lock file [text] names, as pub wrote it, or null
/// where there is no such text or it names none: the command's one reading of
/// which Pigeon a resolution took.
String? _lockPigeon(String? text) {
  if (text == null) return null;
  final Object? lockFile;
  try {
    lockFile = loadYaml(text);
  } on YamlException {
    return null;
  }
  final Object? packages = lockFile is YamlMap ? lockFile['packages'] : null;
  final Object? pigeon = packages is YamlMap ? packages['pigeon'] : null;
  final Object? version = pigeon is YamlMap ? pigeon['version'] : null;
  return version is String ? version : null;
}

/// How Pigeon's Swift is written for a language mode Swift 6 will not take
/// it in, and the shape swift_package writes that line in.
final _swift5Mode = RegExp(r',\n[ \t]*swiftLanguageModes: \[\.v5\]');

/// The move found Pigeon moved to [movedTo]: the Swift the swift_package
/// generator writes keeps a line that holds it under the Swift 5 language
/// mode, and whether that line still has to be there is what Pigeon's own
/// releases answer one way or the other. So the line is tried away: the tree
/// is copied as the publish stage copies it, the line is taken out of the
/// manifest the generator owns in the copy, and the copy's example app
/// builds — the same build of an app the gate's iOS road runs — which
/// compiles the copy's Swift of dart_craft with the line gone.
///
/// This is a report and nothing else: it never changes a file of the tree,
/// and nothing it finds fails a move. A tree that writes no Pigeon Swift, or
/// one whose manifest no longer holds the line, has nothing to try and says
/// nothing.
Future<void> _trySwift5LineWithout({
  required Gate gate,
  required Directory root,
  required List<Package> packages,
  required String movedTo,
  required String? operatingSystem,
  required void Function(String line) say,
}) async {
  void notTried(String why) => say(
    'update: pigeon moved to $movedTo: the Swift 5 line was not tried: $why.',
  );
  final registry = GeneratorRegistry.read(root);
  final Generator? swiftPackage = registry.generators
      .where(
        (generator) =>
            generator.ownsFile && generator.command.contains('--pigeon-swift'),
      )
      .firstOrNull;
  if (swiftPackage == null) return;
  final manifestFile = File(p.join(root.path, swiftPackage.path));
  final String manifest;
  try {
    manifest = manifestFile.readAsStringSync();
  } on FileSystemException {
    notTried('${swiftPackage.name} owns no file to take the line out of');
    return;
  }
  if (!manifest.contains('swiftLanguageModes: [.v5]')) return;
  if ((operatingSystem ?? Platform.operatingSystem) != 'macos') {
    notTried('this is no Mac, where the Swift of $corePackage builds');
    return;
  }
  final app = packages
      .where(
        (package) =>
            package.usesFlutter &&
            package.pluginPlatforms.isEmpty &&
            Directory(p.join(package.directory.path, 'ios')).existsSync(),
      )
      .firstOrNull;
  if (app == null) {
    notTried('$corePackage holds no example app to build its Swift in');
    return;
  }
  final copy = await cleanCopy(gate, 'update');
  if (copy == null) {
    notTried('no clean copy of the tree could be made to build in');
    return;
  }
  try {
    final edited = manifest.replaceFirst(_swift5Mode, '');
    if (edited == manifest) {
      notTried(
        'the line is written as no shape ${swiftPackage.name} writes it '
        'in, and only that shape is taken out',
      );
      return;
    }
    try {
      File(p.join(copy.path, swiftPackage.path)).writeAsStringSync(edited);
    } on FileSystemException catch (error) {
      notTried('the copy\'s manifest could not be written: ${error.message}');
      return;
    }
    final appCopy = Directory(
      p.join(copy.path, p.relative(app.directory.path, from: root.path)),
    );
    final int code;
    try {
      code = await gate.shell.run(app.tool, [
        'build',
        'ios',
        '--simulator',
        '--debug',
        '--no-codesign',
      ], directory: appCopy);
    } on ProcessException catch (error) {
      notTried('${app.tool} could not be started: ${error.message}');
      return;
    }
    if (code == 0) {
      say(
        'update: pigeon moved to $movedTo: the Swift of $corePackage builds '
        'without the Swift 5 line: it can come out of ${swiftPackage.name}.',
      );
    } else {
      say(
        'update: pigeon moved to $movedTo: the Swift of $corePackage does '
        'not build without the Swift 5 line yet: the line stays.',
      );
    }
  } finally {
    await copy.delete(recursive: true);
  }
}

/// The API surface of the built parent of [pin], or null after saying that
/// the parent is not built or holds none.
File? _surfaceOf(
  Parent pin,
  Map<String, String> environment,
  void Function(String line) say,
) {
  final Directory built;
  try {
    built = pin.built(environment);
  } on PinRefusal catch (refusal) {
    say('update: ${refusal.message}');
    return null;
  }
  final surface = builtApiSurface(built);
  if (!surface.existsSync()) {
    say(
      'update: ${surface.path} is missing: the built parent of ${pin.commit} '
      'carries no ${apiSurfaceModel.what} to compare with',
    );
    return null;
  }
  return surface;
}

/// What the parent's own program says of the two surface files.
typedef _Surface = ({
  /// Whether it says an app can break.
  bool breaking,

  /// The line the changelog carries.
  String summary,
});

/// Runs [surfaceProgram] on [old] and [new_] and says what it printed,
/// unchanged, or answers null after saying why it could not say. Its words
/// are the report: a line for each change, then a line that begins with `#`
/// and counts them, which is the summary.
Future<_Surface?> _surfaceChange({
  required File old,
  required File new_,
  required String commit,
  required Parent pin,
  required Shell shell,
  required void Function(String line) say,
  required Map<String, String> environment,
}) async {
  final result = await runParentProgram(
    commit,
    surfaceProgram,
    ['diff', old.path, new_.path],
    pin: pin,
    shell: shell,
    say: say,
    environment: environment,
  );
  if (result == null) return null;
  if (result.exitCode != 0 && result.exitCode != breakingExit) {
    say(
      'update: surface: $surfaceProgram ended with exit '
      '${result.exitCode}: ${result.stderr.trim()}',
    );
    return null;
  }
  final lines = result.stdout.trim().split('\n');
  for (final line in lines) {
    if (line.isNotEmpty) say('update: surface: $line');
  }
  final changes = [
    for (final line in lines)
      if (line.isNotEmpty && !line.startsWith('#')) line,
  ];
  final count = lines
      .where((line) => line.startsWith('#'))
      .map((line) => line.substring(1).trim())
      .lastOrNull;
  if (count == null) {
    say('update: surface: $surfaceProgram printed no count of the changes');
    return null;
  }
  final breaking = result.exitCode == breakingExit;
  final summary = changes.isEmpty
      ? 'The API surface is unchanged.'
      : 'The API surface changed: $count'
            '${breaking ? '; the next release is a major version' : ''}.';
  say('update: surface: ${summary.replaceFirst(RegExp(r'\.$'), '')}');
  return (breaking: breaking, summary: summary);
}

/// A published package of the repository, with the manifest's version and the
/// changelog a move writes, read once, so that a file that cannot be edited is
/// found before any file is written.
final class _Published {
  _Published({
    required this.package,
    required this.manifestFile,
    required this.manifest,
    required this.versionNode,
    required this.version,
    required this.changelogFile,
    required this.changelog,
  });

  /// The package itself.
  final Package package;

  /// Its manifest, and what the manifest holds.
  final File manifestFile;
  final String manifest;

  /// The manifest's version, as the node that holds it and its text.
  final YamlNode versionNode;
  final String version;

  /// Its changelog, and what the changelog holds.
  final File changelogFile;
  final String changelog;

  /// The version the last commit holds: a move that stopped raises a package
  /// whose version the last commit still gives, and writes no second entry
  /// beside the one it wrote there, and leaves a package it had raised.
  String? committedVersion;
}

/// Why a file a move must edit cannot be edited, with the one line that says
/// so: read as a refusal, never thrown out of the command.
final class _Refusal implements Exception {
  _Refusal(this.problem);
  final String problem;
}

/// The files a move edits, read once: the pin, and every published package's
/// manifest and changelog, so that a file that cannot be edited is found
/// before any file is written. The core package stands last among them, so
/// its raised version is the last file a move edits.
final class _Edits {
  _Edits._(this.root, this.packages, this.problem);

  /// Reads what the move edits in the repository at [root]: each one of the
  /// [published] packages' version and changelog, the core package last.
  factory _Edits.read(Directory root, List<Package> published) {
    final ordered = [...published]
      ..sort((a, b) {
        final coreA = a.name == corePackage ? 1 : 0;
        final coreB = b.name == corePackage ? 1 : 0;
        return coreA != coreB ? coreA - coreB : a.name.compareTo(b.name);
      });
    try {
      return _Edits._(root, [
        for (final package in ordered) _readOne(package),
      ], null);
    } on _Refusal catch (refusal) {
      return _Edits._(root, const [], refusal.problem);
    } on FileSystemException catch (error) {
      return _Edits._(
        root,
        const [],
        '${error.path ?? root.path} cannot be read: ${error.message}',
      );
    }
  }

  /// One published package's version and changelog, refused in words when
  /// either cannot be raised or written.
  static _Published _readOne(Package package) {
    final manifestFile = File(p.join(package.directory.path, _manifest));
    final manifest = manifestFile.readAsStringSync();
    final YamlNode pubspec;
    try {
      pubspec = loadYamlNode(manifest, sourceUrl: manifestFile.uri);
    } on YamlException catch (error) {
      throw _Refusal('${manifestFile.path} does not parse: ${error.message}');
    }
    final YamlNode? versionNode = pubspec is YamlMap
        ? pubspec.nodes['version']
        : null;
    final version = versionNode?.value;
    if (version is! String || raisedVersion(version) == null) {
      throw _Refusal(
        '${manifestFile.path}: version ${version ?? 'is missing'} is no '
        'three numbers joined by dots, whose leftmost non-zero digit can be '
        'raised',
      );
    }
    if (_withValue(manifest, versionNode!, raisedVersion(version)!) == null) {
      throw _Refusal(
        '${manifestFile.path}: version $version is written in a way that '
        'cannot be edited in place',
      );
    }
    final changelog = File(p.join(package.directory.path, changelogFile));
    if (!changelog.existsSync()) {
      throw _Refusal(
        '${changelog.path} is missing: the move writes its entry there',
      );
    }
    return _Published(
      package: package,
      manifestFile: manifestFile,
      manifest: manifest,
      versionNode: versionNode,
      version: version,
      changelogFile: changelog,
      changelog: changelog.readAsStringSync(),
    );
  }

  /// The repository's top folder.
  final Directory root;

  /// Every published package's version and changelog, the core's last.
  final List<_Published> packages;

  /// Why a file cannot be edited, or null.
  final String? problem;

  /// The files [writeRelease] has written so far, named from the repository's
  /// root, for the line that names them.
  final List<String> release = [];

  /// The core package's version, which says whether a move that stopped has
  /// reached its last file: the command names it when it finishes a move.
  String? get version => _byName(corePackage)?.version;

  /// The repository's pin file.
  File get pinFile => File(p.join(root.path, parentFile));

  _Published? _byName(String name) {
    for (final one in packages) {
      if (one.package.name == name) return one;
    }
    return null;
  }

  /// The text of `parent.yaml` with the commit and the version of [to], or
  /// null when either cannot be written where the file names it. What it
  /// writes is read again by the one reader of the pin, and answers null
  /// unless that reads [to] back.
  String? pin(Parent from, Parent to) {
    final String text;
    final YamlNode document;
    try {
      text = from.file.readAsStringSync();
      document = loadYamlNode(text, sourceUrl: from.file.uri);
    } on YamlException {
      return null;
    } on FileSystemException {
      return null;
    }
    final section = document is YamlMap ? document['craftbridge'] : null;
    if (section is! YamlMap) return null;
    var edited = text;
    // The later place first, so the earlier one's offsets still hold.
    final nodes = [
      (section.nodes['commit']!, to.commit),
      (section.nodes['version']!, to.version),
    ]..sort((a, b) => b.$1.span.start.offset - a.$1.span.start.offset);
    for (final (node, value) in nodes) {
      final next = _withValue(edited, node, value);
      if (next == null) return null;
      edited = next;
    }
    final read = _pinOfText(edited);
    return read != null &&
            read.commit == to.commit &&
            read.version == to.version
        ? edited
        : null;
  }

  /// Writes each published package's entry for the move from [from] to [to]
  /// and its raised version, the core package last, so its version is the
  /// last file a move edits and a move that stopped before its end is found
  /// by a version the last commit still gives. A package the last commit no
  /// longer gives the version for was raised already, and stands: the core's
  /// new version is what every constraint on it follows, and an entry a move
  /// that stopped had written is not written twice. [surface] is what the
  /// parent's own program said of the API surface.
  void writeRelease({
    required Parent from,
    required Parent to,
    required String surface,
    required bool finishing,
  }) {
    final coreRaised = raisedVersion(_byName(corePackage)!.version)!;
    for (final one in packages) {
      final raised = raisedVersion(one.version)!;
      if (one.committedVersion != null && one.committedVersion != one.version) {
        continue;
      }
      var edited = _withValue(one.manifest, one.versionNode, raised)!;
      if (one.package.name != corePackage) {
        final constraint = _dartCraftConstraint(edited);
        if (constraint != null) {
          edited = _withValue(edited, constraint, '^$coreRaised') ?? edited;
        }
      }
      if (!finishing || newestSection(one.changelog) != raised) {
        final entry =
            '${sectionHeading(raised)}\n\n'
            '- Built against CraftBridge `${to.shortCommit}`, moved from '
            '`${from.shortCommit}`. $surface\n';
        _writeWhole(one.changelogFile, changelogWith(one.changelog, entry));
        release.add(p.relative(one.changelogFile.path, from: root.path));
      }
      _writeWhole(one.manifestFile, edited);
      release.add(p.relative(one.manifestFile.path, from: root.path));
    }
  }
}
