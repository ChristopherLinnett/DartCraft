import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Records what the gate runs and answers what a test scripts; git itself is
/// the machine's, since the gate asks it which files a tree holds.
final class _RecordingShell implements Shell {
  _RecordingShell({this.exitCodeOf});

  final int Function(
    String executable,
    List<String> arguments,
    Directory directory,
  )?
  exitCodeOf;
  final List<({String command, Directory directory})> ran = [];

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) async {
    ran.add((
      command: '$executable ${arguments.join(' ')}',
      directory: directory,
    ));
    return exitCodeOf?.call(executable, arguments, directory) ?? 0;
  }

  @override
  Future<String?> read(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) => const SystemShell().read(executable, arguments, directory: directory);
}

Stage _stage(String name, List<String> order, {bool passes = true}) =>
    Stage(name, 'the stage $name', (gate) async {
      order.add(name);
      return passes;
    });

void main() {
  late Directory root;

  void write(String file, String text) {
    File(p.join(root.path, file))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);
  }

  void git(List<String> arguments) {
    final result = Process.runSync(
      'git',
      arguments,
      workingDirectory: root.path,
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('craft-gate-test-').absolute;
    root = Directory(root.resolveSymbolicLinksSync());
    git(['init', '--quiet']);
    write('.gitignore', 'ignored/\n');
    write(
      'pubspec.yaml',
      'name: top\ndependencies:\n  flutter:\n    sdk: flutter\n',
    );
    write('tool/helper/pubspec.yaml', 'name: helper\npublish_to: none\n');
    write('tool/helper/test/helper_test.dart', '');
    write('ignored/pubspec.yaml', 'name: never\n');
    git(['add', '--all']);
    git([
      '-c',
      'user.name=gate',
      '-c',
      'user.email=gate@example.com',
      'commit',
      '--quiet',
      '--message',
      'tree',
    ]);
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
        shell: _RecordingShell(),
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
    Future<(int, _RecordingShell)> run(
      String stage, {
      int Function(String, List<String>, Directory)? exitCodeOf,
    }) async {
      final shell = _RecordingShell(exitCodeOf: exitCodeOf);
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
          exitCodeOf: (executable, arguments, directory) {
            if (arguments.contains('--dry-run')) {
              held = {
                for (final file
                    in directory.listSync(recursive: true).whereType<File>())
                  p.relative(file.path, from: directory.path),
              };
            }
            return 0;
          },
        );
        expect(code, 0);
        // The one published package is asked about, in a folder that is not the repository.
        expect(shell.ran.map((each) => each.command), [
          'flutter pub get --enforce-lockfile',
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
          shell.ran.last.directory.existsSync(),
          isFalse,
          reason: 'the copy is removed',
        );
      },
    );

    test('publish fails when the dry run has a warning', () async {
      final (code, _) = await run(
        'publish',
        exitCodeOf: (executable, arguments, _) =>
            arguments.contains('--dry-run') ? 65 : 0,
      );
      expect(code, 1);
    });
  });
}
