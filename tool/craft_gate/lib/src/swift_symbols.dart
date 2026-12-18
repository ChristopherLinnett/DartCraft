/// What a Swift file declares, as Apple's Swift language server, which Xcode
/// ships, answers it: the one reading of Swift the gate has, which the `ios`
/// stage lists a file's tests through and a repository's tests read the
/// parent's Swift through, so nothing reads Swift itself.
///
/// The server is handed the text of each file under a name that is no place
/// on the disk, so it looks for no package around it, builds no index and
/// writes nothing. It reads a file by its syntax alone: what a condition
/// leaves out of one build is read too, and no module the file imports is
/// needed.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'shell.dart';

/// A place in a file, as the protocol gives one: a line and a character on it,
/// each counted from zero.
typedef SwiftPlace = ({int line, int character});

/// The text a symbol covers, from its first place to the one after its last.
typedef SwiftRange = ({SwiftPlace start, SwiftPlace end});

/// Whether [place] is inside [range].
bool swiftRangeHolds(SwiftRange range, SwiftPlace place) {
  int order(SwiftPlace a, SwiftPlace b) => a.line != b.line
      ? a.line.compareTo(b.line)
      : a.character.compareTo(b.character);
  return order(range.start, place) <= 0 && order(place, range.end) < 0;
}

/// A symbol a Swift file declares, as the server's nested answer to
/// `textDocument/documentSymbol` gives it.
final class SwiftSymbol {
  /// The symbol [name] of [kind], with [children] declared inside it, and the
  /// [range] of the file it covers where the server gives one.
  const SwiftSymbol(this.name, this.kind, this.children, [this.range]);

  /// The text it covers, with everything declared inside it.
  final SwiftRange? range;

  /// Its name as the server gives it: a function's, and an enum case's that
  /// carries values, with its argument labels after it (`Io(detail:)`), as
  /// Swift writes a compound name; every other one's as the file writes it.
  final String name;

  /// What it is, by the protocol's own SymbolKind number ([classKind] and
  /// the others beside it).
  final int kind;

  /// The symbols declared inside it, in the order the file declares them.
  final List<SwiftSymbol> children;

  /// A class, by the protocol's SymbolKind numbers, read from its definition.
  /// The protocol names no actor: the Swift server answers an actor's symbols
  /// as a class's.
  static const classKind = 5;

  /// An extension, which the protocol has no kind for: the Swift server
  /// answers it as a namespace, named by the type it extends as the file
  /// writes it (`Outer.Inner`).
  static const extensionKind = 3;

  /// An enum.
  static const enumKind = 10;

  /// A case of an enum.
  static const enumCaseKind = 22;

  /// A struct.
  static const structKind = 23;

  /// Whether it is a type that a name written inside it stands under: a
  /// class, an enum or a struct. No other kind holds a type that way.
  bool get isType =>
      kind == classKind || kind == enumKind || kind == structKind;

  /// The name a symbol written inside it stands under, or null where it
  /// stands under none: a type's own name, and an extension's, which is the
  /// type it extends. A run names a class in an extension as it names one in
  /// the extended type, so the extension adds the extended type's segments and
  /// no empty one. A dotted name is a path through types, one segment each.
  String? get nestsUnder => switch (kind) {
    _ when isType => name,
    extensionKind => name.replaceAll('.', '/'),
    _ => null,
  };
}

/// What [symbolsDeclaredIn] answers: the symbols each file declares, in the
/// order the files were asked, and why they are not known.
typedef DeclaredSymbols = ({List<List<SwiftSymbol>>? files, String? problem});

/// What the Swift of each of [files] declares, asked of one language server
/// started in [directory]: each file's symbols, nested as the file nests
/// them.
Future<DeclaredSymbols> symbolsDeclaredIn(
  Shell shell,
  List<File> files,
  Directory directory,
) => askSwiftServer(
  shell,
  directory,
  unknown: (problem) => (files: null, problem: problem),
  talk: (server) async => (
    files: [
      for (final file in files) await server.symbolsOf(server.open(file)),
    ],
    problem: null,
  ),
);

/// A file a [SwiftServer] was handed: the address the server knows it by,
/// and its own name, which a problem names it by.
typedef SwiftDocument = ({String uri, String name});

/// One Swift language server, started and told that it reads symbols nested,
/// as [askSwiftServer] hands it to the talk.
final class SwiftServer {
  SwiftServer._(this._server, this.offers);

  final _LanguageServer _server;

  /// What the server answered its start with: the capabilities it offers.
  final Object? offers;

  /// How many files the server has been handed, which tells each its own
  /// address.
  var _opened = 0;

  /// Hands the server the text of [file], under an address that is no place
  /// on the disk, and answers the document it now knows.
  SwiftDocument open(File file) {
    final name = p.basename(file.path);
    final uri = Uri(
      scheme: 'file',
      host: '',
      pathSegments: ['craft-gate', '${_opened++}', name],
    ).toString();
    _server.tell('textDocument/didOpen', {
      'textDocument': {
        'uri': uri,
        'languageId': 'swift',
        'version': 1,
        'text': file.readAsStringSync(),
      },
    });
    return (uri: uri, name: name);
  }

  /// Asks the server [method] of [document], and answers what it answers.
  Future<Object?> askOf(String method, SwiftDocument document) =>
      _server.ask(method, {
        'textDocument': {'uri': document.uri},
      });

  /// The symbols [document] declares, nested. A server that answers them
  /// flat names a nested symbol under its own name and not the name of the
  /// type it stands in, so that answer is refused whole, by name, and never
  /// read halfway; an answer that is no list of symbols is no answer a
  /// language server gives.
  Future<List<SwiftSymbol>> symbolsOf(SwiftDocument document) async {
    final answer = await askOf(_symbolsRequest, document);
    if (_answeredFlat(answer)) {
      throw _Unread(
        'xcrun sourcekit-lsp answered its $_symbolsRequest of '
        '${document.name} flat, which names a nested symbol under its own '
        'name and not the name of the type it stands in: the gate has said it '
        'reads the nested answer',
      );
    }
    return _symbolsIn(answer) ??
        (throw FormatException(
          'its $_symbolsRequest of ${document.name} answered no list of '
          'symbols',
        ));
  }
}

/// Starts Apple's Swift language server, `xcrun sourcekit-lsp`, in
/// [directory], tells it that it reads symbols nested, and answers what
/// [talk] makes of it, the server told to shut down and exit once [talk] has
/// answered. Where nothing can be known — the server does not start, a file
/// it is to be handed cannot be read, it says what no language server says,
/// answers its symbols flat, or does not answer and end within two minutes —
/// answers [unknown] of the words that say so.
Future<T> askSwiftServer<T>(
  Shell shell,
  Directory directory, {
  required Future<T> Function(SwiftServer server) talk,
  required T Function(String problem) unknown,
}) async {
  try {
    return await shell.converse(
      'xcrun',
      const ['sourcekit-lsp'],
      directory: directory,
      timeout: _answerWithin,
      talk: (printed, say) async {
        final server = _LanguageServer(printed, say);
        try {
          final offers = await server.ask('initialize', {
            'processId': null,
            'rootUri': null,
            'capabilities': {
              // Symbols are read nested: a symbol written inside a type is
              // named under that type. The server is told so; a server with
              // no hierarchy answers flat instead, and that answer is refused
              // by name ([SwiftServer.symbolsOf]) — never read as if it were
              // the nested one.
              'textDocument': {
                'documentSymbol': {'hierarchicalDocumentSymbolSupport': true},
              },
            },
          });
          server.tell('initialized', const {});
          final answer = await talk(SwiftServer._(server, offers));
          await server.ask('shutdown', null);
          server.tell('exit', null);
          return answer;
        } on _Unread catch (unread) {
          return unknown(unread.problem);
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

/// An answer of the server that is read as no answer at all, in the words
/// that say why.
final class _Unread implements Exception {
  const _Unread(this.problem);

  final String problem;
}

/// The request a language server lists a file's symbols by, whose answer the
/// outline of an editor is made from.
const _symbolsRequest = 'textDocument/documentSymbol';

/// How long the server has to answer for every file: it reads each by its
/// syntax alone, in less than a second.
const _answerWithin = Duration(minutes: 2);

/// Whether [symbols] is a flat list of symbols: every one of them names and
/// kinds itself, and none carries the place that only a nested symbol has.
/// This is the answer of a server that has no hierarchy, however it was asked.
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

/// The symbols the server's [items] are, or null where they are no list the
/// server writes. A symbol whose children the server writes as nothing, by a
/// null or by no such word at all, holds none.
List<SwiftSymbol>? _symbolsIn(Object? items) {
  if (items is! List<Object?>) return null;
  final symbols = <SwiftSymbol>[];
  for (final item in items) {
    if (item case {'name': final String name, 'kind': final int kind}) {
      final children = switch (item['children']) {
        null => const <SwiftSymbol>[],
        final Object written => _symbolsIn(written),
      };
      if (children == null) return null;
      symbols.add(SwiftSymbol(name, kind, children, _rangeOf(item['range'])));
    } else {
      return null;
    }
  }
  return symbols;
}

/// The range the server writes as [range], or null where it writes none.
SwiftRange? _rangeOf(Object? range) {
  if (range case {'start': final Object? start, 'end': final Object? end}) {
    final (from, to) = (swiftPlaceOf(start), swiftPlaceOf(end));
    if (from != null && to != null) return (start: from, end: to);
  }
  return null;
}

/// The place the server writes as [place], or null where it writes none.
SwiftPlace? swiftPlaceOf(Object? place) {
  if (place case {'line': final int line, 'character': final int character}) {
    return (line: line, character: character);
  }
  return null;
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
