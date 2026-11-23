// A native side for the Dart tests of the bridge: what a test says each host method answers, and what each was
// called with.

import 'dart:async';

import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:flutter_test/flutter_test.dart';

const _codec = CraftBridgeApi.pigeonChannelCodec;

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
        return handler == null
            ? null
            : _codec.encodeMessage(await handler(arguments));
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
