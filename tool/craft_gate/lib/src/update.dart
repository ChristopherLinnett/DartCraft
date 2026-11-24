import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'gate.dart';
import 'generators.dart';
import 'packages.dart';
import 'parent.dart';
import 'parent_build.dart';
import 'pins.dart';
import 'shell.dart';
import 'stages.dart';

/// The command that moves a repository to another CraftBridge commit, as its
/// own usage line and every refusal that sends someone to it name it.
const updateCommand = 'dart run craft_gate:update';

/// The command line of [updateCommand].
const updateUsage =
    'usage: $updateCommand <craftbridge-commit> [--dartcraft <dartcraft-commit>]';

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

/// The whole text of [updateScriptFile], which every Craft Dart repository
/// holds, executable, and which only calls the command: the command is one
/// definition here, and a script that did more would be a second one.
const updateScript = r'''#!/usr/bin/env bash
# Moves this repository to another commit of its parent, CraftBridge:
#
#   tool/update.sh <craftbridge-commit> [--dartcraft <dartcraft-commit>]
#
# The command is one definition, `dart run craft_gate:update`, which every Craft Dart repository runs; this
# script only calls it from the repository's root.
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

/// The file a repository's changelog is, where the move writes its entry.
const changelogFile = 'CHANGELOG.md';

/// The package manifest the version is raised in.
const _manifest = Package.manifest;

/// The lock file pub writes beside the manifest, which a plugin repository's
/// move changes with the override.
const _lockFile = Package.lockFile;

/// The branch of DartCraft a plugin repository takes DartCraft from: a
/// commit it does not reach is no merged DartCraft.
const _coreMain = 'main';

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

/// The changelog [text] with [entry], a section of its own form, before the
/// section of the earliest release it names: the newest entry stands first.
String changelogWith(String text, String entry) {
  final first = RegExp(r'^## ', multiLine: true).firstMatch(text);
  if (first == null) {
    return '${text.trimRight()}\n\n$entry';
  }
  return '${text.substring(0, first.start)}$entry\n${text.substring(first.start)}';
}

/// The heading of the newest section of the changelog [text], or null when
/// it has none.
String? _newestHeading(String text) =>
    RegExp(r'^## .*$', multiLine: true).firstMatch(text)?.group(0)?.trimRight();

/// The pin [text], the words of a `parent.yaml`, gives, as the one reader of
/// the pin reads it, or null when that reader refuses it: the file is read
/// from a scratch folder of its own, since the reader reads a repository's.
Parent? _pinOfText(String text) {
  final Directory check;
  try {
    check = Directory.systemTemp.createTempSync('craft-gate-pin-');
  } on FileSystemException {
    return null;
  }
  try {
    File(p.join(check.path, parentFile)).writeAsStringSync(text);
    return Parent.read(check);
  } on PinRefusal {
    return null;
  } on FileSystemException {
    return null;
  } finally {
    check.deleteSync(recursive: true);
  }
}

/// The `version` the package manifest [text] gives, or null.
String? _versionIn(String text) {
  try {
    final Object? pubspec = loadYaml(text);
    final Object? version = pubspec is YamlMap ? pubspec['version'] : null;
    return version is String ? version : null;
  } on YamlException {
    return null;
  }
}

/// What the last commit of the repository at [root] holds of what a move
/// writes, as git gives it: its pin, and its package's version where its
/// manifest gives one. Null where that commit holds no pin the reader takes,
/// as a repository with no commit yet holds none.
Future<({Parent pin, String? version})?> _committedIn(
  Directory root,
  Shell shell,
) async {
  Future<String?> committed(String file) =>
      shell.read('git', ['show', 'HEAD:./$file'], directory: root);
  final text = await committed(parentFile);
  final pin = text == null ? null : _pinOfText(text);
  if (pin == null) return null;
  final manifest = await committed(_manifest);
  return (pin: pin, version: manifest == null ? null : _versionIn(manifest));
}

/// Moves the repository at [root] to another commit of its parent,
/// CraftBridge: `dart run craft_gate:update <craftbridge-commit>`, the one
/// command that does it, so the diff of a move is the pin, the generated
/// files, the package's version and its changelog.
///
/// [arguments] are the commit, an id as git abbreviates it or in full, and in
/// a plugin repository, for a DartCraft commit that is not the head of
/// DartCraft's `main`, `--dartcraft <commit>`. Which kind of repository this
/// is comes from what the gate reads, the root package's dependencies
/// ([takesCoreFromPub]), so no flag can say it wrongly.
///
/// In a repository that takes CraftBridge itself:
/// 1. the commit is resolved to its full form in the command's own clone and
///    refused unless CraftBridge's `main` reaches it;
/// 2. the commit that is the pin changes nothing, says so, and ends;
/// 3. the parent is built when its folder is absent, by [runParentBuild]'s
///    own code, and the parent's own program says what changed in its API
///    surface ([surfaceProgram]), never this code;
/// 4. `parent.yaml` gets the commit and the version the parent gives at it;
/// 5. every generator runs ([runGenerate]);
/// 6. the changelog gets its entry, and then the package's version its
///    leftmost non-zero digit raised, and pub resolves the manifest again;
/// 7. the gate runs, on the tree the move leaves; what its stages ask of the
///    machine beforehand ([gateReady]), Xcode and a simulator named for the
///    `ios` stage, is asked before step 3, so a machine that lacks it is
///    refused with the tree untouched, and a tool a stage finds lacking only
///    when it runs fails that stage with the move whole.
///
/// In a repository that takes it through `dart_craft`, the DartCraft commit
/// is the head of DartCraft's `main`, read from the repository the override
/// file takes DartCraft from, or the one `--dartcraft` names, which that
/// `main` must reach; it is refused unless its own pin is the CraftBridge
/// commit named. Then the two surfaces are compared, the DartCraft commit
/// goes into the one `pubspec_overrides.yaml`, `pub get` runs, and a
/// `parent.yaml` that would differ from the resolved `dart_craft`'s is
/// refused with the tree as it was; then steps 4 to 7, the constraint on
/// `dart_craft` following its new version.
///
/// A failure before step 4 leaves the tree untouched. From step 4 on every
/// step runs, so the move stands whole whatever fails, and each failed step
/// is named at the end. The version is the last file a move edits, so a
/// move that stopped before its end (a process killed, a machine that went
/// down) leaves a pin the last commit does not hold beside the version the
/// last commit gives: a run on that pin finishes the move from the last
/// commit's pin, and a run to any other commit is refused while a move stands
/// in the tree uncommitted, so that every move is a commit of its own.
///
/// Answers 0 for an update that stands, and for one that changed nothing;
/// [breakingExit] for a surface change that breaks an app, where the next
/// release is a major version; 1 for a refusal or a step that failed; and
/// [usageError] for a command line it cannot take. A failure outranks a
/// breaking change, since 2 means a breaking change and nothing else.
///
/// The stages the gate runs are [stages], every stage by default, on
/// [operatingSystem], the process's own by default.
Future<int> runUpdate(
  List<String> arguments, {
  required Directory root,
  required Shell shell,
  required void Function(String line) say,
  Map<String, String>? environment,
  String? operatingSystem,
  List<Stage> stages = allStages,
}) async {
  String? named;
  String? dartcraft;
  for (var index = 0; index < arguments.length; index++) {
    final argument = arguments[index];
    if (argument == '--dartcraft') {
      if (dartcraft != null) {
        say('update: --dartcraft is given twice: $updateUsage');
        return usageError;
      }
      if (index + 1 == arguments.length) {
        say('update: --dartcraft names no commit: $updateUsage');
        return usageError;
      }
      dartcraft = arguments[++index];
      if (!isCommitText(dartcraft)) {
        say(
          'update: $dartcraft is no DartCraft commit: a commit is '
          '$commitForm: $updateUsage',
        );
        return usageError;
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
  if (named == null) {
    say('update: no commit is named: $updateUsage');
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
  final package = rootPackageOf(packages, root);
  if (package == null) {
    say('update: ${root.path} holds no $_manifest: it is no package to move');
    return 1;
  }
  final through = takesCoreFromPub(package);
  if (!through && dartcraft != null) {
    say(
      'update: this repository takes CraftBridge itself, and no DartCraft '
      'commit moves with it: --dartcraft is for a repository that depends on '
      '$corePackage: $updateUsage',
    );
    return usageError;
  }

  final surroundings = environment ?? Platform.environment;
  if (parentsFolder(surroundings) == null) {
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

  // The text of every file the move edits is read, and its edit made in
  // memory, before any file changes: a file that cannot be edited is a
  // refusal with the tree as it was.
  final edits = _Edits.read(root, package);
  if (edits.problem case final problem?) {
    say('update: $problem');
    return 1;
  }

  // A pin the last commit does not hold is a move that stands in the tree
  // uncommitted. The version is the last file a move edits, so one that is
  // still the last commit's is a move that stopped before its end.
  final committed = await _committedIn(root, shell);
  final Parent? standing =
      committed != null && committed.pin.commit != pin.commit
      ? committed.pin
      : null;
  final Parent? unfinished =
      standing != null && committed?.version == edits.version?.text
      ? standing
      : null;
  // A run on the pin changes nothing. A move to it that stands uncommitted
  // may have stopped while the gate judged it, so the gate is named.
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

  bool refusedOverStanding() {
    if (standing == null) return false;
    if (unfinished != null) {
      // Committed as it stands, a move that stopped holds a pin with no entry
      // and no raised version, which a run on that pin takes for a pin
      // already: so it is never told to commit it.
      say(
        'update: ${pin.file.path} names ${pin.commit}, and the last commit '
        '${standing.commit}: the move to it stopped before its end. Finish it '
        'with $updateCommand ${pin.shortCommit} before moving again, or put '
        'back what it wrote as the last commit holds it; committed as it '
        'stands, it would pass for a move that was made.',
      );
      return true;
    }
    say(
      'update: ${pin.file.path} names ${pin.commit}, and the last commit '
      '${standing.commit}: the move to it is not committed. Commit it, or put '
      'back what it wrote as the last commit holds it, before moving again: '
      'each move is a commit of its own.',
    );
    return true;
  }

  // The pin the move goes from: the tree's, or for a move that stopped before
  // its end, the last commit's.
  final Parent from;
  final ParentCommit to;
  final bool finishing;
  // The DartCraft commit a plugin repository takes, for its entry.
  String? taken;
  if (through) {
    if (pin.commit.startsWith(named)) {
      if (dartcraft != null && dartcraft != edits.dartcraftCommit) {
        say(
          'update: DartCraft $dartcraft is not the commit taken, '
          '${edits.dartcraftCommit}, but the CraftBridge commit is the pin: '
          'DartCraft moves with a move of the parent, so name the CraftBridge '
          'commit of that DartCraft.',
        );
        return 1;
      }
      if (unfinished == null) {
        unchanged();
        return 0;
      }
      // The override and the lock were written before the pin, once pub had
      // resolved them, so the dart_craft resolved is the one taken.
      final core = await resolvedCore(package, (line) => say('update: $line'));
      if (core == null) return 1;
      if (core.pin.commit != pin.commit) {
        say(
          'update: ${core.pin.file.path}, of the $corePackage pub resolved, '
          'names ${core.pin.commit}, not ${pin.commit}: a repository is built '
          'against the parent of the $corePackage it takes. Put back what the '
          'move wrote as the last commit holds it, and move again.',
        );
        return 1;
      }
      edits.coreVersion = _coreVersionIn(core.folder, say);
      if (edits.coreVersion == null) return 1;
      from = unfinished;
      to = (commit: core.pin.commit, version: core.pin.version);
      finishing = true;
      taken = edits.dartcraftCommit;
    } else {
      if (refusedOverStanding()) return 1;
      final head = await _dartCraftAt(
        edits.dartcraftUrl!,
        dartcraft,
        shell: shell,
        say: say,
      );
      if (head == null) return 1;
      if (!head.pin.commit.startsWith(named)) {
        final which = dartcraft == null
            ? "the head of DartCraft's $_coreMain, ${head.commit},"
            : 'DartCraft ${head.commit}';
        say(
          'update: $which is built against CraftBridge ${head.pin.commit}, '
          'not $named: a plugin repository moves to the parent of the '
          'DartCraft it takes. Move DartCraft to $named first, or name with '
          '--dartcraft a merged DartCraft commit built against it.',
        );
        return 1;
      }
      from = pin;
      to = (commit: head.pin.commit, version: head.pin.version);
      finishing = false;
      taken = head.commit;
    }
  } else {
    final resolved = await resolveParentCommit(
      named,
      pin: pin,
      shell: shell,
      say: say,
      environment: surroundings,
    );
    if (resolved == null) return 1;
    if (resolved.commit == pin.commit) {
      if (unfinished == null) {
        unchanged();
        return 0;
      }
      from = unfinished;
      finishing = true;
    } else {
      if (refusedOverStanding()) return 1;
      from = pin;
      finishing = false;
    }
    to = resolved;
  }
  final moved = Parent(
    file: pin.file,
    repository: pin.repository,
    commit: to.commit,
    version: to.version,
  );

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

  // The two surfaces, and what the parent's own program says of them, before
  // anything is written: a parent that is not built, or a program that cannot
  // say, is a refusal with the tree as it was. The old pin's surface is asked
  // for before a build, so a refusal comes before anything is built.
  final oldSurface = _surfaceOf(from, surroundings, say);
  if (oldSurface == null) return 1;
  if (!through &&
      await runParentBuild(
            ['build', to.commit],
            root: root,
            shell: shell,
            say: say,
            environment: surroundings,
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

  if (through && !finishing) {
    edits.coreVersion = await _takeDartCraft(
      to: to,
      dartcraft: taken!,
      edits: edits,
      root: root,
      package: package,
      gate: gate,
      say: say,
    );
    if (edits.coreVersion == null) return 1;
  }

  say(
    finishing
        ? 'update: the move from ${from.shortCommit} to ${moved.shortCommit} '
              'stopped before its end: its pin is written, and the version '
              '${edits.version!.text} is the last commit\'s. Finishing it.'
        : 'update: moving ${from.shortCommit} to ${moved.shortCommit}',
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

  // Step 5.
  if (await runGenerate(
        arguments: const [],
        root: root,
        shell: shell,
        say: say,
        environment: surroundings,
      ) !=
      0) {
    failed.add('generate');
  }

  // Step 6, whatever failed before: a move left without its entry and its
  // version would be found unfinished by the next run, and finished then.
  final raised = raisedVersion(edits.version!.text)!;
  try {
    edits.writeRelease(
      from: from,
      to: moved,
      dartcraft: taken,
      surface: surface.summary,
      // An entry the move that stopped had written is not written twice.
      withEntry: !finishing || _newestHeading(edits.changelog) != '## $raised',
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
  say('update: wrote ${edits.release.join(', ')}');
  // A manifest edited after its lock was written reads to pub as one not yet
  // resolved, and the first `dart run` of the gate would resolve it again
  // under a generator, which the generated stage fails for the lock it
  // rewrites: the resolution is made for the manifest the move wrote.
  if (await gate.pubGet(package) != 0) failed.add('pub get');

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
  );
  failed.addAll(outcome.failed.map((stage) => 'gate $stage'));

  if (failed.isNotEmpty) {
    say(
      'update: FAILED: ${failed.join(', ')}. The move stands in the tree as '
      'written, to mend and gate again.',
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

/// The DartCraft commit a plugin repository moves to, with the pin it gives,
/// or null after saying why there is none: [named], which DartCraft's `main`
/// must reach, or the head of that `main` when none is named.
///
/// DartCraft's `main` is fetched from [url], the repository the override file
/// takes DartCraft from, into a scratch repository the command makes for the
/// question and removes, so nothing of the tree is written to answer it.
Future<({String commit, Parent pin})?> _dartCraftAt(
  String url,
  String? named, {
  required Shell shell,
  required void Function(String line) say,
}) async {
  final Directory scratch;
  try {
    scratch = await Directory.systemTemp.createTemp('craft-gate-dartcraft-');
  } on FileSystemException catch (error) {
    say('update: no scratch folder for DartCraft: ${error.message}');
    return null;
  }
  Future<String?> git(List<String> arguments) async =>
      (await shell.read('git', arguments, directory: scratch))?.trim();
  try {
    if (await git(['init', '--quiet', '--bare']) == null ||
        await shell.run('git', [
              'fetch',
              '--quiet',
              url,
              'refs/heads/$_coreMain',
            ], directory: scratch) !=
            0) {
      say(
        "update: DartCraft's $_coreMain could not be fetched from $url, the "
        'repository $overridesFile takes DartCraft from: nothing changed.',
      );
      return null;
    }
    final head = await git(['rev-parse', '--verify', 'FETCH_HEAD^{commit}']);
    if (head == null) {
      say(
        "update: the fetch of DartCraft's $_coreMain from $url brought no "
        'commit: nothing changed.',
      );
      return null;
    }
    final commit = named ?? head;
    if (await git(['merge-base', '--is-ancestor', commit, head]) == null) {
      say(
        "update: DartCraft's $_coreMain at $url does not reach $commit: a "
        'plugin repository takes a merged DartCraft commit, one '
        '$_coreMain reaches.',
      );
      return null;
    }
    final text = await git(['show', '$commit:$parentFile']);
    final pin = text == null ? null : _pinOfText(text);
    if (pin == null) {
      say(
        'update: DartCraft $commit holds no $parentFile the reader of the pin '
        'takes: it gives no CraftBridge commit to move to.',
      );
      return null;
    }
    return (commit: commit, pin: pin);
  } finally {
    await scratch.delete(recursive: true);
  }
}

/// The version the `dart_craft` resolved in [folder] gives in its manifest,
/// which the constraint on it follows, or null after saying it gives none.
String? _coreVersionIn(Directory folder, void Function(String line) say) {
  final manifest = File(p.join(folder.path, _manifest));
  String? version;
  try {
    version = _versionIn(manifest.readAsStringSync());
  } on FileSystemException {
    version = null;
  }
  if (version == null) {
    say(
      'update: ${manifest.path} gives no version: the constraint on '
      '$corePackage has none to follow.',
    );
  }
  return version;
}

/// In a repository that takes CraftBridge through `dart_craft`: takes the
/// DartCraft commit [dartcraft] into the one override file, resolves
/// the packages, and answers the version of the resolved `dart_craft`, which
/// the constraint on it follows, or null after saying why not.
///
/// A resolved `dart_craft` whose pin is not [to], so a `parent.yaml` that
/// would differ from it, is refused, and then the override file and the lock
/// file are put back as they were and resolved again, so the tree is as it
/// was.
Future<String?> _takeDartCraft({
  required ParentCommit to,
  required String dartcraft,
  required _Edits edits,
  required Directory root,
  required Package package,
  required Gate gate,
  required void Function(String line) say,
}) async {
  final overrides = File(p.join(root.path, overridesFile));
  final lock = File(p.join(root.path, _lockFile));
  final String? lockBefore;
  try {
    lockBefore = lock.existsSync() ? lock.readAsStringSync() : null;
  } on FileSystemException catch (error) {
    say('update: ${lock.path} cannot be read: ${error.message}');
    return null;
  }
  final overridesBefore = edits.overrides!.text;
  Future<void> putBack() async {
    try {
      _writeWhole(overrides, overridesBefore);
      if (lockBefore != null) _writeWhole(lock, lockBefore);
    } on FileSystemException catch (error) {
      say(
        'update: ${error.path ?? overrides.path} could not be put back: '
        '${error.message}: restore it by hand.',
      );
    }
    // The resolution the tree held is restored, which pub writes beside the
    // files it reads.
    await gate.pubGet(package);
  }

  try {
    _writeWhole(overrides, edits.overridesWith(dartcraft));
  } on FileSystemException catch (error) {
    say('update: ${overrides.path} could not be written: ${error.message}');
    return null;
  }
  if (await gate.pubGet(package) != 0) {
    say(
      'update: ${package.tool} pub get failed with DartCraft $dartcraft: the '
      'override file and the lock file are put back.',
    );
    await putBack();
    return null;
  }
  final core = await resolvedCore(package, (line) => say('update: $line'));
  if (core == null) {
    say('update: the override file and the lock file are put back.');
    await putBack();
    return null;
  }
  final theirs = core.pin;
  if (theirs.commit != to.commit || theirs.version != to.version) {
    say(
      'update: ${edits.pinFile.path} would name CraftBridge ${to.commit} at '
      '${to.version}, but ${theirs.file.path}, the $corePackage DartCraft '
      '$dartcraft resolves to, names ${theirs.commit} at ${theirs.version}: '
      'a repository is built against the parent of the $corePackage it '
      'takes. The override file and the lock file are put back.',
    );
    await putBack();
    return null;
  }
  final version = _coreVersionIn(core.folder, say);
  if (version == null) {
    say('update: the override file and the lock file are put back.');
    await putBack();
  }
  return version;
}

/// The files a move edits, read once: each one's text, and each edit made in
/// memory from it, so that a file that cannot be edited is found before any
/// file is written.
final class _Edits {
  _Edits._(
    this.root,
    this.package,
    this.manifest,
    this.changelog,
    this.version,
    this.dartcraftCommit,
    this.dartcraftUrl,
    this.overrides,
    this.problem,
  );

  /// Reads what the move edits in the repository at [root] whose root
  /// package is [package]: the manifest's version, the changelog, and in a
  /// plugin repository the override file.
  factory _Edits.read(Directory root, Package package) {
    _Edits refused(String problem) =>
        _Edits._(root, package, '', '', null, null, null, null, problem);
    try {
      return _Edits._read(root, package, refused);
    } on FileSystemException catch (error) {
      return refused(
        '${error.path ?? root.path} cannot be read: ${error.message}',
      );
    }
  }

  static _Edits _read(
    Directory root,
    Package package,
    _Edits Function(String problem) refused,
  ) {
    final manifestFile = File(p.join(root.path, _manifest));
    final manifest = manifestFile.readAsStringSync();
    final YamlNode pubspec;
    try {
      pubspec = loadYamlNode(manifest, sourceUrl: manifestFile.uri);
    } on YamlException catch (error) {
      return refused('${manifestFile.path} does not parse: ${error.message}');
    }
    final YamlNode? versionNode = pubspec is YamlMap
        ? pubspec.nodes['version']
        : null;
    final version = versionNode?.value;
    if (version is! String || raisedVersion(version) == null) {
      return refused(
        '${manifestFile.path}: version ${version ?? 'is missing'} is no '
        'three numbers joined by dots, whose leftmost non-zero digit can be '
        'raised',
      );
    }
    if (_withValue(manifest, versionNode!, raisedVersion(version)!) == null) {
      return refused(
        '${manifestFile.path}: version $version is written in a way that '
        'cannot be edited in place',
      );
    }
    final changelogPath = File(p.join(root.path, changelogFile));
    if (!changelogPath.existsSync()) {
      return refused(
        '${changelogPath.path} is missing: the move writes its entry there',
      );
    }
    String? commit;
    String? url;
    YamlNode? ref;
    String? overridesText;
    if (takesCoreFromPub(package)) {
      final file = File(p.join(root.path, overridesFile));
      if (!file.existsSync()) {
        return refused(
          '${file.path} is missing: a plugin repository takes DartCraft '
          'there, once',
        );
      }
      overridesText = file.readAsStringSync();
      final YamlNode document;
      try {
        document = loadYamlNode(overridesText, sourceUrl: file.uri);
      } on YamlException catch (error) {
        return refused('${file.path} does not parse: ${error.message}');
      }
      final named = document is YamlMap
          ? document['dependency_overrides']
          : null;
      final refs = <YamlNode>[];
      for (final name in dartCraftPackages) {
        final Object? spec = named is YamlMap ? named[name] : null;
        final Object? git = spec is YamlMap ? spec['git'] : null;
        final YamlNode? node = git is YamlMap ? git.nodes['ref'] : null;
        if (node != null && !refs.any((known) => identical(known, node))) {
          refs.add(node);
        }
        if (name == corePackage && git is YamlMap && git['url'] is String) {
          url = git['url'] as String;
        }
      }
      if (refs.length != 1 || refs.single.value is! String || url == null) {
        return refused(
          '${file.path} does not write DartCraft\'s repository and commit '
          'once, as one anchor the $corePackage and $gatePackage overrides '
          'share: the gate\'s pins stage names what is wrong',
        );
      }
      ref = refs.single;
      commit = ref.value as String;
      if (_withValue(overridesText, ref, commit) == null) {
        return refused(
          '${file.path}: DartCraft\'s commit is written in a way that cannot '
          'be edited in place',
        );
      }
    }
    return _Edits._(
      root,
      package,
      manifest,
      changelogPath.readAsStringSync(),
      (node: versionNode, text: version),
      commit,
      url,
      ref == null ? null : (node: ref, text: overridesText!),
      null,
    );
  }

  /// The repository's top folder.
  final Directory root;

  /// Its root package.
  final Package package;

  /// What the package's manifest holds.
  final String manifest;

  /// What the changelog holds.
  final String changelog;

  /// The manifest's version, as the node that holds it and its text.
  final ({YamlNode node, String text})? version;

  /// The DartCraft commit the override file writes, in a plugin repository.
  final String? dartcraftCommit;

  /// The repository the override file takes DartCraft from, in a plugin
  /// repository.
  final String? dartcraftUrl;

  /// The override file's anchored commit, as the node that holds it and the
  /// file's text, in a plugin repository.
  final ({YamlNode node, String text})? overrides;

  /// Why a file cannot be edited, or null.
  final String? problem;

  /// The version of the `dart_craft` the move resolved, which the constraint
  /// on it follows.
  String? coreVersion;

  /// The files [writeRelease] has written so far, in the order it writes
  /// them, for a line that names them.
  final List<String> release = [];

  /// The repository's pin file.
  File get pinFile => File(p.join(root.path, parentFile));

  /// The override file's text with [commit] as DartCraft's commit.
  String overridesWith(String commit) =>
      _withValue(overrides!.text, overrides!.node, commit)!;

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

  /// Writes the changelog's entry for the move from [from] to [to], when
  /// [withEntry], and then the package's raised version, with everything that
  /// names the version following it: the constraint on `dart_craft` in a
  /// plugin repository. The version is written last, so a move that stops
  /// before its end is found by a version the last commit still gives.
  /// [dartcraft] is the DartCraft commit taken there, and [surface] what the
  /// parent's own program said of the API surface.
  void writeRelease({
    required Parent from,
    required Parent to,
    required String? dartcraft,
    required String surface,
    required bool withEntry,
  }) {
    final raised = raisedVersion(version!.text)!;
    var edited = _withValue(manifest, version!.node, raised)!;
    if (coreVersion case final core?) {
      final constraint = _constraintOn(edited);
      if (constraint != null) {
        edited = _withValue(edited, constraint, '^$core') ?? edited;
      }
    }
    if (withEntry) {
      final taken = dartcraft == null
          ? 'Built against CraftBridge'
          : 'Takes DartCraft `${dartcraft.substring(0, 12)}`, built against '
                'CraftBridge';
      final entry =
          '## $raised\n\n'
          '- $taken `${to.shortCommit}`, moved from `${from.shortCommit}`. '
          '$surface\n';
      _writeWhole(
        File(p.join(root.path, changelogFile)),
        changelogWith(changelog, entry),
      );
      release.add(changelogFile);
    }
    _writeWhole(File(p.join(root.path, _manifest)), edited);
    release.add(_manifest);
  }

  /// The node of the constraint on `dart_craft` in [text], the manifest as it
  /// stands, when it is a version constraint written as text.
  YamlNode? _constraintOn(String text) {
    final document = loadYamlNode(text);
    if (document is! YamlMap) return null;
    for (final section in ['dependencies', 'dev_dependencies']) {
      final Object? named = document[section];
      final YamlNode? node = named is YamlMap ? named.nodes[corePackage] : null;
      if (node != null && node.value is String) return node;
    }
    return null;
  }
}
