import 'dart:convert';

/// [message] as the Language Server Protocol frames one.
List<int> framed(Object? message) {
  final bytes = utf8.encode(jsonEncode(message));
  return [...ascii.encode('Content-Length: ${bytes.length}\r\n\r\n'), ...bytes];
}

/// What a language server answers of a suite named [name] that holds the test
/// `aTest()`: an item for each, as `textDocument/tests` lists them.
Map<String, Object?> listedSuite(String name) => {
  'id': name,
  'label': name,
  'style': 'swift-testing',
  'children': [
    {
      'id': '$name/aTest()',
      'label': 'aTest()',
      'style': 'swift-testing',
      'children': <Object?>[],
    },
  ],
};

/// A stand-in for `sourcekit-lsp`: what it prints in answer to what is [said]
/// to it, one message at a time. It lists the tests [testsOf] gives for a
/// file, by the file's name, in version [version] of its answers, and ends
/// when it is told to exit.
Stream<List<int>> languageServer(
  Stream<List<int>> said,
  Object? Function(String file) testsOf, {
  int? version = 2,
}) async* {
  await for (final message in said) {
    final asked = jsonDecode(
      utf8.decode(message).split('\r\n\r\n').last,
    ) as Map<String, Object?>;
    final id = asked['id'];
    switch (asked) {
      case {'method': 'initialize'}:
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
      case {'method': 'shutdown'}:
        yield framed({'id': id, 'result': null});
      case {'method': 'exit'}:
        return;
    }
  }
}
