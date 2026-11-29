// The engine the example's own tests call in place of a real one.

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';

/// A stand-in for an engine: it keeps what each call sends, as the text an
/// encoder writes, and answers it as it was made to.
final class StandInEngine implements EngineTransport {
  /// An engine that answers each request with what [answer] answers it with,
  /// and refuses it with what that throws.
  StandInEngine(this.answer);

  /// What a request is answered with.
  final FutureOr<Object?> Function(String method, Map<String, Object?> params)
  answer;

  /// What each request sent, in order.
  final List<String> sent = <String>[];

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    sent.add('$method ${jsonEncode(params)}');
    return answer(method, params);
  }

  @override
  Future<String?> mcp(String line) async => null;

  // This stand-in answers no line, so it has none to decode. It is compiled in
  // the example's own package, which the helpers the package's stand-ins
  // answer through are no part of, and the example's tests ask it for neither
  // what its start did nor its end.
  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) async => null;

  @override
  Future<EngineJob> startJob(String method, Map<String, Object?> params) =>
      throw UnimplementedError();

  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      throw UnimplementedError();

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      throw UnimplementedError();

  @override
  Future<Recovery> recovery() => throw UnimplementedError();

  @override
  Future<void> shutDown() => throw UnimplementedError();
}
