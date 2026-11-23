// A messenger for the tests of frames that run against a real native side: everything crosses as it does in an
// app, and the test learns where each frame was put, which the engine's own calls never tell.

import 'dart:ui' as ui;

import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:flutter/services.dart';

/// Hands every message to [inner] as it came, and tells [onFrame] each frame the native side answers before the
/// answer goes on to whoever asked.
final class RecordingMessenger implements BinaryMessenger {
  /// A messenger over [inner] that tells [onFrame] of every frame answered.
  RecordingMessenger(this.inner, this.onFrame);

  /// The messenger everything really crosses on.
  final BinaryMessenger inner;

  /// Told of each frame the native side answers.
  final void Function(FrameMessage frame) onFrame;

  @override
  Future<ByteData?> send(String channel, ByteData? message) async {
    final reply = await inner.send(channel, message);
    if (channel == 'dev.flutter.pigeon.dart_craft.CraftBridgeApi.frame') {
      final answered = CraftBridgeApi.pigeonChannelCodec.decodeMessage(reply);
      if (answered case [final FrameMessage frame]) {
        onFrame(frame);
      }
    }
    return reply;
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      inner.setMessageHandler(channel, handler);

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    ui.PlatformMessageResponseCallback? callback,
  ) async {
    // What the messenger's own method has given way to.
    ui.channelBuffers.push(channel, data, callback ?? (_) {});
  }
}
