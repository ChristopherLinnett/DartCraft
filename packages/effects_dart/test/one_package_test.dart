// An app adds `effects_dart` alone, so this file imports nothing of `dart_craft`'s: it compiles only
// while `effects_dart.dart` hands an app every `dart_craft` type a call takes or throws.

import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/engine_life.dart';
import 'support/mcp_json.dart';

/// An app's own stand-in, written as an app writes it: every request fails as a missing layer.
final class MissingLayer implements EngineTransport {
  /// What each request was sent with.
  final List<Map<String, Object?>> sent = <Map<String, Object?>>[];

  final EngineLife _life = EngineLife();

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    sent.add(params);
    throw const NotFoundException('no layer 3', message: 'no layer 3');
  }

  @override
  Future<String?> mcp(String line) async => null;

  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) => answerMcpJson(mcp, message, thenParse: thenParse);

  @override
  Future<EngineJob> startJob(
    String method,
    Map<String, Object?> params, {
    bool systemHeld = false,
  }) => answerStartJob(_life, method, params, systemHeld: systemHeld);

  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      answerFrame(_life, params, layout);

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      answerFrameImage(_life, params);

  @override
  Future<Recovery> recovery() => answerRecovery(_life);

  @override
  Future<void> shutDown() => answerShutDown(_life);
}

void main() {
  test('an app that imports only effects_dart builds a Vec2 and catches a '
      'CraftException', () async {
    final MissingLayer transport = MissingLayer();
    CraftException? caught;
    try {
      await EffectsEngine(transport).set(
        path: 'transform/position',
        layer: const ItemReference.number(3),
        value: const Vec2(1, 2),
      );
    } on CraftException catch (failure) {
      caught = failure;
    }
    expect(caught, isA<NotFoundException>());
    // `set` is a method of the engine's method table and no command: its request names the value
    // as the parent's `set` does.
    expect(transport.sent.single['value'], const Vec2(1, 2));
  });
}
