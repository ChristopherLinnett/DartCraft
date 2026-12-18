import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'language_server.dart';
import 'recording_shell.dart';
import 'stop_streams.dart';
import 'test_tree.dart';
import 'xcode_fixture.dart';

/// A JUnit result as Gradle writes one for a test class: its `testsuite`
/// counts [tests], of which [skipped] were skipped, each with its `testcase`.
String junitResult({required int tests, required int skipped}) =>
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<testsuite name="ExampleTest" tests="$tests" skipped="$skipped" '
    'failures="0" errors="0" time="0.01">\n'
    '  <properties/>\n'
    '${[for (var i = 0; i < tests; i++) '  <testcase name="case $i" classname="ExampleTest"${i < skipped ? '>\n    <skipped/>\n  </testcase>' : '/>'}\n'].join()}'
    '</testsuite>\n';

/// The commands of `simctl` that boot the simulator, wait for it, and shut it
/// down.
final _bootsOrShutsDown = RegExp(r'^xcrun simctl (boot|bootstatus|shutdown) ');

/// The listing of `simctl`, as the stage asks it of the shell.
final _listing = 'xcrun ${simctlListArguments.join(' ')}';

/// What the run that cannot reach the parent says of a native stage in place
/// of running it.
const _withoutParent =
    'skipped: it builds against the built parent, and CRAFT_GATE_NO_PARENT '
    'says this run cannot reach the built parent, as the hosted run cannot '
    'until the parent is released';

/// What a stage says first of a tool the machine can have and lacks, before
/// what is lacking and the fix.
const _canHave =
    'a tool this machine can have and lacks, which fails the stage and never '
    'skips it';

const _android =
    "gate: android: each app's Kotlin and its plugins' compile against the "
    'parent at the pin, and their JVM unit tests run and pass';

const _ios =
    "gate: ios: every plugin's Swift is formatted and linted as the parent's "
    "and builds against the parent at the pin, each app's project reaches its "
    "plugin's sibling packages and builds every test file written, each app's "
    'tests run and pass with every suite reported, and what a person wrote '
    'holds in Swift 6 mode';

/// What the `android` stage says of the fixture's one app when its results
/// count no test that ran.
const _ranNoKotlinTest =
    'gate: android: craft_plugin_example ran no JVM unit test: the results '
    'Gradle wrote under example/build/<project>/test-results/testDebugUnitTest '
    'for :app:testDebugUnitTest, :craft_plugin:testDebugUnitTest count none '
    'that ran, and a run whose tests total none or were all skipped holds '
    'nothing';

const _noAndroidSdk =
    'gate: android: $_canHave: no Android SDK is named: set ANDROID_HOME to '
    'the folder of an Android SDK, or tell Flutter where it is: flutter '
    "config --android-sdk <the SDK's folder>";

const _noJdk =
    'gate: android: $_canHave: Flutter names no JDK it builds with: install '
    "a JDK 21 and point Flutter at it: flutter config --jdk-dir <the JDK's "
    "folder>; the parent's Gradle build runs on JDK 21";

const _noXcode =
    'gate: ios: $_canHave: Xcode does not answer (xcodebuild -version): '
    'install Xcode and select it: sudo xcode-select -s '
    '/Applications/Xcode.app, then sudo xcodebuild -runFirstLaunch';

const _noIosPlatform =
    'gate: ios: $_canHave: Xcode\'s iOS platform is not installed '
    '(xcodebuild -showsdks -json): add it to Xcode: xcodebuild '
    '-downloadPlatform iOS, or download the iOS platform in Xcode under '
    'Settings > Components';

const _noSwiftFormat =
    'gate: ios: $_canHave: swift-format does not answer (xcrun --find '
    'swift-format): select an Xcode that brings it, Xcode 16 or later: sudo '
    'xcode-select -s /Applications/Xcode.app';

const _noSwiftLint =
    'gate: ios: $_canHave: SwiftLint does not answer (swiftlint version): '
    "install it as https://github.com/realm/SwiftLint says; the parent's own "
    'doctor, tools/doctor.sh in a CraftBridge checkout, names the release it '
    'pins';

/// Why the `ios` stage cannot be made on a system that is no Mac, here one
/// that runs Linux.
const _noXcodeOnLinux =
    'Xcode, which builds and tests Swift for iOS, runs on macOS alone, and '
    'this machine runs linux: a toolchain this machine cannot have, which '
    'skips the stage and never fails it';

/// What the stage says of a language server whose list of a file's tests it
/// cannot read.
const _noListing =
    'xcrun sourcekit-lsp does not offer textDocument/tests version 2, which '
    'is what the gate reads';

/// A plugin repository in the shape Flutter gives one: the plugin at the
/// root, for both platforms, an example app that hosts it, written Swift in
/// both, and Swift two generators own, beside a folder of built parents that
/// is no part of its tree.
final class _Repository extends TestTree with PinnedParent {
  _Repository() : super.bare() {
    pin();
    write(
      'pubspec.yaml',
      'name: craft_plugin\n'
          'dependencies:\n'
          '  flutter:\n'
          '    sdk: flutter\n'
          'flutter:\n'
          '  plugin:\n'
          '    platforms:\n'
          '      android:\n'
          '        package: io.example.plugin\n'
          '        pluginClass: CraftPlugin\n'
          '      ios:\n'
          '        pluginClass: CraftPlugin\n',
    );
    app('example');
    write('example/ios/Runner/AppDelegate.swift', 'import UIKit\n');
    write('android/build.gradle.kts', '');
    write(_written, 'import Flutter\n');
    write(
      'ios/craft_plugin/Sources/craft_plugin/generated/Bridge.g.swift',
      '// @generated by pigeon-swift: do not edit by hand.\n',
    );
    write(
      'ios/craft_plugin/Package.swift',
      '// @generated by swift-package: do not edit by hand.\n',
    );
    write(
      gateFile,
      'generators:\n'
      '  - name: pigeon-swift\n'
      '    folder: ios/craft_plugin/Sources/craft_plugin/generated\n'
      '    command: [dart, tool/pigeon.dart]\n'
      '  - name: swift-package\n'
      '    file: ios/craft_plugin/Package.swift\n'
      '    command: [dart, tool/package.dart, --pigeon-swift]\n',
    );
    write('.gitignore', 'build/\nexample/ios/Flutter/ephemeral/\n');
    commit();
    // What `flutter build ios --config-only` leaves in the app: the
    // framework package the plugin's manifest depends on beside itself.
    // Ignored, as Flutter's ephemera are, and so no file of the tree.
    write(
      'example/ios/Flutter/ephemeral/Packages/.packages/FlutterFramework/'
          'Package.swift',
      '// swift-tools-version: 6.0\n',
    );
  }

  /// Writes a Flutter app in [folder], named after the plugin and the
  /// folder, with a host project for each platform.
  void app(String folder) {
    write(
      '$folder/pubspec.yaml',
      'name: craft_plugin_$folder\n'
          'publish_to: none\n'
          'dependencies:\n'
          '  flutter:\n'
          '    sdk: flutter\n',
    );
    write('$folder/android/settings.gradle.kts', 'include(":app")\n');
    write('$folder/ios/Runner/Info.plist', '');
    // What Flutter's own resolution of the app writes beside it: the app
    // builds the repository's plugin, on both platforms.
    write(
      '$folder/.flutter-plugins-dependencies',
      '{"plugins":{"android":[{"name":"craft_plugin",'
          '"path":"/plugins/craft_plugin","native_plugins":[]}],'
          '"ios":[{"name":"craft_plugin",'
          '"path":"/plugins/craft_plugin","native_plugins":[]}]}}\n',
    );
  }

  /// The plugin's one written Swift file.
  static const _written = 'ios/craft_plugin/Sources/craft_plugin/Plugin.swift';

  /// The Swift of the tree a person writes, in the order the gate lists it.
  static const writtenSwift = 'example/ios/Runner/AppDelegate.swift $_written';

  /// The parent's swift-format configuration, where the built parent has it.
  String get swiftFormat => p.join(built, 'ios', 'sdk', '.swift-format');

  /// The parent's SwiftLint configuration, where the built parent has it.
  String get swiftLint => p.join(built, 'ios', 'sdk', '.swiftlint.yml');

  /// The environment of a run on a machine that names the folder of built
  /// parents and [simulator].
  Map<String, String> withSimulator(String simulator) => {
    ...withParents,
    simulatorVariable: simulator,
  };

  /// Builds the parent of the pin: its folder is all a stage's own code
  /// reads, since the tools that read its files are stood in for.
  void build() => Directory(built).createSync(recursive: true);
}

/// What a machine answers the questions the native stages ask of it, each
/// answer a test may take away.
final class _Machine {
  /// The system it runs, as Dart names it.
  String system = 'macos';

  /// The folder [sdk] is first: a folder that exists, as the gate asks the
  /// disk for the SDK.
  final Directory _sdkFolder = Directory.systemTemp.createTempSync(
    'craft-gate-test-sdk-',
  );

  /// The Android SDK and the JDK Flutter says it builds with.
  late String? sdk = _sdkFolder.resolveSymbolicLinksSync();
  String? jdk = '/machine/jdk';

  /// The release `java -version` of that JDK prints.
  String javaMajor = '21';

  /// What the machine's captured commands answer, or null for one it knows
  /// nothing of: the JDK's `java -version`, SwiftPM's reading of a manifest,
  /// the Swift 6 scratch build, and nothing else.
  RunResult? capture(String executable, List<String> arguments) {
    if (jdk != null && executable == p.join(jdk!, 'bin', 'java')) {
      return javaVersion(javaMajor);
    }
    if (executable == 'swift') {
      if (!swiftPmAnswers) return const RunResult(1, '', 'no manifest\n');
      final folder = arguments[arguments.indexOf('--package-path') + 1];
      final modes = p.split(folder).contains('swift-6')
          ? scratchLanguageModes
          : pluginLanguageModes;
      return RunResult(
        0,
        jsonEncode({
          'swiftLanguageVersions': modes,
          'dependencies': ?manifestDependencies,
        }),
        '',
      );
    }
    if (executable == 'xcodebuild' &&
        arguments.contains('-clonedSourcePackagesDirPath')) {
      return swiftSix;
    }
    return null;
  }

  /// The language modes SwiftPM reads in the plugin's own manifest, and in
  /// the one its generator writes with the older mode's option left out.
  List<String>? pluginLanguageModes = const ['5'];
  List<String>? scratchLanguageModes;

  /// Whether SwiftPM can read a manifest at all.
  bool swiftPmAnswers = true;

  /// The dependencies SwiftPM reads in a manifest, as `dump-package` lists
  /// them.
  List<Object?>? manifestDependencies = [];

  /// The project `plutil` reads of an app's Xcode project, as the JSON it
  /// writes, or null for one it cannot read.
  Object? project = xcodeProject();

  /// The suites the language server lists in a Swift file, by the file's name,
  /// each with the one test it holds. A file that is not named here declares
  /// none.
  Map<String, List<String>> declaredSuites = {};

  /// The XCTest-style suites the language server answers of a file, as
  /// [declaredSuites] gives the Swift Testing ones: what a class declares this
  /// way, every subclass of it runs as its own.
  Map<String, List<String>> declaredXCTestSuites = {};

  /// The line of its file at which the language server places the test of
  /// each XCTest-style suite of [declaredXCTestSuites], by the file's name
  /// and the suite's; a suite named in neither has no place.
  Map<String, Map<String, int>> declaredXCTestAt = {};

  /// The classes the language server's document symbols answer of a file.
  Map<String, List<String>> declaredClasses = {};

  /// What `swift-demangle` answers for the runtime names of a run's classes:
  /// a name it is given that stands here is answered with the value, and any
  /// other is answered as it stands, as the tool answers a name that is none.
  Map<String, String> demangled = {};

  /// The document symbols the language server answers of a file where they
  /// are not all classes at the top: what stands here replaces [declaredClasses]
  /// for that file.
  Map<String, List<Object?>> declaredSymbols = {};

  /// What the language server lists in a file beside [declaredSuites], by the
  /// file's name, and the version of its answers, null where it offers none.
  Map<String, Object?> listed = {};
  int? listingVersion = 2;

  /// The suites the run reports a test that ran of, and the suites it
  /// reports only skipped tests of; null where `xcresulttool` reads no list
  /// of tests.
  List<String>? ranSuites = [];
  List<String> skippedSuites = [];

  /// The tests in no suite that the run reports.
  List<String> ranTests = [];

  /// What the Swift 6 build's result bundle records: each diagnostic, by its
  /// file from the package's folder, and how a compile ended where it is not
  /// `succeeded`, null for a file the compiler never reached. Every other
  /// source of the package is recorded as compiled.
  List<({String file, int line, String message, bool warning})> swiftSixFaults =
      [];
  Map<String, String?> swiftSixCompiles = {};

  /// Whether the build left a result bundle `xcresulttool` can read.
  bool swiftSixBundle = true;

  /// How many tests the summary of an app's test run counts, or null where
  /// `xcresulttool` reads no summary of it.
  int? swiftTests = 3;

  /// How many of those the summary counts as skipped, which a test run lists
  /// and does not run.
  int swiftSkipped = 0;

  /// What a Gradle run that passes leaves of the app's own module: the
  /// result of one test class, its text as Gradle writes it, or none.
  String? kotlinResult = junitResult(tests: 2, skipped: 0);

  /// The error the simulator answered when the last test run asked it to
  /// launch the app, as the result bundle of that run records it, or null for
  /// a run it did not refuse. [launchReason] is the sentence Xcode puts round
  /// the error, which a toolchain may word otherwise.
  ({String domain, int code})? launchRefusal;
  String launchReason =
      'The request was denied by service delegate (SBMainWorkspace) for '
      'reason: Busy ("Application failed preflight checks").';

  /// How many failures outside any test the run that was refused lists: one
  /// for each launch of the app that failed, whatever it failed for.
  int launchFailures = 1;

  /// Whether the log tells the refusal as what the app printed while it ran,
  /// and not as what Xcode reports of a launch, and whether the launch it is
  /// reported of failed.
  bool refusalPrinted = false;
  bool refusedLaunchFailed = true;

  /// Whether `xcresulttool` reads an action log of the run at all.
  bool actionLogRead = true;

  /// What `xcresulttool` answers instead of the shape the stage reads, as
  /// another version of Xcode might: valid JSON that names no diagnostic and
  /// no compile in the words the stage knows.
  Object? swiftSixOtherShape;

  /// What `xcresulttool` reads of the result bundle [arguments] name.
  String? _resultBundle(List<String> arguments) {
    // The format is asked for by its version, as Xcode refuses one it lacks.
    if (!arguments.join(' ').contains('--schema-version 0.1.0 --path')) {
      return null;
    }
    if (arguments[2] == 'log' && arguments.contains('action')) {
      return actionLogRead ? actionLog() : null;
    }
    if (arguments[2] == 'test-results') {
      if (arguments[3] == 'tests') {
        return ranSuites == null ? null : testNodes();
      }
      return arguments[3] != 'summary' || swiftTests == null
          ? null
          : jsonEncode({
              'result': 'Passed',
              'totalTestCount': swiftTests,
              'skippedTests': swiftSkipped,
            });
    }
    if (!swiftSixBundle) return null;
    if (swiftSixOtherShape != null) return jsonEncode(swiftSixOtherShape);
    final bundle = arguments[arguments.indexOf('--path') + 1];
    final package = p.join(p.dirname(bundle), 'ios', 'craft_plugin');
    String located(String file) => Uri.file(p.join(package, file)).toString();
    if (arguments[2] == 'build-results') {
      Map<String, Object?> issue(
        ({String file, int line, String message, bool warning}) fault,
      ) => {
        'message': fault.message,
        'sourceURL':
            '${located(fault.file)}#StartingLineNumber=${fault.line - 1}',
      };
      return jsonEncode({
        'errors': [
          for (final fault in swiftSixFaults)
            if (!fault.warning) issue(fault),
          {'message': 'The file "module" could not be opened.'},
        ],
        'warnings': [
          for (final fault in swiftSixFaults)
            if (fault.warning) issue(fault),
        ],
      });
    }
    final sources = [
      for (final entity in Directory(
        p.join(package, 'Sources'),
      ).listSync(recursive: true, followLinks: false))
        if (entity is Link) p.relative(entity.path, from: package),
    ];
    return jsonEncode({
      'title': 'Build',
      'subsections': [
        for (final source in sources)
          if (!swiftSixCompiles.containsKey(source) ||
              swiftSixCompiles[source] != null)
            {
              'title': 'Compile ${p.basename(source)}',
              'location': {'url': located(source)},
              'result': swiftSixCompiles[source] ?? 'succeeded',
              'commandInvocationDetails': {'exitCode': 0},
              'subsections': <Object>[],
            },
      ],
    });
  }

  /// What `xcresulttool get log --type action` answers: the log of the run,
  /// in which a launch the simulator refused is a section that failed, with
  /// the description of each error of the chain that refused it, as Xcode
  /// writes it, and what the app printed is a field of a section that did not.
  String actionLog() {
    final refusal = launchRefusal;
    final report = refusal == null
        ? ''
        : 'Simulator device failed to launch the app.\n'
              'Domain: FBSOpenApplicationServiceErrorDomain\n'
              'Code: 1\nFailure Reason: $launchReason\n'
              'User Info: {\n    BSErrorCodeDescription = RequestDenied;\n}\n'
              '--\n'
              'The operation could not be completed.\n'
              'Domain: ${refusal.domain}\nCode: ${refusal.code}\n'
              'Failure Reason: $launchReason\n'
              'User Info: {\n    BSErrorCodeDescription = Busy;\n}\n--\n';
    final printed = refusalPrinted ? report : '';
    final reported = refusalPrinted ? '' : report;
    final failed = reported.isNotEmpty && refusedLaunchFailed;
    return jsonEncode({
      'title': 'Test Runner',
      'result': 'succeeded',
      'subsections': [
        {
          'title': 'Launch actions',
          'result': 'succeeded',
          'subsections': [
            {
              'title': 'Launch RunnerTests',
              'result': failed ? 'failed' : 'succeeded',
              'commandInvocationDetails': {
                'commandDetails': reported,
                'emittedOutput': printed,
                'exitCode': failed ? 1 : 0,
              },
              'subsections': <Object>[],
            },
          ],
        },
        {
          'title': 'Test target RunnerTests',
          'result': 'succeeded',
          'testDetails': {'emittedOutput': printed},
          'subsections': <Object>[],
        },
      ],
    });
  }

  /// What `xcresulttool get test-results tests` answers: a test plan, its
  /// test bundle, and a node for each suite of [ranSuites] and
  /// [skippedSuites], with the one test each holds.
  String testNodes() {
    Map<String, Object?> suite(String name, String result) => {
      'nodeType': 'Test Suite',
      'name': name,
      'children': [
        {
          'nodeType': 'Test Case',
          'name': 'aTest()',
          'nodeIdentifier': '$name/aTest()',
          'nodeIdentifierURL': 'test://com.apple.xcode/Runner/$name/aTest()',
          'result': result,
        },
      ],
    };
    return jsonEncode({
      'devices': <Object>[],
      'testPlanConfigurations': <Object>[],
      'testNodes': [
        {
          'nodeType': 'Test Plan',
          'name': 'Runner',
          'children': [
            {
              'nodeType': 'Unit test bundle',
              'name': 'RunnerTests',
              'children': [
                for (final name in ranTests)
                  {
                    'nodeType': 'Test Case',
                    'name': name,
                    'nodeIdentifier': name,
                    'nodeIdentifierURL': 'test://com.apple.xcode/Runner/$name',
                    'result': 'Passed',
                  },
                if (launchRefusal != null)
                  {
                    'nodeType': 'Test Suite',
                    'name': 'System Failures',
                    'result': 'Failed',
                    'children': [
                      for (var i = 0; i < launchFailures; i++)
                        {
                          'nodeType': 'Test Case',
                          'name': 'Runner encountered an error',
                          'nodeIdentifier': 'Runner encountered an error',
                          'result': 'Failed',
                        },
                    ],
                  },
                for (final name in ranSuites!) suite(name, 'Passed'),
                for (final name in skippedSuites) suite(name, 'Skipped'),
              ],
            },
          ],
        },
      ],
    });
  }

  /// Gives the SDK's folder, and Flutter's, back.
  void delete() {
    _sdkFolder.deleteSync(recursive: true);
    _flutterFolder.deleteSync(recursive: true);
  }

  /// What Flutter prints of its configuration, when a test wants it other
  /// than the JSON of [sdk] and [jdk].
  String? flutterConfig;

  /// Whether Flutter answers its configuration at all.
  bool flutterAnswers = true;

  /// Whether each tool of the iOS toolchain answers.
  bool xcode = true;
  bool swiftFormat = true;
  bool swiftLint = true;

  /// Whether Xcode's iOS platform, with its simulator SDK, stands installed
  /// in the machine's list of SDKs.
  bool platform = true;

  /// The folder Flutter answers it is installed at: a folder of the test
  /// machine holding the engine's iOS artifacts, as a real Flutter's do.
  /// A test moves it to a folder that holds none.
  late String flutterRoot;

  /// The artifacts themselves, under the folder Flutter names.
  late final Directory _engineSlice;

  /// What the Swift 6 scratch build answers: its exit. What it found is in
  /// its result bundle.
  RunResult swiftSix = const RunResult(0, '', '');

  _Machine() {
    final folder = Directory.systemTemp.createTempSync(
      'craft-gate-test-flutter-',
    );
    flutterRoot = folder.resolveSymbolicLinksSync();
    _engineSlice = Directory(
      p.join(
        flutterRoot,
        'bin',
        'cache',
        'artifacts',
        'engine',
        'ios',
        'Flutter.xcframework',
        'ios-arm64_x86_64-simulator',
      ),
    )..createSync(recursive: true);
    Directory(p.join(_engineSlice.path, 'Flutter.framework')).createSync();
    _flutterFolder = folder;
  }

  late final Directory _flutterFolder;

  /// Whether simctl answers at all.
  bool simctlAnswers = true;

  /// What simctl prints, when a test wants it other than [_simctl].
  String? simctl;

  /// How many of the next listings simctl does not answer, as one that Ctrl-C
  /// ended does not.
  int lostListings = 0;

  /// The state of the simulator UDID-AIR, and how often it has been booted.
  String airState = 'Booted';
  int airBoots = 1;

  /// Boots UDID-AIR, whoever asks for it.
  void bootAir() {
    airState = 'Booted';
    airBoots++;
  }

  /// What a command of simctl answers that boots or shuts down UDID-AIR, or
  /// waits for it: 149 is its refusal, of a state it cannot do so in.
  int simulator(String command) {
    switch (command) {
      case 'boot' when airState == 'Shutdown':
        bootAir();
      case 'shutdown' when airState != 'Shutdown':
        airState = 'Shutdown';
      case 'boot' || 'shutdown':
        return 149;
    }
    return 0;
  }

  /// What simctl lists on a machine with three iOS simulators it can boot,
  /// one of them running and two of one name, beside everything that is no
  /// such simulator: a device that cannot be booted, a watch's, and one
  /// whose runtime is gone.
  String get _simctl => jsonEncode({
    'devicetypes': <Object>[],
    'runtimes': [
      for (final (identifier, name, platform, available) in [
        ('runtime.iOS-26-5', 'iOS 26.5', 'iOS', true),
        ('runtime.iOS-18-0', 'iOS 18.0', 'iOS', true),
        ('runtime.watchOS-26-0', 'watchOS 26.0', 'watchOS', true),
        ('runtime.iOS-17-0', 'iOS 17.0', 'iOS', false),
      ])
        {
          'identifier': identifier,
          'name': name,
          'platform': platform,
          'isAvailable': available,
        },
    ],
    'devices': {
      'runtime.iOS-26-5': [
        {
          'udid': 'UDID-AIR',
          'name': 'iPhone Air',
          'state': airState,
          'lastBootedAt': '2026-11-29T18:24:${airBoots + 10}Z',
          'isAvailable': true,
        },
        {
          'udid': 'UDID-17-NEW',
          'name': 'iPhone 17',
          'state': 'Shutdown',
          'isAvailable': true,
        },
        {'udid': 'UDID-BROKEN', 'name': 'iPhone Broken', 'isAvailable': false},
      ],
      'runtime.iOS-18-0': [
        {'udid': 'UDID-17-OLD', 'name': 'iPhone 17', 'isAvailable': true},
      ],
      'runtime.watchOS-26-0': [
        {'udid': 'UDID-WATCH', 'name': 'Apple Watch', 'isAvailable': true},
      ],
      'runtime.iOS-17-0': [
        {'udid': 'UDID-STALE', 'name': 'iPhone Stale', 'isAvailable': true},
      ],
    },
  });

  /// What the language server answers of each file it is asked of.
  Stream<List<int>> converse(
    String executable,
    List<String> arguments,
    Stream<List<int>> said,
  ) => languageServer(
    said,
    (file) =>
        listed[file] ??
        [
          for (final suite in declaredSuites[file] ?? const <String>[])
            listedSuite(suite),
          for (final suite in declaredXCTestSuites[file] ?? const <String>[])
            listedXCTestSuite(suite, line: declaredXCTestAt[file]?[suite]),
        ],
    version: listingVersion,
    classesOf: (file) =>
        declaredSymbols[file] ??
        [
          for (final name in declaredClasses[file] ?? const <String>[])
            listedClass(name),
        ],
  );

  String? read(
    String executable,
    List<String> arguments,
    Directory _,
  ) => switch ('$executable ${arguments.join(' ')}') {
    final asked when asked.startsWith('xcrun xcresulttool get ') =>
      _resultBundle(arguments),
    final asked when asked.startsWith('xcrun swift-demangle --compact ') =>
      '${[for (final name in arguments.skip(2)) demangled[name] ?? name].join('\n')}\n',
    'flutter config --machine' =>
      !flutterAnswers
          ? null
          : flutterConfig ??
                jsonEncode({
                  'android-sdk': ?sdk,
                  'android-studio-dir': '/machine/studio',
                  'jdk-dir': ?jdk,
                }),
    final asked when asked.startsWith('/usr/bin/plutil -convert json ') =>
      project == null ? null : jsonEncode(project),
    'xcodebuild -version' => xcode ? 'Xcode 26.6\n' : null,
    'xcodebuild -showsdks -json' => jsonEncode([
      {'platform': 'macosx', 'canonicalName': 'macOS 26.5'},
      if (platform) ...[
        {'platform': 'iphoneos', 'canonicalName': 'iOS 26.5'},
        {'platform': 'iphonesimulator', 'canonicalName': 'iOS 26.5'},
      ],
    ]),
    'flutter --version --machine' => jsonEncode({'flutterRoot': flutterRoot}),
    'xcrun --find swift-format' =>
      swiftFormat ? '/machine/swift-format\n' : null,
    'swiftlint version' => swiftLint ? '0.65.1\n' : null,
    'xcrun simctl list --json' =>
      !simctlAnswers || lostListings-- > 0 ? null : simctl ?? _simctl,
    final other => throw StateError('no test scripts a read of: $other'),
  };
}

/// The machine's three iOS simulators, as a refusal lists them: each with
/// the words that name it.
const _listed = [
  '  iPhone Air (iOS 26.5, booted): CRAFT_GATE_SIMULATOR=UDID-AIR',
  '  iPhone 17 (iOS 26.5): CRAFT_GATE_SIMULATOR=UDID-17-NEW',
  '  iPhone 17 (iOS 18.0): CRAFT_GATE_SIMULATOR=UDID-17-OLD',
];

void main() {
  late _Repository repo;
  late _Machine machine;
  late RecordingShell shell;
  late List<String> said;

  /// The shell of a run on the machine [on], this one where none is given,
  /// whose builds end as [exitCodeOf] scripts and whose SwiftLint answers
  /// [lint]. A command of simctl answers as [simctl] scripts it, and as the
  /// machine's simulator does where it scripts none. Every command the run
  /// runs, reads or captures is told to [heard] as it is asked, for a test
  /// that wants the order two runs make when they are asked at once.
  RecordingShell recorder({
    _Machine? on,
    void Function(String event)? heard,
    int Function(String executable, List<String> arguments)? exitCodeOf,
    RunResult lint = const RunResult(0, '', ''),
    int? Function(String command)? simctl,
  }) {
    final host = on ?? machine;
    void note(String kind, String executable, List<String> arguments) {
      heard?.call('$kind $executable ${arguments.join(' ')}');
    }

    int simctlAnswer(List<String> arguments) =>
        simctl?.call(arguments[1]) ?? host.simulator(arguments[1]);

    return RecordingShell(
      readOf: (executable, arguments, directory) {
        note('read', executable, arguments);
        return host.read(executable, arguments, directory);
      },
      // What the stage gives back through the door a stop does not shut: the
      // listing, as the machine's simulator answers it, and simctl's own
      // commands, as scripted or as the machine's simulator answers them.
      giveBackOf: (executable, arguments, directory) {
        note('gave back', executable, arguments);
        if ('$executable ${arguments.join(' ')}' == _listing) {
          final listed = host.read(executable, arguments, directory);
          return RunResult(listed == null ? 1 : 0, listed ?? '', '');
        }
        if (executable == 'xcrun' && arguments.first == 'simctl') {
          return RunResult(simctlAnswer(arguments), '', '');
        }
        throw StateError('no test scripts a give-back of: $executable');
      },
      converseOf: host.converse,
      real: const {'git'},
      exitCodeOf: (executable, arguments, directory) {
        note('run', executable, arguments);
        if (arguments.firstOrNull == 'tool/package.dart') {
          File(arguments.last).writeAsStringSync('// the manifest\n');
        }
        if (executable == 'xcrun' && arguments.first == 'simctl') {
          return simctlAnswer(arguments);
        }
        final code = exitCodeOf?.call(executable, arguments) ?? 0;
        // A Gradle run that passes has run the app's unit tests, and Gradle
        // has written the result of a test class where Flutter's app template
        // puts the app module's build folder.
        if (p.basename(executable).startsWith('gradlew') &&
            code == 0 &&
            host.kotlinResult != null) {
          File(
              p.join(
                directory.parent.path,
                'build',
                'app',
                'test-results',
                'testDebugUnitTest',
                'TEST-ExampleTest.xml',
              ),
            )
            ..createSync(recursive: true)
            ..writeAsStringSync(host.kotlinResult!);
        }
        return code;
      },
      captureOf: (executable, arguments, _) {
        note('captured', executable, arguments);
        return host.capture(executable, arguments) ?? lint;
      },
    );
  }

  /// A run of [stages] in [environment], on [machine]. The `ios` stage waits
  /// for a held simulator no longer than [lockWait], the gate's own bound
  /// where none is given, and waits on [lockTryAgain] before it tries the
  /// lock again where one is given: for a test that lets the try go itself,
  /// against a lock it has made stand free. [told] hears every line the gate
  /// says, as it is said: for a test that acts on a run while it is running.
  /// [heard] is told every command as it is asked, for a test that acts on
  /// one ask.
  Future<int> run(
    List<String> stages,
    Map<String, String> environment, {
    int Function(String executable, List<String> arguments)? exitCodeOf,
    RunResult lint = const RunResult(0, '', ''),
    int? Function(String command)? simctl,
    Stream<void>? interrupts,
    Duration? lockWait,
    Future<void> Function(Duration again)? lockTryAgain,
    void Function(String line)? told,
    void Function(String event)? heard,
  }) {
    said = [];
    shell = recorder(
      exitCodeOf: exitCodeOf,
      lint: lint,
      simctl: simctl,
      heard: heard,
    );
    return runGate(
      stages,
      root: repo.root,
      shell: shell,
      say: (line) {
        said.add(line);
        told?.call(line);
      },
      environment: environment,
      operatingSystem: machine.system,
      interrupts: interrupts,
      stages: [
        for (final stage in allStages)
          if (stage.name == 'ios' && lockWait != null)
            Stage(
              stage.name,
              stage.what,
              (gate) => lockTryAgain == null
                  ? iosStage(gate, lockWait: lockWait)
                  : iosStage(
                      gate,
                      lockWait: lockWait,
                      lockTryAgain: lockTryAgain,
                    ),
              missing: stage.missing,
              beforehand: stage.beforehand,
            )
          else
            stage,
      ],
    );
  }

  /// The gate a stage is handed when it is asked to run with no question of
  /// what the run is missing asked first.
  Future<Gate> asked(Map<String, String> environment) async {
    said = [];
    shell = RecordingShell(
      readOf: machine.read,
      converseOf: machine.converse,
      captureOf: (executable, arguments, _) =>
          machine.capture(executable, arguments) ?? const RunResult(0, '', ''),
      real: const {'git'},
    );
    return Gate(
      root: repo.root,
      packages: await packagesOf(repo.root, shell),
      shell: shell,
      say: said.add,
      environment: environment,
      operatingSystem: machine.system,
    );
  }

  /// Every command the run ran, in order.
  List<String> ran() => [for (final each in shell.ran) each.command];

  /// Every command the run ran but the manifest's generator, which the
  /// Swift 6 check runs after the app's own build and tests, and the commands
  /// that boot and shut down the simulator, which are held where the
  /// simulator's own tests are.
  List<String> builtAndTested() => [
    for (final command in ran())
      if (!command.startsWith('dart tool/package.dart') &&
          !_bootsOrShutsDown.hasMatch(command) &&
          command != _listing)
        command,
  ];

  /// Every question the run asked of the machine, git's own left out.
  List<String> questions() => [
    for (final each in shell.asked)
      if (!each.command.startsWith('git ')) each.command,
  ];

  /// The folder a command of the run ran in, by its path from the root.
  String folderOf(
    ({String command, Directory directory, Object? environment}) each,
  ) => p.relative(each.directory.path, from: repo.root.path);

  String gradlew([String app = 'example']) =>
      p.join(repo.root.path, app, 'android', 'gradlew');

  setUp(() {
    repo = _Repository();
    machine = _Machine();
  });
  tearDown(() {
    repo.delete();
    machine.delete();
  });

  group('the android stage', () {
    test('has Flutter write the Gradle build\'s own files, then runs the unit '
        'tests of the app and of each plugin of the repository, on the JDK '
        'Flutter builds with and with the folder of built parents', () async {
      repo.build();
      expect(await run(['android'], repo.withParents), 0);
      expect(said, [_android, 'gate: android: passed', 'gate: passed']);
      expect(
        [for (final each in shell.ran) (folderOf(each), each.command)],
        [
          ('example', 'flutter pub get --enforce-lockfile'),
          ('example', 'flutter build apk --config-only --no-pub'),
          (
            p.join('example', 'android'),
            '${gradlew()} :app:testDebugUnitTest '
                ':craft_plugin:testDebugUnitTest',
          ),
        ],
      );
      for (final build in shell.ran.skip(1)) {
        expect(build.environment, {
          parentsVariable: repo.parents.path,
          'JAVA_HOME': '/machine/jdk',
        }, reason: build.command);
      }
    });

    test('an app that builds no plugin asks Gradle for the app alone: a '
        'plugin\'s tests run only in every app that resolves it', () async {
      repo.build();
      repo.app('solo');
      repo.write(
        'solo/.flutter-plugins-dependencies',
        '{"plugins":{"android":[],"ios":[]}}\n',
      );
      expect(await run(['android'], repo.withParents), 0);
      expect(ran().where((command) => command.contains('gradlew')), [
        '${gradlew()} :app:testDebugUnitTest :craft_plugin:testDebugUnitTest',
        '${gradlew('solo')} :app:testDebugUnitTest',
      ]);
    });

    test('compiles the instrumented test sources of an app that has them, in '
        'the one Gradle run that runs the unit tests, and runs none of them: '
        'a device is asked for nothing', () async {
      repo.build();
      repo.write(
        'example/android/app/src/androidTest/java/ExampleInstrumentedTest.kt',
        'class ExampleInstrumentedTest\n',
      );
      expect(await run(['android'], repo.withParents), 0);
      expect(said, [_android, 'gate: android: passed', 'gate: passed']);
      expect(ran().where((command) => command.contains('gradlew')), [
        '${gradlew()} :app:testDebugUnitTest '
            ':craft_plugin:testDebugUnitTest '
            ':app:compileDebugAndroidTestKotlin',
      ]);
      // Nothing that boots, installs on or talks to a device.
      expect(
        ran(),
        isNot(
          contains(matches(RegExp(r'connected|adb', caseSensitive: false))),
        ),
      );
    });

    test('fails an app whose instrumented test sources do not compile, '
        'naming the app, and counts no test of a run that failed', () async {
      repo.build();
      repo.write(
        'example/android/app/src/androidTest/java/NotKotlin.kt',
        'this is no Kotlin at all\n',
      );
      expect(
        await run(
          ['android'],
          repo.withParents,
          exitCodeOf: (executable, arguments) =>
              arguments.any(
                (task) => task.endsWith(':compileDebugAndroidTestKotlin'),
              )
              ? 1
              : 0,
        ),
        1,
      );
      expect(said, [
        _android,
        'gate: android: craft_plugin_example failed',
        'gate: android: FAILED',
        'gate: failed: android',
      ]);
    });

    test('an app with no folder of instrumented test sources is left '
        'exactly as it was: no task beside its unit tests, and nothing else '
        'asked again', () async {
      repo.build();
      expect(await run(['android'], repo.withParents), 0);
      expect(ran(), [
        'flutter pub get --enforce-lockfile',
        'flutter build apk --config-only --no-pub',
        '${gradlew()} :app:testDebugUnitTest :craft_plugin:testDebugUnitTest',
      ]);
    });

    test('fails an app whose Flutter resolution names no Android list of '
        'plugins, which Flutter writes for every platform, and builds '
        'nothing there', () async {
      repo.build();
      repo.write(
        'example/.flutter-plugins-dependencies',
        '{"plugins":{"ios":[]}}\n',
      );
      expect(await run(['android'], repo.withParents), 1);
      expect(said, [
        _android,
        'gate: android: craft_plugin_example holds no '
            '.flutter-plugins-dependencies that names the plugins it builds '
            'for Android, as Flutter writes the file when it resolves the '
            'app, so which plugins it builds is not known',
        'gate: android: FAILED',
        'gate: failed: android',
      ]);
      expect(ran(), isNot(contains(startsWith(gradlew()))));
    });

    test('fails an app whose run ran no unit test at all, naming where '
        'Gradle writes the results, and counts a result of any of its '
        'modules', () async {
      repo.build();
      machine.kotlinResult = null;
      expect(await run(['android'], repo.withParents), 1);
      expect(said, [
        _android,
        _ranNoKotlinTest,
        'gate: android: FAILED',
        'gate: failed: android',
      ]);
      final results = p.join(
        repo.root.path,
        'example',
        'build',
        'craft_plugin',
        'test-results',
        'testDebugUnitTest',
      );
      // What Gradle keeps beside the results is no result.
      Directory(p.join(results, 'binary')).createSync(recursive: true);
      File(p.join(results, 'output.bin')).writeAsStringSync('');
      // A file that is no result of a class is read as none.
      File(p.join(results, 'index.xml')).writeAsStringSync('not xml');
      expect(await run(['android'], repo.withParents), 1);
      File(p.join(results, 'TEST-PluginTest.xml'))
          .writeAsStringSync(junitResult(tests: 1, skipped: 0));
      expect(await run(['android'], repo.withParents), 0);
      expect(said, [_android, 'gate: android: passed', 'gate: passed']);
    });

    test('counts the tests that ran, not those written: an app whose every '
        'test was skipped fails as one with none, and one with a test that '
        'ran passes', () async {
      repo.build();
      for (final (tests, skipped, exit) in [(0, 0, 1), (3, 3, 1), (3, 2, 0)]) {
        machine.kotlinResult = junitResult(tests: tests, skipped: skipped);
        expect(
          await run(['android'], repo.withParents),
          exit,
          reason: '$tests written, $skipped skipped',
        );
        expect(
          said,
          exit == 0
              ? [_android, 'gate: android: passed', 'gate: passed']
              : [
                  _android,
                  _ranNoKotlinTest,
                  'gate: android: FAILED',
                  'gate: failed: android',
                ],
          reason: '$tests written, $skipped skipped',
        );
      }
    });

    test('fails, naming the file, an app whose result is no JUnit document '
        'with counts an XML reader takes: whether its tests ran is not '
        'known', () async {
      repo.build();
      for (final text in [
        '',
        'TEST tests="4" skipped="0"',
        '<testsuite tests="4" skipped="0">',
        '<testsuites><testsuite tests="4" skipped="0"/></testsuites>',
        '<report tests="4" skipped="0"/>',
        '<testsuite tests="4"/>',
        '<testsuite tests="four" skipped="0"/>',
        '<testsuite skipped="0"/>',
        '<testsuite tests="4" skipped="-1"/>',
        '<testsuite tests="2" skipped="3"/>',
      ]) {
        machine.kotlinResult = text;
        expect(await run(['android'], repo.withParents), 1, reason: text);
        expect(said, [
          _android,
          'gate: android: craft_plugin_example: '
              'example/build/app/test-results/testDebugUnitTest/'
              'TEST-ExampleTest.xml is no JUnit result whose testsuite an XML '
              'reader takes its tests and skipped counts from, so whether its '
              'tests ran is not known',
          'gate: android: FAILED',
          'gate: failed: android',
        ], reason: text);
      }
    });

    test('refuses a plugin whose generated pin file gives the parent\'s '
        'Gradle script no key it reads, each named with the command that '
        'writes it again, and starts no build', () async {
      repo
        ..build()
        ..write(
          'android/generated/craftbridge.properties',
          '# @generated by craftbridge-properties: do not edit by hand.\n'
              'version=0.1.0-pin.1e718c5a566d\n'
              'modules=core\n'
              'repository=\n'
              'maven=maven\n',
        )
        ..commit();
      expect(await run(['android'], repo.withParents), 1);
      expect(said, [
        _android,
        for (final key in ['folder', 'unset', 'missing'])
          'gate: android: android/generated/craftbridge.properties gives '
              'no $key: an earlier generator wrote this file; write it '
              'again with dart run craft_gate:generate, in the repository '
              'the file is in',
        'gate: android: FAILED',
        'gate: failed: android',
      ]);
      expect(ran(), isEmpty);
    });

    test('builds a plugin whose generated pin file gives the parent\'s '
        'Gradle script every key it reads', () async {
      repo
        ..build()
        ..write(
          'android/generated/craftbridge.properties',
          '# @generated by craftbridge-properties: do not edit by hand.\n'
              'version=0.1.0-pin.1e718c5a566d\n'
              'modules=core\n'
              'repository=\n'
              'folder=1e718c5a566d\n'
              'maven=maven\n'
              'unset=this Gradle script needs the folder of built parents; '
              'set CRAFTBRIDGE_PARENTS to it\n'
              'missing=no built parent of the pin at {folder}: build it with '
              'dart run craft_gate:parent build\n',
        )
        ..commit();
      expect(await run(['android'], repo.withParents), 0);
      expect(said, [_android, 'gate: android: passed', 'gate: passed']);
    });

    test('hands a build the folder of built parents written whole, however '
        'the run names it', () async {
      repo.build();
      final named = p.relative(repo.parents.path);
      expect(p.isAbsolute(named), isFalse);
      expect(await run(['android'], {parentsVariable: named}), 0);
      expect(shell.ran.last.environment?[parentsVariable], repo.parents.path);
    });

    test('runs the wrapper Flutter writes for the system the run is on, and '
        'is skipped for no system: each can have its toolchain', () async {
      repo.build();
      for (final (system, wrapper) in [
        ('linux', 'gradlew'),
        ('windows', 'gradlew.bat'),
      ]) {
        machine.system = system;
        expect(await run(['android'], repo.withParents), 0, reason: system);
        expect(said, [_android, 'gate: android: passed', 'gate: passed']);
        expect(
          ran().last,
          startsWith(
            '${p.join(repo.root.path, 'example', 'android', wrapper)} ',
          ),
          reason: system,
        );
      }
    });

    test('fails when Gradle fails, as it does on Kotlin that does not '
        'compile and on a unit test that fails, naming the app', () async {
      repo.build();
      expect(
        await run(
          ['android'],
          repo.withParents,
          exitCodeOf: (executable, _) => executable == gradlew() ? 1 : 0,
        ),
        1,
      );
      expect(said, [
        _android,
        'gate: android: craft_plugin_example failed',
        'gate: android: FAILED',
        'gate: failed: android',
      ]);
    });

    test('fails, and starts no Gradle, when Flutter cannot write the build\'s '
        'files or the app does not resolve', () async {
      repo.build();
      for (final failing in ['build', 'pub']) {
        expect(
          await run(
            ['android'],
            repo.withParents,
            exitCodeOf: (executable, arguments) =>
                executable == 'flutter' && arguments.first == failing ? 1 : 0,
          ),
          1,
          reason: failing,
        );
        expect(said, contains('gate: android: craft_plugin_example failed'));
        expect(ran(), isNot(contains(startsWith(gradlew()))), reason: failing);
      }
    });

    test('builds and tests in every app of the repository, the next one '
        'even where one fails', () async {
      repo
        ..build()
        ..app('demo');
      expect(
        await run(
          ['android'],
          repo.withParents,
          exitCodeOf: (executable, _) => executable == gradlew('demo') ? 1 : 0,
        ),
        1,
      );
      expect(said, [
        _android,
        'gate: android: craft_plugin_demo failed',
        'gate: android: FAILED',
        'gate: failed: android',
      ]);
      expect(ran().where((command) => command.contains('gradlew')), [
        for (final app in ['demo', 'example'])
          '${gradlew(app)} :app:testDebugUnitTest '
              ':craft_plugin:testDebugUnitTest',
      ]);
    });

    test('is skipped by name on the run that cannot reach the parent, as the '
        'hosted run is, and asks the machine nothing', () async {
      expect(await run(['android'], {noParentSetting: 'true'}), 0);
      expect(said, [
        'gate: android: $_withoutParent',
        'gate: skipped: android',
        'gate: passed',
      ]);
      expect(shell.ran, isEmpty);
      expect(questions(), isEmpty);
    });

    test(
      'fails, and is never skipped, where Flutter finds no Android SDK: '
      'the machine can have one, and the line says so with the fix',
      () async {
        repo.build();
        machine.sdk = null;
        expect(await run(['android'], repo.withParents), 1);
        expect(said, [
          _android,
          _noAndroidSdk,
          'gate: android: FAILED',
          'gate: failed: android',
        ]);
        expect(shell.ran, isEmpty);
      },
    );

    test('fails, and is never skipped, where Flutter finds no JDK, with the '
        'fix', () async {
      repo.build();
      machine.jdk = null;
      expect(await run(['android'], repo.withParents), 1);
      expect(said, [
        _android,
        _noJdk,
        'gate: android: FAILED',
        'gate: failed: android',
      ]);
      expect(shell.ran, isEmpty);
    });

    test(
      'fails where the JDK Flutter builds with is of another release than '
      'the parent\'s Gradle runs on, naming it, and builds nothing',
      () async {
        repo.build();
        machine.javaMajor = '26';
        expect(await run(['android'], repo.withParents), 1);
        expect(said, [
          _android,
          'gate: android: $_canHave: the JDK Flutter uses at /machine/jdk '
              "answers version 26, not 21: install a JDK 21 and point Flutter "
              "at it: flutter config --jdk-dir <the JDK's folder>; the "
              "parent's Gradle build runs on JDK 21",
          'gate: android: FAILED',
          'gate: failed: android',
        ]);
        expect(shell.ran, isEmpty);
      },
    );

    test('names the Android SDK a variable of the run names before the one '
        'Flutter found', () async {
      repo.build();
      machine.sdk = null;
      final named = Directory.systemTemp.createTempSync('craft-gate-test-sdk-');
      addTearDown(() => named.deleteSync(recursive: true));
      expect(
        await run(
          ['android'],
          {...repo.withParents, 'ANDROID_HOME': named.path},
        ),
        0,
      );
      expect(said, [_android, 'gate: android: passed', 'gate: passed']);
    });

    test('names both where Flutter answers no configuration the gate can '
        'read, and builds nothing', () async {
      repo.build();
      for (final unreadable in [null, 'not JSON at all', '[]', '{}']) {
        machine
          ..flutterAnswers = unreadable != null
          ..flutterConfig = unreadable;
        expect(await run(['android'], repo.withParents), 1);
        expect(said, [
          _android,
          _noAndroidSdk,
          _noJdk,
          'gate: android: FAILED',
          'gate: failed: android',
        ], reason: '$unreadable');
        expect(shell.ran, isEmpty);
      }
    });

    test('never skips on a run that names the folder of built parents and '
        'has the toolchain, whatever the setting says', () async {
      repo.build();
      expect(
        await run(['android'], {...repo.withParents, noParentSetting: 'true'}),
        0,
      );
      expect(said, [_android, 'gate: android: passed', 'gate: passed']);
      expect(ran().last, startsWith(gradlew()));
    });

    test('fails by name, and builds nothing, on a run that names no folder '
        'of built parents and does not say it has none', () async {
      expect(await run(['android'], const {}), 1);
      expect(said, [
        _android,
        'gate: android: $parentsNotSetWords',
        'gate: android: FAILED',
        'gate: failed: android',
      ]);
      expect(shell.ran, isEmpty);
    });

    test('fails naming the commit to build, and builds nothing, where the '
        'folder of built parents holds none of the pin', () async {
      expect(await run(['android'], repo.withParents), 1);
      expect(
        said[1],
        'gate: android: no built CraftBridge parent for the pinned commit '
        '$pinnedCommit in ${repo.built}; build that commit with dart run '
        'craft_gate:parent build',
      );
      expect(shell.ran, isEmpty);
    });
  });

  group('the ios stage', () {
    /// Where the app is built for the parent whose commit begins [short]:
    /// one folder of the app's ignored build folder for each pin.
    String derivedData(String short) => p.join(
      repo.root.path,
      'example',
      'build',
      'ios',
      'derived-data',
      short,
    );

    String xcodebuild(String udid) =>
        'xcodebuild test -workspace Runner.xcworkspace -scheme Runner '
        '-destination platform=iOS Simulator,id=$udid '
        '-derivedDataPath ${derivedData(pinnedShort)} '
        '-parallel-testing-enabled NO -resultBundlePath '
        '${p.join(repo.root.path, 'example', 'build', 'ios', 'craft-gate-tests.xcresult')} '
        '-hideShellScriptEnvironment CODE_SIGNING_ALLOWED=NO';

    String swiftFormatLint() =>
        'xcrun swift-format lint --strict --configuration '
        '${repo.swiftFormat} ${_Repository.writtenSwift}';

    String swiftLintLint() =>
        'swiftlint lint --no-cache --quiet --strict --config '
        '${repo.swiftLint} ${_Repository.writtenSwift}';

    const flutterBuild =
        'flutter build ios --config-only --simulator --debug --no-codesign '
        '--no-pub';

    // The scratch package the Swift 6 check builds: the plugin package at the
    // place it has in the tree, under the app's ignored build folder.
    String swiftSixScratch() => p.join(
      repo.root.path,
      'example',
      'build',
      'ios',
      'swift-6',
      'craft_plugin',
    );

    String swiftSixPackage() =>
        p.join(swiftSixScratch(), 'ios', 'craft_plugin');

    String swiftSixFolder() =>
        p.relative(swiftSixPackage(), from: repo.root.path);

    String swiftSixBuild(String udid) =>
        'xcodebuild build -scheme craft_plugin -destination '
        'platform=iOS Simulator,id=$udid '
        '-derivedDataPath ${p.join(swiftSixScratch(), 'derived')} '
        '-clonedSourcePackagesDirPath '
        '${p.join(swiftSixScratch(), 'source-packages')} '
        '-resultBundlePath ${p.join(swiftSixScratch(), 'result.xcresult')} '
        '-skipPackagePluginValidation -hideShellScriptEnvironment '
        '-IDEBuildingContinueBuildingAfterErrors=YES '
        'CODE_SIGNING_ALLOWED=NO SWIFT_ENABLE_BATCH_MODE=NO '
        'FRAMEWORK_SEARCH_PATHS=${machine.flutterRoot}/bin/cache/artifacts/'
        'engine/ios/Flutter.xcframework/ios-arm64_x86_64-simulator';

    String swiftPmRead(String folder) =>
        'swift package --package-path $folder --scratch-path '
        '${p.join(swiftSixScratch(), 'manifest')} dump-package';

    /// What the check captures around its build: SwiftPM's reading of the
    /// plugin's manifest and of the one written for the build, then the build.
    List<String> swiftSixCaptures(String udid) => [
      swiftPmRead(p.join(repo.root.path, 'ios', 'craft_plugin')),
      swiftPmRead(swiftSixPackage()),
      swiftSixBuild(udid),
    ];

    /// The manifest's generator, run with the older mode's option left out,
    /// writing into the scratch.
    String swiftSixManifest() =>
        'dart tool/package.dart ${p.join(swiftSixPackage(), 'Package.swift')}';

    test('holds the Swift a person wrote to the parent\'s swift-format and '
        'SwiftLint configurations, read in the built parent, then has '
        'Flutter write the Xcode build\'s own files and runs the tests in '
        'the simulator named, with parallel testing off and no script\'s '
        'variables printed', () async {
      repo.build();
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
      expect(said, [_ios, 'gate: ios: passed', 'gate: passed']);
      expect(
        [for (final each in shell.ran) (folderOf(each), each.command)],
        [
          ('.', swiftFormatLint()),
          ('.', 'xcrun simctl bootstatus UDID-AIR'),
          ('example', 'flutter pub get --enforce-lockfile'),
          ('example', flutterBuild),
          (p.join('example', 'ios'), xcodebuild('UDID-AIR')),
          ('.', swiftSixManifest()),
        ],
      );
      expect(
        [
          for (final each in shell.captured)
            (
              p.relative(each.directory.path, from: repo.root.path),
              each.command,
            ),
        ],
        [
          ('.', swiftLintLint()),
          ('.', swiftSixCaptures('UDID-AIR')[0]),
          ('.', swiftSixCaptures('UDID-AIR')[1]),
          (swiftSixFolder(), swiftSixBuild('UDID-AIR')),
        ],
      );
      for (final build in shell.ran.where(
        (each) =>
            each.command == flutterBuild ||
            each.command.startsWith('xcodebuild'),
      )) {
        expect(build.environment, {
          parentsVariable: repo.parents.path,
        }, reason: build.command);
      }
      for (final each in shell.captured.skip(1)) {
        expect(each.environment, {
          parentsVariable: repo.parents.path,
        }, reason: each.command);
      }
    });

    test('hands the tools no Swift a generator owns and none that is a link, '
        'and every other Swift file of the tree, a new one included', () async {
      repo
        ..build()
        ..write('example/ios/RunnerTests/NewTests.swift', 'import Testing\n')
        ..link(
          'ios/craft_plugin/Sources/craft_plugin/Linked.swift',
          'Plugin.swift',
        )
        ..link('ios/craft_plugin/Sources/craft_plugin/Gone.swift', 'no/such');
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
      const swift =
          'example/ios/Runner/AppDelegate.swift '
          'example/ios/RunnerTests/NewTests.swift '
          'ios/craft_plugin/Sources/craft_plugin/Plugin.swift';
      expect(ran().first, endsWith('.swift-format $swift'));
      expect(shell.captured.first.command, endsWith('.swiftlint.yml $swift'));
    });

    test('hands the tools nothing, and asks for neither, where the tree '
        'holds no Swift a person wrote, and still builds and tests', () async {
      repo
        ..build()
        ..remove('example/ios/Runner/AppDelegate.swift')
        ..remove('ios/craft_plugin/Sources/craft_plugin/Plugin.swift');
      machine
        ..swiftFormat = false
        ..swiftLint = false;
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
      expect(said, [_ios, 'gate: ios: passed', 'gate: passed']);
      expect(
        builtAndTested().where((command) => command.startsWith('xcrun')),
        isEmpty,
      );
      expect(shell.captured, isEmpty);
      final project = p.join(
        repo.root.path,
        'example',
        'ios',
        'Runner.xcodeproj',
        'project.pbxproj',
      );
      expect(questions(), [
        'xcodebuild -version',
        'xcodebuild -showsdks -json',
        // The app's project, read before the build for what it references and
        // builds, and again for the suites its tests declare.
        '/usr/bin/plutil -convert json -o - $project',
        // The simulator the run names, and then whether it is running.
        'xcrun simctl list --json',
        'xcrun simctl list --json',
        'flutter config --machine',
        // What the tests' run counts, read of its result bundle.
        'xcrun xcresulttool get test-results summary --schema-version 0.1.0 '
            '--path ${p.join(repo.root.path, 'example', 'build', 'ios', 'craft-gate-tests.xcresult')} '
            '--compact',
        '/usr/bin/plutil -convert json -o - $project',
      ]);
      expect(builtAndTested().last, xcodebuild('UDID-AIR'));
    });

    test('fails when swift-format finds fault, names the command that writes '
        'the layout, and still lints, builds and tests', () async {
      repo.build();
      expect(
        await run(
          ['ios'],
          repo.withSimulator('UDID-AIR'),
          exitCodeOf: (executable, arguments) =>
              arguments.first == 'swift-format' ? 1 : 0,
        ),
        1,
      );
      expect(said, [
        _ios,
        'gate: ios: swift-format finds fault with the Swift under the '
            "parent's configuration; what is a matter of layout it writes "
            'itself: xcrun swift-format format --in-place --configuration '
            '${repo.swiftFormat} ${_Repository.writtenSwift}',
        'gate: ios: FAILED',
        'gate: failed: ios',
      ]);
      expect(
        [for (final each in shell.captured) each.command],
        [swiftLintLint(), ...swiftSixCaptures('UDID-AIR')],
      );
      expect(builtAndTested().last, xcodebuild('UDID-AIR'));
    });

    test('hands swift-format and SwiftLint a tree too long for one command '
        'line in several commands, every file once, each within the budget, '
        'and names no command too long to run as the fix', () async {
      repo.build();
      final folder = [for (final letter in 'abcd'.split('')) letter * 200];
      final many = [
        for (var index = 0; index < 130; index++)
          p.posix.joinAll(['tool', 'many', ...folder, 'File$index.swift']),
      ];
      for (final file in many) {
        repo.write(file, '// nothing\n');
      }
      repo.commit();
      expect(
        await run(
          ['ios'],
          repo.withSimulator('UDID-AIR'),
          exitCodeOf: (executable, arguments) =>
              arguments.first == 'swift-format' ? 1 : 0,
        ),
        1,
      );
      for (final (tool, commands) in [
        (
          'swift-format',
          [
            for (final each in shell.ran)
              if (each.command.startsWith('xcrun swift-format')) each.command,
          ],
        ),
        (
          'swiftlint',
          [
            for (final each in shell.captured)
              if (each.command.startsWith('swiftlint')) each.command,
          ],
        ),
      ]) {
        expect(commands.length, greaterThan(1), reason: tool);
        final named = [
          for (final command in commands)
            ...command.split(' ').where((word) => word.endsWith('.swift')),
        ];
        expect(named.toSet(), {
          ...many,
          ..._Repository.writtenSwift.split(' '),
        });
        expect(named, hasLength(named.toSet().length), reason: tool);
        for (final command in commands) {
          final files = command.split(' ').where((w) => w.endsWith('.swift'));
          expect(
            files.fold<int>(0, (size, file) => size + file.length + 1),
            lessThanOrEqualTo(commandLineBudget),
            reason: tool,
          );
        }
      }
      expect(
        said,
        contains(
          'gate: ios: swift-format finds fault with the Swift under the '
          "parent's configuration; what is a matter of layout it writes "
          'itself: xcrun swift-format format --in-place --configuration '
          '${repo.swiftFormat} <each file it names above>',
        ),
      );
    });

    test('fails when SwiftLint finds fault, showing its own lines, and still '
        'builds and tests', () async {
      repo.build();
      const finding =
          'Plugin.swift:1:8: error: Missing Docs Violation: public '
          'declarations should be documented (missing_docs)';
      expect(
        await run(
          ['ios'],
          repo.withSimulator('UDID-AIR'),
          lint: const RunResult(2, '$finding\n', ''),
        ),
        1,
      );
      expect(said, [
        _ios,
        finding,
        'gate: ios: SwiftLint finds fault with the Swift under the parent\'s '
            'configuration',
        'gate: ios: FAILED',
        'gate: failed: ios',
      ]);
      expect(builtAndTested().last, xcodebuild('UDID-AIR'));
    });

    test('fails when SwiftLint says anything beside its findings, though it '
        'ends clean: a configuration it read in part is no pass', () async {
      repo.build();
      const remark = "warning: 'missing_docs' is not a valid rule identifier";
      expect(
        await run(
          ['ios'],
          repo.withSimulator('UDID-AIR'),
          lint: const RunResult(0, '', '$remark\n'),
        ),
        1,
      );
      expect(said, [
        _ios,
        remark,
        'gate: ios: SwiftLint said more than its findings, so it may not '
            "have read the parent's configuration whole, and a lint that ran "
            'part of its rules is no pass',
        'gate: ios: FAILED',
        'gate: failed: ios',
      ]);
    });

    const pluginSwift = 'Sources/craft_plugin/Plugin.swift';
    const generatedSwift = 'Sources/craft_plugin/generated/Bridge.g.swift';

    test(
      'holds the hand-written Swift to the language mode the parent is '
      'written in, and names the file of the tree the result bundle '
      'faults, the generated file\'s own fault beside it left alone',
      () async {
        repo.build();
        machine
          ..swiftSix = const RunResult(65, '', '')
          ..swiftSixCompiles = {pluginSwift: 'failed', generatedSwift: 'failed'}
          ..swiftSixFaults = [
            (
              file: pluginSwift,
              line: 12,
              message: "Static property 'count' is not concurrency-safe",
              warning: false,
            ),
            (
              file: generatedSwift,
              line: 1200,
              message: "Var 'bridgePigeonMethodCodec' is not concurrency-safe",
              warning: false,
            ),
          ];
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
        expect(said, [
          _ios,
          'gate: ios: ios/craft_plugin/Sources/craft_plugin/Plugin.swift:12: '
              "error: Static property 'count' is not concurrency-safe",
          'gate: ios: Swift 6 mode, the mode the parent is written in, finds '
              'fault with the hand-written Swift of craft_plugin',
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
        expect(shell.captured.last.command, swiftSixBuild('UDID-AIR'));
      },
    );

    test('fails on a warning in a hand-written file too: any diagnostic '
        'outside the generated file is the check\'s', () async {
      repo.build();
      machine.swiftSixFaults = [
        (
          file: pluginSwift,
          line: 3,
          message: 'Variable was never used',
          warning: true,
        ),
      ];
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(
        said,
        contains(
          'gate: ios: ios/craft_plugin/Sources/craft_plugin/Plugin.swift:3: '
          'warning: Variable was never used',
        ),
      );
    });

    test('is not failed by the generated Swift\'s own faults in the newer '
        'mode, nor by the build they end, once every hand-written file is '
        'recorded as compiled', () async {
      repo.build();
      machine
        ..swiftSix = const RunResult(65, '', '')
        ..swiftSixCompiles = {generatedSwift: 'failed'}
        ..swiftSixFaults = [
          (
            file: generatedSwift,
            line: 1200,
            message: "Var 'bridgePigeonMethodCodec' is not concurrency-safe",
            warning: false,
          ),
        ];
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
      expect(said, [_ios, 'gate: ios: passed', 'gate: passed']);
    });

    for (final (ended, result, words) in const [
      ('never reached', null, 'never compiled it'),
      ('cancelled', 'cancelled', 'records its compile as cancelled'),
    ]) {
      test(
        'fails naming a hand-written file whose compile was $ended, '
        'though the generated file\'s own fault is all the build shows: '
        'a build that stopped short finds nothing, and that is no pass',
        () async {
          repo.build();
          machine
            ..swiftSix = const RunResult(65, '', '')
            ..swiftSixCompiles = {pluginSwift: result, generatedSwift: 'failed'}
            ..swiftSixFaults = [
              (
                file: generatedSwift,
                line: 1200,
                message:
                    "Var 'bridgePigeonMethodCodec' is not concurrency-safe",
                warning: false,
              ),
            ];
          expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
          expect(
            said,
            contains(
              'gate: ios: ios/craft_plugin/Sources/craft_plugin/Plugin.swift: '
              'the Swift 6 build of craft_plugin, which ended with exit 65, '
              '$words: the scratch build itself broke short of the compiler',
            ),
          );
        },
      );
    }

    test('fails when the build leaves no result bundle to read, whatever it '
        'printed', () async {
      repo.build();
      machine
        ..swiftSix = const RunResult(
          70,
          'Failed to load package due to an error parsing the manifest\n',
          '',
        )
        ..swiftSixBundle = false;
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(said.sublist(1, 4), [
        'Failed to load package due to an error parsing the manifest',
        'gate: ios: the Swift 6 build of craft_plugin ended with exit 70 and '
            'left no result bundle xcresulttool can read: the scratch build '
            'itself broke short of the compiler',
        'gate: ios: FAILED',
      ]);
    });

    const neverCompiled =
        'gate: ios: ios/craft_plugin/Sources/craft_plugin/Plugin.swift: the '
        'Swift 6 build of craft_plugin, which ended with exit 0, never '
        'compiled it: the scratch build itself broke short of the compiler';
    const noBundle =
        'gate: ios: the Swift 6 build of craft_plugin ended with exit 0 and '
        'left no result bundle xcresulttool can read: the scratch build '
        'itself broke short of the compiler';
    for (final (what, answer, line) in const <(String, Object, String)>[
      (
        'a newer schema that names its compiles another way',
        {
          'schemaVersion': '0.2.0',
          'issues': <Object>[],
          'steps': [
            {'name': 'Compile Plugin.swift', 'status': 'ok'},
          ],
        },
        neverCompiled,
      ),
      ('an answer that is no object', <Object>['succeeded'], noBundle),
      ('an empty object', <String, Object>{}, neverCompiled),
    ]) {
      test('fails by name when xcresulttool answers $what: a shape the stage '
          'does not know shows no fault and no compile, and that is no '
          'pass', () async {
        repo.build();
        machine.swiftSixOtherShape = answer;
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
        expect(said, contains(line));
        expect(said.last, 'gate: failed: ios');
        expect(said, isNot(contains('gate: ios: passed')));
      });
    }

    test('takes its manifest from the generator with the older mode\'s '
        'option left out, and fails when what that writes still names the '
        'older mode: nothing would be built in Swift 6', () async {
      repo.build();
      machine.scratchLanguageModes = const ['5'];
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(ran(), contains(swiftSixManifest()));
      expect(
        said,
        contains(
          'gate: ios: swift-package still writes a manifest of '
          'ios/craft_plugin that keeps an older language mode with '
          '--pigeon-swift left out, so nothing would be built in Swift 6 mode',
        ),
      );
      expect(
        shell.captured.where((each) => each.command.startsWith('xcodebuild')),
        isEmpty,
      );
    });

    test('fails when SwiftPM cannot read the manifest: a package whose mode '
        'is not known is no package that needs no second build', () async {
      repo.build();
      machine.swiftPmAnswers = false;
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(
        said,
        contains(
          'gate: ios: SwiftPM could not read the manifest of '
          'ios/craft_plugin, so its language mode is not known: swift '
          'package dump-package names why',
        ),
      );
    });

    for (final (what, modes) in const [
      ('no language mode', null),
      ('Swift 6', ['6']),
    ]) {
      test('needs no second build where SwiftPM reads $what in the manifest: '
          'the package compiles in the newer mode where it is built, its '
          'generated Swift included', () async {
        repo.build();
        machine.pluginLanguageModes = modes;
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
        expect(said, [
          _ios,
          "gate: ios: ios/craft_plugin names no language mode older than the "
              "tools' own, so it compiles in Swift 6 mode already, and no "
              'second build is needed.',
          'gate: ios: passed',
          'gate: passed',
        ]);
        expect(
          shell.captured.where((each) => each.command.startsWith('xcodebuild')),
          isEmpty,
        );
        expect(ran(), isNot(contains(swiftSixManifest())));
      });
    }

    test('builds the second time for a package that holds no generated Swift '
        'and still names the older mode: the manifest decides, not the '
        'files', () async {
      repo
        ..build()
        ..remove(
          'ios/craft_plugin/Sources/craft_plugin/generated/Bridge.g.swift',
        )
        ..commit();
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
      expect(shell.captured.last.command, swiftSixBuild('UDID-AIR'));
    });

    test('names a Flutter whose engine holds no iOS simulator slice, and '
        'builds the scratch on no framework', () async {
      repo.build();
      machine.flutterRoot = p.join(machine.flutterRoot, 'nowhere');
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(said.sublist(1, 3), [
        'gate: ios: $_canHave: Flutter\'s iOS engine artifacts are not '
            'there to build the Swift 6 check against: '
            '${machine.flutterRoot} holds no simulator slice of '
            'Flutter.xcframework: run flutter, which downloads them',
        'gate: ios: FAILED',
      ]);
    });

    test('fails when xcodebuild fails, as it does on Swift that does not '
        'compile and on a test that fails, naming the app', () async {
      repo.build();
      expect(
        await run(
          ['ios'],
          repo.withSimulator('UDID-AIR'),
          exitCodeOf: (executable, _) => executable == 'xcodebuild' ? 65 : 0,
        ),
        1,
      );
      expect(said, [
        _ios,
        'gate: ios: craft_plugin_example failed',
        'gate: ios: FAILED',
        'gate: failed: ios',
      ]);
    });

    test('fails an app that ran no test, whether its tests total none or '
        'every one was skipped, as the summary of its result bundle counts '
        'them, naming the app', () async {
      for (final (total, skipped) in [(0, 0), (3, 3)]) {
        said.clear();
        repo.build();
        machine
          ..swiftTests = total
          ..swiftSkipped = skipped;
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
        expect(said, [
          _ios,
          'gate: ios: craft_plugin_example ran no Swift test: the summary of '
              'its test run counts none that ran, and a run whose tests total '
              'none or were all skipped holds nothing',
          'gate: ios: FAILED',
          'gate: failed: ios',
        ], reason: '$total listed, $skipped skipped');
      }
      expect(
        questions(),
        contains(
          'xcrun xcresulttool get test-results summary --schema-version '
          '0.1.0 --path ${p.join(repo.root.path, 'example', 'build', 'ios', 'craft-gate-tests.xcresult')} '
          '--compact',
        ),
      );
    });

    test(
      'passes an app some of whose tests ran and some were skipped',
      () async {
        repo.build();
        machine
          ..swiftTests = 3
          ..swiftSkipped = 2;
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
      },
    );

    test('fails an app whose result bundle holds no summary xcresulttool '
        'reads, since nothing then says a test ran', () async {
      repo.build();
      machine.swiftTests = null;
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(said, [
        _ios,
        'gate: ios: craft_plugin_example: its test run left no summary '
            'xcresulttool can read, so whether it ran any test is not known',
        'gate: ios: FAILED',
        'gate: failed: ios',
      ]);
    });

    test('takes out the result bundle of the run before, which xcodebuild '
        'would refuse to write over', () async {
      repo.build();
      final before = File(
        p.join(
          repo.root.path,
          'example',
          'build',
          'ios',
          'craft-gate-tests.xcresult',
          'Info.plist',
        ),
      )..createSync(recursive: true);
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
      expect(before.parent.existsSync(), isFalse);
    });

    group('when the simulator refuses to launch the app,', () {
      const busy = (domain: 'FBSOpenApplicationErrorDomain', code: 6);
      const boot = 'xcrun simctl boot UDID-AIR';
      const bootstatus = 'xcrun simctl bootstatus UDID-AIR';
      const shutdown = 'xcrun simctl shutdown UDID-AIR';

      String refusedOnce([String app = 'craft_plugin_example']) =>
          'gate: ios: $app: the simulator refused to launch the app before '
          'any test ran (FBSOpenApplicationErrorDomain, code 6: Busy): its '
          'tests run again, once, when the simulator has booted';

      String passedAgain([String app = 'craft_plugin_example']) =>
          'gate: ios: $app: its tests passed on the second run, the simulator '
          'having refused to launch the app on the first';

      const failed = [
        'gate: ios: craft_plugin_example failed',
        'gate: ios: FAILED',
        'gate: failed: ios',
      ];

      const stoppedBy = 'gate: stopped: ending the tool that is running.';

      const stopping =
          'gate: ios: interrupted: stopping as soon as the tool that is '
          'running has ended, and shutting down the simulator if the stage '
          'booted it';

      const stopped = [
        _ios,
        stoppedBy,
        stopping,
        'gate: ios: FAILED',
        'gate: failed: ios',
      ];

      setUp(() => machine.airState = 'Shutdown');

      /// A run of the stage in which the runs of `xcodebuild test` that
      /// [refused] counts, the first being 1, end as [refusal] says the
      /// simulator answered, and the others pass. A refusal leaves a result
      /// bundle, which the stage must take out before the run after it. Every
      /// run of `xcodebuild` is recorded in [bundlesFound] by whether a
      /// bundle stood where it was to write one. [onRun] is told which run it
      /// is, as it ends.
      Future<int> refusing(
        Set<int> refused, {
        ({String domain, int code}) refusal = busy,
        List<bool>? bundlesFound,
        int? Function(String command)? simctl,
        void Function(int run)? onRun,
        Stream<void>? interrupts,
      }) {
        var runs = 0;
        return run(
          ['ios'],
          repo.withSimulator('UDID-AIR'),
          simctl: simctl,
          interrupts: interrupts,
          exitCodeOf: (executable, arguments) {
            if (executable != 'xcodebuild' || arguments.first != 'test') {
              return 0;
            }
            final bundle = Directory(
              arguments[arguments.indexOf('-resultBundlePath') + 1],
            );
            bundlesFound?.add(bundle.existsSync());
            final refuse = refused.contains(++runs);
            machine.launchRefusal = refuse ? refusal : null;
            bundle.createSync(recursive: true);
            onRun?.call(runs);
            return refuse ? 65 : 0;
          },
        );
      }

      /// The runs of `xcodebuild test` and of the commands of `simctl` that
      /// boot the simulator, wait for it and shut it down, in order.
      List<String> launches() => [
        for (final command in ran())
          if (command.startsWith('xcodebuild test'))
            'xcodebuild test'
          else if (_bootsOrShutsDown.hasMatch(command))
            command,
      ];

      test('boots the simulator before the first run, waits until it has '
          'booted, runs the tests again, once, says so before and after, and '
          'shuts it down after the last', () async {
        repo.build();
        final found = <bool>[];
        expect(await refusing({1}, bundlesFound: found), 0);
        expect(said, [
          _ios,
          refusedOnce(),
          passedAgain(),
          'gate: ios: passed',
          'gate: passed',
        ]);
        expect(launches(), [
          boot,
          bootstatus,
          'xcodebuild test',
          bootstatus,
          'xcodebuild test',
          shutdown,
        ]);
        expect(found, [false, false], reason: 'the bundle of a run is gone');
        expect(
          {
            for (final command in [boot, bootstatus, shutdown, _listing])
              command: shell.timeouts[command],
          },
          {
            for (final command in [boot, bootstatus, shutdown, _listing])
              command: const Duration(minutes: 1),
          },
          reason: 'every wait for the simulator has a bound',
        );
      });

      test('boots the simulator once before the first run, which uses it as it '
          'stands, and shuts it down after the last', () async {
        repo.build();
        expect(await refusing({}), 0);
        expect(launches(), [boot, bootstatus, 'xcodebuild test', shutdown]);
        expect(said, [_ios, 'gate: ios: passed', 'gate: passed']);
      });

      test('boots the simulator before the build and the pub get of the '
          'first app, which load the machine, and shuts it down before the '
          'Swift 6 build', () async {
        repo.build();
        expect(await refusing({}), 0);
        final commands = ran();
        int at(String command) =>
            commands.indexWhere((each) => each.startsWith(command));
        expect(at(bootstatus), lessThan(at('flutter pub get')));
        expect(at(shutdown), lessThan(at('dart tool/package.dart')));
      });

      test(
        'boots no simulator on a run that is refused its simulator',
        () async {
          repo.build();
          expect(await run(['ios'], repo.withSimulator('NO-SUCH')), 1);
          expect(ran(), isNot(contains(boot)));
        },
      );

      test('leaves a simulator that was running as it was, and does not ask '
          'simctl to boot it, which it would call an error', () async {
        repo.build();
        machine.airState = 'Booted';
        expect(await refusing({1}), 0);
        expect(launches(), [
          bootstatus,
          'xcodebuild test',
          bootstatus,
          'xcodebuild test',
        ]);
        expect(said, contains(passedAgain()));
        expect(await refusing({}), 0);
        expect(launches(), [bootstatus, 'xcodebuild test']);
      });

      test('leaves a simulator that someone else was booting as it was: simctl '
          'refuses to boot it', () async {
        repo.build();
        machine.airState = 'Booting';
        expect(await refusing({}), 0);
        expect(launches(), [boot, bootstatus, 'xcodebuild test']);
      });

      test('boots a simulator that is shutting down, which simctl waits '
          'for', () async {
        repo.build();
        machine.airState = 'Shutting Down';
        expect(
          await refusing(
            {},
            simctl: (command) {
              if (machine.airState != 'Shutting Down') return null;
              machine.bootAir();
              return 0;
            },
          ),
          0,
        );
        expect(launches(), [boot, bootstatus, 'xcodebuild test', shutdown]);
      });

      test('boots the simulator again before a second run where it has been '
          'shut down meanwhile', () async {
        repo.build();
        expect(
          await refusing({
            1,
          }, onRun: (run) => run == 1 ? machine.airState = 'Shutdown' : null),
          0,
        );
        expect(launches(), [
          boot,
          bootstatus,
          'xcodebuild test',
          boot,
          bootstatus,
          'xcodebuild test',
          shutdown,
        ]);
      });

      test('leaves a simulator that someone else has shut down, and says '
          'nothing of it', () async {
        repo.build();
        expect(
          await refusing({}, onRun: (_) => machine.airState = 'Shutdown'),
          0,
        );
        expect(launches(), [boot, bootstatus, 'xcodebuild test']);
        expect(said, [_ios, 'gate: ios: passed', 'gate: passed']);
      });

      test('leaves a simulator that someone else has shut down and booted '
          'again: that boot is not the stage\'s', () async {
        repo.build();
        expect(
          await refusing(
            {},
            onRun: (_) => machine
              ..airState = 'Shutdown'
              ..bootAir(),
          ),
          0,
        );
        expect(launches(), [boot, bootstatus, 'xcodebuild test']);
      });

      test('leaves a simulator someone else booted between the runs of an app '
          'that was refused', () async {
        repo.build();
        expect(
          await refusing(
            {1},
            onRun: (run) => run == 1 ? machine.airState = 'Shutdown' : null,
            simctl: (command) {
              if (command == 'boot' && machine.airBoots == 2) {
                machine.bootAir();
                return 149;
              }
              return null;
            },
          ),
          0,
        );
        expect(launches(), [
          boot,
          bootstatus,
          'xcodebuild test',
          boot,
          bootstatus,
          'xcodebuild test',
        ]);
      });

      for (final (what, lose) in <(String, void Function(_Machine))>[
        ('once it has booted', (machine) => machine.lostListings = 2),
        ('when it has to shut down', (_) {}),
      ]) {
        test('shuts down the simulator it booted when simctl lists nothing '
            '$what', () async {
          repo.build();
          expect(
            await refusing(
              {},
              simctl: (command) {
                if (command == 'boot') lose(machine);
                return null;
              },
              onRun: (_) =>
                  what.startsWith('when') ? machine.lostListings = 2 : null,
            ),
            0,
          );
          expect(launches(), [boot, bootstatus, 'xcodebuild test', shutdown]);
        });
      }

      test('runs the tests of each app that was refused again once, and shuts '
          'the simulator down when the last has ended', () async {
        repo
          ..build()
          ..app('second')
          ..commit();
        expect(await refusing({1, 3}), 0);
        expect(launches(), [
          boot,
          bootstatus,
          'xcodebuild test',
          bootstatus,
          'xcodebuild test',
          'xcodebuild test',
          bootstatus,
          'xcodebuild test',
          shutdown,
        ]);
        expect(said.sublist(1, 5), [
          refusedOnce(),
          passedAgain(),
          refusedOnce('craft_plugin_second'),
          passedAgain('craft_plugin_second'),
        ]);
      });

      test('shuts the simulator down when the run ends in an error '
          'too', () async {
        repo.build();
        await expectLater(
          run(
            ['ios'],
            repo.withSimulator('UDID-AIR'),
            exitCodeOf: (executable, _) => executable == 'xcodebuild'
                ? throw const ProcessException('xcodebuild', [], 'not started')
                : 0,
          ),
          throwsA(isA<ProcessException>()),
        );
        expect(launches(), [boot, bootstatus, 'xcodebuild test', shutdown]);
      });

      test('shuts the simulator down after a run that fails, as after one '
          'that passes', () async {
        repo.build();
        expect(
          await run(
            ['ios'],
            repo.withSimulator('UDID-AIR'),
            exitCodeOf: (executable, _) => executable == 'xcodebuild' ? 65 : 0,
          ),
          1,
        );
        expect(launches(), [boot, bootstatus, 'xcodebuild test', shutdown]);
      });

      test('goes on without a simulator that will not boot, says so, and '
          'asks for it once, however many apps it refuses', () async {
        repo
          ..build()
          ..app('second')
          ..commit();
        expect(await refusing({1, 2}, simctl: (_) => 1), 1);
        expect(launches(), [
          boot,
          bootstatus,
          'xcodebuild test',
          'xcodebuild test',
        ]);
        expect(said, [
          _ios,
          'gate: ios: $bootstatus ended with exit 1: the tests run without it, '
              'and Xcode boots the simulator itself',
          for (final app in [
            'craft_plugin_example',
            'craft_plugin_second',
          ]) ...[
            refusedOnce(app),
            'gate: ios: $app: $bootstatus ended with exit 1, so the tests are '
                'not run again',
            'gate: ios: $app failed',
          ],
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
      });

      test('reads the error and not the sentence round it: a reworded '
          'reason is still the busy simulator', () async {
        repo.build();
        machine.launchReason = 'Springboard was not ready.';
        expect(await refusing({1}), 0);
        expect(said, contains(passedAgain()));
      });

      test('fails by name when the second run is refused too, and runs no '
          'third', () async {
        repo.build();
        expect(await refusing({1, 2, 3}), 1);
        expect(said, [
          _ios,
          refusedOnce(),
          'gate: ios: craft_plugin_example: the simulator refused to launch '
              'the app again on the second run, which is the last',
          ...failed,
        ]);
        expect(launches(), [
          boot,
          bootstatus,
          'xcodebuild test',
          bootstatus,
          'xcodebuild test',
          shutdown,
        ]);
      });

      test('says nothing of a refusal when the second run fails for another '
          'cause, and runs no third', () async {
        repo.build();
        var runs = 0;
        expect(
          await run(
            ['ios'],
            repo.withSimulator('UDID-AIR'),
            exitCodeOf: (executable, arguments) {
              if (executable != 'xcodebuild') return 0;
              machine.launchRefusal = ++runs == 1 ? busy : null;
              machine.ranSuites = runs == 1 ? [] : ['SomeTests'];
              return 65;
            },
          ),
          1,
        );
        expect(said, [_ios, refusedOnce(), ...failed]);
        expect(launches().where((each) => each.startsWith('xcodebuild')), [
          'xcodebuild test',
          'xcodebuild test',
        ]);
      });

      // Each a run that differs in one thing from one that runs again. The
      // words that say the simulator is busy stand in every one of them.
      final otherwise = <(String, ({String domain, int code}), void Function())>[
        ('a refusal of another code', (domain: busy.domain, code: 60), () {}),
        (
          'a refusal of another domain',
          (domain: 'FBSOpenApplicationServiceErrorDomain', code: 6),
          () {},
        ),
        (
          'a test of a suite that ran before the refusal',
          busy,
          () => machine.ranSuites = ['SomeTests'],
        ),
        (
          'a test in no suite that ran before the refusal',
          busy,
          () => machine.ranTests = ['aloneTest()'],
        ),
        (
          'a test that was skipped before the refusal',
          busy,
          () => machine.skippedSuites = ['SomeTests'],
        ),
        (
          'a second failure beside the refusal',
          busy,
          () => machine.launchFailures = 2,
        ),
        (
          'a refusal the list of tests does not hold',
          busy,
          () => machine.launchFailures = 0,
        ),
        (
          "a refusal's words in what the app printed",
          busy,
          () => machine.refusalPrinted = true,
        ),
        (
          "a refusal's words at the end of a sentence",
          (domain: 'FBSOpenApplicationServiceErrorDomain', code: 1),
          () => machine.launchReason =
              'Xcode has a Domain: FBSOpenApplicationErrorDomain\nCode: 6\n',
        ),
        (
          'a launch that did not fail',
          busy,
          () => machine.refusedLaunchFailed = false,
        ),
        (
          'an action log xcresulttool cannot read',
          busy,
          () => machine.actionLogRead = false,
        ),
        (
          'a list of tests xcresulttool cannot read',
          busy,
          () => machine.ranSuites = null,
        ),
        (
          'one case that is a test of the project',
          busy,
          () => machine
            ..launchFailures = 0
            ..ranTests = ['aloneTest()'],
        ),
      ];
      for (final (what, refusal, plant) in otherwise) {
        test('does not run the tests again for $what', () async {
          repo.build();
          plant();
          expect(await refusing({1}, refusal: refusal), 1);
          expect(said, [_ios, ...failed]);
          expect(launches(), [boot, bootstatus, 'xcodebuild test', shutdown]);
        });
      }

      for (final (what, left, atWork) in <(String, ToolEnding, String)>[
        ('has gone', const ToolGone(), ''),
        (
          'could not be ended',
          const ToolNotEnded(4242),
          ', and process 4242 may still be at work',
        ),
      ]) {
        /// `simctl` that answers each of its commands, and throws the
        /// time-out of `bootstatus` at its [call]th.
        int? Function(String) timingOutAt(int call) =>
            (command) =>
                command == 'bootstatus' &&
                    ran().where((each) => each == bootstatus).length == call
                ? throw ToolTimedOut('xcrun', const Duration(minutes: 1), left)
                : null;

        test(
          'fails by name, and runs no more, when the simulator has not '
          'booted at the bound for the second run and simctl $what',
          () async {
            repo.build();
            expect(await refusing({1}, simctl: timingOutAt(2)), 1);
            expect(said, [
              _ios,
              refusedOnce(),
              'gate: ios: craft_plugin_example: $bootstatus did not end within '
                  '60 seconds$atWork, so the tests are not run again',
              ...failed,
            ]);
            expect(launches(), [
              boot,
              bootstatus,
              'xcodebuild test',
              bootstatus,
              shutdown,
            ]);
          },
        );

        test('goes on, saying so, when the simulator has not booted at the '
            'bound before the first run and simctl $what', () async {
          repo.build();
          expect(await refusing({}, simctl: timingOutAt(1)), 0);
          expect(said, [
            _ios,
            'gate: ios: $bootstatus did not end within 60 seconds$atWork: the '
                'tests run without it, and Xcode boots the simulator itself',
            'gate: ios: passed',
            'gate: passed',
          ]);
          expect(launches(), [boot, bootstatus, 'xcodebuild test', shutdown]);
        });
      }

      test('does not ask again for a simulator that did not boot before the '
          'first run, and says it did not boot where it is refused', () async {
        repo.build();
        expect(await refusing({1}, simctl: (_) => 1), 1);
        expect(said, [
          _ios,
          'gate: ios: $bootstatus ended with exit 1: the tests run without it, '
              'and Xcode boots the simulator itself',
          refusedOnce(),
          'gate: ios: craft_plugin_example: $bootstatus ended with exit 1, so '
              'the tests are not run again',
          ...failed,
        ]);
        expect(launches(), [boot, bootstatus, 'xcodebuild test']);
      });

      group('when the run is stopped,', () {
        late StreamController<void> interrupts;
        setUp(() => interrupts = StreamController<void>.broadcast(sync: true));
        tearDown(() => unawaited(interrupts.close()));

        /// A run in which a stop comes while a command runs that starts with
        /// [during], at its [call]th. The tool ends with [code], null being
        /// what it would have ended with, and [does] is what it did before.
        /// [leaving], given, is what the shell's ending then answers: a tool
        /// the stop ended whose end stands unknown answers so.
        /// [gaveBack], given, first answers the commands of simctl the stage
        /// gives back: one that outlived its minute and the ask after it says
        /// so by throwing a [ToolTimedOut], as the shell waited for it does.
        Future<int> interrupted(
          String during, {
          int call = 1,
          int? code,
          void Function()? does,
          ToolEnding? leaving,
          int? Function(String command)? gaveBack,
        }) {
          int? hear(String command) {
            if (!command.startsWith(during) ||
                ran().where((each) => each.startsWith(during)).length != call) {
              return null;
            }
            shell.endingLeaves = leaving;
            interrupts.add(null);
            does?.call();
            return code;
          }

          return run(
            ['ios'],
            repo.withSimulator('UDID-AIR'),
            interrupts: interrupts.stream,
            simctl: (command) => gaveBack?.call(command) ?? hear(ran().last),
            exitCodeOf: (_, _) => hear(ran().last) ?? 0,
          );
        }

        /// Every command after the first that starts with [tool].
        List<String> after(String tool) => [
          ...ran().skipWhile((each) => !each.startsWith(tool)).skip(1),
        ];

        for (final (kind, make) in stopStreams) {
          test('from $kind, ends the tool that is running, says so, builds no '
              'more, and gives the simulator the stage booted back: the '
              'listing and the shutdown run to their end', () async {
            repo
              ..build()
              ..app('second')
              ..commit();
            unawaited(interrupts.close());
            interrupts = make();
            int? endingsAtTheStop;
            expect(
              await interrupted(
                'xcodebuild test',
                code: 75,
                does: () => endingsAtTheStop = shell.endings,
              ),
              1,
            );
            expect(
              endingsAtTheStop,
              1,
              reason: 'the test the stop came to was ended as it came',
            );
            expect(shell.endings, 1);
            expect(said, stopped);
            expect(after('xcodebuild test'), [_listing, shutdown]);
            expect(machine.airState, 'Shutdown');
            expect(
              interrupts.hasListener,
              isFalse,
              reason: 'the watch is ended',
            );
          });
        }

        // A tool may end well although Ctrl-C came: it reached the gate alone,
        // or as the tool was done.
        for (final tool in [
          'flutter pub get',
          'flutter build ios',
          'xcodebuild test',
        ]) {
          test('starts nothing after $tool, which ended well', () async {
            repo.build();
            expect(await interrupted(tool), 1);
            expect(said, stopped);
            expect(after(tool), [_listing, shutdown]);
            expect(
              questions().where((each) => each.contains('test-results')),
              isEmpty,
            );
          });
        }

        test('does not run the tests again after a run that was refused as it '
            'came', () async {
          repo.build();
          machine.launchRefusal = busy;
          expect(await interrupted('xcodebuild test', code: 65), 1);
          expect(said, stopped);
          expect(launches(), [boot, bootstatus, 'xcodebuild test', shutdown]);
        });

        test('does not run the tests again when it comes as the simulator is '
            'waited for', () async {
          repo.build();
          expect(
            await refusing(
              {1},
              interrupts: interrupts.stream,
              simctl: (command) {
                if (command != 'bootstatus' || ran().last != bootstatus) {
                  return null;
                }
                if (ran().where((each) => each == bootstatus).length == 2) {
                  interrupts.add(null);
                  return -2;
                }
                return null;
              },
            ),
            1,
          );
          expect(said, [_ios, refusedOnce(), ...stopped.skip(1)]);
          expect(launches(), [
            boot,
            bootstatus,
            'xcodebuild test',
            bootstatus,
            shutdown,
          ]);
        });

        test('shuts down a simulator that it was waiting for, and does not say '
            'that the tests run', () async {
          repo.build();
          expect(await interrupted(bootstatus, code: -2), 1);
          expect(said, stopped);
          expect(launches(), [boot, bootstatus, shutdown]);
          expect(ran().last, shutdown);
        });

        test('shuts down a simulator whose boot was asked for before simctl '
            'ended, and waits for nothing', () async {
          repo.build();
          for (final state in ['Booted', 'Booting']) {
            machine.airState = 'Shutdown';
            expect(
              await interrupted(
                boot,
                code: -2,
                does: () => machine
                  ..bootAir()
                  ..airState = state,
              ),
              1,
            );
            expect(said, stopped);
            expect(launches(), [boot, shutdown], reason: state);
            expect(machine.airState, 'Shutdown');
          }
        });

        test('asks again for a listing that it ended', () async {
          repo.build();
          expect(
            await interrupted(
              boot,
              code: -2,
              does: () => machine
                ..bootAir()
                ..lostListings = 1,
            ),
            1,
          );
          expect(launches(), [boot, shutdown]);
        });

        for (final (leaving, unknown, words) in <(ToolEnding, String, String)>[
          (
            const ToolNotEnded(4242),
            'it would not end',
            'process 4242 of the stopped tool did not end, so it may still '
                'be at work in the simulator',
          ),
          (
            const ToolStartUnanswered(),
            'its start never answered',
            'the start of the stopped tool did not answer, so what it '
                'started may be at work in the simulator unseen',
          ),
        ]) {
          test('leaves the simulator it booted as it stands, and keeps its '
              'lock, while the end of the tool the stop ended is not known, '
              'because $unknown, says so, and holds the next run out of the '
              'simulator', () async {
            repo.build();
            expect(
              await interrupted('xcodebuild test', code: 75, leaving: leaving),
              1,
            );
            expect(
              said,
              contains(
                'gate: ios: $words: the simulator UDID-AIR is left as it '
                'stands, and stays held until this program ends, as a hold '
                'does with a process killed outright',
              ),
            );
            expect(
              after('xcodebuild test'),
              isEmpty,
              reason: 'no simulator is shut down under a tool at work in it',
            );
            expect(machine.airState, 'Booted');
            expect(
              await lockFreeToAnother(
                File(p.join(repo.parents.path, 'simulator-UDID-AIR.lock')),
              ),
              isFalse,
              reason: 'the hold stands until this program ends',
            );
          });
        }

        test('gives the simulator lock back when the stop ended its tool and '
            'saw it gone, as it does on every other way out', () async {
          repo.build();
          expect(await interrupted('xcodebuild test', code: 75), 1);
          expect(
            await lockFreeToAnother(
              File(p.join(repo.parents.path, 'simulator-UDID-AIR.lock')),
            ),
            isTrue,
            reason:
                'a tool seen gone leaves nothing at work in the '
                'simulator',
          );
        });

        test('keeps its lock, and holds the next run out of the simulator, '
            'when the shutdown it gave back outlived its minute and the ask '
            'after it, and says that shutdown may still be at work', () async {
          repo.build();
          expect(
            await interrupted(
              'xcodebuild test',
              code: 75,
              gaveBack: (command) {
                if (command != 'shutdown') return null;
                throw ToolTimedOut(
                  'xcrun',
                  const Duration(minutes: 1),
                  const ToolNotEnded(4242),
                );
              },
            ),
            1,
          );
          expect(
            said,
            containsAllInOrder([
              'gate: ios: xcrun simctl shutdown UDID-AIR did not end within '
                  '60 seconds, and process 4242 may still be at work: the '
                  'stage booted that simulator, which may still be running',
              'gate: ios: process 4242 of the shutdown did not end, so it '
                  'may still be at work: the simulator UDID-AIR stays held '
                  'until this program ends, as a hold does with a process '
                  'killed outright',
            ]),
          );
          expect(after('xcodebuild test'), [
            _listing,
            shutdown,
          ], reason: 'a shutdown that would not end is not asked again');
          expect(
            await lockFreeToAnother(
              File(p.join(repo.parents.path, 'simulator-UDID-AIR.lock')),
            ),
            isFalse,
            reason: 'the shutdown the stage gave back may still be at work',
          );
        });

        test('gives the simulator lock back when the shutdown outlived its '
            'minute but ended to the ask that followed it', () async {
          repo.build();
          expect(
            await interrupted(
              'xcodebuild test',
              code: 75,
              gaveBack: (command) {
                if (command != 'shutdown') return null;
                throw ToolTimedOut(
                  'xcrun',
                  const Duration(minutes: 1),
                  const ToolGone(),
                );
              },
            ),
            1,
          );
          expect(
            said,
            contains(
              'gate: ios: xcrun simctl shutdown UDID-AIR did not end within '
              '60 seconds: the stage booted that simulator, which may '
              'still be running',
            ),
          );
          expect(
            said.where((line) => line.contains('stays held')),
            isEmpty,
            reason: 'nothing the stage started is left at work',
          );
          expect(
            await lockFreeToAnother(
              File(p.join(repo.parents.path, 'simulator-UDID-AIR.lock')),
            ),
            isTrue,
            reason:
                'a shutdown seen gone leaves nothing at work in the '
                'simulator',
          );
        });

        test('shuts down nothing where simctl ended before it had asked, or '
            'does not say what became of it, and says where it cannot '
            'tell that the simulator may still be running', () async {
          repo.build();
          expect(await interrupted(boot, code: -2), 1);
          expect(launches(), [boot]);
          expect(said, stopped);
          machine.airState = 'Booting';
          expect(await interrupted(boot, code: -2), 1);
          expect(launches(), [boot], reason: 'someone else was booting it');
          expect(said, stopped);
          machine.airState = 'Shutdown';
          expect(
            await interrupted(
              boot,
              code: -2,
              does: () => machine
                ..bootAir()
                ..lostListings = 2,
            ),
            1,
          );
          expect(launches(), [boot], reason: 'simctl lists nothing');
          expect(
            after(boot).where((command) => command == _listing),
            hasLength(2),
            reason: 'the listing is asked twice, as any is, and no more',
          );
          expect(said, [
            ...stopped.take(3),
            'gate: ios: $boot ended with exit -2, and simctl did not list the '
                'simulator on both sides of it: the stage may have booted '
                'that simulator, which may still be running',
            ...stopped.skip(3),
          ]);
        });

        test('does not touch a simulator that was running', () async {
          repo.build();
          machine.airState = 'Booted';
          expect(await interrupted('xcodebuild test', code: 75), 1);
          expect(launches(), [bootstatus, 'xcodebuild test']);
        });

        test('says so once, however often it is typed, and makes a shutdown '
            'that it ended once more', () async {
          repo.build();
          var typed = 0;
          Future<int> typing({required bool asked, bool always = false}) => run(
            ['ios'],
            repo.withSimulator('UDID-AIR'),
            interrupts: interrupts.stream,
            exitCodeOf: (executable, _) {
              if (executable == 'xcodebuild') interrupts.add(null);
              return 0;
            },
            simctl: (command) {
              if (command != 'shutdown' || typed > 0 && !always) return null;
              typed++;
              interrupts.add(null);
              if (asked) machine.airState = 'Shutting Down';
              return -2;
            },
          );

          expect(await typing(asked: false), 1);
          expect(said, stopped);
          final test = [boot, bootstatus, 'xcodebuild test'];
          expect(launches(), [...test, shutdown, shutdown]);

          typed = 0;
          expect(await typing(asked: true), 1);
          expect(said, stopped);
          expect(launches(), [...test, shutdown], reason: 'it had asked');

          typed = 0;
          machine.airState = 'Shutdown';
          expect(await typing(asked: false, always: true), 1);
          expect(said, [
            ...stopped.take(3),
            'gate: ios: $shutdown ended with exit -2: the stage booted that '
                'simulator, which may still be running',
            ...stopped.skip(3),
          ]);
          expect(launches(), [...test, shutdown, shutdown]);
        });

        test('is no longer watched when the stage ends in an error', () async {
          repo.build();
          await expectLater(
            refusing(
              {},
              interrupts: interrupts.stream,
              onRun: (_) =>
                  throw const ProcessException('xcodebuild', [], 'not started'),
            ),
            throwsA(isA<ProcessException>()),
          );
          expect(interrupts.hasListener, isFalse);
        });

        test('is watched by the run whole, from before its first command to '
            'after its last, and ended when the run ends', () async {
          repo.build();
          await run(
            ['ios'],
            repo.withSimulator('NO-SUCH'),
            interrupts: interrupts.stream,
          );
          expect(interrupts.hasListener, isFalse);
          final watched = <String, bool>{};
          await run(
            ['ios'],
            repo.withSimulator('UDID-AIR'),
            interrupts: interrupts.stream,
            simctl: (command) {
              watched[command] = interrupts.hasListener;
              return null;
            },
            exitCodeOf: (executable, arguments) {
              watched[arguments.first] = interrupts.hasListener;
              return 0;
            },
          );
          // The run itself hears its stops from its first command to its
          // last: none of the stage needs a watch of its own open for the
          // stop to be heard, and none holds the run open after it.
          expect(watched, {
            'swift-format': true,
            'boot': true,
            'bootstatus': true,
            'pub': true,
            'build': true,
            'test': true,
            'shutdown': true,
            'tool/package.dart': true,
          });
          expect(interrupts.hasListener, isFalse);
        });
      });

      test('shuts down, when the last app\'s tests have ended, a simulator '
          'whose boot simctl did not answer in time and made all the '
          'same', () async {
        repo.build();
        expect(
          await refusing(
            {},
            simctl: (command) {
              if (command != 'boot') return null;
              machine.bootAir();
              throw ToolTimedOut(
                'xcrun',
                const Duration(minutes: 1),
                const ToolGone(),
              );
            },
          ),
          0,
        );
        expect(launches(), [boot, bootstatus, 'xcodebuild test', shutdown]);
      });

      test('names a simulator it booted and could not shut down, which fails '
          'nothing and is not asked for again', () async {
        repo.build();
        expect(
          await refusing({}, simctl: (each) => each == 'shutdown' ? 1 : null),
          0,
        );
        expect(
          said,
          contains(
            'gate: ios: $shutdown ended with exit 1: the stage booted that '
            'simulator, which may still be running',
          ),
        );
        expect(launches().where((each) => each == shutdown), hasLength(1));
      });
    });

    group('holds the Xcode project of each app, which Xcode reads without a '
        'word of fault when a merge breaks it,', () {
      const project = 'example/ios/Runner.xcodeproj/project.pbxproj';

      /// The tests' folder in the tree, with [files] in it.
      void testsOnDisk(List<String> files) {
        for (final file in files) {
          repo.write('example/ios/RunnerTests/$file', 'import Testing\n');
        }
      }

      /// A failed run of the stage: it names [lines], in this order, before
      /// its own.
      Future<void> fails(List<String> lines) async {
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
        expect(said, [
          _ios,
          ...lines,
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
      }

      group('as to its tests:', () {
        /// What the stage says of the id [id], which the project lists
        /// twice: [kept] is what Xcode kept for it, and [dropped] what that
        /// leaves in no target.
        String twice(String id, String kept, {String? dropped}) =>
            'gate: ios: craft_plugin_example: $project lists the id $id '
            'twice, as two declarations of one id leave it: Xcode keeps one, '
            '$kept, and drops the other, '
            '${dropped == null ? 'of which nothing is left to name' : 'so no target builds $dropped'}'
            ': give each an id of its own';

        test('an id that stands twice in a list of the project fails the '
            'stage naming the id and the two files it stands for, the one '
            'Xcode kept and the one it dropped from every target', () async {
          repo.build();
          testsOnDisk(['Kept.swift', 'Dropped.swift', 'In/Deep.swift']);
          machine.project = xcodeProject(
            tests: ['Kept.swift'],
            listedTwice: ['Kept.swift'],
          );
          machine.declaredSuites['Kept.swift'] = ['KeptTests'];
          machine.ranSuites = ['KeptTests'];
          await fails([
            for (final id in ['F_Kept.swift', 'B_Kept.swift'])
              twice(
                id,
                'example/ios/RunnerTests/Kept.swift',
                dropped: 'example/ios/RunnerTests/Dropped.swift',
              ),
          ]);
        });

        test('an id that stands once in each of two lists fails it too, '
            'naming the file it dropped from the folder of the other '
            'list', () async {
          repo.build();
          testsOnDisk(['Kept.swift', 'Support.swift']);
          repo
            ..write('example/ios/Runner/Dropped.swift', 'import UIKit\n')
            ..write('example/ios/Other/Loose.swift', 'import UIKit\n');
          machine.project = xcodeProject(
            tests: ['Kept.swift', 'Support.swift'],
            listedInRunner: ['Kept.swift'],
          );
          await fails([
            twice(
              'F_Kept.swift',
              'example/ios/RunnerTests/Kept.swift',
              dropped: 'example/ios/Runner/Dropped.swift',
            ),
          ]);
        });

        test('an id listed twice with no file beside the one it keeps that '
            'no target builds names every such file there is', () async {
          repo.build();
          testsOnDisk(['Kept.swift']);
          repo
            ..write('example/ios/Other/Loose.swift', 'import UIKit\n')
            ..write('example/ios/Other/Second.swift', 'import UIKit\n');
          machine.project = xcodeProject(
            tests: ['Kept.swift'],
            listedInRunner: ['Kept.swift'],
          );
          await fails([
            twice(
              'F_Kept.swift',
              'example/ios/RunnerTests/Kept.swift',
              dropped:
                  'example/ios/Other/Loose.swift or '
                  'example/ios/Other/Second.swift',
            ),
          ]);
        });

        test('an id listed twice with no file on disk that no target builds '
            'fails it all the same', () async {
          repo.build();
          testsOnDisk(['Kept.swift']);
          machine.project = xcodeProject(
            tests: ['Kept.swift'],
            listedInRunner: ['Kept.swift'],
          );
          await fails([
            twice('F_Kept.swift', 'example/ios/RunnerTests/Kept.swift'),
          ]);
        });

        test('an id of no file that stands twice fails it, under what the '
            'project calls it', () async {
          repo.build();
          final project = xcodeProject();
          (project['objects']! as Map<String, Object?>)['ROOT'] = {
            'isa': 'PBXProject',
            'mainGroup': 'MAIN',
            'targets': ['T_Runner', 'T_Runner'],
          };
          machine.project = project;
          await fails([twice('T_Runner', 'Runner')]);
        });

        /// What the stage says of the file named [file], which holds tests
        /// no test target builds.
        String unbuilt(String file) =>
            'gate: ios: craft_plugin_example: example/ios/RunnerTests/$file '
            'holds tests and is built by no test target of $project, so no '
            'run of them is made: add it to the test target';

        test('a Swift file under a test target\'s folder that holds tests and '
            'no target builds fails the stage naming the file, and a support '
            'file that holds none does not', () async {
          repo.build();
          testsOnDisk(['Built.swift', 'Missing.swift', 'Support.swift']);
          machine.project = xcodeProject(tests: ['Built.swift']);
          machine.declaredSuites['Built.swift'] = ['BuiltTests'];
          machine.declaredSuites['Missing.swift'] = ['MissingTests'];
          machine.ranSuites = ['BuiltTests'];
          await fails([unbuilt('Missing.swift')]);
        });

        test('an unbuilt file whose only tests are an XCTest class inside a '
            'type or an extension is a file that holds tests, as it is where '
            'the class stands at file scope', () async {
          repo.build();
          testsOnDisk(['Built.swift', 'Missing.swift']);
          machine
            ..project = xcodeProject(tests: ['Built.swift'])
            ..declaredSuites = {
              'Built.swift': ['BuiltTests'],
            }
            ..declaredXCTestSuites = {
              'Missing.swift': ['Nested'],
            }
            ..declaredXCTestAt = {
              'Missing.swift': {'Nested': 2},
            }
            ..declaredSymbols = {
              'Missing.swift': [
                listedSymbol(
                  'Outer',
                  SwiftSymbol.extensionKind,
                  [listedClass('Nested', (1, 3))],
                  (0, 4),
                ),
              ],
            }
            ..ranSuites = ['BuiltTests'];
          await fails([unbuilt('Missing.swift')]);
        });

        test('a file the project lists and no target builds is no more '
            'built than one it does not list', () async {
          repo.build();
          testsOnDisk(['Built.swift', 'Listed.swift']);
          machine.project = xcodeProject(
            tests: ['Built.swift'],
            unbuilt: ['Listed.swift'],
          );
          machine.declaredSuites['Built.swift'] = ['BuiltTests'];
          machine.declaredSuites['Listed.swift'] = ['ListedTests'];
          machine.ranSuites = ['BuiltTests'];
          await fails([unbuilt('Listed.swift')]);
        });

        test('a file with tests in a folder of the test target\'s folder, '
            'and one only the app\'s own target builds, are built by no test '
            'target', () async {
          repo.build();
          testsOnDisk(['Built.swift', 'In/Deep.swift', 'InApp.swift']);
          machine.project = xcodeProject(
            tests: ['Built.swift'],
            builtByApp: ['InApp.swift'],
          );
          machine.declaredSuites = {
            'Built.swift': ['BuiltTests'],
            'Deep.swift': ['DeepTests'],
            'InApp.swift': ['InAppTests'],
          };
          machine.ranSuites = ['BuiltTests'];
          await fails([unbuilt('In/Deep.swift'), unbuilt('InApp.swift')]);
        });

        test('the one test file of a target that has dropped out of it is '
            'named, by the group of the target\'s name', () async {
          repo.build();
          testsOnDisk(['Only.swift']);
          machine.project = xcodeProject(testTarget: true);
          machine.declaredSuites['Only.swift'] = ['OnlyTests'];
          await fails([unbuilt('Only.swift')]);
        });

        test('a Swift file outside every test target\'s folder is none of '
            'theirs', () async {
          repo.build();
          repo.write('example/ios/Other/Loose.swift', 'import Testing\n');
          testsOnDisk(['Built.swift']);
          machine.project = xcodeProject(tests: ['Built.swift']);
          machine.declaredSuites['Loose.swift'] = ['LooseTests'];
          expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
        });

        test('a test that stands in no suite, in a file no target builds, is '
            'a test', () async {
          repo.build();
          testsOnDisk(['Built.swift', 'Free.swift']);
          machine.project = xcodeProject(tests: ['Built.swift']);
          machine.listed['Free.swift'] = [
            {'id': 'free()', 'children': <Object?>[]},
          ];
          await fails([unbuilt('Free.swift')]);
        });

        /// What the stage says of the [kind] named [name], which [file]
        /// declares and the run did not report.
        String notRun(String kind, String name, String file) =>
            'gate: ios: craft_plugin_example: the $kind $name, declared in '
            'example/ios/RunnerTests/$file and built by a test target, did '
            'not run: the run reports no test of it that ran';

        test('a suite a test target builds and the run did not report fails '
            'the stage naming the suite and the file, whether the run left '
            'it out or only skipped its tests', () async {
          for (final skipped in [false, true]) {
            said.clear();
            repo.build();
            testsOnDisk(['Ran.swift', 'Left.swift']);
            machine
              ..project = xcodeProject(tests: ['Ran.swift', 'Left.swift'])
              ..declaredSuites = {
                'Ran.swift': ['RanTests'],
                'Left.swift': ['LeftTests'],
              }
              ..ranSuites = ['RanTests']
              ..skippedSuites = [if (skipped) 'LeftTests'];
            await fails([notRun('suite', 'LeftTests', 'Left.swift')]);
          }
        });

        /// What the stage says of the XCTest class [name] of Nested.swift.
        String refused(String name) =>
            'gate: ios: craft_plugin_example: the XCTest class $name, '
            'declared in example/ios/RunnerTests/Nested.swift, stands '
            'inside a type or an extension, which a run names by its '
            'runtime name, so no test of it can be matched to what the run '
            'reports: declare it at file scope';

        /// What the stage says of the listed test [id], which no file of the
        /// test targets declares.
        String foreign(String id) =>
            'gate: ios: craft_plugin_example: the test $id, listed by the '
            'result bundle of the run, is declared in no Swift file its test '
            'targets build: what ran there is another build, and its passing '
            'says nothing of this tree';

        /// What the stage says of the result of the run whose suite is a
        /// runtime name that the demangler reads as [name], and which [file]
        /// of the tree declares where one does.
        String inRun(String name, [String? file]) =>
            'gate: ios: craft_plugin_example: the run names $name by its '
            'runtime name: an XCTest class nested in a type or an extension'
            '${file == null ? '' : ', declared in example/ios/RunnerTests/$file'}'
            ', which the gate refuses; declare it at file scope';

        int demanglings() => questions()
            .where((each) => each.startsWith('xcrun swift-demangle '))
            .length;

        test('an XCTest class inside a type or an extension is refused by '
            'name, with its file, and again by what the run names it, the '
            'demangler asked once', () async {
          repo.build();
          testsOnDisk(['Nested.swift', 'Kept.swift']);
          machine
            ..project = xcodeProject(tests: ['Nested.swift', 'Kept.swift'])
            ..declaredXCTestSuites = {
              'Nested.swift': ['Nested', 'InType'],
              'Kept.swift': ['Kept'],
            }
            ..declaredXCTestAt = {
              'Nested.swift': {'Nested': 2, 'InType': 7},
            }
            ..declaredSymbols = {
              'Nested.swift': [
                listedSymbol(
                  'Outer',
                  SwiftSymbol.extensionKind,
                  [listedClass('Nested', (1, 3))],
                  (0, 4),
                ),
                listedSymbol(
                  'Holds',
                  SwiftSymbol.enumKind,
                  [listedClass('InType', (6, 8))],
                  (5, 9),
                ),
              ],
              'Kept.swift': [listedClass('Kept')],
            }
            ..demangled = {
              '_TtCO10RunnerTests5Outer6Nested': 'RunnerTests.Outer.Nested',
              '_TtCO10RunnerTests5Holds6InType': 'RunnerTests.Holds.InType',
            }
            ..ranSuites = ['Kept']
            ..ranTests = [
              '_TtCO10RunnerTests5Outer6Nested/aTest()',
              '_TtCO10RunnerTests5Holds6InType/aTest()',
            ];
          await fails([
            refused('Outer/Nested'),
            refused('Holds/InType'),
            inRun('RunnerTests.Outer.Nested', 'Nested.swift'),
            inRun('RunnerTests.Holds.InType', 'Nested.swift'),
          ]);
          expect(demanglings(), 1);
        });

        test('a nested XCTest subclass that declares no test of its own is '
            'refused by its run result, which names the file that declares '
            'the class, as one no file declares names none, and a result no '
            'demangler reads is still warned of', () async {
          repo.build();
          testsOnDisk(['Sub.swift']);
          machine
            ..project = xcodeProject(tests: ['Sub.swift'])
            ..declaredSymbols = {
              'Sub.swift': [
                listedSymbol(
                  'Outer',
                  SwiftSymbol.enumKind,
                  [listedClass('Sub', (1, 1))],
                  (0, 2),
                ),
              ],
            }
            ..demangled = {
              '_TtCO10RunnerTests5Outer3Sub': 'RunnerTests.Outer.Sub',
              '_TtCO10RunnerTests5Outer4Gone': 'RunnerTests.Outer.Gone',
            }
            ..ranSuites = []
            ..ranTests = [
              '_TtCO10RunnerTests5Outer3Sub/aTest()',
              '_TtCO10RunnerTests5Outer3Sub/bTest()',
              '_TtCO10RunnerTests5Outer4Gone/aTest()',
              'Elsewhere/aTest()',
            ];
          await fails([
            inRun('RunnerTests.Outer.Sub', 'Sub.swift'),
            inRun('RunnerTests.Outer.Gone'),
            foreign('Elsewhere/aTest()'),
          ]);
          expect(demanglings(), 1);
        });

        test(
          'the same nested class of two modules is refused in the run '
          'under each full name, with the file of the target of that '
          'module, and one of a module no target builds names none',
          () async {
            repo.build();
            testsOnDisk(['Nested.swift', 'Other.swift']);
            final project = xcodeProject(tests: ['Nested.swift']);
            (project['objects']! as Map<String, Object?>)
              ..['F_Other.swift'] = {
                'isa': 'PBXFileReference',
                'lastKnownFileType': 'sourcecode.swift',
                'path': 'Other.swift',
                'sourceTree': '<group>',
              }
              ..['B_Other.swift'] = {
                'isa': 'PBXBuildFile',
                'fileRef': 'F_Other.swift',
              }
              ..['P_Other'] = {
                'isa': 'PBXSourcesBuildPhase',
                'files': ['B_Other.swift'],
              }
              ..['T_Other'] = {
                'isa': 'PBXNativeTarget',
                'name': 'OtherTests',
                'productType': 'com.apple.product-type.bundle.unit-test',
                'buildPhases': ['P_Other'],
              };
            final objects = project['objects']! as Map<String, Object?>;
            (objects['G_RunnerTests']! as Map<String, Object?>)['children'] = [
              'F_Nested.swift',
              'F_Other.swift',
            ];
            (objects['ROOT']! as Map<String, Object?>)['targets'] = [
              'T_Runner',
              'T_Tests',
              'T_Other',
            ];
            Object extension(String name, int at) => listedSymbol(
              'Outer',
              SwiftSymbol.extensionKind,
              [listedClass(name, (at + 1, at + 3))],
              (at, at + 4),
            );
            machine
              ..project = project
              ..declaredSymbols = {
                'Nested.swift': [extension('Nested', 0)],
                'Other.swift': [extension('Nested', 0)],
              }
              ..demangled = {
                '_TtCO10RunnerTests5Outer6Nested': 'RunnerTests.Outer.Nested',
                '_TtCO10OtherTests5Outer6Nested': 'OtherTests.Outer.Nested',
                '_TtCO5Third5Outer6Nested': 'Third.Outer.Nested',
              }
              ..ranSuites = []
              ..ranTests = [
                '_TtCO10RunnerTests5Outer6Nested/aTest()',
                '_TtCO10OtherTests5Outer6Nested/aTest()',
                '_TtCO5Third5Outer6Nested/aTest()',
              ];
            await fails([
              inRun('RunnerTests.Outer.Nested', 'Nested.swift'),
              inRun('OtherTests.Outer.Nested', 'Other.swift'),
              inRun('Third.Outer.Nested'),
            ]);
            expect(demanglings(), 1);
          },
        );

        test('a nested class that holds no test is not refused beside a '
            'class of its name at file scope, whose suite is held to the '
            'run as ever', () async {
          repo.build();
          testsOnDisk(['Same.swift']);
          machine
            ..project = xcodeProject(tests: ['Same.swift'])
            ..declaredXCTestSuites = {
              'Same.swift': ['Same'],
            }
            ..declaredXCTestAt = {
              'Same.swift': {'Same': 2},
            }
            ..declaredSymbols = {
              'Same.swift': [
                listedClass('Same', (1, 3)),
                listedSymbol(
                  'Outer',
                  SwiftSymbol.enumKind,
                  [listedClass('Same', (5, 5))],
                  (4, 6),
                ),
              ],
            }
            ..ranSuites = ['Same'];
          expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
          expect(demanglings(), 0);
          said.clear();
          machine.ranSuites = [];
          await fails([notRun('suite', 'Same', 'Same.swift')]);
        });

        test('a suite in another, one of a name another has too, and a test '
            'in no suite are each held by the name a run has for it', () async {
          repo.build();
          testsOnDisk(['One.swift', 'Two.swift']);
          Object? item(String id, [List<Object?> children = const []]) => {
            'id': id,
            'children': children,
          };
          machine
            ..project = xcodeProject(tests: ['One.swift', 'Two.swift'])
            ..listed = {
              'One.swift': [
                item('Outer', [
                  item('Outer/Inner', [item('Outer/Inner/aTest()')]),
                ]),
                item('Shared', [item('Shared/aTest()')]),
                item('ran()'),
              ],
              'Two.swift': [
                item('Other', [
                  item('Other/Inner', [item('Other/Inner/aTest()')]),
                ]),
                // A suite of the same name, private to its file, or the part
                // of it that another file adds.
                item('Shared', [item('Shared/anotherTest(of:)')]),
                item('free()'),
                item('Empty'),
              ],
            }
            ..ranSuites = ['Outer/Inner', 'Shared']
            ..ranTests = ['ran()'];
          await fails([
            notRun('suite', 'Other/Inner', 'Two.swift'),
            notRun('suite', 'Shared', 'Two.swift'),
            notRun('test', 'free()', 'Two.swift'),
          ]);
        });

        test('a suite of a folder the target takes whole is held as one of a '
            'file it lists, and a file it leaves out of the folder is built '
            'by no target', () async {
          repo.build();
          testsOnDisk(['Whole.swift', 'Out.swift']);
          final project = xcodeProject(testTarget: true);
          (project['objects']! as Map<String, Object?>)
            ..['G_RunnerTests'] = {
              'isa': 'PBXFileSystemSynchronizedRootGroup',
              'path': 'RunnerTests',
              'sourceTree': '<group>',
              'exceptions': ['E_Tests'],
            }
            ..['E_Tests'] = {
              'isa': 'PBXFileSystemSynchronizedBuildFileExceptionSet',
              'membershipExceptions': ['Out.swift'],
              'target': 'T_Tests',
            }
            ..['T_Tests'] = {
              'isa': 'PBXNativeTarget',
              'name': 'RunnerTests',
              'productType': 'com.apple.product-type.bundle.unit-test',
              'buildPhases': ['P_Tests'],
              'fileSystemSynchronizedGroups': ['G_RunnerTests'],
            };
          machine
            ..project = project
            ..declaredSuites = {
              'Whole.swift': ['WholeTests'],
              'Out.swift': ['OutTests'],
            };
          await fails([
            unbuilt('Out.swift'),
            notRun('suite', 'WholeTests', 'Whole.swift'),
          ]);
        });

        test('a run that reports every suite the tests declare passes, and '
            'asks xcresulttool for the tests', () async {
          repo.build();
          testsOnDisk(['Ran.swift', 'Support.swift']);
          machine
            ..project = xcodeProject(tests: ['Ran.swift', 'Support.swift'])
            ..declaredSuites = {
              'Ran.swift': ['RanTests'],
            }
            ..ranSuites = ['RanTests'];
          expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
          expect(
            questions(),
            contains(
              'xcrun xcresulttool get test-results tests --schema-version '
              '0.1.0 --path ${p.join(repo.root.path, 'example', 'build', 'ios', 'craft-gate-tests.xcresult')} '
              '--compact',
            ),
          );
        });

        test('a result bundle that lists no tests xcresulttool can read and '
            'a project plutil cannot read each fail the stage by name, never '
            'pass', () async {
          repo.build();
          testsOnDisk(['Ran.swift']);
          machine
            ..project = xcodeProject(tests: ['Ran.swift'])
            ..declaredSuites = {
              'Ran.swift': ['RanTests'],
            }
            ..ranSuites = null;
          await fails([
            'gate: ios: craft_plugin_example: its result bundle holds no list '
                'of tests xcresulttool can read, so which suites ran is not '
                'known',
          ]);
          said.clear();
          machine.project = null;
          await fails([
            'gate: ios: craft_plugin_example: plutil cannot read $project, so '
                'which files its targets build and which packages it '
                'references are not known',
            'gate: ios: craft_plugin_example: plutil cannot read $project, so '
                'the suites its test targets build are not known',
          ]);
        });

        test('a file that no target builds, and one that a test target '
            'builds, whose tests the language server does not list each fail '
            'the stage by name', () async {
          const unlisted =
              'xcrun sourcekit-lsp said what no language server says: its '
              'textDocument/tests of';
          repo.build();
          testsOnDisk(['Built.swift', 'Missing.swift']);
          machine
            ..project = xcodeProject(tests: ['Built.swift'])
            ..listed = {'Missing.swift': 'none'};
          await fails([
            'gate: ios: craft_plugin_example: no test target builds '
                'example/ios/RunnerTests/Missing.swift, and whether any holds '
                'tests is not known: $unlisted Missing.swift answered no list '
                'of tests',
          ]);
          said.clear();
          machine.listed = {'Built.swift': 'none'};
          await fails([
            'gate: ios: craft_plugin_example: the suites its test targets '
                'build are not known: $unlisted Built.swift answered no list '
                'of tests',
          ]);
        });

        test('a project plutil cannot read once the app has been built holds '
            'no suite', () async {
          repo.build();
          machine.project = null;
          final gate = await asked(repo.withParents);
          final app = gate.packages.singleWhere(
            (package) => package.name == 'craft_plugin_example',
          );
          expect(await suitesRan(gate, app, () async => null), isFalse);
          expect(said, [
            'gate: ios: craft_plugin_example: plutil cannot read $project, so '
                'the suites its test targets build are not known',
          ]);
        });

        test('a language server that offers no list of a file\'s tests, or '
            'one the gate does not read, fails the stage by name, as to the '
            'files no target builds and as to the suites built', () async {
          for (final version in [null, 3]) {
            said.clear();
            repo.build();
            testsOnDisk(['Built.swift', 'Missing.swift', 'Other.swift']);
            machine
              ..project = xcodeProject(tests: ['Built.swift'])
              ..ranSuites = []
              ..listingVersion = version;
            await fails([
              'gate: ios: craft_plugin_example: no test target builds '
                  'example/ios/RunnerTests/Missing.swift, '
                  'example/ios/RunnerTests/Other.swift, and whether any holds '
                  'tests is not known: $_noListing',
              'gate: ios: craft_plugin_example: the suites its test targets '
                  'build are not known: $_noListing',
            ]);
          }
        });
      });

      group('as to the packages beside a plugin, which its example reaches '
          'through the project\'s own references:', () {
        const linked = 'Flutter/ephemeral/Packages/.packages';

        /// Makes the example the example of the plugin, whose manifest names
        /// [siblings] beside its folder, and holds [packages].
        void exampleOfPlugin(
          List<String> siblings,
          List<LinkedPackage> packages,
        ) {
          repo.write(
            'example/pubspec.yaml',
            'name: craft_plugin_example\n'
                'publish_to: none\n'
                'dependencies:\n'
                '  flutter:\n'
                '    sdk: flutter\n'
                '  craft_plugin:\n'
                '    path: ../\n',
          );
          machine.manifestDependencies = [
            for (final sibling in siblings)
              {
                'fileSystem': [
                  {'path': p.join(repo.root.path, 'ios', sibling)},
                ],
              },
          ];
          machine.project = xcodeProject(packages: packages);
        }

        String missing(String name, String fault) =>
            'gate: ios: craft_plugin_example: $project $fault for $name, a '
            'package the manifest of craft_plugin names beside its own '
            'folder: Flutter writes the plugin\'s own package into the '
            'example\'s project at ../../ios/craft_plugin, so read from '
            'there ../$name is a folder that does not exist, and Xcode '
            'needs the folder at $linked/$name as a local package of its own';

        test('an example whose project references each sibling, in the '
            'main group, as a folder no build phase takes in, passes, and '
            'SwiftPM is asked for the manifest, with the built parents in '
            'its environment', () async {
          repo.build();
          exampleOfPlugin(
            ['dart_craft', 'FlutterFramework'],
            [LinkedPackage('dart_craft'), LinkedPackage('FlutterFramework')],
          );
          expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
          final read = shell.captured.firstWhere(
            (each) => each.command.startsWith(
              'swift package --package-path ${p.join(repo.root.path, 'ios', 'craft_plugin')} ',
            ),
          );
          expect(read.environment, repo.withParents);
          // What SwiftPM keeps of the read is in the app's build folder, and
          // gone again.
          final scratch = p.join(
            repo.root.path,
            'example',
            'build',
            'ios',
            'siblings',
          );
          expect(
            read.command,
            contains(
              ' --scratch-path ${p.join(scratch, 'craft_plugin', 'manifest')} ',
            ),
          );
          expect(Directory(scratch).existsSync(), isFalse);
        });

        test('a sibling the project has no reference to fails the stage '
            'naming the app and the sibling', () async {
          repo.build();
          exampleOfPlugin(
            ['dart_craft', 'FlutterFramework'],
            [LinkedPackage('FlutterFramework')],
          );
          await fails([
            missing(
              'dart_craft',
              'has no reference that its groups place at $linked/dart_craft',
            ),
          ]);
        });

        test('a reference in the wrong group, one at the wrong path, one that '
            'is no folder and one a build phase takes in each fail the '
            'stage', () async {
          for (final (package, fault) in [
            (
              LinkedPackage('dart_craft', group: 'Other'),
              'has no reference that its groups place at $linked/dart_craft '
                  '(it places references named dart_craft at '
                  'Other/$linked/dart_craft)',
            ),
            (
              LinkedPackage('dart_craft', path: '../dart_craft'),
              'has no reference that its groups place at $linked/dart_craft '
                  '(it places references named dart_craft at ../dart_craft)',
            ),
            (
              LinkedPackage('dart_craft', type: 'folder'),
              'holds a reference at $linked/dart_craft that is no folder '
                  'reference (a folder is a reference of the file type '
                  'wrapper)',
            ),
            (
              LinkedPackage('dart_craft', inPhase: true),
              'holds a folder reference at $linked/dart_craft that a build '
                  'phase takes in as a file',
            ),
          ]) {
            said.clear();
            repo.build();
            exampleOfPlugin(['dart_craft'], [package]);
            await fails([missing('dart_craft', fault)]);
          }
        });

        test('a second reference that a build phase takes in fails the stage '
            'beside one it does not', () async {
          repo.build();
          exampleOfPlugin(
            ['dart_craft'],
            [
              LinkedPackage('dart_craft', id: 'One'),
              LinkedPackage('dart_craft', id: 'Two', inPhase: true),
            ],
          );
          await fails([
            missing(
              'dart_craft',
              'holds a folder reference at $linked/dart_craft that a build '
                  'phase takes in as a file',
            ),
          ]);
        });

        test(
          'an app that is no plugin\'s example, and a plugin with no '
          'sibling, pass untouched: no manifest is read for the first',
          () async {
            repo.build();
            machine.project = xcodeProject();
            machine.manifestDependencies = [
              {
                'fileSystem': [
                  {'path': p.join(repo.root.path, 'ios', 'dart_craft')},
                ],
              },
            ];
            expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
            expect([
              for (final each in shell.captured)
                if (each.command.contains(
                  p.join('example', 'build', 'ios', 'siblings'),
                ))
                  each.command,
            ], isEmpty);
            said.clear();
            exampleOfPlugin([], []);
            machine.manifestDependencies = [
              {
                'fileSystem': [
                  {'path': p.join(repo.root.path, 'elsewhere', 'package')},
                ],
              },
              {'sourceControl': <Object>[]},
            ];
            expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
          },
        );

        test(
          'an app is a plugin\'s example where Flutter takes it for one: in '
          'a folder whose name ends in example, directly inside the plugin, '
          'which has a folder named example, and taking the plugin',
          () async {
            void app(String folder, {bool takesPlugin = true}) {
              repo.app(folder);
              if (takesPlugin) {
                File(p.join(repo.root.path, folder, 'pubspec.yaml'))
                    .writeAsStringSync(
                      '  craft_plugin:\n    path: ../\n',
                      mode: FileMode.append,
                    );
              }
            }

            Future<Set<String>> examples() async {
              final gate = await asked(repo.withParents);
              return {
                for (final package in gate.packages)
                  if (pluginExampleOf(gate, package) != null)
                    p.relative(package.directory.path, from: repo.root.path),
              };
            }

            app('example');
            app('second_example');
            app('bench');
            app('plain_example', takesPlugin: false);
            app('nested/example');
            expect(await examples(), {'example', 'second_example'});
            Directory(p.join(repo.root.path, 'example'))
                .renameSync(p.join(repo.root.path, 'renamed'));
            expect(await examples(), isEmpty);
          },
        );

        test('a manifest SwiftPM cannot read fails the stage by name, and '
            'never passes', () async {
          repo.build();
          exampleOfPlugin(['dart_craft'], [LinkedPackage('dart_craft')]);
          machine.swiftPmAnswers = false;
          expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
          expect(
            said,
            contains(
              'gate: ios: craft_plugin_example: SwiftPM could not read the '
              'manifest of ios/craft_plugin, so the packages beside it that '
              'the example must reference are not known: swift package '
              'dump-package names why',
            ),
          );
        });

        test('a manifest that lists no dependencies, which SwiftPM always '
            'does, fails the stage by name', () async {
          repo.build();
          exampleOfPlugin([], []);
          machine.manifestDependencies = null;
          expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
          expect(
            said,
            contains(
              'gate: ios: craft_plugin_example: SwiftPM could not read the '
              'manifest of ios/craft_plugin, so the packages beside it that '
              'the example must reference are not known: swift package '
              'dump-package names why',
            ),
          );
        });
      });
    });

    group('the derived data of a build, which a parent\'s headers leave '
        'modules in,', () {
      const otherCommit = '1e718c5a566d0123456789abcdef0123456789ab';
      const otherShort = '1e718c5a566d';

      /// Points the repository at the parent of [commit], built.
      void movePin(String commit) {
        repo.write(
          parentFile,
          'craftbridge:\n'
          '  repository: https://github.com/ChristopherLinnett/craftbridge\n'
          '  commit: $commit\n'
          '  version: 0.1.0\n',
        );
        Directory(p.join(repo.parents.path, commit.substring(0, 12)))
            .createSync(recursive: true);
      }

      /// The folder `xcodebuild test` of the last run was told to build in.
      String builtIn() {
        final words = shell.ran
            .firstWhere((each) => each.command.startsWith('xcodebuild test'))
            .command
            .split(' ');
        return words[words.indexOf('-derivedDataPath') + 1];
      }

      /// A file in the folder Xcode builds in for [short], as the build of
      /// that pin left it: a module cache the other pin must never read.
      File module(String short) =>
          File(p.join(derivedData(short), 'ModuleCache.noindex', 'FFI.pcm'));

      test('are one folder of the app\'s build folder for each pin, named by '
          'the first twelve characters of its commit', () async {
        repo.build();
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
        expect(builtIn(), derivedData(pinnedShort));
        expect(
          p.isWithin(p.join(repo.root.path, 'example', 'build'), builtIn()),
          isTrue,
          reason: 'it is among the folders the repository ignores',
        );
        movePin(otherCommit);
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
        expect(builtIn(), derivedData(otherShort));
        expect(builtIn(), isNot(derivedData(pinnedShort)));
      });

      test('keep what the build of one pin made out of the build of another, '
          'which a move of the pin and a move back leave as it was', () async {
        repo.build();
        module(pinnedShort)
          ..createSync(recursive: true)
          ..writeAsStringSync('built from the headers of the first parent');
        movePin(otherCommit);
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
        expect(
          module(otherShort).existsSync(),
          isFalse,
          reason: 'the second pin starts from nothing of the first',
        );
        module(otherShort)
          ..createSync(recursive: true)
          ..writeAsStringSync('built from the headers of the second parent');
        movePin(pinnedCommit);
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
        expect(
          module(pinnedShort).readAsStringSync(),
          'built from the headers of the first parent',
        );
        expect(
          module(otherShort).readAsStringSync(),
          'built from the headers of the second parent',
        );
      });

      test('are taken out by nothing the stage does, and nothing outside the '
          'app\'s build folder goes: every file of the tree and of a folder '
          'beside it that is no build folder is as it was', () async {
        repo.build();
        final beside = Directory.systemTemp.createTempSync(
          'craft-gate-beside-',
        );
        addTearDown(() => beside.deleteSync(recursive: true));
        File(p.join(beside.path, 'DerivedData', 'Runner-x', 'Info.plist'))
          ..createSync(recursive: true)
          ..writeAsStringSync('another checkout\'s');
        module(otherShort)
          ..createSync(recursive: true)
          ..writeAsStringSync('another pin\'s');

        /// Every file of the tree and of the folder beside it that lies in
        /// no build folder and outside git's own, with its bytes.
        Map<String, String> outsideBuildFolders() => {
          for (final root in [repo.root, beside])
            for (final entity in root.listSync(
              recursive: true,
              followLinks: false,
            ))
              if (entity is File &&
                  !p.split(entity.path).contains('build') &&
                  !p.split(entity.path).contains('.git'))
                entity.path: entity.readAsBytesSync().toString(),
        };
        final outside = outsideBuildFolders();
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
        expect(outsideBuildFolders(), outside);
        expect(module(otherShort).existsSync(), isTrue);
      });
    });

    group('what Xcode records of the packages it resolved', () {
      const workspaces = [
        'example/ios/Runner.xcworkspace',
        'example/ios/Runner.xcodeproj/project.xcworkspace',
      ];
      String resolvedIn(String workspace) =>
          '$workspace/xcshareddata/swiftpm/Package.resolved';
      File resolvedFile(String workspace) =>
          File(p.join(repo.root.path, resolvedIn(workspace)));

      /// A build that writes both files, as Xcode does for a released parent,
      /// and ends with [code].
      int Function(String, List<String>) writingBoth(int code) =>
          (executable, _) {
            if (executable != 'xcodebuild') return 0;
            for (final workspace in workspaces) {
              repo.write(resolvedIn(workspace), '{"written": "by Xcode"}\n');
            }
            return code;
          };

      for (final (ending, code, exit) in [('passes', 0, 0), ('fails', 65, 1)]) {
        test('goes again when the build $ending', () async {
          repo.build();
          expect(
            await run(
              ['ios'],
              repo.withSimulator('UDID-AIR'),
              exitCodeOf: writingBoth(code),
            ),
            exit,
          );
          for (final workspace in workspaces) {
            expect(
              resolvedFile(workspace).existsSync(),
              isFalse,
              reason: workspace,
            );
          }
        });
      }

      test('stays where it stood before the stage', () async {
        repo
          ..build()
          ..write(resolvedIn(workspaces.first), '{"held": "by the tree"}\n');
        expect(
          await run(
            ['ios'],
            repo.withSimulator('UDID-AIR'),
            exitCodeOf: (executable, _) {
              if (executable == 'xcodebuild') {
                repo
                  ..write(resolvedIn(workspaces.first), '{"moved": "here"}\n')
                  ..write(resolvedIn(workspaces.last), '{"new": "here"}\n');
              }
              return 0;
            },
          ),
          0,
        );
        expect(
          resolvedFile(workspaces.first).readAsStringSync(),
          '{"moved": "here"}\n',
        );
        expect(resolvedFile(workspaces.last).existsSync(), isFalse);
      });

      test('fails the stage, by name, where it cannot be taken out', () async {
        repo.build();
        final file = resolvedFile(workspaces.first);
        // A file in a folder that cannot be written to cannot be deleted.
        addTearDown(() => Process.runSync('chmod', ['755', file.parent.path]));
        expect(
          await run(
            ['ios'],
            repo.withSimulator('UDID-AIR'),
            exitCodeOf: (executable, _) {
              if (executable == 'xcodebuild') {
                repo.write(resolvedIn(workspaces.first), '{}\n');
                Process.runSync('chmod', ['555', file.parent.path]);
              }
              return 0;
            },
          ),
          1,
        );
        expect(
          said,
          contains(
            startsWith(
              'gate: ios: ${file.path}, which Xcode wrote, could not be taken '
              'out: ',
            ),
          ),
        );
        expect(said, contains('gate: ios: FAILED'));
      });
    });

    test('fails, and starts no xcodebuild, when Flutter cannot write the '
        'build\'s files or the app does not resolve', () async {
      repo.build();
      for (final failing in ['build', 'pub']) {
        expect(
          await run(
            ['ios'],
            repo.withSimulator('UDID-AIR'),
            exitCodeOf: (executable, arguments) =>
                executable == 'flutter' && arguments.first == failing ? 1 : 0,
          ),
          1,
          reason: failing,
        );
        expect(said, contains('gate: ios: craft_plugin_example failed'));
        expect(ran(), isNot(contains(startsWith('xcodebuild'))));
      }
    });

    test('builds and tests in every app of the repository, the next one '
        'even where one fails', () async {
      repo
        ..build()
        ..app('demo');
      expect(
        await run(
          ['ios'],
          repo.withSimulator('UDID-AIR'),
          exitCodeOf: (executable, arguments) =>
              executable == 'xcodebuild' &&
                  folderOf(shell.ran.last) == p.join('demo', 'ios')
              ? 65
              : 0,
        ),
        1,
      );
      expect(said, [
        _ios,
        'gate: ios: craft_plugin_demo failed',
        'gate: ios: FAILED',
        'gate: failed: ios',
      ]);
      expect(
        [
          for (final each in shell.ran)
            if (each.command.startsWith('xcodebuild')) folderOf(each),
        ],
        [p.join('demo', 'ios'), p.join('example', 'ios')],
      );
    });

    test('fails a configuration of the repository\'s own for either tool, '
        'naming the file: the rules are the parent\'s, never a copy', () async {
      repo
        ..build()
        ..write('.swift-format', '{}\n')
        ..write('ios/craft_plugin/.swiftlint.yml', 'only_rules: []\n');
      expect(swiftFormatConfiguration, '.swift-format');
      expect(swiftLintConfiguration, '.swiftlint.yml');
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(said, [
        _ios,
        for (final file in ['.swift-format', 'ios/craft_plugin/.swiftlint.yml'])
          "gate: ios: $file: a configuration of the repository's own, and "
              "the Swift here is held to the parent's, read at the pin: take "
              'the file out',
        'gate: ios: FAILED',
        'gate: failed: ios',
      ]);
    });

    test('says what is wrong with a registry of generators it cannot tell '
        'the generated Swift by, and hands the tools nothing', () async {
      repo
        ..build()
        ..write(gateFile, 'generators: nothing\n');
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(
        said[1],
        'gate: ios: tool/gate.yaml generators: holds no list of generators',
      );
      expect(
        ran().where((command) => command.contains('swift-format')),
        isEmpty,
      );
      expect(shell.captured, isEmpty);
    });

    group('names its simulator once, in $simulatorVariable, and', () {
      const fix =
          "set it to the name or the UDID of one of this machine's iOS "
          'simulators, each listed here with the words that name it';

      /// A run that is refused its simulator: what it says of it, between
      /// the stage's own first line and its verdict, having built nothing.
      Future<List<String>> refused(Map<String, String> environment) async {
        expect(await run(['ios'], environment), 1);
        expect(
          ran().where((command) => !command.startsWith('xcrun swift-format')),
          isEmpty,
          reason: 'nothing is built for a simulator that is not there',
        );
        expect(said.first, _ios);
        expect(said.sublist(said.length - 2), [
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
        return said.sublist(1, said.length - 2);
      }

      test('takes one by its UDID or by its name', () async {
        repo.build();
        for (final named in ['UDID-AIR', 'iPhone Air', ' iPhone Air ']) {
          expect(await run(['ios'], repo.withSimulator(named)), 0);
          expect(builtAndTested().last, xcodebuild('UDID-AIR'), reason: named);
        }
      });

      test('refuses a run that names none: there is no default, and the '
          'refusal lists each simulator of the machine by its name with '
          'the words that name it', () async {
        repo.build();
        expect(simulatorVariable, 'CRAFT_GATE_SIMULATOR');
        expect(simulatorFix, fix);
        for (final environment in [
          repo.withParents,
          repo.withSimulator('  '),
        ]) {
          expect(await refused(environment), [
            'gate: ios: CRAFT_GATE_SIMULATOR is not set, and no simulator is '
                'taken that nobody chose: $fix',
            ..._listed,
          ]);
        }
      });

      test('refuses one the machine does not have, listing the ones it '
          'has', () async {
        repo.build();
        expect(await refused(repo.withSimulator('iPhone 3G')), [
          'gate: ios: CRAFT_GATE_SIMULATOR names iPhone 3G, and this machine '
              'has no available iOS simulator of that name or UDID: $fix',
          ..._listed,
        ]);
      });

      test('refuses what is no iOS simulator the machine can boot: a '
          'device that is not available, a watch\'s, and one whose runtime '
          'is gone', () async {
        repo.build();
        for (final named in [
          'UDID-BROKEN',
          'iPhone Broken',
          'UDID-WATCH',
          'Apple Watch',
          'UDID-STALE',
        ]) {
          expect(await refused(repo.withSimulator(named)), [
            'gate: ios: CRAFT_GATE_SIMULATOR names $named, and this '
                'machine has no available iOS simulator of that name or '
                'UDID: $fix',
            ..._listed,
          ], reason: named);
        }
      });

      test('refuses a name two simulators share, listing each of the '
          'two', () async {
        repo.build();
        expect(await refused(repo.withSimulator('iPhone 17')), [
          'gate: ios: CRAFT_GATE_SIMULATOR names iPhone 17, a name 2 of this '
              "machine's iOS simulators share: name the one by its UDID, "
              'each listed here with the words that name it',
          ..._listed.skip(1),
        ]);
      });

      test('says so where the machine has no iOS simulator, or simctl '
          'answers nothing the gate can read, and never crashes', () async {
        repo.build();
        expect(
          noSimulators,
          'xcrun simctl list lists no available iOS simulator on this '
          'machine, and the Swift tests run in one: add one in Xcode, under '
          'Window, Devices and Simulators, and name it in '
          'CRAFT_GATE_SIMULATOR',
        );
        for (final unreadable in [
          null,
          'not JSON',
          '[]',
          '{"devices": []}',
          '{"runtimes": [], "devices": {}}',
          '{"runtimes": [{"identifier": "r", "name": "iOS 26.5", '
              '"platform": "iOS", "isAvailable": true}], "devices": {"r": 7}}',
        ]) {
          machine
            ..simctlAnswers = unreadable != null
            ..simctl = unreadable;
          for (final environment in [
            repo.withParents,
            repo.withSimulator('UDID-AIR'),
          ]) {
            expect(await refused(environment), [
              'gate: ios: $noSimulators',
            ], reason: '$unreadable');
          }
        }
      });

      test('holds the Swift before it refuses a simulator, so one run names '
          'a fault of the Swift beside the simulator', () async {
        repo.build();
        expect(
          await run(
            ['ios'],
            repo.withParents,
            exitCodeOf: (executable, arguments) =>
                arguments.first == 'swift-format' ? 1 : 0,
          ),
          1,
        );
        expect(said, hasLength(5 + _listed.length));
        expect(said[1], startsWith('gate: ios: swift-format finds fault'));
        expect(said[2], startsWith('gate: ios: CRAFT_GATE_SIMULATOR is not '));
        expect(said.sublist(3, 3 + _listed.length), _listed);
        expect(shell.captured, hasLength(1));
      });
    });

    test('is skipped by name on the run that cannot reach the parent, as the '
        'hosted run is, and asks the machine nothing', () async {
      for (final system in ['macos', 'linux']) {
        machine.system = system;
        expect(await run(['ios'], {noParentSetting: 'true'}), 0);
        expect(said, [
          'gate: ios: $_withoutParent',
          'gate: skipped: ios',
          'gate: passed',
        ], reason: system);
        expect(shell.ran, isEmpty);
        expect(questions(), isEmpty);
      }
    });

    test('is skipped by name on a system Xcode does not run on, which no '
        'install would change, and asks the machine nothing', () async {
      repo.build();
      machine.system = 'linux';
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
      expect(said, [
        'gate: ios: skipped: $_noXcodeOnLinux',
        'gate: skipped: ios',
        'gate: passed',
      ]);
      expect(shell.ran, isEmpty);
      expect(shell.captured, isEmpty);
      expect(questions(), isEmpty);
    });

    test('asked to run all the same on such a system, fails saying why and '
        'starts nothing', () async {
      repo.build();
      machine.system = 'linux';
      final gate = await asked(repo.withSimulator('UDID-AIR'));
      expect(await iosStage(gate), isFalse);
      expect(said, ['gate: ios: $_noXcodeOnLinux']);
      expect(shell.ran, isEmpty);
      expect(questions(), isEmpty);
    });

    group('is asked what it needs of the machine before it builds, by '
        'gateReady, in the words the stage fails with, and', () {
      const unnamed =
          'gate: ios: CRAFT_GATE_SIMULATOR is not set, and no simulator is '
          'taken that nobody chose: set it to the name or the UDID of one of '
          "this machine's iOS simulators, each listed here with the words "
          'that name it';

      test('says that no simulator is named, listing the machine\'s, and '
          'starts nothing', () async {
        repo.build();
        final gate = await asked(repo.withParents);
        expect(await gateReady(gate, allStages), isFalse);
        expect(said, [unnamed, ..._listed]);
        expect(shell.ran, isEmpty);
        expect(shell.captured, isEmpty);
      });

      test('holds where a simulator is named, and says nothing', () async {
        repo.build();
        final gate = await asked(repo.withSimulator('iPhone Air'));
        expect(await gateReady(gate, allStages), isTrue);
        expect(said, isEmpty);
        expect(shell.ran, isEmpty);
      });

      test('names Xcode first where it does not answer, as the stage does '
          'before it names a simulator', () async {
        repo.build();
        machine.xcode = false;
        final gate = await asked(repo.withParents);
        expect(await gateReady(gate, allStages), isFalse);
        expect(said, [_noXcode]);
        expect(questions(), ['xcodebuild -version']);
      });

      test('is not asked of a run the stage is skipped for, which needs no '
          'simulator', () async {
        repo.build();
        for (final (system, environment) in [
          ('linux', repo.withParents),
          ('macos', {noParentSetting: 'true'}),
        ]) {
          machine.system = system;
          final gate = await asked(environment);
          expect(await gateReady(gate, allStages), isTrue, reason: system);
          expect(said, isEmpty, reason: system);
          expect(questions(), isEmpty, reason: system);
        }
      });
    });

    test('fails, and is never skipped, on a Mac where Xcode does not '
        'answer: the Mac can have it, and nothing runs without it', () async {
      repo.build();
      machine.xcode = false;
      expect(canHave, _canHave);
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(said, [_ios, _noXcode, 'gate: ios: FAILED', 'gate: failed: ios']);
      expect(shell.ran, isEmpty);
      expect(shell.captured, isEmpty);
      expect(questions(), ['xcodebuild -version']);
    });

    test('fails, and is never skipped, on a Mac without swift-format, and '
        'still lints, builds and tests', () async {
      repo.build();
      machine.swiftFormat = false;
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(said, [
        _ios,
        _noSwiftFormat,
        'gate: ios: FAILED',
        'gate: failed: ios',
      ]);
      expect(
        builtAndTested().where((command) => command.startsWith('xcrun')),
        isEmpty,
      );
      expect(shell.captured.first.command, swiftLintLint());
      expect(builtAndTested().last, xcodebuild('UDID-AIR'));
    });

    test('fails, and builds nothing, on a Mac without Xcode\'s iOS platform, '
        'naming the doctor\'s fix, and holds the Swift all the same', () async {
      repo.build();
      machine.platform = false;
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(said, [
        _ios,
        _noIosPlatform,
        'gate: ios: FAILED',
        'gate: failed: ios',
      ]);
      expect(ran(), [swiftFormatLint()]);
      expect(shell.captured.single.command, swiftLintLint());
    });

    test('fails, and is never skipped, on a Mac without SwiftLint, never '
        'starts it, and still holds the layout, builds and tests', () async {
      repo.build();
      machine.swiftLint = false;
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(said, [
        _ios,
        _noSwiftLint,
        'gate: ios: FAILED',
        'gate: failed: ios',
      ]);
      expect([
        for (final each in shell.captured) each.command,
      ], swiftSixCaptures('UDID-AIR'));
      expect(ran().first, swiftFormatLint());
      expect(builtAndTested().last, xcodebuild('UDID-AIR'));
    });

    test('names every tool a Mac lacks in one run', () async {
      repo.build();
      machine
        ..swiftFormat = false
        ..swiftLint = false;
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(said, [
        _ios,
        _noSwiftFormat,
        _noSwiftLint,
        'gate: ios: FAILED',
        'gate: failed: ios',
      ]);
      expect(builtAndTested().last, xcodebuild('UDID-AIR'));
    });

    test('never skips on a run that names the folder of built parents and '
        'has the toolchain, whatever the setting says', () async {
      repo.build();
      expect(
        await run(
          ['ios'],
          {...repo.withSimulator('UDID-AIR'), noParentSetting: 'true'},
        ),
        0,
      );
      expect(said, [_ios, 'gate: ios: passed', 'gate: passed']);
      expect(builtAndTested().last, xcodebuild('UDID-AIR'));
    });

    test('fails by name, and runs nothing, on a run that names no folder of '
        'built parents and does not say it has none, or whose folder holds '
        'no parent of the pin', () async {
      expect(await run(['ios'], const {}), 1);
      expect(said[1], 'gate: ios: $parentsNotSetWords');
      expect(shell.ran, isEmpty);
      expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
      expect(
        said[1],
        'gate: ios: no built CraftBridge parent for the pinned commit '
        '$pinnedCommit in ${repo.built}; build that commit with dart run '
        'craft_gate:parent build',
      );
      expect(shell.ran, isEmpty);
      expect(shell.captured, isEmpty);
    });

    group('holds the simulator the run names to this one run,', () {
      /// The file the run locks while it has the simulator [udid], named for
      /// it in the folder of built parents.
      File lockFile(String udid) =>
          File(p.join(repo.parents.path, 'simulator-$udid.lock'));

      /// A process this test starts, and may end through its own handle,
      /// that takes the lock of [udid] and holds it until it is ended.
      Future<Process> holder(String udid) async {
        final folder = Directory.systemTemp.createTempSync(
          'craft-gate-holder-',
        );
        addTearDown(() => folder.deleteSync(recursive: true));
        final script = File(p.join(folder.path, 'hold.dart'))
          ..writeAsStringSync(
            'import "dart:async";\n'
            'import "dart:io";\n'
            'Future<void> main(List<String> args) async {\n'
            '  final lock = File(args.first).openSync(mode: FileMode.append);\n'
            '  try {\n'
            '    await lock.lock(FileLock.exclusive);\n'
            '  } on FileSystemException {\n'
            '    exit(3);\n'
            '  }\n'
            '  print("locked");\n'
            '  Timer(const Duration(minutes: 5), () => exit(0));\n'
            '}\n',
          );
        final process = await Process.start(Platform.resolvedExecutable, [
          script.path,
          lockFile(udid).path,
        ]);
        // The first line, read whole, however the pipe cuts it, and checked
        // inside the scope that ends the holder.
        await startedWithin(process, () async {
          expect(
            await utf8.decoder
                .bind(process.stdout)
                .transform(const LineSplitter())
                .first,
            'locked',
          );
        });
        return process;
      }

      Future<bool> lockFree(String udid) => lockFreeToAnother(lockFile(udid));

      /// Whether [event] of the timeline is one of the stage having the
      /// simulator: from what boots it to the last thing the run reads of
      /// what its tests made.
      bool holds(String event) =>
          event.contains('simctl boot') ||
          event.contains('bootstatus') ||
          event.contains('flutter build ios') ||
          event.contains('xcodebuild test') ||
          event.contains('xcresulttool') ||
          event.contains('xcodebuild build');

      /// A whole `ios` run of [simulator] against a stand-in Xcode, on the
      /// tree and machine given: what the run said, and how it ended. A run
      /// that runs beside another needs a tree of its own: two runs of one
      /// checkout would write in one another's build folders, which no lock
      /// is about — the lock is of the shared simulator alone.
      Future<(List<String>, int)> concurrent(
        _Repository tree,
        _Machine machine,
        String simulator, {
        bool simctlAlwaysOk = false,
      }) async {
        tree.build();
        final words = <String>[];
        final code = await runGate(
          ['ios'],
          root: tree.root,
          shell: recorder(
            on: machine,
            simctl: simctlAlwaysOk ? (command) => 0 : null,
          ),
          say: words.add,
          environment: tree.withSimulator(simulator),
          operatingSystem: machine.system,
        );
        return (words, code);
      }

      bool waitsForIt(List<String> words) => words.contains(
        'gate: ios: the simulator UDID-AIR is held by another run of the '
        'gate, so this one waits for it to be given back',
      );

      test('a run that names a simulator another run has fails to overlap '
          'it: it says by name the simulator it waits for, asks nothing of '
          'it while the other has it, and asks of it only once it is given '
          'back', () async {
        repo.build();
        // The other run stands here as the process that holds the lock for
        // as long as a run of the stage would: the lock is all a run holds
        // the simulator by, and it is taken across processes, as two runs
        // of the gate are.
        final held = await holder('UDID-AIR');
        final clock = Stopwatch()..start();
        final timeline = <String>[];
        final words = <String>[];
        final running = runGate(
          ['ios'],
          root: repo.root,
          shell: recorder(
            heard: (event) =>
                timeline.add('${clock.elapsedMilliseconds} $event'),
          ),
          say: words.add,
          environment: repo.withSimulator('UDID-AIR'),
          operatingSystem: machine.system,
        );
        // A moment is many times what the run needs to reach its waiting.
        await Future<void>.delayed(const Duration(seconds: 2));
        held.kill(ProcessSignal.sigkill);
        await held.exitCode;
        expect(await running, 0, reason: words.join('\n'));
        expect(waitsForIt(words), isTrue);
        // The held part of the run — first install to last bundle read —
        // began only after the other process died, at about two seconds:
        // nothing was asked of the simulator while it stood held.
        final heldAt = [
          for (final event in timeline)
            if (holds(event)) int.parse(event.split(' ').first),
        ];
        expect(heldAt, isNotEmpty);
        expect(heldAt.first, greaterThan(1900));
      });

      test('two runs that each name one of two simulators of the machine '
          'wait for nothing of one another, and hold each a simulator of '
          'their own', () async {
        final other = _Repository();
        addTearDown(other.delete);
        final otherMachine = _Machine();
        addTearDown(otherMachine.delete);
        final runs = await Future.wait([
          concurrent(repo, machine, 'UDID-AIR'),
          concurrent(other, otherMachine, 'UDID-17-NEW', simctlAlwaysOk: true),
        ]);
        for (final (words, code) in runs) {
          expect(code, 0, reason: words.join('\n'));
          expect(
            words.where((line) => line.contains('another run of the gate')),
            isEmpty,
          );
        }
        // Each lock stands in its own tree's folder of built parents, named
        // for the simulator it held the run through.
        expect(
          File(p.join(repo.parents.path, 'simulator-UDID-AIR.lock'))
              .existsSync(),
          isTrue,
        );
        expect(
          File(p.join(other.parents.path, 'simulator-UDID-17-NEW.lock'))
              .existsSync(),
          isTrue,
        );
      });

      test('a simulator held past the wait the stage names fails by that '
          'name, having installed nothing and run nothing', () async {
        repo.build();
        final held = await holder('UDID-AIR');
        final code = await run(
          ['ios'],
          repo.withSimulator('UDID-AIR'),
          lockWait: const Duration(seconds: 3),
        );
        held.kill(ProcessSignal.sigkill);
        await held.exitCode;
        expect(code, 1);
        expect(said, [
          _ios,
          'gate: ios: the simulator UDID-AIR is held by another run of the '
              'gate, so this one waits for it to be given back',
          'gate: ios: the simulator UDID-AIR, named in CRAFT_GATE_SIMULATOR, '
              'was still held by another run of the gate after 3 seconds: '
              'nothing was installed and nothing was run',
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
        expect(
          ran().where(
            (command) =>
                command.contains('simctl boot') ||
                command.contains('bootstatus') ||
                command.contains('xcodebuild') ||
                command.contains('flutter build ios'),
          ),
          isEmpty,
        );
      });

      test('Ctrl-C stops a run that is waiting for a simulator another run '
          'has: it gives up the wait, says the stopping it has heard, and '
          'installs nothing and runs nothing', () async {
        repo.build();
        final held = await holder('UDID-AIR');
        addTearDown(() async {
          held.kill(ProcessSignal.sigkill);
          await held.exitCode;
        });
        final interrupts = StreamController<void>.broadcast(sync: true);
        addTearDown(() => unawaited(interrupts.close()));
        final code = await run(
          ['ios'],
          repo.withSimulator('UDID-AIR'),
          interrupts: interrupts.stream,
          // Far past what the stop needs to be noticed: a run that did not
          // hear it would sit the wait out, and this test would say so.
          lockWait: const Duration(seconds: 20),
          told: (line) {
            if (waitsForIt([line])) interrupts.add(null);
          },
        );
        expect(code, 1);
        expect(said, [
          _ios,
          'gate: ios: the simulator UDID-AIR is held by another run of the '
              'gate, so this one waits for it to be given back',
          'gate: stopped: ending the tool that is running.',
          'gate: ios: interrupted: stopping as soon as the tool that is '
              'running has ended, and shutting down the simulator if the '
              'stage booted it',
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
        expect(
          ran().where(
            (command) =>
                command.contains('simctl boot') ||
                command.contains('bootstatus') ||
                command.contains('xcodebuild') ||
                command.contains('flutter build ios'),
          ),
          isEmpty,
        );
      });

      test('Ctrl-C come while the run waits, and the lock given back after '
          'it, hands over nothing: the hold won late is given back at once, '
          'and nothing is asked of the simulator after the wait it came '
          'from', () async {
        repo.build();
        final held = await holder('UDID-AIR');
        final interrupts = StreamController<void>.broadcast(sync: true);
        addTearDown(() async {
          held.kill(ProcessSignal.sigkill);
          await held.exitCode;
          unawaited(interrupts.close());
        });
        var listings = 0;
        // The wait's own retry, let go by this test and nothing else: it is
        // opened only once the other run has ended, so the retry meets a
        // lock standing free — the hold the stage is out to win, not the
        // contention of a holder that has not yet gone.
        final retry = Completer<void>();
        final code = await run(
          ['ios'],
          repo.withSimulator('UDID-AIR'),
          interrupts: interrupts.stream,
          lockWait: const Duration(seconds: 20),
          lockTryAgain: (_) => retry.future,
          heard: (event) {
            if (event.endsWith(_listing)) listings++;
          },
          told: (line) {
            if (waitsForIt([line])) {
              // The stop is heard the moment the wait begins; the other run
              // is ended through its own handle, and the wait's retry is
              // let go only once it has ended. All that follows is the wait
              // waking to a free lock it wins, with the stop heard before
              // it woke.
              interrupts.add(null);
              unawaited(() async {
                held.kill(ProcessSignal.sigkill);
                await held.exitCode;
                retry.complete();
              }());
            }
          },
        );
        expect(code, 1);
        expect(said, [
          _ios,
          'gate: ios: the simulator UDID-AIR is held by another run of the '
              'gate, so this one waits for it to be given back',
          'gate: stopped: ending the tool that is running.',
          'gate: ios: interrupted: stopping as soon as the tool that is '
              'running has ended, and shutting down the simulator if the '
              'stage booted it',
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
        expect(
          ran().where(
            (command) =>
                command.contains('simctl boot') ||
                command.contains('bootstatus') ||
                command.contains('xcodebuild') ||
                command.contains('flutter build ios'),
          ),
          isEmpty,
        );
        // Once the machine was named before the hold, and that is all: the
        // next asking of it, for whether it runs, belongs to the boot —
        // and the hold this wait won was given back before any asking came
        // between it and the boot, rather than held while it asked.
        expect(listings, 1);
        expect(await lockFree('UDID-AIR'), isTrue);
      });

      test('a lock given back after the wait has run past its bound is '
          'refused by that bound, and not taken: the late hold goes back at '
          'once and nothing is installed and nothing run', () async {
        repo.build();
        final held = await holder('UDID-AIR');
        addTearDown(() async {
          held.kill(ProcessSignal.sigkill);
          await held.exitCode;
        });
        final bound = const Duration(milliseconds: 500);
        // The wait's own retry, let go by this test and nothing else: only
        // once the other run has ended, and the bound has gone by on this
        // test's own clock — which starts as the wait begins, so it never
        // stands behind the wait's own. The retry wins a lock it must not
        // take: at or past its bound, too late for this run to start
        // anything on the simulator.
        final retry = Completer<void>();
        final code = await run(
          ['ios'],
          repo.withSimulator('UDID-AIR'),
          lockWait: bound,
          lockTryAgain: (_) => retry.future,
          told: (line) {
            if (waitsForIt([line])) {
              unawaited(() async {
                final clock = Stopwatch()..start();
                held.kill(ProcessSignal.sigkill);
                await held.exitCode;
                while (clock.elapsed < bound) {
                  await Future<void>.delayed(const Duration(milliseconds: 10));
                }
                retry.complete();
              }());
            }
          },
        );
        expect(code, 1);
        expect(said, [
          _ios,
          'gate: ios: the simulator UDID-AIR is held by another run of the '
              'gate, so this one waits for it to be given back',
          'gate: ios: the simulator UDID-AIR, named in CRAFT_GATE_SIMULATOR, '
              'was still held by another run of the gate after 500 '
              'milliseconds: nothing was installed and nothing was run',
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
        expect(
          ran().where(
            (command) =>
                command.contains('simctl boot') ||
                command.contains('bootstatus') ||
                command.contains('xcodebuild') ||
                command.contains('flutter build ios'),
          ),
          isEmpty,
        );
        expect(await lockFree('UDID-AIR'), isTrue);
      });

      for (final ended in [false, true]) {
        test('Ctrl-C come while the boot asks how the simulator stands stops '
            'the asking of it before any boot${ended ? ', and asks no more of a '
                      'listing it ended' : ''}: the run holds the simulator and boots '
            'nothing of it', () async {
          repo.build();
          machine.airState = 'Shutdown';
          final interrupts = StreamController<void>.broadcast(sync: true);
          addTearDown(() => unawaited(interrupts.close()));
          var listings = 0;
          final code = await run(
            ['ios'],
            repo.withSimulator('UDID-AIR'),
            interrupts: interrupts.stream,
            heard: (event) {
              // Once the machine was named before the held run asked it; the
              // second asking is the boot asking how the simulator stands,
              // just before it would boot it. The stop comes while that one
              // is being asked, and may end it before it lists anything.
              if (event.endsWith(_listing) && ++listings == 2) {
                if (ended) machine.lostListings = 1;
                interrupts.add(null);
              }
            },
          );
          expect(code, 1);
          expect(
            listings,
            2,
            reason: 'a stopped stage asks the listing before the boot no more',
          );
          expect(said, [
            _ios,
            'gate: stopped: ending the tool that is running.',
            'gate: ios: interrupted: stopping as soon as the tool that is '
                'running has ended, and shutting down the simulator if the '
                'stage booted it',
            'gate: ios: FAILED',
            'gate: failed: ios',
          ]);
          // Nothing of the simulator was started: neither booted nor shut
          // down, which is what only a boot the stage made would owe.
          expect(
            ran().where(
              (command) =>
                  command.contains('simctl boot') ||
                  command.contains('bootstatus') ||
                  command.contains('shutdown') ||
                  command.contains('xcodebuild') ||
                  command.contains('flutter build ios'),
            ),
            isEmpty,
          );
          expect(machine.airState, 'Shutdown');
        });
      }

      test('a run that cannot open the lock file says so, naming the '
          'simulator and the file, and fails having installed nothing and '
          'run nothing: a raw fault of the file system is no answer about '
          'who holds the simulator', () async {
        repo.build();
        // Where the simulator's lock belongs there stands a folder, which is
        // nothing a run can open as a lock; no run can tell which run has
        // the simulator, and pretending otherwise would let two believe
        // they had it.
        Directory(p.join(repo.parents.path, 'simulator-UDID-AIR.lock'))
            .createSync();
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
        expect(said, [
          _ios,
          'gate: ios: the simulator UDID-AIR cannot be held for this run: '
              '${p.join(repo.parents.path, 'simulator-UDID-AIR.lock')} '
              'cannot be opened, so no run can tell which run has it',
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
        expect(
          ran().where(
            (command) =>
                command.contains('simctl boot') ||
                command.contains('bootstatus') ||
                command.contains('xcodebuild') ||
                command.contains('flutter build ios'),
          ),
          isEmpty,
        );
      });

      test('a run killed outright gives the lock back with its process: the '
          'next takes it without a word, and the one before left it named '
          'for the simulator', () async {
        repo.build();
        final held = await holder('UDID-AIR');
        held.kill(ProcessSignal.sigkill);
        await held.exitCode;
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
        expect(said, [_ios, 'gate: ios: passed', 'gate: passed']);
        // The file stands, named for the simulator, in the folder of built
        // parents; and it is free again, which only a released lock is.
        expect(lockFile('UDID-AIR').existsSync(), isTrue);
        expect(await lockFree('UDID-AIR'), isTrue);
      });

      test(
        'and the lock is given back whatever came of the run: what failed '
        'inside the holding leaves the next run nothing to wait for',
        () async {
          repo.build();
          expect(
            await run(
              ['ios'],
              repo.withSimulator('UDID-AIR'),
              exitCodeOf: (executable, arguments) =>
                  executable == 'xcodebuild' && arguments.contains('test')
                  ? 65
                  : 0,
            ),
            1,
          );
          expect(await lockFree('UDID-AIR'), isTrue);
        },
      );
    });

    group('holds a run to being the run of this tree,', () {
      test('a test the result bundle lists that no Swift file of the app '
          'declares fails the stage, naming the test and the app', () async {
        repo
          ..build()
          ..write('example/ios/RunnerTests/Ran.swift', 'import Testing\n');
        machine
          ..project = xcodeProject(tests: ['Ran.swift'])
          ..declaredSuites = {
            'Ran.swift': ['RanTests'],
          }
          ..ranSuites = ['RanTests', 'PlantedTests']
          ..swiftTests = 2;
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
        expect(said, [
          _ios,
          'gate: ios: craft_plugin_example: the test PlantedTests/aTest(), '
              'listed by the result bundle of the run, is declared in no '
              'Swift file its test targets build: what ran there is another '
              'build, and its passing says nothing of this tree',
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
      });

      test('an app whose files declare no test at all is no exception: a '
          'bundle that lists one names another build there', () async {
        repo
          ..build()
          ..write('example/ios/RunnerTests/Quiet.swift', 'import UIKit\n');
        machine
          ..project = xcodeProject(tests: ['Quiet.swift'])
          ..ranSuites = ['PlantedTests']
          ..swiftTests = 1;
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
        expect(said, [
          _ios,
          'gate: ios: craft_plugin_example: the test PlantedTests/aTest(), '
              'listed by the result bundle of the run, is declared in no '
              'Swift file its test targets build: what ran there is another '
              'build, and its passing says nothing of this tree',
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
      });

      test('the run that lists each declared test, and nothing the files do '
          'not declare, passes as it does today', () async {
        repo
          ..build()
          ..write('example/ios/RunnerTests/Ran.swift', 'import Testing\n');
        machine
          ..project = xcodeProject(tests: ['Ran.swift'])
          ..declaredSuites = {
            'Ran.swift': ['RanTests'],
          }
          ..ranSuites = ['RanTests']
          ..swiftTests = 1;
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
        expect(said, [_ios, 'gate: ios: passed', 'gate: passed']);
      });

      test(
        'a run that lists an XCTest under the class that only inherits '
        'it is held to the files naming that class and declaring that '
        'test of another, which is how a run runs an inherited test',
        () async {
          repo
            ..build()
            ..write(
              'example/ios/RunnerTests/Inheriting.swift',
              'import XCTest\n',
            );
          machine
            ..project = xcodeProject(tests: ['Inheriting.swift'])
            ..declaredXCTestSuites = {
              'Inheriting.swift': ['BaseTests'],
            }
            ..declaredClasses = {
              'Inheriting.swift': ['BaseTests', 'DerivedTests'],
            }
            ..ranSuites = ['BaseTests', 'DerivedTests']
            ..swiftTests = 2;
          expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 0);
          expect(said, [_ios, 'gate: ios: passed', 'gate: passed']);
        },
      );

      test('the same list with a class no file declares names another build '
          'all the same, inherited shape or none', () async {
        repo
          ..build()
          ..write(
            'example/ios/RunnerTests/Inheriting.swift',
            'import XCTest\n',
          );
        machine
          ..project = xcodeProject(tests: ['Inheriting.swift'])
          ..declaredXCTestSuites = {
            'Inheriting.swift': ['BaseTests'],
          }
          ..declaredClasses = {
            'Inheriting.swift': ['BaseTests'],
          }
          ..ranSuites = ['BaseTests', 'GhostTests']
          ..swiftTests = 2;
        expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
        expect(said, [
          _ios,
          'gate: ios: craft_plugin_example: the test GhostTests/aTest(), '
              'listed by the result bundle of the run, is declared in no '
              'Swift file its test targets build: what ran there is another '
              'build, and its passing says nothing of this tree',
          'gate: ios: FAILED',
          'gate: failed: ios',
        ]);
      });

      test(
        'and the same with a test the files declare of no class, XCTest '
        'style, names another build: Swift Testing inherits no test',
        () async {
          repo
            ..build()
            ..write(
              'example/ios/RunnerTests/Inheriting.swift',
              'import XCTest\n',
            );
          machine
            ..project = xcodeProject(tests: ['Inheriting.swift'])
            ..declaredSuites = {
              'Inheriting.swift': ['SuiteTests'],
            }
            ..declaredClasses = {
              'Inheriting.swift': ['PlainClass'],
            }
            ..ranSuites = ['SuiteTests', 'PlainClass']
            ..swiftTests = 2;
          expect(await run(['ios'], repo.withSimulator('UDID-AIR')), 1);
          expect(said, [
            _ios,
            'gate: ios: craft_plugin_example: the test PlainClass/aTest(), '
                'listed by the result bundle of the run, is declared in no '
                'Swift file its test targets build: what ran there is another '
                'build, and its passing says nothing of this tree',
            'gate: ios: FAILED',
            'gate: failed: ios',
          ]);
        },
      );
    });
  });

  group('both native stages', () {
    test('are named, each with why, by the run that has no parent, which '
        'passes without them', () async {
      expect(await run(['android', 'ios'], {noParentSetting: 'true'}), 0);
      expect(said, [
        'gate: android: $_withoutParent',
        'gate: ios: $_withoutParent',
        'gate: skipped: android ios',
        'gate: passed',
      ]);
    });

    test('have nothing to hold, and ask the machine nothing, in a repository '
        'with no app for a platform', () async {
      final plain = TestTree();
      addTearDown(() => plain.root.deleteSync(recursive: true));
      for (final system in ['macos', 'linux']) {
        said = [];
        shell = RecordingShell(readOf: machine.read, real: const {'git'});
        expect(
          await runGate(
            ['android', 'ios'],
            root: plain.root,
            shell: shell,
            say: said.add,
            environment: const {},
            operatingSystem: system,
          ),
          0,
        );
        expect(said, [
          _android,
          'gate: android: passed',
          _ios,
          'gate: ios: passed',
          'gate: passed',
        ], reason: system);
        expect(shell.ran, isEmpty);
        expect(questions(), isEmpty);
      }
    });

    test('are an app\'s alone: a package that is a plugin, one with no host '
        'project, and one Flutter does not build, build nothing', () async {
      repo
        ..build()
        // A package of plain Dart that holds a folder of each platform's
        // name, as a tool with templates for both might.
        ..write('tool/cli/pubspec.yaml', 'name: cli\npublish_to: none\n')
        ..write('tool/cli/android/template.gradle.kts', '')
        ..write('tool/cli/ios/template.xcconfig', '');
      // The plugin holds a folder for each platform, as every plugin does,
      // and only the example is built.
      expect(Directory(p.join(repo.root.path, 'android')).existsSync(), isTrue);
      expect(Directory(p.join(repo.root.path, 'ios')).existsSync(), isTrue);
      expect(await run(['android', 'ios'], repo.withSimulator('UDID-AIR')), 0);
      expect(
        {
          for (final each in shell.ran)
            if (!each.command.startsWith('xcrun') &&
                !each.command.startsWith('dart tool/package.dart'))
              folderOf(each),
        },
        {'example', p.join('example', 'android'), p.join('example', 'ios')},
      );
    });
  });
}

/// What [asking] reads and checks of [process] while it starts, given a
/// minute to say it — and when anything of that start fails, a minute with
/// nothing said, a word other than the one awaited, or a check of it, the
/// process is ended through its own handle before the failure goes on: a
/// caller that never receives the handle cannot end it, and a holder left
/// running would hold the simulator lock until its own five-minute timer
/// ends it, with every later run waiting behind it.
Future<T> startedWithin<T>(Process process, Future<T> Function() asking) async {
  try {
    return await asking().timeout(const Duration(minutes: 1));
  } on Object {
    process.kill(ProcessSignal.sigkill);
    rethrow;
  }
}

/// Whether the lock stands free to a process that is not this one. A process
/// cannot ask whether its own holds are held: the operating system gives a
/// process its own file locks back without asking, so a lock this run's
/// stage took and forgot to give back would answer free to a probe in this
/// process and held to nobody else. The answer therefore comes from a
/// short-lived child, started and ended through its own handle, that takes
/// the lock and ends 0 where it won it and 3 where it stood held.
Future<bool> lockFreeToAnother(File lock) async {
  final folder = Directory.systemTemp.createTempSync('craft-gate-probe-');
  addTearDown(() => folder.deleteSync(recursive: true));
  final script = File(p.join(folder.path, 'probe.dart'))
    ..writeAsStringSync(
      'import "dart:io";\n'
      'Future<void> main(List<String> args) async {\n'
      '  final lock = File(args.first).openSync(mode: FileMode.append);\n'
      '  try {\n'
      '    lock.lockSync(FileLock.exclusive);\n'
      '  } on FileSystemException {\n'
      '    exit(3);\n'
      '  }\n'
      '  exit(0);\n'
      '}\n',
    );
  final probe = await Process.start(Platform.resolvedExecutable, [
    script.path,
    lock.path,
  ]);
  // A probe that answers nothing in the minute would hold the lock it is
  // probing with; the same one helper ends it and lets the failure say so.
  return await startedWithin(probe, () => probe.exitCode) == 0;
}
