import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'gate.dart' show usageError;
import 'parent.dart';
import 'shell.dart';
import 'toolchain.dart';

/// The command line of `dart run craft_gate:doctor`, which takes nothing:
/// every check runs, and there is nothing to name.
const doctorUsage = 'usage: dart run craft_gate:doctor';

/// The Android platform the doctor asks an SDK for: the one a Craft plugin's
/// Gradle build compiles against, its `compileSdk`, as the parent's own build
/// does. No tool reads that level out of a Gradle build file for the doctor,
/// so it is written here as well, and moves when a plugin's build moves.
const androidApiLevel = '37';

/// The Android build tools release that goes with [androidApiLevel].
const androidBuildTools = '37.0.0';

/// Checks every prerequisite of working on the Craft Dart repository at
/// [root] and prints the exact fix for each one missing, changing nothing on
/// the machine: it only asks tools what they are and looks for folders.
///
/// Answers 0 only when every check passes, 1 when one does not, and
/// [usageError] when [arguments] name anything. Each check asks its tool
/// through [shell], or reads a file of [root] or a variable of [environment],
/// the process's own when none is given, so a test stands a machine's gaps in
/// for any of them.
Future<int> runDoctor({
  required List<String> arguments,
  required Directory root,
  required Shell shell,
  required void Function(String line) say,
  Map<String, String>? environment,
}) async {
  if (arguments.isNotEmpty) {
    say(doctorUsage);
    return usageError;
  }
  final surroundings = environment ?? Platform.environment;
  final gaps = <String>[];

  /// Prints one prerequisite: the line that it is there, or the line naming
  /// it as missing with the exact [fix] below it.
  void report(String name, String? fix) {
    if (fix == null) {
      say('doctor: ok       $name');
    } else {
      say('doctor: MISSING  $name');
      say('doctor:          fix: $fix');
      gaps.add(name);
    }
  }

  report(
    'the Flutter release the hosted gate names',
    await _flutterReleaseGap(shell, root),
  );
  final (sdk, noSdk) = await findAndroidSdk(
    shell,
    environment: surroundings,
    directory: root,
  );
  report(
    'Android platform $androidApiLevel',
    sdk == null
        ? noSdk
        : _holdsPlatform(sdk)
        ? null
        : _sdkFix(sdk, 'platforms;android-$androidApiLevel.0'),
  );
  report(
    'Android build tools $androidBuildTools',
    sdk == null
        ? noSdk
        : Directory(p.join(sdk, 'build-tools', androidBuildTools)).existsSync()
        ? null
        : _sdkFix(sdk, 'build-tools;$androidBuildTools'),
  );
  final (_, noJdk) = await findParentJdk(shell, directory: root);
  report('JDK $parentJdkMajor for Gradle', noJdk);
  report(
    xcodeTool.name,
    await toolAnswers(shell, xcodeTool, directory: root) ? null : xcodeTool.fix,
  );
  // What the `ios` stage builds with and builds in, read from the same
  // records the stage reads: Xcode's list of SDKs, and the one listing of
  // the machine's simulators.
  report(
    iosPlatformTool.name,
    await holdsIosPlatform(shell, directory: root) ? null : iosPlatformTool.fix,
  );
  report(
    simulatorRuntimeName,
    await holdsIosSimulatorRuntime(shell, directory: root)
        ? null
        : simulatorRuntimeFix,
  );
  for (final tool in [swiftFormatTool, swiftLintTool]) {
    report(
      tool.name,
      await toolAnswers(shell, tool, directory: root) ? null : tool.fix,
    );
  }
  report(
    'rustup, which runs the Rust toolchain the parent pins',
    await shell.read('rustup', ['--version'], directory: root) == null
        ? 'install rustup from https://rustup.rs; the toolchain the parent '
              'pins, and whatever else its build needs of a machine, the '
              'parent\'s own doctor names with each fix: tools/doctor.sh in '
              'a CraftBridge checkout'
        : null,
  );
  report(
    parentsVariable,
    parentsFolder(surroundings) == null ? parentsNotSetFix : null,
  );
  report('the built parent of the pin', _builtParentGap(root, surroundings));

  if (gaps.isEmpty) {
    say('doctor: passed');
    return 0;
  }
  say('doctor: missing: ${gaps.join(', ')}');
  return 1;
}

/// What stands between the machine's Flutter and the release the hosted gate
/// runs on, which the hosted workflow names once: nothing, or the sentence
/// that says what to do.
Future<String?> _flutterReleaseGap(Shell shell, Directory root) async {
  final (:file, :release, :problem) = await hostedFlutterRelease(root);
  if (file == null || release == null) return problem;
  final answer = await shell.read('flutter', [
    '--version',
    '--machine',
  ], directory: root);
  String? running;
  if (answer != null) {
    try {
      final Object? machine = jsonDecode(answer);
      final Object? version = machine is Map
          ? machine['frameworkVersion']
          : null;
      running = version is String ? version : null;
    } on FormatException {
      running = null;
    }
  }
  if (running == null) {
    return 'install Flutter $release and put its bin on the PATH: '
        '${file.path} names it as the release the hosted gate runs on';
  }
  if (running != release) {
    return 'switch from Flutter $running to Flutter $release, the release '
        '${file.path} names: install it and put its bin first on the PATH';
  }
  return null;
}

/// Why the built parent of the pin of the repository at [root] cannot be
/// found, in the words of the one reader of the pin, or null when it stands.
String? _builtParentGap(Directory root, Map<String, String> environment) =>
    findBuiltParent(root, environment).problem;

/// Whether the SDK in [sdk] holds the platform of [androidApiLevel], under
/// either name the SDK gives one: with its minor version, as it names a
/// platform from API 37 on, or without.
bool _holdsPlatform(String sdk) =>
    Directory(p.join(sdk, 'platforms', 'android-$androidApiLevel.0'))
        .existsSync() ||
    Directory(p.join(sdk, 'platforms', 'android-$androidApiLevel'))
        .existsSync();

/// The fix of a missing SDK package: the SDK's own sdkmanager, told which SDK
/// it installs into, since another one on the PATH installs where no build
/// looks.
String _sdkFix(String sdk, String package) {
  final manager = p.join(sdk, 'cmdline-tools', 'latest', 'bin', 'sdkmanager');
  final install = '"$manager" --sdk_root="$sdk" "$package"';
  if (File(manager).existsSync()) return install;
  return 'install the Android SDK Command-line Tools (Android Studio > '
      'Settings > Android SDK > SDK Tools), then $install';
}
