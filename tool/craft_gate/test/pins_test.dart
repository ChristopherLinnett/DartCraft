import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

/// The machine's own tools, as the tests that run real ones need them.
///
/// With [cache], pub's cache is there: a test that takes a package from a
/// scratch git repository then leaves nothing in the cache of whoever runs
/// it, where every run would otherwise add a clone of a repository that is
/// gone a moment later. And every captured run is kept, so a test reads the
/// very lines a stage read of a real tool and asks the tool nothing a second
/// time.
final class _MachineShell implements Shell {
  _MachineShell({this.cache});

  /// Where pub's cache is for every command, or null for the machine's own.
  final String? cache;

  /// Every captured run, in order, with what it answered.
  final List<({List<String> arguments, RunResult result})> captured = [];

  static final _system = SystemShell();

  /// The command line that runs [executable] with [arguments], through `env`
  /// with the scratch cache when there is one.
  (String, List<String>) _line(String executable, List<String> arguments) =>
      cache == null
      ? (executable, arguments)
      : ('env', ['PUB_CACHE=$cache', executable, ...arguments]);

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
    Duration? timeout,
  }) {
    final (program, words) = _line(executable, arguments);
    return _system.run(
      program,
      words,
      directory: directory,
      environment: environment,
      timeout: timeout,
    );
  }

  @override
  Future<String?> read(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) {
    final (program, words) = _line(executable, arguments);
    return _system.read(program, words, directory: directory);
  }

  @override
  Future<RunResult> capture(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
  }) async {
    final (program, words) = _line(executable, arguments);
    final result = await _system.capture(
      program,
      words,
      directory: directory,
      environment: environment,
    );
    captured.add((arguments: arguments, result: result));
    return result;
  }

  @override
  Future<ToolEnding> endRunning() => _system.endRunning();
}

const _repository = 'https://github.com/ChristopherLinnett/craftbridge';
const _coreCommit = '0fa303b371ca72c93bace4e538c1b432bcdd54a4';
// Not all digits, nor digits about one e, which YAML would type as a number.
const _otherCommit = 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef';
const _dartCraftUrl = 'https://github.com/ChristopherLinnett/DartCraft.git';
const _overridesName = 'pubspec_overrides.yaml';

/// The one override file DartCraft's commit is written in: one anchor, and
/// both DartCraft overrides naming it.
const _oneAnchorOverrides =
    '''
dependency_overrides:
  dart_craft:
    git:
      url: $_dartCraftUrl
      ref: &dart_craft_commit $_coreCommit
  craft_gate:
    git:
      url: $_dartCraftUrl
      ref: *dart_craft_commit
      path: tool/craft_gate
''';

/// The scratch of one test: `tree` is the repository the stage runs over,
/// `coreTree` the stand-in `dart_craft`, a repository of its own beside it,
/// `said` every line the stage had to say, and `shell` every command it ran.
late TestTree tree;
late TestTree coreTree;
late List<String> said;
late RecordingShell shell;

Directory get root => tree.root;
Directory get core => coreTree.root;

void main() {
  // The one stage of the name: a second would make every test here fail.
  Stage theStage() => allStages.singleWhere((stage) => stage.name == 'pins');

  Future<bool> runPins({List<Package>? packages}) => theStage().run(
    Gate(
      root: root,
      packages: packages ?? [Package.read(root)],
      shell: shell,
      say: said.add,
    ),
  );

  void write(String file, String text) => tree.write(file, text);

  String pinPath() => p.join(root.path, parentFile);

  String parentYaml({
    String commit = _coreCommit,
    String? version = '0.1.0',
    String extra = '',
  }) =>
      'craftbridge:\n'
      '  repository: $_repository\n'
      '  commit: $commit\n'
      '${version == null ? '' : '  version: $version\n'}'
      '$extra';

  void writePluginManifest({String extra = ''}) => write(
    Package.manifest,
    'name: plugin_one\n'
    'version: 0.1.0\n'
    'environment:\n'
    '  sdk: ^3.14.0\n'
    'dependencies:\n'
    '  dart_craft: any\n'
    '$extra',
  );

  void writeCore({String commit = _coreCommit, String version = '0.1.0'}) {
    coreTree.write(
      Package.manifest,
      'name: dart_craft\n'
      'version: 0.1.0\n'
      'environment:\n'
      '  sdk: ^3.14.0\n',
    );
    coreTree.write(parentFile, parentYaml(commit: commit, version: version));
  }

  String configPath() => p.join(root.path, '.dart_tool', 'package_config.json');

  /// The stand-in core as pub writes a path dependency's root: relative,
  /// counted from the package configuration's own folder.
  String relativeCore() => p
      .toUri(p.relative(core.path, from: p.join(root.path, '.dart_tool')))
      .toString();

  /// A `package_config.json` of the shape pub writes, pointing the resolved
  /// `dart_craft` at [rootUri], the stand-in core by its relative path when
  /// none is given; [withCore] false leaves the core out of it entirely. Pub
  /// writes a git or a hosted dependency's root as an absolute file URI.
  void writePackageConfig({String? rootUri, bool withCore = true}) {
    final entries = [
      if (withCore)
        {
          'name': 'dart_craft',
          'rootUri': rootUri ?? relativeCore(),
          'packageUri': 'lib/',
          'languageVersion': '3.14',
        },
      {
        'name': 'plugin_one',
        'rootUri': '../',
        'packageUri': 'lib/',
        'languageVersion': '3.14',
      },
    ];
    write(
      p.join('.dart_tool', 'package_config.json'),
      const JsonEncoder.withIndent('  ').convert({
        'configVersion': 2,
        'packages': entries,
        'generator': 'pub',
        'generatorVersion': '3.14.0',
      }),
    );
  }

  /// A fixture plugin repository whose pin agrees with a stand-in core pub
  /// resolved by path: on it every written-once rule fails alone.
  void writeAgreeingPlugin({String manifestExtra = '', String? overrides}) {
    writePluginManifest(extra: manifestExtra);
    write(parentFile, parentYaml());
    writeCore();
    writePackageConfig();
    if (overrides != null) write(_overridesName, overrides);
  }

  setUp(() {
    tree = TestTree.bare();
    coreTree = TestTree.bare();
    said = [];
    shell = RecordingShell();
  });

  tearDown(() {
    for (final each in [tree, coreTree]) {
      each.root.deleteSync(recursive: true);
    }
  });

  group('parent.yaml of every repository', () {
    setUp(() {
      write(Package.manifest, 'name: solo\nenvironment:\n  sdk: ^3.14.0\n');
    });

    test('well formed, and a repository that is no plugin says so in one line', () async {
      write(parentFile, parentYaml());
      expect(await runPins(), isTrue);
      expect(said, [
        'gate: pins: no dart_craft dependency: only the pin itself is checked',
      ]);
      expect(shell.ran, isEmpty, reason: 'no plugin, so nothing resolves');
    });

    test('a release block with both its keys is well formed', () async {
      write(
        parentFile,
        parentYaml(
          extra:
              '  release:\n'
              '    maven: central\n'
              '    swift: https://github.com/ChristopherLinnett/SwiftEffects\n',
        ),
      );
      expect(await runPins(), isTrue);
    });

    test('a short commit fails naming the key', () async {
      write(parentFile, parentYaml(commit: '0fa303b371ca'));
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/commit must be 40 lower-case '
            'hexadecimal characters, as git writes it: 0fa303b371ca',
      ]);
    });

    test('a commit in capitals fails: git writes one spelling', () async {
      write(parentFile, parentYaml(commit: _coreCommit.toUpperCase()));
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/commit must be 40 lower-case '
            'hexadecimal characters, as git writes it: '
            '${_coreCommit.toUpperCase()}',
      ]);
    });

    test('a commit YAML reads as a number fails naming the key, saying what '
        'to write', () async {
      write(parentFile, parentYaml(commit: '1234567'));
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/commit must be text: YAML '
            'reads 1234567 as a number: write it quoted',
      ]);
    });

    test(
      'a version YAML reads as a number fails, saying what to write',
      () async {
        write(parentFile, parentYaml(version: '1.10'));
        expect(await runPins(), isFalse);
        expect(said, [
          'gate: pins: ${pinPath()}: craftbridge/version must be text: YAML '
              'reads 1.10 as a number: write it quoted',
        ]);
      },
    );

    test('a commit of digits behind an anchor is no whole commit, and is '
        'refused saying what to write', () async {
      final digits = '1234567890' * 4;
      write(parentFile, parentYaml(commit: '&commit $digits'));
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/commit must be text: YAML '
            'reads &commit $digits as a number: write it quoted',
      ]);
    });

    test('a missing version fails naming the key', () async {
      write(parentFile, parentYaml(version: null));
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/version is missing',
      ]);
    });

    test('half a release block fails naming the key', () async {
      write(parentFile, parentYaml(extra: '  release:\n    maven: central\n'));
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/release/swift is missing: a '
            'release names both maven and swift',
      ]);
    });

    test('a key out of the shape fails naming the key', () async {
      write(parentFile, parentYaml(extra: '  note: here\n'));
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/note is no key of a parent '
            'pin: expected repository, commit, version or release',
      ]);
    });

    test('a pin file that is no mapping is refused', () async {
      write(parentFile, '- one\n');
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()} is no parent pin: expected a mapping',
      ]);
    });

    test('a pin without the craftbridge section is refused by name', () async {
      write(parentFile, '{}\n');
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge is missing: a pin names its '
            'repository, commit and version',
      ]);
    });

    test('a craftbridge that is no mapping is refused by name', () async {
      write(parentFile, 'craftbridge: here\n');
      expect(await runPins(), isFalse);
      expect(said, ['gate: pins: ${pinPath()}: craftbridge is no mapping']);
    });

    test('a pin without a commit is refused by name', () async {
      write(
        parentFile,
        'craftbridge:\n'
        '  repository: $_repository\n'
        '  version: 0.1.0\n',
      );
      expect(await runPins(), isFalse);
      expect(said, ['gate: pins: ${pinPath()}: craftbridge/commit is missing']);
    });

    test('a pin without a repository is refused by name', () async {
      write(
        parentFile,
        'craftbridge:\n'
        '  commit: $_coreCommit\n'
        '  version: 0.1.0\n',
      );
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/repository is missing',
      ]);
    });

    test('a second section is refused by name', () async {
      write(parentFile, '${parentYaml()}notes: hi\n');
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: notes is no key of a parent pin: expected '
            'craftbridge',
      ]);
    });

    test('a release that is no mapping is refused by name', () async {
      write(parentFile, parentYaml(extra: '  release: central\n'));
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/release is no mapping: it '
            'gives maven and swift',
      ]);
    });

    test('a key out of the release is refused by name', () async {
      write(
        parentFile,
        parentYaml(
          extra:
              '  release:\n'
              '    maven: central\n'
              '    swift: https://github.com/ChristopherLinnett/SwiftEffects\n'
              '    gradle: here\n',
        ),
      );
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/release/gradle is no key of '
            'the release: expected maven or swift',
      ]);
    });

    test('an empty value is refused by name', () async {
      write(parentFile, parentYaml().replaceFirst(_repository, '""'));
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/repository is empty',
      ]);
    });

    test('a value that is a list or a mapping is no text', () async {
      write(parentFile, parentYaml(version: '[0.1.0]'));
      expect(await runPins(), isFalse);
      write(parentFile, parentYaml().replaceFirst(_repository, '{url: here}'));
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/version must be text: YAML '
            'reads it as a list',
        'gate: pins: ${pinPath()}: craftbridge/repository must be text: YAML '
            'reads it as a mapping',
      ]);
    });

    test('a missing pin is refused, never a crash', () async {
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()} is missing: a Craft Dart repository names '
            'the CraftBridge it is built against there',
      ]);
    });

    test('a pin YAML cannot parse is refused, never a crash', () async {
      write(parentFile, parentYaml(version: '[0.1.0'));
      expect(await runPins(), isFalse);
      write(parentFile, '${parentYaml()}  version: 0.1.0\n');
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()} does not parse: While parsing a flow '
            "sequence, expected ',' or ']'.",
        'gate: pins: ${pinPath()} does not parse: Duplicate mapping key.',
      ]);
    });
  });

  group('the reader every user of the pin shares', () {
    test('gives the file, the text of every value and the first twelve', () {
      write(
        parentFile,
        parentYaml(
          extra:
              '  release:\n'
              '    maven: central\n'
              '    swift: https://github.com/ChristopherLinnett/SwiftEffects\n',
        ),
      );
      final pin = Parent.read(root);
      expect(pin.file.path, pinPath());
      expect(
        (pin.repository, pin.commit, pin.version, pin.shortCommit),
        (_repository, _coreCommit, '0.1.0', '0fa303b371ca'),
      );
      expect(
        (pin.release?.maven, pin.release?.swift),
        ('central', 'https://github.com/ChristopherLinnett/SwiftEffects'),
      );
    });

    test('a pin without a release has none', () {
      write(parentFile, parentYaml());
      expect(Parent.read(root).release, isNull);
    });

    // YAML types each of these commits as a number, which would change it:
    // forty digits lose their last ones, and digits about an e become
    // Infinity. Each is a commit git can write, and is read as written.
    for (final commit in [
      '1234567890123456789012345678901234567890',
      '0234567890123456789012345678901234567890',
      '12345678901234567890e2345678901234567890',
    ]) {
      test('a commit YAML would type as a number is read as written: '
          '$commit', () {
        write(parentFile, parentYaml(commit: commit));
        expect(Parent.read(root).commit, commit);
        expect(Parent.read(root).shortCommit, commit.substring(0, 12));
      });
    }

    test('a commit written quoted reads the same', () {
      write(parentFile, parentYaml(commit: "'$_coreCommit'"));
      expect(Parent.read(root).commit, _coreCommit);
    });

    test('the first twelve of any commit name its built parent, under the '
        'folder of built parents', () {
      expect(shortCommitOf(_otherCommit), 'deadbeefdead');
      expect(
        builtParentIn(p.join('built', 'parents'), _otherCommit).path,
        p.join('built', 'parents', 'deadbeefdead'),
      );
    });

    test('the libraries are asked for at a version that names the commit '
        'until the parent has a release, and at its own from then on', () {
      expect(pinnedVersion('0.3.1', _otherCommit), '0.3.1-pin.deadbeefdead');
      write(parentFile, parentYaml());
      expect(Parent.read(root).libraryVersion, '0.1.0-pin.0fa303b371ca');
      write(
        parentFile,
        parentYaml(
          extra:
              '  release:\n'
              '    maven: central\n'
              '    swift: https://github.com/ChristopherLinnett/SwiftEffects\n',
        ),
      );
      expect(Parent.read(root).libraryVersion, '0.1.0');
    });

    test('the folder of built parents is the one the variable names, and '
        'none when it is unset or names nothing', () {
      expect(parentsVariable, 'CRAFTBRIDGE_PARENTS');
      expect(
        parentsFolder({parentsVariable: '/built/parents'}),
        '/built/parents',
      );
      expect(parentsFolder({}), isNull);
      expect(parentsFolder({parentsVariable: ''}), isNull);
      expect(parentsFolder({parentsVariable: '  '}), isNull);
    });

    group('the built parent of the pin', () {
      late Parent pin;
      late String parents;

      setUp(() {
        write(parentFile, parentYaml());
        pin = Parent.read(root);
        parents = p.join(root.path, 'parents');
      });

      test('is the folder named by the first twelve, when it is there', () {
        final built = Directory(p.join(parents, '0fa303b371ca'))
          ..createSync(recursive: true);
        expect(pin.built({parentsVariable: parents}).path, built.path);
      });

      test('is handed over whole, however the variable names the folder', () {
        Directory(p.join(parents, '0fa303b371ca')).createSync(recursive: true);
        final relative = p.relative(parents);
        expect(p.isRelative(relative), isTrue);
        expect(
          p.equals(
            pin.built({parentsVariable: relative}).path,
            p.join(parents, '0fa303b371ca'),
          ),
          isTrue,
        );
        expect(
          p.isAbsolute(pin.built({parentsVariable: relative}).path),
          isTrue,
        );
      });

      test('is refused in the one sentence about an unset variable', () {
        for (final environment in [
          <String, String>{},
          {parentsVariable: ''},
        ]) {
          expect(
            () => pin.built(environment),
            throwsA(
              isA<PinRefusal>().having(
                (refusal) => refusal.message,
                'message',
                'CRAFTBRIDGE_PARENTS is not set: set it to the folder of '
                    'built CraftBridge parents (dart run craft_gate:parent '
                    'build makes one there); an IDE sees it only when started '
                    'from a shell that has it',
              ),
            ),
          );
        }
        // A line that has already named the variable says the fix alone.
        expect(
          parentsNotSetFix,
          'set it to the folder of built CraftBridge parents (dart run '
          'craft_gate:parent build makes one there); an IDE sees it only '
          'when started from a shell that has it',
        );
        expect(
          parentsNotSet,
          'CRAFTBRIDGE_PARENTS is not set: $parentsNotSetFix',
        );
      });

      test('is refused naming the commit, the folder it is not in and the '
          'command that builds it', () {
        Directory(p.join(parents, 'deadbeefdead')).createSync(recursive: true);
        expect(
          () => pin.built({parentsVariable: parents}),
          throwsA(
            isA<PinRefusal>().having(
              (refusal) => refusal.message,
              'message',
              'no built CraftBridge parent for the pinned commit $_coreCommit '
                  'in ${p.join(parents, '0fa303b371ca')}; build that commit '
                  'with dart run craft_gate:parent build',
            ),
          ),
        );
        expect(
          pin.notBuiltIn('{folder}'),
          'no built CraftBridge parent for the pinned commit $_coreCommit in '
          '{folder}; build that commit with dart run craft_gate:parent build',
        );
      });
    });

    group('a run that says it has no parent', () {
      const reason =
          'CRAFT_GATE_NO_PARENT says this run cannot reach the built parent, '
          'as the hosted run cannot until the parent is released';

      test('is the one whose environment holds the setting as true and '
          'names no folder of built parents', () {
        expect(noParentSetting, 'CRAFT_GATE_NO_PARENT');
        expect(runWithoutParent({noParentSetting: 'true'}), reason);
        expect(
          runWithoutParent({noParentSetting: 'true', parentsVariable: ''}),
          reason,
        );
      });

      test('is no other: a run without the setting, or with any other word '
          'in it, has a parent to read', () {
        for (final environment in [
          <String, String>{},
          {noParentSetting: ''},
          {noParentSetting: 'false'},
          {noParentSetting: 'TRUE'},
          {noParentSetting: '1'},
          {'GITHUB_ACTIONS': 'true', 'CI': 'true'},
        ]) {
          expect(runWithoutParent(environment), isNull, reason: '$environment');
        }
      });

      test('is not one that names the folder of built parents, whatever the '
          'setting says: it reads its parent there, or builds it there', () {
        expect(
          runWithoutParent({
            noParentSetting: 'true',
            parentsVariable: '/built/parents',
          }),
          isNull,
        );
      });

      test("is asked of the process's own environment when none is given", () {
        expect(runWithoutParent(), runWithoutParent(Platform.environment));
      });

      test('is the hosted run: the workflow every repository runs its gate '
          'by sets the setting, once, for the whole job', () {
        final workflow = loadYaml(
          File(
            p.join(coreRepository().path, '.github', 'workflows', 'gate.yml'),
          ).readAsStringSync(),
        );
        expect(
          runWithoutParent({
            for (final MapEntry(:key, :value)
                in ((workflow as YamlMap)['env'] as YamlMap).entries)
              '$key': '$value',
          }),
          reason,
        );
      });
    });
  });

  group('the resolved dart_craft', () {
    setUp(() => writeAgreeingPlugin());

    test('that agrees passes in silence', () async {
      expect(await runPins(), isTrue);
      expect(said, isEmpty);
    });

    test('is read only after pub resolved the plugin as its lock names '
        'it', () async {
      expect(await runPins(), isTrue);
      expect(shell.ran.map((each) => (each.command, each.directory.path)), [
        ('dart pub get --enforce-lockfile', root.path),
      ]);
    });

    test('is not read when pub cannot resolve the plugin as locked', () async {
      shell = RecordingShell(exitCodeOf: (_, arguments, _) => 1);
      // The configuration an earlier resolution left names a core that
      // would agree; the stage must not judge by it.
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: plugin_one: its dependencies do not resolve as pubspec.lock '
            'names them',
      ]);
    });

    test('a commit disagreement names both values and both files', () async {
      writeCore(commit: _otherCommit);
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()} and ${p.join(core.path, parentFile)} '
            'disagree on the CraftBridge commit: $_coreCommit is not '
            '$_otherCommit',
      ]);
    });

    test('a version disagreement names both values and both files', () async {
      writeCore(version: '0.2.0');
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()} and ${p.join(core.path, parentFile)} '
            'disagree on the CraftBridge version: 0.1.0 is not 0.2.0',
      ]);
    });

    test('a core pub took by git or hosted, at an absolute folder, is '
        'read', () async {
      writePackageConfig(rootUri: core.uri.toString());
      writeCore(version: '0.2.0');
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()} and ${p.join(core.path, parentFile)} '
            'disagree on the CraftBridge version: 0.1.0 is not 0.2.0',
      ]);
    });

    group('where the released parent is', () {
      const here =
          '  release:\n    maven: central\n    swift: file:///stand-in/one\n';
      const there =
          '  release:\n    maven: central\n    swift: file:///stand-in/two\n';
      const herePlaces = 'maven central, swift file:///stand-in/one';
      const therePlaces = 'maven central, swift file:///stand-in/two';

      for (final (name, own, theirs, ownWords, theirWords) in [
        (
          'a released core under an unreleased plugin',
          '',
          here,
          'no release',
          herePlaces,
        ),
        (
          'a released plugin over an unreleased core',
          here,
          '',
          herePlaces,
          'no release',
        ),
        ('two places', here, there, herePlaces, therePlaces),
      ]) {
        test('$name fails, naming both', () async {
          write(parentFile, parentYaml(extra: own));
          coreTree.write(parentFile, parentYaml(extra: theirs));
          expect(await runPins(), isFalse);
          expect(said, [
            'gate: pins: ${pinPath()} and ${p.join(core.path, parentFile)} '
                'disagree on where the released parent is: $ownWords is not '
                '$theirWords',
          ]);
        });
      }

      test('the same place passes', () async {
        write(parentFile, parentYaml(extra: here));
        coreTree.write(parentFile, parentYaml(extra: here));
        expect(await runPins(), isTrue);
        expect(said, isEmpty);
      });
    });

    test('a dev dependency on the core makes a plugin too', () async {
      writePluginManifest();
      write(
        Package.manifest,
        tree
            .textOf(Package.manifest)
            .replaceFirst('dependencies:', 'dev_dependencies:'),
      );
      writeCore(version: '0.2.0');
      expect(await runPins(), isFalse);
      expect(said.single, contains('disagree on the CraftBridge version'));
    });

    test('a package below the root that depends on the core does not make '
        'the core a plugin', () async {
      write(Package.manifest, 'name: dart_craft\n');
      write(
        p.join('example', Package.manifest),
        'name: dart_craft_example\ndependencies:\n  dart_craft: any\n',
      );
      writeCore(version: '0.2.0');
      expect(
        await runPins(
          packages: [
            Package.read(root),
            Package.read(Directory(p.join(root.path, 'example'))),
          ],
        ),
        isTrue,
      );
      expect(said, [
        'gate: pins: no dart_craft dependency: only the pin itself is checked',
      ]);
    });

    test('no package configuration asks for pub get', () async {
      Directory(p.join(root.path, '.dart_tool')).deleteSync(recursive: true);
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${root.path}: pub has made no package configuration '
            'here: run pub get',
      ]);
    });

    test('a configuration of a folder above is not the repository\'s: pub '
        'writes one at the root of the package it resolved', () async {
      // The plugin lies in a folder of the tree, unresolved, and the tree's
      // own configuration names a core that would agree.
      final nested = Directory(p.join(root.path, 'nested'));
      for (final file in [Package.manifest, parentFile]) {
        write(p.join('nested', file), tree.textOf(file));
      }
      expect(
        await theStage().run(
          Gate(
            root: nested,
            packages: [Package.read(nested)],
            shell: shell,
            say: said.add,
          ),
        ),
        isFalse,
      );
      expect(said, [
        'gate: pins: ${nested.path}: pub has made no package configuration '
            'here: run pub get',
      ]);
    });

    test('a configuration without the core is named', () async {
      writePackageConfig(withCore: false);
      expect(await runPins(), isFalse);
      expect(said, ['gate: pins: ${configPath()}: pub resolved no dart_craft']);
    });

    test('a resolved core that names no folder is named', () async {
      writePackageConfig(rootUri: 'https://pub.dev/dart_craft/');
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${configPath()}: the resolved dart_craft names no '
            'folder: https://pub.dev/dart_craft/',
      ]);
    });

    test('a resolved core without its pin is named', () async {
      coreTree.remove(parentFile);
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${p.join(core.path, parentFile)}: the resolved '
            'dart_craft carries no parent.yaml',
      ]);
    });

    test('a resolved core with a malformed pin is refused by name', () async {
      coreTree.write(parentFile, parentYaml(version: null));
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${p.join(core.path, parentFile)}: craftbridge/version '
            'is missing',
      ]);
    });

    test('a package configuration the Dart tools cannot read is named, in '
        "their words", () async {
      for (final text in [
        'no json',
        '{"configVersion": 2}',
        '{"configVersion": 9, "packages": []}',
      ]) {
        write(p.join('.dart_tool', 'package_config.json'), text);
        expect(await runPins(), isFalse);
      }
      expect(said, [
        'gate: pins: ${root.path}: pub wrote no package configuration the '
            'Dart tools can read: Unexpected character',
        'gate: pins: ${root.path}: pub wrote no package configuration the '
            'Dart tools can read: Missing packages list',
        'gate: pins: ${root.path}: pub wrote no package configuration the '
            'Dart tools can read: Invalid argument (configVersion): '
            'Configuration version 9: Must be 2: 9',
      ]);
    });
  });

  group("DartCraft's commit is written once", () {
    test('one anchor both overrides use passes', () async {
      writeAgreeingPlugin(overrides: _oneAnchorOverrides);
      expect(await runPins(), isTrue);
      expect(said, isEmpty);
    });

    test('one anchor of a commit written quoted, as pub needs one of digits '
        'to be, passes', () async {
      writeAgreeingPlugin(
        overrides: _oneAnchorOverrides.replaceFirst(
          '&dart_craft_commit $_coreCommit',
          "&dart_craft_commit '${'1234567890' * 4}'",
        ),
      );
      expect(await runPins(), isTrue);
      expect(said, isEmpty);
    });

    test('two different commits fail naming both and the file', () async {
      writeAgreeingPlugin(
        overrides: _oneAnchorOverrides
            .replaceFirst(_coreCommit, _otherCommit)
            .replaceFirst(
              '      ref: *dart_craft_commit',
              '      ref: $_coreCommit',
            ),
      );
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${p.join(root.path, _overridesName)}: the dart_craft '
            "override names DartCraft's commit $_otherCommit and the craft_gate "
            "override names $_coreCommit: DartCraft's commit is written once",
      ]);
    });

    // Also what would catch a YAML parser that took two equal literals for
    // one: the stage would then pass them.
    test('two equal strings that are no anchor fail', () async {
      writeAgreeingPlugin(
        overrides:
            '''
dependency_overrides:
  dart_craft:
    git:
      url: $_dartCraftUrl
      ref: $_coreCommit
  craft_gate:
    git:
      url: $_dartCraftUrl
      ref: $_coreCommit
      path: tool/craft_gate
''',
      );
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${p.join(root.path, _overridesName)}: the dart_craft '
            "override and the craft_gate override repeat DartCraft's commit "
            '$_coreCommit instead of naming it once as one anchor and its alias',
      ]);
    });

    test("an override not at DartCraft's commit fails", () async {
      writeAgreeingPlugin(
        overrides: _oneAnchorOverrides.replaceFirst(
          '&dart_craft_commit $_coreCommit',
          '&dart_craft_commit main',
        ),
      );
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${p.join(root.path, _overridesName)}: the dart_craft '
            'override names DartCraft with main: DartCraft is taken at its '
            'commit, 40 lower-case hexadecimal characters, as git writes it',
      ]);
    });

    test('an override from git with no ref fails, in every form', () async {
      writeAgreeingPlugin(
        overrides: _oneAnchorOverrides.replaceFirst(
          '      ref: *dart_craft_commit\n',
          '',
        ),
      );
      expect(await runPins(), isFalse);
      write(
        _overridesName,
        'dependency_overrides:\n  dart_craft:\n    git: $_dartCraftUrl\n',
      );
      expect(await runPins(), isFalse);
      write(
        _overridesName,
        'dependency_overrides:\n  dart_craft:\n    git:\n'
        '      url: $_dartCraftUrl\n      ref:\n',
      );
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${p.join(root.path, _overridesName)}: the craft_gate '
            'override takes DartCraft from git with no ref: DartCraft is taken '
            'at its commit, 40 lower-case hexadecimal characters, as git '
            'writes it',
        for (var form = 0; form < 2; form++)
          'gate: pins: ${p.join(root.path, _overridesName)}: the dart_craft '
              'override takes DartCraft from git with no ref: DartCraft is '
              'taken at its commit, 40 lower-case hexadecimal characters, as '
              'git writes it',
      ]);
    });

    test('a commit of digits written unquoted fails, as pub would', () async {
      final digits = '1234567890' * 4;
      writeAgreeingPlugin(
        overrides: _oneAnchorOverrides.replaceFirst(_coreCommit, digits),
      );
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${p.join(root.path, _overridesName)}: the dart_craft '
            "override's ref, &dart_craft_commit $digits, is no text to YAML, "
            'and pub takes a ref only as text: write the commit quoted',
      ]);
    });

    test(
      'an override file YAML cannot parse is refused, never a crash',
      () async {
        writeAgreeingPlugin(
          overrides: '$_oneAnchorOverrides  dart_craft: {}\n',
        );
        expect(await runPins(), isFalse);
        expect(said, [
          'gate: pins: ${p.join(root.path, _overridesName)} does not parse: '
              'Duplicate mapping key.',
        ]);
      },
    );

    test('the manifest naming a commit fails naming both files and it', () async {
      writeAgreeingPlugin(
        overrides: _oneAnchorOverrides,
        manifestExtra:
            'dev_dependencies:\n'
            '  craft_gate:\n'
            '    git:\n'
            '      url: $_dartCraftUrl\n'
            '      ref: $_otherCommit\n',
      );
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${p.join(root.path, Package.manifest)}: the craft_gate '
            "dependency names DartCraft's commit $_otherCommit: it is written "
            'once, in ${p.join(root.path, _overridesName)}',
      ]);
    });

    test('the manifest taking DartCraft from git fails by name', () async {
      writeAgreeingPlugin(
        overrides: _oneAnchorOverrides,
        manifestExtra:
            'dev_dependencies:\n'
            '  craft_gate:\n'
            '    git: $_dartCraftUrl\n',
      );
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${p.join(root.path, Package.manifest)}: the craft_gate '
            'dependency takes DartCraft from git: only '
            '${p.join(root.path, _overridesName)} names commits',
      ]);
    });

    test("the manifest's own overrides naming a commit fail, with or without "
        'an override file', () async {
      const inTheManifest =
          'dependency_overrides:\n'
          '  dart_craft:\n'
          '    git:\n'
          '      url: $_dartCraftUrl\n'
          '      ref: $_coreCommit\n'
          '  craft_gate:\n'
          '    git: $_dartCraftUrl\n';
      final lines = [
        'gate: pins: ${p.join(root.path, Package.manifest)}: the dart_craft '
            "override names DartCraft's commit $_coreCommit: it is written "
            'once, in ${p.join(root.path, _overridesName)}',
        'gate: pins: ${p.join(root.path, Package.manifest)}: the craft_gate '
            'override takes DartCraft from git: only '
            '${p.join(root.path, _overridesName)} names commits',
      ];
      writeAgreeingPlugin(manifestExtra: inTheManifest);
      expect(await runPins(), isFalse);
      expect(said, lines);
      said.clear();
      writeAgreeingPlugin(
        manifestExtra: inTheManifest,
        overrides: _oneAnchorOverrides,
      );
      expect(await runPins(), isFalse);
      expect(said, lines);
    });

    group('a package below the root', () {
      const example = 'example';

      Future<bool> runWithExample() => runPins(
        packages: [
          Package.read(root),
          Package.read(Directory(p.join(root.path, example))),
        ],
      );

      void writeExample({String extra = ''}) => write(
        p.join(example, Package.manifest),
        'name: plugin_one_example\n'
        'dependencies:\n'
        '  plugin_one: any\n'
        '$extra',
      );

      setUp(() => writeAgreeingPlugin(overrides: _oneAnchorOverrides));

      test('that takes DartCraft as the root gives it passes', () async {
        writeExample(extra: '  dart_craft: any\n');
        expect(await runWithExample(), isTrue);
        expect(said, isEmpty);
      });

      test('whose manifest names the commit again fails naming both '
          'files', () async {
        writeExample(
          extra:
              '  dart_craft:\n'
              '    git:\n'
              '      url: $_dartCraftUrl\n'
              '      ref: $_coreCommit\n',
        );
        expect(await runWithExample(), isFalse);
        expect(said, [
          'gate: pins: ${p.join(root.path, example, Package.manifest)}: the '
              "dart_craft dependency names DartCraft's commit $_coreCommit: it "
              'is written once, in ${p.join(root.path, _overridesName)}',
        ]);
      });

      test('with an override file of its own that takes DartCraft from git '
          'fails naming both files', () async {
        writeExample();
        write(
          p.join(example, _overridesName),
          _oneAnchorOverrides.replaceFirst(
            '      ref: *dart_craft_commit\n',
            '',
          ),
        );
        expect(await runWithExample(), isFalse);
        expect(said, [
          'gate: pins: ${p.join(root.path, example, _overridesName)}: the '
              "dart_craft override names DartCraft's commit "
              '&dart_craft_commit $_coreCommit: it is written once, in '
              '${p.join(root.path, _overridesName)}',
          'gate: pins: ${p.join(root.path, example, _overridesName)}: the '
              'craft_gate override takes DartCraft from git: only '
              '${p.join(root.path, _overridesName)} names commits',
        ]);
      });

      test('with an override file YAML cannot parse is refused, never a '
          'crash', () async {
        writeExample();
        write(p.join(example, _overridesName), 'dependency_overrides: [\n');
        expect(await runWithExample(), isFalse);
        expect(said, [
          'gate: pins: ${p.join(root.path, example, _overridesName)} does '
              'not parse: Expected node content.',
        ]);
      });
    });
  });

  group('pub resolves the core', () {
    late Shell realShell;

    /// Where pub's cache is for these tests: in the scratch, gone with it.
    String cachePath() => p.join(root.path, 'pub-cache');

    Future<void> pubGet() async {
      expect(await realShell.run('dart', ['pub', 'get'], directory: root), 0);
    }

    Future<bool> runRealPins() => theStage().run(
      Gate(
        root: root,
        packages: [Package.read(root)],
        shell: realShell,
        say: said.add,
      ),
    );

    setUp(() {
      realShell = _MachineShell(cache: cachePath());
      writePluginManifest();
      write(parentFile, parentYaml());
      writeCore();
      // The stand-in core is a git repository too, taken from as any other.
      coreTree.commit();
    });

    test('shown for a path dependency', () async {
      write(
        _overridesName,
        'dependency_overrides:\n  dart_craft:\n'
        '    path: ${p.relative(core.path, from: root.path)}\n',
      );
      await pubGet();
      expect(await runRealPins(), isTrue);
      expect(said, isEmpty);
      // The rule holds through the resolution pub itself made: move the
      // plugin off the core's commit and the stage names both files.
      write(parentFile, parentYaml(commit: _otherCommit));
      expect(await runRealPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()} and ${p.join(core.path, parentFile)} '
            'disagree on the CraftBridge commit: $_otherCommit is not '
            '$_coreCommit',
      ]);
    });

    test('shown for a git dependency', () async {
      final head = await SystemShell().read('git', [
        'rev-parse',
        'HEAD',
      ], directory: core);
      write(
        _overridesName,
        'dependency_overrides:\n  dart_craft:\n    git:\n'
        '      url: ${core.path}\n      ref: ${head!.trim()}\n',
      );
      await pubGet();
      expect(await runRealPins(), isTrue);
      expect(said, isEmpty);
      // The core read is pub's clone, in pub's cache, not the stand-in.
      write(parentFile, parentYaml(version: '0.2.0'));
      expect(await runRealPins(), isFalse);
      expect(
        said.single,
        startsWith('gate: pins: ${pinPath()} and ${cachePath()}${p.separator}'),
      );
      expect(
        said.single,
        endsWith(
          '${p.separator}$parentFile disagree on the CraftBridge version: '
          '0.2.0 is not 0.1.0',
        ),
      );
    });
  }, timeout: Timeout(Duration(minutes: 3)));

  test('what pub would publish of the core carries the pin', () async {
    final repo = coreRepository();
    // The publish stage asks pub's dry run about each published package, in
    // its clean copy of the tree; the test reads what that run printed, so
    // the copy and the question stay the stage's own. The root's package is
    // the first it asks about.
    final shell = _MachineShell();
    await runGate(['publish'], root: repo, shell: shell, say: (_) {});
    final dryRuns = [
      for (final run in shell.captured)
        if (run.arguments.contains('--dry-run')) run.result,
    ];
    expect(dryRuns, isNotEmpty, reason: 'the publish stage asked pub');
    // The dry run prints the files it would take as a tree, each with its
    // size. A file at the package's root is a line of the tree's first
    // level, so a pin in a folder below cannot stand in for it.
    final atTheRoot = [
      for (final line in dryRuns.first.stdout.split('\n'))
        if (RegExp(r'^[├└]── (.+?) \([^)]*\)$').firstMatch(line) case final m?)
          m[1],
    ];
    expect(atTheRoot, contains(parentFile));
    expect(
      atTheRoot,
      contains('CHANGELOG.md'),
      reason: 'the listing names files, so the match for the pin is real',
    );
  }, timeout: Timeout(Duration(minutes: 4)));

  test('the stage follows analyze, which resolves what it reads, and comes '
      'before generated and test, which build on the pin', () {
    final names = [for (final stage in allStages) stage.name];
    expect(names.indexOf('pins'), greaterThan(names.indexOf('analyze')));
    for (final later in ['generated', 'test']) {
      expect(names.indexOf('pins'), lessThan(names.indexOf(later)));
    }
    expect(
      theStage().what,
      [
        'parent.yaml is well formed, agrees with the dart_craft pub resolved,',
        "and DartCraft's commit is written once",
      ].join(' '),
    );
  });
}
