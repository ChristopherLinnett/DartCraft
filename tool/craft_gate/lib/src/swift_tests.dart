/// The tests a Swift file declares and the tests a run made, so the `ios`
/// stage can say which was written and never ran.
///
/// What a file declares is what Apple's Swift language server, which Xcode
/// ships, answers of it (`textDocument/tests`, the request an editor lists a
/// file's tests by, and `textDocument/documentSymbol` for the classes a file
/// names): it reads Swift Testing and XCTest alike, what a condition
/// leaves out of one build included, and needs no module the file imports.
/// What a run made is what `xcresulttool` reads of its result bundle. Both
/// name a test by one identifier, so nothing here reads Swift, or works out
/// what a run calls a suite.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'shell.dart';

/// The tests a file declares in one suite, the suite named as a run names it
/// (`Outer/Inner`), each test by its own identifier in it
/// (`Outer/Inner/aTest()`). A test in no suite stands alone, under its own
/// name.
typedef DeclaredSuite = ({String name, Set<String> tests});

/// What [testsDeclaredIn] answers: what each file declares, in the order they
/// were asked, and why it is not known. Beside the suites stand two readings
/// of the same files that inheritance asks after: the names every class of
/// those files, and the tests of XCTest style among the declared ones — for
/// a run of XCTest lists a test a class inherits under that class, which no
/// file declares a test of, and only XCTest inherits tests at all. Class
/// names stand qualified as a suite's does (`Outer/Inner`).
typedef DeclaredTests = ({
  List<List<DeclaredSuite>>? files,
  Set<String>? classes,
  Set<String>? xctest,
  String? problem,
});

/// The style XCTest's own tests stand under in the language server's answer,
/// as against Swift Testing's.
const _xctestStyle = 'XCTest';

/// The request a language server lists the tests of a file by, under which it
/// also names the version of its answers.
const _testsRequest = 'textDocument/tests';

/// The version of those answers this reading is written for. A server of
/// another version, or with none, is refused by name, where an answer of
/// another shape would be read as a file that declares no test.
const _testsVersion = 2;

/// The request a language server lists a file's symbols by, whose answer the
/// editor an outline is made from reads. Of it the gate takes one thing: the
/// names the file gives to classes, no more.
const _symbolsRequest = 'textDocument/documentSymbol';

/// The kind a class is in that answer, and the kinds whose name stands before
/// a name written inside them, so a class of one is named as a suite of it
/// is. These are the protocol's own SymbolKind numbers, read from its
/// definition: a class is 5, an enum 10, a struct 23. The protocol names no
/// actor — the Swift server answers an actor's symbols as a class's — and no
/// other kind holds a class the way these three can.
const _classKind = 5;
const _enumKind = 10;
const _structKind = 23;
const _namingKinds = {_classKind, _enumKind, _structKind};

/// How long the server has to answer for every file: it reads each by its
/// syntax alone, in less than a second.
const _answerWithin = Duration(minutes: 2);

/// What the Swift of each of [files] declares of tests, asked of one language
/// server started in [directory].
///
/// The server is handed the text of each file, under a name that is no place
/// on the disk, so it looks for no package around it, builds no index and
/// writes nothing.
Future<DeclaredTests> testsDeclaredIn(
  Shell shell,
  List<File> files,
  Directory directory,
) async {
  DeclaredTests unknown(String problem) =>
      (files: null, classes: null, xctest: null, problem: problem);
  try {
    return await shell.converse(
      'xcrun',
      const ['sourcekit-lsp'],
      directory: directory,
      timeout: _answerWithin,
      talk: (printed, say) async {
        final server = _LanguageServer(printed, say);
        try {
          return await _declaredIn(server, files);
        } finally {
          await server.end();
        }
      },
    );
  } on ProcessException catch (error) {
    return unknown('xcrun sourcekit-lsp did not start: ${error.message}');
  } on FileSystemException catch (error) {
    return unknown('${error.path} could not be read: ${error.message}');
  } on FormatException catch (error) {
    return unknown(
      'xcrun sourcekit-lsp said what no language server says: ${error.message}',
    );
  } on ToolTimedOut catch (error) {
    return unknown(
      'xcrun sourcekit-lsp did not answer and end within '
      '${error.duration?.inSeconds} seconds${error.atWork}',
    );
  }
}

Future<DeclaredTests> _declaredIn(
  _LanguageServer server,
  List<File> files,
) async {
  final capabilities = await server.ask('initialize', {
    'processId': null,
    'rootUri': null,
    'capabilities': {
      // The gate reads symbols nested: a class written inside a type is
      // named under that type. The server is told so; a server with no
      // hierarchy answers flat instead, and that answer is refused by name
      // below — never read as if it were the nested one.
      'textDocument': {
        'documentSymbol': {'hierarchicalDocumentSymbolSupport': true},
      },
    },
  });
  if (capabilities case {
    'capabilities': {
      'experimental': {_testsRequest: {'version': _testsVersion}},
    },
  }) {
    server.tell('initialized', const {});
    final declared = <List<DeclaredSuite>>[];
    final classes = <String>{};
    final xctest = <String>{};
    for (final (at, file) in files.indexed) {
      final uri = Uri(
        scheme: 'file',
        host: '',
        pathSegments: ['craft-gate', '$at', p.basename(file.path)],
      ).toString();
      server.tell('textDocument/didOpen', {
        'textDocument': {
          'uri': uri,
          'languageId': 'swift',
          'version': 1,
          'text': file.readAsStringSync(),
        },
      });
      final answer = await server.ask(_testsRequest, {
        'textDocument': {'uri': uri},
      });
      final suites = <DeclaredSuite>[];
      if (!_collect(answer, null, suites, xctest)) {
        throw FormatException(
          'its $_testsRequest of ${p.basename(file.path)} answered no list of '
          'tests',
        );
      }
      declared.add(suites);
      final symbols = await server.ask(_symbolsRequest, {
        'textDocument': {'uri': uri},
      });
      if (_answeredFlat(symbols)) {
        return (
          files: null,
          classes: null,
          xctest: null,
          problem:
              'xcrun sourcekit-lsp answered its $_symbolsRequest of '
              '${p.basename(file.path)} flat, which names a nested class '
              'under its own name and not the name of the type it stands '
              'in: the gate has said it reads the nested answer',
        );
      }
      if (!_addClasses(symbols, '', classes)) {
        throw FormatException(
          'its $_symbolsRequest of ${p.basename(file.path)} answered no list '
          'of symbols',
        );
      }
    }
    await server.ask('shutdown', null);
    server.tell('exit', null);
    return (files: declared, classes: classes, xctest: xctest, problem: null);
  }
  return (
    files: null,
    classes: null,
    xctest: null,
    problem:
        'xcrun sourcekit-lsp does not offer $_testsRequest version '
        '$_testsVersion, which is what the gate reads',
  );
}

/// Whether [symbols] is a flat list of symbols: every one of them names and
/// kinds itself, and none carries the place that only a nested symbol has.
/// This is the answer of a server that has no hierarchy, however it was asked;
/// reading it halfway would name a nested class under its own name and not
/// the name of the type it stands in, so it is refused whole instead.
bool _answeredFlat(Object? symbols) {
  if (symbols is! List<Object?> || symbols.isEmpty) return false;
  return symbols.every(
    (item) =>
        item is Map &&
        item.containsKey('name') &&
        item.containsKey('kind') &&
        !item.containsKey('selectionRange'),
  );
}

/// Adds to [classes] the classes of the server's [items], each named under
/// [within] where it is in a type it declares, and answers whether [items]
/// are a list the server writes. A symbol whose children the server writes as
/// nothing, by a null or by no such word at all, ends its line there.
bool _addClasses(Object? items, String within, Set<String> classes) {
  if (items is! List<Object?>) return false;
  for (final item in items) {
    if (item case {'name': final String name, 'kind': final int kind}) {
      final inside = _namingKinds.contains(kind) ? '$within$name' : within;
      if (kind == _classKind) classes.add(inside);
      if (item['children'] case final Object? children when children != null) {
        if (!_addClasses(children, '$inside/', classes)) return false;
      }
    } else {
      return false;
    }
  }
  return true;
}

/// Adds to [suites] what the server's [items] declare, inside the suite named
/// [within] where they are in one, and answers whether [items] are a list the
/// server writes. A test's identifier ends with its parameter list, and a
/// suite's never does. Of [xctest] it adds the identifier of every test the
/// server gives XCTest's style, the tests that run of every subclass of the
/// class that declares them.
bool _collect(
  Object? items,
  String? within,
  List<DeclaredSuite> suites,
  Set<String> xctest,
) {
  if (items is! List<Object?>) return false;
  final tests = <String>{};
  for (final item in items) {
    if (item case {'id': final String id, 'children': final Object? children}) {
      if (!id.endsWith(')')) {
        if (!_collect(children, id, suites, xctest)) return false;
      } else {
        if (item['style'] == _xctestStyle) xctest.add(id);
        if (within == null) {
          suites.add((name: id, tests: {id}));
        } else {
          tests.add(id);
        }
      }
    } else {
      return false;
    }
  }
  if (within != null && tests.isNotEmpty) {
    suites.add((name: within, tests: tests));
  }
  return true;
}

/// The test cases in what `xcresulttool get test-results tests` read of a
/// result bundle, decoded, each as it stands there: the tests of the run, and
/// one for each failure outside any test, which Xcode lists as a case too.
/// Null where [tests] is no such reading.
List<Map<String, Object?>>? testCases(Object? tests) {
  if (tests case {'testNodes': final List<Object?> nodes}) {
    final cases = <Map<String, Object?>>[];
    void collect(List<Object?> nodes) {
      for (final node in nodes.whereType<Map<String, Object?>>()) {
        if (node['nodeType'] == 'Test Case') cases.add(node);
        if (node['children'] case final List<Object?> children) {
          collect(children);
        }
      }
    }

    collect(nodes);
    return cases;
  }
  return null;
}

/// The tests that ran, by their identifiers, of the [testCases] of [tests]: a
/// test the run skipped, or tells no outcome of, did not run. Null where
/// [tests] is no reading of a run's tests.
Set<String>? testsThatRan(Object? tests) {
  final cases = testCases(tests);
  if (cases == null) return null;
  return {
    for (final each in cases)
      if (each case {
        'nodeIdentifier': final String identifier,
        'result': 'Passed' || 'Failed' || 'Expected Failure',
      })
        identifier,
  };
}

/// The tests the bundle's list of [tests] holds, by their identifiers: every
/// test case with an identifier URL, which is every test the built bundle
/// held — skipped ones and failed ones among them — and no failure outside a
/// test, which Xcode lists as a case with no identifier URL. Null where
/// [tests] is no reading of a run's tests.
Set<String>? testsListed(Object? tests) {
  final cases = testCases(tests);
  if (cases == null) return null;
  return {
    for (final each in cases)
      if (each case {
        'nodeIdentifier': final String identifier,
        'nodeIdentifierURL': _,
      })
        identifier,
  };
}

/// A conversation with a language server over its input and its output, as
/// the Language Server Protocol frames one: each message is JSON, after a
/// header that gives its length.
final class _LanguageServer {
  _LanguageServer(Stream<List<int>> printed, this._say)
    : _printed = StreamIterator(printed);

  final StreamIterator<List<int>> _printed;
  final void Function(List<int> bytes) _say;
  var _held = Uint8List(0);
  var _asked = 0;

  /// Asks [method] of the server, and answers what it answers, whatever else
  /// it says meanwhile.
  Future<Object?> ask(String method, Object? parameters) async {
    final id = ++_asked;
    _send({'id': id, 'method': method, 'params': ?parameters});
    while (true) {
      switch (await _next()) {
        case {'id': final Object? answered, 'error': final Object? error}
            when answered == id:
          throw FormatException('$method answered $error');
        case {'id': final Object? answered, 'result': final Object? result}
            when answered == id:
          return result;
      }
    }
  }

  /// Tells the server [method], which answers nothing.
  void tell(String method, Object? parameters) =>
      _send({'method': method, 'params': ?parameters});

  void _send(Map<String, Object?> message) {
    final bytes = utf8.encode(jsonEncode({'jsonrpc': '2.0', ...message}));
    _say([
      ...ascii.encode('Content-Length: ${bytes.length}\r\n\r\n'),
      ...bytes,
    ]);
  }

  Future<Object?> _next() async {
    final header = StringBuffer();
    while (!header.toString().endsWith('\r\n\r\n')) {
      header.writeCharCode((await _take(1)).single);
    }
    for (final line in const LineSplitter().convert(header.toString())) {
      if (line.toLowerCase().split(':') case ['content-length', final length]) {
        return jsonDecode(utf8.decode(await _take(int.parse(length.trim()))));
      }
    }
    throw FormatException('a message with no length: $header');
  }

  Future<Uint8List> _take(int count) async {
    while (_held.length < count) {
      if (!await _printed.moveNext()) {
        throw const FormatException('it ended before it had answered');
      }
      _held = Uint8List.fromList([..._held, ..._printed.current]);
    }
    final taken = Uint8List.sublistView(_held, 0, count);
    _held = Uint8List.sublistView(_held, count);
    return taken;
  }

  Future<void> end() => _printed.cancel();
}
