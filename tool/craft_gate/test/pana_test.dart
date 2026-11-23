import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:test/test.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

Map<String, Object?> section(
  String id,
  String title,
  int granted,
  int max,
  String summary,
) => {
  'id': id,
  'title': title,
  'grantedPoints': granted,
  'maxPoints': max,
  'status': granted == max ? 'passed' : 'partial',
  'summary': summary,
};

String report(List<Map<String, Object?>> sections, {String name = 'top'}) =>
    jsonEncode({
      'packageName': name,
      'report': {'sections': sections},
    });

String exampleLost =
    '### [x] 0/10 points: Package has an example\n\n'
    '<details>\n<summary>\nNo example found.\n</summary>\n\n'
    'No example found.\n</details>\n';

String exampleWon =
    '### [*] 10/10 points: Package has an example\n\n'
    'Found example example/example.dart.\n';

String pointAllowance({String point = 'Package has an example'}) =>
    'pana:\n'
    '  top:\n'
    '    - section: documentation\n'
    '      point: $point\n'
    '      reason: The package has nothing to show yet.\n';

void main() {
  late TestTree tree;
  late List<String> said;

  Future<(int, RecordingShell)> run({
    RunResult Function(String, List<String>, Directory)? captureOf,
    int Function(String, List<String>, Directory)? exitCodeOf,
  }) async {
    said = [];
    final shell = RecordingShell(exitCodeOf: exitCodeOf, captureOf: captureOf);
    final code = await runGate(
      ['pana'],
      root: tree.root,
      shell: shell,
      say: said.add,
    );
    return (code, shell);
  }

  setUp(() => tree = TestTree());
  tearDown(() => tree.root.deleteSync(recursive: true));

  test('scores every published package in the copy, with pana itself never '
      'failing a point', () async {
    late String judged;
    final (code, shell) = await run(
      captureOf: (executable, arguments, _) {
        judged = arguments.last;
        return RunResult(
          0,
          report([
            section('convention', 'Follow conventions', 30, 30, exampleWon),
            section(
              'documentation',
              'Provide documentation',
              10,
              10,
              exampleWon,
            ),
          ]),
          '',
        );
      },
    );
    expect(code, 0);
    // pana runs without dartdoc, so the score leaves out what pub.dev gives
    // for documentation, and the line says so rather than look full.
    expect(
      said,
      contains(
        'gate: pana: top: 40/40 points, scored without dartdoc: pub.dev also '
        'scores how much of the API is documented, which the docs stage '
        'holds instead.',
      ),
    );
    // The one published package, in a copy that outlives no run; the
    // unpublished helper is not pub.dev's to score.
    expect(shell.captured.length, 1);
    expect(
      shell.captured.single.command,
      'dart run pana --json --no-dartdoc $judged',
    );
    expect(shell.captured.single.directory.path, tree.root.path);
    expect(
      Directory(judged).existsSync(),
      isFalse,
      reason: 'the copy is scratch',
    );
  });

  test('fails a lost point nothing allows, with pana\'s own words', () async {
    final (code, _) = await run(
      captureOf: (executable, arguments, _) => RunResult(
        0,
        report([
          section('convention', 'Follow conventions', 30, 30, exampleWon),
          section('documentation', 'Provide documentation', 0, 10, exampleLost),
        ]),
        '',
      ),
    );
    expect(code, 1);
    expect(said, contains(contains('30/40 points')));
    expect(
      said,
      contains(
        contains(
          'lost points nothing allows: Provide documentation: '
          'Package has an example, 0/10',
        ),
      ),
    );
    expect(said, contains(contains('No example found.')));
  });

  test('passes a lost point the allowances file names', () async {
    tree.write('tool/gate.yaml', pointAllowance());
    final (code, _) = await run(
      captureOf: (executable, arguments, _) => RunResult(
        0,
        report([
          section('documentation', 'Provide documentation', 0, 10, exampleLost),
        ]),
        '',
      ),
    );
    expect(code, 0);
    expect(
      said,
      contains(
        'gate: pana: top: Package has an example scores 0/10 points, allowed '
        'by name, with its reason, in tool/gate.yaml: The package has nothing '
        'to show yet.',
      ),
    );
  });

  test(
    'fails a lost point named and one unnamed in the same section',
    () async {
      tree.write('tool/gate.yaml', pointAllowance());
      final (code, _) = await run(
        captureOf: (executable, arguments, _) => RunResult(
          0,
          report([
            section('documentation', 'Provide documentation', 0, 20, '''
$exampleLost### [~] 0/10 points: Package has an unrunnable example

Nothing runs it.
'''),
          ]),
          '',
        ),
      );
      expect(code, 1);
      expect(said, contains(contains('allowed by name, with its reason')));
      expect(
        said,
        contains(contains('Package has an unrunnable example, 0/10')),
      );
    },
  );

  test(
    'fails an allowance pana has made stale: the point is earned now',
    () async {
      tree.write('tool/gate.yaml', pointAllowance());
      final (code, _) = await run(
        captureOf: (executable, arguments, _) => RunResult(
          0,
          report([
            section(
              'documentation',
              'Provide documentation',
              10,
              10,
              exampleWon,
            ),
          ]),
          '',
        ),
      );
      expect(code, 1);
      expect(
        said,
        contains(
          contains(
            'the allowance for Package has an example in documentation is '
            'stale',
          ),
        ),
      );
      expect(said, contains(contains('take the line out')));
    },
  );

  test('fails a section whose lost points its summary does not name, so '
      'words pana changes can never pass a lost point unread', () async {
    final (code, _) = await run(
      captureOf: (executable, arguments, _) => RunResult(
        0,
        report([
          section(
            'documentation',
            'Provide documentation',
            0,
            10,
            '## 0 of 10 points for an example\n\nNo example found.\n',
          ),
        ]),
        '',
      ),
    );
    expect(code, 1);
    expect(
      said,
      contains(
        'gate: pana: top: the section Provide documentation loses 10 points '
        'and its summary names 0 of them lost: pana words its points in a '
        'way the gate does not read, so it cannot tell which points those '
        'are.',
      ),
    );
  });

  test('leaves the sections of the gate file it does not own alone', () async {
    tree.write(
      'tool/gate.yaml',
      'generators:\n'
          '  - name: engine-commands\n'
          '    folder: lib/src/generated\n'
          '    command: [dart, run, tool/generate.dart]\n'
          '${pointAllowance()}',
    );
    final (code, _) = await run(
      captureOf: (executable, arguments, _) => RunResult(
        0,
        report([
          section('documentation', 'Provide documentation', 0, 10, exampleLost),
        ]),
        '',
      ),
    );
    expect(code, 0);
  });

  test('fails an allowance for a package the gate never scores, which no '
      'run could find stale', () async {
    tree.write(
      'tool/gate.yaml',
      'pana:\n'
          '  ghost:\n'
          '    - section: documentation\n'
          '      point: Package has an example\n'
          '      reason: It went away.\n',
    );
    final (code, shell) = await run();
    expect(code, 1);
    expect(
      said,
      contains(
        'gate: pana: tool/gate.yaml pana: ghost is no package this '
        'repository publishes, so no run would use its allowances or find '
        'them stale: take them out.',
      ),
    );
    expect(shell.captured, isEmpty);
  });

  test('fails when pana itself fails', () async {
    final (code, _) = await run(
      captureOf: (executable, arguments, _) =>
          const RunResult(1, '', 'pana: could not reach pub.dev'),
    );
    expect(code, 1);
    expect(said, contains(contains('pana itself failed')));
    expect(said, contains(contains('could not reach pub.dev')));
  });

  test('fails when pana prints no report to read', () async {
    final (code, _) = await run(
      captureOf: (executable, arguments, _) =>
          const RunResult(0, 'pana chattered instead of scoring', ''),
    );
    expect(code, 1);
    expect(said, contains(contains('no report to read')));
  });

  test('fails a report that scores a different package', () async {
    final (code, _) = await run(
      captureOf: (executable, arguments, _) => RunResult(
        0,
        report([
          section('convention', 'Follow conventions', 30, 30, exampleWon),
        ], name: 'something else'),
        '',
      ),
    );
    expect(code, 1);
    expect(said, contains(contains('scores something else, not top')));
  });

  test(
    'refuses an allowances file that names no reason, and runs pana none',
    () async {
      tree.write(
        'tool/gate.yaml',
        'pana:\n  top:\n    - section: documentation\n',
      );
      final (code, shell) = await run();
      expect(code, 1);
      expect(said, contains(contains('tool/gate.yaml')));
      expect(
        said,
        contains(contains('does not word its section, point, reason')),
      );
      expect(shell.captured, isEmpty);
    },
  );

  test('scores each published package at its folder in the copy', () async {
    tree.write('tool/second/pubspec.yaml', 'name: second\n');
    late String firstJudged;
    final (code, shell) = await run(
      captureOf: (executable, arguments, _) => RunResult(
        0,
        report([
          section('convention', 'Follow conventions', 10, 10, exampleWon),
        ], name: arguments.last.endsWith('second') ? 'second' : 'top'),
        '',
      ),
    );
    expect(code, 0);
    expect(shell.captured.length, 2);
    firstJudged = shell.captured.first.command.split('--no-dartdoc ').last;
    expect(firstJudged, isNot(tree.root.path));
    expect(
      shell.captured.map((each) => each.command.split('--no-dartdoc ').last),
      containsAll([firstJudged, '$firstJudged/tool/second']),
    );
  });
}
