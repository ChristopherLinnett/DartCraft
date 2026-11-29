import 'package:craft_gate/craft_gate.dart';
import 'package:test/test.dart';

import 'test_tree.dart';

const fullFile = '''
pana:
  top:
    - section: documentation
      point: Package has an example
      reason: >-
        There is nothing to show yet, and a stub would be
        a lie.
publish:
  top:
    - hint: Non-dev dependencies are overridden in */pubspec_overrides.yaml.
      reason: The override is ours until the dependency releases.
''';

void main() {
  late TestTree tree;

  setUp(() => tree = TestTree());
  tearDown(() => tree.root.deleteSync(recursive: true));

  test(
    'a repository without the file names nothing, and says no problem',
    () async {
      final allowances = await readAllowances(
        tree.root,
        published: {'top': []},
      );
      expect(allowances.problems, isEmpty);
      expect(allowances.pointsOf('top'), isEmpty);
      expect(allowances.hintsOf('top'), isEmpty);
    },
  );

  test('the file names points and hints, each with its reason', () async {
    tree.write('tool/gate.yaml', fullFile);
    final allowances = await readAllowances(tree.root, published: {'top': []});
    expect(allowances.problems, isEmpty);
    final [point] = allowances.pointsOf('top');
    expect(
      (point.section, point.point),
      ('documentation', 'Package has an example'),
    );
    expect(
      point.reason,
      'There is nothing to show yet, and a stub would be a lie.',
    );
    final [hint] = allowances.hintsOf('top');
    expect(
      hint.hint,
      'Non-dev dependencies are overridden in */pubspec_overrides.yaml.',
    );
    expect(hint.reason, 'The override is ours until the dependency releases.');
  });

  group('a point that depends on a package being unpublished', () {
    setUp(
      () => tree.write(
        'tool/gate.yaml',
        '${fullFile.split('publish:').first}'
            '    - section: dependency\n'
            '      point: Dependencies are supported\n'
            '      reason: Nothing resolves.\n'
            '      unpublished: other\n',
      ),
    );

    test('says which, and a point that says none depends on none', () async {
      final allowances = await readAllowances(
        tree.root,
        published: {
          'top': ['flutter', 'other'],
          'other': [],
        },
      );
      expect(allowances.problems, isEmpty);
      expect(allowances.pointsOf('top').map((point) => point.unpublished), [
        null,
        'other',
      ]);
    });

    for (final (name, published, problem) in [
      (
        'this repository does not publish',
        {
          'top': ['other', 'third'],
          'third': <String>[],
        },
        'other is no package this repository publishes: name one of third.',
      ),
      (
        'this repository does not publish, where the scored one takes none',
        {'top': <String>[]},
        'other is no package this repository publishes: top takes none, so '
            'take the word out.',
      ),
      (
        'the scored package does not take',
        {
          'top': ['third'],
          'other': <String>[],
          'third': <String>[],
        },
        'top does not take other: name one of third.',
      ),
    ]) {
      test('fails the file when it is one $name', () async {
        final allowances = await readAllowances(
          tree.root,
          published: published,
        );
        expect(allowances.problems, [
          'tool/gate.yaml pana: top: the allowance for Dependencies are '
              'supported depends on other being unpublished, and $problem',
        ]);
        expect(allowances.pointsOf('top').map((point) => point.point), [
          'Package has an example',
        ], reason: 'an allowance with a dependency nothing can ask is dropped');
      });
    }
  });

  test('a package the file does not name is allowed nothing', () async {
    tree.write('tool/gate.yaml', fullFile);
    final allowances = await readAllowances(tree.root, published: {'top': []});
    expect(allowances.pointsOf('other'), isEmpty);
  });

  test('an allowance missing its reason, its point, or its everything is a problem, not silence', () async {
    for (final body in [
      'pana:\n  top:\n    - section: documentation\n',
      'pana:\n  top:\n    - section: documentation\n      point: x\n',
      'pana:\n  top:\n    - section:\n      point: x\n      reason: y\n',
      'pana:\n  top: not a list\n',
      'pana:\n  top:\n    - just a word\n',
      'pana:\n  top:\n    - section: a\n      point: b\n      reason: c\n      colour: d\n',
      'pana:\n  helper: []\n',
      'publish:\n  ghost: []\n',
      'this is not a mapping at all',
      'pana:\n  top:\n    - section: [unbalanced',
    ]) {
      tree.write('tool/gate.yaml', body);
      final allowances = await readAllowances(
        tree.root,
        published: {'top': []},
      );
      expect(
        allowances.problems,
        isNotEmpty,
        reason: 'the file said $body and the gate must say so',
      );
    }
  });

  test(
    'sections the allowances do not own are left alone, never refused',
    () async {
      tree.write('tool/gate.yaml', '''
generators:
  - name: engine-commands
    folder: lib/src/generated
    command: [dart, run, tool/generate.dart]
$fullFile''');
      final allowances = await readAllowances(
        tree.root,
        published: {'top': []},
      );
      expect(allowances.problems, isEmpty);
      expect(allowances.pointsOf('top'), hasLength(1));
      expect(allowances.hintsOf('top'), hasLength(1));
    },
  );

  test('a package the repository does not publish is named only as a '
      'problem', () async {
    tree.write('tool/gate.yaml', 'publish:\n  helper: []\n');
    final allowances = await readAllowances(tree.root, published: {'top': []});
    expect(allowances.problems, [
      'tool/gate.yaml publish: helper is no package this repository '
          'publishes, so no run would use its allowances or find them stale: '
          'take them out.',
    ]);
  });

  test('the dry run\'s own count of its hints is read from its last line', () {
    expect(dryRunHintCount('Package has 0 warnings.'), 0);
    expect(dryRunHintCount('\nPackage has 0 warnings and 1 hint.\n'), 1);
    expect(dryRunHintCount('Package has 1 warning and 2 hints.'), 2);
    expect(dryRunHintCount('Package has 0 warnings, 1 hint.'), isNull);
    expect(dryRunHintCount('nothing counted'), isNull);
  });

  test('a finding takes the first allowance that names it, and each '
      'allowance names one finding at most', () {
    final judged = judge(
      ['a', 'a', 'b'],
      ['a', 'c'],
      (finding, allowance) => finding == allowance,
    );
    expect(judged.allowed, [('a', 'a')]);
    expect(judged.unallowed, ['a', 'b']);
    expect(judged.stale, ['c']);
    expect(judged.passes, isFalse);
    expect(judge(['a'], ['a'], (finding, allowance) => true).passes, isTrue);
  });

  test('empty lists of allowances read as none, not as a problem', () async {
    tree.write('tool/gate.yaml', 'pana:\n  top: []\npublish:\n  top: []\n');
    final allowances = await readAllowances(tree.root, published: {'top': []});
    expect(allowances.problems, isEmpty);
    expect(allowances.pointsOf('top'), isEmpty);
    expect(allowances.hintsOf('top'), isEmpty);
  });

  test('a hint is named by its first line, or a pattern that matches it', () {
    expect(hintFirstLine('one\n  two'), 'one');
    expect(hintMatches('one', 'one'), isTrue);
    expect(hintMatches('one', 'on'), isFalse);
    expect(hintMatches('one', 'o*'), isTrue);
    expect(hintMatches('one', '*'), isTrue);
    expect(
      hintMatches(
        'overridden in /a/b/pubspec_overrides.yaml.',
        'overridden in */pubspec_overrides.yaml.',
      ),
      isTrue,
    );
    expect(
      hintMatches(
        'overridden in /a/b/other.yaml',
        'overridden in */pubspec_overrides.yaml.',
      ),
      isFalse,
    );
    expect(
      hintMatches('cost is 1*3 now', 'cost is 1*3 now'),
      isTrue,
      reason:
          'a star in the hint itself, named without a wildcard, still matches',
    );
  });

  test('the hints of a dry run are read as pub prints them', () {
    expect(dryRunHints('nothing here at all'), isEmpty);
    final hints = dryRunHints('''
Package validation found the following 2 hints:
* First hint.
  Its own words.

* Second hint.
The server may enforce additional checks.
''');
    expect(
      [for (final hint in hints) hintFirstLine(hint)],
      ['First hint.', 'Second hint.'],
    );
    expect(hints.first, contains('Its own words.'));
  });
}
