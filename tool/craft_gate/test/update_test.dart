import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

const _facade =
    'rust/effects/craftbridge-effects-codegen/generated/facade-model.json';
const _surface =
    'rust/effects/craftbridge-effects-codegen/generated/api-surface.json';

/// The stand-in of the parent's own program, which a build of the parent's
/// Rust reports to Cargo's JSON messages.
const _program = '/stand-in/craftbridge-effects-codegen';

/// What the parent's program prints when two surfaces are the same.
const _same = '# 0 added, 0 removed, 0 changed, 0 breaking\n';

const _oldPackageVersion = '0.5.0';
const _newPackageVersion = '0.6.0';

String _commitOf(Directory repository, [String name = 'HEAD']) =>
    (Process.runSync('git', [
              'rev-parse',
              name,
            ], workingDirectory: repository.path).stdout
            as String)
        .trim();

/// What every file of [root], the git folder aside, holds, by its path.
Map<String, String> _snapshot(Directory root) => {
  for (final entity in root.listSync(recursive: true, followLinks: false))
    if (entity is File &&
        !p.split(p.relative(entity.path, from: root.path)).contains('.git'))
      p.relative(entity.path, from: root.path): entity.readAsStringSync(),
};

/// [said] but for the lines of the command's own clone being made, which a
/// run's first resolving of a commit says and a test of what follows it does
/// not read.
List<String> _withoutCloning(List<String> said) => [
  for (final line in said)
    if (!line.startsWith('parent: cloning ')) line,
];

/// What the command says after the gate has refused the machine, in its own
/// words, before anything was written.
const _gateRefusesMachine =
    'update: the gate, which runs last, would refuse this machine: nothing '
    'changed.';

/// A stage that asks of the machine, before it builds anything, what a
/// native stage asks: it says [refusal] and does not hold, and it passes when
/// it runs. [skipped] is why this run cannot make it, as the gate skips a
/// stage for.
Stage _refusingStage(String refusal, {String? skipped}) => Stage(
  'native',
  'a stand-in stage that needs a machine',
  (_) async => true,
  missing: (_) async => skipped,
  beforehand: (gate) async {
    gate.say(refusal);
    return false;
  },
);

/// What the command says when a run to another commit finds the move to
/// [pin] standing in [world]'s repository uncommitted.
String _standingRefusal(_World world, String pin) =>
    'update: ${p.join(world.repo.root.path, parentFile)} names $pin, and the '
    'last commit ${world.old}: the move to it is not committed. Commit it, or '
    'put back what it wrote as the last commit holds it, before moving again: '
    'each move is a commit of its own.';

/// What the command says when a run to another commit finds the move to
/// [pin] stopped before its end in [world]'s repository.
String _stoppedRefusal(_World world, String pin) =>
    'update: ${p.join(world.repo.root.path, parentFile)} names $pin, and the '
    'last commit ${world.old}: the move to it stopped before its end. Finish '
    'it with dart run craft_gate:update ${pin.substring(0, 12)} before moving '
    'again, or put back what it wrote as the last commit holds it; committed '
    'as it stands, it would pass for a move that was made.';

/// What a run on the pin says of a move to it from [from] that stands
/// uncommitted.
String _ungated(String from) =>
    'update: the move to it from ${from.substring(0, 12)} is not committed: '
    'gate it before it is, as a move that stopped while the gate ran was '
    'not: dart run craft_gate:gate';

/// The paths of the files that differ between two snapshots.
Set<String> _changed(Map<String, String> before, Map<String, String> after) => {
  for (final path in {...before.keys, ...after.keys})
    if (before[path] != after[path]) path,
};

/// A scratch world: a CraftBridge of three commits on its `main` and one
/// beside it, the built parents of some of them, the repository under
/// update, and a stand-in for every tool the command runs but git.
final class _World {
  _World({this.plugin = false}) {
    sandbox = Directory(
      Directory.systemTemp
          .createTempSync('craft-gate-update-')
          .resolveSymbolicLinksSync(),
    );
    parents = Directory(p.join(sandbox.path, 'parents'))..createSync();
    environment = {parentsVariable: parents.path};

    craftbridge = TestTree.bare()
      ..git(['symbolic-ref', 'HEAD', 'refs/heads/main']);
    old = _craftbridgeCommit('0.1.0', 'one');
    next = _craftbridgeCommit('0.2.0', 'two');
    craftbridge.git(['checkout', '--quiet', '-b', 'side']);
    beside = _craftbridgeCommit('0.3.0', 'beside');
    craftbridge.git(['checkout', '--quiet', 'main']);
    later = _craftbridgeCommit('0.2.0', 'three');
    for (final commit in [old, next]) {
      built(commit);
    }

    repo = TestTree.bare();
    cores = Directory(p.join(sandbox.path, 'cores'));
    dartcraft = TestTree.bare()
      ..git(['symbolic-ref', 'HEAD', 'refs/heads/main']);
    if (plugin) {
      // DartCraft's main: the commit taken, one built against the next
      // CraftBridge commit, and its head, built against the same; and one
      // beside main that main does not reach.
      dartcraftOld = _dartcraftCommit(old);
      dartcraftMerged = _dartcraftCommit(next);
      dartcraftNew = _dartcraftCommit(next);
      dartcraft.git(['checkout', '--quiet', '-b', 'side']);
      dartcraftBeside = _dartcraftCommit(next);
      dartcraft.git(['checkout', '--quiet', 'main']);
      // A DartCraft pub might resolve that the repository's own does not
      // name, to stand for a resolution that disagrees with it.
      _core(dartcraftStray, craftbridge: later);
      repo
        ..write(
          'pubspec.yaml',
          'name: demo_plugin\n'
              'version: $_oldPackageVersion\n'
              'dependencies:\n'
              '  flutter:\n'
              '    sdk: flutter\n'
              '  dart_craft: ^0.3.0\n',
        )
        ..write(
          'pubspec_overrides.yaml',
          '# Where DartCraft is taken from.\n'
              'dependency_overrides:\n'
              '  dart_craft:\n'
              '    git:\n'
              '      url: &url ${dartcraft.root.path}\n'
              '      ref: &dartcraft "$dartcraftOld"\n'
              '      path: .\n'
              '  craft_gate:\n'
              '    git:\n'
              '      url: *url\n'
              '      ref: *dartcraft\n'
              '      path: tool/craft_gate\n',
        )
        ..write('pubspec.lock', 'resolved: $dartcraftOld\n');
    } else {
      repo.write(
        'pubspec.yaml',
        'name: demo_core\nversion: $_oldPackageVersion\n'
            'environment:\n  sdk: ^3.14.0\n',
      );
    }
    repo
      ..write(
        'CHANGELOG.md',
        '# Changelog\n\n## $_oldPackageVersion\n\nPre-release.\n\n'
            '- Built against CraftBridge `${old.substring(0, 12)}`.\n',
      )
      ..write(
        parentFile,
        '# The CraftBridge this is built against.\n'
        'craftbridge:\n'
        '  repository: ${craftbridge.root.path}\n'
        '  commit: $old\n'
        '  version: 0.1.0\n',
      )
      ..write(
        gateFile,
        'generators:\n'
        '  - name: pin-text\n'
        '    folder: lib/generated\n'
        '    command: [stand-in-generator, pin-text]\n',
      )
      ..write(
        'lib/generated/pin.txt',
        '// @generated by pin-text: do not edit by hand.\n$old\n',
      )
      ..write('lib/hand.dart', '// hand-written\n')
      ..commit();

    shell = RecordingShell(
      real: const {'git', 'rsync', 'chmod'},
      readOf: (executable, arguments, _) =>
          '$executable ${arguments.join(' ')}' == 'flutter config --machine'
          ? jsonEncode({'jdk-dir': jdk, 'android-sdk': sandbox.path})
          : null,
      captureOf: _capture,
      exitCodeOf: _run,
    );
  }

  /// Whether the repository under update takes CraftBridge through the core.
  final bool plugin;

  late final Directory sandbox;
  late final Directory parents;
  late final Map<String, String> environment;

  /// The scratch CraftBridge, and its commits: the pin, the next commit of
  /// `main`, one beside `main` that it does not reach, and a later one.
  late final TestTree craftbridge;
  late final String old, next, beside, later;

  /// The repository under update.
  late final TestTree repo;

  /// The `dart_craft` a plugin repository resolves, by DartCraft's commit.
  late final Directory cores;

  /// The scratch DartCraft a plugin repository takes `dart_craft` from.
  late final TestTree dartcraft;

  /// Its commits: the one taken, built against [old]; one of its `main`
  /// built against [next]; the head of its `main`, built against [next] too;
  /// and one beside `main`, built against [next], that `main` does not reach.
  late final String dartcraftOld, dartcraftMerged, dartcraftNew;
  late final String dartcraftBeside;

  /// A DartCraft commit no repository holds, built against [later], which pub
  /// resolves when a test sets [resolveTo] to it.
  final String dartcraftStray = 'd3' * 20;

  var _dartcraftCommits = 0;

  /// The DartCraft commit pub resolves the next time it runs, whatever the
  /// override file names, or null for the one it names.
  String? resolveTo;

  /// Whether the stand-in of `cargo` cannot start, as on a machine with no
  /// Rust toolchain.
  bool cargoMissing = false;

  /// What the stand-in generator throws, as a process killed while it runs
  /// stops everything after it.
  Error? generatorKilled;

  late final RecordingShell shell;
  final said = <String>[];

  /// What happened, in order, that a test reads the order of.
  final events = <String>[];

  /// What the stand-in of the parent's program prints and how it ends: set
  /// it to the report of the surface change a test needs.
  RunResult program = const RunResult(0, _same, '');

  /// Whether the stand-in of the Rust build fails.
  bool cargoFails = false;

  /// Whether the stand-in generator fails.
  bool generatorFails = false;

  /// Whether `pub get` fails in a repository that takes CraftBridge itself.
  bool pubGetFails = false;

  /// What every stand-in answers to the Android build tools.
  int Function(String executable, List<String> arguments) buildTool = (_, _) =>
      0;

  final String jdk = '/stand-in/jdk';

  /// The surface files the program was asked to compare.
  final compared = <List<String>>[];

  /// The commit the clone stood at when the program was started.
  final clonesAt = <String>[];

  /// The stages the gate runs.
  late List<Stage> stages = [
    Stage('probe', 'a stand-in stage', (gate) async {
      events.add(
        'gate: pin=${Parent.read(repo.root).commit == next} '
        'changelog=${repo.textOf('CHANGELOG.md').contains('## $_newPackageVersion')} '
        'version=${repo.textOf('pubspec.yaml').contains(_newPackageVersion)}',
      );
      return true;
    }),
  ];

  String _craftbridgeCommit(String version, String label) {
    craftbridge
      ..write('rust/Cargo.toml', '[workspace.package]\nversion = "$version"\n')
      ..write('tools/build-android.sh', '#!/bin/sh\n')
      ..write('tools/build-xcframework.sh', '#!/bin/sh\n')
      ..write('android/sdk/gradlew', '#!/bin/sh\n')
      ..write('ios/sdk/Package.swift', '// swift-tools-version: 6.0\n')
      ..write(_facade, '{"facade": "$label"}\n')
      ..write(_surface, '{"surface": "$label"}\n')
      ..commit();
    return _commitOf(craftbridge.root);
  }

  /// Makes the built parent of [commit], as the build does: its folder, with
  /// the generated models in it.
  void built(String commit) {
    final folder = builtParentIn(parents.path, commit);
    File(p.join(folder.path, builtParentModels, 'api-surface.json'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"surface": "$commit"}\n');
  }

  /// What DartCraft holds when it is built against [craftbridge]: its
  /// package's manifest and its pin, by their paths.
  Map<String, String> _coreFiles(String craftbridge) => {
    'pubspec.yaml':
        'name: dart_craft\nversion: ${craftbridge == old ? '0.3.0' : '0.4.0'}\n',
    parentFile:
        'craftbridge:\n'
        '  repository: ${this.craftbridge.root.path}\n'
        '  commit: $craftbridge\n'
        '  version: ${craftbridge == old ? '0.1.0' : '0.2.0'}\n',
  };

  /// Commits a DartCraft built against [craftbridge] on the branch the
  /// scratch DartCraft stands on, with the `dart_craft` pub would resolve at
  /// it, and answers the commit.
  String _dartcraftCommit(String craftbridge) {
    for (final MapEntry(:key, :value) in _coreFiles(craftbridge).entries) {
      dartcraft.write(key, value);
    }
    // Two commits built against one parent differ in what else they hold.
    dartcraft.write('notes.txt', '${_dartcraftCommits++}\n');
    dartcraft.commit();
    final commit = _commitOf(dartcraft.root);
    _core(commit, craftbridge: craftbridge);
    return commit;
  }

  /// The `dart_craft` DartCraft [commit] holds: its package and its pin.
  void _core(String commit, {required String craftbridge}) {
    for (final MapEntry(:key, :value) in _coreFiles(craftbridge).entries) {
      File(p.join(cores.path, commit, key))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(value);
    }
  }

  /// A stand-in for what pub does: writes the package configuration of the
  /// `dart_craft` the override file names, and the lock file.
  void _pubGet() {
    final ref = (loadYaml(repo.textOf('pubspec_overrides.yaml')) as YamlMap);
    final commit =
        resolveTo ??
        ((((ref['dependency_overrides'] as YamlMap)['dart_craft']
                    as YamlMap)['git']
                as YamlMap)['ref']
            as String);
    resolveTo = null;
    repo
      ..write(
        '.dart_tool/package_config.json',
        jsonEncode({
          'configVersion': 2,
          'packages': [
            {
              'name': 'dart_craft',
              'rootUri': Directory(p.join(cores.path, commit)).uri.toString(),
              'packageUri': 'lib/',
            },
          ],
        }),
      )
      ..write('pubspec.lock', 'resolved: $commit\n');
    events.add('pub get: $commit');
  }

  int _run(String executable, List<String> arguments, Directory directory) {
    if (executable == 'stand-in-generator') {
      events.add('generate');
      if (generatorKilled case final killed?) throw killed;
      if (generatorFails) return 1;
      final place = arguments.last;
      File(p.join(place, 'pin.txt'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          '// @generated by pin-text: do not edit by hand.\n'
          '${Parent.read(repo.root).commit}\n',
        );
      return 0;
    }
    if (arguments.join(' ') == 'pub get') {
      if (!plugin) {
        events.add('pub get');
        return pubGetFails ? 1 : 0;
      }
      _pubGet();
      return 0;
    }
    return buildTool(executable, arguments);
  }

  RunResult _capture(
    String executable,
    List<String> arguments,
    Directory directory,
  ) {
    if (executable == p.join(jdk, 'bin', 'java')) return javaVersion('21');
    if (executable == 'cargo') {
      if (cargoMissing) {
        throw ProcessException(executable, arguments, 'No such file', 2);
      }
      events.add('cargo: ${arguments.take(3).join(' ')} in ${directory.path}');
      return cargoFails
          ? const RunResult(101, '', 'error: could not compile\n')
          : RunResult(
              0,
              'not json\n${jsonEncode({
                'reason': 'compiler-artifact',
                'target': {
                  'name': 'other',
                  'kind': ['bin'],
                },
                'executable': '/stand-in/other',
              })}\n${jsonEncode({
                'reason': 'compiler-artifact',
                'target': {
                  'name': 'craftbridge-effects-codegen',
                  'kind': ['bin'],
                },
                'executable': _program,
              })}\n',
              '',
            );
    }
    if (executable == _program) {
      events.add('surface');
      compared.add(arguments);
      clonesAt.add(_commitOf(clone));
      return program;
    }
    throw ProcessException(executable, arguments, 'No such file', 2);
  }

  /// The command's own clone of the CraftBridge, in the folder of parents.
  Directory get clone => ownedCheckoutIn(parents.path, craftbridge.root.path);

  /// The folder of the built parent of [commit].
  Directory builtOf(String commit) => builtParentIn(parents.path, commit);

  /// Runs the command with [arguments] in the repository, and answers its
  /// exit code.
  Future<int> update(
    List<String> arguments, {
    Map<String, String>? env,
    String? operatingSystem,
  }) {
    said.clear();
    return runUpdate(
      arguments,
      root: repo.root,
      shell: shell,
      say: said.add,
      environment: env ?? environment,
      operatingSystem: operatingSystem,
      stages: stages,
    );
  }

  /// Every file of the repository, as it stands.
  Map<String, String> get tree => _snapshot(repo.root);

  void dispose() {
    Process.runSync('chmod', ['-R', 'u+w', sandbox.path]);
    for (final folder in [
      repo.root,
      craftbridge.root,
      dartcraft.root,
      sandbox,
    ]) {
      if (folder.existsSync()) folder.deleteSync(recursive: true);
    }
  }
}

void main() {
  late _World world;
  _World? made;

  /// A fresh world of one kind or the other; the one before it goes.
  void remake({required bool plugin}) {
    made?.dispose();
    world = made = _World(plugin: plugin);
  }

  void core() => remake(plugin: false);
  void plugin() => remake(plugin: true);
  tearDown(() {
    made?.dispose();
    made = null;
  });

  group('raisedVersion', () {
    for (final (version, raised) in [
      ('0.1.0', '0.2.0'),
      ('0.1.7', '0.2.0'),
      ('1.4.2', '2.0.0'),
      ('0.0.3', '0.0.4'),
      ('0.0.0', '0.0.1'),
      ('10.0.9', '11.0.0'),
    ]) {
      test('raises $version to $raised', () {
        expect(raisedVersion(version), raised);
      });
    }

    for (final version in ['1.0', '1.0.0-dev.1', '1.0.0+2', 'one', '']) {
      test('leaves $version to no guess', () {
        expect(raisedVersion(version), isNull);
      });
    }
  });

  group('changelogWith', () {
    test('puts the entry before the newest release', () {
      expect(
        changelogWith('# Changelog\n\n## 0.1.0\n\n- a\n', '## 0.2.0\n\n- b\n'),
        '# Changelog\n\n## 0.2.0\n\n- b\n\n## 0.1.0\n\n- a\n',
      );
    });

    test('appends to a changelog with no release yet', () {
      expect(
        changelogWith('# Changelog\n', '## 0.2.0\n\n- b\n'),
        '# Changelog\n\n## 0.2.0\n\n- b\n',
      );
    });
  });

  group('the command line', () {
    final some = 'abcdef0123456789abcdef0123456789abcdef01';
    for (final (arguments, line) in [
      (<String>[], 'update: no commit is named: $updateUsage'),
      (
        ['main'],
        'update: main is no commit: a commit is its id as git writes it, in '
            'lower-case hexadecimal characters, abbreviated to at least '
            'seven or in full; never a branch or a tag: $updateUsage',
      ),
      (
        ['abcdef'],
        'update: abcdef is no commit: a commit is its id as git writes it, '
            'in lower-case hexadecimal characters, abbreviated to at least '
            'seven or in full; never a branch or a tag: $updateUsage',
      ),
      (
        [some, 'abcdef0'],
        'update: $some and abcdef0 are two commits, and one is moved to at a '
            'time: $updateUsage',
      ),
      (
        [some, '--release'],
        'update: --release is no option of this command: $updateUsage',
      ),
      (
        [some, '--dartcraft'],
        'update: --dartcraft names no commit: $updateUsage',
      ),
      (
        [some, '--dartcraft', 'abc'],
        'update: abc is no DartCraft commit: a commit is $commitForm: '
            '$updateUsage',
      ),
      (
        [some, '--dartcraft', some, '--dartcraft', some],
        'update: --dartcraft is given twice: $updateUsage',
      ),
    ]) {
      test('refuses ${arguments.join(' ')}, by name', () async {
        core();
        final before = world.tree;
        expect(await world.update(arguments), usageError);
        expect(world.said, [line]);
        expect(world.shell.ran, isEmpty);
        expect(world.tree, before);
        expect(world.parents.listSync(), hasLength(2));
      });
    }

    test('is the one the usage line gives', () {
      expect(
        updateUsage,
        'usage: dart run craft_gate:update <craftbridge-commit> '
        '[--dartcraft <dartcraft-commit>]',
      );
    });

    test(
      'knows the kind of repository from its dependencies, not a flag',
      () async {
        core();
        expect(
          await world.update([world.next, '--dartcraft', 'd2' * 20]),
          usageError,
        );
        expect(world.said, [
          'update: this repository takes CraftBridge itself, and no DartCraft '
              'commit moves with it: --dartcraft is for a repository that '
              'depends on dart_craft: $updateUsage',
        ]);
        // The same commit line moves a plugin repository, which finds the
        // DartCraft commit itself.
        plugin();
        expect(await world.update([world.next]), 0);
        expect(world.said.last, 'update: moved to ${world.next}.');
      },
    );
  });

  group('in a repository that takes CraftBridge itself', () {
    setUp(core);

    group('with the pin it has', () {
      for (final name in ['full', 'abbreviated']) {
        test('changes nothing and says so, given it $name', () async {
          final before = world.tree;
          final commit = name == 'full' ? world.old : world.old.substring(0, 9);
          expect(await world.update([commit]), 0);
          expect(
            world.said.last,
            'update: ${world.old} is the pin already: nothing changed.',
          );
          expect(world.tree, before);
          expect(
            world.shell.ran.where((run) => !run.command.startsWith('git ')),
            isEmpty,
          );
          expect(world.events, isEmpty);
          expect(buildLockIn(world.parents.path).existsSync(), isFalse);
        });
      }
    });

    test('moves the pin, the generated files, the version and the changelog '
        'alone, in the steps\' order', () async {
      final before = world.tree;
      expect(await world.update([world.next]), 0);
      expect(world.said.last, 'update: moved to ${world.next}.');
      expect(
        world.said,
        containsAllInOrder([
          'update: surface: The API surface is unchanged',
          'update: moving ${world.old.substring(0, 12)} to '
              '${world.next.substring(0, 12)}',
          'update: wrote ${p.join(world.repo.root.path, parentFile)}',
          'update: wrote CHANGELOG.md, pubspec.yaml',
          'gate: passed',
        ]),
      );
      expect(_changed(before, world.tree), {
        parentFile,
        'lib/generated/pin.txt',
        'pubspec.yaml',
        'CHANGELOG.md',
      });
      expect(
        world.tree[parentFile],
        '# The CraftBridge this is built against.\n'
        'craftbridge:\n'
        '  repository: ${world.craftbridge.root.path}\n'
        '  commit: ${world.next}\n'
        '  version: 0.2.0\n',
      );
      expect(
        world.tree['lib/generated/pin.txt'],
        '// @generated by pin-text: do not edit by hand.\n${world.next}\n',
      );
      expect(
        world.tree['pubspec.yaml'],
        'name: demo_core\nversion: $_newPackageVersion\n'
        'environment:\n  sdk: ^3.14.0\n',
      );
      expect(
        world.tree['CHANGELOG.md'],
        '# Changelog\n\n'
        '## $_newPackageVersion\n\n'
        '- Built against CraftBridge `${world.next.substring(0, 12)}`, moved '
        'from `${world.old.substring(0, 12)}`. The API surface is '
        'unchanged.\n\n'
        '## $_oldPackageVersion\n\nPre-release.\n\n'
        '- Built against CraftBridge `${world.old.substring(0, 12)}`.\n',
      );
      // The order the steps run in: the parent's program compares the
      // surfaces before anything is written, the pin is written before the
      // generators, and the gate comes last, judging the tree the move
      // leaves, its entry and its version among it.
      expect(world.events, [
        'cargo: build --package craftbridge-effects-codegen in '
            '${p.join(world.clone.path, 'rust')}',
        'surface',
        'generate',
        'pub get',
        'gate: pin=true changelog=true version=true',
      ]);
    });

    test('resolves the manifest it raised the version in before the gate, and '
        'names a resolution that fails', () async {
      world.pubGetFails = true;
      expect(await world.update([world.next]), 1);
      expect(
        world.said.last,
        'update: FAILED: pub get. The move stands in the tree as written, to '
        'mend and gate again.',
      );
      expect(world.events.last, startsWith('gate: '));
    });

    test('judges the tree the move leaves: a fault only the entry and the '
        'version make fails the gate, by its stage', () async {
      // A file that names the package's version, as a constant written by
      // hand would: the move raises the version, and only a gate run after
      // that sees the two disagree.
      world.repo
        ..write('lib/version.txt', '$_oldPackageVersion\n')
        ..commit();
      world.stages = [
        Stage('version', 'lib/version.txt names the version', (gate) async {
          final named = world.repo.textOf('lib/version.txt').trim();
          return world.repo.textOf('pubspec.yaml').contains('version: $named');
        }),
      ];
      expect(await world.update([world.next]), 1);
      expect(
        world.said.last,
        'update: FAILED: gate version. The move stands in the tree as written, '
        'to mend and gate again.',
      );
      expect(world.tree['pubspec.yaml'], contains(_newPackageVersion));
      expect(world.tree['CHANGELOG.md'], contains('## $_newPackageVersion'));
    });

    test('names the old version nowhere else in the tree', () async {
      expect(await world.update([world.next]), 0);
      final naming = [
        for (final MapEntry(:key, :value) in world.tree.entries)
          if (value.contains(_oldPackageVersion)) key,
      ];
      expect(naming, ['CHANGELOG.md']);
      // Counted as text: a pattern's dots would match the hexadecimal
      // characters of the commits the entries name.
      expect(
        world.tree['CHANGELOG.md']!.split(_oldPackageVersion),
        hasLength(2),
        reason: 'only the heading of its own entry, which is history',
      );
    });

    test('writes the commit in full when it is given abbreviated', () async {
      expect(await world.update([world.next.substring(0, 8)]), 0);
      expect(Parent.read(world.repo.root).commit, world.next);
    });

    test('asks the parent\'s own program, on the surfaces of the two built '
        'parents, with the clone at the new commit', () async {
      expect(await world.update([world.next]), 0);
      expect(world.compared, [
        [
          'diff',
          p.join(world.builtOf(world.old).path, 'model', 'api-surface.json'),
          p.join(world.builtOf(world.next).path, 'model', 'api-surface.json'),
        ],
      ]);
      expect(world.clonesAt, [world.next]);
      expect(
        world.shell.captured.map((each) => each.command),
        contains('$_program ${world.compared.single.join(' ')}'),
      );
      expect(
        buildLockIn(world.parents.path).existsSync(),
        isFalse,
        reason: 'the lock is given back',
      );
    });

    test('says what the surface change is, as the parent\'s program counts '
        'it, and that it is compatible', () async {
      world.program = const RunResult(
        0,
        'compatible\tadded\tcommand\tone.two\t\n'
            '# 1 added, 0 removed, 0 changed, 0 breaking\n',
        '',
      );
      expect(await world.update([world.next]), 0);
      expect(
        world.said,
        containsAllInOrder([
          'update: surface: compatible\tadded\tcommand\tone.two\t',
          'update: surface: # 1 added, 0 removed, 0 changed, 0 breaking',
          'update: surface: The API surface changed: 1 added, 0 removed, 0 '
              'changed, 0 breaking',
        ]),
      );
      expect(
        world.tree['CHANGELOG.md'],
        contains(
          'The API surface changed: 1 added, 0 removed, 0 changed, 0 '
          'breaking.\n',
        ),
      );
    });

    test('ends 2 on a breaking surface change, saying the next release is a '
        'major version, with the move left in the tree', () async {
      // Word for word what the parent's own program printed, exit 2, for its
      // real surface and a copy without one command.
      world.program = const RunResult(
        2,
        'breaking\tremoved\tcommand\tanim.addKeyframe\t\n'
            '# 0 added, 1 removed, 0 changed, 1 breaking\n',
        '',
      );
      expect(await world.update([world.next]), breakingExit);
      expect(
        world.said.last,
        'update: the API surface change is breaking: the next release is a '
        'major version.',
      );
      expect(Parent.read(world.repo.root).commit, world.next);
      expect(
        world.tree['CHANGELOG.md'],
        contains(
          'The API surface changed: 0 added, 1 removed, 0 changed, 1 '
          'breaking; the next release is a major version.\n',
        ),
      );
      expect(world.tree['pubspec.yaml'], contains(_newPackageVersion));
    });

    test(
      'ends 1 naming the stage when the gate fails, with the move '
      'whole in the tree, and a failure outranks a breaking change',
      () async {
        world.stages = [
          Stage('lint', 'a stand-in stage', (_) async => false),
          Stage('probe', 'a stand-in stage', (_) async => true),
        ];
        world.program = const RunResult(
          2,
          '# 0 added, 1 removed, 0 changed, 1 breaking\n',
          '',
        );
        final before = world.tree;
        expect(await world.update([world.next]), 1);
        expect(
          world.said.last,
          'update: FAILED: gate lint. The move stands in the tree as written, '
          'to mend and gate again.',
        );
        expect(world.said, contains('gate: lint: FAILED'));
        expect(_changed(before, world.tree), {
          parentFile,
          'lib/generated/pin.txt',
          'pubspec.yaml',
          'CHANGELOG.md',
        });
        // Every file the move wrote is whole: it reads back, and the pin
        // is read by its own reader.
        expect(Parent.read(world.repo.root).commit, world.next);
        expect(world.tree['CHANGELOG.md'], contains('## $_newPackageVersion'));
        expect(
          Directory(world.repo.root.path)
              .listSync(recursive: true)
              .where((entity) => entity.path.endsWith('.update')),
          isEmpty,
          reason: 'no file is left half written beside its own',
        );
      },
    );

    test('names a generator that fails, and still runs the rest', () async {
      world.generatorFails = true;
      expect(await world.update([world.next]), 1);
      expect(
        world.said.last,
        'update: FAILED: generate. The move stands in the tree as written, '
        'to mend and gate again.',
      );
      expect(world.events.last, startsWith('gate: '));
      expect(world.tree['CHANGELOG.md'], contains('## $_newPackageVersion'));
    });

    group('asks the gate what it needs of the machine', () {
      const refusal = 'gate: native: the machine names no simulator';

      test('before anything is built or written, and says so in the words '
          "of the gate's own refusal", () async {
        world.stages = [_refusingStage(refusal)];
        final before = world.tree;
        expect(await world.update([world.next]), 1);
        expect(_withoutCloning(world.said), [refusal, _gateRefusesMachine]);
        expect(world.tree, before);
        expect(world.events, isEmpty);
        expect(
          world.shell.ran.where((run) => !run.command.startsWith('git ')),
          isEmpty,
        );
      });

      test('and moves when the stage is skipped for what no machine can '
          'give, as the gate skips it', () async {
        world.stages = [
          _refusingStage(refusal, skipped: 'a toolchain nothing supplies'),
        ];
        expect(await world.update([world.next]), 0);
        expect(world.said, isNot(contains(refusal)));
      });

      test('on the system it is given, the one its gate then runs on, as a '
          'native stage is skipped on a system its toolchain does not run '
          'on', () async {
        world.stages = [
          Stage(
            'native',
            'a stand-in stage whose toolchain runs on one system',
            (_) async => true,
            missing: (gate) async => gate.operatingSystem == 'plan9'
                ? 'its toolchain does not run on plan9'
                : null,
            beforehand: (gate) async {
              gate.say(refusal);
              return false;
            },
          ),
        ];
        expect(await world.update([world.next], operatingSystem: 'plan9'), 0);
        expect(world.said, isNot(contains(refusal)));
        expect(
          world.said,
          contains(
            'gate: native: skipped: its toolchain does not run on plan9',
          ),
        );
      });

      test('but not of a run on the pin, which runs no gate', () async {
        world.stages = [_refusingStage(refusal)];
        expect(await world.update([world.old]), 0);
        expect(_withoutCloning(world.said), [
          'update: ${world.old} is the pin already: nothing changed.',
        ]);
      });
    });

    test('resolves the manifest it raised the version in as the gate resolves '
        'a package: Flutter\'s copies of the plugin taken out first', () async {
      world.repo
        ..write('.gitignore', 'build/\n')
        ..write(
          'pubspec.yaml',
          'name: demo_core\nversion: $_oldPackageVersion\n'
              'environment:\n  sdk: ^3.14.0\n'
              'dependencies:\n  flutter:\n    sdk: flutter\n'
              'flutter:\n  plugin:\n    platforms:\n'
              '      ios:\n        pluginClass: DemoPlugin\n',
        )
        ..commit();
      final copy = p.join(
        world.repo.root.path,
        'build',
        'ios',
        'SourcePackages',
        p.basename(world.repo.root.path),
        'lib',
        'stale.dart',
      );
      File(copy)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('');
      expect(await world.update([world.next]), 0);
      expect(File(copy).existsSync(), isFalse);
      expect(
        world.shell.ran.map((run) => run.command),
        contains('flutter pub get'),
      );
    });

    group('never leaves a file half written', () {
      // A file is written beside its own and renamed over it, so one that
      // cannot be written is left as it was. Each case makes the file beside
      // one place cannot be made.
      test('a pin that cannot be written ends the move before it begins', () async {
        Directory(p.join(world.repo.root.path, 'parent.yaml.update'))
            .createSync();
        final before = world.tree;
        expect(await world.update([world.next]), 1);
        expect(
          world.said.last,
          startsWith(
            'update: ${p.join(world.repo.root.path, parentFile)} could not be '
            'written: ',
          ),
        );
        expect(world.tree, before);
        expect(world.events, isNot(contains('generate')));
      });

      test(
        'a changelog that cannot be written is left whole, and said',
        () async {
          Directory(p.join(world.repo.root.path, 'CHANGELOG.md.update'))
              .createSync();
          final before = world.tree;
          expect(await world.update([world.next]), 1);
          expect(world.said.last, contains('could not be written: '));
          expect(world.said.last, contains('written so far: none.'));
          expect(world.tree['CHANGELOG.md'], before['CHANGELOG.md']);
          expect(world.tree['pubspec.yaml'], before['pubspec.yaml']);
        },
      );
    });

    group('refuses a surface that could not be compared, before anything is '
        'written', () {
      Future<void> refuses(String line) async {
        final before = world.tree;
        expect(await world.update([world.next]), 1);
        expect(world.said, contains(line));
        expect(
          world.said.last,
          'update: the API surface could not be compared: nothing changed.',
        );
        expect(world.tree, before);
        expect(world.events, isNot(contains('generate')));
        expect(buildLockIn(world.parents.path).existsSync(), isFalse);
      }

      test('when the program fails', () async {
        world.program = const RunResult(1, '', 'cannot read\n');
        await refuses(
          'update: surface: craftbridge-effects-codegen ended with exit 1: '
          'cannot read',
        );
      });

      test('when the program prints no count', () async {
        world.program = const RunResult(0, '', '');
        await refuses(
          'update: surface: craftbridge-effects-codegen printed no count of '
          'the changes',
        );
      });

      test('when the program cannot be built, sending a person to the '
          "parent's doctor", () async {
        world.cargoFails = true;
        await refuses(
          'parent: What the parent\'s build needs of a machine, its own doctor '
          'names with each fix: '
          '"${p.join(world.clone.path, 'tools', 'doctor.sh')}"',
        );
        expect(
          world.said,
          contains(
            'parent: cargo build of '
            'craftbridge-effects-codegen failed with exit 101:',
          ),
        );
      });

      test(
        'on a machine with no Rust toolchain, by the words a person needs',
        () async {
          world.cargoMissing = true;
          await refuses(
            "parent: cargo, the parent's Rust build, could not start: No such "
            "file. What the parent's build needs of a machine, its own doctor "
            'names with each fix: '
            '"${p.join(world.clone.path, 'tools', 'doctor.sh')}"',
          );
        },
      );
    });

    group('a move that stopped before its end', () {
      // A process killed while a generator runs stops everything after it,
      // as an error that leaves the command does.
      Future<void> killedWhileGenerating() async {
        world.generatorKilled = StateError('killed');
        await expectLater(world.update([world.next]), throwsStateError);
        world.generatorKilled = null;
        expect(Parent.read(world.repo.root).commit, world.next);
        expect(world.tree['pubspec.yaml'], contains(_oldPackageVersion));
      }

      test('is finished by a run on its pin, as the move it was', () async {
        final before = world.tree;
        await killedWhileGenerating();
        world.events.clear();
        expect(await world.update([world.next]), 0);
        expect(
          world.said,
          contains(
            'update: the move from ${world.old.substring(0, 12)} to '
            '${world.next.substring(0, 12)} stopped before its end: its pin '
            'is written, and the version $_oldPackageVersion is the last '
            "commit's. Finishing it.",
          ),
        );
        expect(world.said.last, 'update: moved to ${world.next}.');
        expect(_changed(before, world.tree), {
          parentFile,
          'lib/generated/pin.txt',
          'pubspec.yaml',
          'CHANGELOG.md',
        });
        expect(
          world.tree['lib/generated/pin.txt'],
          contains(world.next),
          reason: 'the generators run again',
        );
        expect(
          world.tree['CHANGELOG.md'],
          contains(
            '- Built against CraftBridge `${world.next.substring(0, 12)}`, '
            'moved from `${world.old.substring(0, 12)}`.',
          ),
        );
        expect(world.compared.last, [
          'diff',
          p.join(world.builtOf(world.old).path, 'model', 'api-surface.json'),
          p.join(world.builtOf(world.next).path, 'model', 'api-surface.json'),
        ]);
        expect(world.events.last, 'gate: pin=true changelog=true version=true');
      });

      test('that had written its entry gets no second one', () async {
        // The version cannot be written: the entry is, and the version is
        // not, as when the process ends between the two.
        Directory(p.join(world.repo.root.path, 'pubspec.yaml.update'))
            .createSync();
        expect(await world.update([world.next]), 1);
        expect(world.said.last, contains('written so far: CHANGELOG.md.'));
        Directory(p.join(world.repo.root.path, 'pubspec.yaml.update'))
            .deleteSync();
        expect(await world.update([world.next]), 0);
        expect(
          world.tree['CHANGELOG.md']!.split('## $_newPackageVersion\n'),
          hasLength(2),
        );
        expect(world.tree['pubspec.yaml'], contains(_newPackageVersion));
        expect(world.said, contains('update: wrote pubspec.yaml'));
      });

      test('is no reason for a run to another commit to go on, and it is '
          'refused by name', () async {
        await killedWhileGenerating();
        world.built(world.later);
        final before = world.tree;
        expect(await world.update([world.later]), 1);
        expect(world.said.last, _stoppedRefusal(world, world.next));
        expect(world.tree, before);
      });
    });

    group('a move that stands uncommitted', () {
      test('is the pin already to a run on it, which names the gate a move '
          'that stopped while it ran did not pass', () async {
        expect(await world.update([world.next]), 0);
        final before = world.tree;
        world.events.clear();
        expect(await world.update([world.next]), 0);
        expect(world.said, [
          'update: ${world.next} is the pin already: nothing changed.',
          _ungated(world.old),
        ]);
        expect(world.tree, before);
        expect(world.events, isEmpty);
      });

      test('refuses a second move, by name, until it is committed', () async {
        expect(await world.update([world.next]), 0);
        world.built(world.later);
        final before = world.tree;
        expect(await world.update([world.later]), 1);
        expect(world.said.last, _standingRefusal(world, world.next));
        expect(world.tree, before);
      });
    });

    test('moves again once a move is committed, the version raised again and '
        'a second entry above the first, and back to an earlier commit as to '
        'any other', () async {
      expect(await world.update([world.next]), 0);
      world.repo.commit();
      world.built(world.later);
      expect(await world.update([world.later]), 0);
      expect(world.tree['pubspec.yaml'], contains('version: 0.7.0'));
      world.repo.commit();
      expect(await world.update([world.old]), 0);
      final pin = Parent.read(world.repo.root);
      expect((pin.commit, pin.version), (world.old, '0.1.0'));
      expect(world.tree['pubspec.yaml'], contains('version: 0.8.0'));
      final changelog = world.tree['CHANGELOG.md']!;
      final short = <String, String>{
        for (final commit in [world.old, world.next, world.later])
          commit: commit.substring(0, 12),
      };
      expect(
        RegExp(
          r'^## .*$',
          multiLine: true,
        ).allMatches(changelog).map((match) => match.group(0)),
        [
          '## 0.8.0',
          '## 0.7.0',
          '## $_newPackageVersion',
          '## $_oldPackageVersion',
        ],
      );
      expect(
        changelog,
        contains(
          'Built against CraftBridge `${short[world.old]}`, moved from '
          '`${short[world.later]}`.',
        ),
      );
    });

    test('refuses a tag that is named like a commit\'s id', () async {
      // Git takes a tag of that name before an id it abbreviates.
      world.craftbridge.git(['tag', '0000000', world.next]);
      final before = world.tree;
      expect(await world.update(['0000000']), 1);
      expect(
        world.said.last,
        'parent: 0000000 is a branch or a tag of '
        '${world.craftbridge.root.path}, at ${world.next}, not the id of a '
        'commit: a pin moves only to a commit, named by its id.',
      );
      expect(world.tree, before);
    });

    group('refuses, with the tree as it was,', () {
      Future<void> refuses(
        List<String> arguments,
        Matcher says, {
        Map<String, String>? env,
      }) async {
        final before = world.tree;
        expect(await world.update(arguments, env: env), 1);
        expect(world.said.join('\n'), says);
        expect(world.tree, before);
        expect(world.events, isNot(contains('generate')));
        expect(buildLockIn(world.parents.path).existsSync(), isFalse);
      }

      test('a commit CraftBridge\'s main does not reach', () async {
        await refuses(
          [world.beside],
          contains(
            'parent: ${world.craftbridge.root.path}\'s main does not reach '
            '${world.beside}: a pin moves only to a commit main reaches, '
            'never to a branch, a tag or a commit of another line.',
          ),
        );
      });

      test('a commit CraftBridge does not hold', () async {
        await refuses(
          ['1234567'],
          contains(
            'holds no one commit that 1234567 names: name a commit it has',
          ),
        );
      });

      test('an unset folder of built parents', () async {
        await refuses([world.next], contains(parentsNotSet), env: {});
      });

      test('a commit main reaches that is made after the clone was', () async {
        // The clone is made by the first run; a later commit of main is found
        // by fetching once.
        expect(await world.update([world.old]), 0);
        expect(world.clone.existsSync(), isTrue);
        world.built(world.later);
        expect(await world.update([world.later]), 0);
        expect(Parent.read(world.repo.root).commit, world.later);
      });

      test('an old pin whose parent is not built, by its fix', () async {
        Process.runSync('chmod', ['-R', 'u+w', world.builtOf(world.old).path]);
        world.builtOf(world.old).deleteSync(recursive: true);
        await refuses(
          [world.next],
          contains(
            'no built CraftBridge parent for the pinned commit ${world.old} '
            'in ${world.builtOf(world.old).path}; build that commit with '
            'dart run craft_gate:parent build',
          ),
        );
      });

      test('a pin whose parent holds no api surface', () async {
        File(p.join(world.builtOf(world.old).path, 'model', 'api-surface.json'))
            .deleteSync();
        await refuses([world.next], contains('api-surface.json is missing'));
      });

      test('a package whose version cannot be raised', () async {
        world.repo.write(
          'pubspec.yaml',
          'name: demo_core\nversion: 1.0.0-dev\n',
        );
        await refuses([
          world.next,
        ], contains('version 1.0.0-dev is no three numbers joined by dots'));
      });

      test('a manifest that does not parse', () async {
        world.repo.write('pubspec.yaml', 'name: [\n');
        expect(await world.update([world.next]), 1);
        expect(
          world.said.single,
          startsWith('update: a package manifest cannot be read: '),
        );
        expect(world.said.single, contains('pubspec.yaml'));
      });

      test('a manifest whose version is written so it cannot be edited '
          'in place', () async {
        world.repo.write(
          'pubspec.yaml',
          'name: demo_core\nversion: "0.\\x35.0"\n',
        );
        await refuses([
          world.next,
        ], contains('is written in a way that cannot be edited in place'));
      });

      test('a repository with no changelog', () async {
        world.repo.remove('CHANGELOG.md');
        await refuses([world.next], contains('CHANGELOG.md is missing'));
      });

      test('a pin that cannot be read', () async {
        world.repo.write(parentFile, 'craftbridge: {}\n');
        await refuses([world.next], contains('parent.yaml'));
      });

      test('a clone that holds a change to a tracked file', () async {
        expect(await world.update([world.old]), 0);
        File(p.join(world.clone.path, 'rust', 'Cargo.toml'))
            .writeAsStringSync('changed\n');
        await refuses([world.next], contains('holds changes to tracked files'));
      });

      test('while another build holds the lock, naming it', () async {
        buildLockIn(world.parents.path).writeAsStringSync('nothing\n');
        final before = world.tree;
        expect(await world.update([world.next]), 1);
        expect(
          world.said.first,
          startsWith('parent: one build runs at a time in '),
        );
        expect(world.tree, before);
        expect(
          buildLockIn(world.parents.path).existsSync(),
          isTrue,
          reason: 'a lock another build holds is never taken over',
        );
      });
    });

    group('builds the parent when its folder is absent', () {
      setUp(() {
        Process.runSync('chmod', ['-R', 'u+w', world.builtOf(world.next).path]);
        world.builtOf(world.next).deleteSync(recursive: true);
      });

      test('by the same code `parent build` runs', () async {
        world.buildTool = (executable, arguments) {
          world.events.add('$executable ${arguments.join(' ')}');
          return 0;
        };
        expect(await world.update([world.next]), 0);
        final ran = world.shell.ran.map((each) => each.command).toList();
        expect(
          ran.where((command) => command.contains('tools/build-android.sh')),
          hasLength(1),
        );
        expect(
          ran.where((command) => command.contains('publishRelease')),
          hasLength(1),
        );
        expect(world.builtOf(world.next).existsSync(), isTrue);
        expect(
          world.said,
          contains('parent: built ${world.builtOf(world.next).path}'),
        );
        expect(
          world.said.indexOf(
            'update: moving ${world.old.substring(0, 12)} to '
            '${world.next.substring(0, 12)}',
          ),
          greaterThan(
            world.said.indexOf(
              'parent: built ${world.builtOf(world.next).path}',
            ),
          ),
          reason: 'the pin is written after the parent is built',
        );
      });

      test('and leaves the tree untouched when the build fails', () async {
        world.buildTool = (executable, arguments) =>
            executable.endsWith('build-android.sh') ? 1 : 0;
        final before = world.tree;
        expect(await world.update([world.next]), 1);
        expect(
          world.said.last,
          'update: the parent was not built: nothing '
          'changed.',
        );
        expect(world.tree, before);
        expect(world.events, isNot(contains('generate')));
        expect(world.builtOf(world.next).existsSync(), isFalse);
      });
    });
  });

  group('in a repository that takes CraftBridge through dart_craft', () {
    setUp(plugin);

    /// The move to the next CraftBridge commit, by the commit alone.
    Future<int> move() => world.update([world.next]);

    for (final (how, arguments) in [
      ('the pin alone', (_World world) => [world.old]),
      (
        'the pin and the commit taken',
        (_World world) => [world.old, '--dartcraft', world.dartcraftOld],
      ),
    ]) {
      test('changes nothing and says so given $how', () async {
        final before = world.tree;
        expect(await world.update(arguments(world)), 0);
        expect(world.said, [
          'update: ${world.old} is the pin already: nothing changed.',
        ]);
        expect(world.tree, before);
        expect(world.events, isEmpty);
      });
    }

    test("takes the head of DartCraft's main as text into the one anchor, "
        'resolves, and moves the pin, the generated files, the versions and '
        'the changelog alone', () async {
      final before = world.tree;
      expect(await move(), 0);
      expect(_changed(before, world.tree), {
        'pubspec_overrides.yaml',
        'pubspec.lock',
        '.dart_tool/package_config.json',
        parentFile,
        'lib/generated/pin.txt',
        'pubspec.yaml',
        'CHANGELOG.md',
      });
      expect(
        world.tree['pubspec_overrides.yaml'],
        before['pubspec_overrides.yaml']!.replaceFirst(
          world.dartcraftOld,
          world.dartcraftNew,
        ),
        reason: 'one value changes and the rest of the file is as it was',
      );
      expect(world.events, [
        'cargo: build --package craftbridge-effects-codegen in '
            '${p.join(world.clone.path, 'rust')}',
        'surface',
        'pub get: ${world.dartcraftNew}',
        'generate',
        'pub get: ${world.dartcraftNew}',
        'gate: pin=true changelog=true version=true',
      ]);
      expect(
        world.tree['pubspec.yaml'],
        'name: demo_plugin\nversion: $_newPackageVersion\n'
        'dependencies:\n  flutter:\n    sdk: flutter\n  dart_craft: ^0.4.0\n',
      );
      final pin = Parent.read(world.repo.root);
      expect((pin.commit, pin.version), (world.next, '0.2.0'));
      expect(
        world.tree['CHANGELOG.md'],
        contains(
          '- Takes DartCraft `${world.dartcraftNew.substring(0, 12)}`, built '
          'against CraftBridge `${world.next.substring(0, 12)}`, moved from '
          '`${world.old.substring(0, 12)}`. The API surface is unchanged.\n',
        ),
      );
      expect(
        world.shell.ran.map((each) => each.command),
        contains('flutter pub get'),
      );
    });

    test('takes the commit abbreviated, as the pin of the DartCraft it takes '
        'names it in full', () async {
      expect(await world.update([world.next.substring(0, 9)]), 0);
      expect(Parent.read(world.repo.root).commit, world.next);
    });

    test('takes a merged DartCraft commit that is not the head of its main, '
        'named with --dartcraft', () async {
      expect(
        await world.update([world.next, '--dartcraft', world.dartcraftMerged]),
        0,
      );
      expect(
        world.tree['pubspec_overrides.yaml'],
        contains('"${world.dartcraftMerged}"'),
      );
      expect(
        world.tree['CHANGELOG.md'],
        contains(
          '- Takes DartCraft `${world.dartcraftMerged.substring(0, 12)}`',
        ),
      );
    });

    test('names the version of the old package nowhere else', () async {
      expect(await move(), 0);
      final naming = [
        for (final MapEntry(:key, :value) in world.tree.entries)
          if (value.contains(_oldPackageVersion)) key,
      ];
      expect(naming, ['CHANGELOG.md']);
    });

    test('asks the gate what it needs of the machine before the override is '
        'written', () async {
      world.stages = [
        _refusingStage('gate: native: the machine names no simulator'),
      ];
      world.built(world.later);
      final before = world.tree;
      expect(await world.update([world.next]), 1);
      expect(world.said, [
        'gate: native: the machine names no simulator',
        _gateRefusesMachine,
      ]);
      expect(world.tree, before);
      expect(world.events, isEmpty);
    });

    group('refuses, before anything is written,', () {
      Future<void> refuses(List<String> arguments, String line) async {
        world.built(world.later);
        final before = world.tree;
        expect(await world.update(arguments), 1);
        expect(world.said.last, line);
        expect(world.tree, before);
        expect(world.events, isEmpty);
      }

      test("the head of DartCraft's main built against another CraftBridge "
          'commit', () async {
        await refuses(
          [world.later],
          "update: the head of DartCraft's main, ${world.dartcraftNew}, is "
          'built against CraftBridge ${world.next}, not ${world.later}: a '
          'plugin repository moves to the parent of the DartCraft it takes. '
          'Move DartCraft to ${world.later} first, or name with --dartcraft a '
          'merged DartCraft commit built against it.',
        );
      });

      test('a DartCraft commit named that is built against another', () async {
        await refuses(
          [world.later, '--dartcraft', world.dartcraftMerged],
          'update: DartCraft ${world.dartcraftMerged} is built against '
          'CraftBridge ${world.next}, not ${world.later}: a plugin repository '
          'moves to the parent of the DartCraft it takes. Move DartCraft to '
          '${world.later} first, or name with --dartcraft a merged DartCraft '
          'commit built against it.',
        );
      });

      test("a DartCraft commit DartCraft's main does not reach", () async {
        await refuses(
          [world.next, '--dartcraft', world.dartcraftBeside],
          "update: DartCraft's main at ${world.dartcraft.root.path} does not "
          'reach ${world.dartcraftBeside}: a plugin repository takes a merged '
          'DartCraft commit, one main reaches.',
        );
      });

      test('a DartCraft that cannot be fetched', () async {
        Directory(p.join(world.dartcraft.root.path, '.git'))
            .renameSync(p.join(world.dartcraft.root.path, 'away'));
        await refuses(
          [world.next],
          "update: DartCraft's main could not be fetched from "
          '${world.dartcraft.root.path}, the repository pubspec_overrides.yaml '
          'takes DartCraft from: nothing changed.',
        );
      });
    });

    test('refuses a resolution whose dart_craft is built against another '
        'commit, putting the override and the lock back', () async {
      world.resolveTo = world.dartcraftStray;
      final before = world.tree;
      expect(await move(), 1);
      expect(
        world.said.last,
        'update: ${p.join(world.repo.root.path, parentFile)} would name '
        'CraftBridge ${world.next} at 0.2.0, but '
        '${p.join(world.cores.path, world.dartcraftStray, parentFile)}, the '
        'dart_craft DartCraft ${world.dartcraftNew} resolves to, names '
        '${world.later} at 0.2.0: a repository is built against the parent '
        'of the dart_craft it takes. The override file and the lock file are '
        'put back.',
      );
      expect(
        world.tree['pubspec_overrides.yaml'],
        before['pubspec_overrides.yaml'],
      );
      expect(world.tree['pubspec.lock'], before['pubspec.lock']);
      expect(world.tree['pubspec.yaml'], before['pubspec.yaml']);
      expect(world.tree['CHANGELOG.md'], before['CHANGELOG.md']);
      expect(world.tree[parentFile], before[parentFile]);
      expect(world.events.where((event) => event.startsWith('pub get')), [
        'pub get: ${world.dartcraftStray}',
        'pub get: ${world.dartcraftOld}',
      ], reason: 'the resolution is made again for the tree as it was');
    });

    test('refuses when pub get fails, with the tree as it was', () async {
      final failing = RecordingShell(
        real: const {'git', 'rsync', 'chmod'},
        captureOf: world.shell.captureOf,
        exitCodeOf: (executable, arguments, directory) =>
            executable == 'flutter' && arguments.first == 'pub'
            ? 1
            : world.shell.exitCodeOf!(executable, arguments, directory),
      );
      final before = world.tree;
      world.said.clear();
      expect(
        await runUpdate(
          [world.next],
          root: world.repo.root,
          shell: failing,
          say: world.said.add,
          environment: world.environment,
          stages: world.stages,
        ),
        1,
      );
      expect(
        world.said,
        contains(
          'update: flutter pub get failed with DartCraft ${world.dartcraftNew}: '
          'the override file and the lock file are put back.',
        ),
      );
      expect(
        world.tree['pubspec_overrides.yaml'],
        before['pubspec_overrides.yaml'],
      );
      expect(world.tree[parentFile], before[parentFile]);
    });

    test('refuses a DartCraft that moves while the parent does not', () async {
      final before = world.tree;
      expect(
        await world.update([world.old, '--dartcraft', world.dartcraftNew]),
        1,
      );
      expect(world.said, [
        'update: DartCraft ${world.dartcraftNew} is not the commit taken, '
            '${world.dartcraftOld}, but the CraftBridge commit is the pin: '
            'DartCraft moves with a move of the parent, so name the '
            'CraftBridge commit of that DartCraft.',
      ]);
      expect(world.tree, before);
    });

    test(
      'refuses a parent that is not built before touching the override',
      () async {
        Process.runSync('chmod', ['-R', 'u+w', world.builtOf(world.next).path]);
        world.builtOf(world.next).deleteSync(recursive: true);
        final before = world.tree;
        expect(await move(), 1);
        expect(
          world.said,
          [
            'no built CraftBridge parent for the pinned commit ${world.next} '
                'in ${world.builtOf(world.next).path}; build that commit with '
                'dart run craft_gate:parent build',
          ].map((line) => 'update: $line'),
        );
        expect(world.tree, before);
        expect(world.events, isEmpty);
      },
    );

    test('names a gate that fails and still writes the version and the '
        'constraint', () async {
      world.stages = [Stage('lint', 'a stand-in stage', (_) async => false)];
      expect(await move(), 1);
      expect(world.said.last, startsWith('update: FAILED: gate lint.'));
      expect(world.tree['pubspec.yaml'], contains('dart_craft: ^0.4.0'));
    });

    test('finishes a move that stopped after its pin by a run on its pin, '
        'the constraint following the dart_craft taken', () async {
      final before = world.tree;
      world.generatorKilled = StateError('killed');
      await expectLater(move(), throwsStateError);
      world.generatorKilled = null;
      world.events.clear();
      expect(await move(), 0);
      expect(
        world.said,
        contains(
          'update: the move from ${world.old.substring(0, 12)} to '
          '${world.next.substring(0, 12)} stopped before its end: its pin is '
          'written, and the version $_oldPackageVersion is the last '
          "commit's. Finishing it.",
        ),
      );
      expect(
        world.events.where((event) => event.startsWith('pub get')),
        ['pub get: ${world.dartcraftNew}'],
        reason:
            'the override and the lock were taken before the pin, and only '
            'the manifest the version is raised in is resolved again',
      );
      expect(_changed(before, world.tree), {
        'pubspec_overrides.yaml',
        'pubspec.lock',
        '.dart_tool/package_config.json',
        parentFile,
        'lib/generated/pin.txt',
        'pubspec.yaml',
        'CHANGELOG.md',
      });
      expect(world.tree['pubspec.yaml'], contains('dart_craft: ^0.4.0'));
      expect(
        world.tree['CHANGELOG.md'],
        contains('- Takes DartCraft `${world.dartcraftNew.substring(0, 12)}`'),
      );
    });

    test(
      'names the gate to a run on a pin whose move stands uncommitted',
      () async {
        expect(await move(), 0);
        world.events.clear();
        expect(await move(), 0);
        expect(world.said, [
          'update: ${world.next} is the pin already: nothing changed.',
          _ungated(world.old),
        ]);
        expect(world.events, isEmpty);
      },
    );

    test('refuses a move to another commit while one stopped before its end, '
        'and never says to commit it', () async {
      world.generatorKilled = StateError('killed');
      await expectLater(move(), throwsStateError);
      world.generatorKilled = null;
      world.built(world.later);
      final before = world.tree;
      expect(await world.update([world.later]), 1);
      expect(world.said.last, _stoppedRefusal(world, world.next));
      expect(world.tree, before);
    });

    test('refuses a second move while one stands uncommitted', () async {
      expect(await move(), 0);
      world.built(world.later);
      final before = world.tree;
      expect(await world.update([world.later]), 1);
      expect(world.said.last, _standingRefusal(world, world.next));
      expect(world.tree, before);
    });
  });

  group('the repositories\' scripts', () {
    test('tool/update.sh only calls the command, which lives once in '
        'craft_gate', () {
      expect(updateScriptProblem(coreRepository()), isNull);
    });

    test('a script that does more, or cannot run, is named', () {
      final root = Directory.systemTemp.createTempSync('craft-gate-script-');
      addTearDown(() => root.deleteSync(recursive: true));
      final file = File(p.join(root.path, updateScriptFile))
        ..parent.createSync(recursive: true);
      expect(
        updateScriptProblem(root),
        startsWith('${file.path} cannot be read: '),
      );
      file.writeAsStringSync('$updateScript echo more\n');
      expect(
        updateScriptProblem(root),
        '${file.path} is not the script that only calls dart run '
        "craft_gate:update: it holds other words than craft_gate's "
        'updateScript',
      );
      file.writeAsStringSync(updateScript);
      Process.runSync('chmod', ['a-x', file.path]);
      expect(updateScriptProblem(root), '${file.path} is not executable');
      Process.runSync('chmod', ['u+x', file.path]);
      expect(updateScriptProblem(root), isNull);
    });
  });
}
