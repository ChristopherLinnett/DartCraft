import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft/src/testing/stand_in_host.dart' show failure;
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';

PreviewMessage _made({
  int preview = 3,
  int textureId = 41,
  PreviewFeedMessage feed = PreviewFeedMessage.frame,
  int width = 540,
  int height = 960,
}) => PreviewMessage(
  preview: preview,
  textureId: textureId,
  feed: feed,
  size: PreviewSizeMessage(width: width, height: height),
);

PreviewShownMessage _shown(
  int token, {
  double seconds = 1.5,
  int presentedMicros = 1000,
  required int drawn,
}) => PreviewShownMessage(
  token: token,
  seconds: seconds,
  presentedMicros: presentedMicros,
  drawn: drawn,
);

PreviewEventMessage _event({
  int preview = 3,
  PreviewStatusMessage? status,
  PreviewShownMessage? shown,
  PreviewStatsMessage? stats,
  PreviewSizeMessage? size,
}) => PreviewEventMessage(
  preview: preview,
  status: status,
  shown: shown,
  stats: stats,
  size: size,
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late StandInHost host;
  late StreamController<PreviewEventMessage> events;
  late int listens;
  late CraftBridge bridge;
  late CraftEngine engine;

  final source = PreviewSource(Uint8List.fromList('{"comp":1}'.codeUnits));

  setUp(() async {
    host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
    events = StreamController<PreviewEventMessage>.broadcast(sync: true);
    listens = 0;
    bridge = CraftBridge(
      binaryMessenger: binding.defaultBinaryMessenger,
      previewEvents: () {
        listens++;
        return events.stream;
      },
      session: 77,
    );
    host.handlers['startEngine'] = (arguments) => [7];
    engine = await bridge.startEngine('stand-in');
    host.handlers['createPreview'] = (arguments) => [_made()];
    host.calls.clear();
  });

  tearDown(() => events.close());

  Future<PreviewController> created({Size size = const Size(540, 960)}) =>
      PreviewController.create(engine, pixelSize: size);

  Matcher refusedAs<T extends CraftException>(String message) =>
      throwsA(isA<T>().having((error) => error.message, 'message', message));

  group('create', () {
    test('names the session, the engine and the size asked, and answers the '
        'texture, the feed and the size in use', () async {
      host.handlers['createPreview'] = (arguments) => [
        _made(width: 1080, height: 1920),
      ];
      final controller = await created(size: const Size(2160, 3840));
      final [session, handle, size] = host.callsOf('createPreview').single;
      expect(session, 77);
      expect(handle, 7);
      size as PreviewSizeMessage;
      expect((size.width, size.height), (2160, 3840));
      expect(controller.handle.textureId, 41);
      expect(controller.handle.feed, PreviewFeed.frame);
      expect(controller.handle.pixelSize.value, const Size(1080, 1920));
      expect(
        controller.handle.status.value,
        const PreviewStatus(PreviewState.starting),
      );
      expect(controller.handle.shown.value, isNull);
      expect(controller.handle.stats.value, const PreviewStats());
    });

    test('reports the feed the native side chose', () async {
      host.handlers['createPreview'] = (arguments) => [
        _made(feed: PreviewFeedMessage.gpu),
      ];
      expect((await created()).handle.feed, PreviewFeed.gpu);
    });

    test('a reply of a wrong shape is a typed error too', () async {
      // The same rule as every other reply of the bridge: what crossed is checked, and a wrong
      // shape is a typed error, here in the words of the preview that failed to be.
      host.handlers['createPreview'] = (arguments) => ['text'];
      await expectLater(
        created(),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            startsWith(
              'the bridge answered a preview in a way this version cannot read:',
            ),
          ),
        ),
      );
    });

    test(
      'asks whole pixels, at least one a side, and takes any size',
      () async {
        for (final (asked, width, height) in [
          (const Size(540.4, 959.6), 540, 960),
          (Size.zero, 1, 1),
          (const Size(-3, 12), 1, 12),
          (const Size(double.nan, 12), 1, 12),
          (Size.infinite, 1 << 24, 1 << 24),
        ]) {
          host.calls.clear();
          await created(size: asked);
          final size =
              host.callsOf('createPreview').single[2]! as PreviewSizeMessage;
          expect((size.width, size.height), (width, height), reason: '$asked');
        }
      },
    );

    test(
      'listens for the native reports once, before the first preview is made',
      () async {
        host.handlers['createPreview'] = (arguments) {
          expect(listens, 1);
          return [_made()];
        };
        await created();
        await created();
        expect(listens, 1);
      },
    );

    test('a refusal is the typed failure it crossed as', () {
      host.handlers['createPreview'] = (arguments) => failure(
        'unsupported',
        'the engine offers no preview',
        {'detail': 'the engine offers no preview'},
      );
      expect(
        created(),
        refusedAs<UnsupportedException>('the engine offers no preview'),
      );
    });

    test('a size over the limit is the typed refusal the native side names, '
        'and a size at the limit is asked as it is', () async {
      const words =
          'a preview of 30001 x 1 pixels is refused: no side may be over '
          '$maxPreviewSide pixels and no preview over $maxPreviewPixels '
          'pixels in all';
      host.handlers['createPreview'] = (arguments) =>
          failure('invalidParams', words, {'detail': words});
      await expectLater(
        created(size: const Size(30001, 1)),
        refusedAs<InvalidParamsException>(words),
      );
      host.handlers['createPreview'] = (arguments) => [_made()];
      await created(size: Size(maxPreviewSide.toDouble(), 1));
      final size = host.callsOf('createPreview').last[2]! as PreviewSizeMessage;
      expect((size.width, size.height), (maxPreviewSide, 1));
    });

    test('every bridge of an isolate names one session', () async {
      final ours = CraftBridge(
        binaryMessenger: binding.defaultBinaryMessenger,
        previewEvents: () => events.stream,
      );
      final theirs = CraftBridge(
        binaryMessenger: binding.defaultBinaryMessenger,
        previewEvents: () => events.stream,
      );
      for (final made in [ours, theirs]) {
        await PreviewController.create(
          await made.startEngine('stand-in'),
          pixelSize: const Size(8, 8),
        );
      }
      final [first, second] = host.callsOf('createPreview');
      expect(first[0], isA<int>());
      expect(second[0], first[0]);
    });
  });

  group('show', () {
    test('carries the source as it is and the time in seconds, and answers '
        'what was drawn with the same source object', () async {
      final controller = await created();
      host.handlers['showPreview'] = (arguments) => [
        _shown(
          arguments[1]! as int,
          seconds: 2.5,
          presentedMicros: 9000,
          drawn: 1,
        ),
      ];
      final shown = await controller.show(source, seconds: 2.5);
      final [preview, token, bytes, seconds] = host
          .callsOf('showPreview')
          .single;
      expect(preview, 3);
      expect(token, isA<int>());
      expect(bytes, source.params);
      expect(seconds, 2.5);
      expect(shown!.source, same(source));
      expect(shown.seconds, 2.5);
      expect(shown.presentedMicros, 9000);
      expect(controller.handle.shown.value, shown);
    });

    test('a request a newer one replaced completes with null and leaves the '
        'report as it was', () async {
      final controller = await created();
      host.handlers['showPreview'] = (arguments) => [null];
      expect(await controller.show(source, seconds: 1), isNull);
      expect(controller.handle.shown.value, isNull);
    });

    test(
      'a refused request is a typed failure and leaves the status as it was',
      () async {
        final controller = await created();
        host.handlers['showPreview'] = (arguments) => failure(
          'notFound',
          'no composition 9',
          {'detail': 'no composition 9'},
        );
        await expectLater(
          controller.show(source, seconds: 1),
          refusedAs<NotFoundException>('no composition 9'),
        );
        expect(
          controller.handle.status.value,
          const PreviewStatus(PreviewState.starting),
        );
      },
    );

    test('an answer older than the report already taken does not replace it, '
        'and is still what its own call answers', () async {
      final controller = await created();
      final asked = Completer<Object?>();
      host.handlers['showPreview'] = (arguments) => asked.future;
      final pending = controller.show(source, seconds: 1);
      await pumpEventQueue();
      final token = host.callsOf('showPreview').single[1]! as int;
      final newer = PreviewSource(Uint8List(0));
      host.handlers['showPreview'] = (arguments) => [
        _shown(arguments[1]! as int, seconds: 4, drawn: 2),
      ];
      await controller.show(newer, seconds: 4);
      asked.complete([_shown(token, seconds: 1, drawn: 1)]);
      final answered = await pending;
      expect(answered!.source, same(source));
      expect(answered.seconds, 1);
      expect(controller.handle.shown.value!.source, same(newer));
      expect(controller.handle.shown.value!.seconds, 4);
    });
  });

  group('what the native side tells unasked', () {
    test(
      'a frame drawn becomes the report, with the source it was asked with',
      () async {
        final controller = await created();
        final asked = Completer<Object?>();
        host.handlers['showPreview'] = (arguments) => asked.future;
        final pending = controller.show(source, seconds: 1);
        await pumpEventQueue();
        final token = host.callsOf('showPreview').single[1]! as int;
        events.add(_event(shown: _shown(token, seconds: 1, drawn: 1)));
        expect(controller.handle.shown.value!.source, same(source));
        asked.complete([_shown(token, seconds: 1, drawn: 1)]);
        expect(await pending, controller.handle.shown.value);
      },
    );

    test('a report that is not newer than the one held is dropped', () async {
      final controller = await created();
      host.handlers['showPreview'] = (arguments) => [
        _shown(arguments[1]! as int, seconds: 2, drawn: 5),
      ];
      await controller.show(source, seconds: 2);
      final token = host.callsOf('showPreview').single[1]! as int;
      events
        ..add(_event(shown: _shown(token, seconds: 1, drawn: 4)))
        ..add(_event(shown: _shown(token, seconds: 1, drawn: 5)));
      expect(controller.handle.shown.value!.seconds, 2);
      events.add(_event(shown: _shown(token, seconds: 3, drawn: 6)));
      expect(controller.handle.shown.value!.seconds, 3);
    });

    test('a report naming a source no call or report holds any more is '
        'dropped', () async {
      final controller = await created();
      var drawn = 0;
      host.handlers['showPreview'] = (arguments) => [
        _shown(arguments[1]! as int, drawn: ++drawn),
      ];
      await controller.show(source, seconds: 1);
      final newer = PreviewSource(Uint8List(0));
      await controller.show(newer, seconds: 1);
      final first = host.callsOf('showPreview').first[1]! as int;
      events.add(_event(shown: _shown(first, drawn: 9)));
      expect(controller.handle.shown.value!.source, same(newer));
    });

    test('a play the engine ended by refusing a frame leaves the status ready '
        'with the typed failure, which the next frame drawn clears', () async {
      final controller = await created();
      events.add(
        _event(status: PreviewStatusMessage(state: PreviewStateMessage.ready)),
      );
      events.add(
        _event(
          status: PreviewStatusMessage(
            state: PreviewStateMessage.ready,
            failure: PreviewFailureMessage(
              kind: 'notFound',
              message: 'notFound: no such layer',
              detail: 'no such layer',
            ),
          ),
        ),
      );
      final ended = controller.handle.status.value;
      expect(ended.state, PreviewState.ready);
      expect(
        ended.error,
        isA<NotFoundException>().having(
          (error) => error.message,
          'message',
          'notFound: no such layer',
        ),
      );
      events.add(
        _event(status: PreviewStatusMessage(state: PreviewStateMessage.ready)),
      );
      expect(
        controller.handle.status.value,
        const PreviewStatus(PreviewState.ready),
      );
    });

    test(
      'the status carries its state and the typed failure behind it',
      () async {
        final controller = await created();
        events.add(
          _event(
            status: PreviewStatusMessage(state: PreviewStateMessage.ready),
          ),
        );
        expect(
          controller.handle.status.value,
          const PreviewStatus(PreviewState.ready),
        );
        events.add(
          _event(
            status: PreviewStatusMessage(
              state: PreviewStateMessage.lost,
              failure: PreviewFailureMessage(
                kind: 'gpu',
                message: 'GPU: there is no device to preview on',
                detail: 'there is no device to preview on',
              ),
            ),
          ),
        );
        final lost = controller.handle.status.value;
        expect(lost.state, PreviewState.lost);
        expect(
          lost.error,
          isA<GpuException>()
              .having(
                (error) => error.message,
                'message',
                'GPU: there is no device to preview on',
              )
              .having(
                (error) => error.detail,
                'detail',
                'there is no device to preview on',
              ),
        );
        events.add(
          _event(
            status: PreviewStatusMessage(
              state: PreviewStateMessage.unavailable,
              failure: PreviewFailureMessage(
                kind: 'commandFailed',
                message: 'failed',
                detail: 'why',
                command: 'comp.open',
                step: 2,
              ),
            ),
          ),
        );
        expect(controller.handle.status.value.state, PreviewState.unavailable);
        expect(
          controller.handle.status.value.error,
          isA<CommandFailedException>()
              .having((error) => error.command, 'command', 'comp.open')
              .having((error) => error.step, 'step', 2),
        );
        events.add(
          _event(
            status: PreviewStatusMessage(state: PreviewStateMessage.starting),
          ),
        );
        expect(
          controller.handle.status.value,
          const PreviewStatus(PreviewState.starting),
        );
      },
    );

    test('the statistics and the size in use are the newest told', () async {
      final controller = await created();
      events.add(
        _event(
          stats: PreviewStatsMessage(
            drawn: 30,
            replaced: 2,
            late: 1,
            renderMillis: 12.5,
          ),
          size: PreviewSizeMessage(width: 270, height: 480),
        ),
      );
      expect(
        controller.handle.stats.value,
        const PreviewStats(drawn: 30, replaced: 2, late: 1, renderMillis: 12.5),
      );
      expect(controller.handle.pixelSize.value, const Size(270, 480));
    });

    test('an event finds its own preview and no other', () async {
      final first = await created();
      host.handlers['createPreview'] = (arguments) => [_made(preview: 4)];
      final second = await created();
      events
        ..add(
          _event(
            preview: 4,
            status: PreviewStatusMessage(state: PreviewStateMessage.ready),
          ),
        )
        ..add(
          _event(
            preview: 99,
            status: PreviewStatusMessage(state: PreviewStateMessage.lost),
          ),
        );
      expect(first.handle.status.value.state, PreviewState.starting);
      expect(second.handle.status.value.state, PreviewState.ready);
    });

    test('a stream that fails leaves every call answering', () async {
      final controller = await created();
      events.addError(StateError('the channel went'));
      host.handlers['shownPreview'] = (arguments) => [null];
      expect(await controller.currentShown(), isNull);
    });
  });

  group('play', () {
    test('carries how to play, and answers the clock the native pacer '
        'started', () async {
      final controller = await created();
      host.handlers['playPreview'] = (arguments) => [123456];
      final playback = await controller.play(
        source,
        from: 2,
        framesPerSecond: 30,
        rate: 0.5,
        until: 4,
        loop: true,
        reportShown: false,
      );
      final [preview, token, bytes, play] = host.callsOf('playPreview').single;
      expect(preview, 3);
      expect(token, isA<int>());
      expect(bytes, source.params);
      play as PreviewPlayMessage;
      expect(play.from, 2);
      expect(play.framesPerSecond, 30);
      expect(play.rate, 0.5);
      expect(play.until, 4);
      expect(play.loop, isTrue);
      expect(play.reportShown, isFalse);
      expect(playback.source, same(source));
      expect(playback.startMicros, 123456);
      expect(playback.from, 2);
      expect(playback.framesPerSecond, 30);
      expect(playback.rate, 0.5);
      expect(playback.until, 4);
      expect(playback.loop, isTrue);
    });

    test('plays at the composition\'s own speed, once, reporting every frame, '
        'unless told otherwise', () async {
      final controller = await created();
      host.handlers['playPreview'] = (arguments) => [1];
      final playback = await controller.play(
        source,
        from: 0,
        framesPerSecond: 24,
      );
      final play = host.callsOf('playPreview').single[3]! as PreviewPlayMessage;
      expect(play.rate, 1);
      expect(play.until, isNull);
      expect(play.loop, isFalse);
      expect(play.reportShown, isTrue);
      expect((playback.rate, playback.until, playback.loop), (1, null, false));
    });

    test('a frame rate that is not above zero, and a number that is not '
        'finite, are refused before anything is asked', () async {
      final controller = await created();
      for (final rate in [0.0, -30.0, double.nan, double.infinity]) {
        await expectLater(
          controller.play(source, from: 0, framesPerSecond: rate),
          refusedAs<InvalidParamsException>(
            'framesPerSecond is $rate: it must be above 0',
          ),
        );
      }
      await expectLater(
        controller.play(source, from: double.nan, framesPerSecond: 30),
        refusedAs<InvalidParamsException>(
          'from is NaN: it must be a finite number',
        ),
      );
      await expectLater(
        controller.play(
          source,
          from: 0,
          framesPerSecond: 30,
          rate: double.infinity,
        ),
        refusedAs<InvalidParamsException>(
          'rate is Infinity: it must be a finite number',
        ),
      );
      await expectLater(
        controller.play(
          source,
          from: 0,
          framesPerSecond: 30,
          until: double.negativeInfinity,
        ),
        refusedAs<InvalidParamsException>(
          'until is -Infinity: it must be a finite number',
        ),
      );
      expect(host.callsOf('playPreview'), isEmpty);
    });

    test('a play that reaches a frame no native clock holds is refused before '
        'anything is asked, at every number that is finite', () async {
      final controller = await created();
      for (final (args, words) in <(Map<String, double>, String)>[
        (
          {'from': 1e300},
          'from is 1e+300: at 30.0 frames a second that is beyond 1000000000000 frames',
        ),
        (
          {'from': -1e300},
          'from is -1e+300: at 30.0 frames a second that is beyond 1000000000000 frames',
        ),
        (
          {'until': 1e300},
          'until is 1e+300: at 30.0 frames a second that is beyond 1000000000000 frames',
        ),
        (
          {'from': 1e11},
          'from is 100000000000.0: at 30.0 frames a second that is beyond 1000000000000 frames',
        ),
        (
          {'rate': 1e300},
          'rate is 1e+300: it must be no more than 1000000 either way',
        ),
        (
          {'rate': -1e300},
          'rate is -1e+300: it must be no more than 1000000 either way',
        ),
        (
          {'rate': 1000001},
          'rate is 1000001.0: it must be no more than 1000000 either way',
        ),
        (
          {'rate': 1e6},
          'rate is 1000000.0: at 30.0 frames a second that passes more than 1000000 frames a second',
        ),
      ]) {
        await expectLater(
          controller.play(
            source,
            from: args['from'] ?? 0,
            framesPerSecond: 30,
            rate: args['rate'] ?? 1,
            until: args['until'],
          ),
          refusedAs<InvalidParamsException>(words),
          reason: '$args',
        );
      }
      // A rate and frames a second whose product is small, but whose rate alone overflows the product with the time
      // the play has run.
      await expectLater(
        controller.play(source, from: 0, framesPerSecond: 1e-300, rate: 1e300),
        refusedAs<InvalidParamsException>(
          'rate is 1e+300: it must be no more than 1000000 either way',
        ),
      );
      await expectLater(
        controller.play(source, from: 0, framesPerSecond: 1e300),
        refusedAs<InvalidParamsException>(
          'rate is 1.0: at 1e+300 frames a second that passes more than 1000000 frames a second',
        ),
      );
      expect(host.callsOf('playPreview'), isEmpty);
    });

    test('a play at the furthest numbers the native clocks are held to is '
        'asked as it is', () async {
      final controller = await created();
      host.handlers['playPreview'] = (_) => [9000];
      for (final (from, rate, until) in const [
        (1e12, 1e6, null),
        (1e12, -1e6, -1e12),
        (-1e12, 1e6, 1e12),
      ]) {
        final playback = await controller.play(
          source,
          from: from,
          framesPerSecond: 1,
          rate: rate,
          until: until,
        );
        expect(
          (playback.from, playback.rate, playback.until),
          (from, rate, until),
        );
      }
      expect(host.callsOf('playPreview'), hasLength(3));
    });

    test(
      'the frames of a play are reported with the source it was given',
      () async {
        final controller = await created();
        host.handlers['playPreview'] = (arguments) => [1];
        await controller.play(source, from: 0, framesPerSecond: 30);
        final token = host.callsOf('playPreview').single[1]! as int;
        events.add(_event(shown: _shown(token, seconds: 0.5, drawn: 16)));
        expect(controller.handle.shown.value!.source, same(source));
        expect(controller.handle.shown.value!.seconds, 0.5);
      },
    );

    test('a play that cannot start is a typed failure, and the play before '
        'it keeps its reports', () async {
      final controller = await created();
      host.handlers['playPreview'] = (arguments) => [1];
      await controller.play(source, from: 0, framesPerSecond: 30);
      final playing = host.callsOf('playPreview').single[1]! as int;
      host.handlers['playPreview'] = (arguments) => failure(
        'notFound',
        'no composition 9',
        {'detail': 'no composition 9'},
      );
      await expectLater(
        controller.play(
          PreviewSource(Uint8List(0)),
          from: 0,
          framesPerSecond: 30,
        ),
        refusedAs<NotFoundException>('no composition 9'),
      );
      events.add(_event(shown: _shown(playing, seconds: 0.5, drawn: 3)));
      expect(controller.handle.shown.value!.source, same(source));
    });
  });

  group('stop and the newest report', () {
    test(
      'stop answers the last frame drawn, which becomes the report',
      () async {
        final controller = await created();
        host.handlers['playPreview'] = (arguments) => [1];
        await controller.play(source, from: 0, framesPerSecond: 30);
        final token = host.callsOf('playPreview').single[1]! as int;
        host.handlers['stopPreview'] = (arguments) => [
          _shown(token, seconds: 3, presentedMicros: 77, drawn: 90),
        ];
        final last = await controller.stop();
        final [preview, stopped] = host.callsOf('stopPreview').single;
        expect(preview, 3);
        // Higher than the play's own: the native side reads which was asked first from the two.
        expect(stopped, greaterThan(token));
        expect(last!.source, same(source));
        expect(last.seconds, 3);
        expect(controller.handle.shown.value, last);
      },
    );

    test('a stop answered after a play asked after it leaves that play\'s '
        'reports their source', () async {
      final controller = await created();
      final stopping = Completer<Object?>();
      host.handlers['stopPreview'] = (arguments) => stopping.future;
      host.handlers['playPreview'] = (arguments) => [1];
      final stopped = controller.stop();
      await pumpEventQueue();
      await controller.play(source, from: 0, framesPerSecond: 30);
      final playing = host.callsOf('playPreview').single[1]! as int;
      stopping.complete([null]);
      await stopped;
      events.add(_event(shown: _shown(playing, seconds: 0.5, drawn: 1)));
      expect(controller.handle.shown.value?.source, same(source));
    });

    test('stop with nothing drawn answers null', () async {
      final controller = await created();
      host.handlers['stopPreview'] = (arguments) => [null];
      expect(await controller.stop(), isNull);
    });

    test('the newest report is asked of the native side', () async {
      final controller = await created();
      host.handlers['showPreview'] = (arguments) => [
        _shown(arguments[1]! as int, drawn: 1),
      ];
      await controller.show(source, seconds: 1.5);
      final token = host.callsOf('showPreview').single[1]! as int;
      host.handlers['shownPreview'] = (arguments) => [
        _shown(token, seconds: 1.5, presentedMicros: 2000, drawn: 2),
      ];
      final newest = await controller.currentShown();
      expect(host.callsOf('shownPreview').single, [3]);
      expect(newest!.source, same(source));
      expect(newest.presentedMicros, 2000);
      expect(controller.handle.shown.value, newest);
    });
  });

  group('the order of what is asked', () {
    test('every request of a preview has a higher token than the one '
        'before', () async {
      final controller = await created();
      host.handlers['showPreview'] = (arguments) => [null];
      host.handlers['playPreview'] = (arguments) => [1];
      host.handlers['stopPreview'] = (arguments) => [null];
      await controller.show(source, seconds: 1);
      await controller.play(source, from: 0, framesPerSecond: 30);
      await controller.stop();
      await controller.show(source, seconds: 2);
      final tokens = [
        for (final (method, arguments) in host.calls)
          if (method != 'createPreview') arguments[1]! as int,
      ];
      expect(tokens, hasLength(4));
      expect(tokens, orderedEquals([...tokens]..sort()));
      expect(tokens.toSet(), hasLength(4));
    });

    test(
      'sizes are asked one at a time, in the order they were asked',
      () async {
        final controller = await created();
        final first = Completer<Object?>();
        host.handlers['sizePreview'] = (arguments) => first.future;
        final one = controller.setPixelSize(const Size(100, 100));
        final two = controller.setPixelSize(const Size(200, 200));
        await pumpEventQueue();
        // The second waits for the first to be answered, so the native side cannot take them the other way round.
        expect(host.callsOf('sizePreview'), hasLength(1));
        host.handlers['sizePreview'] = (arguments) => [
          arguments[1]! as PreviewSizeMessage,
        ];
        first.complete([PreviewSizeMessage(width: 100, height: 100)]);
        await Future.wait([one, two]);
        expect(
          [
            for (final [_, size] in host.callsOf('sizePreview'))
              (size! as PreviewSizeMessage).width,
          ],
          [100, 200],
        );
        expect(controller.handle.pixelSize.value, const Size(200, 200));
      },
    );

    test('a size that fails does not hold the next one up', () async {
      final controller = await created();
      host.handlers['sizePreview'] = (arguments) =>
          (arguments[1]! as PreviewSizeMessage).width == 100
          ? failure('internal', 'no', {'detail': 'no'})
          : [PreviewSizeMessage(width: 200, height: 200)];
      final failed = controller.setPixelSize(const Size(100, 100));
      final next = controller.setPixelSize(const Size(200, 200));
      await expectLater(failed, refusedAs<InternalErrorException>('no'));
      await next;
      expect(controller.handle.pixelSize.value, const Size(200, 200));
    });
  });

  group('setPixelSize', () {
    test(
      'asks the size and reports the size the native side has in use',
      () async {
        final controller = await created();
        host.handlers['sizePreview'] = (arguments) => [
          PreviewSizeMessage(width: 1080, height: 1920),
        ];
        await controller.setPixelSize(const Size(2160.2, 3839.7));
        final [preview, size] = host.callsOf('sizePreview').single;
        expect(preview, 3);
        size as PreviewSizeMessage;
        expect((size.width, size.height), (2160, 3840));
        expect(controller.handle.pixelSize.value, const Size(1080, 1920));
      },
    );
  });

  group('setPixelSize over the limit', () {
    test('is the typed refusal, and the size in use stays', () async {
      final controller = await created();
      const words =
          'a preview of 30000 x 17896 pixels is refused: no side may be '
          'over $maxPreviewSide pixels and no preview over '
          '$maxPreviewPixels pixels in all';
      host.handlers['sizePreview'] = (arguments) =>
          failure('invalidParams', words, {'detail': words});
      await expectLater(
        controller.setPixelSize(const Size(30000, 17896)),
        refusedAs<InvalidParamsException>(words),
      );
      expect(controller.handle.pixelSize.value, const Size(540, 960));
      // The next size asked is not held up by the refusal.
      host.handlers['sizePreview'] = (arguments) => [
        PreviewSizeMessage(width: 270, height: 480),
      ];
      await controller.setPixelSize(const Size(270, 480));
      expect(controller.handle.pixelSize.value, const Size(270, 480));
    });
  });

  group('dispose', () {
    test('ends the preview natively, says so in the status, and every later '
        'call is a typed failure that asks nothing', () async {
      final controller = await created();
      host.handlers['endPreview'] = (arguments) => [null];
      await controller.dispose();
      expect(host.callsOf('endPreview').single, [3]);
      expect(
        controller.handle.status.value,
        const PreviewStatus(PreviewState.disposed),
      );
      host.calls.clear();
      const words = 'disposed: the preview has been disposed';
      await expectLater(
        controller.show(source, seconds: 1),
        refusedAs<InternalErrorException>(words),
      );
      await expectLater(
        controller.play(source, from: 0, framesPerSecond: 30),
        refusedAs<InternalErrorException>(words),
      );
      await expectLater(
        controller.stop(),
        refusedAs<InternalErrorException>(words),
      );
      await expectLater(
        controller.currentShown(),
        refusedAs<InternalErrorException>(words),
      );
      await expectLater(
        controller.setPixelSize(const Size(1, 1)),
        refusedAs<InternalErrorException>(words),
      );
      expect(host.calls, isEmpty);
    });

    test('disposing again asks nothing more', () async {
      final controller = await created();
      host.handlers['endPreview'] = (arguments) => [null];
      await controller.dispose();
      await controller.dispose();
      expect(host.callsOf('endPreview'), hasLength(1));
    });

    test('a request the dispose overtook answers null, whatever the native '
        'side made of it', () async {
      final controller = await created();
      final asked = Completer<Object?>();
      host.handlers['showPreview'] = (arguments) => asked.future;
      final pending = controller.show(source, seconds: 1);
      await pumpEventQueue();
      host.handlers['endPreview'] = (arguments) => [null];
      await controller.dispose();
      asked.complete(
        failure('unknown-preview', 'no preview is held under id 3'),
      );
      expect(await pending, isNull);
    });

    test('a stop, a newest report and a size the dispose overtook answer as '
        'if they had not been asked', () async {
      final controller = await created();
      final answers = [for (var at = 0; at < 3; at++) Completer<Object?>()];
      host.handlers['stopPreview'] = (arguments) => answers[0].future;
      host.handlers['shownPreview'] = (arguments) => answers[1].future;
      host.handlers['sizePreview'] = (arguments) => answers[2].future;
      final stopped = controller.stop();
      final newest = controller.currentShown();
      final sized = controller.setPixelSize(const Size(100, 100));
      await pumpEventQueue();
      host.handlers['endPreview'] = (arguments) => [null];
      await controller.dispose();
      for (final answer in answers) {
        answer.complete(
          failure('unknown-preview', 'no preview is held under id 3'),
        );
      }
      expect(await stopped, isNull);
      expect(await newest, isNull);
      await sized;
      expect(controller.handle.pixelSize.value, const Size(540, 960));
    });

    test('a frame and a size answered after it are nobody\'s', () async {
      final controller = await created();
      final frame = Completer<Object?>();
      final size = Completer<Object?>();
      host.handlers['showPreview'] = (arguments) => frame.future;
      host.handlers['sizePreview'] = (arguments) => size.future;
      final shown = controller.show(source, seconds: 1);
      final sized = controller.setPixelSize(const Size(100, 100));
      await pumpEventQueue();
      final token = host.callsOf('showPreview').single[1]! as int;
      host.handlers['endPreview'] = (arguments) => [null];
      await controller.dispose();
      frame.complete([_shown(token, drawn: 1)]);
      size.complete([PreviewSizeMessage(width: 100, height: 100)]);
      expect(await shown, isNull);
      await sized;
      expect(controller.handle.shown.value, isNull);
      expect(controller.handle.pixelSize.value, const Size(540, 960));
    });

    test('nothing told after it changes what the handle holds', () async {
      final controller = await created();
      final asked = Completer<Object?>();
      host.handlers['showPreview'] = (arguments) => asked.future;
      final pending = controller.show(source, seconds: 1);
      await pumpEventQueue();
      final token = host.callsOf('showPreview').single[1]! as int;
      host.handlers['endPreview'] = (arguments) => [null];
      await controller.dispose();
      events.add(
        _event(
          status: PreviewStatusMessage(state: PreviewStateMessage.ready),
          shown: _shown(token, drawn: 1),
          size: PreviewSizeMessage(width: 1, height: 1),
        ),
      );
      asked.complete([null]);
      expect(await pending, isNull);
      expect(controller.handle.status.value.state, PreviewState.disposed);
      expect(controller.handle.shown.value, isNull);
      expect(controller.handle.pixelSize.value, const Size(540, 960));
    });
  });

  group('the playback clock', () {
    PreviewPlayback playback({
      double from = 0,
      double framesPerSecond = 30,
      double rate = 1,
      double? until,
      bool loop = false,
    }) => PreviewPlayback(
      source: source,
      startMicros: 1000000,
      from: from,
      framesPerSecond: framesPerSecond,
      rate: rate,
      until: until,
      loop: loop,
    );

    // A moment so many microseconds after the start.
    int after(int micros) => 1000000 + micros;

    test('counts whole frames from the start, each time on its frame', () {
      final clock = playback();
      expect(clock.timeAt(after(0)), 0);
      expect(clock.timeAt(after(33333)), 0);
      expect(clock.timeAt(after(33334)), 1 / 30);
      expect(clock.timeAt(after(1000000)), 1);
      expect(clock.timeAt(after(1033334)), 31 / 30);
    });

    test('starts on the frame nearest to from', () {
      // 0.49 s is frame 14.7, which is frame 15.
      final clock = playback(from: 0.49);
      expect(clock.timeAt(after(0)), 15 / 30);
      expect(clock.timeAt(after(100000)), 18 / 30);
    });

    test('a moment before the start is the first frame', () {
      expect(playback(from: 2).timeAt(999999), 2);
      expect(playback(from: 2).timeAt(0), 2);
    });

    test('counts at the rate, towards zero', () {
      expect(playback(rate: 0.5).timeAt(after(1000000)), 0.5);
      expect(playback(rate: 0.5).timeAt(after(66666)), 0);
      expect(playback(rate: 0.5).timeAt(after(66667)), 1 / 30);
      expect(playback(rate: 2).timeAt(after(1000000)), 2);
      expect(playback(from: 2, rate: -1).timeAt(after(1000000)), 1);
      expect(playback(from: 2, rate: -1).timeAt(after(33333)), 2);
      expect(playback(from: 2, rate: -1).timeAt(after(33334)), 59 / 30);
    });

    test('holds at until, in either direction', () {
      final forward = playback(until: 1);
      expect(forward.timeAt(after(966667)), 29 / 30);
      expect(forward.timeAt(after(1000000)), 1);
      expect(forward.timeAt(after(5000000)), 1);
      final backward = playback(from: 2, rate: -1, until: 1);
      expect(backward.timeAt(after(966667)), 31 / 30);
      expect(backward.timeAt(after(3000000)), 1);
    });

    test('wraps back to the first frame at until when it loops', () {
      final forward = playback(from: 1, until: 2, loop: true);
      expect(forward.timeAt(after(966667)), 59 / 30);
      expect(forward.timeAt(after(1000000)), 1);
      expect(forward.timeAt(after(2500000)), 1.5);
      final backward = playback(from: 2, rate: -1, until: 1, loop: true);
      expect(backward.timeAt(after(966667)), 31 / 30);
      expect(backward.timeAt(after(1000000)), 2);
    });

    test('an until the play moves away from, or starts on, changes nothing '
        'but a play that starts on it stays', () {
      expect(playback(from: 2, until: 1).timeAt(after(1000000)), 3);
      expect(playback(from: 2, until: 2).timeAt(after(1000000)), 2);
      expect(playback(from: 2, until: 2, loop: true).timeAt(after(1000000)), 2);
    });

    test('a start or an end between two frames is the nearer, and a half the '
        'further from zero, to the last bit', () {
      // Ten seconds of a play of a frame a second, as the native clocks' own tests have it.
      for (final (at, nearest) in const <(double, double)>[
        (0.49999999999999994, 0),
        (0.5, 1),
        (1.5, 2),
        (2.5, 3),
        (999999999999.5, 1e12),
        (-0.49999999999999994, 0),
        (-0.5, -1),
        (-2.5, -3),
      ]) {
        expect(
          playback(from: at, framesPerSecond: 1).timeAt(after(10000000)),
          nearest + 10,
          reason: 'from $at',
        );
        expect(
          playback(
            framesPerSecond: 1,
            rate: nearest < 0 ? -1 : 1,
            until: at,
          ).timeAt(after(10000000)),
          nearest < 0 ? 0 : (nearest > 10 ? 10 : nearest),
          reason: 'until $at',
        );
      }
    });

    test('no time is below zero', () {
      expect(playback(from: 0.5, rate: -1).timeAt(after(2000000)), 0);
    });
  });
}
