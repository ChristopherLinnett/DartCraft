import 'dart:async';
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
    Map<String, String>? environment,
  }) async {
    said = [];
    final shell = RecordingShell(exitCodeOf: exitCodeOf, captureOf: captureOf);
    final code = await runGate(
      ['pana'],
      root: tree.root,
      shell: shell,
      say: said.add,
      // The run's own variables are the machine's, which may name a stand-in
      // of pub.dev for a run of the gate itself.
      environment: environment ?? const {},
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

  group('an allowance that depends on a package being unpublished', () {
    late _Hosted hosted;

    setUp(() async {
      hosted = await _Hosted.start();
      // `top` takes `second`, which pub.dev may or may not hold.
      tree
        ..write(
          'pubspec.yaml',
          'name: top\ndependencies:\n  flutter:\n    sdk: flutter\n'
              '  second: ^0.1.0\n',
        )
        ..write('tool/second/pubspec.yaml', 'name: second\nversion: 0.1.0\n');
    });
    tearDown(() => hosted.stop());

    String allowance({String depends = 'second'}) =>
        '${pointAllowance()}'
        '      unpublished: $depends\n';

    /// pana's answer for each published package: `top` loses the example
    /// point when [loses], and `second` loses nothing.
    RunResult Function(String, List<String>, Directory) scoring({
      required bool loses,
    }) => (executable, arguments, _) {
      final second = arguments.last.endsWith('second');
      return RunResult(
        0,
        report([
          section(
            'documentation',
            'Provide documentation',
            loses && !second ? 0 : 10,
            10,
            loses && !second ? exampleLost : exampleWon,
          ),
        ], name: second ? 'second' : 'top'),
        '',
      );
    };

    Map<String, String> viaHosted() => {hostedUrlSetting: hosted.url};

    test('applies while pub.dev holds no such package', () async {
      tree.write('tool/gate.yaml', allowance());
      final (code, _) = await run(
        captureOf: scoring(loses: true),
        environment: viaHosted(),
      );
      expect(code, 0);
      expect(
        said,
        contains(contains('Package has an example scores 0/10 points')),
      );
      expect(hosted.asked, ['/api/packages/second']);
    });

    test('applies while pub.dev holds the package but not the version the '
        'repository gives it', () async {
      hosted.holds('second', ['0.0.9', '0.2.0']);
      tree.write('tool/gate.yaml', allowance());
      final (code, _) = await run(
        captureOf: scoring(loses: true),
        environment: viaHosted(),
      );
      expect(code, 0);
    });

    test('applies while pub.dev lists the version as retracted, which pub '
        'takes in no new resolution', () async {
      hosted
        ..holds('second', ['0.1.0'])
        ..retracted = '0.1.0';
      tree.write('tool/gate.yaml', allowance());
      final (code, _) = await run(
        captureOf: scoring(loses: true),
        environment: viaHosted(),
      );
      expect(code, 0);
    });

    test('is stale while pub.dev holds no such package and pana loses '
        'nothing, so one nothing needs still fails its stage', () async {
      tree.write('tool/gate.yaml', allowance());
      final (code, _) = await run(
        captureOf: scoring(loses: false),
        environment: viaHosted(),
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
    });

    test('applies no longer once pub.dev holds the package, so the gate file '
        'needs no edit when pana earns the point', () async {
      hosted.holds('second', ['0.1.0']);
      tree.write('tool/gate.yaml', allowance());
      final (code, _) = await run(
        captureOf: scoring(loses: false),
        environment: viaHosted(),
      );
      expect(code, 0);
      expect(
        said,
        contains(
          'gate: pana: top: second 0.1.0 is on ${hosted.url}, so the '
          'allowance for Package has an example applies no longer.',
        ),
      );
      expect(said, isNot(contains(contains('stale'))));
    });

    test(
      'lets a point be lost no longer once pub.dev holds the package',
      () async {
        hosted.holds('second', ['0.1.0']);
        tree.write('tool/gate.yaml', allowance());
        final (code, _) = await run(
          captureOf: scoring(loses: true),
          environment: viaHosted(),
        );
        expect(code, 1);
        expect(
          said,
          contains(
            contains(
              'lost points nothing allows: Provide documentation: '
              'Package has an example, 0/10',
            ),
          ),
        );
      },
    );

    test(
      'asks pub.dev once for a package however many allowances name it',
      () async {
        tree.write(
          'tool/gate.yaml',
          '${allowance()}'
              '    - section: documentation\n'
              '      point: Package has another example\n'
              '      reason: Neither is there.\n'
              '      unpublished: second\n',
        );
        final (code, _) = await run(
          captureOf: scoring(loses: true),
          environment: viaHosted(),
        );
        expect(code, 1, reason: 'the second allowance names no lost point');
        expect(hosted.asked, ['/api/packages/second']);
      },
    );

    test(
      'hands the stand-in on to pana, which asks pub.dev otherwise',
      () async {
        tree.write('tool/gate.yaml', allowance());
        final (code, shell) = await run(
          captureOf: scoring(loses: true),
          environment: viaHosted(),
        );
        expect(code, 0);
        expect(
          shell.captured.map((each) => each.command),
          everyElement(contains('--no-dartdoc --hosted-url ${hosted.url} ')),
        );
        expect(
          said,
          contains(
            'gate: pana: ${hosted.url} stands in for pub.dev on this run, as '
            'CRAFT_GATE_PUB_HOSTED_URL names it.',
          ),
        );
      },
    );

    test('hands nothing on, and says nothing of a stand-in, where the run '
        'names none', () async {
      tree.write('tool/gate.yaml', pointAllowance());
      final (code, shell) = await run(captureOf: scoring(loses: true));
      expect(code, 0);
      expect(
        shell.captured.map((each) => each.command),
        everyElement(isNot(contains('--hosted-url'))),
      );
      expect(said, isNot(contains(contains('stands in'))));
    });

    test('is not asked of an allowance that depends on nothing', () async {
      tree.write('tool/gate.yaml', pointAllowance());
      final (code, _) = await run(
        captureOf: scoring(loses: true),
        environment: viaHosted(),
      );
      expect(code, 0);
      expect(hosted.asked, isEmpty);
    });

    test(
      'fails by name when pub.dev answers no listing, never guessing',
      () async {
        hosted.answers = 503;
        tree.write('tool/gate.yaml', allowance());
        final (code, shell) = await run(
          captureOf: scoring(loses: true),
          environment: viaHosted(),
        );
        expect(code, 1);
        expect(
          said,
          contains(
            'gate: pana: top: whether second 0.1.0 is on ${hosted.url} is not '
            'known, and the allowance for Package has an example depends on '
            'it: ${hosted.url}/api/packages/second answered 503, not a listing '
            'of versions.',
          ),
        );
        // The other package is still scored, and `top` is not.
        expect(shell.captured.length, 1);
      },
    );

    test('fails by name when pub.dev gives no JSON listing', () async {
      hosted.body = 'not json';
      tree.write('tool/gate.yaml', allowance());
      final (code, _) = await run(
        captureOf: scoring(loses: true),
        environment: viaHosted(),
      );
      expect(code, 1);
      expect(said, contains(contains('answered no JSON listing of versions')));
    });

    test('fails by name when pub.dev answers bytes that are no text', () async {
      hosted.bytes = [0xff, 0xfe, 0xc3];
      tree.write('tool/gate.yaml', allowance());
      final (code, _) = await run(
        captureOf: scoring(loses: true),
        environment: viaHosted(),
      );
      expect(code, 1);
      expect(said, contains(contains('answered no JSON listing of versions')));
    });

    test('fails by name when pub.dev lists no versions', () async {
      hosted.body = '{"name": "second"}';
      tree.write('tool/gate.yaml', allowance());
      final (code, _) = await run(
        captureOf: scoring(loses: true),
        environment: viaHosted(),
      );
      expect(code, 1);
      expect(said, contains(contains('answered no listing of versions')));
    });

    for (final address in [
      'not a url',
      'localhost:1',
      'ftp://127.0.0.1/',
      'https://',
      'http://127.0.0.1:99999',
      '/a/path',
    ]) {
      test('fails by name when the setting names $address, which is no '
          'address to ask', () async {
        tree.write('tool/gate.yaml', allowance());
        final (code, _) = await run(
          captureOf: scoring(loses: true),
          environment: {hostedUrlSetting: address},
        );
        expect(code, 1);
        expect(
          said,
          contains(
            endsWith(
              '$address is no http or https address to ask, and '
              'CRAFT_GATE_PUB_HOSTED_URL names it.',
            ),
          ),
        );
      });
    }

    test('names no stand-in to pana where the setting is set to nothing', () {
      expect(hostedStandIn(const {}), isNull);
      expect(hostedStandIn({hostedUrlSetting: ' '}), isNull);
      expect(hostedStandIn(viaHosted()), hosted.url);
    });

    test(
      'fails by name when the package it depends on gives no version',
      () async {
        tree
          ..write('tool/second/pubspec.yaml', 'name: second\n')
          ..write('tool/gate.yaml', allowance());
        final (code, _) = await run(
          captureOf: scoring(loses: true),
          environment: viaHosted(),
        );
        expect(code, 1);
        expect(
          said,
          contains(
            'gate: pana: top: the allowance for Package has an example depends '
            'on second being unpublished, and the manifest of second gives no '
            'version to ask pub.dev for.',
          ),
        );
        expect(hosted.asked, isEmpty);
      },
    );

    test('fails by name when pub.dev cannot be reached', () async {
      final url = hosted.url;
      await hosted.stop();
      tree.write('tool/gate.yaml', allowance());
      final (code, _) = await run(
        captureOf: scoring(loses: true),
        environment: {hostedUrlSetting: url},
      );
      expect(code, 1);
      expect(said, contains(contains('could not be reached')));
    });

    test('fails the gate file that names a package this repository does not '
        'publish', () async {
      tree.write('tool/gate.yaml', allowance(depends: 'ghost'));
      final (code, shell) = await run(environment: viaHosted());
      expect(code, 1);
      expect(
        said,
        contains(
          'gate: pana: tool/gate.yaml pana: top: the allowance for Package '
          'has an example depends on ghost being unpublished, and ghost is '
          'no package this repository publishes: name one of second.',
        ),
      );
      expect(shell.captured, isEmpty);
      expect(hosted.asked, isEmpty);
    });

    test('fails the gate file that words its dependency badly', () async {
      tree.write(
        'tool/gate.yaml',
        '${pointAllowance()}      unpublished: [second]\n',
      );
      final (code, _) = await run(environment: viaHosted());
      expect(code, 1);
      expect(
        said,
        contains(contains('entry 1 does not word its unpublished well.')),
      );
    });
  });
}

/// A stand-in of pub.dev: a server on the loopback address that answers pub's
/// listing of a package's versions for the packages it is told it holds. It
/// ends itself after a minute whatever a test did, since it is the test's own
/// and nothing else may end it.
final class _Hosted {
  _Hosted._(this._server) {
    _guard = Timer(const Duration(minutes: 1), stop);
    _server.listen((request) async {
      asked.add(request.uri.path);
      final package = request.uri.pathSegments.last;
      final response = request.response;
      if (answers != HttpStatus.ok) {
        response.statusCode = answers;
      } else if (bytes case final raw?) {
        response.add(raw);
      } else if (body case final text?) {
        response.write(text);
      } else if (_held[package] case final versions?) {
        response.write(
          jsonEncode({
            'name': package,
            'versions': [
              for (final version in versions)
                {
                  'version': version,
                  if (version == retracted) 'retracted': true,
                },
            ],
          }),
        );
      } else {
        response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    });
  }

  static Future<_Hosted> start() async =>
      _Hosted._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  late final Timer _guard;
  final Map<String, List<String>> _held = {};

  /// The paths it was asked for, in order.
  final asked = <String>[];

  /// The status it answers with, instead of a listing.
  int answers = HttpStatus.ok;

  /// The body it answers with, instead of a listing.
  String? body;

  /// The bytes it answers with, instead of a listing.
  List<int>? bytes;

  /// The version its listings name as retracted.
  String? retracted;

  /// The address pub is told to take packages from.
  String get url => 'http://${_server.address.host}:${_server.port}';

  /// Makes it hold [package] at [versions].
  void holds(String package, List<String> versions) =>
      _held[package] = versions;

  /// Ends it.
  Future<void> stop() async {
    _guard.cancel();
    await _server.close(force: true);
  }
}
