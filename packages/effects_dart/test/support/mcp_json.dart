// How every stand-in transport of the tests answers a message handed over as JSON: written once,
// so that no stand-in has a reading of `EngineTransport.mcpJson` of its own.

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:effects_dart/effects_dart.dart';

/// How a stand-in decodes the [line] it answered a message with: the first parse, of the line, and
/// then [thenParse], when there is one, on the tree the first answered.
typedef LineDecoder = FutureOr<Object?> Function(
  String line,
  Object? Function(Object? reply)? thenParse,
);

/// Answers `EngineTransport.mcpJson` for a stand-in that answers lines as text with [mcp]:
/// [message] is written as the line, [mcp] answers it, and [decode] reads the line it answered,
/// with [thenParse] as the second parse. A message [mcp] answers with no line answers `null`, and
/// nothing is parsed.
Future<Object?> answerMcpJson(
  Future<String?> Function(String line) mcp,
  Object? message, {
  Object? Function(Object? reply)? thenParse,
  LineDecoder decode = decodeLineInPlace,
}) async {
  final String? line = await mcp(jsonEncode(message));
  return line == null ? null : decode(line, thenParse);
}

/// Decodes [line] where it is called, both parses in place, as `dart_craft`'s engine decodes a
/// short reply.
///
/// It stands in for `dart_craft`'s decoder of an `mcp` line, which the commit of `dart_craft` this
/// package is built on does not hold yet, and its words for text that is not JSON are that
/// decoder's: one sentence for the line, another for a `FormatException` the second parse throws.
Object? decodeLineInPlace(
  String line,
  Object? Function(Object? reply)? thenParse,
) {
  final Object? tree = _parsed(
    'the engine answered with text that is not JSON',
    () => jsonDecode(line),
  );
  return thenParse == null
      ? tree
      : _parsed(
          'the engine answered a line whose inner text is not JSON',
          () => thenParse(tree),
        );
}

/// Decodes [line] on another isolate, both parses there, as `dart_craft`'s engine decodes a long
/// reply: [thenParse] and what it answers cross to that isolate and back.
Future<Object?> decodeLineOffIsolate(
  String line,
  Object? Function(Object? reply)? thenParse,
) => Isolate.run(() => decodeLineInPlace(line, thenParse));

/// What [parse] answers, with a `FormatException` it throws made the internal failure that says
/// [what] happened.
T _parsed<T>(String what, T Function() parse) {
  try {
    return parse();
  } on FormatException catch (error) {
    final String words = '$what: ${error.message}';
    throw InternalErrorException(words, message: words);
  }
}
