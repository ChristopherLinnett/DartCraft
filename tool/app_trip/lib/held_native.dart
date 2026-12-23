// The native side a host test of a measuring program puts in the real one's place, which holds one call for as long as
// the test wants: what the program does when that call answers after its deadline is then the test's to see.

import 'dart:async';
import 'dart:developer' show Timeline;

import 'package:dart_craft/dart_craft.dart' show FrameData, PreviewFeed;
import 'package:dart_craft/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The native side of a measuring program on the host: it keeps every call that reaches it, in order, by its kind, and
/// answers each at once but the one it holds.
final class HeldNative {
  /// A native side that holds the call [nth] of [kind], counted from 0. A kind is `start`, `request`, `frame` or
  /// `shutDown` of an engine; `create`, `show`, `play`, `size`, `stop` or `end` of a preview; or a method of the trip
  /// off the screen, as `memory`.
  HeldNative(this.kind, this.nth);

  /// The kind of the call that is held.
  final String kind;

  /// Which call of [kind] is held.
  final int nth;

  /// Every call that reached the native side, by its kind.
  final List<String> asked = <String>[];

  /// Completed to let the held call answer.
  final Completer<void> release = Completer<void>();

  final StandInHost _host = StandInHost();

  /// The texture of the last preview any of these made: no two previews are given the same one.
  static int _texture = 40;

  Future<T> _answer<T>(String kind, T answer) async {
    final int before = asked.where((String one) => one == kind).length;
    asked.add(kind);
    if (kind == this.kind && before == nth) {
      await release.future;
    }
    return answer;
  }

  /// Puts this in the native side's place for the rest of the running test.
  void install(TestDefaultBinaryMessenger messenger) {
    const MethodChannel trip = MethodChannel('app_trip/trip');
    messenger.setMockMethodCallHandler(
      trip,
      (MethodCall call) => _answer<Object?>(
        call.method,
        call.method == 'memory' ? <String, Object?>{'footprintKb': 1} : null,
      ),
    );
    _host
      ..install(messenger.setMockMessageHandler)
      ..onStart((_) => _answer('start', 7))
      ..onRequest((_) => _answer('request', '{"comp":3,"layer":4}'))
      ..onFrame(
        (_) => _answer(
          'frame',
          FrameData(width: 1, height: 1, bytes: Uint8List(4)),
        ),
      )
      ..onPreviewCreate(
        (PreviewCreateCall create) => _answer('create', (
          textureId: ++_texture,
          feed: PreviewFeed.frame,
          width: create.width,
          height: create.height,
        )),
      )
      ..onPreviewShow(
        (PreviewShowCall show) => _answer('show', (
          seconds: show.seconds,
          presentedMicros: Timeline.now,
        )),
      )
      ..onPreviewPlay((_) => _answer('play', (startMicros: Timeline.now)))
      ..onPreviewSize(
        (PreviewSizeCall size) => _answer(
          'size',
          Size(size.width.toDouble(), size.height.toDouble()),
        ),
      )
      ..onPreviewStop((_) => _answer('stop', null))
      ..onPreviewEnd((_) => _answer('end', null))
      ..onShutDown((_) => _answer('shutDown', null));
    addTearDown(() {
      _host.uninstall();
      messenger.setMockMethodCallHandler(trip, null);
    });
  }
}
