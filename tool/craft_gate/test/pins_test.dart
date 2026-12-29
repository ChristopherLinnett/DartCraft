import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

const _repository = 'https://github.com/ChristopherLinnett/craftbridge';
const _coreCommit = '0fa303b371ca72c93bace4e538c1b432bcdd54a4';
// Not all digits, nor digits about one e, which YAML would type as a number.
const _otherCommit = 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef';
const _overridesName = overridesFile;

/// The scratch of one test: `tree` is the repository the stage runs over,
/// `said` every line the stage had to say, and `shell` every command it ran.
late TestTree tree;
late List<String> said;
late RecordingShell shell;

Directory get root => tree.root;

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

  /// The one workspace of one repository: the root manifest resolving both
  /// packages, the core, and a plugin that takes the core, with the pin at
  /// the root. [pluginExtra] writes more of the plugin's manifest;
  /// [secondPlugin] stands another plugin beside them; [coreDependsOnPlugin]
  /// makes the core take a plugin, which no edge of the tree may.
  void writeWorkspace({
    String pluginExtra = '',
    bool secondPlugin = false,
    bool coreDependsOnPlugin = false,
  }) {
    write(
      Package.manifest,
      'name: craft_workspace\npublish_to: none\n'
      'workspace:\n  - packages/dart_craft\n  - packages/plugin_one\n'
      '${secondPlugin ? '  - packages/plugin_two\n' : ''}',
    );
    write(parentFile, parentYaml());
    write(
      'packages/dart_craft/${Package.manifest}',
      'name: dart_craft\nversion: 0.1.0\nresolution: workspace\n'
          '${coreDependsOnPlugin ? 'dependencies:\n  plugin_one: any\n' : ''}',
    );
    write(
      'packages/plugin_one/${Package.manifest}',
      'name: plugin_one\nversion: 0.1.0\nresolution: workspace\n'
          'dependencies:\n  dart_craft: ^0.1.0\n$pluginExtra',
    );
    if (secondPlugin) {
      write(
        'packages/plugin_two/${Package.manifest}',
        'name: plugin_two\nversion: 0.1.0\nresolution: workspace\n'
            'dependencies:\n  dart_craft: ^0.1.0\n',
      );
    }
  }

  /// The workspace [writeWorkspace] writes, as the gate reads a repository's
  /// packages: the root manifest and every member's that the test has made.
  List<Package> workspacePackages() => [
    Package.read(root),
    for (final folder in const [
      'packages/dart_craft',
      'packages/plugin_one',
      'packages/plugin_two',
      'packages/plugin_one/example',
      'tool/craft_gate',
    ])
      if (File(p.join(root.path, folder, Package.manifest)).existsSync())
        Package.read(Directory(p.join(root.path, folder))),
  ];

  setUp(() {
    tree = TestTree.bare();
    said = [];
    shell = RecordingShell();
  });

  tearDown(() {
    tree.root.deleteSync(recursive: true);
  });

  group('parent.yaml of every repository', () {
    setUp(() {
      write(Package.manifest, 'name: solo\nenvironment:\n  sdk: ^3.14.0\n');
    });

    test(
      'well formed passes in silence, and asks nothing of the machine',
      () async {
        write(parentFile, parentYaml());
        expect(await runPins(), isTrue);
        expect(said, isEmpty);
        expect(
          shell.ran,
          isEmpty,
          reason: 'the pin is read, no tool is asked anything',
        );
      },
    );

    test('a release block with both its keys is well formed', () async {
      write(
        parentFile,
        parentYaml(
          extra:
              '  release:\n'
              '    maven: central\n'
              '    swift: https://github.com/ChristopherLinnett/craftbridge\n',
        ),
      );
      expect(await runPins(), isTrue);
    });

    test(
      'a release block that says how its files lie is well formed, and '
      'one whose pattern YAML reads as a list is refused saying so',
      () async {
        const release =
            '  release:\n'
            '    maven: https://github.com/ChristopherLinnett/craftbridge/releases/download\n'
            '    swift: https://github.com/ChristopherLinnett/craftbridge\n'
            '    pattern: ';
        write(
          parentFile,
          parentYaml(
            extra: '$release"[revision]/[artifact]-[revision].[ext]"\n',
          ),
        );
        expect(await runPins(), isTrue);
        expect(
          Parent.read(root).release?.pattern,
          '[revision]/[artifact]-[revision].[ext]',
        );
        write(parentFile, parentYaml(extra: '$release[revision]\n'));
        expect(await runPins(), isFalse);
        expect(said, [
          'gate: pins: ${pinPath()}: craftbridge/release/pattern must be text: '
              'YAML reads it as a list',
        ]);
      },
    );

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
              '    swift: https://github.com/ChristopherLinnett/craftbridge\n'
              '    gradle: here\n',
        ),
      );
      expect(await runPins(), isFalse);
      expect(said, [
        'gate: pins: ${pinPath()}: craftbridge/release/gradle is no key of '
            'the release: expected maven, pattern or swift',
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

    test('a pin that is not UTF-8 is refused, never a crash', () async {
      File(pinPath())
          .writeAsBytesSync([...'${parentYaml()}# caf'.codeUnits, 0xe9, 0x0a]);
      expect(await runPins(), isFalse);
      expect(
        said.single,
        startsWith('gate: pins: ${pinPath()} cannot be read: '),
      );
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
              '    swift: https://github.com/ChristopherLinnett/craftbridge\n',
        ),
      );
      final pin = Parent.read(root);
      expect(pin.file.path, pinPath());
      expect(
        (pin.repository, pin.commit, pin.version, pin.shortCommit),
        (_repository, _coreCommit, '0.1.0', '0fa303b371ca'),
      );
      expect(
        (pin.release?.maven, pin.release?.pattern, pin.release?.swift),
        ('central', null, 'https://github.com/ChristopherLinnett/craftbridge'),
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
              '    swift: https://github.com/ChristopherLinnett/craftbridge\n',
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

      test('is the hosted run: the workflow of the repository sets the '
          'setting, once, for the whole job', () {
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

      test('the hosted run takes no key and is called by no other '
          'repository: every package resolves from the checkout and from '
          'pub.dev', () {
        final workflow = loadYaml(
          File(
            p.join(coreRepository().path, '.github', 'workflows', 'gate.yml'),
          ).readAsStringSync(),
        ) as YamlMap;
        expect(
          (workflow['on'] as YamlMap).keys,
          isNot(contains('workflow_call')),
        );
        // Every text the workflow holds, at any depth.
        Iterable<String> texts(Object? node) sync* {
          if (node is String) yield node;
          if (node is YamlMap) {
            for (final MapEntry(:key, :value) in node.entries) {
              yield* texts(key);
              yield* texts(value);
            }
          }
          if (node is YamlList) {
            for (final item in node) {
              yield* texts(item);
            }
          }
        }

        expect(
          texts(workflow).where((text) => text.contains('secrets.')),
          isEmpty,
        );
      });
    });
  });

  group('the one pin, and no file that overrides it', () {
    setUp(() => writeWorkspace());

    test('the root pin alone passes in silence', () async {
      expect(await runPins(packages: workspacePackages()), isTrue);
      expect(said, isEmpty);
    });

    test('a second parent.yaml under packages/ fails naming it', () async {
      write(
        'packages/plugin_one/$parentFile',
        parentYaml(commit: _otherCommit),
      );
      expect(await runPins(packages: workspacePackages()), isFalse);
      expect(said, [
        'gate: pins: packages/plugin_one/$parentFile: the one $parentFile '
            "is the root's: a package takes the commit the root pins, and "
            'the generated pin files carry it to Gradle and to the Swift '
            'tools',
      ]);
    });

    test(
      'a pubspec_overrides.yaml beside a manifest fails naming it',
      () async {
        write(
          'packages/plugin_one/$_overridesName',
          'dependency_overrides:\n  dart_craft:\n    path: ../dart_craft\n',
        );
        expect(await runPins(packages: workspacePackages()), isFalse);
        expect(said, [
          'gate: pins: packages/plugin_one/$_overridesName: no $_overridesName '
              'has a place in a pub workspace: pub refuses to override a '
              'package the workspace resolves, so the file could only ever lie '
              'about where a package comes from',
        ]);
      },
    );

    test('one run names a second pin and an override together', () async {
      write('packages/dart_craft/$parentFile', parentYaml());
      write(
        _overridesName,
        'dependency_overrides:\n  craft_gate:\n    path: tool/craft_gate\n',
      );
      expect(await runPins(packages: workspacePackages()), isFalse);
      expect(said[0], startsWith('gate: pins: packages/dart_craft/'));
      expect(said[1], startsWith('gate: pins: $_overridesName:'));
      expect(said.length, 2);
    });
  });

  group('the recordings a move of the pin makes again', () {
    setUp(() => writeWorkspace());

    test('registered soundly, pass in silence', () async {
      write(
        gateFile,
        'recordings:\n'
        '  - name: sessions\n'
        '    folder: packages/plugin_one/test/fixtures\n'
        '    command: [dart, run, packages/plugin_one/tool/record.dart]\n',
      );
      expect(await runPins(packages: workspacePackages()), isTrue);
      expect(said, isEmpty);
    });

    test('registered so that a move could not run them, fail naming each '
        'problem, as the move would refuse them', () async {
      write(
        gateFile,
        'recordings:\n'
        '  - name: sessions\n'
        '    folder: ../fixtures\n'
        '    command: dart run tool/record.dart\n',
      );
      expect(await runPins(packages: workspacePackages()), isFalse);
      expect(said, [
        "gate: pins: $gateFile $recordingsSection: sessions: its folder "
            "`../fixtures` climbs out of the repository's root",
        'gate: pins: $gateFile $recordingsSection: sessions: its command is '
            'no list of the words to run',
      ]);
    });
  });

  group('no package takes a sibling', () {
    setUp(() => writeWorkspace());

    test(
      'a plugin on the core, and the core on none of them, passes',
      () async {
        expect(await runPins(packages: workspacePackages()), isTrue);
        expect(said, isEmpty);
      },
    );

    test(
      'a plugin on a sibling fails naming the manifest and the line',
      () async {
        writeWorkspace(secondPlugin: true, pluginExtra: '  plugin_two: any\n');
        expect(await runPins(packages: workspacePackages()), isFalse);
        expect(said, [
          'gate: pins: packages/plugin_one/${Package.manifest}:6: plugin_two '
              'is a sibling of the package this manifest is: a plugin depends '
              'on dart_craft, and on no other package under packages/, and '
              'dart_craft depends on none of them',
        ]);
      },
    );

    test('a dev dependency on a sibling fails too, at its own line', () async {
      writeWorkspace(
        secondPlugin: true,
        pluginExtra: 'dev_dependencies:\n  plugin_two: any\n',
      );
      expect(await runPins(packages: workspacePackages()), isFalse);
      expect(
        said.single,
        startsWith('gate: pins: packages/plugin_one/${Package.manifest}:7:'),
      );
    });

    test(
      'the core taking a plugin fails naming the manifest and the line',
      () async {
        writeWorkspace(coreDependsOnPlugin: true);
        expect(await runPins(packages: workspacePackages()), isFalse);
        expect(said, [
          'gate: pins: packages/dart_craft/${Package.manifest}:5: plugin_one '
              'is a sibling of the package this manifest is: a plugin depends '
              'on dart_craft, and on no other package under packages/, and '
              'dart_craft depends on none of them',
        ]);
      },
    );

    test('an example takes its own package and the core, and passes', () async {
      write(
        'packages/plugin_one/example/${Package.manifest}',
        'name: plugin_one_example\npublish_to: none\n'
            'resolution: workspace\n'
            'dependencies:\n  plugin_one:\n    path: .\n'
            '  dart_craft: ^0.1.0\n',
      );
      expect(await runPins(packages: workspacePackages()), isTrue);
      expect(said, isEmpty);
    });

    test('an example that takes a sibling of its package fails naming its '
        'manifest and the line', () async {
      writeWorkspace(secondPlugin: true);
      write(
        'packages/plugin_one/example/${Package.manifest}',
        'name: plugin_one_example\npublish_to: none\n'
            'resolution: workspace\n'
            'dependencies:\n  plugin_one:\n    path: ../\n'
            '  plugin_two: any\n',
      );
      expect(await runPins(packages: workspacePackages()), isFalse);
      expect(said, [
        'gate: pins: packages/plugin_one/example/${Package.manifest}:7: '
            'plugin_two is a sibling of the package this manifest is: a '
            'plugin depends on dart_craft, and on no other package under '
            'packages/, and dart_craft depends on none of them',
      ]);
    });

    test(
      'a member outside packages/ takes any package of the workspace',
      () async {
        write(
          'tool/craft_gate/${Package.manifest}',
          'name: craft_gate\nversion: 0.1.0\nresolution: workspace\n'
              'dependencies:\n  dart_craft: any\n',
        );
        expect(await runPins(packages: workspacePackages()), isTrue);
        expect(said, isEmpty);
      },
    );
  });

  test('the stage follows analyze, which resolves what it reads, and comes '
      'before generated and test, which build on the pin', () {
    final names = [for (final stage in allStages) stage.name];
    expect(names.indexOf('pins'), greaterThan(names.indexOf('analyze')));
    for (final later in ['generated', 'test']) {
      expect(names.indexOf('pins'), lessThan(names.indexOf(later)));
    }
    expect(
      theStage().what,
      'one well formed parent.yaml at the root, no override file anywhere, '
      'and no sibling edge between the packages',
    );
  });
}
