import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:toml/toml.dart';

import 'gate.dart' show usageError;
import 'parent.dart';
import 'run_stop.dart';
import 'shell.dart';
import 'toolchain.dart';

/// The command line of `dart run craft_gate:parent`.
const parentUsage =
    'usage: $parentBuildCommand [<commit>] [--checkout <folder>]';

/// The parent's facade model: one of the two generated models a built parent
/// carries in the folder [builtParentModels] names, each under its own file
/// name, for the generators that read the parent from its built folder. What
/// a refusal calls it, and where a checkout of the parent gives it.
const facadeModel = (
  what: 'facade model',
  path: 'rust/effects/craftbridge-effects-codegen/generated/facade-model.json',
);

/// The parent's API surface, the other of the two generated models: see
/// [facadeModel]. Two surfaces are what the parent's own program compares to
/// say what a move of the pin changed.
const apiSurfaceModel = (
  what: 'api surface',
  path: 'rust/effects/craftbridge-effects-codegen/generated/api-surface.json',
);

/// Both generated models a built parent carries.
const parentModels = [facadeModel, apiSurfaceModel];

/// The API surface of the built parent in [builtParent], the folder
/// [builtParentIn] names: where the models are copied to, under the name
/// they have in a checkout.
File builtApiSurface(Directory builtParent) => File(
  p.join(builtParent.path, builtParentModels, p.basename(apiSurfaceModel.path)),
);

/// The commit of the engine the built parent in [builtParent] is of: the
/// `pin` of its API surface, which the facade and a plugin's recordings are
/// held to. Throws a [PinRefusal] naming the file when it names none.
String engineCommitIn(Directory builtParent) {
  final file = builtApiSurface(builtParent);
  try {
    if (jsonDecode(file.readAsStringSync()) case {'pin': final String pin}
        when pin.isNotEmpty) {
      return pin;
    }
  } on FormatException {
    // Not JSON: it names no engine.
  } on FileSystemException {
    // Not there: it names no engine.
  }
  throw PinRefusal('${file.path} names no engine commit under `pin`');
}

/// The name a build in progress holds the built parent of [commit] under,
/// beside its final one in the folder of built parents [parents]: only a
/// finished parent stands under the name [builtParentIn] gives.
Directory temporaryParentIn(String parents, String commit) =>
    Directory(p.join(parents, '.${shortCommitOf(commit)}.tmp'));

/// The name the parts a build adds to the standing built parent of [commit]
/// are made under, beside it in the folder of built parents [parents]: a
/// built parent is read-only, so they are made apart and moved in whole.
Directory temporaryPartsIn(String parents, String commit) =>
    Directory(p.join(parents, '.${shortCommitOf(commit)}.parts.tmp'));

/// The lock a build holds for as long as it works in the folder of built
/// parents [parents]. There is one for the folder, not one for each commit:
/// builds of two commits share the command's own checkout, and a second build
/// that checked its commit out there would change the files under the first.
File buildLockIn(String parents) => File(p.join(parents, '.build.lock'));

/// The command's own clone of [repository], kept in the folder of built
/// parents [parents] from one build to the next, with the build state its
/// tools leave in it, so a later build starts from what an earlier one made.
Directory ownedCheckoutIn(String parents, String repository) {
  final last = p.basename(repository);
  final name = last.endsWith('.git')
      ? last.substring(0, last.length - '.git'.length)
      : last;
  return Directory(
    p.join(
      parents,
      '.checkouts',
      name.isEmpty || name == '.' || name == '..' ? 'parent' : name,
    ),
  );
}

/// Where [part], one of the names of what a built parent holds, is in
/// [folder], a built parent or one in the making.
String _partIn(Directory folder, String part) =>
    p.joinAll([folder.path, ...part.split('/')]);

/// Makes the built parent of a commit in the folder of built parents: the
/// folder [builtParentIn] names, holding the Maven repository the parent's
/// own Gradle publish task fills ([builtParentMaven]), its Swift package with
/// the XCFramework its own script builds ([builtParentSwiftPackage]), and its
/// two generated models ([builtParentModels]).
///
/// [arguments] are `build`, then the commit, the one `parent.yaml` of the
/// repository at [root] pins when none is given, and `--checkout <folder>`
/// for a checkout of the parent the caller owns.
///
/// Where it works: without `--checkout`, in a clone of the pinned repository
/// that it makes itself under the folder of built parents
/// ([ownedCheckoutIn]) and alone checks commits out in. A folder standing
/// there that is not that clone, a linked worktree or a link to another
/// checkout say, is refused before any git command that changes something. A
/// checkout named with `--checkout` is only read by git: it is refused unless
/// it stands at the commit with no change to a tracked file, and then the
/// parent's tools build in it. The command itself writes nowhere but in the
/// folder of built parents; the parent's tools write in the checkout they
/// build in and in their own caches, Gradle's and cargo's among them.
///
/// Every tool runs through [shell], as an executable and a list of words. The
/// parent's tools are handed the JDK and the Android SDK the machine's
/// Flutter builds with, and otherwise the variables of the process. The
/// folder of built parents is read from [environment], the process's own when
/// none is given.
///
/// One build runs at a time in a folder of built parents. All of it is
/// written under a temporary name, renamed into place when complete and then
/// made read-only, so a build that stops before it is complete removes what
/// it wrote and leaves nothing under the final name. Each event of
/// [interrupts] asks the build to stop, as Ctrl-C does: it stops in that same
/// way once the tool that is running has ended. Each event of [terminations]
/// ends the tool the run had started, through that tool's own handle, and
/// waits for it, so the tool goes on writing no longer than the lock is held;
/// like an interrupt, it removes what was half written and gives the lock
/// back. A tool that cannot be ended keeps the lock, and is named. [stop] is
/// the stop of a run this build is a step of, a move's: given, it ends the
/// build as a termination does, and [terminations] are not heard, the run
/// hearing its own. The steps that finish a complete parent, which make it
/// read-only or move parts into it, are given back ([Shell.giveBack]), so no
/// stop ends them: what they would leave half done is a parent under its
/// final name. What a tool started in turn is the tool's to end, and is not
/// looked for. A build that is killed outright leaves its lock, which says
/// which build held it and where it worked: the next build is refused, and
/// told how to see whether that build or a tool of it is still at work and
/// what to remove. No build takes a held lock over, since a tool a killed
/// build started can outlive it.
///
/// A built parent holds, beside its libraries and models, what its own scripts
/// make and what its own corpus is: the Birthday Card by
/// `tools/birthday-card.sh`, the engine's command line by `tools/oracle.sh`,
/// and the conformance corpus copied from the checkout with the folder of its
/// fixtures beside it, byte for byte ([builtParentMadeParts]). A commit whose
/// checkout lacks one of the scripts, or holds no corpus, is refused before
/// anything is built, naming the script or the file. A parent that stands
/// without one of them, built before the command made it, is not left so: the
/// command makes what it lacks in a folder of its
/// own and moves it in whole, the one change a built parent ever takes. With
/// [addMissingParts] false it leaves such a parent as it is, which a move of a
/// pin asks for, since a move needs those parts only where it uses them.
///
/// Every refusal names what is wrong and the fix, and comes before anything
/// is built. Answers the exit code: 0 when the parent stands built, or stood
/// built already, 1 on a refusal or a failed step, and [usageError] on a
/// command line it cannot take.
Future<int> runParentBuild(
  List<String> arguments, {
  required Directory root,
  required Shell shell,
  required void Function(String line) say,
  Map<String, String>? environment,
  Stream<void>? interrupts,
  Stream<void>? terminations,
  RunStop? stop,
  bool addMissingParts = true,
}) async {
  if (arguments.isEmpty) {
    say('parent: no word says what to do: $parentUsage');
    return usageError;
  }
  if (arguments.first != 'build') {
    say('parent: ${arguments.first} is no word of this command: $parentUsage');
    return usageError;
  }
  String? namedCommit;
  String? namedCheckout;
  for (var index = 1; index < arguments.length; index++) {
    final argument = arguments[index];
    if (argument == '--checkout') {
      if (namedCheckout != null) {
        say('parent: --checkout is given twice: $parentUsage');
        return usageError;
      }
      if (index + 1 == arguments.length) {
        say('parent: --checkout names no folder: $parentUsage');
        return usageError;
      }
      namedCheckout = arguments[++index];
    } else if (argument.startsWith('-')) {
      say('parent: $argument is no option of this command: $parentUsage');
      return usageError;
    } else if (namedCommit != null) {
      say(
        'parent: $namedCommit and $argument are two commits, and one is '
        'built at a time: $parentUsage',
      );
      return usageError;
    } else if (!isCommitText(argument)) {
      say(
        'parent: $argument is no commit: a commit is $commitForm: '
        '$parentUsage',
      );
      return usageError;
    } else {
      namedCommit = argument;
    }
  }

  final Parent pin;
  try {
    pin = Parent.read(root);
  } on PinRefusal catch (refusal) {
    say('parent: ${refusal.message}');
    return 1;
  }
  final commit = namedCommit ?? pin.commit;

  final surroundings = environment ?? Platform.environment;
  final named = parentsFolder(surroundings);
  if (named == null) {
    say('parent: $parentsNotSet');
    return 1;
  }
  // Every tool runs in a folder of its own, so a path it is handed must mean
  // the same place wherever it runs.
  final parents = p.normalize(Directory(named).absolute.path);
  final built = builtParentIn(parents, commit);

  /// The parts of [builtParentMadeParts] the parent standing in [built] lacks.
  List<String> lacking() => [
    for (final made in builtParentMadeParts)
      if (!File(_partIn(built, made.part)).existsSync()) made.part,
  ];

  /// Whether the parent stands built with nothing for this run to add, saying
  /// so when it does.
  bool standsBuilt() {
    if (!built.existsSync()) return false;
    if (addMissingParts && lacking().isNotEmpty) return false;
    say(
      'parent: ${built.path} is built already: a built parent never changes, '
      'so nothing is done.',
    );
    return true;
  }

  // Asked first, so a parent that stands built needs nothing of the machine:
  // no JDK, no Android SDK, and no folder it may write in.
  if (standsBuilt()) return 0;

  // A parent that stands lacking a part is only added to, and no library is
  // built again: the scripts that make the parts need neither a JDK nor an
  // Android SDK.
  final adding = built.existsSync();
  final String? jdk;
  final String? sdk;
  if (adding) {
    jdk = null;
    sdk = null;
  } else {
    final (foundJdk, noJdk) = await findParentJdk(shell, directory: root);
    if (foundJdk == null) {
      say('parent: $noJdk');
      return 1;
    }
    final (foundSdk, noSdk) = await findAndroidSdk(
      shell,
      environment: surroundings,
      directory: root,
    );
    if (foundSdk == null) {
      say('parent: $noSdk');
      return 1;
    }
    jdk = foundJdk.path;
    sdk = foundSdk;
  }

  final build = _Build(
    shell: shell,
    say: say,
    pin: pin,
    commit: commit,
    pinned: commit == pin.commit,
    parents: parents,
    tools: {'JAVA_HOME': ?jdk, 'ANDROID_HOME': ?sdk},
  );
  // Where the build works: the caller's checkout, by a path that means the
  // same place wherever a tool runs, or the command's own clone.
  final checkout = namedCheckout == null
      ? ownedCheckoutIn(parents, pin.repository)
      : Directory(p.normalize(Directory(namedCheckout).absolute.path));
  final terminationWatch = build.hear(terminations, partOf: stop);
  final watch = interrupts?.listen((_) => build.interrupt());
  try {
    return await _underLock(
      parents,
      commit,
      checkout,
      say,
      refused: 1,
      work: () async {
        // Asked again now that no other build can be finishing it: one may
        // have ended, and given the lock back, since the question was first
        // asked.
        if (standsBuilt()) return 0;
        final own = namedCheckout == null;
        try {
          return built.existsSync()
              ? await build.addParts(checkout, lacking(), own: own)
              : await build.run(checkout, own: own);
        } on _Stopped catch (stopped) {
          say('parent: ${stopped.when}: nothing was built.');
          return 1;
        }
      },
      keptFor: build.lockKeptFor,
      failed: (error) {
        // A full disk, or a folder that cannot be written, reaches here from
        // any step that writes: what was half written goes, as after a failed
        // tool.
        final fate = _removed(temporaryParentIn(parents, commit));
        say('parent: ${_wordsOf(error)}: $fate.');
        return 1;
      },
    );
  } finally {
    await watch?.cancel();
    await terminationWatch?.cancel();
  }
}

/// Runs [work] with the build lock of the folder of built parents [parents]
/// held, the lock saying that the build of [commit] holds it, working in
/// [checkout]: one build at a time, since every build and every question of
/// the command's own clone works in that one clone. The lock is taken before
/// anything is written, the clone included, and is given back on every way
/// out but the death of the process, whose lock the next run names.
///
/// Answers what [work] answers; [refused] when the lock is not taken, the
/// refusal said; and what [failed] answers for a file system that refuses
/// meanwhile, which runs while the lock is still held, so what it removes no
/// other build can have begun to write. Where [keptFor] answers words, a tool
/// of the build may still be at work: they are said, and the lock stays.
Future<T> _underLock<T>(
  String parents,
  String commit,
  Directory checkout,
  void Function(String line) say, {
  required T refused,
  required Future<T> Function() work,
  required T Function(FileSystemException error) failed,
  Future<String?> Function()? keptFor,
}) async {
  if (!await _takeLock(parents, say)) return refused;
  final lock = buildLockIn(parents);
  try {
    lock.writeAsStringSync('${_holderRecord(commit, checkout)}\n');
    return await work();
  } on FileSystemException catch (error) {
    return failed(error);
  } finally {
    final kept = await keptFor?.call();
    if (kept == null) {
      _giveLockBack(lock, say);
    } else {
      say(kept);
    }
  }
}

/// Takes the build lock of the folder of built parents [parents], making the
/// folder when it is not there, and answers whether it is held now. When it
/// is not, the refusal has been said: a lock another build holds is
/// described, and the way to look into it, never taken over.
Future<bool> _takeLock(String parents, void Function(String line) say) async {
  final lock = buildLockIn(parents);
  try {
    Directory(parents).createSync(recursive: true);
  } on FileSystemException catch (error) {
    say('parent: ${_wordsOf(error)}: nothing was built.');
    return false;
  }
  try {
    lock.createSync(exclusive: true);
  } on PathExistsException {
    (await _heldLines(lock)).forEach(say);
    return false;
  } on FileSystemException catch (error) {
    say('parent: ${_wordsOf(error)}: nothing was built.');
    return false;
  }
  return true;
}

/// Gives back the lock [_takeLock] took, saying so when it cannot be removed.
void _giveLockBack(File lock, void Function(String line) say) {
  try {
    lock.deleteSync();
  } on FileSystemException catch (error) {
    say(
      'parent: the lock could not be removed: ${_wordsOf(error)}; remove '
      'it before the next run: rm "${lock.path}"',
    );
  }
}

/// What a file system refusal says, with the path it is about and the
/// system's own words for it.
String _wordsOf(FileSystemException error) => [
  error.message,
  ?error.path,
  if (error.osError?.message case final words?) '($words)',
].join(' ');

/// Removes [temporary], what a build that did not finish wrote, and answers
/// what became of it and of the final name, in the words every such build
/// ends on.
String _removed(Directory temporary) {
  const noFinal = 'nothing stands under the final name';
  try {
    if (!temporary.existsSync()) return noFinal;
    temporary.deleteSync(recursive: true);
    return 'the temporary folder is removed and $noFinal';
  } on FileSystemException catch (error) {
    return 'the temporary folder could not be removed (${_wordsOf(error)}) '
        'and is left for the next run to remove, and $noFinal';
  }
}

/// What a build writes in its lock: the commit it builds, its process and the
/// checkout it works in, as JSON, so the build that finds the lock held reads
/// each with the JSON reader and tells a person how to look for each.
String _holderRecord(String commit, Directory checkout) =>
    jsonEncode({'commit': commit, 'process': pid, 'checkout': checkout.path});

/// The build [record], what a lock holds, says made it, or null when it says
/// nothing a build writes: nothing yet, or the words of something else.
({String commit, int process, String checkout})? _holderIn(String record) {
  try {
    if (jsonDecode(record) case {
      'commit': final String commit,
      'process': final int process,
      'checkout': final String checkout,
    }) {
      return (commit: commit, process: process, checkout: checkout);
    }
  } on FormatException {
    // No JSON: not a record a build wrote.
  }
  return null;
}

/// How often, and how far apart, a refused build reads a lock that does not
/// say who holds it. A holder writes its record as soon as it has made its
/// lock, so a build refused in between, as one started in the same instant
/// is, waits that moment for it.
const _lockReads = 5;
const _lockReadPause = Duration(milliseconds: 50);

/// The words that send a person to see whether a tool is still at work in
/// [folder], the place the lock records. They read the folder's files and no
/// list of the machine's processes, where a pattern would also match any
/// other program whose command line names the folder.
///
/// The path is in the double quotes every command this tool prints holds its
/// paths in. A shell reads four characters inside them as something else
/// (`$`, a backquote, a double quote and a backslash), so the command is wrong
/// for a folder named with one of those, as every printed command is: the
/// README tells people to keep them out of the folders they name.
String _changesIn(String folder) =>
    'this lists the files changed there in the last minute, and a file that '
    'keeps changing means one is: find "$folder" -mmin -1';

/// The refusal of a build that finds [lock] held, for a person who has never
/// met it: what holds the lock and where it is, how to see whether its holder
/// is at work, and what to remove when it is not.
///
/// A killed build cannot give its lock back, and a tool it had started can
/// outlive it and go on writing in its checkout. So a held lock is never
/// taken over here: the lines say how to look, and leave the removal to
/// whoever has looked.
Future<List<String>> _heldLines(File lock) async {
  var record = '';
  for (var read = 0; read < _lockReads; read++) {
    if (read > 0) await Future<void>.delayed(_lockReadPause);
    try {
      record = lock.readAsStringSync().trim();
    } on PathNotFoundException {
      // The holder has ended since this build was refused, and nothing
      // stands in the way of the next one.
      return [
        'parent: another build held the lock of ${lock.parent.path} as this '
            'one began, and has given it back since: run again.',
      ];
    } on FileSystemException {
      // A lock that cannot be read says nothing of its holder.
      break;
    }
    if (_holderIn(record) != null) break;
  }
  final held =
      'parent: one build runs at a time in ${lock.parent.path}, and its lock '
      'is held: ${lock.path}';
  final remove = 'rm "${lock.path}"';
  final holder = _holderIn(record);
  if (holder == null) {
    return [
      '$held, which does not say by which build'
          '${record.isEmpty ? '' : ' (it says: $record)'}.',
      'parent:   A build killed in its first instant leaves a lock like '
          'that. If a parent build is running on this machine, wait for it '
          'to end, then run again.',
      'parent:   If none is, see that no tool of one is still at work in '
          'this folder: ${_changesIn(lock.parent.path)}',
      'parent:   Then remove the lock and run again: $remove',
    ];
  }
  return [
    '$held says the build of commit ${holder.commit}, process '
        '${holder.process}, in ${holder.checkout}.',
    // A process number passes to another program once its own has ended,
    // so a process of that number is the build only while it is a Dart
    // program: the lines say what to look for, and never that a number alone
    // means the build is at work.
    'parent:   If process ${holder.process} is still that build, it is at '
        'work: wait for it to end, then run again. To see what process '
        '${holder.process} is now: ps -p ${holder.process}',
    'parent:   If ps lists no such process, or a program that is no dart '
        'command, that build was killed: a killed build cannot give its lock '
        'back, and in time its process number passes to another program. A '
        'tool it had started may still be at work in its checkout: '
        '${_changesIn(holder.checkout)}',
    'parent:   When no tool of that build is left, remove the lock and run '
        'again, and that run removes what the build half wrote: $remove',
  ];
}

/// The ends a person or a tool brings to this process beside Ctrl-C: the
/// machine's SIGTERM and its SIGHUP, brought together into one stream of
/// events for [runParentBuild]'s `terminations`, each watched only while the
/// stream has its listener ([watchedSignals]): a run refused before it
/// listens still ends by itself, and a signal that comes before then ends it
/// at once, when it holds nothing to give back. Windows has no SIGTERM to
/// watch.
Stream<void> parentTerminations() => watchedSignals([
  ProcessSignal.sighup,
  if (!Platform.isWindows) ProcessSignal.sigterm,
]);

/// How long a step that finishes a complete parent may run before it is ended
/// ([_Build._finishing]): the copy of the parts into it, and the making of it
/// writable and read-only. Measured, the copy of a real parent's three made
/// parts, 97 MB, took 0.36 s, and making them read-only under 0.01 s. Five
/// minutes is hundreds of times that, for a machine under load, and bounds
/// the wait of a stopped run, which leaves these steps at work.
const _finishingWait = Duration(minutes: 5);

/// The end of a build that was stopped where it asks git about its checkout,
/// before anything of it is written: [when] says where the stop came.
final class _Stopped implements Exception {
  const _Stopped(this.when);

  final String when;
}

/// One build, from the checkout it works in to the sealed folder, run while
/// its lock is held.
final class _Build {
  _Build({
    required this.shell,
    required this.say,
    required this.pin,
    required this.commit,
    required this.pinned,
    required this.parents,
    required this.tools,
  });

  final Shell shell;
  final void Function(String line) say;

  /// The pin of the repository the command runs in.
  final Parent pin;

  /// The commit to build, and whether it is the commit of [pin].
  final String commit;
  final bool pinned;

  /// The folder of built parents, as an absolute path.
  final String parents;

  /// The variables the parent's tools are handed beside the process's own:
  /// the JDK its Gradle build runs on and the Android SDK it compiles
  /// against.
  final Map<String, String> tools;

  var _interrupted = false;

  /// The stop that ends the build at once ([hear]): a termination, or the
  /// stop of the run the build is a step of. Unlike a Ctrl-C typed at the
  /// terminal, it does not reach the tool that is running, so it ends that
  /// tool itself, through its own handle: one left at work would keep writing
  /// after the lock is free and its folder is gone. The build then stops as
  /// an interrupted one does, removing what it half wrote and giving its lock
  /// back once the tool has gone.
  RunStop _stop = RunStop.never;

  /// Whether the tool that runs is one of the steps that finish a complete
  /// parent, which the stop leaves at work ([_finishing]): what it would leave
  /// half done is a parent that stands whole under its final name.
  var _sealing = false;

  /// What became of the stopped tool. While it is anything but gone the lock
  /// is kept, and the refusal the next run meets says how to see it.
  ToolEnding _toolLeft = const ToolGone();

  /// Whether the build was asked to stop, by an interrupt or by its stop.
  bool get _stopping => _interrupted || _stop.stopped;

  /// The word for how the build was stopped.
  String get _stopped => _stop.stopped ? 'terminated' : 'interrupted';

  /// What the build says of a stop that comes while a step that finishes a
  /// complete parent runs, which the stop leaves at work.
  static const _finishesFirst =
      'parent: terminated: the parent is complete, and the step that makes '
      'it read-only finishes first.';

  /// Hears the stop that ends the build at once, which is none until this is
  /// asked: [partOf], the stop of a run the build is a step of, whose own
  /// hearing says it and ends the tool, or else each event of [terminations],
  /// heard here ([hearStops]). Either way the build says what the stop leaves
  /// at work ([_finishesFirst]). Answers the listening to [terminations], for
  /// the end of the build to cancel.
  StreamSubscription<void>? hear(
    Stream<void>? terminations, {
    RunStop? partOf,
  }) {
    if (partOf != null) {
      _stop = partOf;
      // The run's own words say that it ends the tool at work, which is not
      // so of a step that finishes the parent.
      unawaited(
        partOf.came.then((_) {
          if (_sealing) say(_finishesFirst);
        }),
      );
      return null;
    }
    final (stop, heard) = hearStops(
      terminations,
      shell: shell,
      said: () => say(
        _sealing
            ? _finishesFirst
            : 'parent: terminated: ending the tool that is running.',
      ),
    );
    _stop = stop;
    return heard;
  }

  /// Waits, once the stop has come, for the tool it ended to have gone as
  /// far as it will, and keeps what became of it, so nothing is removed and
  /// the lock is not given back while it may be at work.
  Future<void> _toolSeen() async {
    final left = await _stop.ended;
    if (left != null && left is! ToolGone) _toolLeft = left;
  }

  /// Asks the build to stop once the tool that is running has ended. That
  /// tool is not stopped from here: an interrupt from the keyboard reaches it
  /// too, and a build that went on while its tool still ran would give up a
  /// lock another build could then take.
  void interrupt() {
    if (_stopping) return;
    _interrupted = true;
    say(
      'parent: interrupted: stopping as soon as the tool that is running '
      'has ended.',
    );
  }

  /// What keeps the lock past the end of the run, once the tool the stop
  /// ended has gone as far as it will: that tool, if it may still be there,
  /// said by its number when it has one. Null when there is none. The words
  /// of a start hold whether or not it answers afterwards.
  Future<String?> lockKeptFor() async {
    await _toolSeen();
    return switch (_toolLeft) {
      ToolGone() => null,
      ToolStartUnanswered() =>
        'parent: the start of a tool of the stopped build did not answer in '
            'time, so it may be at work: the lock stays, and the run it refuses '
            'is told how to see whether one is',
      ToolNotEnded(:final process) =>
        'parent: process $process of the stopped tool did not end, so the lock '
            'stays: see it with ps -p $process, and once it has gone, remove the '
            'lock and run again',
    };
  }

  /// Says [saying], then runs [executable] with [arguments] in [directory],
  /// and answers nothing when it succeeded or the words that say how it did
  /// not, [what] naming it: it could not start, it failed, or the build was
  /// interrupted, in which case it is neither announced nor started.
  /// [always] runs it whatever was asked meanwhile, and whatever comes while
  /// it runs ([_finishing]), for a step that only finishes what is already
  /// complete.
  Future<String?> _tool(
    String what,
    String executable,
    List<String> arguments, {
    required String saying,
    required Directory directory,
    Map<String, String>? environment,
    bool always = false,
  }) async {
    if (_stopping && !always) return '$_stopped before $what started';
    say('parent: $saying');
    _sealing = always;
    final int code;
    try {
      code = always
          ? await _finishing(executable, arguments, directory)
          : await shell.run(
              executable,
              arguments,
              directory: directory,
              environment: environment,
            );
    } on ProcessException catch (error) {
      await _toolSeen();
      return '$what could not start: ${error.message}';
    } on ToolTimedOut catch (error) {
      if (error.left is! ToolGone) _toolLeft = error.left;
      return '$what did not end within ${_finishingWait.inMinutes} minutes'
          '${error.atWork}';
    } finally {
      _sealing = false;
    }
    await _toolSeen();
    if (_stopping && !always) return '$_stopped while $what ran';
    return code == 0 ? null : '$what failed with exit $code';
  }

  /// Runs a step that finishes a complete parent as what the build gives
  /// back ([Shell.giveBack]), so neither a stop of the build nor one of the
  /// run it is a step of ends it, and says what it printed. Answers its exit
  /// code.
  Future<int> _finishing(
    String executable,
    List<String> arguments,
    Directory directory,
  ) async {
    final given = await shell.giveBack(
      executable,
      arguments,
      directory: directory,
      within: _finishingWait,
    );
    _echo(given.stdout);
    _echo(given.stderr);
    return given.exitCode;
  }

  /// Says each line a tool [printed], under the build's own words.
  void _echo(String printed) {
    final lines = printed.trim();
    if (lines.isEmpty) return;
    for (final line in lines.split('\n')) {
      say('parent:   $line');
    }
  }

  /// What git prints for [arguments] in [directory], or null when it fails.
  /// A question is a step of the build as a tool is: none is asked once the
  /// build is stopped, and the answer of one asked as the stop came is not
  /// taken for the checkout's, since the stop may have ended it, which would
  /// read as a checkout that does not fit. Either throws [_Stopped], once the
  /// tool the stop ended has gone.
  Future<String?> _git(Directory directory, List<String> arguments) async {
    Future<Never> stopped() async {
      await _toolSeen();
      throw _Stopped('$_stopped as git ${arguments.join(' ')} was asked');
    }

    if (_stopping) return stopped();
    final answer = await shell.read('git', arguments, directory: directory);
    if (_stopping) return stopped();
    return answer?.trim();
  }

  /// Whether [checkout] holds no change to a tracked file. When it holds one,
  /// or git cannot say, the refusal is said, with [fix] and every line git
  /// printed. Git is told to take no lock of its own for the question, so
  /// asking writes nothing in a checkout.
  Future<bool> _standsClean(Directory checkout, String fix) async {
    const status = ['status', '--porcelain', '--untracked-files=no'];
    final changes = await _git(checkout, ['--no-optional-locks', ...status]);
    if (changes == null) {
      say('parent: git status failed in ${checkout.path}: nothing was built.');
      return false;
    }
    if (changes.isEmpty) return true;
    say(
      'parent: ${checkout.path} holds changes to tracked files: $fix. git '
      '${status.join(' ')} printed:',
    );
    _echo(changes);
    return false;
  }

  /// Builds in [checkout], the command's [own] clone or the checkout the
  /// caller named, and answers the command's exit code.
  Future<int> run(Directory checkout, {required bool own}) async {
    final fit = own
        ? await _ownCheckout(checkout)
        : await _namedCheckout(checkout);
    if (!fit) return 1;

    // The version comes from the checkout, because the checkout is what is
    // built; the pin's version is what the repository says it would be.
    final cargo = File(p.join(checkout.path, 'rust', 'Cargo.toml'));
    final version = _cargoVersion(cargo);
    if (version == null) {
      say(
        'parent: ${cargo.path} gives no [workspace.package] version: '
        '${checkout.path} is no CraftBridge checkout to build from.',
      );
      return 1;
    }
    if (pinned && pin.version != version) {
      say(
        'parent: ${pin.file.path} says version ${pin.version}, but '
        'rust/Cargo.toml at $commit gives $version: a pin and its version '
        'move together; fix the one that is wrong.',
      );
      return 1;
    }

    // A built parent carries the parent's generated models, so a commit that
    // gives none is refused like every other refusal: before anything is
    // built.
    for (final (:what, :path) in parentModels) {
      if (!File(p.join(checkout.path, path)).existsSync()) {
        say(
          'parent: the checkout at $commit has no $what: $path is not in '
          '${checkout.path}; a built parent carries the generated models of '
          'the parent: name a commit that gives them.',
        );
        return 1;
      }
    }

    if (!_madePartsPresent(checkout)) return 1;

    final temporary = temporaryParentIn(parents, commit);
    if (temporary.existsSync()) {
      say(
        'parent: removing the temporary folder a killed run left behind: '
        '${temporary.path}',
      );
      temporary.deleteSync(recursive: true);
    }
    // The copy of the Swift package makes its own folder, in one that is
    // there already.
    final swiftPackage = _partIn(temporary, builtParentSwiftPackage);
    Directory(p.dirname(swiftPackage)).createSync(recursive: true);

    /// Ends a build one of whose steps did not succeed: what it wrote under
    /// the temporary name goes, and [more] says what else helps.
    int stop(String failure, [String more = '']) {
      // A tool that did not end may still write there, so what it half wrote
      // stays with the lock, for the run after it to remove.
      final fate = _toolLeft is ToolGone
          ? _removed(temporary)
          : 'the temporary folder is left, as a tool that did not end may '
                'still write in it, and nothing stands under the final name';
      say(
        'parent: $failure: $fate; the checkout keeps its build state, so a '
        'rerun takes up where this one stopped.$more',
      );
      return 1;
    }

    final doctor = _doctorWords(checkout);

    // The native libraries, by the parent's own scripts and no other way.
    for (final script in ['build-android.sh', 'build-xcframework.sh']) {
      final failure = await _tool(
        'tools/$script',
        p.join(checkout.path, 'tools', script),
        ['--keep-bindings'],
        saying: 'running tools/$script --keep-bindings in ${checkout.path}',
        directory: checkout,
        environment: tools,
      );
      if (failure != null) return stop(failure, _stopping ? '' : doctor);
    }

    // The Maven repository, by the parent's own publish task, under the
    // version that names the commit.
    final libraries = pinnedVersion(version, commit);
    final maven = _partIn(temporary, builtParentMaven);
    final gradle = Directory(p.join(checkout.path, 'android', 'sdk'));
    final published = await _tool(
      'the publish task',
      p.join(gradle.path, 'gradlew'),
      [
        '--no-daemon',
        '--warning-mode=fail',
        '--console=plain',
        'publishReleasePublicationToLocalProofRepository',
        '-Pcraftbridge.version=$libraries',
        '-Pcraftbridge.localRepo=$maven',
      ],
      saying: 'publishing $libraries to $maven',
      directory: gradle,
      environment: tools,
    );
    if (published != null) {
      return stop(published, _stopping ? '' : doctor);
    }

    // The Swift package with its built XCFramework, without build state:
    // what the checkout's folder holds, into the folder a built parent has
    // it in.
    final iosSource = '${p.join(checkout.path, 'ios', 'sdk')}${p.separator}';
    final iosTarget = '$swiftPackage${p.separator}';
    final copied = await _tool(
      'the copy of ios/sdk',
      'rsync',
      [
        '-a',
        '--exclude',
        '.build',
        '--exclude',
        '.swiftpm',
        iosSource,
        iosTarget,
      ],
      saying: 'copying $iosSource into $iosTarget without its build state',
      directory: checkout,
    );
    if (copied != null) return stop(copied);

    // The parent's two generated models, byte for byte, beside the libraries.
    final models = '${_partIn(temporary, builtParentModels)}${p.separator}';
    final modelsCopied = await _tool(
      'the copy of the generated models',
      'rsync',
      [
        '-a',
        for (final model in parentModels) p.join(checkout.path, model.path),
        models,
      ],
      saying: 'copying the generated models into $models',
      directory: checkout,
    );
    if (modelsCopied != null) return stop(modelsCopied);

    // What the parent's own scripts make beside the libraries.
    final madeFailure = await _makeParts(checkout, temporary, [
      for (final made in builtParentMadeParts) made.part,
    ]);
    if (madeFailure != null) {
      return stop(madeFailure, _stopping ? '' : doctor);
    }

    // Complete: the name it keeps, and nothing may change under it again.
    final built = builtParentIn(parents, commit);
    temporary.renameSync(built.path);
    final unsealed = await _tool(
      'chmod',
      'chmod',
      ['-R', 'a-w', built.path],
      saying:
          'renamed ${temporary.path} to ${built.path}, and making it '
          'read-only',
      directory: Directory(parents),
      always: true,
    );
    if (unsealed != null) {
      say(
        'parent: $unsealed: ${built.path} is complete under its final name '
        'but not read-only; make it so by hand: chmod -R a-w "${built.path}"',
      );
      return 1;
    }
    say('parent: built ${built.path}');
    return 0;
  }

  /// Adds [parts], those of [builtParentMadeParts] the standing built parent
  /// of the commit lacks, built before the command made them: they are made
  /// in a folder of their own beside it, and only once whole are they moved
  /// in, the one change a built parent takes, with the parent made writable
  /// for that alone and read-only again however the move ends. Answers the
  /// command's exit code.
  Future<int> addParts(
    Directory checkout,
    List<String> parts, {
    required bool own,
  }) async {
    final fit = own
        ? await _ownCheckout(checkout)
        : await _namedCheckout(checkout);
    if (!fit || !_madePartsPresent(checkout)) return 1;
    final built = builtParentIn(parents, commit);
    final scratch = temporaryPartsIn(parents, commit);
    if (scratch.existsSync()) {
      say(
        'parent: removing the folder of parts a killed run left behind: '
        '${scratch.path}',
      );
      scratch.deleteSync(recursive: true);
    }
    scratch.createSync(recursive: true);
    say(
      'parent: ${built.path} was built before the command made '
      '${parts.join(' and ')}: adding it',
    );
    final failure = await _makeParts(checkout, scratch, parts);
    if (failure != null) {
      final fate = _toolLeft is ToolGone
          ? _removedParts(scratch)
          : 'the folder of parts is left, as a tool that did not end may '
                'still write in it';
      say(
        'parent: $failure: $fate; ${built.path} is as it was.'
        '${_stopping ? '' : _doctorWords(checkout)}',
      );
      return 1;
    }
    // The parent is writable only while the parts go in, and sealed again
    // whatever happens, as a build seals the parent it completes.
    final unsealed = await _tool(
      'chmod',
      'chmod',
      ['-R', 'u+w', built.path],
      saying: 'making ${built.path} writable to add ${parts.join(' and ')}',
      directory: Directory(parents),
      always: true,
    );
    String? moved;
    if (unsealed == null) {
      // What weighs a part, for every reader of a built parent, is the one
      // file it is named by standing; a copy ends whenever the machine
      // stops it, and in whichever order it likes. So the file of each part
      // is held out of the copy of the tree and put in last, once all the
      // rest of the parts stands: a copy that ends midway then leaves the
      // parent holding no part halfway, and the run after it weighs the
      // part lacking still and makes it whole.
      moved = await _tool(
        'the copy of the parts',
        'rsync',
        [
          '-a',
          for (final part in parts) ...['--exclude', part],
          '${scratch.path}${p.separator}',
          '${built.path}${p.separator}',
        ],
        saying:
            'copying everything but ${parts.join(' and ')} into '
            '${built.path}',
        directory: Directory(parents),
        always: true,
      );
      for (final part in parts) {
        if (moved != null) break;
        final stands = builtParentMadeParts
            .firstWhere((made) => made.part == part)
            .what;
        moved = await _tool(
          'the copy of the $stands',
          'rsync',
          [
            '-a',
            _partIn(scratch, part),
            '${File(_partIn(built, part)).parent.path}${p.separator}',
          ],
          saying: 'copying $part into ${built.path}',
          directory: Directory(parents),
          always: true,
        );
      }
    }
    final sealed = await _tool(
      'chmod',
      'chmod',
      ['-R', 'a-w', built.path],
      saying: 'making ${built.path} read-only again',
      directory: Directory(parents),
      always: true,
    );
    final problem = unsealed ?? moved;
    if (problem != null || sealed != null) {
      say(
        'parent: ${problem ?? sealed}: ${built.path} may hold only some of '
        '${parts.join(' and ')}; run the command again, and make it '
        'read-only by hand if it is not: chmod -R a-w "${built.path}"',
      );
      return 1;
    }
    say('parent: ${_removedParts(scratch)}.');
    say('parent: added ${parts.join(' and ')} to ${built.path}');
    return 0;
  }

  /// Removes [scratch], the folder the parts were made in, and says what
  /// became of it.
  String _removedParts(Directory scratch) {
    try {
      if (scratch.existsSync()) scratch.deleteSync(recursive: true);
      return 'the folder of parts is removed';
    } on FileSystemException catch (error) {
      return 'the folder of parts could not be removed (${_wordsOf(error)}) '
          'and is left for the next run to remove';
    }
  }

  /// Whether [checkout] holds what every part of a built parent beside its
  /// libraries is made from: the two scripts that run, and the conformance
  /// corpus that is copied. The refusal said when one is missing: a commit
  /// that cannot make a part is no commit to build from, and it is found
  /// before anything is built.
  bool _madePartsPresent(Directory checkout) {
    for (final script in _partScripts) {
      if (!File(p.join(checkout.path, 'tools', script)).existsSync()) {
        say(
          'parent: the checkout at $commit has no tools/$script: '
          '${checkout.path} gives no way to make a part a built parent '
          'holds; name a commit that has it.',
        );
        return false;
      }
    }
    if (!File(p.join(checkout.path, builtParentCorpus)).existsSync()) {
      final what = builtParentMadeParts
          .firstWhere((made) => made.part == builtParentCorpus)
          .what;
      say(
        'parent: the checkout at $commit has no $what: '
        '$builtParentCorpus is not in ${checkout.path}; a built parent holds '
        'the corpus of the parent it is built from: name a commit that has '
        'it.',
      );
      return false;
    }
    return true;
  }

  /// Makes [parts] of a built parent in [into], laid out as a built parent is:
  /// the Birthday Card by the parent's own `tools/birthday-card.sh`, the
  /// engine's command line by the program `tools/oracle.sh` prints the path
  /// of, copied with its mode, and the conformance corpus by a copy of its
  /// file with the folder of its fixtures beside it, byte for byte as the
  /// checkout holds them. Answers nothing when each stands, or the words that
  /// say how one did not.
  Future<String?> _makeParts(
    Directory checkout,
    Directory into,
    List<String> parts,
  ) async {
    if (parts.contains(builtParentBirthdayCard)) {
      final card = File(_partIn(into, builtParentBirthdayCard));
      final failure = await _tool(
        'tools/$_birthdayCardScript',
        p.join(checkout.path, 'tools', _birthdayCardScript),
        [card.parent.path],
        saying:
            'running tools/$_birthdayCardScript ${card.parent.path} in '
            '${checkout.path}',
        directory: checkout,
      );
      if (failure != null) return failure;
      if (!card.existsSync()) {
        return 'tools/$_birthdayCardScript wrote no $builtParentBirthdayCard';
      }
    }
    if (parts.contains(builtParentCommandLine)) {
      final printed = await _toolPrinting(
        'tools/$_oracleScript',
        p.join(checkout.path, 'tools', _oracleScript),
        saying: 'running tools/$_oracleScript in ${checkout.path}',
        directory: checkout,
      );
      if (printed.failure != null) return printed.failure;
      final named = printed.output.trim().split('\n').last.trim();
      final program = File(named);
      if (named.isEmpty || !program.existsSync()) {
        return 'tools/$_oracleScript printed no program that stands: '
            '${named.isEmpty ? 'nothing' : named}';
      }
      final target = File(_partIn(into, builtParentCommandLine));
      if (p.basename(program.path) != p.basename(target.path)) {
        return 'tools/$_oracleScript built ${p.basename(program.path)}, '
            'where a built parent holds ${p.basename(target.path)}';
      }
      target.parent.createSync(recursive: true);
      final copied = await _tool(
        'the copy of the engine\'s command line',
        'rsync',
        ['-a', program.path, '${target.parent.path}${p.separator}'],
        saying: 'copying ${program.path} into ${target.parent.path}',
        directory: checkout,
      );
      if (copied != null) return copied;
    }
    if (parts.contains(builtParentCorpus)) {
      final corpus = File(_partIn(into, builtParentCorpus));
      // The step makes the folder it copies into, as the step that copies
      // the engine's command line does: which folders a copy makes on the
      // way to the place it is told is the copy's own business, and one
      // that makes none must find its destination standing.
      corpus.parent.createSync(recursive: true);
      final copied = await _tool(
        'the copy of the conformance corpus',
        'rsync',
        [
          '-a',
          p.join(checkout.path, builtParentCorpus),
          p.join(checkout.path, builtParentCorpusFixtures),
          '${corpus.parent.path}${p.separator}',
        ],
        saying: 'copying the conformance corpus into ${corpus.parent.path}',
        directory: checkout,
      );
      if (copied != null) return copied;
    }
    return null;
  }

  /// Runs [executable] in [directory] as [_tool] does, but holds what it
  /// prints apart, since the parent's script that finds the engine's command
  /// line answers by printing where it is. [failure] is null when it
  /// succeeded.
  Future<({String? failure, String output})> _toolPrinting(
    String what,
    String executable, {
    required String saying,
    required Directory directory,
  }) async {
    if (_stopping) {
      return (failure: '$_stopped before $what started', output: '');
    }
    say('parent: $saying');
    final RunResult result;
    try {
      result = await shell.capture(executable, const [], directory: directory);
    } on ProcessException catch (error) {
      await _toolSeen();
      return (failure: '$what could not start: ${error.message}', output: '');
    }
    await _toolSeen();
    if (_stopping) return (failure: '$_stopped while $what ran', output: '');
    if (result.exitCode != 0) {
      _echo(result.stderr);
      return (failure: '$what failed with exit ${result.exitCode}', output: '');
    }
    return (failure: null, output: result.stdout);
  }

  /// What the parent's own tools need of a machine is the parent's to name:
  /// the sentence that sends a person to its doctor in [checkout], after a
  /// tool of the parent's could not start or failed.
  String _doctorWords(Directory checkout) =>
      ' What the parent\'s build needs of a machine, its own doctor names '
      'with each fix: "${p.join(checkout.path, 'tools', 'doctor.sh')}"';

  /// Fetches the parent's repository into the command's own clone
  /// [checkout], and answers nothing when it did or the words that say how
  /// it did not.
  Future<String?> _fetch(Directory checkout) => _tool(
    'git fetch',
    'git',
    ['fetch', 'origin'],
    saying: 'fetching ${pin.repository} into ${checkout.path}',
    directory: checkout,
  );

  /// The commit [name] names in the command's own clone [checkout], in full,
  /// with the version the parent gives at it, or null after saying why there
  /// is none: the repository holds no such commit or more than one, [name]
  /// is a branch or a tag rather than the commit's id, its `main` does not
  /// reach it, or it gives no version.
  ///
  /// Only the clone's objects and remote-tracking branches are read, so the
  /// clone is fetched into, and only when it does not answer the question as
  /// it stands, never switched.
  Future<ParentCommit?> resolve(String name, Directory checkout) async {
    if (!await _ownClone(checkout)) return null;
    var fetched = false;
    Future<bool> fetch() async {
      fetched = true;
      final failure = await _fetch(checkout);
      if (failure == null) return true;
      say('parent: $failure in ${checkout.path}: nothing was changed.');
      return false;
    }

    final ask = ['rev-parse', '--verify', '--quiet', '$name^{commit}'];
    var full = await _git(checkout, ask);
    if (full == null) {
      if (!await fetch()) return null;
      full = await _git(checkout, ask);
    }
    if (full == null || !isCommitText(full)) {
      say(
        'parent: ${pin.repository} holds no one commit that $name names: '
        'name a commit it has, by enough of its id to tell it from the rest.',
      );
      return null;
    }
    // Git takes a tag or a branch of that name before an id it abbreviates,
    // and such a name moves: what is named must be the id of the commit.
    if (!full.startsWith(name)) {
      say(
        'parent: $name is a branch or a tag of ${pin.repository}, at $full, '
        'not the id of a commit: a pin moves only to a commit, named by its '
        'id.',
      );
      return null;
    }
    final commit = full;
    Future<bool> reached() async =>
        await _git(checkout, [
          'merge-base',
          '--is-ancestor',
          commit,
          'refs/remotes/origin/$parentMain',
        ]) !=
        null;
    // A commit made since the clone last fetched is found by fetching once.
    final stands =
        await reached() || (!fetched && await fetch() && await reached());
    if (!stands) {
      say(
        'parent: ${pin.repository}\'s $parentMain does not reach $full: a '
        'pin moves only to a commit $parentMain reaches, never to a branch, '
        'a tag or a commit of another line.',
      );
      return null;
    }
    final cargo = await _git(checkout, ['show', '$full:$cargoManifest']);
    final version = cargo == null ? null : cargoVersionIn(cargo);
    if (version == null) {
      say(
        'parent: $cargoManifest at $full gives no [workspace.package] '
        'version: $full is no commit to build from.',
      );
      return null;
    }
    return (commit: full, version: version);
  }

  /// Builds the Rust program called [name] at the commit, in the command's
  /// own clone [checkout] checked out there, by the parent's own `cargo`
  /// and its lock file, and runs it with [arguments]: answers what it
  /// printed and how it ended, or null after saying why it did not run.
  ///
  /// The path of the binary is the one Cargo itself reports, and the build
  /// state it leaves is the clone's own, git-ignored.
  Future<RunResult?> program(
    Directory checkout,
    String name,
    List<String> arguments,
  ) async {
    if (!await _ownCheckout(checkout)) return null;
    final rust = Directory(p.join(checkout.path, 'rust'));
    say('parent: building $name in ${rust.path}');
    final RunResult built;
    try {
      built = await shell.capture('cargo', [
        'build',
        '--package',
        name,
        '--locked',
        '--message-format=json-render-diagnostics',
      ], directory: rust);
    } on ProcessException catch (error) {
      if (_stoppedWhile('cargo build of $name')) return null;
      say(
        'parent: cargo, the parent\'s Rust build, could not start: '
        '${error.message}.${_doctorWords(checkout)}',
      );
      return null;
    }
    if (_stoppedWhile('cargo build of $name')) return null;
    if (built.exitCode != 0) {
      say('parent: cargo build of $name failed with exit ${built.exitCode}:');
      _echo(built.stderr);
      say('parent:${_doctorWords(checkout)}');
      return null;
    }
    final binary = _executableOf(built.stdout, name);
    if (binary == null) {
      say('parent: cargo built $name but reported no binary for it.');
      return null;
    }
    say('parent: running $name ${arguments.join(' ')}');
    final RunResult ran;
    try {
      ran = await shell.capture(binary, arguments, directory: checkout);
    } on ProcessException catch (error) {
      if (_stoppedWhile(name)) return null;
      say('parent: $binary could not start: ${error.message}');
      return null;
    }
    // A tool the stop ended may answer with success, having printed only
    // part of what it would have, so nothing it printed is taken.
    return _stoppedWhile(name) ? null : ran;
  }

  /// Whether the build was stopped while [what] ran, saying so where it was.
  bool _stoppedWhile(String what) {
    if (!_stopping) return false;
    say('parent: $_stopped while $what ran: nothing was changed.');
    return true;
  }

  /// Whether [checkout], the one the caller named, is the top folder of a
  /// git checkout that stands at the commit with no change to a tracked file,
  /// the refusal said when it is not. Git is only asked here: nothing in a
  /// checkout the caller owns is changed to make it fit.
  Future<bool> _namedCheckout(Directory checkout) async {
    final top = checkout.existsSync()
        ? await _git(checkout, ['rev-parse', '--show-toplevel'])
        : null;
    if (top == null || !FileSystemEntity.identicalSync(top, checkout.path)) {
      say(
        'parent: ${checkout.path} is not the top folder of a git checkout: '
        '--checkout names the folder of a CraftBridge checkout.',
      );
      return false;
    }
    final head = await _git(checkout, ['rev-parse', 'HEAD']);
    if (head != commit) {
      say(
        'parent: ${checkout.path} is at ${head ?? 'no commit'}, not $commit: '
        'check the commit out there, or name another checkout.',
      );
      return false;
    }
    return _standsClean(
      checkout,
      'commit them or restore them, or name a clean checkout',
    );
  }

  /// What to do about a clone that holds a change to a tracked file.
  String _restoreWords(Directory checkout) =>
      'restore them there, or remove the clone and run again, and the '
      'command clones afresh: rm -rf "${checkout.path}"';

  /// Whether [checkout], the place of the command's own clone of the pinned
  /// repository, holds that clone, made when it is not there, with no change
  /// to a tracked file: the refusal said when it does not. Asked before the
  /// clone is fetched into or switched: git would carry a change to a tracked
  /// file over to the commit it checks out, or stop halfway at one it cannot
  /// carry.
  Future<bool> _ownClone(Directory checkout) async {
    final there = FileSystemEntity.typeSync(checkout.path, followLinks: false);
    if (there == FileSystemEntityType.notFound) {
      checkout.parent.createSync(recursive: true);
      final failure = await _tool(
        'git clone',
        'git',
        ['clone', pin.repository, checkout.path],
        saying: 'cloning ${pin.repository} into ${checkout.path}',
        directory: checkout.parent,
      );
      if (failure != null) {
        say('parent: $failure: nothing was built.');
        return false;
      }
    }

    // Before any git command that changes a checkout: this folder must be
    // the clone made here, whose git folder lies in it. A linked worktree, a
    // link to another checkout or a plain folder inside another repository
    // would each hand that other checkout to the commands below.
    // Git answers with the folder as the file system names it, every link
    // followed, so the folder of built parents is named the same way, and
    // the clone's own place below it as it is written.
    final own = p.join(
      Directory(parents).resolveSymbolicLinksSync(),
      p.relative(checkout.path, from: parents),
      '.git',
    );
    final gitFolder = await _git(checkout, ['rev-parse', '--absolute-git-dir']);
    // The address as the clone holds it, which is as `parent.yaml` wrote it
    // when the clone was made: a pin that has moved to another repository
    // must not be looked for in a clone of the one it left.
    final origin = gitFolder == own
        ? await _git(checkout, ['config', '--get', 'remote.origin.url'])
        : null;
    final notOwn = gitFolder == null
        ? 'git finds no checkout there'
        : gitFolder != own
        ? 'its git folder is $gitFolder, not $own'
        : origin != pin.repository
        ? 'it is a clone of ${origin ?? 'no repository'}, not of '
              '${pin.repository}, which ${pin.file.path} names'
        : null;
    if (notOwn != null) {
      say(
        'parent: ${checkout.path} is not the clone this command makes for '
        'itself: $notOwn. The command checks a commit out only in its own '
        'clone, never in a checkout other work reads: move ${checkout.path} '
        'away and run again, and the command clones the repository there.',
      );
      return false;
    }

    return _standsClean(checkout, _restoreWords(checkout));
  }

  /// Whether [checkout], the place of the command's own clone of the pinned
  /// repository, holds that clone standing at the commit with no change to a
  /// tracked file, the refusal said when it does not. The clone is made when
  /// it is not there, fetched into only when it does not hold the commit,
  /// and checked out only when it stands at another one, and neither while
  /// it holds a change to a tracked file.
  Future<bool> _ownCheckout(Directory checkout) async {
    if (!await _ownClone(checkout)) return false;
    final restore = _restoreWords(checkout);
    final wanted = ['rev-parse', '--verify', '--quiet', '$commit^{commit}'];
    if (await _git(checkout, wanted) == null) {
      final failure = await _fetch(checkout);
      if (failure != null) {
        say('parent: $failure in ${checkout.path}: nothing was built.');
        return false;
      }
      if (await _git(checkout, wanted) == null) {
        say(
          'parent: ${pin.repository} holds no commit $commit: name a commit '
          'it has.',
        );
        return false;
      }
    }
    if (await _git(checkout, ['rev-parse', 'HEAD']) == commit) return true;
    final failure = await _tool(
      'git checkout',
      'git',
      ['checkout', '--quiet', '--detach', commit],
      saying: 'checking out $commit in ${checkout.path}',
      directory: checkout,
    );
    if (failure != null) {
      say(
        'parent: $failure in ${checkout.path}: restore what was changed '
        'there, or remove the clone and run again, and the command clones '
        'afresh: rm -rf "${checkout.path}"',
      );
      return false;
    }
    // What is built is the commit and nothing else: asked again of the tree
    // git has just written.
    return _standsClean(checkout, restore);
  }
}

/// The version [cargo], the parent's `rust/Cargo.toml`, gives its
/// `[workspace.package]`, read by a TOML reader and never by a search of the
/// text, or null when the file is not there, is no TOML or gives none.
String? _cargoVersion(File cargo) {
  try {
    return cargoVersionIn(cargo.readAsStringSync());
  } on FileSystemException {
    return null;
  }
}

/// The version the text of a `rust/Cargo.toml` gives its
/// `[workspace.package]`, or null when it is no TOML or gives none.
String? cargoVersionIn(String cargo) {
  final Object document;
  try {
    document = TomlDocument.parse(cargo).toMap();
  } on FormatException {
    return null;
  }
  final Object? workspace = document is Map ? document['workspace'] : null;
  final Object? package = workspace is Map ? workspace['package'] : null;
  final Object? version = package is Map ? package['version'] : null;
  return version is String && version.isNotEmpty ? version : null;
}

/// The executable Cargo reports it built for the binary [name], from the
/// JSON messages of a build run with `--message-format=json`, or null when it
/// reported none.
String? _executableOf(String messages, String name) {
  for (final line in messages.split('\n')) {
    try {
      if (jsonDecode(line)
          case {
            'reason': 'compiler-artifact',
            'target': {
              'name': final String target,
              'kind': final List<Object?> kind,
            },
            'executable': final String executable,
          }
          when target == name && kind.contains('bin')) {
        return executable;
      }
    } on FormatException {
      // A line that is no JSON is no message of Cargo's.
    }
  }
  return null;
}

/// The parent's script that makes the Birthday Card, and the one that builds
/// the engine's command line and prints where it is.
const _birthdayCardScript = 'birthday-card.sh';
const _oracleScript = 'oracle.sh';

/// The scripts a checkout must hold to make [builtParentMadeParts].
const _partScripts = [_birthdayCardScript, _oracleScript];

/// The branch of the parent a pin moves along: a pin names only a commit it
/// reaches.
const parentMain = 'main';

/// The parent's workspace manifest, by its path from the root of a checkout.
const cargoManifest = 'rust/Cargo.toml';

/// A commit of the parent in full, with the version the parent gives at it.
typedef ParentCommit = ({String commit, String version});

/// Runs [work] in the command's own clone of the parent, with the build lock
/// of the folder [environment] names held, so that nothing else switches the
/// clone meanwhile. Answers what [work] answers, or null after saying why it
/// did not run: no folder of built parents, a held lock, or a file system
/// that refuses. [stop] is the stop of the run this is a step of, which ends
/// the work as it ends a build ([runParentBuild]), the lock kept for a tool
/// it did not end.
Future<T?> _inOwnClone<T>(
  String commit, {
  required Parent pin,
  required Shell shell,
  required void Function(String line) say,
  required Map<String, String> environment,
  required Future<T?> Function(_Build build, Directory checkout) work,
  RunStop? stop,
}) async {
  final named = parentsFolder(environment);
  if (named == null) {
    say('parent: $parentsNotSet');
    return null;
  }
  final parents = p.normalize(Directory(named).absolute.path);
  final checkout = ownedCheckoutIn(parents, pin.repository);
  final build = _Build(
    shell: shell,
    say: say,
    pin: pin,
    commit: commit,
    pinned: false,
    parents: parents,
    tools: const {},
  )..hear(null, partOf: stop);
  return _underLock(
    parents,
    commit,
    checkout,
    say,
    refused: null,
    work: () async {
      try {
        return await work(build, checkout);
      } on _Stopped catch (stopped) {
        say('parent: ${stopped.when}: nothing was changed.');
        return null;
      }
    },
    keptFor: build.lockKeptFor,
    failed: (error) {
      say('parent: ${_wordsOf(error)}: nothing was changed.');
      return null;
    },
  );
}

/// The commit [name], an id as git abbreviates it or in full, names in the
/// parent's repository `pin` names, in full and with the version the parent
/// gives at it, or null after saying why it names none: the repository holds
/// no one such commit, or its `main` does not reach it.
///
/// It is asked of the command's own clone, the one [runParentBuild] keeps,
/// under the lock it takes, and of no other checkout. The clone is made when
/// it is not there and fetched into when it cannot answer; it is never
/// switched, so nothing is built and nothing but the clone changes. [stop]
/// is the stop of the run the question is a step of, which ends it as it
/// ends a build ([runParentBuild]).
Future<ParentCommit?> resolveParentCommit(
  String name, {
  required Parent pin,
  required Shell shell,
  required void Function(String line) say,
  required Map<String, String> environment,
  RunStop? stop,
}) => _inOwnClone(
  name,
  pin: pin,
  shell: shell,
  say: say,
  environment: environment,
  stop: stop,
  work: (build, checkout) => build.resolve(name, checkout),
);

/// Runs the program of the parent called [program], a binary of the parent's
/// Rust workspace, with [arguments] as it is at [commit]: built by the
/// parent's own `cargo` in the command's own clone, switched to [commit]
/// under the build lock, and run there. Answers what it printed and its exit
/// code, or null after saying why it did not run. The parent decides what the
/// program says, and this decides nothing about it. [stop] is the stop of the
/// run the program is a step of, which ends it as it ends a build
/// ([runParentBuild]): a program it reaches answers null.
Future<RunResult?> runParentProgram(
  String commit,
  String program,
  List<String> arguments, {
  required Parent pin,
  required Shell shell,
  required void Function(String line) say,
  required Map<String, String> environment,
  RunStop? stop,
}) => _inOwnClone(
  commit,
  pin: pin,
  shell: shell,
  say: say,
  environment: environment,
  stop: stop,
  work: (build, checkout) => build.program(checkout, program, arguments),
);
