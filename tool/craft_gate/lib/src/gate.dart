import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'packages.dart';
import 'run_stop.dart';
import 'shell.dart';
import 'stages.dart';
import 'toolchain.dart';

/// What a stage is given to do its work with.
final class Gate {
  /// The gate over the repository at [root], run in [environment] on
  /// [operatingSystem], each the process's own when none is given.
  Gate({
    required this.root,
    required this.packages,
    required this.shell,
    required this.say,
    Map<String, String>? environment,
    String? operatingSystem,
    RunStop? stop,
  }) : environment = environment ?? Platform.environment,
       operatingSystem = operatingSystem ?? Platform.operatingSystem,
       stop = stop ?? RunStop.never;

  /// The repository's top folder.
  final Directory root;

  /// Its packages, the root's own first.
  final List<Package> packages;

  /// The tools.
  final Shell shell;

  /// Where the gate's own lines go.
  final void Function(String line) say;

  /// The variables the run was started with: where a stage finds what a
  /// machine has and a repository does not hold, the folder of built parents
  /// among them. No file of the repository is read for any of it.
  final Map<String, String> environment;

  /// The system the run is on, as Dart names it (`macos`, `linux`,
  /// `windows`): what decides which toolchain the machine can have at all,
  /// as only a Mac can have Xcode.
  final String operatingSystem;

  /// Whether the run has been stopped ([RunStop]), for a stage that holds
  /// back steps of its own once it has come, or has something to say then.
  /// One that never comes where nothing stops the run.
  final RunStop stop;

  /// The packages the repository publishes: the ones pub.dev would hold, and
  /// so the ones the stages that speak for pub.dev judge.
  List<Package> get published => [
    for (final package in packages)
      if (package.published) package,
  ];

  final Set<String> _resolved = {};

  /// Resolves [package]'s dependencies exactly as its lock file names them,
  /// once in a run however many stages need them.
  Future<bool> resolve(Package package) async {
    if (_resolved.contains(package.directory.path)) return true;
    final code = await pubGet(package, const ['--enforce-lockfile']);
    if (code != 0) {
      say(
        'gate: ${package.name}: its dependencies do not resolve as '
        'pubspec.lock names them${_changedSinceResolved(package)}',
      );
      return false;
    }
    _resolved.add(package.directory.path);
    return true;
  }

  /// What to add to the refusal of [package] when a manifest its lock holds
  /// was written after that lock: the cause by name, and the command that
  /// mends it, or nothing when none is newer. A workspace's members share the
  /// lock at the root, and any member's manifest can be the one that moved.
  String _changedSinceResolved(Package package) {
    final lock = _lockOf(package);
    if (!lock.existsSync()) return '';
    final resolvedAt = lock.statSync().modified;
    final changed = [
      for (final each in packages)
        if (_lockOf(each).path == lock.path &&
            File(p.join(each.directory.path, Package.manifest))
                .statSync()
                .modified
                .isAfter(resolvedAt))
          pathFrom(root, p.join(each.directory.path, Package.manifest)),
    ];
    if (changed.isEmpty) return '';
    return ': the dependencies have not been resolved since '
        '${changed.join(', ')} changed: run ${package.tool} pub get';
  }

  /// The lock that holds [package]: its own, or the workspace's at the root.
  File _lockOf(Package package) {
    final own = File(p.join(package.directory.path, Package.lockFile));
    return own.existsSync() ? own : File(p.join(root.path, Package.lockFile));
  }

  /// Runs `pub get` with [arguments] in [package]'s folder and answers its
  /// exit code: the one way the gate, and a command that resolves a package
  /// beside it, resolve a package of the tree. The `publish` stage resolves
  /// its clean copy, outside the tree, in the copy, and Flutter's copies there
  /// go with it.
  ///
  /// Flutter's resolving copies a plugin into the tree, so before Flutter
  /// resolves, the copies it made before are taken out
  /// ([_takeOutPluginCopies]).
  Future<int> pubGet(
    Package package, [
    List<String> arguments = const [],
  ]) async {
    if (package.usesFlutter) await _takeOutPluginCopies();
    return shell.run(package.tool, [
      'pub',
      'get',
      ...arguments,
    ], directory: package.directory);
  }

  /// The folders, below Flutter's build folder, where Flutter keeps the
  /// Swift packages of an iOS build.
  static const _iosSwiftPackages = ['ios', 'SourcePackages'];

  /// Takes out every copy Flutter made of one of the repository's plugins in
  /// one of the repository's Flutter packages, so that the copy the next
  /// `flutter pub get` makes holds none made before, and the tree does not
  /// grow from run to run.
  ///
  /// Flutter has an app take a plugin's Swift package where it lies only when
  /// the plugin's folder bears the plugin's name, as a folder in pub's cache
  /// does. A plugin in a folder of any other name, as a checkout or a
  /// worktree is, it copies whole but for its `example` folder, under the
  /// folder's own name, into the Swift packages of the build folder of the
  /// folder it runs in, and links the app to the copy. Every `flutter pub get`
  /// of the repository's workspace makes one, as does every Flutter command
  /// that resolves on its own, `flutter test` in the app among them. One made
  /// in the plugin's own folder lies inside what it copies, as does any made
  /// in a folder of the plugin's but its example: each holds the copy before
  /// it, with every file as it then stood, a whole tree more on every run,
  /// and every copy made later holds them all. Only a setting of the
  /// machine's, a build folder still inside wherever Flutter runs, moves the
  /// copy, so nothing a run is handed keeps it out of the tree: the gate
  /// takes the copies out itself, every one in every Flutter package, right
  /// before each `flutter pub get` it runs, which makes the one the app is
  /// then linked to. A run so leaves the copy Flutter made last, with no
  /// copy inside it.
  ///
  /// Nothing is followed on the way ([_takeOutCopy]): only a copy that git
  /// ignores, which it does not where a link is in the way, and that holds no
  /// file a commit holds, is taken out; a link in a copy goes as the link it
  /// is; and git is never run in a copy, though one of a checkout holds the
  /// checkout's own `.git`. A build folder that is absolute or climbs out of
  /// the folder Flutter runs in is left alone, and said so. Flutter's build
  /// folder is asked of Flutter, once in a run, and only of a repository that
  /// has a plugin.
  Future<void> _takeOutPluginCopies() async {
    final plugins = [
      for (final package in packages)
        if (package.pluginPlatforms.isNotEmpty)
          p.basename(package.directory.resolveSymbolicLinksSync()),
    ];
    if (plugins.isEmpty) return;
    final build = await (_buildFolder ??= flutterBuildFolder(
      shell,
      directory: root,
    ));
    if (p.isAbsolute(build) || climbsOut(build)) {
      say(
        'gate: Flutter builds into $build, which lies outside the '
        "repository's own folders: its copies of the plugin are not taken "
        'out',
      );
      return;
    }
    for (final holder in packages) {
      if (!holder.usesFlutter) continue;
      for (final plugin in plugins) {
        await _takeOutCopy(
          p.relative(
            p.joinAll([
              holder.directory.path,
              build,
              ..._iosSwiftPackages,
              plugin,
            ]),
            from: root.path,
          ),
        );
      }
    }
  }

  /// Takes out the copy at [copy], a path from the root, when git ignores it
  /// and no commit holds a file in it. `git check-ignore` answers no for a
  /// path beyond a symbolic link, which is how a deletion would reach
  /// wherever the link leads, for a path git holds a file of, and for a git
  /// that cannot answer. It matches what git holds by the exact spelling of
  /// the path, though, and a file system that folds case, as a Mac's does,
  /// finds the copy's folder under every spelling of its letters' case: a
  /// file a commit holds under `Build/` lies in the folder the gate names
  /// `build/`. So git is asked as well for what it holds there under any
  /// case, on a file system that folds case or not, since keeping a copy is
  /// the side that loses nothing ([_heldByACommit]). A link at the copy's own
  /// place is taken out as the link it is, never what it leads to.
  Future<void> _takeOutCopy(String copy) async {
    final path = p.join(root.path, copy);
    if (!await isIgnored(root, shell, copy)) return;
    if (await _heldByACommit(copy)) return;
    switch (FileSystemEntity.typeSync(path, followLinks: false)) {
      case FileSystemEntityType.link:
        await Link(path).delete();
      case FileSystemEntityType.directory:
        await Directory(path).delete(recursive: true);
      default:
    }
  }

  /// Whether git's index holds a file at or below [path], a path from the
  /// root, under any spelling of its letters' case, as git's own `icase`
  /// match of a path takes it. A git that cannot answer holds one, so its
  /// silence never takes a copy out.
  Future<bool> _heldByACommit(String path) async {
    final held = await shell.read('git', [
      'ls-files',
      '--cached',
      '-z',
      '--',
      ':(icase)$path',
    ], directory: root);
    return held == null || held.isNotEmpty;
  }

  Future<String>? _buildFolder;
}

/// The exit code of a command line one of the gate's own programs cannot take.
const usageError = 64;

/// The command that runs the gate, as its usage line and every line that
/// sends someone to it name it.
const gateCommand = 'dart run craft_gate:gate';

/// How the gate runs the analyzer: every info fatal, each package read by its
/// own options. The analyze stage runs it over the whole tree once; the docs
/// stage runs this same command over each published package's library, so
/// the two can never drift into holding the rules, the documentation rule
/// among them, to different bars.
const analyzeArguments = ['analyze', '--fatal-infos'];

/// Asks, of every stage this run can make that has something to ask of the
/// machine beforehand ([Stage.beforehand]), whether it holds, and answers
/// whether every one does. Each that does not has said so, in the words its
/// own stage fails with.
///
/// A command about to write to the tree before it runs the gate asks it first,
/// so a machine a stage would refuse for what it asks beforehand is refused
/// before anything is written. What a stage finds lacking only when it runs,
/// it fails for then.
Future<bool> gateReady(Gate gate, List<Stage> stages) async {
  var ready = true;
  for (final stage in stages) {
    final beforehand = stage.beforehand;
    if (beforehand == null || await stage.missing?.call(gate) != null) continue;
    if (!await beforehand(gate)) ready = false;
  }
  return ready;
}

/// Shows what a tool printed among the gate's own lines, so a finding reads
/// as it does when the tool is run by hand.
void echoRun(Gate gate, RunResult result) {
  for (final printed in [result.stdout, result.stderr]) {
    final words = printed.trim();
    if (words.isEmpty) continue;
    for (final line in words.split('\n')) {
      gate.say(line);
    }
  }
}

/// Runs the stages [arguments] name, or every stage when they name none, over
/// the repository at [root], and answers the exit code: 0 when every stage
/// passed, 1 when one failed, [usageError] when the command line is wrong.
///
/// Every named stage runs even after one fails, so one run names every stage
/// that fails. A stage this run cannot make ([Stage.missing]) is not run: the
/// gate says in one line that it is skipped and why, and names every stage it
/// skipped once more before its verdict. A skipped stage neither passes nor
/// fails. The stages read [environment] and [operatingSystem], each the
/// process's own when none is given, and [interrupts] is what stops the run:
/// heard from the run's first step to its last ([hearStops]), its first event
/// ends the tool that is running, no stage starts after it, the stage it
/// stopped stands failed, and the run ends with a failure.
Future<int> runGate(
  List<String> arguments, {
  required Directory root,
  required Shell shell,
  required void Function(String line) say,
  List<Stage> stages = allStages,
  Map<String, String>? environment,
  String? operatingSystem,
  Stream<void>? interrupts,
}) async => (await runGateStages(
  arguments,
  root: root,
  shell: shell,
  say: say,
  stages: stages,
  environment: environment,
  operatingSystem: operatingSystem,
  interrupts: interrupts,
)).code;

/// What a run of the gate came to: its exit code, as [runGate] answers it,
/// and the name of each stage that failed, in the order they ran, for a
/// caller that says which.
typedef GateOutcome = ({int code, List<String> failed});

/// The run [runGate] is, answering the stages that failed beside the exit
/// code: a move or a release runs it last, and hands it its [interrupts] for
/// that step. A run the stop reached before any stage failed names none.
Future<GateOutcome> runGateStages(
  List<String> arguments, {
  required Directory root,
  required Shell shell,
  required void Function(String line) say,
  List<Stage> stages = allStages,
  Map<String, String>? environment,
  String? operatingSystem,
  Stream<void>? interrupts,
}) async {
  final unknown = arguments.where(
    (argument) => stages.every((stage) => stage.name != argument),
  );
  if (unknown.isNotEmpty) {
    say('gate: no stage is called ${unknown.join(', ')}');
    say('usage: $gateCommand [stage…]');
    for (final stage in stages) {
      say('  ${stage.name}: ${stage.what}');
    }
    return (code: usageError, failed: <String>[]);
  }
  final (stop, heard) = hearStops(
    interrupts,
    shell: shell,
    said: () => say('gate: stopped: ending the tool that is running.'),
    askedAgain: () =>
        say('gate: stopped again: the run has not ended, so it ends now.'),
  );
  try {
    return await _stagesRun(
      arguments,
      Gate(
        root: root,
        packages: await packagesOf(root, shell),
        shell: shell,
        say: say,
        environment: environment,
        operatingSystem: operatingSystem,
        stop: stop,
      ),
      stages,
    );
  } catch (error) {
    // What the run did before any stage stood to fail — the tree's packages,
    // its moved locks — can throw for the stop too: that is the stop's
    // doing, and the run ends as a stopped one, not as a fault of the tree.
    // A stage that throws after the stop came is caught where it runs.
    if (!stop.stopped) rethrow;
    say('gate: stopped: the step at work then threw: $error');
    return (code: 1, failed: <String>[]);
  } finally {
    // The run answers only once the tool the stop ended has gone as far as
    // it will, within the shell's own bounds.
    await heard?.cancel();
    await stop.ended;
  }
}

/// The stages [arguments] name, or every one, run over [gate] as
/// [runGateStages] says, with the run's stop read before and after each.
Future<GateOutcome> _stagesRun(
  List<String> arguments,
  Gate gate,
  List<Stage> stages,
) async {
  await _sayMovedLocks(gate);
  final say = gate.say;
  final failed = <String>[];
  final skipped = <String>[];
  // No stage starts once the run is stopped. The stage the stop found stands
  // failed, since what it came to check did not finish, and a stopped run
  // never answers a pass, even where every stage it ran had passed.
  bool stopped() => gate.stop.stopped;
  for (final stage in stages) {
    if (arguments.isNotEmpty && !arguments.contains(stage.name)) continue;
    if (stopped()) break;
    final bool passed;
    try {
      final missing = await stage.missing?.call(gate);
      if (missing != null && !stopped()) {
        say('gate: ${stage.name}: skipped: $missing');
        skipped.add(stage.name);
        continue;
      }
      // A stop that came while the stage was asked what it misses fails the
      // stage before it starts, as one that comes while it runs fails it.
      if (!stopped()) say('gate: ${stage.name}: ${stage.what}');
      passed = !stopped() && await stage.run(gate);
    } catch (error) {
      // The stage the stop reached throws for the tool it did not get: its
      // tool ended at the stop, or the shell then refused what it next
      // asked. It stands failed beside the stages before it, which are no
      // less failed for it, and nothing after it starts. What it threw is
      // said as it is when a step throws before any stage stands.
      if (!stopped()) rethrow;
      say('gate: stopped: the step at work then threw: $error');
      say('gate: ${stage.name}: FAILED');
      failed.add(stage.name);
      break;
    }
    if (passed && !stopped()) {
      say('gate: ${stage.name}: passed');
    } else {
      say('gate: ${stage.name}: FAILED');
      failed.add(stage.name);
    }
    if (stopped()) break;
  }
  if (skipped.isNotEmpty) say('gate: skipped: ${skipped.join(' ')}');
  if (failed.isEmpty && !stopped()) {
    say('gate: passed');
    return (code: 0, failed: failed);
  }
  say(
    'gate: failed: '
    '${failed.isEmpty ? 'the run was stopped' : failed.join(' ')}',
  );
  return (code: 1, failed: failed);
}

/// Says each lock file of the tree that differs from the last commit. No
/// stage writes one, but `dart run`, which starts the gate, resolves a
/// manifest that asks for a package its lock does not hold, and rewrites the
/// lock before any code of the gate has run. Git alone can tell that from a
/// lock that stands as it was committed; where it cannot, that is said, but in a
/// repository with no commit yet, where no lock has one to differ from.
Future<void> _sayMovedLocks(Gate gate) async {
  final String moved;
  try {
    if (await gitId(gate.root, gate.shell, 'HEAD') == null) return;
    moved = await gitRead(gate.root, gate.shell, [
      'diff',
      '--name-only',
      'HEAD',
      '--',
      ':(glob)**/${Package.lockFile}',
    ]);
  } on GitUntold catch (untold) {
    // A stopped run is refused the answer, and says that it was stopped.
    if (gate.stop.stopped) return;
    gate.say(
      'gate: whether a lock differs from the last commit cannot be told: '
      '${untold.why}',
    );
    return;
  }
  for (final lock in LineSplitter.split(moved)) {
    gate.say(
      'gate: $lock differs from the last commit: a lock moves only in a '
      'change that means to move a version, and dart run, which started this '
      'run, rewrites it for a manifest that asks for what it does not hold',
    );
  }
}
