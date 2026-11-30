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
  /// and refuses it with what that throws, and each tool of a document's round
  /// with what [tools] answers it with when it is given.
  StandInEngine(this.answer, {this.tools});

  /// What a request is answered with.
  final FutureOr<Object?> Function(String method, Map<String, Object?> params)
  answer;

  /// What a tool of a round's line is answered with, as the JSON the tool
  /// answers: a round reads what a document shows, and a stand-in that answers
  /// none leaves every slice with the failure of its read. What it throws is
  /// the tool's own failure, in those words.
  final FutureOr<Object?> Function(String tool, Map<String, Object?> arguments)?
  tools;

  /// What each request sent, in order.
  final List<String> sent = <String>[];

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    sent.add('$method ${jsonEncode(params)}');
    return answer(method, params);
  }

  // A round's line is answered through [tools], with the envelope the engine
  // writes, and a stand-in with none answers no line. The line is read by the
  // one helper every stand-in transport answers through, which the package's
  // tests hold.
  @override
  Future<String?> mcp(String line) async {
    final FutureOr<Object?> Function(String, Map<String, Object?>)? answering =
        tools;
    if (answering == null) return null;
    sent.add('mcp $line');
    final List<Object?> reply = <Object?>[];
    for (final Object? call in jsonDecode(line) as List<Object?>) {
      final Map<String, Object?> request = call! as Map<String, Object?>;
      final Map<String, Object?> params =
          request['params']! as Map<String, Object?>;
      Map<String, Object?> result(String text, {required bool isError}) =>
          <String, Object?>{
            'jsonrpc': '2.0',
            'id': request['id'],
            'result': <String, Object?>{
              'content': <Object?>[
                <String, Object?>{'type': 'text', 'text': text},
              ],
              'isError': isError,
            },
          };
      try {
        reply.add(
          result(
            jsonEncode(
              await answering(
                params['name']! as String,
                params['arguments']! as Map<String, Object?>,
              ),
            ),
            isError: false,
          ),
        );
      } on StandInRefusal catch (refusal) {
        reply.add(result(refusal.words, isError: true));
      }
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

/// What a tool of the stand-in refuses with, in the words the engine gives.
final class StandInRefusal implements Exception {
  /// A refusal in [words].
  const StandInRefusal(this.words);

  /// What the tool answers as its failure.
  final String words;
}
