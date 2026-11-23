import 'package:craft_gate/craft_gate.dart';
import 'package:test/test.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

/// A dry run that gives pub's one hint about an overridden dependency, in
/// pub's own lines: a bullet line and indented lines, the blank lines between
/// its paragraphs printed as indentation.
const dryRunWithHint = '''
Publishing top 0.1.0 to https://pub.dev:
├── pubspec.yaml (<1 KB)

Package validation found the following hint:
* Non-dev dependencies are overridden in pubspec_overrides.yaml.
  
  This indicates you are not testing your package against the same versions
  of its dependencies that users will have when they use it.
  
  Please be extra careful when publishing.
The server may enforce additional checks.

Package has 0 warnings and 1 hint.
''';

/// A dry run whose hint names a path that differs from run to run.
const dryRunWithWanderingHint = '''
Package validation found the following hint:
* Non-dev dependencies are overridden in /private/var/folders/9x/pub.yaml.
  
  Please be extra careful when publishing.
The server may enforce additional checks.

Package has 0 warnings and 1 hint.
''';

const dryRunClean = '''
Publishing top 0.1.0 to https://pub.dev:
├── pubspec.yaml (<1 KB)

Package has 0 warnings.
''';

String hintAllowance(String name) =>
    'publish:\n'
    '  top:\n'
    '    - hint: $name\n'
    '      reason: The override is ours until the dependency releases.\n';

void main() {
  late TestTree tree;
  late List<String> said;

  Future<int> run({String dryRunOutput = dryRunClean, int exitCode = 0}) {
    said = [];
    return runGate(
      ['publish'],
      root: tree.root,
      shell: RecordingShell(
        captureOf: (executable, arguments, _) => arguments.contains('--dry-run')
            ? RunResult(exitCode, dryRunOutput, '')
            : const RunResult(0, '', ''),
      ),
      say: said.add,
    );
  }

  setUp(() => tree = TestTree());
  tearDown(() => tree.root.deleteSync(recursive: true));

  test('fails a hint of the dry run no allowance names', () async {
    expect(await run(dryRunOutput: dryRunWithHint), 1);
    expect(
      said,
      contains(contains('the dry run gives a hint the allowances do not name')),
    );
    expect(
      said,
      contains(
        contains(
          'Non-dev dependencies are overridden in pubspec_overrides.yaml.',
        ),
      ),
    );
    expect(
      said,
      contains(contains('This indicates you are not testing')),
      reason: 'the whole of pub\'s hint, not just its first line',
    );
  });

  test('passes a hint the allowances file names, with its reason', () async {
    tree.write(
      'tool/gate.yaml',
      hintAllowance(
        'Non-dev dependencies are overridden in pubspec_overrides.yaml.',
      ),
    );
    expect(await run(dryRunOutput: dryRunWithHint), 0);
    expect(said, contains(contains('allowed by name')));
    expect(
      said,
      contains(contains('The override is ours until the dependency releases.')),
    );
  });

  test('names a hint through a wildcard for the words that wander', () async {
    tree.write(
      'tool/gate.yaml',
      hintAllowance('Non-dev dependencies are overridden in */pub.yaml.'),
    );
    expect(await run(dryRunOutput: dryRunWithWanderingHint), 0);
    expect(said, contains(contains('allowed by name')));
  });

  test('fails a hint allowance the dry run stopped giving', () async {
    tree.write(
      'tool/gate.yaml',
      hintAllowance('A hint the dry run once gave.'),
    );
    expect(await run(), 1);
    expect(
      said,
      contains(
        contains(
          'the allowance for the hint "A hint the dry run once '
          'gave." is stale',
        ),
      ),
    );
  });

  test('fails hints worded in a way the gate does not read, held to the '
      'count pub gives of them', () async {
    expect(
      await run(
        dryRunOutput: '''
Package validation found the following suggestion:
* Non-dev dependencies are overridden in pubspec_overrides.yaml.
The server may enforce additional checks.

Package has 0 warnings and 1 hint.
''',
      ),
      1,
    );
    expect(
      said,
      contains(
        'gate: publish: top: the dry run counts 1 hint and the gate reads 0: '
        'pub words its hints in a way the gate does not read, and a hint '
        'it cannot read never passes.',
      ),
    );
  });

  test('fails a dry run that prints no count of its hints', () async {
    expect(await run(dryRunOutput: 'Publishing top 0.1.0 to pub.dev.\n'), 1);
    expect(
      said,
      contains(
        'gate: publish: top: the dry run prints no count of its hints, so '
        'the gate cannot tell it read them all.',
      ),
    );
  });

  test('keeps pub\'s own output among the gate\'s lines', () async {
    expect(await run(dryRunOutput: dryRunClean), 0);
    expect(
      said,
      contains(contains('Publishing top 0.1.0 to https://pub.dev:')),
    );
  });

  test('still fails on pub\'s own verdict, hint allowances or none', () async {
    tree.write('tool/gate.yaml', hintAllowance('Anything at all.'));
    expect(await run(dryRunOutput: dryRunWithHint, exitCode: 65), 1);
    expect(said, contains(contains('pub.dev would not take top as it stands')));
    expect(said, isNot(contains(contains('is stale'))));
  });
}
