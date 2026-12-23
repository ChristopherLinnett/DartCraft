import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

/// A stage that records in [order] that it ran and passes or not, and that
/// records in [asked] that the gate asked what it is missing, which it
/// answers with [missing].
Stage _stage(
  String name,
  List<String> order, {
  bool passes = true,
  List<String>? asked,
  String? missing,
}) => Stage(
  name,
  'the stage $name',
  (gate) async {
    order.add(name);
    return passes;
  },
  missing: (gate) async {
    asked?.add(name);
    return missing;
  },
);

/// [shell], but for every read [refuses] picks, which it answers as a tool
/// that failed: a git that cannot answer one question of the gate's while it
/// answers the others.
final class _Refusing implements Shell {
  const _Refusing(this.shell, this.refuses);

  final Shell shell;
  final bool Function(String executable, List<String> arguments) refuses;

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
    Duration? timeout,
  }) => shell.run(
    executable,
    arguments,
    directory: directory,
    environment: environment,
    timeout: timeout,
  );

  @override
  Future<String?> read(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) async => refuses(executable, arguments)
      ? null
      : shell.read(executable, arguments, directory: directory);

  @override
  Future<RunResult> capture(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
  }) => shell.capture(
    executable,
    arguments,
    directory: directory,
    environment: environment,
  );

  @override
  Future<T> converse<T>(
    String executable,
    List<String> arguments, {
    required Directory directory,
    required Duration timeout,
    required Future<T> Function(
      Stream<List<int>> printed,
      void Function(List<int> words) say,
    )
    talk,
  }) => shell.converse(
    executable,
    arguments,
    directory: directory,
    timeout: timeout,
    talk: talk,
  );

  @override
  Future<RunResult> giveBack(
    String executable,
    List<String> arguments, {
    required Directory directory,
    required Duration timeout,
  }) => shell.giveBack(
    executable,
    arguments,
    directory: directory,
    timeout: timeout,
  );

  @override
  Future<ToolEnding> endRunning() => shell.endRunning();

  @override
  bool get awaitingStart => shell.awaitingStart;
}

void main() {
  late TestTree tree;
  late Directory root;

  void write(String file, String text) => tree.write(file, text);

  setUp(() {
    tree = TestTree();
    root = tree.root;
  });

  tearDown(() => root.deleteSync(recursive: true));

  group('the files of a tree', () {
    test(
      'are the tracked and the untracked, never the ignored or the deleted',
      () async {
        write('untracked.txt', '');
        write('ignored/also.txt', '');
        File(p.join(root.path, 'tool/helper/test/helper_test.dart'))
            .deleteSync();
        expect(await filesOf(root, SystemShell()), [
          '.gitignore',
          'pubspec.yaml',
          'tool/helper/pubspec.yaml',
          'untracked.txt',
        ]);
      },
    );

    test('hold a symbolic link as the link it is, whether it leads to a '
        'file, to a folder or to nothing, and nothing beyond it', () async {
      tree
        ..link('links/file', '../pubspec.yaml')
        ..link('links/folder', '../tool')
        ..link('links/nothing', 'no/such/place');
      final untracked = [
        '.gitignore',
        'links/file',
        'links/folder',
        'links/nothing',
        'pubspec.yaml',
        'tool/helper/pubspec.yaml',
        'tool/helper/test/helper_test.dart',
      ];
      expect(await filesOf(root, SystemShell()), untracked);
      tree.commit();
      expect(
        await filesOf(root, SystemShell()),
        untracked,
        reason: 'a commit holds each link too',
      );
      for (final link in ['links/file', 'links/folder', 'links/nothing']) {
        expect(isLink(root, link), isTrue, reason: link);
      }
      expect(isLink(root, 'pubspec.yaml'), isFalse);
    });

    test('hold a link to another link, the links of a loop, a link to the '
        'folder above it and a link that leads out of the repository, each '
        'as the link it is, and never go round a loop', () async {
      const targets = {
        'links/absolute': '/no/such/place',
        'links/back': 'round',
        'links/climbing': '../../beside',
        'links/first': 'second',
        'links/itself': 'itself',
        'links/round': 'back',
        'links/second': '../pubspec.yaml',
        'links/up': '..',
      };
      targets.forEach(tree.link);
      for (final committed in [false, true]) {
        if (committed) tree.commit();
        expect(
          (await filesOf(
            root,
            SystemShell(),
          )).where((file) => file.startsWith('links/')),
          targets.keys,
          reason: committed ? 'committed' : 'untracked',
        );
      }
      for (final link in targets.keys) {
        expect(isLink(root, link), isTrue, reason: link);
      }
    });

    test('hold a path of spaces and of letters beyond ASCII as the tree '
        'writes it, a link there among them', () async {
      const folder = 'a folder é';
      tree
        ..write('$folder/fïle ü.txt', '')
        ..link('$folder/lïnk to ü', 'fïle ü.txt')
        ..link('$folder/nowhere ñ', 'nö such plàce');
      for (final committed in [false, true]) {
        if (committed) tree.commit();
        expect(
          (await filesOf(
            root,
            SystemShell(),
          )).where((file) => file.startsWith(folder)),
          ['$folder/fïle ü.txt', '$folder/lïnk to ü', '$folder/nowhere ñ'],
          reason: committed ? 'committed' : 'untracked',
        );
      }
      expect(isLink(root, '$folder/lïnk to ü'), isTrue);
      expect(isLink(root, '$folder/nowhere ñ'), isTrue);
      expect(isLink(root, '$folder/fïle ü.txt'), isFalse);
    });

    test('leave out a repository nested in the tree, which git lists as its '
        'folder: no file of this tree', () async {
      final nested = Directory(p.join(root.path, 'nested'))..createSync();
      expect(
        Process.runSync('git', [
          'init',
          '--quiet',
        ], workingDirectory: nested.path).exitCode,
        0,
      );
      File(p.join(nested.path, 'inside.txt')).writeAsStringSync('');
      expect(await filesOf(root, SystemShell()), [
        '.gitignore',
        'pubspec.yaml',
        'tool/helper/pubspec.yaml',
        'tool/helper/test/helper_test.dart',
      ]);
    });

    test('are refused outside a repository', () async {
      final outside = Directory.systemTemp.createTempSync(
        'craft-gate-no-repo-',
      );
      addTearDown(() => outside.deleteSync(recursive: true));
      expect(filesOf(outside, SystemShell()), throwsStateError);
    });
  });

  group('the folder pub resolved a package to', () {
    String config() => p.join(root.path, '.dart_tool', 'package_config.json');
    void configure(String text) {
      File(config())
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text);
    }

    String naming(String rootUri) => jsonEncode({
      'configVersion': 2,
      'packages': [
        {'name': 'craft_gate', 'rootUri': rootUri, 'packageUri': 'lib/'},
      ],
    });

    test('is read for a folder of the package configuration, relative or '
        'absolute, as pub writes one for a path, a git and a hosted '
        'package', () async {
      final elsewhere = Directory(p.join(root.path, 'elsewhere'))..createSync();
      for (final rootUri in ['../tool/helper', elsewhere.uri.toString()]) {
        configure(naming(rootUri));
        final (:folder, :problem) = await resolvedFolderOf(root, 'craft_gate');
        expect(problem, isNull, reason: rootUri);
        expect(
          p.canonicalize(folder!.path),
          p.canonicalize(
            rootUri.startsWith('..')
                ? p.join(root.path, 'tool', 'helper')
                : elsewhere.path,
          ),
          reason: rootUri,
        );
      }
    });

    test('asks for pub get where pub has made no configuration, and takes no '
        'configuration of a folder above for its own', () async {
      configure(naming('../tool/helper'));
      final nested = Directory(p.join(root.path, 'nested'))..createSync();
      for (final at in [nested, root]) {
        if (at == root) File(config()).deleteSync();
        final (:folder, :problem) = await resolvedFolderOf(at, 'craft_gate');
        expect(folder, isNull);
        expect(
          problem,
          '${at.path}: pub has made no package configuration here: run pub '
          'get',
        );
      }
    });

    test('names a configuration that resolves no such package', () async {
      configure(jsonEncode({'configVersion': 2, 'packages': <Object>[]}));
      final (:folder, :problem) = await resolvedFolderOf(root, 'craft_gate');
      expect(folder, isNull);
      expect(problem, '${config()}: pub resolved no craft_gate');
    });

    test('names a resolved package that names no folder', () async {
      configure(naming('https://pub.dev/craft_gate/'));
      final (:folder, :problem) = await resolvedFolderOf(root, 'craft_gate');
      expect(folder, isNull);
      expect(
        problem,
        '${config()}: the resolved craft_gate names no folder: '
        'https://pub.dev/craft_gate/',
      );
    });

    test('names a configuration the Dart tools cannot read, in their '
        'words', () async {
      for (final (text, words) in [
        ('no json', 'Unexpected character'),
        ('{"configVersion": 2}', 'Missing packages list'),
        (
          '{"configVersion": 9, "packages": []}',
          'Invalid argument (configVersion): Configuration version 9: Must be '
              '2: 9',
        ),
      ]) {
        configure(text);
        final (:folder, :problem) = await resolvedFolderOf(root, 'craft_gate');
        expect(folder, isNull, reason: text);
        expect(
          problem,
          '${root.path}: pub wrote no package configuration the Dart tools '
          'can read: $words',
          reason: text,
        );
      }
    });
  });

  group('the machine\'s own tools', () {
    final shell = SystemShell();

    test('are handed the variables a run names, beside its own', () async {
      Future<int> probe({Map<String, String>? environment}) => shell.run(
        'sh',
        ['-c', 'test "\$CRAFT_GATE_PROBE" = yes && test -n "\$PATH"'],
        directory: root,
        environment: environment,
        timeout: const Duration(minutes: 1),
      );
      expect(await probe(environment: {'CRAFT_GATE_PROBE': 'yes'}), 0);
      expect(await probe(), 1);
    });

    test('read as failed when a tool is not on the machine', () async {
      expect(await shell.read('no-such-craft-tool', [], directory: root), null);
      expect(await shell.read('false', [], directory: root), isNull);
      expect(await shell.read('echo', ['words'], directory: root), 'words\n');
    });
  });

  test(
    'the packages are read from their manifests, the top one first',
    () async {
      final packages = await packagesOf(root, SystemShell());
      expect(packages.map((package) => package.name), ['top', 'helper']);
      final [top, helper] = packages;
      expect(
        (top.usesFlutter, top.tool, top.published, top.hasTests),
        (true, 'flutter', true, false),
      );
      expect(
        (helper.usesFlutter, helper.tool, helper.published, helper.hasTests),
        (false, 'dart', false, true),
      );
    },
  );

  test('the root\'s own package is first, before one that sits a single '
      'folder down and one further down', () async {
    // Its manifest is listed before the root's own, so only its depth puts
    // the root first.
    write('alpha/pubspec.yaml', 'name: alpha\npublish_to: none\n');
    final packages = await packagesOf(root, SystemShell());
    expect(packages.map((package) => package.name), ['top', 'alpha', 'helper']);
  });

  group('the words of a link', () {
    /// What [leadsOut] answers for a link at [link] whose target is [target].
    String? asked(String link, String target) {
      tree.link(link, target);
      addTearDown(() {
        final made = Link(p.join(root.path, link));
        if (FileSystemEntity.isLinkSync(made.path)) made.deleteSync();
      });
      final answer = leadsOut(root, link);
      Link(p.join(root.path, link)).deleteSync();
      return answer;
    }

    test('lead out of the repository when they are an absolute path, even '
        'one back into the tree, or climb out of its root from the folder '
        'the link is in, even to come back in', () {
      for (final (link, target) in [
        ('out', '/etc/hosts'),
        ('out', p.join(root.path, 'pubspec.yaml')),
        ('out', '../beside'),
        ('deep/out', '../../beside'),
        ('deep/er/out', '../../../beside/file.txt'),
        ('deep/out', '../../${p.basename(root.path)}/pubspec.yaml'),
        ('deep/out', 'er/../../../beside'),
      ]) {
        expect(asked(link, target), target, reason: '$link -> $target');
      }
    });

    test('stay within it otherwise, whatever they lead to: a file, a '
        'folder, the root itself, nothing, or the link again', () {
      for (final (link, target) in [
        ('in', 'pubspec.yaml'),
        ('deep/in', '../pubspec.yaml'),
        ('deep/er/in', '../../tool/../pubspec.yaml'),
        ('deep/in', '..'),
        ('deep/er/in', '../..'),
        ('in', 'no/such/place'),
        ('in', 'in'),
        ('in', '.'),
      ]) {
        expect(asked(link, target), isNull, reason: '$link -> $target');
      }
    });

    test('are weighed as words: a path climbs out of the root when its '
        'resolved form begins above it', () {
      for (final path in ['..', '../x', 'a/../../x', './../x', '../a/..']) {
        expect(climbsOut(path), isTrue, reason: path);
      }
      for (final path in ['.', 'a', 'a/..', 'a/../b', 'a/b/../..', '..a']) {
        expect(climbsOut(path), isFalse, reason: path);
      }
    });
  });

  test('a link of a manifest\'s name is a package only where it leads to a '
      'manifest: one that leads to a folder or to nothing is none, and no '
      'crash', () async {
    tree
      ..link('folder/pubspec.yaml', '../tool')
      ..link('nothing/pubspec.yaml', 'no/such/manifest')
      ..link('linked/pubspec.yaml', '../tool/helper/pubspec.yaml');
    final packages = await packagesOf(root, SystemShell());
    expect(
      [
        for (final package in packages)
          (p.relative(package.directory.path, from: root.path), package.name),
      ],
      [
        ('.', 'top'),
        ('linked', 'helper'),
        (p.join('tool', 'helper'), 'helper'),
      ],
    );
  });

  group('a run', () {
    final said = <String>[];
    late List<String> order;
    late List<String> asked;
    Future<int> run(
      List<String> arguments, {
      Set<String> failing = const {},
      Map<String, String> missing = const {},
    }) {
      said.clear();
      order = [];
      asked = [];
      return runGate(
        arguments,
        root: root,
        shell: RecordingShell(),
        say: said.add,
        stages: [
          for (final name in ['one', 'two', 'three'])
            _stage(
              name,
              order,
              passes: !failing.contains(name),
              asked: asked,
              missing: missing[name],
            ),
        ],
      );
    }

    test('takes every stage in order when none is named', () async {
      expect(await run([]), 0);
      expect(order, ['one', 'two', 'three']);
      expect(said.last, 'gate: passed');
    });

    test('takes the named stages alone, in the gate\'s order', () async {
      expect(await run(['three', 'one']), 0);
      expect(order, ['one', 'three']);
    });

    test(
      'runs every stage after one fails, and names each that failed',
      () async {
        expect(await run([], failing: {'one', 'three'}), 1);
        expect(order, ['one', 'two', 'three']);
        expect(said, contains('gate: one: FAILED'));
        expect(said.last, 'gate: failed: one three');
      },
    );

    /// A run of one stage in which a stop comes as the run asks git with
    /// [asking] its first word, and nothing else in the run is scripted.
    Future<int> stoppedAsking(String asking) async {
      final stops = StreamController<void>.broadcast(sync: true);
      addTearDown(stops.close);
      said.clear();
      order = [];
      return runGate(
        [],
        root: root,
        shell: _Refusing(RecordingShell(), (executable, arguments) {
          if (executable == 'git' && arguments.first == asking) {
            stops.add(null);
          }
          return false;
        }),
        say: said.add,
        interrupts: stops.stream,
        stages: [_stage('one', order)],
      );
    }

    test('starts no stage after a stop that came before the first, and '
        'answers a failure that names the stop', () async {
      // The run asks git which locks moved after it has read its packages,
      // and before its first stage.
      expect(await stoppedAsking('diff'), 1);
      expect(order, isEmpty);
      expect(said, [
        'gate: stopped: ending the tool that is running.',
        'gate: failed: the run was stopped',
      ]);
    });

    test('answers a failure, and says what was thrown, where a step whose '
        'tool the stop ended throws for what it did not get', () async {
      // The run asks git for the files of its tree first of all, and takes
      // no answer for a tree that is no repository.
      expect(await stoppedAsking('ls-files'), 1);
      expect(order, isEmpty);
      expect(said, [
        'gate: stopped: ending the tool that is running.',
        'gate: stopped: the step at work then threw: Bad state: '
            'git lists no file of ${root.path}: it is no git repository, or one '
            'git cannot read',
      ]);
    });

    test('names the stage a stop reached, and every stage that failed '
        'before it, when the stopped stage throws for the tool it did not '
        'get, and starts nothing after it', () async {
      final stops = StreamController<void>.broadcast(sync: true);
      addTearDown(stops.close);
      said.clear();
      order = [];
      final outcome = await runGateStages(
        [],
        root: root,
        shell: RecordingShell(),
        say: said.add,
        interrupts: stops.stream,
        stages: [
          _stage('one', order, passes: false),
          Stage('two', 'the stage two', (gate) async {
            order.add('two');
            stops.add(null);
            // The next tool this stage asks meets the shell that refuses
            // what a stopped run did not start, as `dart analyze` meets it
            // when the stop ended analyze itself.
            await gate.shell.run('dart', ['analyze'], directory: root);
            return true;
          }),
          _stage('three', order),
        ],
      );
      expect(outcome.code, 1);
      expect(outcome.failed, ['one', 'two']);
      expect(order, ['one', 'two']);
      expect(
        said.where(
          (line) => line.startsWith(
            'gate: stopped: the step at work then threw: ProcessException',
          ),
        ),
        hasLength(1),
      );
      expect(said, contains('gate: two: FAILED'));
      expect(said.last, 'gate: failed: one two');
    });

    test('fails the stage a stop reaches while the stage is asked what it '
        'misses, starts nothing after it, and answers a failure', () async {
      final stops = StreamController<void>.broadcast(sync: true);
      said.clear();
      order = [];
      final code = await runGate(
        [],
        root: root,
        shell: RecordingShell(),
        say: said.add,
        interrupts: stops.stream,
        stages: [
          Stage(
            'one',
            'the stage one',
            (gate) async {
              order.add('one');
              return true;
            },
            missing: (gate) async {
              stops.add(null);
              return 'no tool: install the tool';
            },
          ),
          _stage('two', order),
        ],
      );
      await stops.close();
      expect(code, 1);
      expect(order, isEmpty);
      expect(said, contains('gate: one: FAILED'));
      expect(said.last, 'gate: failed: one');
    });

    test('skips by name a stage that is missing what it needs: it is not '
        'run, it neither passes nor fails, and the run names it once more '
        'before its verdict', () async {
      expect(await run([], missing: {'two': 'no tool: install the tool'}), 0);
      expect(order, ['one', 'three']);
      expect(said, [
        'gate: one: the stage one',
        'gate: one: passed',
        'gate: two: skipped: no tool: install the tool',
        'gate: three: the stage three',
        'gate: three: passed',
        'gate: skipped: two',
        'gate: passed',
      ]);
    });

    test('names every stage it skipped, beside the ones that failed', () async {
      expect(
        await run(
          [],
          failing: {'one'},
          missing: {'two': 'no tool', 'three': 'no parent'},
        ),
        1,
      );
      expect(order, ['one']);
      expect(said.skip(2), [
        'gate: two: skipped: no tool',
        'gate: three: skipped: no parent',
        'gate: skipped: two three',
        'gate: failed: one',
      ]);
    });

    test('asks a stage what it is missing only when it would run it, and '
        'says nothing of skipping where it skipped nothing', () async {
      expect(await run(['three', 'one'], missing: {'two': 'no tool'}), 0);
      expect(asked, ['one', 'three']);
      expect(order, ['one', 'three']);
      expect(said, [
        'gate: one: the stage one',
        'gate: one: passed',
        'gate: three: the stage three',
        'gate: three: passed',
        'gate: passed',
      ]);
    });

    test('refuses a stage it does not have, and runs none', () async {
      expect(await run(['two', 'four']), usageError);
      expect(order, isEmpty);
      expect(said.first, 'gate: no stage is called four');
    });
  });

  group('resolving a package with Flutter takes out first every copy '
      'Flutter made of a plugin of the repository in any of its packages, '
      'and', () {
    late RecordingShell shell;
    late List<String> standing;
    late List<String> said;

    /// What Flutter answers of its configuration on this machine.
    var flutterConfig = '{}';

    /// Where Flutter copies the plugin in [package], a path from the root,
    /// under the build folder [build]: named after the plugin's folder.
    String copy(String package, [String build = 'build']) =>
        p.join(package, build, 'ios', 'SourcePackages', p.basename(root.path));

    bool there(String path) =>
        FileSystemEntity.typeSync(
          p.join(root.path, path),
          followLinks: false,
        ) !=
        FileSystemEntityType.notFound;

    /// A gate over the tree, whose `flutter pub get` records which of
    /// [watched] stand when it starts.
    Future<Gate> gate(List<String> watched, {Directory? at}) async {
      standing = [];
      said = [];
      final top = at ?? root;
      shell = RecordingShell(
        readOf: (executable, arguments, _) =>
            '$executable ${arguments.join(' ')}' == 'flutter config --machine'
            ? flutterConfig
            : null,
        real: const {'git'},
        exitCodeOf: (executable, arguments, _) {
          if (executable == 'flutter' && arguments.first == 'pub') {
            standing.addAll(watched.where(there));
          }
          return 0;
        },
      );
      return Gate(
        root: top,
        packages: await packagesOf(top, shell),
        shell: shell,
        say: said.add,
        environment: const {},
      );
    }

    /// A folder outside the repository holding the file `kept`, which no
    /// resolving may touch, and the folders of a copy under [build].
    Directory outside(String build) {
      final folder = Directory(
        Directory.systemTemp
            .createTempSync('craft-gate-outside-')
            .resolveSymbolicLinksSync(),
      );
      addTearDown(() => folder.deleteSync(recursive: true));
      File(p.join(folder.path, build, 'ios', 'SourcePackages', 'kept'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('');
      return folder;
    }

    /// Whether the file `kept` that [outside] made still stands under [build].
    bool kept(Directory folder, String build) =>
        File(p.join(folder.path, build, 'ios', 'SourcePackages', 'kept'))
            .existsSync();

    setUp(() {
      flutterConfig = '{}';
      write('.gitignore', 'ignored/\nbuild/\nout/\n');
      write(
        'pubspec.yaml',
        'name: top\n'
            'dependencies:\n'
            '  flutter:\n'
            '    sdk: flutter\n'
            'flutter:\n'
            '  plugin:\n'
            '    platforms:\n'
            '      ios:\n'
            '        pluginClass: TopPlugin\n',
      );
      write(
        'example/pubspec.yaml',
        'name: top_example\n'
            'publish_to: none\n'
            'dependencies:\n'
            '  flutter:\n'
            '    sdk: flutter\n',
      );
    });

    test('so none holds the one before it: what lies beyond a link in a '
        'copy is left, as is what Xcode keeps there of its own, and git is '
        'never run in a copy, though it holds a .git', () async {
      final outside = Directory(
        Directory.systemTemp
            .createTempSync('craft-gate-outside-')
            .resolveSymbolicLinksSync(),
      );
      addTearDown(() => outside.deleteSync(recursive: true));
      File(p.join(outside.path, 'kept')).writeAsStringSync('');
      write(p.join(copy('.'), 'lib', 'stale.dart'), '');
      write(p.join(copy('.'), '.git'), 'gitdir: ${root.path}/.git\n');
      write(p.join(copy(copy('.')), 'lib', 'older.dart'), '');
      tree.link(p.join(copy('.'), 'outside'), outside.path);
      write(p.join(copy('example'), 'lib', 'stale.dart'), '');
      final xcodes = p.join(p.dirname(copy('example')), 'workspace-state.json');
      write(xcodes, '{}');
      final run = await gate([copy('.'), copy('example')]);
      for (final package in run.packages) {
        expect(await run.resolve(package), isTrue, reason: package.name);
      }
      expect(
        shell.ran.map((each) => each.command),
        contains('flutter pub get --enforce-lockfile'),
      );
      expect(standing, isEmpty);
      expect(there(copy('.')), isFalse);
      expect(there(copy('example')), isFalse);
      expect(there(xcodes), isTrue);
      expect(File(p.join(outside.path, 'kept')).existsSync(), isTrue);
      expect(
        {
          for (final (command, directory) in [
            for (final each in shell.asked) (each.command, each.directory),
            for (final each in shell.ran) (each.command, each.directory),
          ])
            if (command.startsWith('git ')) directory.path,
        },
        {root.path},
      );
      expect(
        shell.asked.where((each) => each.command.startsWith('flutter ')),
        hasLength(1),
        reason: 'Flutter is asked its build folder once in a run',
      );
    });

    test('is the road pubGet takes too, with the arguments it is given and '
        'no cache: each call takes the copies out and runs pub get', () async {
      final run = await gate([copy('.')]);
      for (final arguments in [
        const <String>[],
        const ['--offline'],
      ]) {
        write(p.join(copy('.'), 'lib', 'stale.dart'), '');
        expect(await run.pubGet(run.packages.first, arguments), 0);
        expect(standing, isEmpty);
      }
      expect(
        shell.ran
            .map((each) => each.command)
            .where((command) => command.startsWith('flutter pub get')),
        ['flutter pub get', 'flutter pub get --offline'],
      );
    });

    test('takes the copies out again before each one, as the one before '
        'made them', () async {
      final run = await gate([copy('.'), copy('example')]);
      final [top, example, ...] = run.packages;
      expect(await run.resolve(top), isTrue);
      write(p.join(copy('.'), 'lib', 'top.dart'), '');
      expect(await run.resolve(example), isTrue);
      expect(standing, isEmpty);
    });

    test('finds the build folder where Flutter says it is', () async {
      flutterConfig = '{"build-dir": "out"}';
      write(p.join(copy('.', 'out'), 'lib', 'stale.dart'), '');
      write(p.join(copy('.'), 'lib', 'none.dart'), '');
      final run = await gate([]);
      expect(await run.resolve(run.packages.first), isTrue);
      expect(there(copy('.', 'out')), isFalse);
      expect(there(copy('.')), isTrue);
    });

    test('takes out a link at the copy as the link it is, and leaves what it '
        'leads to', () async {
      final away = outside('.');
      File(p.join(away.path, 'kept')).writeAsStringSync('');
      tree.link(copy('.'), away.path);
      final run = await gate([]);
      expect(await run.resolve(run.packages.first), isTrue);
      expect(there(copy('.')), isFalse);
      expect(File(p.join(away.path, 'kept')).existsSync(), isTrue);
      expect(kept(away, '.'), isTrue);
    });

    for (final level in [
      ['build'],
      ['build', 'ios'],
      ['build', 'ios', 'SourcePackages'],
    ]) {
      test('goes through no link on the way to a copy: where '
          '${p.posix.joinAll(level)} is one, in the root or in a package, '
          'what it leads to stays as it is', () async {
        // Below the link, the rest of the way to a copy, holding a file.
        final rest = [
          ...['build', 'ios', 'SourcePackages'].skip(level.length),
          p.basename(root.path),
          'lib',
          'kept.dart',
        ];
        final targets = <Directory>[];
        for (final holder in ['.', 'example']) {
          final target = outside('.');
          File(p.joinAll([target.path, ...rest]))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('');
          tree.link(p.joinAll([holder, ...level]), target.path);
          targets.add(target);
        }
        final run = await gate([]);
        for (final package in run.packages) {
          expect(await run.resolve(package), isTrue, reason: package.name);
        }
        for (final target in targets) {
          expect(kept(target, '.'), isTrue);
          expect(File(p.joinAll([target.path, ...rest])).existsSync(), isTrue);
        }
      });
    }

    for (final (holder, other) in [('.', 'example'), ('example', '.')]) {
      test('leaves a copy a commit holds a file of under another case of its '
          "letters, which a Mac's file system finds at the copy's place, in "
          '${holder == '.' ? 'the root' : 'a package'}', () async {
        final held = p.join(
          holder,
          'Build',
          'ios',
          'SourcePackages',
          p.basename(root.path),
          'lib',
          'held.dart',
        );
        write(held, '');
        tree.git(['add', '--force', '--', held]);
        write(p.join(copy('.'), 'lib', 'stale.dart'), '');
        write(p.join(copy('example'), 'lib', 'stale.dart'), '');
        final run = await gate([]);
        for (final package in run.packages) {
          expect(await run.resolve(package), isTrue, reason: package.name);
        }
        expect(there(held), isTrue);
        expect(there(copy(holder)), isTrue);
        expect(there(copy(other)), isFalse);
      });
    }

    test('takes out a copy beside a folder a commit holds a file of, whose '
        "name only begins as the copy's does", () async {
      final beside = p.join(
        'build',
        'ios',
        'SourcePackages',
        '${p.basename(root.path)}2',
        'lib',
        'held.dart',
      );
      write(beside, '');
      tree.git(['add', '--force', '--', beside]);
      write(p.join(copy('.'), 'lib', 'stale.dart'), '');
      write(p.join(copy('example'), 'lib', 'stale.dart'), '');
      final run = await gate([]);
      for (final package in run.packages) {
        expect(await run.resolve(package), isTrue, reason: package.name);
      }
      expect(there(beside), isTrue);
      expect(there(copy('.')), isFalse);
      expect(there(copy('example')), isFalse);
    });

    test('leaves a copy git ignores where git cannot say what a commit holds '
        'in it', () async {
      write(p.join(copy('.'), 'lib', 'stale.dart'), '');
      final ready = await gate([]);
      final run = Gate(
        root: root,
        packages: ready.packages,
        shell: _Refusing(
          ready.shell,
          (executable, arguments) =>
              executable == 'git' && arguments.first == 'ls-files',
        ),
        say: (_) {},
        environment: const {},
      );
      expect(await run.resolve(run.packages.first), isTrue);
      expect(there(copy('.')), isTrue);
      expect(
        shell.asked.map((each) => each.command),
        contains('git check-ignore --quiet -- ${p.normalize(copy('.'))}'),
        reason: 'git answered that it ignores the copy',
      );
    });

    test(
      'leaves a copy a commit holds, though git ignores the folder',
      () async {
        write(p.join(copy('.'), 'lib', 'held.dart'), '');
        tree.git(['add', '--force', '--', copy('.')]);
        write(p.join(copy('example'), 'lib', 'stale.dart'), '');
        final run = await gate([]);
        for (final package in run.packages) {
          expect(await run.resolve(package), isTrue, reason: package.name);
        }
        expect(there(p.join(copy('.'), 'lib', 'held.dart')), isTrue);
        expect(there(copy('example')), isFalse);
      },
    );

    test('leaves a copy git does not ignore', () async {
      flutterConfig = '{"build-dir": "kept-by-hand"}';
      write(p.join(copy('.', 'kept-by-hand'), 'lib', 'mine.dart'), '');
      write(p.join(copy('example', 'kept-by-hand'), 'lib', 'mine.dart'), '');
      final run = await gate([]);
      for (final package in run.packages) {
        expect(await run.resolve(package), isTrue, reason: package.name);
      }
      expect(there(copy('.', 'kept-by-hand')), isTrue);
      expect(there(copy('example', 'kept-by-hand')), isTrue);
    });

    for (final (name, folderOf) in <(String, String Function(Directory))>[
      (
        'climbs out of the folder Flutter runs in',
        (away) => p.join('..', p.basename(away.path)),
      ),
      (
        'climbs out of it after going into a folder of it',
        (away) => p.join('build', '..', '..', p.basename(away.path)),
      ),
      (
        'climbs out of it and back into it, which in another checkout leads '
            'elsewhere',
        (_) => p.join('..', p.basename(root.path), 'build'),
      ),
      ('is an absolute path', (away) => away.path),
    ]) {
      test('leaves every folder alone, and says so, where Flutter builds '
          'into a folder that $name', () async {
        final away = outside('.');
        final plugin = p.join(
          away.path,
          'ios',
          'SourcePackages',
          p.basename(root.path),
        );
        Directory(plugin).createSync(recursive: true);
        final folder = folderOf(away);
        flutterConfig = '{"build-dir": ${jsonEncode(folder)}}';
        write(p.join(copy('.'), 'lib', 'stale.dart'), '');
        final run = await gate([]);
        expect(await run.resolve(run.packages.first), isTrue);
        expect(Directory(plugin).existsSync(), isTrue);
        expect(kept(away, '.'), isTrue);
        expect(there(copy('.')), isTrue);
        expect(said, [
          'gate: Flutter builds into $folder, which lies outside the '
              "repository's own folders: its copies of the plugin are not "
              'taken out',
        ]);
      });
    }

    test('takes the copies out of a repository reached through a link, '
        'named by the folder the link leads to', () async {
      final home = Directory.systemTemp.createTempSync('craft-gate-home-');
      addTearDown(() => home.deleteSync(recursive: true));
      final via = Link(p.join(home.path, 'checkout'))..createSync(root.path);
      write(p.join(copy('.'), 'lib', 'stale.dart'), '');
      final run = await gate([], at: Directory(via.path));
      expect(await run.resolve(run.packages.first), isTrue);
      expect(there(copy('.')), isFalse);
      expect(Directory(root.path).existsSync(), isTrue);
    });

    test('takes nothing out, and asks Flutter nothing, before dart resolves '
        'a package, or in a repository that has no plugin', () async {
      write(p.join(copy('.'), 'lib', 'stale.dart'), '');
      var run = await gate([]);
      final helper = run.packages.singleWhere(
        (package) => package.name == 'helper',
      );
      expect(await run.resolve(helper), isTrue);
      expect(there(copy('.')), isTrue);
      write(
        'pubspec.yaml',
        'name: top\ndependencies:\n  flutter:\n    sdk: '
            'flutter\n',
      );
      run = await gate([]);
      expect(await run.resolve(run.packages.first), isTrue);
      expect(there(copy('.')), isTrue);
      expect(
        shell.asked.where((each) => !each.command.startsWith('git ')),
        isEmpty,
      );
    });
  });

  group('the stage', () {
    Future<(int, RecordingShell)> run(
      String stage, {
      int Function(String, List<String>, Directory)? exitCodeOf,
      RunResult Function(String, List<String>, Directory)? captureOf,
    }) async {
      final shell = RecordingShell(
        exitCodeOf: exitCodeOf,
        captureOf: captureOf,
      );
      return (
        await runGate([stage], root: root, shell: shell, say: (_) {}),
        shell,
      );
    }

    test('format checks the whole tree and changes nothing', () async {
      final (code, shell) = await run('format');
      expect(code, 0);
      expect(
        shell.ran.single.command,
        'dart format --output=none --set-exit-if-changed '
        'tool/helper/test/helper_test.dart',
      );
      expect(shell.ran.single.directory.path, root.path);
    });

    test(
      'format hands dart format each Dart file the tree lists, and none '
      'git ignores: a copy of the plugin Flutter leaves in a build folder, '
      'with its own .git, is never read, and git is never run in it',
      () async {
        write('lib/top.dart', '');
        write('ignored/build/copy/lib/top.dart', 'stale  (  )');
        write('ignored/build/copy/.git', 'gitdir: ${root.path}/.git\n');
        tree
          ..link('lib/linked.dart', 'top.dart')
          ..link('lib/gone.dart', 'no/such.dart');
        final (code, shell) = await run('format');
        expect(code, 0);
        expect(
          shell.ran.single.command,
          'dart format --output=none --set-exit-if-changed lib/top.dart '
          'tool/helper/test/helper_test.dart',
        );
        expect(
          {
            for (final (command, directory) in [
              for (final each in shell.asked) (each.command, each.directory),
              for (final each in shell.ran) (each.command, each.directory),
            ])
              if (command.startsWith('git ')) directory.path,
          },
          {root.path},
        );
      },
    );

    test(
      'format passes, and starts no dart format, where the tree lists no '
      'Dart file: handed no file, dart format reads standard input',
      () async {
        tree.remove('tool/helper/test/helper_test.dart');
        final (code, shell) = await run('format');
        expect(code, 0);
        expect(shell.ran, isEmpty);
      },
    );

    for (final (which, pick) in <(String, String Function(List<String>))>[
      ('the first', (names) => names.first),
      ('a middle', (names) => names[names.length ~/ 2]),
      ('the last', (names) => names.last),
    ]) {
      test('format hands a tree with more Dart files than one command line '
          'holds to dart format in several commands, each within the budget, '
          'whole names in the order listed, each once, and fails where '
          '$which of them fails', () async {
        final folder = p.posix.joinAll([
          'lib',
          'd' * 200,
          'é' * 100,
          'f' * 200,
        ]);
        final names = [
          for (var i = 0; i < 500; i++)
            '$folder/${i.toString().padLeft(3, '0')}.dart',
        ];
        for (final name in names) {
          write(name, '');
        }
        final failing = pick(names);
        final (code, shell) = await run(
          'format',
          exitCodeOf: (executable, arguments, _) =>
              executable == 'dart' && arguments.contains(failing) ? 1 : 0,
        );
        expect(code, 1, reason: 'a failing command fails the stage');
        const prefix = 'format --output=none --set-exit-if-changed ';
        final commands = [
          for (final each in shell.ran)
            each.command.substring('dart '.length + prefix.length).split(' '),
        ];
        expect(commands.length, greaterThan(2));
        final at = commands.indexWhere((batch) => batch.contains(failing));
        expect(switch (at) {
          0 => 'the first',
          _ when at == commands.length - 1 => 'the last',
          _ => 'a middle',
        }, which);
        for (final batch in commands) {
          expect(
            batch.fold<int>(
              0,
              (sum, name) => sum + utf8.encode(name).length + 1,
            ),
            lessThanOrEqualTo(commandLineBudget),
          );
        }
        final handed = commands.expand((batch) => batch).toList();
        expect(handed.where(names.contains), names, reason: 'each once');
      });
    }

    test('a run holds names up to the budget exactly, and a name that would '
        'pass it starts the next', () {
      final first = 'f' * (commandLineBudget - commandLineBudget ~/ 2 - 1);
      final second = 's' * (commandLineBudget ~/ 2 - 1);
      expect(inBatches([first, second]), [
        [first, second],
      ]);
      expect(inBatches([first, '${second}s']), [
        [first],
        ['${second}s'],
      ]);
    });

    test('a name over the budget on its own is a run of its own, and no '
        'file is no run', () {
      final long = 'x' * (commandLineBudget + 1);
      expect(inBatches(['a', long, 'b']), [
        ['a'],
        [long],
        ['b'],
      ]);
      expect(inBatches([]), isEmpty);
    });

    test('format fails when dart format would change a file', () async {
      final (code, _) = await run(
        'format',
        exitCodeOf: (executable, arguments, _) =>
            executable == 'dart' && arguments.first == 'format' ? 1 : 0,
      );
      expect(code, 1);
    });

    test(
      'analyze resolves every package by its lock file, then fails on an info '
      'and holds the code to the process rule',
      () async {
        final (code, shell) = await run('analyze');
        expect(code, 0);
        expect(shell.ran.map((each) => each.command), [
          'flutter pub get --enforce-lockfile',
          'dart pub get --enforce-lockfile',
          'dart analyze --fatal-infos',
          'dart run craft_gate:foreign_processes',
        ]);
      },
    );

    test('analyze fails where the analyzer finds something and where code '
        'reaches a process it did not start, having run both', () async {
      for (final failing in [
        'analyze --fatal-infos',
        'run craft_gate:foreign_processes',
      ]) {
        final (code, shell) = await run(
          'analyze',
          exitCodeOf: (executable, arguments, _) =>
              arguments.join(' ') == failing ? 1 : 0,
        );
        expect(code, 1, reason: failing);
        expect(
          shell.ran.map((each) => each.command),
          containsAll([
            'dart analyze --fatal-infos',
            'dart run craft_gate:foreign_processes',
          ]),
        );
      }
    });

    test('analyze fails when a package does not resolve as locked', () async {
      final (code, shell) = await run(
        'analyze',
        exitCodeOf: (executable, arguments, _) =>
            arguments.first == 'pub' ? 1 : 0,
      );
      expect(code, 1);
      expect(
        shell.ran.map((each) => each.command),
        isNot(contains('dart analyze --fatal-infos')),
      );
    });

    test('test runs each package that has tests with its own tool', () async {
      write('test/top_test.dart', '');
      final (code, shell) = await run('test');
      expect(code, 0);
      expect(
        shell.ran
            .map((each) => each.command)
            .where(
              (command) =>
                  command.startsWith('flutter test') || command == 'dart test',
            ),
        // Flutter's test runs held to four testers; a Dart package's own
        // test starts as it ever did.
        ['flutter test -j 4', 'dart test'],
      );
    });

    test(
      'test fails when one package\'s tests fail, and still runs the rest',
      () async {
        write('test/top_test.dart', '');
        final (code, shell) = await run(
          'test',
          exitCodeOf: (executable, arguments, _) =>
              executable == 'flutter' && arguments.first == 'test' ? 1 : 0,
        );
        expect(code, 1);
        expect(shell.ran.last.command, 'dart test');
      },
    );

    test(
      'publish asks pub about a copy of the tree as a commit would hold it',
      () async {
        write('uncommitted.txt', '');
        write('ignored/also.txt', '');
        late Set<String> held;
        final (code, shell) = await run(
          'publish',
          captureOf: (executable, arguments, directory) {
            if (arguments.contains('--dry-run')) {
              held = {
                for (final file
                    in directory.listSync(recursive: true).whereType<File>())
                  p.relative(file.path, from: directory.path),
              };
            }
            return const RunResult(0, 'Package has 0 warnings.\n', '');
          },
        );
        expect(code, 0);
        // The one published package is asked about, in a folder that is not the repository.
        expect(shell.ran.map((each) => each.command), [
          'flutter pub get --enforce-lockfile',
        ]);
        expect(shell.captured.map((each) => each.command), [
          'flutter pub publish --dry-run',
        ]);
        expect(
          shell.ran.every(
            (each) =>
                !p.isWithin(root.path, each.directory.path) &&
                each.directory.path != root.path,
          ),
          isTrue,
        );
        expect(
          held,
          containsAll([
            'pubspec.yaml',
            'uncommitted.txt',
            p.join('tool', 'helper', 'pubspec.yaml'),
          ]),
        );
        expect(held.where((file) => p.split(file).first == 'ignored'), isEmpty);
        expect(
          shell.captured.last.directory.existsSync(),
          isFalse,
          reason: 'the copy is removed',
        );
      },
    );

    test('publish hands pub each link of the tree as a link with the '
        'target the tree\'s own has, never as what it leads to: one to a '
        'file, to a folder, to nothing, to another link, of a loop, to the '
        'folder above it, and one in a path of spaces and of letters beyond '
        'ASCII', () async {
      const targets = {
        'links/file': '../pubspec.yaml',
        'links/folder': '../tool',
        'links/nothing': 'no/such/place',
        'links/first': 'second',
        'links/second': '../pubspec.yaml',
        'links/itself': 'itself',
        'links/round': 'back',
        'links/back': 'round',
        'links/up': '..',
        'a folder é/lïnk to ü': '../nö such plàce',
      };
      targets.forEach(tree.link);
      tree.commit();
      late Map<String, String?> copied;
      late List<String> beyond;
      final (code, _) = await run(
        'publish',
        captureOf: (executable, arguments, directory) {
          if (arguments.contains('--dry-run')) {
            copied = {
              for (final link in targets.keys)
                link: FileSystemEntity.isLinkSync(p.join(directory.path, link))
                    ? Link(p.join(directory.path, link)).targetSync()
                    : null,
            };
            // What the copy itself holds, no link followed: nothing a link
            // leads to was copied in beside it or in its place.
            beyond = [
              for (final entity in Directory(
                p.join(directory.path, 'links'),
              ).listSync(recursive: true, followLinks: false))
                if (entity is! Link)
                  p.relative(entity.path, from: directory.path),
            ];
          }
          return const RunResult(0, 'Package has 0 warnings.\n', '');
        },
      );
      expect(code, 0);
      expect(copied, targets);
      expect(beyond, isEmpty);
    });

    test('publish and pana make no copy of a tree that holds a link out of '
        'the repository, and ask their tool nothing: each such link is '
        'named with where it leads, an absolute path and one that climbs '
        'out of the root alike', () async {
      final outside = Directory.systemTemp.createTempSync('craft-gate-far-');
      addTearDown(() => outside.deleteSync(recursive: true));
      final beyond = p.join(outside.path, 'beyond.txt');
      File(beyond).writeAsStringSync('beyond\n');
      final climbing = '../../${p.basename(outside.path)}/beyond.txt';
      tree
        ..link('links/absolute', beyond)
        ..link('links/climbing', climbing)
        ..link('links/within', '../pubspec.yaml')
        ..commit();
      // Each leads to a file that is there, which pub would publish.
      expect(tree.textOf('links/absolute'), 'beyond\n');
      expect(tree.textOf('links/climbing'), 'beyond\n');
      final scratch = Directory.systemTemp.createTempSync('craft-gate-temp-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      for (final stage in ['publish', 'pana']) {
        final said = <String>[];
        final shell = RecordingShell();
        expect(
          await IOOverrides.runZoned(
            () => runGate([stage], root: root, shell: shell, say: said.add),
            getSystemTempDirectory: () => scratch,
          ),
          1,
          reason: stage,
        );
        expect(said.skip(1), [
          for (final (link, target) in [
            ('links/absolute', beyond),
            ('links/climbing', climbing),
          ])
            'gate: $stage: $link: a symbolic link to $target, which leads '
                'out of the repository: a commit holds the link and nothing '
                'beyond it, and pub would publish whatever lies there on the '
                'machine that publishes',
          'gate: $stage: FAILED',
          'gate: failed: $stage',
        ]);
        expect(shell.captured, isEmpty, reason: '$stage asks its tool nothing');
        expect(scratch.listSync(), isEmpty, reason: '$stage makes no copy');
      }
    });

    test(
      'publish leaves no copy behind when the tree cannot be copied',
      () async {
        write('unreadable.txt', 'kept from the copy');
        final unreadable = p.join(root.path, 'unreadable.txt');
        expect(Process.runSync('chmod', ['000', unreadable]).exitCode, 0);
        final scratch = Directory.systemTemp.createTempSync('craft-gate-temp-');
        addTearDown(() => scratch.deleteSync(recursive: true));
        await expectLater(
          IOOverrides.runZoned(
            () => run('publish'),
            getSystemTempDirectory: () => scratch,
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(scratch.listSync(), isEmpty, reason: 'the half copy is removed');
      },
    );

    test('publish fails when the dry run has a warning', () async {
      final (code, _) = await run(
        'publish',
        captureOf: (executable, arguments, _) => arguments.contains('--dry-run')
            ? const RunResult(65, '', '')
            : const RunResult(0, '', ''),
      );
      expect(code, 1);
    });
  });
}
