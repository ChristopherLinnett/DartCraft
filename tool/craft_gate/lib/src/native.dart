/// The gate's native stages: a plugin's Kotlin and Swift, built and tested
/// against the parent at the pin, in the repository's own example app.
///
/// These two stages are the one place the commands that build and test the
/// native side are written. A stage is skipped by name only where nothing
/// done to the machine would let it run: on the run that says it cannot
/// reach the built parent, the hosted one, and on a system its toolchain
/// does not run on, as Xcode runs on a Mac alone. On every other run it
/// runs, and a tool the machine can have and lacks fails it with the fix: a
/// machine that could build and test the native code never passes without
/// doing so. Neither starts an emulator or needs a device beyond the one
/// simulator the Swift tests run in: the integration tests, which drive the
/// app on a device, are no part of either.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'gate.dart';
import 'generators.dart';
import 'packages.dart';
import 'parent.dart';
import 'pin_files.dart';
import 'shell.dart';
import 'toolchain.dart';

/// The platforms a plugin has a native side for, each by the one word Flutter
/// has for it: the key of a plugin's manifest, and the folder of an app's
/// host project.
const _android = 'android';
const _ios = 'ios';

/// The apps of the repository that build its plugins' native side for
/// [platform]: every package Flutter builds as an app and not as a plugin
/// that holds a host project for the platform.
///
/// A plugin's Kotlin and Swift compile only inside an app, which brings
/// Flutter's own framework and the plugin's module with it, so the example
/// app is where the stages build and test them. A repository with no such
/// app has no native side to hold, and its stages pass having run nothing.
List<Package> _apps(Gate gate, String platform) => [
  for (final package in gate.packages)
    if (package.usesFlutter &&
        package.pluginPlatforms.isEmpty &&
        Directory(p.join(package.directory.path, platform)).existsSync())
      package,
];

/// Why a native stage is skipped on the run that says it cannot reach the
/// built parent, or null on every other run. [runWithoutParent] is the one
/// definition of that run: a run that names the folder of built parents
/// never answers it, and one that names none without the setting fails by
/// name inside the stage, as the `generated` stage fails.
String? _withoutParent(Gate gate) {
  final without = runWithoutParent(gate.environment);
  return without == null
      ? null
      : 'it builds against the built parent, and $without';
}

/// The folder of the built parent of the pin, or null once the gate has said
/// in [stage]'s name why there is none, in the words of the pin's one reader.
Directory? _builtParent(Gate gate, String stage) {
  final (:folder, :problem) = findBuiltParent(gate.root, gate.environment);
  if (folder == null) gate.say('gate: $stage: $problem');
  return folder;
}

/// What every command of a native stage is handed beside the gate's own
/// variables: the folder of built parents the gate itself found [parent] in,
/// by the one path the disk has for it. A build reads the variable from a
/// folder of its own, where a path written from the gate's would lead
/// elsewhere, and so reads the parent the gate read.
Map<String, String> _withParents(Directory parent) => {
  parentsVariable: parent.parent.resolveSymbolicLinksSync(),
};

/// What ends the line of a stage skipped for its toolchain: which of the two
/// cases the line is. A system the toolchain does not run on cannot be made
/// to run the stage, so the stage is skipped there and is no failure.
const cannotHave =
    'a toolchain this machine cannot have, which skips the stage and never '
    'fails it';

/// What stands between what a machine lacks and the fix, in the line of a
/// stage that fails for it: which of the two cases the line is. A machine
/// that can have the tool could build and test the native code, so the lack
/// is a failure and never a skip.
const canHave =
    'a tool this machine can have and lacks, which fails the stage and never '
    'skips it';

/// The line of a stage that fails for what the machine can have and lacks:
/// which case it is, then the [refusal] that says what is lacking and the fix.
String _lacking(String refusal) => '$canHave: $refusal';

/// Why this run cannot make the `android` check at all, or null when it can:
/// it is the run that says it cannot reach the built parent. No system is
/// one the Android toolchain does not run on, so no run is skipped for it: a
/// machine without an Android SDK or a JDK fails the stage with the fix.
Future<String?> androidMissing(Gate gate) async =>
    _apps(gate, _android).isEmpty ? null : _withoutParent(gate);

/// The Gradle task that compiles a module's Kotlin, and its tests' Kotlin,
/// for the debug build, and runs its unit tests on the JVM.
const _unitTests = 'testDebugUnitTest';

/// The `android` stage: the plugin's Kotlin compiles against the parent at
/// the pin, and its JVM unit tests pass.
///
/// In each app of the repository Flutter first writes what git ignores of
/// the Gradle build (`flutter build apk --config-only`: the wrapper, and
/// where the Flutter and Android SDKs are). The app's own wrapper then runs
/// the unit tests of `:app`, Flutter's one name for an app's module, and of
/// each plugin of the repository, whose module Flutter names after its
/// package. Compiling them compiles the plugin's Kotlin against the parent's
/// libraries, which the plugin's own build file holds strictly to the pinned
/// version in the built parent's folder. So a Kotlin file added to the
/// plugin, or a test added to either module, is held with no change here.
///
/// A machine without an Android SDK or a JDK fails, each named with its fix,
/// and nothing is built. And the parent's Gradle script is held to no
/// refusal of its own going unheld: what its pin file must give is checked
/// here first, in the script's own words, and its refusals of the folder of
/// built parents the stage says where it looks for the parent.
///
/// It holds no lint of the parent's: the parent's formatting, detekt and
/// Android Lint rules for an app's Kotlin are convention plugins of its own
/// Gradle build, which it publishes nowhere, and its ktlint style is a file
/// at its repository's root that no built parent holds. None can be taken as
/// a dependency, and none is copied here.
Future<bool> androidStage(Gate gate) async {
  final apps = _apps(gate, _android);
  if (apps.isEmpty) return true;
  final parent = _builtParent(gate, _android);
  if (parent == null) return false;
  final (sdk, noSdk) = await findAndroidSdk(
    gate.shell,
    environment: gate.environment,
    directory: gate.root,
  );
  final (jdk, noJdk) = await findParentJdk(gate.shell, directory: gate.root);
  for (final refusal in [?noSdk, ?noJdk]) {
    gate.say('gate: $_android: ${_lacking(refusal)}');
  }
  if (sdk == null || jdk == null) return false;
  if (!_pinFilesHeld(gate)) return false;
  final environment = {..._withParents(parent), 'JAVA_HOME': jdk.path};
  final tasks = [
    ':app:$_unitTests',
    for (final package in gate.packages)
      if (package.pluginPlatforms.contains(_android))
        ':${package.name}:$_unitTests',
  ];
  // The wrapper Flutter writes for the system the run is on.
  final wrapper = gate.operatingSystem == 'windows' ? 'gradlew.bat' : 'gradlew';
  var passed = true;
  for (final app in apps) {
    final host = Directory(p.join(app.directory.path, _android));
    if (!await gate.resolve(app) ||
        await gate.shell.run(
              'flutter',
              ['build', 'apk', '--config-only', '--no-pub'],
              directory: app.directory,
              environment: environment,
            ) !=
            0 ||
        await gate.shell.run(
              p.join(host.path, wrapper),
              tasks,
              directory: host,
              environment: environment,
            ) !=
            0) {
      gate.say('gate: $_android: ${app.name} failed');
      passed = false;
    }
  }
  return passed;
}

/// Holds the pin file of every plugin the `android` stage builds to the
/// lines the parent's Gradle script reads from it, so each refusal of
/// `parent.gradle.kts` fails this stage by name instead of as a Gradle fault
/// somewhere inside an app's build: a file an earlier generator wrote short
/// is refused here in the script's own words. The script's other two
/// refusals — the folder of built parents named by no variable, and no
/// parent of the pin built in the folder it names — the stage has already
/// said, in the pin reader's own words, where it looked for the parent. A
/// pin file no generator has written yet is the `generated` stage's to name.
bool _pinFilesHeld(Gate gate) {
  var passed = true;
  for (final package in gate.packages) {
    if (!package.pluginPlatforms.contains(_android)) continue;
    final file = File(
      p.join(
        package.directory.path,
        _android,
        'generated',
        craftbridgePropertiesName,
      ),
    );
    if (!file.existsSync()) continue;
    final shown = p.posix.joinAll(
      p.split(p.relative(file.path, from: gate.root.path)),
    );
    final lines = file.readAsLinesSync();
    for (final key in craftbridgePropertiesKeys) {
      if (lines.any((line) => line.startsWith('$key='))) continue;
      gate.say('gate: $_android: $shown gives no $key: $pinFileWrittenEarlier');
      passed = false;
    }
  }
  return passed;
}

/// Where the parent keeps its swift-format configuration, in the folder of
/// its Swift package: swift-format's own name for one.
const swiftFormatConfiguration = '.swift-format';

/// Where the parent keeps its SwiftLint configuration, in the folder of its
/// Swift package: SwiftLint's own name for one.
const swiftLintConfiguration = '.swiftlint.yml';

/// Whether [tool] answers on this machine, having said in the stage's name
/// what is lacking, and its fix, where it does not.
Future<bool> _answers(Gate gate, IosTool tool) async {
  final answers = await toolAnswers(gate.shell, tool, directory: gate.root);
  if (!answers) {
    gate.say(
      'gate: $_ios: ${_lacking('${tool.name} does not answer '
      '(${askedOf(tool)}): ${tool.fix}')}',
    );
  }
  return answers;
}

/// Why no run on this system can make the `ios` check, or null on a Mac:
/// Xcode runs on macOS alone, so nothing installed elsewhere supplies it.
String? _noXcodeHere(Gate gate) => gate.operatingSystem == 'macos'
    ? null
    : 'Xcode, which builds and tests Swift for iOS, runs on macOS alone, and '
          'this machine runs ${gate.operatingSystem}: $cannotHave';

/// Why this run cannot make the `ios` check at all, or null when it can: it
/// is the run that says it cannot reach the built parent, or it is on a
/// system Xcode does not run on. A Mac is never skipped for a tool: one
/// without Xcode, its swift-format or SwiftLint fails the stage with the fix.
Future<String?> iosMissing(Gate gate) async => _apps(gate, _ios).isEmpty
    ? null
    : _withoutParent(gate) ?? _noXcodeHere(gate);

/// The variable that names the simulator the `ios` stage runs the Swift
/// tests in, by its name or its UDID: the one place a simulator is named. A
/// simulator is a machine's own and no file of a repository's, and a machine
/// several runs share gives each its own, so there is no default: a
/// simulator nobody chose is never used, and a run that names none is told
/// which the machine has, each with the words that name it.
const simulatorVariable = 'CRAFT_GATE_SIMULATOR';

/// What to do about a [simulatorVariable] that names no one simulator, which
/// the refusal says before it lists the machine's simulators.
const simulatorFix =
    "set it to the name or the UDID of one of this machine's iOS simulators, "
    'each listed here with the words that name it';

/// What the stage says on a machine that has no iOS simulator it can boot.
const noSimulators =
    'xcrun simctl list lists no available iOS simulator on this machine, and '
    'the Swift tests run in one: add one in Xcode, under Window, Devices and '
    'Simulators, and name it in $simulatorVariable';

/// An iOS simulator of the machine: its UDID, its name, the iOS release it
/// runs as simctl names it, and whether it is running.
typedef _Simulator = ({String udid, String name, String release, bool booted});

/// The iOS simulators the machine has and can boot, in the order simctl
/// lists them.
///
/// `xcrun simctl list --json` answers every runtime and every device of the
/// machine, through the one listing the doctor reads too. A runtime says
/// which platform it is and whether it can be used, so a watch's or a
/// television's simulator, which `xcodebuild` cannot run an iOS test in, is
/// none of these, and neither is a device whose runtime is gone. A simctl
/// that answers nothing the gate can read answers none.
Future<List<_Simulator>> _simulators(Gate gate) async {
  final Object? listed = await simctlListing(gate.shell, directory: gate.root);
  final Object? runtimes = listed is Map ? listed['runtimes'] : null;
  final Object? devices = listed is Map ? listed['devices'] : null;
  return [
    if (runtimes is List && devices is Map)
      for (final Object? runtime in runtimes)
        if (runtime case {
          'identifier': final String identifier,
          'name': final String release,
          'platform': 'iOS',
          'isAvailable': true,
        })
          if (devices[identifier] case final List<Object?> held)
            for (final device in held.whereType<Map<Object?, Object?>>())
              if (device case {
                'udid': final String udid,
                'name': final String name,
                'isAvailable': true,
              })
                (
                  udid: udid,
                  name: name,
                  release: release,
                  booted: device['state'] == 'Booted',
                ),
  ];
}

/// One line of a refusal's list: a simulator by its name, the iOS release it
/// runs and whether it is running, then the words that name it in
/// [simulatorVariable], last on the line so they are copied as they stand.
String _listed(_Simulator simulator) =>
    '  ${simulator.name} (${simulator.release}'
    '${simulator.booted ? ', booted' : ''}): '
    '$simulatorVariable=${simulator.udid}';

/// The UDID of the simulator [simulatorVariable] names, or the [refusal]
/// that says why it names none and what to do: its first line the reason and
/// the fix, and one line after it for each simulator the developer can name.
///
/// A name is turned into the one device it names here, so a simulator that
/// does not exist is refused before anything is built. A name two simulators
/// share, as one of each iOS release does, is refused too: the tests run in
/// one device, and the run says which.
Future<({String? udid, List<String> refusal})> _simulator(Gate gate) async {
  final simulators = await _simulators(gate);
  if (simulators.isEmpty) return (udid: null, refusal: const [noSimulators]);
  final named = gate.environment[simulatorVariable]?.trim() ?? '';
  final found = [
    for (final simulator in simulators)
      if (simulator.udid == named || simulator.name == named) simulator,
  ];
  if (found.length == 1) {
    return (udid: found.single.udid, refusal: const <String>[]);
  }
  return (
    udid: null,
    refusal: [
      if (named.isEmpty)
        '$simulatorVariable is not set, and no simulator is taken that '
            'nobody chose: $simulatorFix'
      else if (found.isEmpty)
        '$simulatorVariable names $named, and this machine has no available '
            'iOS simulator of that name or UDID: $simulatorFix'
      else
        '$simulatorVariable names $named, a name ${found.length} of this '
            "machine's iOS simulators share: name the one by its UDID, each "
            'listed here with the words that name it',
      for (final simulator in found.isEmpty ? simulators : found)
        _listed(simulator),
    ],
  );
}

/// The UDID of the simulator the run names, or null once the gate has said,
/// in the `ios` stage's name, why it names none and which the machine has.
Future<String?> _namedSimulator(Gate gate) async {
  final (:udid, :refusal) = await _simulator(gate);
  if (udid == null) {
    gate.say('gate: $_ios: ${refusal.first}');
    for (final simulator in refusal.skip(1)) {
      gate.say(simulator);
    }
  }
  return udid;
}

/// What the `ios` stage asks of the machine before it builds: Xcode answers,
/// and the run names one simulator the machine can boot. swift-format and
/// SwiftLint the stage asks only when it runs. It is asked only of a run the
/// stage is not skipped for ([iosMissing]). Asked, it says what is lacking as
/// the stage does, so a run that would fail for it is refused before it
/// builds ([gateReady]).
Future<bool> iosBeforehand(Gate gate) async =>
    _apps(gate, _ios).isEmpty ||
    (await _answers(gate, xcodeTool) && await _namedSimulator(gate) != null);

/// Holds the repository's written Swift to the parent's own formatting and
/// lint, read from [parent], the built parent of the pin, and answers
/// whether it holds.
///
/// The parent keeps its swift-format and SwiftLint configurations beside its
/// Swift package's manifest, so the built parent holds both and the tools
/// are handed them by path: each is the parent's file at the pinned commit,
/// and a move of the pin moves the rules with it. Neither is copied, and a
/// file of either tool's configuration in this repository fails the stage,
/// since it would be a second definition of rules that are the parent's.
///
/// What is held is the Swift a person writes: every Swift file of the tree
/// that no generator owns. A generated file is its generator's, a tool with
/// a layout of its own, and the `generated` stage holds it byte for byte.
/// swift-format runs as the parent's gate runs it, `lint --strict`.
/// SwiftLint's findings are warnings to it, and what it cannot read of a
/// configuration only a remark on standard error with a clean exit, so it
/// runs `--strict` and anything it says there fails: a lint that ran part of
/// its rules is no pass.
///
/// Each tool is asked whether it is there before it is run. One that is not
/// fails the stage with its fix and the other still runs, so one run names
/// everything a machine lacks beside everything the Swift breaks.
Future<bool> _swiftHeld(Gate gate, Directory parent) async {
  final registry = GeneratorRegistry.read(gate.root);
  if (!registry.isSound) {
    for (final problem in registry.problems) {
      gate.say('gate: $_ios: $problem');
    }
    return false;
  }
  final held = await filesOf(gate.root, gate.shell);
  var passed = true;
  for (final file in held) {
    if (const {
      swiftFormatConfiguration,
      swiftLintConfiguration,
    }.contains(p.posix.basename(file))) {
      gate.say(
        "gate: $_ios: $file: a configuration of the repository's own, and "
        "the Swift here is held to the parent's, read at the pin: take the "
        'file out',
      );
      passed = false;
    }
  }
  final swift = [
    for (final file in filesOfKind(gate.root, held, '.swift'))
      if (!registry.generators.any((generator) => generator.owns(file))) file,
  ];
  if (swift.isEmpty) return passed;
  final package = p.joinAll([
    parent.path,
    ...p.posix.split(builtParentSwiftPackage),
  ]);
  if (!await _answers(gate, swiftFormatTool)) {
    passed = false;
  } else {
    final format = p.join(package, swiftFormatConfiguration);
    // The files go over by name, in as many commands as the length of a
    // command line needs, as the `format` stage hands its files to
    // `dart format`.
    var faults = false;
    final batches = inBatches(swift);
    for (final batch in batches) {
      final formatted = await gate.shell.run('xcrun', [
        'swift-format',
        'lint',
        '--strict',
        '--configuration',
        format,
        ...batch,
      ], directory: gate.root);
      if (formatted != 0) faults = true;
    }
    if (faults) {
      gate.say(
        'gate: $_ios: swift-format finds fault with the Swift under the '
        "parent's configuration; what is a matter of layout it writes "
        'itself: xcrun swift-format format --in-place --configuration '
        // A list too long for one command line is no command to copy.
        '$format ${batches.length == 1 ? swift.join(' ') : '<each file it names above>'}',
      );
      passed = false;
    }
  }
  if (!await _answers(gate, swiftLintTool)) return false;
  final lintConfig = p.join(package, swiftLintConfiguration);
  var lintFault = false;
  var lintRemark = false;
  for (final batch in inBatches(swift)) {
    final linted = await gate.shell.capture('swiftlint', [
      'lint',
      '--no-cache',
      '--quiet',
      '--strict',
      '--config',
      lintConfig,
      ...batch,
    ], directory: gate.root);
    echoRun(gate, linted);
    if (linted.exitCode != 0) {
      lintFault = true;
    } else if (linted.stderr.trim().isNotEmpty) {
      lintRemark = true;
    }
  }
  if (lintFault) {
    gate.say(
      "gate: $_ios: SwiftLint finds fault with the Swift under the parent's "
      'configuration',
    );
    passed = false;
  } else if (lintRemark) {
    gate.say(
      'gate: $_ios: SwiftLint said more than its findings, so it may not '
      "have read the parent's configuration whole, and a lint that ran part "
      'of its rules is no pass',
    );
    passed = false;
  }
  return passed;
}

/// The name of Flutter's own package for its framework, which a plugin's
/// manifest depends on by that name, at one place beside itself.
const flutterFrameworkPackage = 'FlutterFramework';

/// Holds the hand-written Swift of every plugin package of the repository to
/// the Swift language mode the parent is written in, and answers whether it
/// holds. [app] is the app whose host project has been configured for the
/// run, and [udid] the simulator the stage runs its tests in.
///
/// A manifest that keeps its package in an older mode, because Pigeon's
/// generated Swift needs that mode, has the app build the hand-written files
/// in the older mode too: the check is what that hides. SwiftPM reads each
/// manifest and says which mode it names, so a package that names no older
/// mode compiles in Swift 6 where it is built already, and gets no second
/// build. What is hand-written and what is generated comes from the registry
/// of generators.
Future<bool> _swiftSixHeld(
  Gate gate,
  Directory parent,
  Package app,
  String udid,
) async {
  final registry = GeneratorRegistry.read(gate.root);
  if (!registry.isSound) return false; // `_swiftHeld` has said the registry.
  final held = await filesOf(gate.root, gate.shell);
  final swiftFiles = filesOfKind(gate.root, held, '.swift');
  bool owned(String file) =>
      registry.generators.any((generator) => generator.owns(file));
  var passed = true;
  for (final manifest in registry.generators.where(
    (generator) =>
        generator.ownsFile &&
        p.posix.basename(generator.path) == packageManifestName,
  )) {
    final package = p.posix.dirname(manifest.path);
    // The package's compilable Swift: the manifest names the package and is
    // no file of it to compile, so it stands in neither list.
    final sources = [
      for (final file in swiftFiles)
        if (p.posix.isWithin(package, file) && file != manifest.path) file,
    ];
    final handWritten = [
      for (final file in sources)
        if (!owned(file)) file,
    ];
    if (handWritten.isEmpty) continue;
    final name = p.posix.basename(package);
    final scratch = Directory(
      p.join(app.directory.path, 'build', _ios, 'swift-6', name),
    );
    try {
      if (scratch.existsSync()) scratch.deleteSync(recursive: true);
      scratch.createSync(recursive: true);
      final canonical = Directory(scratch.resolveSymbolicLinksSync());
      final older = await _keepsOlderMode(
        gate,
        parent,
        p.join(gate.root.path, package),
        canonical,
      );
      if (older == null) {
        gate.say(
          'gate: $_ios: SwiftPM could not read the manifest of $package, so '
          'its language mode is not known: swift package dump-package names '
          'why',
        );
        passed = false;
      } else if (!older) {
        gate.say(
          'gate: $_ios: $package names no language mode older than the '
          "tools' own, so it compiles in Swift 6 mode already, and no second "
          'build is needed.',
        );
      } else {
        passed =
            await _swiftSixScratch(
              gate,
              parent,
              app,
              udid,
              manifest,
              package,
              sources,
              handWritten,
              canonical,
            ) &&
            passed;
      }
    } on FileSystemException catch (error) {
      gate.say(
        'gate: $_ios: the Swift 6 scratch of $name could not be made: '
        '${error.message}',
      );
      passed = false;
    } finally {
      _removeSwiftSixScratch(scratch);
    }
  }
  return passed;
}

/// Takes [scratch] out, and the folder that holds the scratch of each package
/// once it is empty. A build folder is ignored, so what cannot be removed is
/// left for the next run, which starts by removing it.
void _removeSwiftSixScratch(Directory scratch) {
  try {
    if (scratch.existsSync()) scratch.deleteSync(recursive: true);
    final resting = scratch.parent;
    if (resting.existsSync() && resting.listSync().isEmpty) {
      resting.deleteSync();
    }
  } on FileSystemException {
    // Nothing reads what is left: the next run removes it before it builds.
  }
}

/// Whether the manifest in [folder] keeps its package in a language mode
/// older than Swift 6, as SwiftPM reads it, or null when SwiftPM cannot read
/// it. Its build state goes under [scratch], so the plugin's folder gains
/// nothing.
Future<bool?> _keepsOlderMode(
  Gate gate,
  Directory parent,
  String folder,
  Directory scratch,
) async {
  final RunResult read;
  try {
    read = await gate.shell.capture(
      'swift',
      [
        'package',
        '--package-path',
        folder,
        '--scratch-path',
        p.join(scratch.path, 'manifest'),
        'dump-package',
      ],
      directory: gate.root,
      environment: _withParents(parent),
    );
  } on ProcessException {
    return null;
  }
  if (read.exitCode != 0) {
    echoRun(gate, read);
    return null;
  }
  try {
    if (jsonDecode(read.stdout) case final Map<String, Object?> dumped
        when dumped.containsKey(_languageModesKey)) {
      return switch (dumped[_languageModesKey]) {
        null => false,
        final List<Object?> modes =>
          modes.isNotEmpty &&
              modes.every(
                (mode) => (int.tryParse('$mode'.split('.').first) ?? 0) < 6,
              ),
        _ => null,
      };
    }
  } on FormatException {
    // No JSON: SwiftPM has answered nothing that says a mode.
  }
  return null;
}

/// The key under which `swift package dump-package` answers the language
/// modes a manifest names, null when it names none.
const _languageModesKey = 'swiftLanguageVersions';

/// The scratch build of [package], whose manifest generator is [manifest]: in
/// [scratch], a folder of the ignored build folder of [app], against the
/// built parent at [parent] and [app]'s own framework package, for the
/// simulator [udid]. [sources] are every Swift file of the package and
/// [handWritten] those a person wrote, each a path from the repository's
/// root. Answers whether the hand-written files hold in Swift 6 mode, saying
/// every diagnostic that is not a generated file's own.
///
/// The manifest is its generator's own output with the option that keeps the
/// older mode left out, so the check holds one definition of a manifest, and
/// SwiftPM is asked whether what was written names no older mode. Sources are
/// links at their mirrored places, so the compiler reads the tree's files.
///
/// A generated file that fails in this mode fails the build, so nothing that
/// ends the build early may be left on. Xcode is told to go on past a failed
/// task, and batch mode is off, since a batch that holds the generated file
/// stops at its fault and would take a neighbour's data race with it. What
/// the build found is read from its result bundle through `xcresulttool`, and
/// a hand-written file passes only where that bundle records its compile as
/// succeeded: a build that broke before the compiler reached a file has no
/// diagnostic to show for it, and is no pass.
Future<bool> _swiftSixScratch(
  Gate gate,
  Directory parent,
  Package app,
  String udid,
  Generator manifest,
  String package,
  List<String> sources,
  List<String> handWritten,
  Directory scratch,
) async {
  final name = p.posix.basename(package);
  final flutter = await flutterRoot(gate.shell, directory: gate.root);
  final framework = flutter == null
      ? null
      : engineIosSimulatorFramework(flutter);
  if (framework == null) {
    gate.say(
      'gate: $_ios: ${_lacking('Flutter\'s iOS engine artifacts are not there to build the Swift 6 '
      'check against: '
      '${flutter == null ? 'flutter --version --machine named no folder '
                'of its own' : '$flutter holds no simulator slice of '
                'Flutter.xcframework: run flutter, which downloads them'}')}',
    );
    return false;
  }
  final stub = Directory(
    p.join(
      app.directory.path,
      _ios,
      'Flutter',
      'ephemeral',
      'Packages',
      '.packages',
      flutterFrameworkPackage,
    ),
  );
  if (!stub.existsSync()) {
    gate.say(
      'gate: $_ios: ${app.name} holds no $flutterFrameworkPackage for the '
      'Swift 6 check to depend on: flutter build ios --config-only writes '
      'it, and the stage runs it first',
    );
    return false;
  }
  final written = await manifest
      .without('--$pigeonSwiftOption')
      .writeInto(root: gate.root, shell: gate.shell, scratch: scratch);
  if (written != null) {
    gate.say('gate: $_ios: the Swift 6 manifest of $name: $written');
    return false;
  }
  final packageAt = p.joinAll([scratch.path, ...p.posix.split(package)]);
  final stillOlder = await _keepsOlderMode(gate, parent, packageAt, scratch);
  if (stillOlder != false) {
    gate.say(
      'gate: $_ios: ${manifest.name} still writes a manifest of $package '
      'that keeps an older language mode with --$pigeonSwiftOption left out, '
      'so nothing would be built in Swift 6 mode',
    );
    return false;
  }
  Link(p.join(p.dirname(packageAt), flutterFrameworkPackage))
      .createSync(stub.resolveSymbolicLinksSync());
  // Every source, by the path its link leads to.
  final treeFileAt = <String, String>{};
  for (final file in sources) {
    final at = p.joinAll([
      packageAt,
      ...p.posix.split(p.posix.relative(file, from: package)),
    ]);
    Directory(p.dirname(at)).createSync(recursive: true);
    final real = File(p.join(gate.root.path, file)).resolveSymbolicLinksSync();
    Link(at).createSync(real);
    treeFileAt[real] = file;
  }
  final bundle = p.join(scratch.path, 'result.xcresult');
  final build = await gate.shell.capture(
    'xcodebuild',
    [
      'build',
      '-scheme', name, // the package's one target, which its folder names.
      '-destination',
      'platform=iOS Simulator,id=$udid',
      '-derivedDataPath',
      p.join(scratch.path, 'derived'),
      '-clonedSourcePackagesDirPath',
      p.join(scratch.path, 'source-packages'),
      '-resultBundlePath',
      bundle,
      '-skipPackagePluginValidation',
      '-hideShellScriptEnvironment',
      '-IDEBuildingContinueBuildingAfterErrors=YES',
      'CODE_SIGNING_ALLOWED=NO',
      'SWIFT_ENABLE_BATCH_MODE=NO',
      'FRAMEWORK_SEARCH_PATHS=$framework',
    ],
    directory: Directory(packageAt),
    environment: _withParents(parent),
  );
  final results = await _resultOf(gate, bundle, 'build-results');
  final log = await _resultOf(gate, bundle, 'log');
  if (results is! Map<String, Object?> || log is! Map<String, Object?>) {
    echoRun(gate, build);
    gate.say(
      'gate: $_ios: the Swift 6 build of $name ended with exit '
      '${build.exitCode} and left no result bundle xcresulttool can read: '
      'the scratch build itself broke short of the compiler',
    );
    return false;
  }
  final compiled = <String, List<String>>{};
  _readCompiles(log, treeFileAt, compiled);
  var holds = true;
  final faulted = <String>{};
  final said = <String>{};
  for (final (key, severity) in const [
    ('errors', 'error'),
    ('warnings', 'warning'),
  ]) {
    final issues = results[key];
    if (issues is! List) continue;
    for (final issue in issues) {
      if (issue case {
        'sourceURL': final String url,
        'message': final String message,
      }) {
        final at = Uri.tryParse(url);
        final file = _treeFile(at, treeFileAt);
        // A diagnostic outside the package is the parent's or the SDK's, and
        // one in a generated file is what the older mode is kept for.
        if (file == null || !handWritten.contains(file)) continue;
        faulted.add(file);
        holds = false;
        final line = int.tryParse(
          Uri.splitQueryString(at?.fragment ?? '')['StartingLineNumber'] ?? '',
        );
        final where = line == null ? file : '$file:${line + 1}';
        if (said.add('$where $severity $message')) {
          gate.say('gate: $_ios: $where: $severity: $message');
        }
      }
    }
  }
  final unreached = [
    for (final file in handWritten)
      if (!faulted.contains(file) &&
          !(compiled[file]?.every((result) => result == 'succeeded') ?? false))
        file,
  ];
  if (faulted.isNotEmpty) {
    gate.say(
      'gate: $_ios: Swift 6 mode, the mode the parent is written in, finds '
      'fault with the hand-written Swift of $name',
    );
  }
  if (unreached.isNotEmpty) {
    holds = false;
    if (unreached.length == handWritten.length) echoRun(gate, build);
    for (final file in unreached) {
      final result = compiled[file];
      gate.say(
        'gate: $_ios: $file: the Swift 6 build of $name, which ended with '
        'exit ${build.exitCode}, '
        '${result == null ? 'never compiled it' : 'records its compile as ${result.join(', ')}'}'
        ': the scratch build itself broke short of the compiler',
      );
    }
  }
  return holds;
}

/// The version of the format `xcresulttool` answers in, which the stage's
/// reading is written for. It is asked for by name, so a release of Xcode that
/// no longer has it refuses ("unknown version") and the stage fails, where its
/// default moving to another shape would be read as a build that compiled
/// nothing.
const _resultSchemaVersion = '0.1.0';

/// What `xcresulttool` reads of [what], `build-results` or `log`, in the
/// result bundle at [bundle], decoded, or null when it reads nothing.
Future<Object?> _resultOf(Gate gate, String bundle, String what) async {
  final answer = await gate.shell.read('xcrun', [
    'xcresulttool',
    'get',
    what,
    '--schema-version',
    _resultSchemaVersion,
    '--path',
    bundle,
    '--compact',
  ], directory: gate.root);
  try {
    return answer == null ? null : jsonDecode(answer);
  } on FormatException {
    return null;
  }
}

/// The file of the tree that [location], a place in a result bundle, leads
/// to through its link, by [treeFileAt], or null when it leads to none. The
/// link is followed because Xcode writes a place in its own spelling of the
/// path, which need not be the one it was handed. The fragment of a location
/// is the place within the file.
String? _treeFile(Uri? location, Map<String, String> treeFileAt) {
  if (location == null || !location.isScheme('file')) return null;
  try {
    return treeFileAt[File(location.removeFragment().toFilePath())
        .resolveSymbolicLinksSync()];
  } on FileSystemException {
    return null;
  }
}

/// Reads, from [section] of a result bundle's build log and every section
/// within it, how each compile of a source ended: a compile is a section the
/// log locates at that source, and [treeFileAt] names the file of the tree it
/// is. Each result goes into [compiled] under that file.
void _readCompiles(
  Map<String, Object?> section,
  Map<String, String> treeFileAt,
  Map<String, List<String>> compiled,
) {
  if (section case {
    'location': {'url': final String url},
    'result': final String result,
    'commandInvocationDetails': _,
  }) {
    final file = _treeFile(Uri.tryParse(url), treeFileAt);
    if (file != null) (compiled[file] ??= []).add(result);
  }
  if (section['subsections'] case final List<Object?> subsections) {
    for (final subsection in subsections) {
      if (subsection is Map<String, Object?>) {
        _readCompiles(subsection, treeFileAt, compiled);
      }
    }
  }
}

/// The `ios` stage: the plugin's Swift is formatted and linted as the
/// parent's is, its package builds against the parent at the pin, its tests
/// pass, and the Swift a person wrote holds in Swift 6 language mode
/// ([_swiftSixHeld]), once the apps have built and their tests have passed.
///
/// The formatting and the lint come first, and the build runs even where
/// they fail or a tool of theirs is lacking, so one run names every fault.
/// In each app of the repository Flutter then writes what git ignores of the
/// Xcode build (`flutter build ios --config-only`: the build settings, and
/// the package that takes each plugin's Swift package in at the deployment
/// target the app sets), and `xcodebuild test` builds the app for the
/// simulator, the plugin's Swift package with it, and runs every test of the
/// `Runner` scheme, Flutter's one name for an app's workspace and scheme. So
/// a Swift file or a test added to the plugin or its example is held with no
/// change here. What Xcode records of the packages it resolved goes again
/// when the app's run ends, unless it stood there before ([_xcodeResolutions]).
///
/// The tests run in the one simulator [simulatorVariable] names, with
/// parallel testing off: with it on, Xcode runs them in clones of that
/// simulator, which it makes for the run, and not in the one named.
///
/// `xcodebuild` is told to keep the variables of the scripts it runs out of
/// what it prints. A scheme Flutter writes runs a script before the build,
/// and Xcode prints every variable such a script is handed: the whole
/// environment of the run, a token in it included, into whatever keeps the
/// gate's output.
///
/// It does not hold what the parent's own lint command reads through the
/// compiler's language server (its never-crash calls, pointer confinement
/// and tool directives): that is code of the parent's build, in no built
/// parent. And it runs the SwiftLint the machine has, since the release the
/// parent pins is named only in the parent's own scripts.
Future<bool> iosStage(Gate gate) async {
  final apps = _apps(gate, _ios);
  if (apps.isEmpty) return true;
  if (_noXcodeHere(gate) case final noXcode?) {
    gate.say('gate: $_ios: $noXcode');
    return false;
  }
  final parent = _builtParent(gate, _ios);
  if (parent == null) return false;
  if (!await _answers(gate, xcodeTool)) return false;
  final hasPlatform = await holdsIosPlatform(gate.shell, directory: gate.root);
  if (!hasPlatform) {
    gate.say(
      'gate: $_ios: ${_lacking('${iosPlatformTool.name} is not installed '
      '(${askedOf(iosPlatformTool)}): ${iosPlatformTool.fix}')}',
    );
  }
  var passed = await _swiftHeld(gate, parent);
  if (!hasPlatform) return false;
  final udid = await _namedSimulator(gate);
  if (udid == null) return false;
  final environment = _withParents(parent);
  var builtAll = true;
  for (final app in apps) {
    final added = [
      for (final file in _xcodeResolutions(app))
        if (!file.existsSync()) file,
    ];
    try {
      if (!await gate.resolve(app) ||
          await gate.shell.run(
                'flutter',
                [
                  'build',
                  'ios',
                  '--config-only',
                  '--simulator',
                  '--debug',
                  '--no-codesign',
                  '--no-pub',
                ],
                directory: app.directory,
                environment: environment,
              ) !=
              0 ||
          await gate.shell.run(
                'xcodebuild',
                [
                  'test',
                  '-workspace',
                  'Runner.xcworkspace',
                  '-scheme',
                  'Runner',
                  '-destination',
                  'platform=iOS Simulator,id=$udid',
                  '-parallel-testing-enabled',
                  'NO',
                  '-hideShellScriptEnvironment',
                  'CODE_SIGNING_ALLOWED=NO',
                ],
                directory: Directory(p.join(app.directory.path, _ios)),
                environment: environment,
              ) !=
              0) {
        gate.say('gate: $_ios: ${app.name} failed');
        passed = false;
        builtAll = false;
      }
    } finally {
      if (!_takenOut(gate, added)) passed = false;
    }
  }
  if (builtAll) {
    // The second build, in the parent's own language mode, of what the apps
    // above build in the older one the manifest names: once for the run, in
    // the first app's configured project, which the loop has just written.
    passed = await _swiftSixHeld(gate, parent, apps.first, udid) && passed;
  }
  return passed;
}

/// The two files Xcode records [app]'s resolved Swift packages in, for its
/// workspace and for the workspace inside its project. It writes them once an
/// app takes a package from a URL, as a released parent is taken, and no
/// option of `xcodebuild` keeps it from writing there, outside what git
/// ignores. The manifest names that package at its exact version already, so
/// they hold nothing a repository needs to keep.
List<File> _xcodeResolutions(Package app) => [
  for (final workspace in [
    'Runner.xcworkspace',
    p.join('Runner.xcodeproj', 'project.xcworkspace'),
  ])
    File(
      p.join(
        app.directory.path,
        _ios,
        workspace,
        'xcshareddata',
        'swiftpm',
        'Package.resolved',
      ),
    ),
];

/// Whether each of [files], those the stage found absent, is absent again: a
/// stage that builds in the tree leaves it holding only what git ignores.
bool _takenOut(Gate gate, List<File> files) {
  var taken = true;
  for (final file in files) {
    try {
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException catch (error) {
      gate.say(
        'gate: $_ios: ${file.path}, which Xcode wrote, could not be taken '
        'out: ${error.message}',
      );
      taken = false;
    }
  }
  return taken;
}
