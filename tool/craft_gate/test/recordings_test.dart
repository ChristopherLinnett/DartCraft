import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

void main() {
  late TestTree tree;

  setUp(() => tree = TestTree());
  tearDown(() => tree.root.deleteSync(recursive: true));

  RecordingRegistry registry(String text) {
    tree.write(gateFile, text);
    return RecordingRegistry.read(tree.root);
  }

  const where = 'tool/gate.yaml recordings:';

  test('is the section the gate file names, among its sections', () {
    expect(recordingsSection, 'recordings');
    expect(gateSections, contains(recordingsSection));
  });

  group('the registry', () {
    test('holds nothing, and nothing against it, where the repository names '
        'no recordings', () {
      for (final text in ['', 'generators: []\n', 'recordings:\n']) {
        final found = registry(text);
        expect(found.recordings, isEmpty, reason: text);
        expect(found.problems, isEmpty, reason: text);
      }
      tree.write(gateFile, '');
      File(p.join(tree.root.path, gateFile)).deleteSync();
      expect(RecordingRegistry.read(tree.root).isSound, isTrue);
    });

    test('reads each recording\'s name, folder in its normal spelling and the '
        'words of its command', () {
      final found = registry(
        'recordings:\n'
        '  - name: sessions\n'
        '    folder: ./packages//plugin/test/fixtures\n'
        '    command: [dart, run, tool/record.dart]\n'
        '  - name: other\n'
        '    folder: other\n'
        '    command: [other]\n',
      );
      expect(found.problems, isEmpty);
      expect(found.recordings.map((each) => each.name), ['sessions', 'other']);
      expect(found.recordings.first.path, 'packages/plugin/test/fixtures');
      expect(found.recordings.first.command, [
        'dart',
        'run',
        'tool/record.dart',
      ]);
    });

    for (final (what, text, problem) in [
      ('no list', 'recordings: sessions\n', 'holds no list of recordings'),
      (
        'an entry that is no mapping',
        'recordings:\n  - sessions\n',
        'recording 1: it is no recording of a name, a folder and a command',
      ),
      (
        'no name',
        'recordings:\n  - folder: a\n    command: [c]\n',
        'recording 1: it names no name',
      ),
      (
        'a key of another kind',
        'recordings:\n  - name: s\n    folder: a\n    command: [c]\n'
            '    needs: parent\n',
        's: no key of a recording is called `needs`',
      ),
      (
        'no folder',
        'recordings:\n  - name: s\n    command: [c]\n',
        's: it names no folder its files live in',
      ),
      (
        'a folder that is no path from the root',
        'recordings:\n  - name: s\n    folder: /a\n    command: [c]\n',
        "s: its folder `/a` is no path from the repository's root",
      ),
      (
        'a folder that climbs out of the root',
        'recordings:\n  - name: s\n    folder: ../a\n    command: [c]\n',
        "s: its folder `../a` climbs out of the repository's root",
      ),
      (
        'a folder in git\'s own',
        'recordings:\n  - name: s\n    folder: .git/x\n    command: [c]\n',
        "s: its folder `.git/x` lies in `.git`, git's own folder, which no "
            'commit holds',
      ),
      (
        'a folder in a folder named generated',
        'recordings:\n  - name: s\n    folder: lib/Generated\n    command: [c]\n',
        's: its folder `lib/Generated` lies in a folder named `generated`, '
            'which only a generator writes',
      ),
      (
        'no command',
        'recordings:\n  - name: s\n    folder: a\n',
        's: it names no command that makes it',
      ),
      (
        'a command that is one string',
        'recordings:\n  - name: s\n    folder: a\n    command: dart run x\n',
        's: its command is no list of the words to run',
      ),
      (
        'a second recording of a name',
        'recordings:\n  - name: s\n    folder: a\n    command: [c]\n'
            '  - name: s\n    folder: b\n    command: [c]\n',
        's: a second recording of that name',
      ),
    ]) {
      test('is not sound with $what, in one line that says so', () {
        final found = registry(text);
        expect(found.isSound, isFalse);
        expect(found.problems, ['$where $problem']);
      });
    }

    test('refuses a folder that is, or lies through, a symbolic link', () {
      Directory(p.join(tree.root.path, 'real')).createSync();
      Link(p.join(tree.root.path, 'link')).createSync('real');
      final found = registry(
        'recordings:\n  - name: s\n    folder: link/x\n    command: [c]\n',
      );
      expect(found.problems, [
        '$where s: its folder `link/x` lies through `link`, a symbolic link, '
            'beyond which git holds nothing and a run would write wherever it '
            'leads',
      ]);
    });

    test('is not sound when the gate file is, and says what is wrong with '
        'it', () {
      final found = registry('panna: []\n');
      expect(found.problems, [
        'tool/gate.yaml holds no section called panna: its sections are '
            'generators, pana, publish, recordings',
      ]);
    });
  });

  const recording = Recording(
    name: 'sessions',
    path: 'packages/plugin/test/fixtures',
    command: ['dart', 'run', 'tool/record.dart'],
  );

  /// Writes [text] as the index of [recording] in the tree.
  void index(String text) => tree.write(recording.index, text);

  group('a set\'s index', () {
    test('is the file the set\'s command writes in its folder', () {
      expect(recording.index, 'packages/plugin/test/fixtures/index.json');
    });

    test('says the set stands where it names the engine under its key', () {
      index('{"engine": "abc", "sessions": []}\n');
      expect(recording.notMadeFrom(tree.root, 'abc'), isNull);
    });

    for (final (what, text, words) in [
      (
        'names another engine',
        '{"engine": "old"}',
        'names the engine old, not abc',
      ),
      (
        'names the engine as no text',
        '{"engine": 7}',
        'names no engine under `engine`, not abc',
      ),
      (
        'names none',
        '{"sessions": []}',
        'names no engine under `engine`, not abc',
      ),
      ('is no object', '["abc"]', 'names no engine under `engine`, not abc'),
      ('is no JSON', '{"engine": ', 'names no engine under `engine`, not abc'),
      ('is missing', null, 'names no engine under `engine`, not abc'),
    ]) {
      test('says the set does not stand where it $what, naming it', () {
        if (text != null) index(text);
        expect(
          recording.notMadeFrom(tree.root, 'abc'),
          'packages/plugin/test/fixtures/index.json $words',
        );
      });
    }
  });

  group('making a recording again', () {
    /// A shell whose command writes the index of [recording] naming
    /// [engine], as a set's command must, and ends 0.
    RecordingShell indexing(String engine) => RecordingShell(
      exitCodeOf: (_, _, _) {
        index('{"engine": "$engine"}\n');
        return 0;
      },
    );

    test('runs the command in the root, handed the built parent and the '
        'absolute folder to write, the folder last, and ends well where the '
        'index it leaves names the engine', () async {
      final shell = indexing('abc');
      final built = Directory('/parents/abcdef012345');
      expect(
        await recording.record(
          root: tree.root,
          shell: shell,
          parent: built,
          engine: 'abc',
        ),
        isNull,
      );
      expect(shell.ran, hasLength(1));
      expect(
        shell.ran.single.command,
        'dart run tool/record.dart /parents/abcdef012345 '
        '${p.join(tree.root.absolute.path, 'packages/plugin/test/fixtures')}',
      );
      expect(shell.ran.single.directory.path, tree.root.path);
    });

    test(
      'says a command that ends well and leaves an index that names '
      'another engine, its own or the one before, did not make the set',
      () async {
        for (final (shell, named) in [
          (indexing('other'), 'other'),
          (RecordingShell(), 'old'),
        ]) {
          index('{"engine": "old"}\n');
          expect(
            await recording.record(
              root: tree.root,
              shell: shell,
              parent: Directory('/p'),
              engine: 'abc',
            ),
            'dart run tool/record.dart ended well, and '
            'packages/plugin/test/fixtures/index.json names the engine $named, '
            'not abc',
            reason: named,
          );
        }
      },
    );

    test('says how a command that fails ended', () async {
      final shell = RecordingShell(exitCodeOf: (_, _, _) => 7);
      expect(
        await recording.record(
          root: tree.root,
          shell: shell,
          parent: Directory('/p'),
          engine: 'abc',
        ),
        'dart run tool/record.dart failed with exit code 7',
      );
    });

    test('says so, and never crashes, when the command cannot start', () async {
      final shell = RecordingShell(
        exitCodeOf: (executable, arguments, _) =>
            throw ProcessException(executable, arguments, 'No such file', 2),
      );
      expect(
        await recording.record(
          root: tree.root,
          shell: shell,
          parent: Directory('/p'),
          engine: 'abc',
        ),
        'dart run tool/record.dart could not start: No such file',
      );
    });
  });
}
