/// The gate's native stages: every plugin's Kotlin and Swift, built and
/// tested against the parent at the pin, in each app of the repository that
/// builds it.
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

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'gate.dart';
import 'generators.dart';
import 'ios_projects.dart';
import 'packages.dart';
import 'parent.dart';
import 'pin_files.dart';
import 'shell.dart';
import 'swift_tests.dart';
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

/// The Gradle task that compiles an app's instrumented test Kotlin for the
/// debug build and runs none of it: running it needs a device, which the
/// stage runs none on. It costs the app's one Gradle run nothing to be
/// measured by: at this pin, paired runs on a warm daemon whose tree is
/// built — the unit tasks alone, and the same with this task added — differ
/// by less than 0.2 seconds of a four-second run, and a forced recompile of
/// the instrumented Kotlin still falls within that difference.
const _instrumentedCompile = 'compileDebugAndroidTestKotlin';

/// The `android` stage: in each app, the app's Kotlin and that of every
/// plugin it builds compile against the parent at the pin, and their JVM unit
/// tests run and pass. An app that writes instrumented tests has their Kotlin
/// compiled in the one run too, and none of it run: running it needs a
/// device, which no run of the gate asks for.
///
/// In each app of the repository Flutter first writes what git ignores of
/// the Gradle build (`flutter build apk --config-only`: the wrapper, and
/// where the Flutter and Android SDKs are). The app's own wrapper then runs
/// the unit tests of `:app`, Flutter's one name for an app's module, and of
/// each plugin the app itself builds — every plugin Flutter's own resolution
/// of the app names, and no plugin of the repository the app does not take,
/// whose module one app's Gradle build does not hold at all. Flutter names
/// each plugin's module after its package. Compiling them compiles the
/// plugin's Kotlin against the parent's libraries, which the plugin's own
/// build file holds strictly to the pinned version in the built parent's
/// folder. So a Kotlin file added to the plugin, or a test added to either
/// module, is held with no change here. An app whose run ran no test fails
/// by name, as the JUnit results Gradle wrote count the tests that ran
/// ([_kotlinTestsRun]): Gradle passes a test task with no test to run, and one
/// whose every test is skipped, so a test folder emptied, gone or ignored
/// would otherwise pass having held nothing.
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
  // The wrapper Flutter writes for the system the run is on.
  final wrapper = gate.operatingSystem == 'windows' ? 'gradlew.bat' : 'gradlew';
  var passed = true;
  for (final app in apps) {
    final host = Directory(p.join(app.directory.path, _android));
    if (!await gate.resolve(app)) {
      gate.say('gate: $_android: ${app.name} failed');
      passed = false;
      continue;
    }
    final taken = _androidPluginsOf(app);
    if (taken == null) {
      gate.say(
        'gate: $_android: ${app.name} holds no $_flutterPluginsFile that '
        'names the plugins it builds for Android, as Flutter writes the file '
        'when it resolves the app, so which plugins it builds is not known',
      );
      passed = false;
      continue;
    }
    // The app's own module, and the module Flutter names after each plugin.
    final projects = [
      'app',
      for (final package in gate.packages)
        if (package.pluginPlatforms.contains(_android) &&
            taken.contains(package.name))
          package.name,
    ];
    final unitTasks = [for (final project in projects) ':$project:$_unitTests'];
    // An app that writes instrumented tests has their Kotlin compiled in the
    // one run, by the one task that compiles and runs none of it: broken
    // Kotlin there is a fault of this tree, and no device is asked for it.
    final tasks = [
      ...unitTasks,
      if (_hasInstrumentedTests(app)) ':app:$_instrumentedCompile',
    ];
    if (await gate.shell.run(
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
    } else {
      final (:ran, :unreadable) = _kotlinTestsRun(gate, app, projects);
      if (unreadable != null) {
        gate.say(
          'gate: $_android: ${app.name}: $unreadable is no JUnit result whose '
          'testsuite an XML reader takes its tests and skipped counts from, so '
          'whether its tests ran is not known',
        );
        passed = false;
      } else if (ran == 0) {
        gate.say(
          'gate: $_android: ${app.name} ran no JVM unit test: the results '
          'Gradle wrote under ${_kotlinResultsShown(gate, app)} for '
          '${unitTasks.join(', ')} count none that ran, and a run whose tests '
          'total none or were all skipped holds nothing',
        );
        passed = false;
      }
    }
  }
  return passed;
}

/// Whether the app has Kotlin of its own that runs on a device: the folder
/// Flutter's template makes for instrumented test sources, where an app that
/// writes them puts them. Flutter's resolution names nothing of them, so the
/// folder is all there is to go by, and an app without one is built as if the
/// task had never been thought of.
bool _hasInstrumentedTests(Package app) =>
    Directory(p.join(app.directory.path, _android, 'app', 'src', 'androidTest'))
        .existsSync();

/// The folder, under an app's own, where Gradle writes the JUnit results of
/// the unit tests of [project], one of the app's Gradle projects. Flutter's
/// app template puts each project's build folder at `build/<project>` of the
/// app, the app's own module at `build/app`, and Gradle writes a test task's
/// results into `test-results/<task>` of it.
List<String> _kotlinResults(String project) => [
  'build',
  project,
  'test-results',
  _unitTests,
];

/// Where [_kotlinResults] lies for any project of [app], as a failure names
/// it: from the repository's root, the project's place left as a word.
String _kotlinResultsShown(Gate gate, Package app) => p.posix.joinAll([
  ...p.split(p.relative(app.directory.path, from: gate.root.path)),
  ..._kotlinResults('<project>'),
]);

/// How many tests the run of the unit tests of [projects] in [app] ran, as
/// Gradle's JUnit results count them, or the file, from the repository's
/// root, of a result that gives no counts to read. Gradle writes one result,
/// `TEST-<class>.xml`, for each test class it ran, in each project's results
/// folder ([_kotlinResults]): its `testsuite` element says how many tests the
/// class holds (`tests`) and how many of those were skipped (`skipped`), as a
/// test marked to be ignored is, so the tests that ran are the ones counted
/// and not skipped. Gradle takes out the results a test task wrote before
/// when it next has nothing to run, so a folder that holds one was written
/// for the tests the app holds now.
({int ran, String? unreadable}) _kotlinTestsRun(
  Gate gate,
  Package app,
  List<String> projects,
) {
  var ran = 0;
  for (final project in projects) {
    final folder = Directory(
      p.joinAll([app.directory.path, ..._kotlinResults(project)]),
    );
    if (!folder.existsSync()) continue;
    final results = [
      for (final file in folder.listSync().whereType<File>())
        if (p.basename(file.path) case final name
            when name.startsWith('TEST-') && name.endsWith('.xml'))
          file,
    ]..sort((a, b) => a.path.compareTo(b.path));
    for (final file in results) {
      final counts = _junitCounts(file);
      if (counts == null) {
        return (
          ran: ran,
          unreadable: p.posix.joinAll(
            p.split(p.relative(file.path, from: gate.root.path)),
          ),
        );
      }
      ran += counts.tests - counts.skipped;
    }
  }
  return (ran: ran, unreadable: null);
}

/// The counts of the JUnit result [file], as an XML reader takes them from
/// its root `testsuite` element: how many tests it holds and how many were
/// skipped, or null for a file that is no such document, or whose counts are
/// no whole numbers, or more skipped than it holds.
({int tests, int skipped})? _junitCounts(File file) {
  final XmlElement suite;
  try {
    suite = XmlDocument.parse(file.readAsStringSync()).rootElement;
  } on XmlException {
    return null;
  } on FileSystemException {
    return null;
  } on StateError {
    return null;
  }
  if (suite.name.local != 'testsuite') return null;
  final tests = int.tryParse(suite.getAttribute('tests') ?? '');
  final skipped = int.tryParse(suite.getAttribute('skipped') ?? '');
  if (tests == null || skipped == null || skipped < 0 || skipped > tests) {
    return null;
  }
  return (tests: tests, skipped: skipped);
}

/// The file Flutter's resolution writes beside an app, naming every plugin
/// the app builds and the platforms each is built for. Flutter owns its shape.
const _flutterPluginsFile = '.flutter-plugins-dependencies';

/// The names of the plugins the app [app] builds an Android side for, as its
/// own resolution says, or null when the file of that resolution is not there
/// to read, not JSON, or not in the shape Flutter writes: Flutter writes it
/// into the app on every resolution, which the stage has just run, and names
/// every platform in it, with an empty list for one no plugin is built for,
/// so a file that names no Android list says nothing of what the app builds.
Set<String>? _androidPluginsOf(Package app) {
  final file = File(p.join(app.directory.path, _flutterPluginsFile));
  final Object? read;
  try {
    read = jsonDecode(file.readAsStringSync());
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
  if (read is! Map) return null;
  // Flutter writes `plugins` as the platforms it resolved, each naming the
  // plugins that platform's side builds, so the android list is the app's.
  final byPlatform = read['plugins'];
  if (byPlatform is! Map) return null;
  final android = byPlatform[_android];
  if (android is! List) return null;
  return {
    for (final plugin in android)
      if (plugin is Map && plugin['name'] is String) plugin['name'] as String,
  };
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
/// runs as simctl names it, its state, and when it was last booted.
typedef _Simulator = ({
  String udid,
  String name,
  String release,
  Object? state,
  Object? lastBooted,
});

/// The state, in simctl's word, of a simulator that has been booted.
const _booted = 'Booted';

/// The iOS simulators the machine has and can boot, in the order simctl
/// lists them.
///
/// `xcrun simctl list --json` answers every runtime and every device of the
/// machine, through the one listing the doctor reads too. A runtime says
/// which platform it is and whether it can be used, so a watch's or a
/// television's simulator, which `xcodebuild` cannot run an iOS test in, is
/// none of these, and neither is a device whose runtime is gone. A simctl
/// that answers nothing the gate can read answers none.
Future<List<_Simulator>> _simulators(Gate gate) async =>
    _simulatorsIn(await simctlListing(gate.shell, directory: gate.root));

/// The iOS simulators [listed], a decoded listing of simctl's, holds: those
/// [_simulators] answers, however the listing was asked.
List<_Simulator> _simulatorsIn(Object? listed) {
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
                  state: device['state'],
                  lastBooted: device['lastBootedAt'],
                ),
  ];
}

/// One line of a refusal's list: a simulator by its name, the iOS release it
/// runs and whether it is running, then the words that name it in
/// [simulatorVariable], last on the line so they are copied as they stand.
String _listed(_Simulator simulator) =>
    '  ${simulator.name} (${simulator.release}'
    '${simulator.state == _booted ? ', booted' : ''}): '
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
      removeScratch(scratch);
    }
  }
  return passed;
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
  final dumped = await dumpedManifest(
    gate,
    folder,
    scratch,
    _withParents(parent),
  );
  if (dumped != null && dumped.containsKey(_languageModesKey)) {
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
  final results = await _resultOf(gate, bundle, const ['build-results']);
  final log = await _resultOf(gate, bundle, const ['log']);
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

/// What `xcresulttool` reads of [what], `build-results`, `log` or
/// `test-results summary`, in the result bundle at [bundle], decoded, or null
/// when it reads nothing.
Future<Object?> _resultOf(Gate gate, String bundle, List<String> what) async {
  final answer = await gate.shell.read('xcrun', [
    'xcresulttool',
    'get',
    ...what,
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

/// [log], a log of a result bundle as `xcresulttool` reads it, decoded, and
/// every section within it; none where it is no such reading.
Iterable<Map<String, Object?>> _sections(Object? log) sync* {
  if (log is! Map<String, Object?>) return;
  yield log;
  if (log['subsections'] case final List<Object?> subsections) {
    for (final subsection in subsections) {
      yield* _sections(subsection);
    }
  }
}

/// Reads, from [log], a result bundle's build log, how each compile of a
/// source ended: a compile is a section the log locates at that source, and
/// [treeFileAt] names the file of the tree it is. Each result goes into
/// [compiled] under that file.
void _readCompiles(
  Map<String, Object?> log,
  Map<String, String> treeFileAt,
  Map<String, List<String>> compiled,
) {
  for (final section in _sections(log)) {
    if (section case {
      'location': {'url': final String url},
      'result': final String result,
      'commandInvocationDetails': _,
    }) {
      final file = _treeFile(Uri.tryParse(url), treeFileAt);
      if (file != null) (compiled[file] ??= []).add(result);
    }
  }
}

/// The `ios` stage: every plugin's Swift is formatted and linted as the
/// parent's is, its package builds against the parent at the pin, each app's
/// tests run and pass, and the Swift a person wrote holds in Swift 6 language
/// mode ([_swiftSixHeld]), once the apps have built and their tests have
/// passed.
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
/// when the app's run ends, unless it stood there before ([xcodeResolutions]).
/// The run keeps its result bundle in the app's ignored build folder
/// ([_testResultBundle]), and an app that ran no test, as the summary
/// `xcresulttool` reads of that bundle counts them, fails by name:
/// `xcodebuild test` passes a test target that holds no test, and a suite
/// whose every test is skipped, so a suite emptied or disabled would
/// otherwise pass having held nothing.
///
/// Before the build the stage holds each app's Xcode project to what Xcode
/// takes without a word ([projectsHeld]): an id that stands twice, a test file
/// no test target builds, a sibling package a plugin's example does not
/// reference. And once the app's tests have passed it holds the run to every
/// suite its test targets build ([suitesRan]).
///
/// The simulator is booted once before the first app's tests and shut down
/// after the last, where the stage booted it ([_TestSimulator]). A run that
/// failed because the simulator was too busy to launch the app, and for
/// nothing else, is made once more ([_testsRun]). No other is. A stopped run —
/// the terminal's Ctrl-C, a supervisor's ask, a closed terminal — ends the
/// run once the tool that is running has, and gives the simulator back; where
/// that tool is not seen gone, the simulator is left as it stands and held
/// until the program ends.
///
/// The stage holds the simulator to its own run, from before it is booted to
/// after what it booted is shut down, with a lock the folder of built parents
/// names for the simulator's UDID ([_holdSimulator]): a second run naming the
/// same simulator waits for it by name and, past [lockWait], fails it by name
/// having installed and run nothing. A run that dies outright loses the lock
/// with its process, so the next run finds the simulator free.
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
Future<bool> iosStage(
  Gate gate, {
  Duration lockWait = _simulatorLockWait,
  Future<void> Function(Duration again) lockTryAgain = _waitToTryAgain,
}) async {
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
  final environment = _withParents(parent);
  var passed = await _swiftHeld(gate, parent);
  passed = await projectsHeld(gate, environment, apps) && passed;
  if (!hasPlatform) return false;
  final udid = await _namedSimulator(gate);
  if (udid == null) return false;
  final pinned = Parent.read(gate.root).shortCommit;
  var builtAll = true;
  final simulator = _TestSimulator(gate, udid);
  // A stop is heard from before the hold is tried: a run that has to wait
  // for a simulator another run has is stoppable while it waits, as one
  // that holds it is. Nothing of the simulator is asked before it is held.
  simulator.listen();
  try {
    final held = await _holdSimulator(
      gate,
      parent.parent,
      udid,
      atMost: lockWait,
      stoppingWhen: () => simulator.interrupted,
      tryAgain: lockTryAgain,
    );
    if (held == null) return false;
    try {
      try {
        await simulator.start();
        for (final app in apps) {
          if (simulator.interrupted) break;
          final added = [
            for (final file in xcodeResolutions(app))
              if (!file.existsSync()) file,
          ];
          final bundle = _testResultBundle(app);
          try {
            if (!await gate.resolve(app) ||
                simulator.interrupted ||
                !_bundleCleared(gate, bundle) ||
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
                simulator.interrupted ||
                !await _testsRun(
                  gate,
                  app,
                  simulator,
                  pinned,
                  bundle,
                  environment,
                )) {
              if (!simulator.interrupted) {
                gate.say('gate: $_ios: ${app.name} failed');
              }
              passed = false;
              builtAll = false;
            } else if (simulator.interrupted ||
                !await _ranSwiftTests(gate, app, bundle) ||
                !await suitesRan(
                  gate,
                  app,
                  () => _resultOf(gate, bundle.path, const [
                    'test-results',
                    'tests',
                  ]),
                )) {
              passed = false;
            }
          } finally {
            if (!_takenOut(gate, added)) passed = false;
          }
        }
      } finally {
        // The simulator is shut down only once the tool the stop ended is
        // seen gone: one that may still be at work in it is not shut down
        // under, and the simulator is left as it stands.
        if (await _stoppedToolAtWork(gate) == null) await simulator.putBack();
      }
      if (simulator.interrupted) return false;
      if (builtAll) {
        // The second build, in the parent's own language mode, of what the
        // apps above build in the older one the manifest names: once for the
        // run, in the first app's configured project, which the loop has
        // just written.
        passed = await _swiftSixHeld(gate, parent, apps.first, udid) && passed;
      }
      return passed;
    } finally {
      // The lock goes only when nothing the stage started may still be at
      // work in the simulator: the tool the stop ended, where it is not seen
      // gone, and the shutdown the stage gave back, where it did not end
      // however it was asked, alike — the next run that took it would share
      // the simulator with either. The hold is kept, handle and all — closing
      // the handle gives the lock back, and the program ending is the only
      // end these answers leave unconfirmed — and the stage says so.
      final atWork = switch ((
        await _stoppedToolAtWork(gate),
        simulator.shutdownAtWork,
      )) {
        (null, null) => null,
        (final tool?, null) =>
          '$tool: the simulator $udid is left as it stands, and stays held '
              'until this program ends, as a hold does with a process killed '
              'outright',
        (null, final shutdown?) =>
          '$shutdown: the simulator $udid stays held until this program '
              'ends, as a hold does with a process killed outright',
        (final tool?, final shutdown?) =>
          '$tool, and $shutdown: the simulator $udid stays held until this '
              'program ends, as a hold does with a process killed outright',
      };
      if (atWork case final why?) {
        gate.say('gate: $_ios: $why');
        held.holdToExit();
      } else {
        await held.giveBack();
      }
    }
  } finally {
    // The end of the listening, whichever way the stage ends: an unheld
    // return gave nothing of the simulator back, but owes the listening its
    // end all the same.
    await simulator.hush();
  }
}

/// What may still be at work in the simulator once the run's stop has come:
/// the tool the stop ended, where it is not seen gone, said as why. Null where
/// it is gone, or no stop came.
Future<String?> _stoppedToolAtWork(Gate gate) async =>
    switch (await gate.stop.ended ?? const ToolGone()) {
      ToolGone() => null,
      ToolNotEnded(:final process) =>
        'process $process of the stopped tool did not end, so it may still be '
            'at work in the simulator',
      ToolStartUnanswered() =>
        'the start of the stopped tool did not answer, so what it started may '
            'be at work in the simulator unseen',
    };

/// The error a simulator answers when it refuses to launch an app because it
/// is busy, as it is while it boots: FrontBoard's domain for an app that was
/// not opened, and its code for `Busy`. The error is the innermost of those
/// Xcode reports. The one it is wrapped in, of `FBSOpenApplicationServiceErrorDomain`,
/// has the code of any request that was denied, whatever the reason.
const _busyDomain = 'FBSOpenApplicationErrorDomain';
const _busyCode = 6;

/// How long the stage waits for one command of `simctl`: for the simulator to
/// boot, above all. It is about three times what the longest boot takes on a
/// machine that runs several gates at once, and a simulator that needs longer
/// is not busy for a moment.
const _simctlWait = Duration(minutes: 1);

/// The longest a run waits for the simulator to be given back by the run of
/// the gate that holds it. The wait has to outlast a whole run of the stage
/// elsewhere: every app built and tested from nothing on a machine that also
/// builds the other one, which at this pin is about an hour. Reaching the
/// bound would mean a lock left behind by something that outlived its gate,
/// which the lock cannot be: the operating system gives it back with the
/// process that held it, whatever ended that.
const _simulatorLockWait = Duration(hours: 2);

/// How often a waiting run tries the lock again: one system call, asked a
/// second apart, while the wait it shortens is measured in minutes.
const _lockTryAgain = Duration(seconds: 1);

/// How the wait for a held simulator waits before it tries the lock again,
/// where nothing else is handed in to wait on: [again] on the clock.
Future<void> _waitToTryAgain(Duration again) => Future<void>.delayed(again);

/// The holding of the simulator [udid] for this one run of the gate, beside
/// the built parents in [parents], or null after it said what stands in the
/// way. The hold is an exclusive lock on a file the operating system names
/// for the simulator, so a run that dies outright leaves it free, and it is
/// what keeps two runs out of one simulator between the first install and the
/// last read of a bundle. A run that finds the lock held says the simulator
/// it waits for by name, and repeats itself each minute it goes on waiting;
/// a run that has waited [atMost] fails the simulator by name, having
/// installed and run nothing. Where [stoppingWhen] answers true — a stop has
/// come, and the stage is stopping — the wait gives up too, and says nothing
/// of its own: whatever hears the stop has said what stopping means, and
/// the run ends as a failure having installed and run nothing. A lock won
/// after a wait is looked at once more before it is handed over: a stop that
/// came, or the bound that came due, while the run slept gives the hold
/// straight back, and nothing of the simulator is asked or started. The wait
/// waits on [tryAgain] before it tries again: the clock, where nothing else
/// is handed in, or the wait of whoever handed one in, which lets the try go
/// when it means to and so decides what the retry meets.
Future<_SimulatorHeld?> _holdSimulator(
  Gate gate,
  Directory parents,
  String udid, {
  required Duration atMost,
  required bool Function() stoppingWhen,
  required Future<void> Function(Duration again) tryAgain,
}) async {
  final file = File(p.join(parents.path, 'simulator-$udid.lock'));
  final RandomAccessFile lock;
  try {
    lock = await file.open(mode: FileMode.append);
  } on FileSystemException {
    gate.say(
      'gate: $_ios: the simulator $udid cannot be held for this run: '
      '${file.path} cannot be opened, so no run can tell which run has it',
    );
    return null;
  }
  final waiting = Stopwatch()..start();
  var told = false;
  var since = Duration.zero;
  void toldLate() => gate.say(
    'gate: $_ios: the simulator $udid, named in $simulatorVariable, '
    'was still held by another run of the gate after '
    '${_waitedWords(atMost)}: nothing was installed and nothing was run',
  );
  while (true) {
    try {
      await lock.lock(FileLock.exclusive);
      // What the wait watches is asked again of every lock this wait wins:
      // a stop that came, or the bound that came due, while the run slept is
      // not undone by the lock giving itself to it afterwards. Such a hold
      // is given back at once, before the simulator is asked for anything.
      if (stoppingWhen()) {
        await _SimulatorHeld(lock).giveBack();
        return null;
      }
      if (told && waiting.elapsed >= atMost) {
        await _SimulatorHeld(lock).giveBack();
        toldLate();
        return null;
      }
      return _SimulatorHeld(lock);
    } on FileSystemException {
      // Held by another run of the gate: what follows is for whoever waits.
    }
    if (stoppingWhen()) {
      await lock.close();
      return null;
    }
    if (!told) {
      told = true;
      gate.say(
        'gate: $_ios: the simulator $udid is held by another run of the '
        'gate, so this one waits for it to be given back',
      );
      since = Duration.zero;
    }
    if (waiting.elapsed >= atMost) {
      await lock.close();
      toldLate();
      return null;
    }
    final left = atMost - waiting.elapsed;
    final again = left < _lockTryAgain ? left : _lockTryAgain;
    await tryAgain(again);
    since += again;
    if (since >= const Duration(minutes: 1)) {
      since = Duration.zero;
      gate.say(
        'gate: $_ios: still waiting for the simulator $udid, held by '
        'another run of the gate, after ${_waitedWords(waiting.elapsed)}',
      );
    }
  }
}

/// [held] as words a line can put after "after": the bound it measures is a
/// round one, and a wait past it counts no milliseconds to anyone.
String _waitedWords(Duration held) {
  if (held.inMilliseconds % 1000 != 0) {
    return '${held.inMilliseconds} milliseconds';
  }
  if (held.inSeconds % 60 != 0) return '${held.inSeconds} seconds';
  if (held.inMinutes % 60 != 0) return '${held.inMinutes} minutes';
  return '${held.inHours} hours';
}

/// The holding of a simulator by one run of the gate, as [_holdSimulator]
/// took it. Giving it back frees the file's lock, which is the giving back
/// whoever or whatever ends the run has of it.
final class _SimulatorHeld {
  _SimulatorHeld(this._lock);

  final RandomAccessFile _lock;

  /// Keeps the hold past its stage, for the life of the program: a stopped
  /// tool whose end is not known may still be at work in the simulator, and
  /// this lock is what keeps the next run out of it meanwhile. The handle
  /// stands referenced here because its close gives the lock back, and a
  /// handle nothing references can be closed by anything at any time.
  void holdToExit() => _holdsKept.add(this);

  Future<void> giveBack() async {
    try {
      await _lock.unlock();
    } on FileSystemException {
      // Nothing stands held to give back; closing is the giving back.
    }
    await _lock.close();
  }
}

/// The holds their stage kept until the program ends, so nothing gives them
/// back before it: each was named, with why, by the stage that kept it.
final _holdsKept = <_SimulatorHeld>[];

/// Runs `xcrun simctl` with [arguments], for [_simctlWait] at most: as the
/// stage's work, which a stop ends, or, [givingBack], as what the stage gives
/// back, which a stop neither refuses nor ends ([Shell.giveBack]). Answers
/// why it did not do what it was asked, or null where it did, its exit code,
/// which is null where it had not ended by then and negative where a signal
/// ended it — a stop ends the stage's work, and a second Ctrl-C at a terminal
/// reaches the tool itself; in neither case has it said what became of what
/// it asked — and, where it ran out its minute, what became of the tool
/// beside it.
Future<({int? code, String? fault, ToolEnding? left})> _simctl(
  Gate gate,
  List<String> arguments, {
  bool givingBack = false,
}) async {
  final command = 'xcrun simctl ${arguments.join(' ')}';
  final simctl = ['simctl', ...arguments];
  try {
    final int code;
    if (givingBack) {
      final given = await gate.shell.giveBack(
        'xcrun',
        simctl,
        directory: gate.root,
        timeout: _simctlWait,
      );
      echoRun(gate, given);
      code = given.exitCode;
    } else {
      code = await gate.shell.run(
        'xcrun',
        simctl,
        directory: gate.root,
        timeout: _simctlWait,
      );
    }
    return (
      code: code,
      fault: code == 0 ? null : '$command ended with exit $code',
      left: null,
    );
  } on ToolTimedOut catch (error) {
    return (
      code: null,
      fault:
          '$command did not end within ${error.duration?.inSeconds} seconds'
          '${error.atWork}',
      left: error.left,
    );
  }
}

/// The simulator the stage's tests run in, booted by the stage once before the
/// first app's tests and shut down after the last, where it was the stage that
/// booted it. `xcodebuild test` boots a simulator that is shut down, launches
/// the app while it still boots, which is when it refuses, and shuts it down
/// as it ends; one that is up it uses and leaves up. A run that is refused
/// nevertheless, as the machine's load can make it, finds the simulator booted
/// again by the stage before its tests run again.
///
/// The stage reads the run's stop ([Gate.stop]) here: once it has come, the
/// stage starts nothing more and gives the simulator back, and a run that is
/// still waiting to hold the simulator gives up the wait. From [listen] to
/// [putBack] or [hush], the stage says so when it comes.
final class _TestSimulator {
  _TestSimulator(this._gate, this.udid);

  final Gate _gate;

  /// What names the simulator to Xcode.
  final String udid;

  /// Whether a stop has come. The stage then starts nothing more than it takes
  /// to give the simulator back, and a wait to hold it ends. The tool that is
  /// running is not ended from here: the run the stop came to ends it.
  bool get interrupted => _gate.stop.stopped;
  StreamSubscription<void>? _watch;

  /// Whether the simulator is up because the stage booted it, and when that
  /// boot was, as simctl tells it, which tells it from a later boot.
  var _bootedHere = false;
  Object? _bootedAt;

  /// Why the simulator would not boot, once it has been asked to and would
  /// not: the stage waits for that once, however many apps it has.
  String? _fault;

  /// The fault of a boot that may have been the stage's, simctl telling
  /// neither way: it did not answer for itself, and the simulator went
  /// unlisted before it or after. Such a simulator is not shut down, which
  /// may be another's, and the stage says it may still be running.
  String? _bootUnknown;

  /// Why the shutdown the stage gave back may still be at work in the
  /// simulator: the shutdown started but did not end, however it was asked
  /// after its minute. Null where the shutdown ended, or none was asked.
  /// Like a stopped tool not seen gone, a shutdown not seen ended keeps the
  /// stage's hold: the next run that took it would share the simulator with
  /// a shutdown that may yet come true.
  String? shutdownAtWork;

  /// Starts listening for the run's stop, from before the simulator is tried
  /// as a hold to after it is given back, to say what the stage makes of it
  /// when it comes.
  void listen() {
    _watch = _gate.stop.came.asStream().listen(
      (_) => _gate.say(
        'gate: $_ios: interrupted: stopping as soon as the tool that is '
        'running has ended, and shutting down the simulator if the stage '
        'booted it',
      ),
    );
  }

  /// Ends the listening for the run's stop. It is idempotent: [putBack] ends
  /// it as it gives the simulator back, and the stage ends it once more on its
  /// way out however the run ended, including one that never held the
  /// simulator.
  Future<void> hush() async {
    final watch = _watch;
    _watch = null;
    await watch?.cancel();
  }

  /// Boots the simulator before the first app's tests, so that no launch of an
  /// app meets it while it boots, which is when it refuses. `xcodebuild`
  /// leaves a simulator it did not boot as it found it. Where the simulator
  /// will not boot the run goes on as it would have without, and says so:
  /// `xcodebuild` boots it itself.
  Future<void> start() async {
    final fault = await boot();
    if (fault == null || interrupted) return;
    _gate.say(
      'gate: $_ios: $fault: the tests run without it, and Xcode boots the '
      'simulator itself',
    );
  }

  /// Boots the simulator, where it is shut down, and waits until it has
  /// finished. Answers why it has not, or null once it has, which it says at
  /// once of one that is running. Where it would not boot once, it is not
  /// asked again.
  Future<String?> boot() async => _fault ??= await _boot();

  Future<String?> _boot() async {
    final before = await _now(givingBack: false);
    // The listing is an ask with an await of its own, after the hold and
    // before the boot: a stop that came while it was asked is read here,
    // so that a stopping run starts nothing of the simulator it now holds.
    if (interrupted) return 'the run was interrupted';
    if (before?.state != _booted) {
      final (:code, :fault, left: _) = await _simctl(_gate, ['boot', udid]);
      final now = await _now(givingBack: true);
      // simctl answers 0 to the one call that booted the simulator, and
      // refuses a call that finds it booted or booting. One that ended before
      // it answered may have asked already, and then the simulator boots
      // without it: what tells is that it has been booted since, which a
      // listing missing on either side leaves untold.
      final unanswered = code == null || code < 0;
      _bootedHere =
          fault == null ||
          unanswered &&
              before != null &&
              now != null &&
              now.lastBooted != before.lastBooted;
      _bootedAt = now?.lastBooted;
      _bootUnknown = unanswered && (before == null || now == null)
          ? fault
          : null;
    }
    if (interrupted) return 'the run was interrupted';
    return (await _simctl(_gate, ['bootstatus', udid])).fault;
  }

  /// The simulator as simctl lists it, or null where it does not. Ctrl-C at a
  /// terminal ends a listing that is being made, so one that holds nothing is
  /// asked for again. The listing before the boot is the stage's work, which
  /// the run's stop ends and, once it has come, refuses, so a stopped stage
  /// asks it no more. [givingBack], it tells whether a boot was the stage's and
  /// whether it still stands, which a stopped run must know to shut the
  /// simulator down, so it is asked as what the stage gives back is.
  Future<_Simulator?> _now({required bool givingBack}) async {
    for (var asked = 0; asked < 2; asked++) {
      final listing = givingBack ? await _listing() : await _simulators(_gate);
      for (final each in listing) {
        if (each.udid == udid) return each;
      }
    }
    return null;
  }

  /// The iOS simulators simctl lists, asked as what the stage gives back, or
  /// none where it answered nothing within [_simctlWait] or could not start.
  Future<List<_Simulator>> _listing() async {
    try {
      final listed = await _gate.shell.giveBack(
        'xcrun',
        simctlListArguments,
        directory: _gate.root,
        timeout: _simctlWait,
      );
      return listed.exitCode == 0
          ? _simulatorsIn(simctlListingOf(listed.stdout))
          : const [];
    } on ToolTimedOut {
      return const [];
    } on ProcessException {
      return const [];
    }
  }

  /// Whether the boot that was the stage's still stands, as far as simctl
  /// tells: the simulator has not been shut down since, nor booted by someone
  /// else after that, whose it is now. simctl gives the time to the second,
  /// so a later boot in the second of the stage's own is taken for it: simctl
  /// has no other word for whose a boot is.
  Future<bool> _stands() async {
    if (!_bootedHere) return false;
    final now = await _now(givingBack: true);
    return now == null ||
        const {_booted, 'Booting'}.contains(now.state) &&
            (_bootedAt == null || now.lastBooted == _bootedAt);
  }

  /// Shuts the simulator down where it was the stage that booted it, and says
  /// so where that failed, or where simctl does not tell whether it was: a
  /// simulator is left as it was found, as `xcodebuild` leaves it, and one
  /// that was running is left running. The shutdown is given back, so a stop
  /// does not end it; a second Ctrl-C at a terminal reaches it, perhaps before
  /// it has asked, so it is made once more where the simulator is still up.
  /// A shutdown that did not end, however it was asked after its minute, is
  /// left noted beside [shutdownAtWork], so the hold is kept for it as it is
  /// for a stopped tool not seen gone. From here on the listening for stops
  /// is ended.
  Future<void> putBack() async {
    try {
      if (_bootUnknown case final fault?) {
        return _gate.say(
          'gate: $_ios: $fault, and simctl did not list the simulator on both '
          'sides of it: the stage may have booted that simulator, which may '
          'still be running',
        );
      }
      for (var last = false; await _stands(); last = true) {
        final (:code, :fault, :left) = await _simctl(_gate, [
          'shutdown',
          udid,
        ], givingBack: true);
        if (fault == null) return;
        if (!last && code != null && code < 0) continue;
        if (left case ToolNotEnded(:final process)) {
          shutdownAtWork =
              'process $process of the shutdown did not end, so it may '
              'still be at work';
        }
        return _gate.say(
          'gate: $_ios: $fault: the stage booted that simulator, which may '
          'still be running',
        );
      }
    } finally {
      await hush();
    }
  }
}

/// Runs `xcodebuild test` of [app] once, in the simulator [udid], writing its
/// result bundle to [bundle]. Answers its exit code.
Future<int> _xcodebuildTest(
  Gate gate,
  Package app,
  String udid,
  String pinned,
  Directory bundle,
  Map<String, String> environment,
) => gate.shell.run(
  'xcodebuild',
  [
    'test',
    '-workspace',
    'Runner.xcworkspace',
    '-scheme',
    'Runner',
    '-destination',
    'platform=iOS Simulator,id=$udid',
    '-derivedDataPath',
    _derivedData(app, pinned).path,
    '-parallel-testing-enabled',
    'NO',
    '-resultBundlePath',
    bundle.path,
    '-hideShellScriptEnvironment',
    'CODE_SIGNING_ALLOWED=NO',
  ],
  directory: Directory(p.join(app.directory.path, _ios)),
  environment: environment,
);

/// Whether the tests of [app] ran and passed in [simulator]: the first time,
/// or, where the one thing wrong the first time was that the simulator was too
/// busy to launch the app ([_refusedBusy]), the second time, once it has
/// booted. Says that the tests run again, and how that ended. Every other
/// failure, and a second refusal, is one.
Future<bool> _testsRun(
  Gate gate,
  Package app,
  _TestSimulator simulator,
  String pinned,
  Directory bundle,
  Map<String, String> environment,
) async {
  Future<bool> passed() async =>
      await _xcodebuildTest(
        gate,
        app,
        simulator.udid,
        pinned,
        bundle,
        environment,
      ) ==
      0;

  if (await passed()) return true;
  if (simulator.interrupted || !await _refusedBusy(gate, bundle)) return false;
  gate.say(
    'gate: $_ios: ${app.name}: the simulator refused to launch the app '
    'before any test ran ($_busyDomain, code $_busyCode: Busy): its tests run '
    'again, once, when the simulator has booted',
  );
  final fault = await simulator.boot();
  if (simulator.interrupted) return false;
  if (fault != null) {
    gate.say(
      'gate: $_ios: ${app.name}: $fault, so the tests are not run again',
    );
    return false;
  }
  if (!_bundleCleared(gate, bundle)) return false;
  if (await passed()) {
    gate.say(
      'gate: $_ios: ${app.name}: its tests passed on the second run, the '
      'simulator having refused to launch the app on the first',
    );
    return true;
  }
  if (await _refusedBusy(gate, bundle)) {
    gate.say(
      'gate: $_ios: ${app.name}: the simulator refused to launch the app '
      'again on the second run, which is the last',
    );
  }
  return false;
}

/// Whether the run whose result bundle is [bundle] failed for one cause alone:
/// the simulator answered [_busyDomain] with [_busyCode] when it was asked to
/// launch the app, so no test ran.
///
/// Both halves are read through `xcresulttool`, and neither is a sentence. The
/// run lists one case and no other, Xcode's own, which is no test of the
/// project: Xcode lists a failure outside any test as a case, and gives it no
/// identifier URL, which every test the project declares has, one that was
/// skipped or crashed included. A second case is a test, or a second failure.
/// And what failed, as the action log tells it, is a section whose error
/// report holds the domain and the code, each on the line of its own that
/// Xcode gives it. The words round them, which a later toolchain may change,
/// are not read, and neither is what the app printed, which the log keeps
/// elsewhere. Where either answer cannot be read, the run was not refused.
Future<bool> _refusedBusy(Gate gate, Directory bundle) async {
  final cases = testCases(
    await _resultOf(gate, bundle.path, const ['test-results', 'tests']),
  );
  if (cases == null ||
      cases.length != 1 ||
      cases.single.containsKey('nodeIdentifierURL')) {
    return false;
  }
  final log = await _resultOf(gate, bundle.path, const [
    'log',
    '--type',
    'action',
  ]);
  return _sections(log).any(
    (section) => switch (section) {
      {
        'result': 'failed',
        'commandInvocationDetails': {'commandDetails': final String report},
      } =>
        _busyError.hasMatch(report),
      _ => false,
    },
  );
}

/// The busy simulator's error, as Xcode reports an error.
final _busyError = RegExp(
  '^Domain: $_busyDomain\\nCode: $_busyCode\$',
  multiLine: true,
);

/// Where `xcodebuild test` builds [app] for the parent of the commit
/// [shortCommit], the first twelve characters of the pin: one folder of the
/// app's ignored build folder for each pin, so a build of one parent never
/// reads what another parent's build left. Xcode's default derived data is
/// one folder for the app wherever it is built, holding the Clang modules made
/// from the headers of the parent a build had, which a build against another
/// parent finds changed and refuses; a folder for each pin has nothing from
/// another, and the stage removes nothing to get there. So the folders add
/// up, one for each pin the checkout has built, until someone removes the
/// app's build folder. The result bundle and Flutter's own build output are
/// in the same build folder.
Directory _derivedData(Package app, String shortCommit) => Directory(
  p.join(
    app.directory.absolute.path,
    'build',
    _ios,
    'derived-data',
    shortCommit,
  ),
);

/// Where `xcodebuild test` keeps the result bundle of [app]'s run: in the
/// app's ignored build folder, beside what Flutter builds for iOS.
Directory _testResultBundle(Package app) => Directory(
  p.join(app.directory.path, 'build', _ios, 'craft-gate-tests.xcresult'),
);

/// Whether [bundle] is gone, so that `xcodebuild test`, which refuses to
/// write a result bundle where one stands, writes this run's there; having
/// said why not where it cannot be taken out.
bool _bundleCleared(Gate gate, Directory bundle) {
  try {
    if (bundle.existsSync()) bundle.deleteSync(recursive: true);
    return true;
  } on FileSystemException catch (error) {
    gate.say(
      'gate: $_ios: ${bundle.path}, the result bundle of the run before, '
      'could not be taken out: ${error.message}',
    );
    return false;
  }
}

/// Whether the run of [app]'s tests, whose result bundle is [bundle], ran a
/// test at all, as the summary `xcresulttool` reads of the bundle counts the
/// tests, Swift Testing's and XCTest's alike: the tests it lists less those it
/// skipped, which a disabled suite lists and runs none of. Says why not where
/// none ran, or where the summary cannot be read, which tells nothing.
Future<bool> _ranSwiftTests(Gate gate, Package app, Directory bundle) async {
  final summary = await _resultOf(gate, bundle.path, const [
    'test-results',
    'summary',
  ]);
  final total = summary is Map<String, Object?>
      ? summary['totalTestCount']
      : null;
  final skipped = summary is Map<String, Object?>
      ? summary['skippedTests']
      : null;
  if (total is! int || skipped is! int) {
    gate.say(
      'gate: $_ios: ${app.name}: its test run left no summary xcresulttool '
      'can read, so whether it ran any test is not known',
    );
    return false;
  }
  if (total - skipped <= 0) {
    gate.say(
      'gate: $_ios: ${app.name} ran no Swift test: the summary of its test '
      'run counts none that ran, and a run whose tests total none or were all '
      'skipped holds nothing',
    );
    return false;
  }
  return true;
}

/// The two files Xcode records [app]'s resolved Swift packages in, for its
/// workspace and for the workspace inside its project. It writes them once an
/// app takes a package from a URL, as a released parent is taken, and no
/// option of `xcodebuild` keeps it from writing there, outside what git
/// ignores. The manifest names that package at its exact version already, so
/// they hold nothing a repository needs to keep.
List<File> xcodeResolutions(Package app) => [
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
