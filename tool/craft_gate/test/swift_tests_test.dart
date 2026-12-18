// What a Swift file declares of tests, as Apple's Swift language server lists
// them, and which tests a run made, as `xcresulttool` lists them. The server
// is a Mac's, so the tests that ask it are skipped elsewhere, by name; the
// reading of what it answers and of the run's list is held on every system.

import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'language_server.dart';
import 'recording_shell.dart';
import 'test_tree.dart';

/// Tests in every shape Swift gives one: what a trait says, a condition of the
/// build, a type in a type or in an extension of one, a suite's shown name, a
/// name that is no word, a test in no suite, XCTest's own, and what is none.
const _source = '''
import Testing
import XCTest

@Suite(.disabled("a trait's text is no name")) struct Trait { @Test func a() {} }
@Suite("Shown", .serialized) struct Named { @Test("so is this") func a() {} }
@Suite(.enabled(if: false)) struct Conditional { @Test func a() {} }
struct Outer { @Suite struct Inner { @Test func a() {} } }
extension Outer.Inner { @Test func b() {} }
extension Outer { struct Added { @Test func a() {} } }
@Testing.Suite struct Qualified { @Testing.Test func a() {} }
#if os(iOS)
@Suite struct OnIOS { @Test func a() {} }
#else
@Suite struct Elsewhere { @Test func a() {} }
#endif
@Suite struct `a name of words` { @Test func `and another`() {} }
@Suite struct Arguments { @Test(arguments: [1]) func each(_ one: Int, of: Int) {} }
@MainActor @Suite final class OnMain { @Test func a() {} }
@Suite struct Empty {}
@Test func free() {}
final class OldTests: XCTestCase { func testOne() {} }
final class AsyncTests: OldBase { func testTwo() async throws {} }
class OldBase: XCTestCase {}
final class Word { func testLooksLikeOne() {} }
struct Double {}
''';

/// What [_source] declares, each under the name a run of it reports.
const _declared = {
  'Trait': {'Trait/a()'},
  'Named': {'Named/a()'},
  'Conditional': {'Conditional/a()'},
  'Outer/Inner': {'Outer/Inner/a()', 'Outer/Inner/b()'},
  'Outer/Added': {'Outer/Added/a()'},
  'Qualified': {'Qualified/a()'},
  'OnIOS': {'OnIOS/a()'},
  'Elsewhere': {'Elsewhere/a()'},
  '`a name of words`': {'`a name of words`/`and another`()'},
  'Arguments': {'Arguments/each(_:of:)'},
  'OnMain': {'OnMain/a()'},
  'free()': {'free()'},
  'OldTests': {'OldTests/testOne()'},
  'AsyncTests': {'AsyncTests/testTwo()'},
};

void main() {
  final onMac = Platform.isMacOS
      ? null
      : 'the Swift language server this asks is a Mac\'s';
  late Directory scratch;
  setUp(() => scratch = Directory.systemTemp.createTempSync('swift-tests-'));
  tearDown(() => scratch.deleteSync(recursive: true));

  File swift(String name, String text) =>
      File(p.join(scratch.path, name))..writeAsStringSync(text);

  Map<String, Set<String>> named(List<DeclaredSuite> suites) => {
    for (final (:name, :tests) in suites) name: tests,
  };

  group('what the language server answers,', () {
    /// What is read of one file where the server prints [answers] to what is
    /// said to it.
    Future<DeclaredTests> read(
      Stream<List<int>> Function(Stream<List<int>> said) answers,
    ) => testsDeclaredIn(
      RecordingShell(converseOf: (_, _, said) => answers(said)),
      [swift('T.swift', '')],
      scratch,
    );

    test('is the suites of each file in the order the files are asked, each '
        'with its own tests', () async {
      final shell = RecordingShell(
        converseOf: (_, _, said) => languageServer(
          said,
          (file) => file == 'One.swift'
              ? [
                  listedSuite('One'),
                  {
                    'id': 'Outer',
                    'children': [listedSuite('Outer/Inner')],
                  },
                  {'id': 'free()', 'children': <Object?>[]},
                  {'id': 'Empty', 'children': <Object?>[]},
                ]
              : <Object?>[],
        ),
      );
      final (
        :files,
        :classes,
        :xctest,
        nested: _,
        classesIn: _,
        :problem,
      ) = await testsDeclaredIn(shell, [
        swift('One.swift', ''),
        swift('None.swift', ''),
      ], scratch);
      expect(problem, isNull);
      expect(files!.map(named), [
        {
          'One': {'One/aTest()'},
          'Outer/Inner': {'Outer/Inner/aTest()'},
          'free()': {'free()'},
        },
        <String, Set<String>>{},
      ]);
      expect(shell.asked.single.command, 'xcrun sourcekit-lsp');
    });

    test('is not known where it offers no list of tests, or one of a version '
        'the gate does not read', () async {
      for (final version in [null, 1, 3]) {
        final (
          :files,
          :classes,
          :xctest,
          nested: _,
          classesIn: _,
          :problem,
        ) = await read(
          (said) => languageServer(said, (_) => <Object?>[], version: version),
        );
        expect(files, isNull);
        expect(
          problem,
          'xcrun sourcekit-lsp does not offer textDocument/tests version 2, '
          'which is what the gate reads',
        );
      }
    });

    test('is not known where its list is no list of tests', () async {
      for (final answer in [
        null,
        'tests',
        ['T'],
        [
          {'id': 'T'},
        ],
        [
          {'id': 7, 'children': <Object?>[]},
        ],
        [
          {'id': 'T', 'children': 'none'},
        ],
      ]) {
        final (:files, :classes, :xctest, nested: _, classesIn: _, :problem) =
            await read((said) => languageServer(said, (_) => answer));
        expect(files, isNull, reason: '$answer');
        expect(
          problem,
          'xcrun sourcekit-lsp said what no language server says: its '
          'textDocument/tests of T.swift answered no list of tests',
        );
      }
    });

    test('is not known where it ends early, refuses a request or prints what '
        'is no message', () async {
      const said = 'xcrun sourcekit-lsp said what no language server says: ';
      for (final (Stream<List<int>> Function(Stream<List<int>>) answers, why)
          in [
            (
              (_) => const Stream.empty(),
              '${said}it ended before it had answered',
            ),
            (
              (_) => Stream.value(
                framed({
                  'id': 1,
                  'error': {'code': -32600},
                }),
              ),
              '${said}initialize answered {code: -32600}',
            ),
            (
              (_) => Stream.value(ascii.encode('Content-Type: x\r\n\r\n{}')),
              '${said}a message with no length: Content-Type: x\r\n\r\n',
            ),
          ]) {
        final (:files, :classes, :xctest, nested: _, classesIn: _, :problem) =
            await read(answers);
        expect(files, isNull);
        expect(problem, why);
      }
    });

    test('is read whole however it is cut up on its way', () async {
      final (
        :files,
        :classes,
        :xctest,
        nested: _,
        classesIn: _,
        :problem,
      ) = await read(
        (said) =>
            languageServer(said, (_) => [listedSuite('Größe')]).asyncExpand(
              (message) => Stream.fromIterable([
                for (final byte in message) [byte],
              ]),
            ),
      );
      expect(problem, isNull);
      expect(named(files!.single), {
        'Größe': {'Größe/aTest()'},
      });
    });

    test('names the classes the symbols answer holds, qualified where one '
        'stands in a type, and the XCTest tests beside the suites', () async {
      final (
        :files,
        :classes,
        :xctest,
        nested: _,
        classesIn: _,
        :problem,
      ) = await read(
        (said) => languageServer(
          said,
          (_) => [listedSuite('One'), listedXCTestSuite('Old')],
          classesOf: (_) => [
            listedClass('Plain'),
            listedSymbol('Outer', 23, [listedClass('Inner')]),
          ],
        ),
      );
      expect(problem, isNull);
      expect(named(files!.single), {
        'One': {'One/aTest()'},
        'Old': {'Old/aTest()'},
      });
      expect(classes, {'Plain', 'Outer/Inner'});
      expect(xctest, {'Old/aTest()'});
    });

    test('names a class an enum holds, and one a struct holds, under the '
        'type that holds it, by the protocol\'s own kinds', () async {
      final (
        files: _,
        :classes,
        xctest: _,
        nested: _,
        classesIn: _,
        :problem,
      ) = await read(
        (said) => languageServer(
          said,
          (_) => <Object?>[],
          classesOf: (_) => [
            listedSymbol('Held', 10, [listedClass('OfEnum')]),
            listedSymbol('Boxed', 23, [listedClass('OfStruct')]),
          ],
        ),
      );
      expect(problem, isNull);
      expect(classes, {'Held/OfEnum', 'Boxed/OfStruct'});
    });

    test('names a class an extension holds under the type it extends, a '
        'dotted one a segment for each type, and none with an empty '
        'segment', () async {
      final (
        files: _,
        :classes,
        xctest: _,
        nested: _,
        classesIn: _,
        :problem,
      ) = await read(
        (said) => languageServer(
          said,
          (_) => <Object?>[],
          classesOf: (_) => [
            listedSymbol('Outer', SwiftSymbol.extensionKind, [
              listedClass('Nested'),
            ]),
            listedSymbol('Outer.Inner', SwiftSymbol.extensionKind, [
              listedSymbol('Deeper', SwiftSymbol.structKind, [
                listedClass('Deepest'),
              ]),
            ]),
            listedSymbol('Held', SwiftSymbol.enumKind, [
              listedSymbol('run()', 6, [listedClass('Local')]),
            ]),
          ],
        ),
      );
      expect(problem, isNull);
      expect(classes, {
        'Outer/Nested',
        'Outer/Inner/Deeper/Deepest',
        'Held/Local',
      });
    });

    test('refuses a class inside a type or an extension only for the tests '
        'its own text holds, by where the server places them, never by a '
        'name: a class of the same name at file scope keeps its own', () async {
      Future<DeclaredTests> asked(int line) => read(
        (said) => languageServer(
          said,
          (_) => [
            listedXCTestSuite('Same', line: 2),
            if (line != 2) listedXCTestSuite('Same', line: line),
          ],
          classesOf: (_) => [
            listedClass('Same', (1, 3)),
            listedSymbol(
              'Outer',
              SwiftSymbol.enumKind,
              [listedClass('Same', (5, 7))],
              (4, 8),
            ),
          ],
        ),
      );
      // Only the class at file scope holds a test: nothing is refused.
      final (:files, :classes, :xctest, :nested, :classesIn, :problem) =
          await asked(2);
      expect(problem, isNull);
      expect(nested, [<String>{}]);
      expect(named(files!.single), {
        'Same': {'Same/aTest()'},
      });
      expect(xctest, {'Same/aTest()'});
      // Both hold one: the nested class is refused with its test, the class at
      // file scope keeps its own.
      final both = await asked(6);
      expect(both.nested, [
        {'Outer/Same'},
      ]);
      expect(named(both.files!.single), {
        'Same': {'Same/aTest()'},
      });
    });

    test('says of the initialize, as it is answered, that it reads the '
        'symbols nested', () async {
      Map<String, Object?>? told;
      await read(
        (said) => languageServer(
          said,
          (_) => <Object?>[],
          toldInitialize: (initialize) => told = initialize,
        ),
      );
      expect(told, {
        'processId': null,
        'rootUri': null,
        'capabilities': {
          'textDocument': {
            'documentSymbol': {'hierarchicalDocumentSymbolSupport': true},
          },
        },
      });
    });

    test('is refused whole, by that name, where the server answers its '
        'symbols flat', () async {
      final (
        :files,
        :classes,
        :xctest,
        nested: _,
        classesIn: _,
        :problem,
      ) = await read(
        (said) => languageServer(
          said,
          (_) => <Object?>[],
          classesOf: (_) => [
            {
              'name': 'OfEnum',
              'kind': 5,
              'containerName': 'Held',
              'location': {
                'uri': 'file:///craft-gate/T.swift',
                'range': {
                  'start': {'line': 0, 'character': 0},
                  'end': {'line': 0, 'character': 5},
                },
              },
            },
          ],
        ),
      );
      expect(files, isNull);
      expect(classes, isNull);
      expect(xctest, isNull);
      expect(
        problem,
        'xcrun sourcekit-lsp answered its textDocument/documentSymbol of '
        'T.swift flat, which names a nested symbol under its own name and '
        'not the name of the type it stands in: the gate has said it reads '
        'the nested answer',
      );
    });

    test(
      'is not known where the symbols answer is no list, by that name',
      () async {
        final (
          :files,
          :classes,
          :xctest,
          nested: _,
          classesIn: _,
          :problem,
        ) = await read(
          (said) => languageServer(
            said,
            (_) => [listedSuite('One')],
            classesOf: (_) => 'no list',
          ),
        );
        expect(files, isNull);
        expect(classes, isNull);
        expect(xctest, isNull);
        expect(
          problem,
          'xcrun sourcekit-lsp said what no language server says: its '
          'textDocument/documentSymbol of T.swift answered no list of symbols',
        );
      },
    );

    test('is not known of a file that is not there, which is named', () async {
      final none = File(p.join(scratch.path, 'None.swift'));
      final (
        :files,
        :classes,
        :xctest,
        nested: _,
        classesIn: _,
        :problem,
      ) = await testsDeclaredIn(
        RecordingShell(
          converseOf: (_, _, said) => languageServer(said, (_) => <Object?>[]),
        ),
        [none],
        scratch,
      );
      expect(files, isNull);
      expect(problem, startsWith('${none.path} could not be read: '));
    });

    test('is not known where the server does not start', () async {
      final (
        :files,
        :classes,
        :xctest,
        nested: _,
        classesIn: _,
        :problem,
      ) = await testsDeclaredIn(
        SystemShell(
          starter:
              (
                executable,
                arguments, {
                workingDirectory,
                environment,
                mode = ProcessStartMode.normal,
              }) async =>
                  throw ProcessException(executable, arguments, 'no such tool'),
        ),
        [swift('T.swift', '')],
        scratch,
      );
      expect(files, isNull);
      expect(problem, 'xcrun sourcekit-lsp did not start: no such tool');
    });
  });

  group('Apple\'s language server', skip: onMac, () {
    Future<List<Map<String, Set<String>>>> declared(List<File> files) async {
      final (
        files: read,
        :classes,
        :xctest,
        nested: _,
        classesIn: _,
        :problem,
      ) = await testsDeclaredIn(
        SystemShell(),
        files,
        scratch,
      );
      expect(problem, isNull);
      return [for (final suites in read!) named(suites)];
    }

    test('lists every shape of suite and test a file declares, under the '
        'name a run reports it by, and nothing else', () async {
      expect((await declared([swift('T.swift', _source)])).single, _declared);
    });

    test('names the classes a file gives, and the tests of its classes that '
        'are XCTest ones: the pair inheritance runs on', () async {
      final (
        :files,
        :classes,
        :xctest,
        nested: _,
        classesIn: _,
        :problem,
      ) = await testsDeclaredIn(SystemShell(), [
        swift('T.swift', _source),
      ], scratch);
      expect(problem, isNull);
      expect(files, hasLength(1));
      expect(classes, {'OnMain', 'OldTests', 'AsyncTests', 'OldBase', 'Word'});
      expect(xctest, {'OldTests/testOne()', 'AsyncTests/testTwo()'});
    });

    test('names the classes an enum and a struct hold under the type that '
        'holds them, asked of the server itself', () async {
      final (
        files: _,
        :classes,
        xctest: _,
        nested: _,
        classesIn: _,
        :problem,
      ) = await testsDeclaredIn(SystemShell(), [
        swift(
          'Held.swift',
          'enum Holds { class Nested: XCTestCase { func testOne() {} } }\n'
              'struct Boxes { class Nested: XCTestCase { func testTwo() {} } }\n',
        ),
      ], scratch);
      expect(problem, isNull);
      expect(classes, {'Holds/Nested', 'Boxes/Nested'});
    });

    test(
      'is what a real run reports for a Swift Testing suite in an extension, '
      'and names the XCTest classes in a type or an extension a run names by '
      'their runtime names',
      () async {
        final package = Directory(p.join(scratch.path, 'Probe'))..createSync();
        File(p.join(package.path, 'Package.swift')).writeAsStringSync(
          '// swift-tools-version:5.9\n'
          'import PackageDescription\n'
          'let package = Package(name: "Probe", '
          'targets: [.testTarget(name: "ProbeTests")])\n',
        );
        final tests = Directory(p.join(package.path, 'Tests', 'ProbeTests'))
          ..createSync(recursive: true);
        final built = File(p.join(tests.path, 'Probe.swift'))
          ..writeAsStringSync(
            'import Testing\n'
            'import XCTest\n'
            'enum Outer { enum Inner {} }\n'
            'extension Outer { struct Added { @Test func a() {} } }\n'
            'extension Outer { final class Nested: XCTestCase '
            '{ func testOne() {} } }\n'
            'extension Outer.Inner { final class Dotted: XCTestCase '
            '{ func testTwo() {} } }\n'
            'enum Holds { final class InType: XCTestCase '
            '{ func testThree() {} } }\n'
            'final class Top: XCTestCase { func testFour() {} }\n',
          );
        final (:files, :classes, :xctest, :nested, :classesIn, :problem) =
            await testsDeclaredIn(SystemShell(), [built], scratch);
        expect(problem, isNull);
        expect(classes, {
          'Outer/Nested',
          'Outer/Inner/Dotted',
          'Holds/InType',
          'Top',
        });
        expect(nested!.single, {
          'Outer/Nested',
          'Outer/Inner/Dotted',
          'Holds/InType',
        });

        final shell = SystemShell();
        final run = await shell.capture('xcodebuild', [
          'test',
          '-hideShellScriptEnvironment',
          '-scheme',
          'Probe-Package',
          '-destination',
          'platform=macOS',
          '-derivedDataPath',
          p.join(scratch.path, 'derived'),
          '-resultBundlePath',
          p.join(scratch.path, 'run.xcresult'),
        ], directory: package);
        expect(run.exitCode, 0, reason: run.stdout);
        final read = jsonDecode(
          (await shell.read('xcrun', [
            'xcresulttool',
            'get',
            'test-results',
            'tests',
            '--schema-version',
            '0.1.0',
            '--path',
            p.join(scratch.path, 'run.xcresult'),
            '--compact',
          ], directory: scratch))!,
        );

        // The suite the stage compares: a test the file declares is one the
        // run reports, by the same name, when the suite stands in an extension.
        final ran = testsThatRan(read)!;
        final added = named(files!.single)['Outer/Added']!;
        expect(added, {'Outer/Added/a()'});
        expect(added.any(ran.contains), isTrue);
        // What the run reports of the XCTest classes in a type or an extension
        // is under no name the file declares, which is what the stage refuses
        // such a class for, and the demangler reads each such name as the
        // class's own path, module included, which the stage names it by.
        final declared = {for (final suite in files.single) ...suite.tests};
        final unmatched = ran.difference(declared);
        expect(unmatched, hasLength(3));
        final names = await demangledNames(shell, scratch, {
          for (final id in unmatched) id.substring(0, id.lastIndexOf('/')),
        });
        expect(names.values.toSet(), {
          'ProbeTests.Outer.Nested',
          'ProbeTests.Outer.Inner.Dotted',
          'ProbeTests.Holds.InType',
        });
        expect(
          names.values.map((each) => each.split('.').skip(1).join('/')).toSet(),
          nested.single,
        );
        expect(ran, contains('Top/testFour()'));
      },
    );

    test('tells the files of one run apart, a file of support among '
        'them', () async {
      expect(
        await declared([
          swift('One.swift', 'private struct T { @Test func a() {} }\n'),
          swift('Two.swift', 'private struct T { @Test func b() {} }\n'),
          swift('Three.swift', 'final class Shared<Value> { var v: Value? }\n'),
        ]),
        [
          {
            'T': {'T/a()'},
          },
          {
            'T': {'T/b()'},
          },
          <String, Set<String>>{},
        ],
      );
    });

    test('finds the tests of the examples, and none in what they share, and '
        'leaves nothing beside them', () async {
      final folder = Directory(
        p.join(corePackageDirectory().path, 'example', 'ios', 'RunnerTests'),
      );
      Set<String> held() => {
        for (final file in folder.listSync(recursive: true)) file.path,
      };
      final before = held();
      final [tests, shared] = await declared([
        File(p.join(folder.path, 'PreviewTests.swift')),
        File(p.join(folder.path, 'HostTesting.swift')),
      ]);
      expect(tests.keys, ['PreviewTests']);
      expect(shared, isEmpty);
      expect(held(), before);
    });
  });

  test('a server that did not end in time is named, and its process where it '
      'may still be at work', () async {
    for (final (left, atWork) in [
      (const ToolGone(), ''),
      (const ToolNotEnded(4242), ', and process 4242 may still be at work'),
    ]) {
      final (
        :files,
        :classes,
        :xctest,
        nested: _,
        classesIn: _,
        :problem,
      ) = await testsDeclaredIn(
        RecordingShell(
          converseOf: (executable, _, _) =>
              throw ToolTimedOut(executable, const Duration(minutes: 2), left),
        ),
        const [],
        Directory.current,
      );
      expect(files, isNull);
      expect(
        problem,
        'xcrun sourcekit-lsp did not answer and end within 120 seconds$atWork',
      );
    }
  });

  test('the demangler is asked once for every name, and what it reads as a '
      'Swift name is answered whole, module included', () async {
    final asked = <List<String>>[];
    Future<Map<String, String>> demangled(String? Function(int) answer) =>
        demangledNames(
          RecordingShell(
            readOf: (executable, arguments, _) {
              asked.add([executable, ...arguments]);
              return answer(arguments.length - 2);
            },
          ),
          scratch,
          {'_TtCO1M5Outer6Nested', 'Plain/name'},
        );
    expect(await demangled((_) => 'M.Outer.Nested\nPlain/name\n'), {
      '_TtCO1M5Outer6Nested': 'M.Outer.Nested',
    });
    expect(asked, [
      [
        'xcrun',
        'swift-demangle',
        '--compact',
        '_TtCO1M5Outer6Nested',
        'Plain/name',
      ],
    ]);
    // A tool that fails, or answers no line for a name, names nothing.
    expect(await demangled((_) => null), isEmpty);
    expect(await demangled((_) => 'M.Outer.Nested\n'), isEmpty);
  });

  group('the tests a run made', () {
    Map<String, Object?> node(
      String type,
      String name, {
      String? result,
      List<Object?> children = const [],
    }) => {
      'nodeType': type,
      'name': name,
      if (type == 'Test Case') 'nodeIdentifier': name,
      'result': ?result,
      'children': children,
    };

    test('are the test cases with an outcome, at any depth, and none it '
        'skipped or tells no outcome of', () {
      final tests = {
        'testNodes': [
          node(
            'Test Plan',
            'Runner',
            children: [
              node(
                'Unit test bundle',
                'RunnerTests',
                children: [
                  node('Test Case', 'free()', result: 'Passed'),
                  node(
                    'Test Suite',
                    'Outer',
                    children: [
                      node('Test Case', 'Outer/failed()', result: 'Failed'),
                      node('Test Case', 'Outer/skipped()', result: 'Skipped'),
                      node('Test Case', 'Outer/unknown()', result: 'unknown'),
                      node('Test Case', 'Outer/silent()'),
                      node(
                        'Test Suite',
                        'Inner',
                        children: [
                          node(
                            'Test Case',
                            'Outer/Inner/a()',
                            result: 'Expected Failure',
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      };
      expect(testsThatRan(tests), {
        'free()',
        'Outer/failed()',
        'Outer/Inner/a()',
      });
    });

    test('are not known from what is no list of tests', () {
      expect(testsThatRan(null), isNull);
      expect(testsThatRan(<Object>[]), isNull);
      expect(testsThatRan({'testNodes': 'none'}), isNull);
    });
  });
}
