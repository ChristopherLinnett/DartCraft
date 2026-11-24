import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

const _commit = 'abcdef0123456789abcdef0123456789abcdef01';

void main() {
  /// The repository the doctor is asked about, and the repository its gate
  /// comes from, which holds the hosted workflow: two, as in a plugin
  /// repository.
  late TestTree tree;
  late TestTree gateTree;
  late Directory sandbox;
  late Directory parents;
  late Directory sdk;
  late String jdk;
  late String workflow;
  late Map<String, String> environment;

  /// The stand-in machine: what each tool answers when read, by its command
  /// line, a tool that is not there being absent; and what each JDK's java
  /// answers, by its folder.
  late Map<String, String> reads;
  late Map<String, RunResult> javas;
  late RecordingShell shell;

  Directory root() => tree.root;

  void writeWorkflow(String text) =>
      gateTree.write(p.join('.github', 'workflows', 'gate.yml'), text);

  void writePackageConfig() => tree.write(
    p.join('.dart_tool', 'package_config.json'),
    jsonEncode({
      'configVersion': 2,
      'packages': [
        {
          'name': gatePackage,
          'rootUri': p
              .toUri(p.join(gateTree.root.path, 'tool', 'craft_gate'))
              .toString(),
          'packageUri': 'lib/',
          'languageVersion': '3.14',
        },
      ],
    }),
  );

  Future<(int, List<String>)> doctor({
    List<String> arguments = const [],
    Map<String, String>? machine,
  }) async {
    final said = <String>[];
    shell = RecordingShell(
      readOf: (executable, arguments, _) =>
          reads['$executable ${arguments.join(' ')}'],
      captureOf: (executable, arguments, _) =>
          javas[executable] ??
          (throw ProcessException(executable, arguments, 'No such file', 2)),
    );
    final code = await runDoctor(
      arguments: arguments,
      root: root(),
      shell: shell,
      environment: machine ?? environment,
      say: said.add,
    );
    return (code, said);
  }

  /// The two lines a missing prerequisite called [name] prints with [fix].
  List<String> missing(String name, String fix) => [
    'doctor: MISSING  $name',
    'doctor:          fix: $fix',
  ];

  setUp(() {
    tree = TestTree.bare();
    gateTree = TestTree.bare();
    sandbox = Directory.systemTemp.createTempSync('craft-gate-test-');
    sandbox = Directory(sandbox.resolveSymbolicLinksSync());
    workflow = p.join(gateTree.root.path, '.github', 'workflows', 'gate.yml');
    writeWorkflow('env:\n  FLUTTER_VERSION: "3.50.0"\n');
    writePackageConfig();
    tree.write(
      parentFile,
      'craftbridge:\n'
      '  repository: https://example.invalid/x\n'
      '  commit: $_commit\n'
      '  version: 0.1.0\n',
    );
    parents = Directory(p.join(sandbox.path, 'parents'))..createSync();
    builtParentIn(parents.path, _commit).createSync();
    jdk = p.join(sandbox.path, 'jdk 21');
    sdk = Directory(p.join(sandbox.path, 'android-sdk'))..createSync();
    Directory(p.join(sdk.path, 'platforms', 'android-37.0'))
        .createSync(recursive: true);
    Directory(p.join(sdk.path, 'build-tools', '37.0.0'))
        .createSync(recursive: true);
    File(p.join(sdk.path, 'cmdline-tools', 'latest', 'bin', 'sdkmanager'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('');
    environment = {parentsVariable: parents.path};
    reads = {
      'flutter --version --machine': '{"frameworkVersion": "3.50.0"}',
      'flutter config --machine': jsonEncode({
        'jdk-dir': jdk,
        'android-sdk': sdk.path,
      }),
      'xcodebuild -version': 'Xcode 26.6\n',
      'xcodebuild -showsdks -json': jsonEncode([
        {'platform': 'macosx', 'canonicalName': 'macOS 26.5'},
        {'platform': 'iphoneos', 'canonicalName': 'iOS 26.5'},
        {'platform': 'iphonesimulator', 'canonicalName': 'iOS 26.5'},
      ]),
      'xcrun simctl list --json': jsonEncode({
        'runtimes': [
          {'platform': 'iOS', 'name': 'iOS 26.5', 'isAvailable': true},
        ],
        'devices': <String, Object>{},
      }),
      'xcrun --find swift-format': '/machine/swift-format\n',
      'swiftlint version': '0.65.1\n',
      'rustup --version': 'rustup 1.28.2\n',
    };
    javas = {p.join(jdk, 'bin', 'java'): javaVersion('21')};
  });

  tearDown(() {
    for (final folder in [tree.root, gateTree.root, sandbox]) {
      folder.deleteSync(recursive: true);
    }
  });

  test('a complete machine passes, every prerequisite named, and nothing '
      'on it is changed', () async {
    final (code, said) = await doctor();
    expect(said, [
      'doctor: ok       the Flutter release the hosted gate names',
      'doctor: ok       Android platform 37',
      'doctor: ok       Android build tools 37.0.0',
      'doctor: ok       JDK 21 for Gradle',
      'doctor: ok       Xcode',
      'doctor: ok       Xcode\'s iOS platform',
      'doctor: ok       an iOS simulator runtime',
      'doctor: ok       swift-format',
      'doctor: ok       SwiftLint',
      'doctor: ok       rustup, which runs the Rust toolchain the parent pins',
      'doctor: ok       CRAFTBRIDGE_PARENTS',
      'doctor: ok       the built parent of the pin',
      'doctor: passed',
    ]);
    expect(code, 0);
    // The doctor only asks: it runs no command, and what it asks of each
    // tool is what the tool is, never something that writes.
    expect(shell.ran, isEmpty);
    expect(shell.asked.map((each) => each.command), [
      'flutter --version --machine',
      'flutter config --machine',
      'flutter config --machine',
      'xcodebuild -version',
      'xcodebuild -showsdks -json',
      'xcrun simctl list --json',
      'xcrun --find swift-format',
      'swiftlint version',
      'rustup --version',
    ]);
    expect(shell.captured.map((each) => each.command), [
      '${p.join(jdk, 'bin', 'java')} -version',
    ]);
  });

  test('takes no argument, and checks nothing when given one', () async {
    final (code, said) = await doctor(arguments: ['--fix']);
    expect(code, usageError);
    expect(said, ['usage: dart run craft_gate:doctor']);
    expect(shell.asked, isEmpty);
  });

  group('the Flutter release', () {
    const name = 'the Flutter release the hosted gate names';

    test('is the one the hosted workflow names: a machine on another is told '
        'which to switch to', () async {
      writeWorkflow('env:\n  FLUTTER_VERSION: "9.9.9"\n');
      final (code, said) = await doctor();
      expect(code, 1);
      expect(
        said.take(2),
        missing(
          name,
          'switch from Flutter 3.50.0 to Flutter 9.9.9, the release '
          '$workflow names: install it and put its bin first on the PATH',
        ),
      );
      expect(said.last, 'doctor: missing: $name');
    });

    test('is read beside the gate package, never from a workflow of the '
        'tree the doctor checks that names another release', () async {
      // That tree's own workflow names another release: it is not the hosted
      // run's definition, which stands beside the gate, and is not read.
      tree.write(
        p.join('.github', 'workflows', 'gate.yml'),
        'env:\n  FLUTTER_VERSION: "1.2.3"\n'
        'jobs:\n  dart:\n    uses: owner/DartCraft/.github/workflows/gate.yml@main\n',
      );
      final (code, said) = await doctor();
      expect(code, 0, reason: said.join('\n'));
      expect(said.first, 'doctor: ok       $name');
    });

    test('is named with where to install it on a machine without '
        'Flutter', () async {
      reads.remove('flutter --version --machine');
      final (code, said) = await doctor();
      expect(code, 1);
      expect(
        said.take(2),
        missing(
          name,
          'install Flutter 3.50.0 and put its bin on the PATH: $workflow '
          'names it as the release the hosted gate runs on',
        ),
      );
    });

    test('is a gap of its own when Flutter answers nothing a tool can '
        'read', () async {
      reads['flutter --version --machine'] = 'Flutter 3.50.0, in words';
      final (code, said) = await doctor();
      expect(code, 1);
      expect(said[1], contains('install Flutter 3.50.0'));
    });

    for (final (what, text) in [
      ('no release', 'name: gate\n'),
      ('one YAML reads as a number', 'env:\n  FLUTTER_VERSION: 3.50\n'),
    ]) {
      test('is asked for by name when the workflow names $what', () async {
        writeWorkflow(text);
        final (code, said) = await doctor();
        expect(code, 1);
        expect(
          said.take(2),
          missing(
            name,
            'name it in $workflow, as quoted text: its env FLUTTER_VERSION '
            'is the one place the hosted gate and this doctor read the '
            'release from',
          ),
        );
      });
    }

    test('names the workflow that is missing or does not parse', () async {
      writeWorkflow('env: [unclosed\n');
      var (code, said) = await doctor();
      expect(code, 1);
      expect(said[1], startsWith('doctor:          fix: $workflow does not '));
      File(workflow).deleteSync();
      (code, said) = await doctor();
      expect(code, 1);
      expect(
        said[1],
        startsWith('doctor:          fix: $workflow cannot be read: '),
      );
    });

    test('names the gate package pub has not resolved', () async {
      tree.remove(p.join('.dart_tool', 'package_config.json'));
      final (code, said) = await doctor();
      expect(code, 1);
      expect(
        said.take(2),
        missing(
          name,
          'the workflow that names it lies beside craft_gate, which is not '
          'found: ${root().path}: pub has made no package configuration '
          'here: run pub get',
        ),
      );
    });

    test('is named by the workflow of the repository these tests are '
        'in', () async {
      // The one definition, read at its real place through the real
      // resolution: were the workflow moved, renamed or emptied of its
      // release, the doctor and the hosted run could part, and this fails.
      final repository = coreRepository();
      final (:file, :release, :problem) = await hostedFlutterRelease(
        repository,
      );
      expect(problem, isNull);
      expect(
        file?.path,
        p.join(repository.path, '.github', 'workflows', 'gate.yml'),
      );
      expect(release, matches(RegExp(r'^\d+\.\d+\.\d+$')));
    });
  });

  group('the Android SDK', () {
    String sdkmanager() =>
        p.join(sdk.path, 'cmdline-tools', 'latest', 'bin', 'sdkmanager');

    test('without its platform is given the sdkmanager line that installs '
        'it', () async {
      Directory(p.join(sdk.path, 'platforms', 'android-37.0'))
          .deleteSync(recursive: true);
      final (code, said) = await doctor();
      expect(code, 1);
      expect(
        said.sublist(1, 3),
        missing(
          'Android platform 37',
          '"${sdkmanager()}" --sdk_root="${sdk.path}" '
              '"platforms;android-37.0"',
        ),
      );
      expect(said.last, 'doctor: missing: Android platform 37');
    });

    test('holds its platform under either name the SDK gives one', () async {
      Directory(p.join(sdk.path, 'platforms', 'android-37.0'))
          .renameSync(p.join(sdk.path, 'platforms', 'android-37'));
      final (code, _) = await doctor();
      expect(code, 0);
    });

    test('without its build tools, and with no sdkmanager, is told to '
        'install that first', () async {
      Directory(p.join(sdk.path, 'build-tools', '37.0.0'))
          .deleteSync(recursive: true);
      File(sdkmanager()).deleteSync();
      final (code, said) = await doctor();
      expect(code, 1);
      expect(
        said.sublist(2, 4),
        missing(
          'Android build tools 37.0.0',
          'install the Android SDK Command-line Tools (Android Studio > '
              'Settings > Android SDK > SDK Tools), then "${sdkmanager()}" '
              '--sdk_root="${sdk.path}" "build-tools;37.0.0"',
        ),
      );
    });

    test('that nothing names is asked for, under both checks', () async {
      reads['flutter config --machine'] = jsonEncode({'jdk-dir': jdk});
      final (code, said) = await doctor();
      expect(code, 1);
      const fix =
          'no Android SDK is named: set ANDROID_HOME to the folder of an '
          'Android SDK, or tell Flutter where it is: flutter config '
          '--android-sdk <the SDK\'s folder>';
      expect(said.sublist(1, 5), [
        ...missing('Android platform 37', fix),
        ...missing('Android build tools 37.0.0', fix),
      ]);
    });

    test('is the one a variable names before the one Flutter found, in '
        'the order the Android build reads them', () async {
      final other = Directory(p.join(sandbox.path, 'other-sdk'))..createSync();
      var (code, said) = await doctor(
        machine: {...environment, 'ANDROID_SDK_ROOT': other.path},
      );
      expect(code, 1);
      expect(said[2], contains('--sdk_root="${other.path}"'));
      (code, said) = await doctor(
        machine: {
          ...environment,
          'ANDROID_SDK_ROOT': other.path,
          'ANDROID_HOME': sdk.path,
        },
      );
      expect(code, 0, reason: said.join('\n'));
    });

    test('named by a variable that names no folder is refused by that '
        'name', () async {
      final gone = p.join(sandbox.path, 'gone');
      final (code, said) = await doctor(
        machine: {...environment, 'ANDROID_HOME': gone},
      );
      expect(code, 1);
      expect(
        said[2],
        'doctor:          fix: $gone, the Android SDK ANDROID_HOME names, is '
        'no folder: set ANDROID_HOME to the folder of an Android SDK, or '
        'tell Flutter where it is: flutter config --android-sdk <the SDK\'s '
        'folder>',
      );
    });
  });

  group('the JDK', () {
    const name = 'JDK 21 for Gradle';
    const fix =
        'install a JDK 21 and point Flutter at it: flutter config --jdk-dir '
        '<the JDK\'s folder>; the parent\'s Gradle build runs on JDK 21';

    test('of another major is refused by its own answer', () async {
      javas[p.join(jdk, 'bin', 'java')] = javaVersion('26');
      final (code, said) = await doctor();
      expect(code, 1);
      expect(
        said.sublist(3, 5),
        missing(
          name,
          'the JDK Flutter uses at $jdk answers version 26, not 21: $fix',
        ),
      );
    });

    test('is the one Flutter builds with, read from the line of its answer '
        'that names a version', () async {
      javas[p.join(jdk, 'bin', 'java')] = const RunResult(
        0,
        '',
        'Picked up JAVA_TOOL_OPTIONS: -Dfile.encoding=UTF-8\n'
            'openjdk version "21.0.10" 2026-01-20\n'
            'OpenJDK Runtime Environment (build 21.0.10+7)\n',
      );
      final (code, said) = await doctor();
      expect(code, 0, reason: said.join('\n'));
    });

    test('that Flutter does not name is asked for', () async {
      reads['flutter config --machine'] = jsonEncode({'android-sdk': sdk.path});
      final (code, said) = await doctor();
      expect(code, 1);
      expect(
        said.sublist(3, 5),
        missing(name, 'Flutter names no JDK it builds with: $fix'),
      );
    });

    for (final (what, answer) in [
      ('holds no java', null),
      ('fails', const RunResult(1, '', 'broken')),
      ('names no version', const RunResult(0, '', 'hello')),
    ]) {
      test('whose java $what is refused by its folder', () async {
        if (answer == null) {
          javas.clear();
        } else {
          javas[p.join(jdk, 'bin', 'java')] = answer;
        }
        final (code, said) = await doctor();
        expect(code, 1);
        expect(
          said.sublist(3, 5),
          missing(
            name,
            'the JDK Flutter uses at $jdk does not answer java -version: '
            '$fix',
          ),
        );
      });
    }
  });

  test('a machine without Xcode is told how to install and select '
      'it', () async {
    reads.remove('xcodebuild -version');
    final (code, said) = await doctor();
    expect(code, 1);
    expect(
      said.sublist(4, 6),
      missing(
        'Xcode',
        'install Xcode and select it: sudo xcode-select -s '
            '/Applications/Xcode.app, then sudo xcodebuild -runFirstLaunch',
      ),
    );
  });

  test('a machine without Xcode\'s iOS platform is told how to add it, from '
      'the same record the `ios` stage builds by', () async {
    reads['xcodebuild -showsdks -json'] = jsonEncode([
      {'platform': 'macosx', 'canonicalName': 'macOS 26.5'},
    ]);
    final (code, said) = await doctor();
    expect(code, 1);
    expect(
      said.sublist(5, 7),
      missing(
        'Xcode\'s iOS platform',
        'add it to Xcode: xcodebuild -downloadPlatform iOS, or download the '
            'iOS platform in Xcode under Settings > Components',
      ),
    );
  });

  test('a machine whose simulators stand on no usable iOS runtime is told '
      'where to add one, from the same listing the `ios` stage names its '
      'simulator out of', () async {
    reads['xcrun simctl list --json'] = jsonEncode({
      'runtimes': [
        {'platform': 'iOS', 'name': 'iOS 17.0', 'isAvailable': false},
      ],
      'devices': <String, Object>{},
    });
    final (code, said) = await doctor();
    expect(code, 1);
    expect(
      said.sublist(6, 8),
      missing(
        'an iOS simulator runtime',
        'add one: xcodebuild -downloadPlatform iOS, or download an iOS '
            'simulator runtime in Xcode under Settings > Components',
      ),
    );
  });

  test(
    'a machine without swift-format is told which Xcode brings it',
    () async {
      reads.remove('xcrun --find swift-format');
      final (code, said) = await doctor();
      expect(code, 1);
      expect(
        said.sublist(7, 9),
        missing(
          'swift-format',
          'select an Xcode that brings it, Xcode 16 or later: sudo '
              'xcode-select -s /Applications/Xcode.app',
        ),
      );
    },
  );

  test('a machine without SwiftLint is told where to get it, and who names '
      'the release the parent pins', () async {
    reads.remove('swiftlint version');
    final (code, said) = await doctor();
    expect(code, 1);
    expect(
      said.sublist(8, 10),
      missing(
        'SwiftLint',
        'install it as https://github.com/realm/SwiftLint says; the '
            'parent\'s own doctor, tools/doctor.sh in a CraftBridge '
            'checkout, names the release it pins',
      ),
    );
  });

  test('a machine without rustup is told where to get it, and who names '
      'what else the parent\'s build needs', () async {
    reads.remove('rustup --version');
    final (code, said) = await doctor();
    expect(code, 1);
    expect(
      said.sublist(9, 11),
      missing(
        'rustup, which runs the Rust toolchain the parent pins',
        'install rustup from https://rustup.rs; the toolchain the parent '
            'pins, and whatever else its build needs of a machine, the '
            'parent\'s own doctor names with each fix: tools/doctor.sh in a '
            'CraftBridge checkout',
      ),
    );
  });

  group('the built parent', () {
    test('cannot be found where CRAFTBRIDGE_PARENTS is not set, which both '
        'checks say in the decided words', () async {
      final (code, said) = await doctor(machine: {parentsVariable: ' '});
      expect(code, 1);
      expect(said.sublist(10), [
        ...missing(
          'CRAFTBRIDGE_PARENTS',
          'set it to the folder of built CraftBridge parents (dart run '
              'craft_gate:parent build makes one there); an IDE sees it only '
              'when started from a shell that has it',
        ),
        ...missing('the built parent of the pin', parentsNotSet),
        'doctor: missing: CRAFTBRIDGE_PARENTS, the built parent of the pin',
      ]);
    });

    test('that is not built is named by its commit, its folder and the '
        'command that builds it', () async {
      final folder = builtParentIn(parents.path, _commit)..deleteSync();
      final (code, said) = await doctor();
      expect(code, 1);
      expect(
        said.sublist(11, 13),
        missing(
          'the built parent of the pin',
          'no built CraftBridge parent for the pinned commit $_commit in '
              '${folder.path}; build that commit with dart run '
              'craft_gate:parent build',
        ),
      );
    });

    test('of a pin that cannot be read is refused in the words of the '
        'reader of the pin', () async {
      tree.write(parentFile, 'craftbridge:\n  commit: $_commit\n');
      final (code, said) = await doctor();
      expect(code, 1);
      expect(
        said.sublist(11, 13),
        missing(
          'the built parent of the pin',
          '${p.join(root().path, parentFile)}: craftbridge/repository is '
              'missing',
        ),
      );
    });
  });

  test('every gap at once is named, each with its fix, and all of them in '
      'the last line', () async {
    Directory(p.join(sdk.path, 'platforms', 'android-37.0'))
        .deleteSync(recursive: true);
    builtParentIn(parents.path, _commit).deleteSync();
    reads
      ..remove('xcodebuild -version')
      ..remove('swiftlint version');
    final (code, said) = await doctor();
    expect(code, 1);
    expect(said.where((line) => line.startsWith('doctor: MISSING')), [
      'doctor: MISSING  Android platform 37',
      'doctor: MISSING  Xcode',
      'doctor: MISSING  SwiftLint',
      'doctor: MISSING  the built parent of the pin',
    ]);
    expect(
      said.last,
      'doctor: missing: Android platform 37, Xcode, SwiftLint, the built '
      'parent of the pin',
    );
  });
}
