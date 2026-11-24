// A native side for the Dart tests of the bridge: what a test says each host method answers, and what each was
// called with.

import 'dart:async';
import 'dart:typed_data';

import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:flutter_test/flutter_test.dart';

const _codec = CraftBridgeApi.pigeonChannelCodec;

/// The host methods whose answer is a reply: a test says it as the bytes, and the fake sends them as the
/// [ReplyMessage] the real host sends below its size, so a test that holds a block says [ReplyMessage] itself.
const _replyMethods = {'request', 'mcp', 'runJob', 'awaitJob'};

/// What every host method's channel name begins with.
const channelPrefix = 'dev.flutter.pigeon.dart_craft.CraftBridgeApi.';

/// A native side made of closures: one for each host method, handed the arguments the call carried, answering what
/// Pigeon's reply carries, at once or later: `[value]` for a result and `[code, message, details]` for a failure.
final class FakeHost {
  /// What each host method answers, by its name. A method with no handler answers nothing, as a channel nobody
  /// listens on does.
  final Map<String, FutureOr<Object?> Function(List<Object?> arguments)>
  handlers = {};

  /// Every call made so far: the method, and the arguments it carried.
  final List<(String, List<Object?>)> calls = [];

  /// The calls made of [method] so far, by their arguments.
  List<List<Object?>> callsOf(String method) => [
    for (final (name, arguments) in calls)
      if (name == method) arguments,
  ];

  /// Answers every host method on [messenger].
  void install(TestDefaultBinaryMessenger messenger) {
    for (final method in [
      'startEngine',
      'runningEngines',
      'request',
      'mcp',
      'recovery',
      'shutDown',
      'reserveJob',
      'runJob',
      'cancelJob',
      'listJobs',
      'awaitJob',
      'forgetJob',
      'frame',
      'createPreview',
      'showPreview',
      'playPreview',
      'stopPreview',
      'shownPreview',
      'sizePreview',
      'endPreview',
    ]) {
      messenger.setMockMessageHandler('$channelPrefix$method', (message) async {
        final arguments =
            (_codec.decodeMessage(message) as List<Object?>?) ?? const [];
        calls.add((method, arguments));
        final handler = handlers[method];
        if (handler == null) {
          return null;
        }
        final answer = await handler(arguments);
        return _codec.encodeMessage(
          _replyMethods.contains(method) ? _asReplies(answer) : answer,
        );
      });
    }
  }
}

/// The reply of a call the native side refuses with [code], [message] and [details].
List<Object?> failure(String code, String message, [Object? details]) => [
  code,
  message,
  details,
];

/// [answer], a host method's reply, with bytes where it carries a reply as a `Uint8List`.
Object? _asReplies(Object? answer) {
  if (answer case [final Uint8List bytes]) {
    return [ReplyMessage(bytes: bytes, address: 0, byteLength: bytes.length)];
  }
  return answer;
}
