import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

Stage _stage(String name, List<String> order, {bool passes = true}) =>
    Stage(name, 'the stage $name', (gate) async {
      order.add(name);
      return passes;
    });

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
        expect(await filesOf(root, const SystemShell()), [
          '.gitignore',
          'pubspec.yaml',
          'tool/helper/pubspec.yaml',
          'untracked.txt',
        ]);
      },
    );

    test('are refused outside a repository', () async {
      final outside = Directory.systemTemp.createTempSync(
        'craft-gate-no-repo-',
      );
      addTearDown(() => outside.deleteSync(recursive: true));
      expect(filesOf(outside, const SystemShell()), throwsStateError);
    });
  });

  group('the machine\'s own tools', () {
    const shell = SystemShell();

    test('are handed the variables a run names, beside its own', () async {
      Future<int> probe({Map<String, String>? environment}) => shell.run(
        'sh',
        ['-c', 'test "\$CRAFT_GATE_PROBE" = yes && test -n "\$PATH"'],
        directory: root,
        environment: environment,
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
      final packages = await packagesOf(root, const SystemShell());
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

  group('a run', () {
    final said = <String>[];
    late List<String> order;
    Future<int> run(List<String> arguments, {Set<String> failing = const {}}) {
      said.clear();
      order = [];
      return runGate(
        arguments,
        root: root,
        shell: RecordingShell(),
        say: said.add,
        stages: [
          for (final name in ['one', 'two', 'three'])
            _stage(name, order, passes: !failing.contains(name)),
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

    test('refuses a stage it does not have, and runs none', () async {
      expect(await run(['two', 'four']), usageError);
      expect(order, isEmpty);
      expect(said.first, 'gate: no stage is called four');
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
        'dart format --output=none --set-exit-if-changed .',
      );
      expect(shell.ran.single.directory.path, root.path);
    });

    test(
      'analyze resolves every package by its lock file, then fails on an info',
      () async {
        final (code, shell) = await run('analyze');
        expect(code, 0);
        expect(shell.ran.map((each) => each.command), [
          'flutter pub get --enforce-lockfile',
          'dart pub get --enforce-lockfile',
          'dart analyze --fatal-infos',
        ]);
      },
    );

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
            .where((command) => command.endsWith(' test')),
        ['flutter test', 'dart test'],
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
