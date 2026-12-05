import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'packages.dart';
import 'shell.dart';

/// The variable of the hosted workflow that names the Flutter release the
/// hosted gate runs on: the one place the release is written.
const flutterReleaseVariable = 'FLUTTER_VERSION';

/// The Flutter release the hosted gate runs on, with the workflow [File] that
/// names it, or the words that say why there is none to read.
///
/// The release is written once, in the workflow of the hosted run. That
/// workflow is a file of the repository the gate's package lies in, so it is
/// found beside the [gatePackage] pub resolved for the repository at [root].
Future<({File? file, String? release, String? problem})> hostedFlutterRelease(
  Directory root,
) async {
  final resolved = await resolvedFolderOf(root, gatePackage);
  final gate = resolved.folder;
  if (gate == null) {
    return (
      file: null,
      release: null,
      problem:
          'the workflow that names it lies beside $gatePackage, which is '
          'not found: ${resolved.problem}',
    );
  }
  final file = File(
    p.normalize(
      p.join(gate.path, '..', '..', '.github', 'workflows', 'gate.yml'),
    ),
  );
  final Object? workflow;
  try {
    workflow = loadYaml(file.readAsStringSync(), sourceUrl: file.uri);
  } on FileSystemException catch (error) {
    return (
      file: file,
      release: null,
      problem: '${file.path} cannot be read: ${error.message}',
    );
  } on YamlException catch (error) {
    return (
      file: file,
      release: null,
      problem: '${file.path} does not parse: ${error.message}',
    );
  }
  final Object? env = workflow is YamlMap ? workflow['env'] : null;
  final Object? release = env is YamlMap ? env[flutterReleaseVariable] : null;
  if (release is! String || release.isEmpty) {
    return (
      file: file,
      release: null,
      problem:
          'name it in ${file.path}, as quoted text: its env '
          '$flutterReleaseVariable is the one place the hosted gate and this '
          'doctor read the release from',
    );
  }
  return (file: file, release: release, problem: null);
}

/// The major release of the JDK the parent's Gradle build runs on, named
/// once: the parent's version catalog pins it, and its build refuses another.
const parentJdkMajor = '21';

/// A JDK, as its own `java -version` describes it.
final class FoundJdk {
  /// The JDK in the folder [path], whose `java -version` printed [version].
  const FoundJdk(this.path, this.version);

  /// The JDK's folder: what `JAVA_HOME` names.
  final String path;

  /// The line of `java -version` that names its version.
  final String version;

  /// The major release that line names, as `21`, or nothing when it names
  /// none: the number the parent's own scripts read from the same line.
  String get major =>
      RegExp(r'version "(\d+)').firstMatch(version)?.group(1) ?? '';
}

/// What to do on a machine whose Flutter builds with no JDK of the parent's
/// major.
const noJdkFix =
    'install a JDK $parentJdkMajor and point Flutter at it: '
    'flutter config --jdk-dir <the JDK\'s folder>; the parent\'s Gradle build '
    'runs on JDK $parentJdkMajor';

/// The JDK the parent's Gradle build runs on, which is the JDK the machine's
/// Flutter builds with, when that is of [parentJdkMajor]: answers the JDK, or
/// a sentence naming what is wrong and the exact fix.
///
/// Flutter itself says which JDK it uses: `flutter config --machine` answers
/// the one set with `--jdk-dir`, and the one Flutter worked out where none is
/// set, such as the JDK Android Studio bundles. So a plugin's own Gradle
/// build and the parent's run on one JDK, and no path of any machine is
/// written here.
Future<(FoundJdk? jdk, String? refusal)> findParentJdk(
  Shell shell, {
  required Directory directory,
}) async {
  final home = await _flutterConfigValue(
    shell,
    'jdk-dir',
    directory: directory,
  );
  if (home == null) {
    return (null, 'Flutter names no JDK it builds with: $noJdkFix');
  }
  final jdk = await _readJdk(shell, home, directory: directory);
  if (jdk == null) {
    return (
      null,
      'the JDK Flutter uses at $home does not answer java -version: '
          '$noJdkFix',
    );
  }
  if (jdk.major != parentJdkMajor) {
    return (
      null,
      'the JDK Flutter uses at ${jdk.path} answers version '
          '${jdk.major.isEmpty ? '?' : jdk.major}, not $parentJdkMajor: '
          '$noJdkFix',
    );
  }
  return (jdk, null);
}

Future<FoundJdk?> _readJdk(
  Shell shell,
  String home, {
  required Directory directory,
}) async {
  final RunResult run;
  try {
    run = await shell.capture(p.join(home, 'bin', 'java'), [
      '-version',
    ], directory: directory);
  } on ProcessException {
    // A folder that holds no java to start is no JDK.
    return null;
  }
  if (run.exitCode != 0) return null;
  // `java -version` answers on standard error, and a JVM told to say more
  // prints its own lines first: the first line that names a version is the
  // answer, as it is for the parent's own scripts.
  for (final line in '${run.stderr}\n${run.stdout}'.split('\n')) {
    if (line.contains('version "')) return FoundJdk(home, line.trim());
  }
  return null;
}

/// What the machine's Flutter answers for [key] of its configuration, or null
/// when it answers nothing for it.
///
/// `flutter config --machine` prints the whole configuration as JSON, with
/// the JDK and the Android SDK Flutter worked out for itself where none is
/// set, so Flutter's own answer is read and nothing a person would read is
/// searched.
Future<String?> _flutterConfigValue(
  Shell shell,
  String key, {
  required Directory directory,
}) async {
  final answer = await shell.read('flutter', [
    'config',
    '--machine',
  ], directory: directory);
  if (answer == null) return null;
  try {
    final Object? config = jsonDecode(answer);
    final Object? value = config is Map ? config[key] : null;
    return value is String && value.isNotEmpty ? value : null;
  } on FormatException {
    return null;
  }
}

/// The folder Flutter builds into, as a path from the folder it runs in: the
/// `build-dir` of its configuration, or `build` where none is set, which is
/// how Flutter itself takes it.
Future<String> flutterBuildFolder(
  Shell shell, {
  required Directory directory,
}) async =>
    await _flutterConfigValue(shell, 'build-dir', directory: directory) ??
    'build';

/// The variables that name an Android SDK, in the order the Android Gradle
/// plugin reads them.
const _androidSdkVariables = ['ANDROID_HOME', 'ANDROID_SDK_ROOT'];

/// The Android SDK the machine builds with: the folder a variable of
/// [environment] names, as the Android Gradle plugin would read it, else the
/// one Flutter's own configuration answers, set or worked out. Answers the
/// folder, or a sentence naming what is wrong and the exact fix.
Future<(String? sdk, String? refusal)> findAndroidSdk(
  Shell shell, {
  required Map<String, String> environment,
  required Directory directory,
}) async {
  const fix =
      'set ANDROID_HOME to the folder of an Android SDK, or tell Flutter '
      'where it is: flutter config --android-sdk <the SDK\'s folder>';
  String? named;
  var by = 'Flutter';
  for (final name in _androidSdkVariables) {
    final folder = environment[name]?.trim();
    if (folder != null && folder.isNotEmpty) {
      named = folder;
      by = name;
      break;
    }
  }
  named ??= await _flutterConfigValue(
    shell,
    'android-sdk',
    directory: directory,
  );
  if (named == null) return (null, 'no Android SDK is named: $fix');
  if (!Directory(named).existsSync()) {
    return (null, '$named, the Android SDK $by names, is no folder: $fix');
  }
  return (named, null);
}

/// A tool of the iOS toolchain, which a Mac can have: the question that makes
/// it answer, and the fix where it does not. The stage that builds and tests
/// the Swift and the doctor ask one record, so neither words a tool or its
/// fix a second time.
typedef IosTool = ({
  String name,
  String executable,
  List<String> arguments,
  String fix,
});

/// Xcode, which builds the app and runs the tests: nothing of the `ios` stage
/// runs without it.
const IosTool xcodeTool = (
  name: 'Xcode',
  executable: 'xcodebuild',
  arguments: ['-version'],
  fix:
      'install Xcode and select it: sudo xcode-select -s '
      '/Applications/Xcode.app, then sudo xcodebuild -runFirstLaunch',
);

/// swift-format, which the selected Xcode brings.
const IosTool swiftFormatTool = (
  name: 'swift-format',
  executable: 'xcrun',
  arguments: ['--find', 'swift-format'],
  fix:
      'select an Xcode that brings it, Xcode 16 or later: sudo xcode-select '
      '-s /Applications/Xcode.app',
);

/// SwiftLint, which no Xcode brings.
const IosTool swiftLintTool = (
  name: 'SwiftLint',
  executable: 'swiftlint',
  arguments: ['version'],
  fix:
      "install it as https://github.com/realm/SwiftLint says; the parent's "
      'own doctor, tools/doctor.sh in a CraftBridge checkout, names the '
      'release it pins',
);

/// Xcode's iOS platform, without which nothing of the `ios` stage compiles.
/// The record of it is Xcode's own list of SDKs, which names one entry per
/// platform it can build for; a platform a person downloads after Xcode, as
/// iOS comes since Xcode moved its platforms to components, is in it once
/// it is there.
const IosTool iosPlatformTool = (
  name: "Xcode's iOS platform",
  executable: 'xcodebuild',
  arguments: ['-showsdks', '-json'],
  fix:
      'add it to Xcode: xcodebuild -downloadPlatform iOS, or download the '
      'iOS platform in Xcode under Settings > Components',
);

/// The name the doctor gives the simulator runtime the `ios` stage runs its
/// tests in, and the fix of a machine that has none. The record is the one
/// listing the stage reads of its simulators; a runtime stands in it whether
/// or not a device of it is made yet.
const simulatorRuntimeName = 'an iOS simulator runtime';

/// The fix of a machine that [simulatorRuntimeName]s none: the same adding
/// that gets the platform, which gives the runtime beside it.
const simulatorRuntimeFix =
    'add one: xcodebuild -downloadPlatform iOS, or download an iOS '
    'simulator runtime in Xcode under Settings > Components';

/// What [tool] was asked, as a command line: the words that say what did not
/// answer.
String askedOf(IosTool tool) =>
    '${tool.executable} ${tool.arguments.join(' ')}';

/// Whether Xcode's iOS platform is there: its own list of SDKs answers one
/// entry per platform it can build for, and the `ios` stage builds for both
/// the device and the simulator.
Future<bool> holdsIosPlatform(
  Shell shell, {
  required Directory directory,
}) async {
  final listing = await shell.read(
    iosPlatformTool.executable,
    iosPlatformTool.arguments,
    directory: directory,
  );
  try {
    if (jsonDecode(listing ?? '') case final List<Object?> sdkList) {
      bool names(String platform) =>
          sdkList.any((sdk) => sdk is Map && sdk['platform'] == platform);
      return names('iphoneos') && names('iphonesimulator');
    }
  } on FormatException {
    // No list to read: no platform to name.
  }
  return false;
}

/// What `xcrun` is handed for the one listing of the machine's simulators.
const simctlListArguments = ['simctl', 'list', '--json'];

/// The one listing of the machine's simulators, as `xcrun simctl list
/// --json` answers it decoded: its `runtimes` hold every runtime installed,
/// each saying whether it is available, and its `devices` the simulators
/// made of them. The `ios` stage lists its simulators from it, and the
/// doctor asks it the same question, so neither reads the machine twice.
Future<Object?> simctlListing(
  Shell shell, {
  required Directory directory,
}) async => simctlListingOf(
  await shell.read('xcrun', simctlListArguments, directory: directory),
);

/// The listing [simctlListing] answers, decoded from what `xcrun` printed
/// for [simctlListArguments], however it was asked: null where it printed
/// nothing, or nothing JSON.
Object? simctlListingOf(String? answer) {
  try {
    return answer == null ? null : jsonDecode(answer);
  } on FormatException {
    return null;
  }
}

/// Whether the machine has an iOS simulator runtime a simulator can be made
/// of: one of the listing's runtimes is iOS and available.
Future<bool> holdsIosSimulatorRuntime(
  Shell shell, {
  required Directory directory,
}) async {
  final listing = await simctlListing(shell, directory: directory);
  final Object? runtimes = listing is Map<Object?, Object?>
      ? listing['runtimes']
      : null;
  return runtimes is List &&
      runtimes.any(
        (runtime) =>
            runtime is Map &&
            runtime['platform'] == 'iOS' &&
            runtime['isAvailable'] == true,
      );
}

/// The folder Flutter is installed at, as Flutter itself answers it in its
/// machine-readable version, or null when Flutter does not answer or names
/// no folder.
Future<String?> flutterRoot(Shell shell, {required Directory directory}) async {
  final answer = await shell.read('flutter', [
    '--version',
    '--machine',
  ], directory: directory);
  try {
    if (jsonDecode(answer ?? '') case final Map<Object?, Object?> machine) {
      final root = machine['flutterRoot'];
      return root is String && root.isNotEmpty ? root : null;
    }
  } on FormatException {
    // No answer to read: no folder to name.
  }
  return null;
}

/// The folder of Flutter's iOS framework for the simulator, under the
/// engine artifacts of a Flutter installed at [root]: inside the framework
/// bundle, the slice made for the simulator, which is the one that holds
/// the framework a build imports by name. Null when the artifacts of the
/// platform are not there to build against.
String? engineIosSimulatorFramework(String root) {
  final bundle = Directory(
    p.join(
      root,
      'bin',
      'cache',
      'artifacts',
      'engine',
      'ios',
      'Flutter.xcframework',
    ),
  );
  if (!bundle.existsSync()) return null;
  for (final slice in bundle.listSync().whereType<Directory>()) {
    if (p.basename(slice.path).contains('simulator') &&
        Directory(p.join(slice.path, 'Flutter.framework')).existsSync()) {
      return slice.path;
    }
  }
  return null;
}

/// Whether [tool] answers on this machine. Asking a tool what it is asks
/// whether it is there, so a tool that is not is never started.
Future<bool> toolAnswers(
  Shell shell,
  IosTool tool, {
  required Directory directory,
}) async =>
    await shell.read(tool.executable, tool.arguments, directory: directory) !=
    null;
