import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';

// A real preview tells its frames itself, and the host's own door tells them as its rules read them;
// these build the raw reports no real preview would tell, which cross only through the host's one
// internal door. Each test that hands one over says, beside it, what no real preview would say.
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
  int preview = 1,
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
  late CraftEngine engine;

  final source = PreviewSource(Uint8List.fromList('{"comp":1}'.codeUnits));
  final made = (
    textureId: 41,
    feed: PreviewFeed.frame,
    width: 540,
    height: 960,
  );

  setUp(() async {
    host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
      ..onStart((_) => 7)
      ..onPreviewCreate((_) => made);
    engine = await CraftEngine.start('stand-in');
    host.calls.clear();
  });

  Future<PreviewController> created({Size size = const Size(540, 960)}) =>
      PreviewController.create(engine, pixelSize: size);

  Matcher refusedAs<T extends CraftException>(String message) =>
      throwsA(isA<T>().having((error) => error.message, 'message', message));

  /// The typed error of a reply this version cannot read, as an answer to [what].
  Matcher unreadAs(String what) => throwsA(
    isA<InternalErrorException>().having(
      (error) => error.message,
      'message',
      startsWith(
        'the bridge answered $what in a way this version cannot read:',
      ),
    ),
  );

  /// What `handle.shown` of [controller] comes to hold as each of [tokens] is named in turn, with a count above
  /// [drawn] and above the one before it: nothing, where none of their sources is held any more. A real preview tells
  /// no frame of a request it holds nothing of, so only the door names them, to find whether a source is still held.
  Future<List<PreviewShown?>> heardNaming(
    PreviewController controller,
    List<int> tokens, {
    required int drawn,
  }) async {
    final heard = <PreviewShown?>[];
    controller.handle.shown.addListener(
      () => heard.add(controller.handle.shown.value),
    );
    for (final token in tokens) {
      await host.rawPreviewReport(
        event: _event(shown: _shown(token, drawn: ++drawn)),
      );
    }
    return heard;
  }

  group('create', () {
    test('names the session, the engine and the size asked, and answers the '
        'texture, the feed and the size in use', () async {
      host.onPreviewCreate(
        (_) =>
            (textureId: 41, feed: PreviewFeed.frame, width: 1080, height: 1920),
      );
      final controller = await created(size: const Size(2160, 3840));
      final call = host.callsOf('createPreview').single;
      // The session is this Dart isolate's own, which no test can name; that all of an
      // isolate's bridges name one session is the test below's.
      expect(call[0], isNonZero);
      expect(call[1], 7);
      final create = host.previewCreates.single;
      expect((create.width, create.height), (2160, 3840));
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
      host.onPreviewCreate(
        (_) => (textureId: 41, feed: PreviewFeed.gpu, width: 540, height: 960),
      );
      expect((await created()).handle.feed, PreviewFeed.gpu);
    });

    test('a reply of a wrong shape is a typed error too', () async {
      // The same rule as every other reply of the bridge: what crossed is checked, and a wrong
      // shape is a typed error, here in the words of the preview that failed to be. A live
      // native side answers a preview whole or refuses it; this reply checks the reader alone.
      host.handlers['createPreview'] = (arguments) => ['text'];
      await expectLater(created(), unreadAs('a preview'));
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
          final create = host.previewCreates.single;
          expect(
            (create.width, create.height),
            (width, height),
            reason: '$asked',
          );
        }
      },
    );

    test(
      'listens for the native reports once, before the first preview is made',
      () async {
        expect(host.previewListens, 0);
        host.onPreviewCreate((_) {
          expect(host.previewListens, 1);
          return made;
        });
        await created();
        await created();
        expect(host.previewListens, 1);
      },
    );

    test('a refusal is the typed failure it crossed as', () {
      host.onPreviewCreate(
        (_) => throw UnsupportedException(
          'the engine offers no preview',
          message: 'the engine offers no preview',
        ),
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
      host.onPreviewCreate(
        (_) => throw InvalidParamsException(words, message: words),
      );
      await expectLater(
        created(size: const Size(30001, 1)),
        refusedAs<InvalidParamsException>(words),
      );
      host.onPreviewCreate((_) => made);
      await created(size: Size(maxPreviewSide.toDouble(), 1));
      final create = host.previewCreates.last;
      expect((create.width, create.height), (maxPreviewSide, 1));
    });

    test('every bridge of an isolate names one session', () async {
      final ours = CraftBridge(binaryMessenger: binding.defaultBinaryMessenger);
      final theirs = CraftBridge(
        binaryMessenger: binding.defaultBinaryMessenger,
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
      host.onPreviewShow(
        (show) => (seconds: show.seconds, presentedMicros: 9000),
      );
      final shown = await controller.show(source, seconds: 2.5);
      final ask = host.previewShows.single;
      expect(ask.preview, 1);
      expect(ask.source, '{"comp":1}');
      expect(ask.seconds, 2.5);
      expect(host.callsOf('showPreview').single[1], isA<int>());
      expect(shown!.source, same(source));
      expect(shown.seconds, 2.5);
      expect(shown.presentedMicros, 9000);
      expect(controller.handle.shown.value, shown);
    });

    test('a request a newer one replaced completes with null and leaves the '
        'report as it was', () async {
      final controller = await created();
      host.onPreviewShow((_) => null);
      expect(await controller.show(source, seconds: 1), isNull);
      expect(controller.handle.shown.value, isNull);
    });

    test(
      'a refused request is a typed failure and leaves the status as it was',
      () async {
        final controller = await created();
        host.onPreviewShow(
          (_) => throw NotFoundException(
            'no composition 9',
            message: 'no composition 9',
          ),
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

    test('an answer whose list of requests let go of holds what is no token is '
        'a typed error', () async {
      final controller = await created();
      // The answer crosses under its own codec tag, so nothing refuses it before its list is read: the
      // refusal must come from the element, where the answer is read.
      host.handlers['showPreview'] = (arguments) => [
        _CrossedAnswer(<Object?>[
          null,
          <Object?>['no token'],
        ]),
      ];
      await expectLater(
        controller.show(source, seconds: 1),
        unreadAs('a preview call'),
      );
    });

    test('an answer older than the report already taken does not replace it, '
        'and is still what its own call answers', () async {
      final controller = await created();
      final asked = Completer<PreviewDrawn?>();
      host.onPreviewShow((_) => asked.future);
      final pending = controller.show(source, seconds: 1);
      await pumpEventQueue();
      final token = host.callsOf('showPreview').single[1]! as int;
      // No real preview has a report before the answer of the ask its frame answers: the frame
      // a real preview draws is its answer, and its counts are its own draw order.
      await host.rawPreviewReport(
        event: _event(
          shown: _shown(token, seconds: 4, presentedMicros: 1000, drawn: 2),
        ),
      );
      asked.complete((seconds: 1.0, presentedMicros: 9000));
      final answered = await pending;
      expect(answered!.source, same(source));
      expect(answered.seconds, 1);
      expect(controller.handle.shown.value!.source, same(source));
      expect(controller.handle.shown.value!.seconds, 4);
    });
  });

  group('what the native side tells unasked', () {
    test(
      'a frame drawn becomes the report, with the source it was asked with',
      () async {
        final controller = await created();
        final asked = Completer<PreviewDrawn?>();
        host.onPreviewShow((_) => asked.future);
        final pending = controller.show(source, seconds: 1);
        await pumpEventQueue();
        final token = host.callsOf('showPreview').single[1]! as int;
        // A real preview draws the frame of a show and answers it with it, and tells only a
        // play's frames as they are drawn; only the door tells a show's frame before its answer.
        await host.rawPreviewReport(
          event: _event(
            shown: _shown(token, seconds: 1, presentedMicros: 1000, drawn: 1),
          ),
        );
        expect(controller.handle.shown.value!.source, same(source));
        asked.complete((seconds: 1.0, presentedMicros: 1000));
        expect(await pending, controller.handle.shown.value);
      },
    );

    test('a report that is not newer than the one held is dropped', () async {
      final controller = await created();
      host.onPreviewShow(
        (show) => (seconds: show.seconds, presentedMicros: 1000),
      );
      await controller.show(source, seconds: 2);
      final token = host.callsOf('showPreview').single[1]! as int;
      // A real preview counts its frames as it draws them, so no report it tells is older than
      // one told before it; only the door hands over counts that do not climb.
      await host.rawPreviewReport(
        event: _event(shown: _shown(token, seconds: 1, drawn: 1)),
      );
      expect(controller.handle.shown.value!.seconds, 2);
      await host.rawPreviewReport(
        event: _event(shown: _shown(token, seconds: 3, drawn: 2)),
      );
      expect(controller.handle.shown.value!.seconds, 3);
    });

    test('the source of a show that answered nothing is held until a newer '
        'report replaces it, so the report of its redraw is taken', () async {
      final controller = await created();
      host.onPreviewShow(
        (show) => (seconds: show.seconds, presentedMicros: 1000),
      );
      await controller.show(source, seconds: 1);
      // The surface shows nothing of this request: it answers as a replaced show does, with nothing, and
      // nothing is told of it; it stands as the picture the preview draws again when it must draw again.
      host.onPreviewShow((_) => null);
      expect(await controller.show(source, seconds: 2), isNull);
      expect(controller.handle.shown.value!.seconds, 1);
      final second = host.callsOf('showPreview').last[1]! as int;
      // A new size draws that picture again under its own token, and the surface shows it.
      await host.rawPreviewReport(
        event: _event(
          shown: _shown(second, seconds: 2, presentedMicros: 2000, drawn: 2),
        ),
      );
      expect(controller.handle.shown.value!.seconds, 2);
      expect(controller.handle.shown.value!.presentedMicros, 2000);
    });

    test('a report naming a source no call or report holds any more is '
        'dropped', () async {
      final controller = await created();
      host.onPreviewShow(
        (show) => (seconds: show.seconds, presentedMicros: 1000),
      );
      await controller.show(source, seconds: 1);
      final newer = PreviewSource(Uint8List(0));
      await controller.show(newer, seconds: 1);
      final first = host.callsOf('showPreview').first[1]! as int;
      // A replaced ask's frames retire with it: no real preview tells one back over the newest
      // ask's frame, however it is numbered; only the door lets a retired ask's frame cross.
      await host.rawPreviewReport(
        event: _event(shown: _shown(first, drawn: 9)),
      );
      expect(controller.handle.shown.value!.source, same(newer));
    });

    test('the source of a first show that answered nothing is the one drawn '
        'again, so the report of its redraw is taken', () async {
      final controller = await created();
      // The surface shows nothing of the first request: it answers with nothing, tells nothing, and
      // stands as the picture the preview draws again.
      host.onPreviewShow((_) => null);
      expect(await controller.show(source, seconds: 1), isNull);
      // A new size draws it again, and the surface shows it.
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          shown: (seconds: 1, presentedMicros: 2000),
        ),
      );
      expect(controller.handle.shown.value?.source, same(source));
      host.onPreviewShown((_) {});
      final newest = await controller.currentShown();
      expect(newest?.source, same(source));
      expect(newest?.presentedMicros, 2000);
    });

    test('a show and a play the native side refuses let their source go at '
        'once, while a question for the newest frame still waits', () async {
      final controller = await created();
      host.onPreviewShow(
        (show) => (seconds: show.seconds, presentedMicros: 1000),
      );
      final shown = await controller.show(source, seconds: 1);
      final asking = Completer<void>();
      final refusal = NotFoundException(
        'no composition 9',
        message: 'no composition 9',
      );
      host
        ..onPreviewShown((_) => asking.future)
        ..onPreviewShow((_) => throw refusal)
        ..onPreviewPlay((_) => throw refusal);
      final newest = controller.currentShown();
      await expectLater(
        controller.show(PreviewSource(Uint8List(1)), seconds: 2),
        refusedAs<NotFoundException>('no composition 9'),
      );
      await expectLater(
        controller.play(
          PreviewSource(Uint8List(2)),
          from: 0,
          framesPerSecond: 24,
        ),
        refusedAs<NotFoundException>('no composition 9'),
      );
      // A real preview takes nothing of a request it refuses, so it draws no frame of either.
      final refused = [
        for (final method in ['showPreview', 'playPreview'])
          host.callsOf(method).last[1]! as int,
      ];
      expect(await heardNaming(controller, refused, drawn: 1), isEmpty);
      asking.complete();
      expect(await newest, shown);
    });

    test(
      'of shows that answered nothing, only the last is the one drawn again, '
      'and the report of its redraw is taken',
      () async {
        final controller = await created();
        host.onPreviewShow(
          (show) => (seconds: show.seconds, presentedMicros: 1000),
        );
        await controller.show(source, seconds: 1);
        host.onPreviewShow((_) => null);
        final unseen = [
          for (var each = 1; each <= 10; each++) PreviewSource(Uint8List(each)),
        ];
        for (final each in unseen) {
          expect(await controller.show(each, seconds: 2), isNull);
        }
        await host.reportPreview(
          const PreviewReport(
            preview: 1,
            shown: (seconds: 2, presentedMicros: 2000),
          ),
        );
        expect(controller.handle.shown.value?.source, same(unseen.last));
      },
    );

    test('of shows that answered nothing, the sources of all but the last are '
        'let go of', () async {
      final controller = await created();
      host.onPreviewShow(
        (show) => (seconds: show.seconds, presentedMicros: 1000),
      );
      final shown = await controller.show(source, seconds: 1);
      host.onPreviewShow((_) => null);
      for (var each = 1; each <= 10; each++) {
        expect(
          await controller.show(PreviewSource(Uint8List(each)), seconds: 2),
          isNull,
        );
      }
      // A real preview draws again only the last request it took, and holds none before it.
      final before = [
        for (final call in host.callsOf('showPreview').skip(1).take(9))
          call[1]! as int,
      ];
      expect(await heardNaming(controller, before, drawn: 1), isEmpty);
      expect(controller.handle.shown.value, shown);
    });

    test('of plays one after another, with no show, stop or question between '
        'them, only the source of the newest is held', () async {
      final controller = await created();
      host.onPreviewPlay((_) => (startMicros: 1000));
      final played = [
        for (var each = 1; each <= 10; each++) PreviewSource(Uint8List(each)),
      ];
      for (final each in played) {
        await controller.play(each, from: 0, framesPerSecond: 24);
      }
      // A real preview holds nothing of a play once the first frame of the next is in its place.
      final before = [
        for (final call in host.callsOf('playPreview').take(9)) call[1]! as int,
      ];
      expect(await heardNaming(controller, before, drawn: 0), isEmpty);
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          shown: (seconds: 1, presentedMicros: 2000),
        ),
      );
      expect(controller.handle.shown.value?.source, same(played.last));
    });

    test(
      'a show that answered nothing leaves the picture still shown as what a '
      'stop and the newest report answer',
      () async {
        final controller = await created();
        host.onPreviewShow(
          (show) => (seconds: show.seconds, presentedMicros: 1000),
        );
        final shown = await controller.show(source, seconds: 1);
        host
          ..onPreviewShow((_) => null)
          ..onPreviewShown((_) {})
          ..onPreviewStop((_) {});
        expect(
          await controller.show(PreviewSource(Uint8List(1)), seconds: 2),
          isNull,
        );
        expect(await controller.currentShown(), shown);
        expect(await controller.stop(), shown);
      },
    );

    test('an answer that lets go of a request whose own answer is still on its '
        'way leaves that answer its source', () async {
      final controller = await created();
      final answers = [
        Completer<PreviewAnswerMessage>(),
        Completer<PreviewAnswerMessage>(),
      ];
      var asked = 0;
      host.handlers['showPreview'] = (arguments) async => [
        await answers[asked++].future,
      ];
      final first = controller.show(source, seconds: 1);
      final second = controller.show(PreviewSource(Uint8List(1)), seconds: 2);
      await pumpEventQueue();
      final [older, newer] = [
        for (final call in host.callsOf('showPreview')) call[1]! as int,
      ];
      // The native side drew both, and the second's answer, which lets go of the first, came before the
      // first's own, as answers on many threads can.
      answers[1].complete(
        PreviewAnswerMessage(
          shown: _shown(newer, seconds: 2, drawn: 2),
          released: [older],
        ),
      );
      await second;
      answers[0].complete(
        PreviewAnswerMessage(shown: _shown(older, drawn: 1), released: []),
      );
      expect((await first)?.source, same(source));
    });

    test('an answer that lets go of the frame a stop answers, before the '
        "stop's own answer, leaves the stop its source", () async {
      final controller = await created();
      host.onPreviewShow(
        (show) => (seconds: show.seconds, presentedMicros: 1000),
      );
      final shown = await controller.show(source, seconds: 1);
      final token = host.callsOf('showPreview').single[1]! as int;
      final stopping = Completer<PreviewAnswerMessage>();
      host.handlers['stopPreview'] = (arguments) async => [
        await stopping.future,
      ];
      final stopped = controller.stop();
      await pumpEventQueue();
      // A newer show was drawn once the stop was answered, and its answer, which lets go of the frame the
      // stop answered, came first.
      host.handlers['showPreview'] = (arguments) async => [
        PreviewAnswerMessage(
          shown: _shown(arguments[1]! as int, drawn: 2),
          released: [token],
        ),
      ];
      await controller.show(PreviewSource(Uint8List(1)), seconds: 2);
      stopping.complete(
        PreviewAnswerMessage(
          shown: _shown(token, seconds: 1, drawn: 1),
          released: [],
        ),
      );
      expect(await stopped, shown);
    });

    /// A preview whose first frame was shown and told, then the first frame of a play at rest that tells nobody of
    /// its frames, then, where [thenSkippedShow] says so, a show the surface showed nothing of: the play's source.
    Future<(PreviewController, PreviewSource)> untoldPlay({
      bool thenSkippedShow = false,
    }) async {
      final controller = await created();
      host
        ..onPreviewShow(
          (show) => (seconds: show.seconds, presentedMicros: 1000),
        )
        ..onPreviewPlay((_) => (startMicros: 2000))
        ..onPreviewShown((_) {})
        ..onPreviewStop((_) {});
      await controller.show(source, seconds: 1);
      final played = PreviewSource(Uint8List(1));
      await controller.play(
        played,
        from: 2,
        framesPerSecond: 24,
        rate: 0,
        reportShown: false,
      );
      if (thenSkippedShow) {
        host.onPreviewShow((_) => null);
        expect(
          await controller.show(PreviewSource(Uint8List(2)), seconds: 3),
          isNull,
        );
      }
      return (controller, played);
    }

    test('a frame a play told nobody is what a stop and the newest report '
        'answer after a play whose first frame showed nothing', () async {
      final (controller, played) = await untoldPlay();
      // The surface shows nothing of the next play's first frame: that play starts all the same, and what
      // the surface shows is still the first play's frame.
      host.onPreviewPlay((_) => (startMicros: 3000), firstShown: false);
      await controller.play(
        PreviewSource(Uint8List(2)),
        from: 3,
        framesPerSecond: 24,
        rate: 0,
      );
      expect((await controller.currentShown())?.source, same(played));
      expect((await controller.stop())?.source, same(played));
    });

    test('a frame a play told nobody, asked for after a show that answered '
        'nothing, becomes the report', () async {
      final (controller, played) = await untoldPlay(thenSkippedShow: true);
      final newest = await controller.currentShown();
      expect(newest?.source, same(played));
      expect(controller.handle.shown.value, newest);
    });

    test('a stop after a show that answered nothing answers the frame a play '
        'told nobody, and the newest report after it still does', () async {
      final (controller, played) = await untoldPlay(thenSkippedShow: true);
      expect((await controller.stop())?.source, same(played));
      expect((await controller.currentShown())?.source, same(played));
    });

    test(
      'the picture of a play none of whose frames showed is drawn again '
      'with its source after two plays replace it before either starts',
      () async {
        final controller = await created();
        host.onPreviewPlay((_) => (startMicros: 1000), firstShown: false);
        final hidden = PreviewSource(Uint8List(1));
        await controller.play(hidden, from: 1, framesPerSecond: 24, until: 1);
        final starting = Completer<PreviewStarted>();
        host.onPreviewPlay((_) => starting.future);
        final replaced = controller.play(
          PreviewSource(Uint8List(2)),
          from: 2,
          framesPerSecond: 24,
        );
        final replacing = controller.play(
          PreviewSource(Uint8List(3)),
          from: 3,
          framesPerSecond: 24,
        );
        await expectLater(replaced, throwsA(isA<InternalErrorException>()));
        // A new size draws the picture the preview holds again, the first play's, and the surface shows it.
        await host.reportPreview(
          const PreviewReport(
            preview: 1,
            shown: (seconds: 1, presentedMicros: 2000),
          ),
        );
        expect(controller.handle.shown.value?.source, same(hidden));
        starting.complete((startMicros: 3000));
        await replacing;
      },
    );

    test('a play the engine ended by refusing a frame leaves the status ready '
        'with the typed failure, which the next frame drawn clears', () async {
      final controller = await created();
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.ready),
        ),
      );
      await host.reportPreview(
        PreviewReport(
          preview: 1,
          status: PreviewStatus(
            PreviewState.ready,
            error: NotFoundException(
              'no such layer',
              message: 'notFound: no such layer',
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
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.ready),
        ),
      );
      expect(
        controller.handle.status.value,
        const PreviewStatus(PreviewState.ready),
      );
    });

    test(
      'the status carries its state, the typed failure behind it and the feed '
      'that drew the last frame shown',
      () async {
        final controller = await created();
        await host.reportPreview(
          const PreviewReport(
            preview: 1,
            status: PreviewStatus(PreviewState.ready, feed: PreviewFeed.frame),
          ),
        );
        expect(
          controller.handle.status.value,
          const PreviewStatus(PreviewState.ready, feed: PreviewFeed.frame),
        );
        await host.reportPreview(
          PreviewReport(
            preview: 1,
            status: PreviewStatus(
              PreviewState.lost,
              error: GpuException(
                'there is no device to preview on',
                reason: GpuRefusal.noDevice,
                message: 'GPU: there is no device to preview on',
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
              )
              .having((error) => error.reason, 'reason', GpuRefusal.noDevice),
        );
        await host.reportPreview(
          PreviewReport(
            preview: 1,
            status: PreviewStatus(
              PreviewState.unavailable,
              error: CommandFailedException(
                'comp.open',
                'why',
                step: 2,
                message: 'failed',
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
        await host.reportPreview(
          const PreviewReport(
            preview: 1,
            status: PreviewStatus(PreviewState.starting),
          ),
        );
        expect(
          controller.handle.status.value,
          const PreviewStatus(PreviewState.starting),
        );
      },
    );

    test('a preview lost and made ready again before one send is told lost '
        'and ready, in that order', () async {
      // A `lost` stands before a newer status the way a failure does, on the way to Dart
      // and not just in the native sender that holds one send: nothing here may merge one
      // away unheard. The trip once during a play, once at rest.
      final controller = await created();
      final heard = <PreviewState>[];
      controller.handle.status.addListener(() {
        heard.add(controller.handle.status.value.state);
      });
      // During a play: the platform takes the surface, and the preview is ready again,
      // before Dart has heard either.
      host.onPreviewPlay((_) => (startMicros: 1));
      await controller.play(source, from: 0, framesPerSecond: 30);
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.ready),
        ),
      );
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.lost),
        ),
      );
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.ready),
        ),
      );
      expect(heard, <PreviewState>[
        PreviewState.ready,
        PreviewState.lost,
        PreviewState.ready,
      ]);
      // And at rest, on a preview no play is standing on.
      heard.clear();
      host.onPreviewShow((show) => (seconds: show.seconds, presentedMicros: 1));
      await controller.show(source, seconds: 2);
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.lost),
        ),
      );
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.ready),
        ),
      );
      expect(heard, <PreviewState>[PreviewState.lost, PreviewState.ready]);
    });

    test('a status told again while the preview stands at it is heard by no '
        'listener, and the next status that differs is heard once', () async {
      // A status equal to the one the preview stands at is no change, and the
      // status's listenable tells changes alone: that is what absorbs a second
      // native loss of a preview already lost, and its like for every other
      // status, before any listener of an app can see it. Neither repeat is
      // heard, of `ready` or of `lost`; the differing status after each is.
      final controller = await created();
      final heard = <PreviewState>[];
      controller.handle.status.addListener(() {
        heard.add(controller.handle.status.value.state);
      });
      // Standing ready, as after the surface's return: told the ready it stands
      // at, the listener hears nothing; the loss that comes after is heard, once.
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.ready),
        ),
      );
      expect(heard, <PreviewState>[PreviewState.ready]);
      heard.clear();
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.ready),
        ),
      );
      expect(heard, isEmpty);
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.lost),
        ),
      );
      expect(heard, <PreviewState>[PreviewState.lost]);
      heard.clear();
      // Standing lost: told the same loss again, as the platform tells a repeat
      // of its own while it holds the surface gone, the listener hears nothing;
      // the ready of the surface's return is heard, once.
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.lost),
        ),
      );
      expect(heard, isEmpty);
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.ready),
        ),
      );
      expect(heard, <PreviewState>[PreviewState.ready]);
    });

    test('the statistics and the size in use are the newest told', () async {
      final controller = await created();
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          stats: PreviewStats(replaced: 2, late: 1, renderMillis: 12.5),
          size: Size(270, 480),
        ),
      );
      expect(
        controller.handle.stats.value,
        const PreviewStats(replaced: 2, late: 1, renderMillis: 12.5),
      );
      expect(controller.handle.pixelSize.value, const Size(270, 480));
    });

    test('an event finds its own preview and no other', () async {
      final first = await created();
      final second = await created();
      await host.reportPreview(
        const PreviewReport(
          preview: 2,
          status: PreviewStatus(PreviewState.ready),
        ),
      );
      // No real host tells a report of a number none of its creates ever answered; only the door
      // tells of a preview no host holds.
      await host.rawPreviewReport(
        event: _event(
          preview: 99,
          status: PreviewStatusMessage(state: PreviewStateMessage.lost),
        ),
      );
      expect(first.handle.status.value.state, PreviewState.starting);
      expect(second.handle.status.value.state, PreviewState.ready);
    });

    test('a stream that fails leaves every call answering', () async {
      final controller = await created();
      // A real host owns its own channel and its reports never fall out of it; only the door
      // can take the stream away from a preview that is listening.
      await host.rawPreviewReport(failure: 'the channel went');
      host.onPreviewShown((_) {});
      expect(await controller.currentShown(), isNull);
    });
  });

  group('play', () {
    test('carries how to play, and answers the clock the native pacer '
        'started', () async {
      final controller = await created();
      host.onPreviewPlay((_) => (startMicros: 123456));
      final playback = await controller.play(
        source,
        from: 2,
        framesPerSecond: 30,
        rate: 0.5,
        until: 4,
        loop: true,
        reportShown: false,
      );
      final ask = host.previewPlays.single;
      expect(ask.preview, 1);
      expect(ask.source, '{"comp":1}');
      expect(ask.from, 2);
      expect(ask.framesPerSecond, 30);
      expect(ask.rate, 0.5);
      expect(ask.until, 4);
      expect(ask.loop, isTrue);
      expect(ask.reportShown, isFalse);
      expect(host.callsOf('playPreview').single[1], isA<int>());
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
      host.onPreviewPlay((_) => (startMicros: 1));
      final playback = await controller.play(
        source,
        from: 0,
        framesPerSecond: 24,
      );
      final ask = host.previewPlays.single;
      expect(ask.rate, 1);
      expect(ask.until, isNull);
      expect(ask.loop, isFalse);
      expect(ask.reportShown, isTrue);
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
      host.onPreviewPlay((_) => (startMicros: 9000));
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
      expect(host.previewPlays, hasLength(3));
    });

    test(
      'the frames of a play are reported with the source it was given',
      () async {
        final controller = await created();
        host.onPreviewPlay((_) => (startMicros: 1));
        await controller.play(source, from: 0, framesPerSecond: 30);
        await host.reportPreview(
          PreviewReport(
            preview: 1,
            shown: (seconds: 0.5, presentedMicros: 500000),
          ),
        );
        expect(controller.handle.shown.value!.source, same(source));
        expect(controller.handle.shown.value!.seconds, 0.5);
      },
    );

    test('a play that cannot start is a typed failure, and the play before '
        'it keeps its reports', () async {
      final controller = await created();
      host.onPreviewPlay((_) => (startMicros: 1));
      await controller.play(source, from: 0, framesPerSecond: 30);
      host.onPreviewPlay(
        (_) => throw NotFoundException(
          'no composition 9',
          message: 'no composition 9',
        ),
      );
      await expectLater(
        controller.play(
          PreviewSource(Uint8List(0)),
          from: 0,
          framesPerSecond: 30,
        ),
        refusedAs<NotFoundException>('no composition 9'),
      );
      await host.reportPreview(
        PreviewReport(
          preview: 1,
          shown: (seconds: 0.5, presentedMicros: 500000),
        ),
      );
      expect(controller.handle.shown.value!.source, same(source));
    });

    test('an answer of a wrong shape is a typed error', () async {
      final controller = await created();
      // What a show is answered with crosses where a play's start should.
      host.handlers['playPreview'] = (arguments) => [
        PreviewAnswerMessage(shown: null, released: const []),
      ];
      await expectLater(
        controller.play(source, from: 0, framesPerSecond: 24),
        unreadAs('a preview call'),
      );
    });
  });

  group('the play under way', () {
    /// Everything `handle.playback` of [controller] comes to hold from now on.
    List<PreviewPlayback?> heardOf(PreviewController controller) {
      final heard = <PreviewPlayback?>[];
      controller.handle.playback.addListener(
        () => heard.add(controller.handle.playback.value),
      );
      return heard;
    }

    PreviewPlay plays(PreviewController controller) =>
        controller.play(source, from: 0, framesPerSecond: 30);

    const refusal = NotFoundException('1', message: 'no composition 1');
    const gone = GpuException('gone', message: 'gpu: gone');
    for (final (why, status) in [
      (
        'a frame of it is refused',
        PreviewStatus(PreviewState.ready, error: refusal),
      ),
      (
        'a frame of it is refused before one was shown',
        PreviewStatus(PreviewState.starting, error: refusal),
      ),
      (
        'the preview loses its device',
        PreviewStatus(PreviewState.lost, error: gone),
      ),
      ('the app leaves the screen', PreviewStatus(PreviewState.lost)),
      ('the engine ends', PreviewStatus(PreviewState.unavailable)),
    ]) {
      test('is the one play answered until $why, and is told so each time, '
          'with the status told before it and told once', () async {
        final controller = await created();
        host.onPreviewPlay((_) => (startMicros: 1));
        expect(controller.handle.playback.value, isNull);
        // What is told of either, in one order.
        final handle = controller.handle;
        final heard = <Object?>[];
        handle.playback.addListener(() => heard.add(handle.playback.value));
        handle.status.addListener(() => heard.add(handle.status.value.state));
        final first = await plays(controller);
        expect(handle.playback.value, same(first));
        final report = PreviewReport(preview: 1, status: status);
        await host.reportPreview(report);
        await pumpEventQueue();
        expect(heard, [same(first), status.state, null]);
        // The second play ends as the first did: the preview stands where it stood, and tells that no more.
        heard.clear();
        final second = await plays(controller);
        await host.reportPreview(report);
        await pumpEventQueue();
        expect(heard, [same(second), null]);
      });
    }

    test('is none from where a newer play takes its place until that has '
        'started, and none after a stop and after a dispose', () async {
      final controller = await created();
      host
        ..onPreviewPlay((_) => (startMicros: 1))
        ..onPreviewStop((_) {})
        ..onPreviewEnd((_) {});
      final heard = heardOf(controller);
      final first = await plays(controller);
      final second = await plays(controller);
      await pumpEventQueue();
      expect(heard, [same(first), null, same(second)]);
      await controller.stop();
      expect(heard, [same(first), null, same(second), null]);
      final third = await plays(controller);
      heard.clear();
      final ending = controller.dispose();
      expect(heard, [null]);
      await ending;
      await pumpEventQueue();
      expect(heard, [null]);
      // The end of each was asked for by its own number, once.
      expect(
        [for (final call in host.callsOf('awaitPlayEnd')) call[1]],
        [for (final call in host.callsOf('playPreview')) call[1]],
      );
      expect(third, isNot(same(second)));
    });

    test('goes on where a play stands at its end, and where the preview says '
        'that it is ready', () async {
      final controller = await created();
      host.onPreviewPlay((_) => (startMicros: 1));
      final playback = await controller.play(
        source,
        from: 0,
        framesPerSecond: 30,
        until: 0,
      );
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.ready),
        ),
      );
      await pumpEventQueue();
      expect(controller.handle.playback.value, same(playback));
    });

    /// Answers the calls of a play and a stop in the order a test completes them in, as the native side's threads can.
    ({
      List<Completer<Object?>> starts,
      List<Completer<Object?>> ends,
      Completer<Object?> stop,
    })
    byHand() {
      final starts = <Completer<Object?>>[];
      final ends = <Completer<Object?>>[];
      final stop = Completer<Object?>();
      Future<Object?> held(List<Completer<Object?>> answers) {
        final answer = Completer<Object?>();
        answers.add(answer);
        return answer.future;
      }

      host.handlers['playPreview'] = (_) => held(starts);
      host.handlers['awaitPlayEnd'] = (_) => held(ends);
      host.handlers['stopPreview'] = (_) => stop.future;
      host.handlers['stopPlay'] = (_) => stop.future;
      return (starts: starts, ends: ends, stop: stop);
    }

    List<Object?> started() => [
      PreviewStartMessage(startMicros: 1, released: const []),
    ];

    test('is the newer of two whose starts are answered the other way round, '
        'and the older one\'s end takes nothing from it', () async {
      final controller = await created();
      final answers = byHand();
      final older = plays(controller);
      final newer = plays(controller);
      await pumpEventQueue();
      answers.starts[1].complete(started());
      final playing = await newer;
      answers.starts[0].complete(started());
      await older;
      expect(controller.handle.playback.value, same(playing));
      // Only the newer is followed: the older ended as the newer took its place.
      expect(answers.ends, hasLength(1));

      final next = plays(controller);
      await pumpEventQueue();
      final heard = heardOf(controller);
      answers.starts[2].complete(started());
      final latest = await next;
      answers.ends[0].complete([null]);
      await pumpEventQueue();
      // An app that waited for none would not hear that its play is over.
      expect(heard, [same(latest)]);
    });

    for (final (what, stops)
        in <(String, Future<PreviewShown?> Function(PreviewController))>[
          ('a stop of whatever plays', (preview) => preview.stop()),
          ('its own stop', (preview) => preview.handle.playback.value!.stop()),
        ]) {
      test('is none once $what has answered, and not before its end is told, '
          'which comes after what ended it', () async {
        final controller = await created();
        final answers = byHand();
        final playing = plays(controller);
        await pumpEventQueue();
        answers.starts[0].complete(started());
        final playback = await playing;
        final heard = heardOf(controller);
        final stopping = stops(controller);
        var hasStopped = false;
        unawaited(stopping.then((_) => hasStopped = true));
        await pumpEventQueue();
        answers.stop.complete([
          PreviewAnswerMessage(shown: null, released: const []),
        ]);
        await pumpEventQueue();
        // A refusal can have ended it as the stop came, and its status be on its way still.
        expect(heard, isEmpty);
        expect(hasStopped, isFalse);
        expect(controller.handle.playback.value, same(playback));
        answers.ends.single.complete([null]);
        await stopping;
        expect(heard, [null]);
      });
    }

    for (final (what, stops)
        in <
          (
            String,
            Future<PreviewShown?> Function(PreviewController, PreviewPlay),
          )
        >[
          ('a stop of whatever plays', (preview, _) => preview.stop()),
          ('its own stop', (_, play) => play.stop()),
        ]) {
      test('is none though a play that $what ended is answered after the '
          'stop', () async {
        final controller = await created();
        final answers = byHand();
        final heard = heardOf(controller);
        final late = plays(controller);
        final stopping = stops(controller, late);
        await pumpEventQueue();
        answers.stop.complete([
          PreviewAnswerMessage(shown: null, released: const []),
        ]);
        await stopping;
        answers.starts.single.complete(started());
        await late;
        expect(heard, isEmpty);
      });
    }

    test('is the newest of three, though the oldest is stopped by name before '
        'the start of the one between is answered', () async {
      final controller = await created();
      final answers = byHand();
      final [oldest, between, newest] = [
        for (var play = 0; play < 3; play++) plays(controller),
      ];
      await pumpEventQueue();
      answers.starts[2].complete(started());
      final playback = await newest;
      final stopping = oldest.stop();
      await pumpEventQueue();
      answers.stop.complete([
        PreviewAnswerMessage(shown: null, released: const []),
      ]);
      await stopping;
      answers.starts[1].complete(started());
      await between;
      expect(controller.handle.playback.value, same(playback));
    });

    test('is none where its end is answered in a way this version cannot '
        'read', () async {
      final controller = await created();
      host
        ..onPreviewPlay((_) => (startMicros: 1))
        ..handlers['awaitPlayEnd'] = (_) => 'no reply of the bridge';
      final heard = heardOf(controller);
      final playback = await plays(controller);
      await pumpEventQueue();
      expect(heard, [same(playback), null]);
    });

    test('is over by a stop, whatever refusal the status holds, which is of '
        'the preview and no play', () async {
      final controller = await created();
      host
        ..onPreviewPlay((_) => (startMicros: 1))
        ..onPreviewStop((_) {});
      final playback = await plays(controller);
      const refusal = PreviewStatus(
        PreviewState.ready,
        error: NotFoundException('1', message: 'not found: 1'),
      );
      // The picture drawn again at a new size was refused, and the play went on.
      await host.reportPreview(
        const PreviewReport(preview: 1, status: refusal, endsPlay: false),
      );
      await pumpEventQueue();
      expect(controller.handle.playback.value, same(playback));
      await playback.stop();
      expect(controller.handle.playback.value, isNull);
      expect(
        controller.handle.status.value.error,
        isA<NotFoundException>().having(
          (e) => e.message,
          'message',
          'not found: 1',
        ),
      );
    });

    test('is none where the native side holds the preview no more as the end '
        'is asked for', () async {
      final controller = await created();
      host
        ..onPreviewPlay((_) => (startMicros: 1))
        ..handlers['awaitPlayEnd'] = (_) => <Object?>[
          'unknown-preview',
          'no preview is held under id 1',
          null,
        ];
      final heard = heardOf(controller);
      final playback = await plays(controller);
      await pumpEventQueue();
      expect(heard, [same(playback), null]);
    });

    test('a play\'s own stop ends that play, started or not, and leaves one '
        'that took its place', () async {
      final controller = await created();
      final starting = Completer<void>();
      host
        ..onPreviewPlay((play) async {
          if (play.from == 2) {
            await starting.future;
          }
          return (startMicros: 1);
        })
        ..onPreviewStop((_) {});
      final playback = controller.handle.playback;
      final first = controller.play(source, from: 0, framesPerSecond: 30);
      expect((await first).from, 0);
      final last = await first.stop();
      expect(playback.value, isNull);
      expect(last?.source, same(first.source));
      // One that has not started never does, and is told of to nobody.
      final heard = heardOf(controller);
      final pending = controller.play(source, from: 2, framesPerSecond: 30);
      final refused = expectLater(
        pending,
        refusedAs<InternalErrorException>(
          'preview-play-ended: the play ended before its first frame was '
          'drawn: it was stopped',
        ),
      );
      await pending.stop();
      await refused;
      starting.complete();
      final older = await controller.play(source, from: 3, framesPerSecond: 30);
      final newer = controller.play(source, from: 4, framesPerSecond: 30);
      // Asked while the older one is what this side holds, and after the newer took its place.
      await older.stop();
      await pending.stop();
      expect(playback.value, same(await newer));
      expect(heard, [same(older), null, same(await newer)]);
      expect(host.previewStops, isEmpty);
      expect(
        [for (final play in host.previewPlayStops) play.from],
        [0, 2, 3, 2],
      );
    });
  });

  group('stop and the newest report', () {
    test('stop answers the last frame drawn, which becomes the report', () async {
      final controller = await created();
      host.onPreviewPlay((_) => (startMicros: 1));
      await controller.play(source, from: 0, framesPerSecond: 30);
      final token = host.callsOf('playPreview').single[1]! as int;
      await host.reportPreview(
        PreviewReport(preview: 1, shown: (seconds: 3, presentedMicros: 77)),
      );
      host.onPreviewStop((_) {});
      final last = await controller.stop();
      final [preview, stopped] = host.callsOf('stopPreview').single;
      expect(preview, 1);
      // Higher than the play's own: the native side reads which was asked first from the two.
      expect(stopped, greaterThan(token));
      expect(last!.source, same(source));
      expect(last.seconds, 3);
      expect(controller.handle.shown.value, last);
    });

    test('a stop answered after a play asked after it leaves that play\'s '
        'reports their source', () async {
      final controller = await created();
      final stopping = Completer<void>();
      host.onPreviewStop((_) => stopping.future);
      host.onPreviewPlay((_) => (startMicros: 1));
      final stopped = controller.stop();
      await pumpEventQueue();
      await controller.play(source, from: 0, framesPerSecond: 30);
      stopping.complete();
      await stopped;
      await host.reportPreview(
        PreviewReport(
          preview: 1,
          shown: (seconds: 0.5, presentedMicros: 500000),
        ),
      );
      expect(controller.handle.shown.value?.source, same(source));
    });

    test('a play refused for its numbers has nothing to stop, and its stop '
        'leaves what plays', () async {
      final controller = await created();
      host
        ..onPreviewPlay((_) => (startMicros: 1))
        ..onPreviewShown((_) {});
      final playback = await controller.play(
        source,
        from: 2,
        framesPerSecond: 30,
      );
      final refused = controller.play(source, from: 0, framesPerSecond: 0);
      await expectLater(refused, throwsA(isA<InvalidParamsException>()));
      expect((await refused.stop())?.seconds, 2);
      expect(controller.handle.playback.value, same(playback));
      expect(host.previewPlayStops, isEmpty);
    });

    test('a clock that is no preview\'s play has nothing to stop', () async {
      final clock = PreviewPlayback(
        source: source,
        startMicros: 1,
        from: 0,
        framesPerSecond: 30,
      );
      expect(await clock.stop(), isNull);
    });

    test('stop with nothing drawn answers null', () async {
      final controller = await created();
      host.onPreviewStop((_) {});
      expect(await controller.stop(), isNull);
    });

    test('the newest report is asked of the native side', () async {
      final controller = await created();
      host.onPreviewShow(
        (show) => (seconds: show.seconds, presentedMicros: 1000),
      );
      await controller.show(source, seconds: 1.5);
      await host.reportPreview(
        PreviewReport(preview: 1, shown: (seconds: 1.5, presentedMicros: 2000)),
      );
      host.onPreviewShown((_) {});
      final newest = await controller.currentShown();
      expect(host.previewShownCalls, [1]);
      expect(newest!.source, same(source));
      expect(newest.presentedMicros, 2000);
      expect(controller.handle.shown.value, newest);
    });
  });

  group('the order of what is asked', () {
    test('every request of a preview has a higher token than the one '
        'before', () async {
      final controller = await created();
      host
        ..onPreviewShow((_) => null)
        ..onPreviewPlay((_) => (startMicros: 1))
        ..onPreviewStop((_) {});
      await controller.show(source, seconds: 1);
      await controller.play(source, from: 0, framesPerSecond: 30);
      await controller.stop();
      await controller.show(source, seconds: 2);
      final tokens = [
        for (final (method, arguments) in host.calls)
          // A play's end is asked for by the number the play has.
          if (method != 'createPreview' && method != 'awaitPlayEnd')
            arguments[1]! as int,
      ];
      expect(tokens, hasLength(4));
      expect(tokens, orderedEquals([...tokens]..sort()));
      expect(tokens.toSet(), hasLength(4));
    });

    test('sizes are asked one at a time, in the order they were asked', () async {
      final controller = await created();
      final first = Completer<Size>();
      host.onPreviewSize((_) => first.future);
      final one = controller.setPixelSize(const Size(100, 100));
      final two = controller.setPixelSize(const Size(200, 200));
      await pumpEventQueue();
      // The second waits for the first to be answered, so the native side cannot take them the other way round.
      expect(host.previewSizes, hasLength(1));
      host.onPreviewSize(
        (size) => Size(size.width.toDouble(), size.height.toDouble()),
      );
      first.complete(const Size(100, 100));
      await Future.wait([one, two]);
      expect([for (final size in host.previewSizes) size.width], [100, 200]);
      expect(controller.handle.pixelSize.value, const Size(200, 200));
    });

    test('a size that fails does not hold the next one up', () async {
      final controller = await created();
      host.onPreviewSize((size) {
        if (size.width == 100) {
          throw InternalErrorException('no', message: 'no');
        }
        return const Size(200, 200);
      });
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
        host.onPreviewSize((_) => const Size(1080, 1920));
        await controller.setPixelSize(const Size(2160.2, 3839.7));
        final ask = host.previewSizes.single;
        expect(ask.preview, 1);
        expect((ask.width, ask.height), (2160, 3840));
        expect(controller.handle.pixelSize.value, const Size(1080, 1920));
      },
    );
  });

  group('setPixelSize of an answer of a wrong shape', () {
    test('is a typed error, and leaves the size in use as it was', () async {
      final controller = await created();
      // What a show is answered with crosses where a size should.
      host.handlers['sizePreview'] = (arguments) => [
        PreviewAnswerMessage(shown: null, released: const []),
      ];
      await expectLater(
        controller.setPixelSize(const Size(100, 100)),
        unreadAs('a preview call'),
      );
      expect(controller.handle.pixelSize.value, const Size(540, 960));
    });
  });

  test('every other call of a preview says so too of an answer of a wrong '
      'shape, one that carries nothing among them', () async {
    final controller = await created();
    host.onPreviewPlay((_) => (startMicros: 1));
    final playback = await controller.play(
      source,
      from: 0,
      framesPerSecond: 30,
    );
    for (final (method, call) in <(String, Future<Object?> Function())>[
      ('showPreview', () => controller.show(source, seconds: 1)),
      ('stopPlay', playback.stop),
      ('stopPreview', controller.stop),
      ('shownPreview', controller.currentShown),
      ('endPreview', controller.dispose),
    ]) {
      host.handlers[method] = (_) => 'no reply of the bridge';
      await expectLater(call(), unreadAs('a preview call'), reason: method);
    }
  });

  group('setPixelSize over the limit', () {
    test('is the typed refusal, and the size in use stays', () async {
      final controller = await created();
      const words =
          'a preview of 30000 x 17896 pixels is refused: no side may be '
          'over $maxPreviewSide pixels and no preview over '
          '$maxPreviewPixels pixels in all';
      host.onPreviewSize(
        (_) => throw InvalidParamsException(words, message: words),
      );
      await expectLater(
        controller.setPixelSize(const Size(30000, 17896)),
        refusedAs<InvalidParamsException>(words),
      );
      expect(controller.handle.pixelSize.value, const Size(540, 960));
      // The next size asked is not held up by the refusal.
      host.onPreviewSize((_) => const Size(270, 480));
      await controller.setPixelSize(const Size(270, 480));
      expect(controller.handle.pixelSize.value, const Size(270, 480));
    });
  });

  group('dispose', () {
    test('a listener that disposes as it hears the disposed status joins the '
        'dispose that told it, and the native side is asked once', () async {
      final controller = await created();
      host.onPreviewEnd((_) {});
      Future<void>? joined;
      controller.handle.status.addListener(() {
        if (controller.handle.status.value.state == PreviewState.disposed) {
          joined ??= controller.dispose();
        }
      });
      final Future<void> disposing = controller.dispose();
      expect(identical(joined, disposing), isTrue);
      await disposing;
      expect(host.previewEnds, [1]);
    });

    test('ends the preview natively, says so in the status with the feed that '
        'drew its last frame, and every later call is a typed failure that '
        'asks nothing', () async {
      final controller = await created();
      await host.reportPreview(
        const PreviewReport(
          preview: 1,
          status: PreviewStatus(PreviewState.ready, feed: PreviewFeed.gpu),
        ),
      );
      host.onPreviewEnd((_) {});
      await controller.dispose();
      expect(host.previewEnds, [1]);
      expect(
        controller.handle.status.value,
        const PreviewStatus(PreviewState.disposed, feed: PreviewFeed.gpu),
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
      host.onPreviewEnd((_) {});
      await controller.dispose();
      await controller.dispose();
      expect(host.previewEnds, hasLength(1));
    });

    test(
      'a dispose the native side refused fails with its refusal once, '
      'and a later dispose finds the preview disposed and asks nothing',
      () async {
        final controller = await created();
        const words = 'the engine could not let its preview go';
        host.onPreviewEnd(
          (_) => throw const GpuException(words, message: words),
        );
        await expectLater(controller.dispose(), refusedAs<GpuException>(words));
        expect(
          controller.handle.status.value,
          const PreviewStatus(PreviewState.disposed),
        );
        await expectLater(
          controller.show(source, seconds: 1),
          refusedAs<InternalErrorException>(
            'disposed: the preview has been disposed',
          ),
        );
        await controller.dispose();
        expect(host.previewEnds, [1]);
      },
    );

    test('a request the dispose overtook answers null, whatever the native '
        'side made of it', () async {
      final controller = await created();
      final asked = Completer<PreviewDrawn?>();
      host.onPreviewShow((_) => asked.future);
      final pending = controller.show(source, seconds: 1);
      await pumpEventQueue();
      host.onPreviewEnd((_) {});
      await controller.dispose();
      asked.complete((seconds: 1.0, presentedMicros: 1000));
      expect(await pending, isNull);
    });

    test('a stop, a newest report and a size the dispose overtook answer as '
        'if they had not been asked', () async {
      final controller = await created();
      final stops = Completer<void>();
      final showns = Completer<void>();
      final sizes = Completer<Size>();
      host.onPreviewStop((_) => stops.future);
      host.onPreviewShown((_) => showns.future);
      host.onPreviewSize((_) => sizes.future);
      final stopped = controller.stop();
      final newest = controller.currentShown();
      final sized = controller.setPixelSize(const Size(100, 100));
      await pumpEventQueue();
      host.onPreviewEnd((_) {});
      await controller.dispose();
      stops.complete();
      showns.complete();
      sizes.complete(const Size(100, 100));
      expect(await stopped, isNull);
      expect(await newest, isNull);
      await sized;
      expect(controller.handle.pixelSize.value, const Size(540, 960));
    });

    test('a frame and a size answered after it are nobody\'s', () async {
      final controller = await created();
      final frame = Completer<PreviewDrawn?>();
      final size = Completer<Size>();
      host.onPreviewShow((_) => frame.future);
      host.onPreviewSize((_) => size.future);
      final shown = controller.show(source, seconds: 1);
      final sized = controller.setPixelSize(const Size(100, 100));
      await pumpEventQueue();
      host.onPreviewEnd((_) {});
      await controller.dispose();
      frame.complete((seconds: 1.0, presentedMicros: 1000));
      size.complete(const Size(100, 100));
      expect(await shown, isNull);
      await sized;
      expect(controller.handle.shown.value, isNull);
      expect(controller.handle.pixelSize.value, const Size(540, 960));
    });

    test('nothing told after it changes what the handle holds', () async {
      final controller = await created();
      final asked = Completer<PreviewDrawn?>();
      host.onPreviewShow((_) => asked.future);
      final pending = controller.show(source, seconds: 1);
      await pumpEventQueue();
      final token = host.callsOf('showPreview').single[1]! as int;
      host.onPreviewEnd((_) {});
      await controller.dispose();
      // No real preview tells of one that has ended: its host has it no more and sends it
      // nothing; only the door can reach the Dart side of a preview already disposed of.
      await host.rawPreviewReport(
        event: _event(
          status: PreviewStatusMessage(state: PreviewStateMessage.ready),
          shown: _shown(token, drawn: 1),
          size: PreviewSizeMessage(width: 1, height: 1),
        ),
      );
      asked.complete((seconds: 1.0, presentedMicros: 1000));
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

/// A preview call's answer crossing raw `fields` under the answer's own codec tag: what the codec writes for a message
/// is its tag and then whatever its `encode` answers, so the fields can hold what no answer built here can.
final class _CrossedAnswer extends PreviewAnswerMessage {
  _CrossedAnswer(this._fields) : super(shown: null, released: const []);

  final List<Object?> _fields;

  @override
  Object encode() => _fields;
}
