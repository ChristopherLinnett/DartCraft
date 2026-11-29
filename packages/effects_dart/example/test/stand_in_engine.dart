// The engine the example's own tests call in place of a real one.

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';

import '../../test/support/mcp_json.dart';

/// A stand-in for an engine: it keeps what each call sends, as the text an
/// encoder writes, and answers it as it was made to.
final class StandInEngine implements EngineTransport {
  /// An engine that answers each request with what [answer] answers it with,
  /// and refuses it with what that throws. A document's rounds are answered
  /// with what [tools] answers each tool of the round's line with, as the JSON
  /// the engine writes as its text; with no [tools] a round is not answered.
  StandInEngine(this.answer, {this.tools});

  /// What a request is answered with.
  final FutureOr<Object?> Function(String method, Map<String, Object?> params)
  answer;

  /// What a tool of a round's line is answered with, by its name and arguments.
  final FutureOr<Object?> Function(String tool, Map<String, Object?> arguments)?
  tools;

  /// What each request sent, in order.
  final List<String> sent = <String>[];

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    sent.add('$method ${jsonEncode(params)}');
    return answer(method, params);
  }

  // With [tools] this answers the lines a document's round sends: each call of the batch with the
  // JSON of its tool as text inside the envelope the transport writes, as the line the engine
  // answers. A message is handed over as JSON through the helper every stand-in of the tests
  // shares, which the package's gate holds them all to.
  @override
  Future<String?> mcp(String line) async {
    final FutureOr<Object?> Function(String, Map<String, Object?>)? answerTool =
        tools;
    if (answerTool == null) return null;
    final List<Object?> reply = <Object?>[];
    for (final Object? call in jsonDecode(line) as List<Object?>) {
      final Map<String, Object?> asked = call! as Map<String, Object?>;
      final Map<String, Object?> params =
          asked['params']! as Map<String, Object?>;
      final Object? answered = await answerTool(
        params['name']! as String,
        params['arguments']! as Map<String, Object?>,
      );
      reply.add(<String, Object?>{
        'jsonrpc': '2.0',
        'id': asked['id'],
        'result': <String, Object?>{
          'content': <Object?>[
            <String, Object?>{'type': 'text', 'text': jsonEncode(answered)},
          ],
          'isError': false,
        },
      });
    }
    return jsonEncode(reply);
  }

  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) => answerMcpJson(mcp, message, thenParse: thenParse);

  @override
  Future<EngineJob> startJob(String method, Map<String, Object?> params) =>
      throw UnimplementedError();

  @override
  Future<FrameData> frameBytes(Map<String, Object?> params) =>
      throw UnimplementedError();

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      throw UnimplementedError();

  @override
  Future<Recovery> recovery() => throw UnimplementedError();

  @override
  Future<void> shutDown() => throw UnimplementedError();
}
