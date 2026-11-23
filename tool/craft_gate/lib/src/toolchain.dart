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
/// The release is written once, in the workflow of the hosted run, which is
/// DartCraft's for every Craft Dart repository: a plugin repository's own
/// workflow only calls it. That workflow is a file of the repository the
/// gate's package comes from, so it is found beside the [gatePackage] pub
/// resolved for the repository at [root], the same file in DartCraft itself
/// and in a repository that takes the gate from it.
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
