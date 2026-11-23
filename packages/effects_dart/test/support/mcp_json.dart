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
/// short reply. It is that engine's own decoder of an `mcp` line, told to stay where it is
/// whatever the line's length, so its words for text that is not JSON are the engine's: one
/// sentence for the line, another for a `FormatException` the second parse throws.
Future<Object?> decodeLineInPlace(
  String line,
  Object? Function(Object? reply)? thenParse,
) => decodeJson(
  utf8.encode(line),
  kind: JsonKind.mcpLine,
  thenParse: thenParse,
  runOffIsolate: _whereItIsCalled,
);

Future<R> _whereItIsCalled<R>(R Function() computation) async => computation();

/// Decodes [line] on another isolate, both parses there, as `dart_craft`'s engine decodes a long
/// reply: [thenParse] and what it answers cross to that isolate and back.
Future<Object?> decodeLineOffIsolate(
  String line,
  Object? Function(Object? reply)? thenParse,
) => Isolate.run(() => decodeLineInPlace(line, thenParse));
