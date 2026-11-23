import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

/// What one request sent: the method, and the parameters as the JSON text an encoder writes.
typedef Sent = ({String method, String json});

/// A stand-in transport that records every request and line it is given, and answers each with
/// [reply] (or [mcpReply]), or fails with [failure] when one is set.
final class RecordingTransport implements EngineTransport {
  /// A transport that answers every request with [reply] and every line with [mcpReply].
  RecordingTransport({this.reply, this.mcpReply, this.failure});

  /// What every request answers with.
  Object? reply;

  /// What every line answers with.
  String? mcpReply;

  /// What every request and line fails with, when set.
  CraftException? failure;

  /// Every request sent, in order.
  final List<Sent> requests = <Sent>[];

  /// Every line sent, in order.
  final List<String> lines = <String>[];

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    requests.add((method: method, json: jsonEncode(params)));
    final CraftException? error = failure;
    if (error != null) {
      throw error;
    }
    return reply;
  }

  @override
  Future<String?> mcp(String line) async {
    lines.add(line);
    final CraftException? error = failure;
    if (error != null) {
      throw error;
    }
    return mcpReply;
  }
}

/// Fails unless [transport] was sent exactly one request, of [expected]'s method and with the
/// JSON data [expected] holds.
void expectSent(
  RecordingTransport transport,
  (String, Map<String, Object?>) expected,
) {
  expect(transport.requests, hasLength(1));
  expect(transport.requests.single.method, expected.$1);
  expect(jsonDecode(transport.requests.single.json), expected.$2);
}
