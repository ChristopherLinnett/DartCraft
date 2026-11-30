import 'dart:convert';

/// [message] as the Language Server Protocol frames one.
List<int> framed(Object? message) {
  final bytes = utf8.encode(jsonEncode(message));
  return [...ascii.encode('Content-Length: ${bytes.length}\r\n\r\n'), ...bytes];
}

/// What a language server answers of a suite named [name] that holds the test
/// `aTest()`: an item for each, as `textDocument/tests` lists them.
Map<String, Object?> listedSuite(String name) =>
    listedSuiteAs(name, 'swift-testing');

/// The same, under XCTest's style: what a file answers of an XCTestCase and
/// the tests it declares, which every subclass of it runs as its own.
Map<String, Object?> listedXCTestSuite(String name) =>
    listedSuiteAs(name, 'XCTest');

Map<String, Object?> listedSuiteAs(String name, String style) => {
  'id': name,
  'label': name,
  'style': style,
  'children': [
    {
      'id': '$name/aTest()',
      'label': 'aTest()',
      'style': style,
      'children': <Object?>[],
    },
  ],
};

/// A stand-in for `sourcekit-lsp`: what it prints in answer to what is [said]
/// to it, one message at a time. It lists the tests [testsOf] gives for a
/// file, by the file's name, in version [version] of its answers, names the
/// classes [classesOf] gives, hands the parameters of the `initialize` it is
/// told to [toldInitialize], if anyone is asking, and ends when it is told
/// to exit.
Stream<List<int>> languageServer(
  Stream<List<int>> said,
  Object? Function(String file) testsOf, {
  int? version = 2,
  Object? Function(String file) classesOf = _noClasses,
  void Function(Map<String, Object?> initialize)? toldInitialize,
}) async* {
  await for (final message in said) {
    final asked = jsonDecode(
      utf8.decode(message).split('\r\n\r\n').last,
    ) as Map<String, Object?>;
    final id = asked['id'];
    switch (asked) {
      case {'method': 'initialize'}:
        if (toldInitialize case final told?) {
          told(asked['params'] as Map<String, Object?>);
        }
        yield framed({
          'id': id,
          'result': {
            'capabilities': {
              'experimental': {
                if (version != null) 'textDocument/tests': {'version': version},
              },
            },
          },
        });
      case {
        'method': 'textDocument/tests',
        'params': {'textDocument': {'uri': final String uri}},
      }:
        // A server says things of its own between its answers.
        yield framed({'method': 'window/logMessage', 'params': null});
        yield framed({
          'id': id,
          'result': testsOf(Uri.parse(uri).pathSegments.last),
        });
      case {
        'method': 'textDocument/documentSymbol',
        'params': {'textDocument': {'uri': final String uri}},
      }:
        yield framed({
          'id': id,
          'result': classesOf(Uri.parse(uri).pathSegments.last),
        });
      case {'method': 'shutdown'}:
        yield framed({'id': id, 'result': null});
      case {'method': 'exit'}:
        return;
    }
  }
}

List<Object?> _noClasses(String _) => const [];

/// The place a symbol of a stand-in answer is written at: no reading here
/// cares where, only that a nested answer says where it is at all.
const _somewhere = {
  'start': {'line': 0, 'character': 0},
  'end': {'line': 0, 'character': 0},
};

/// A symbol named [name] of [kind], holding [children], as the nested answer
/// of `textDocument/documentSymbol` writes one: with the place it stands at,
/// which no symbol of a flat answer carries.
Map<String, Object?> listedSymbol(
  String name,
  int kind, [
  List<Object?>? children,
]) => {
  'name': name,
  'kind': kind,
  'range': _somewhere,
  'selectionRange': _somewhere,
  'children': children,
};

/// A class named [name] as a document symbols answer names one: the way the
/// server writes a class of nothing, which is a leaf whose children are no
/// children at all.
Map<String, Object?> listedClass(String name) => listedSymbol(name, 5);
