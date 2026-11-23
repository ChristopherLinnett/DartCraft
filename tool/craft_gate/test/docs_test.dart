import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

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
      ['docs'],
      root: tree.root,
      shell: shell,
      say: said.add,
    );
    return (code, shell);
  }

  setUp(() => tree = TestTree());
  tearDown(() => tree.root.deleteSync(recursive: true));

  test('passes a published package whose tools call it clean', () async {
    final (code, shell) = await run(
      captureOf: (executable, arguments, _) => arguments.first == 'doc'
          ? const RunResult(0, '', 'Found 0 warnings and 0 errors.')
          : const RunResult(0, '', ''),
    );
    expect(code, 0);
    // The analyzer, then dart doc, each over the one published package;
    // the unpublished helper is no one's documentation to judge.
    final commands = shell.captured.map((each) => each.command);
    // The analyzer reads the package's own library, never a package nested
    // below it, which is no part of what is published.
    expect(commands.first, 'dart analyze --fatal-infos lib');
    expect(commands.last, matches(r'^dart doc --output .+$'));
    expect(
      shell.captured.every((each) => each.directory.path == tree.root.path),
      isTrue,
    );
  });

  test('fails when the analyzer finds a name left undocumented, which is '
      'what its documentation rule answers', () async {
    final (code, _) = await run(
      captureOf: (executable, arguments, _) => arguments.first == 'analyze'
          ? const RunResult(
              1,
              'info - lib/src/top.dart:1:1 - '
                  'Document all public members. - public_member_api_docs',
              '',
            )
          : const RunResult(0, '', 'Found 0 warnings and 0 errors.'),
    );
    expect(code, 1);
    expect(
      said,
      contains(
        'gate: docs: top: the analyzer finds something in lib, and the rule '
        'that every public name is documented is the analyzer\'s rule.',
      ),
    );
    expect(
      said,
      contains(contains('public_member_api_docs')),
      reason: 'the analyzer\'s own line shows who reads it',
    );
  });

  test('fails on a broken doc reference, showing what dart doc said', () async {
    final (code, _) = await run(
      captureOf: (executable, arguments, _) => arguments.first == 'doc'
          ? const RunResult(
              0,
              '',
              'Documenting top...\n'
                  'warning: unresolved doc reference [Nowhere]\n'
                  '    from top: (file:///tree/lib/top.dart:3:1)\n'
                  'Found 1 warning and 0 errors.',
            )
          : const RunResult(0, '', ''),
    );
    expect(code, 1);
    expect(said, contains(contains('dart doc found 1 warning and 0 errors')));
    expect(said, contains(contains('unresolved doc reference [Nowhere]')));
  });

  test('fails on an error dart doc found, in its singular words', () async {
    final (code, _) = await run(
      captureOf: (executable, arguments, _) => arguments.first == 'doc'
          ? const RunResult(
              0,
              '',
              'error: bad thing\nFound 0 warnings and 1 error.',
            )
          : const RunResult(0, '', ''),
    );
    expect(code, 1);
    expect(said, contains(contains('dart doc found 0 warnings and 1 error')));
  });

  test('fails when dart doc answers no summary of its findings', () async {
    final (code, _) = await run(
      captureOf: (executable, arguments, _) => arguments.first == 'doc'
          ? const RunResult(0, '', 'Documenting top... still going')
          : const RunResult(0, '', ''),
    );
    expect(code, 1);
    expect(said, contains(contains('answered no summary')));
  });

  test('fails when dart doc itself fails', () async {
    final (code, _) = await run(
      captureOf: (executable, arguments, _) => arguments.first == 'doc'
          ? const RunResult(255, '', 'Could not find a subcommand named "doc".')
          : const RunResult(0, '', ''),
    );
    expect(code, 1);
    expect(said, contains(contains('dart doc itself failed')));
    expect(said, contains(contains('Could not find a subcommand')));
  });

  test(
    'names the package again for both tools when both find something',
    () async {
      final (code, _) = await run(
        captureOf: (executable, arguments, _) => arguments.first == 'analyze'
            ? const RunResult(1, 'info - missing docs', '')
            : const RunResult(0, '', 'Found 2 warnings and 0 errors.'),
      );
      expect(code, 1);
      expect(said, contains(contains('the analyzer finds something')));
      expect(said, contains(contains('dart doc found 2 warnings')));
    },
  );

  test(
    'writes its site where it is scratch, and takes it away again',
    () async {
      late String out;
      late bool thereWhileJudged;
      final (code, _) = await run(
        captureOf: (executable, arguments, _) {
          if (arguments.first == 'doc') {
            out = arguments[arguments.indexOf('--output') + 1];
            thereWhileJudged = Directory(out).existsSync();
            return const RunResult(0, '', 'Found 0 warnings and 0 errors.');
          }
          return const RunResult(0, '', '');
        },
      );
      expect(code, 0);
      expect(p.isWithin(Directory.systemTemp.path, out), isTrue);
      expect(thereWhileJudged, isTrue);
      expect(
        Directory(out).existsSync(),
        isFalse,
        reason: 'the site is scratch',
      );
    },
  );

  test(
    'fails when a package does not resolve as its lock file names it',
    () async {
      final (code, shell) = await run(
        exitCodeOf: (executable, arguments, _) =>
            arguments.contains('pub') ? 1 : 0,
      );
      expect(code, 1);
      expect(
        shell.captured,
        isEmpty,
        reason: 'nothing is judged on a bad resolve',
      );
    },
  );
}
