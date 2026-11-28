import 'package:craft_gate/craft_gate.dart';
import 'package:test/test.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

void main() {
  late TestTree tree;

  setUp(() => tree = TestTree());
  tearDown(() => tree.root.deleteSync(recursive: true));

  test('the sections there are are those each part of the gate names', () {
    expect(gateSections, [
      generatorsSection,
      panaSection,
      publishSection,
      recordingsSection,
    ]);
    expect(gateSections, ['generators', 'pana', 'publish', 'recordings']);
  });

  test('a file of the sections there are is read, each from its own key', () {
    tree.write(
      gateFile,
      'generators: []\npana:\n  top: []\npublish:\n  top: []\nrecordings: []\n',
    );
    final file = GateFile.read(tree.root);
    expect(file.problem, isNull);
    for (final section in gateSections) {
      expect(file[section], isNotNull, reason: section);
    }
  });

  test('a key that is no section is a problem naming the file and the key, '
      'and the sections there are', () {
    tree.write(gateFile, 'pana:\n  top: []\npanna:\n  top: []\n');
    expect(
      GateFile.read(tree.root).problem,
      'tool/gate.yaml holds no section called panna: its sections are '
      'generators, pana, publish, recordings',
    );
  });

  test('a key that differs from a section only in its letters\' case is no '
      'section', () {
    tree.write(gateFile, 'Pana:\n  top: []\n');
    expect(
      GateFile.read(tree.root).problem,
      'tool/gate.yaml holds no section called Pana: its sections are '
      'generators, pana, publish, recordings',
    );
  });

  test('an empty file, or one of comments alone, configures nothing', () {
    for (final text in ['', '# Nothing is configured here yet.\n']) {
      tree.write(gateFile, text);
      final file = GateFile.read(tree.root);
      expect(file.problem, isNull, reason: text);
      for (final section in gateSections) {
        expect(file[section], isNull, reason: '$section of "$text"');
      }
    }
  });

  for (final stage in ['generated', 'pana', 'publish']) {
    test(
      'the stage $stage fails a misspelt section, naming file and key',
      () async {
        tree.write(gateFile, 'panna:\n  top: []\n');
        final said = <String>[];
        final shell = RecordingShell();
        final code = await runGate(
          [stage],
          root: tree.root,
          shell: shell,
          say: said.add,
        );
        expect(code, 1);
        // The reader's one line, under the stage's name, and nothing else
        // between the stage's own first and last lines.
        expect(said.sublist(1), [
          'gate: $stage: tool/gate.yaml holds no section called panna: its '
              'sections are generators, pana, publish, recordings',
          'gate: $stage: FAILED',
          'gate: failed: $stage',
        ]);
        expect(shell.ran, isEmpty);
        expect(shell.captured, isEmpty);
      },
    );
  }
}
