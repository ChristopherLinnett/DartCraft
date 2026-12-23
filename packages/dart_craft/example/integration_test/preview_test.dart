import 'dart:io';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/craft_engine.dart' show CraftBridge;
import 'package:dart_craft_example/stand_in.dart';
import 'package:dart_craft_example/texture_check.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';

import 'preview_rig.dart';
import 'stand_in_engine.dart';

/// The preview on a device, against the stand-in engine: a real texture, the real feed and its threads, and
/// Flutter's own `Texture` in a widget this test builds, read back as Flutter composited it.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const tan = 0xD2B48C;
  const blue = 0x2D4BFF;

  final rig = PreviewRig()..useHooks();
  final preview = rig.preview;
  final mount = rig.mount;
  final shownIn = rig.shownIn;
  final expected = rig.expected;
  final isThePicture = PreviewRig.isThePicture;

  boundedTestWidgets(
    'a frame the stand-in drew shows in a Texture the app builds '
    'itself, alpha and all, and the handle says what fills it',
    (tester) async {
      final controller = await preview(270, 480);
      expect(controller.handle.feed, PreviewFeed.frame);
      expect(controller.handle.status.value.state, PreviewState.starting);
      final source = standInSource();
      final shown = await answered(
        controller.show(source, seconds: 1.25),
        'the first frame, the one showing 1.25 seconds',
      );
      expect(shown!.source, same(source));
      expect(shown.seconds, 1.25);
      expect(controller.handle.pixelSize.value, const Size(270, 480));
      await mount(tester, controller);
      final picture = await shownIn(tester);
      expect(
        difference(
          picture,
          expected(frameWidth: 270, frameHeight: 480, seconds: 1.25),
        ),
        isThePicture,
      );
      // The top rows say the time drawn, and a block keeps its own alpha.
      final [red, green, _, _] = pixelAt(picture, 135, 5);
      expect(standInSecondsOf(red: red, green: green), 1.25);
      expect(pixelAt(picture, 67, 120), [128, 0, 0, 128]);
      expect(pixelAt(picture, 2, 240), [0, 0, 0, 0]);
      await pumpFrame(
        tester,
        'a frame after the shown one, which changes nothing',
        after: const Duration(milliseconds: 50),
      );
      expect(controller.handle.status.value.state, PreviewState.ready);
      expect(controller.handle.shown.value, shown);
      expect(
        (await answered(
          controller.currentShown(),
          'the texture\'s own first shown frame',
        ))!.seconds,
        1.25,
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'with nothing behind it, the texture holds what the engine\'s own '
    'frame call answers for the same request at the size in use',
    (tester) async {
      final controller = await preview(270, 480);
      final source = standInSource(width: 1080, height: 1440);
      await answered(
        controller.show(source, seconds: 1.5),
        'the frame showing 1.5 seconds behind nothing',
      );
      await mount(tester, controller);
      final inUse = controller.handle.pixelSize.value;
      final frame = await answered(
        standInFrameOf(
          rig.engine,
          source,
          seconds: 1.5,
          width: inUse.width.round(),
          height: inUse.height.round(),
        ),
        'the frame asked directly of the stand-in at the size in use',
      );
      // Fitted inside the size in use, centred, with transparent bars above and below.
      expect((frame.width, frame.height, frame.rowBytes), (270, 360, 270 * 4));
      final off = difference(
        await shownIn(tester),
        composited(
          frame: frame.bytes,
          frameWidth: frame.width,
          frameHeight: frame.height,
          width: 270,
          height: 480,
        ),
      );
      // Pixel for pixel: the frame is put into the texture at its own size, so no level of any pixel may move.
      expect((off.mean, off.greatest), (0, 0));
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'over tan, over tan and blue, and over black, the texture is the '
    'picture composited by arithmetic; a frame asked without its alpha is '
    'not',
    (tester) async {
      final controller = await preview(270, 480);
      final backgrounds = <String, (Widget, int Function(int))>{
        'tan': (const ColoredBox(color: Color(0xFF000000 | tan)), (x) => tan),
        'tan and blue': (
          const Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: ColoredBox(color: Color(0xFF000000 | tan))),
              Expanded(child: ColoredBox(color: Color(0xFF000000 | blue))),
            ],
          ),
          (x) => x < 135 ? tan : blue,
        ),
        'black': (const ColoredBox(color: Color(0xFF000000)), (x) => 0),
      };
      for (final MapEntry(key: name, value: (behind, colourAt))
          in backgrounds.entries) {
        await answered(
          controller.show(standInSource(), seconds: 2),
          'the frame showing 2 seconds behind $name',
        );
        await mount(tester, controller, behind: behind);
        final over = expected(
          frameWidth: 270,
          frameHeight: 480,
          seconds: 2,
          behind: colourAt,
        );
        expect(
          difference(await shownIn(tester), over),
          isThePicture,
          reason: name,
        );
        // The same request without `transparent`: the engine's own background is in the frame, and the app's
        // colour no longer shows through it.
        await answered(
          controller.show(
            standInSource(opaque: true, background: 0x203A8F),
            seconds: 2,
          ),
          'the opaque frame showing 2 seconds behind $name',
        );
        expect(
          difference(await shownIn(tester), over).mean,
          greaterThan(3),
          reason: '$name, without the alpha',
        );
      }
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a size asked above the content settles at the content\'s own '
    'pixels, another aspect shows it centred between transparent bars, and '
    'a content that changes size moves the size in use behind one texture',
    (tester) async {
      final small = standInSource(width: 270, height: 480);
      final controller = await preview(1080, 1920);
      final textureId = controller.handle.textureId;
      await answered(
        controller.show(small, seconds: 1),
        'the small content\'s frame showing 1 second',
      );
      expect(controller.handle.pixelSize.value, const Size(270, 480));
      await mount(tester, controller);
      expect(
        difference(
          await shownIn(tester),
          expected(frameWidth: 270, frameHeight: 480, seconds: 1),
        ),
        isThePicture,
      );

      // Wider than the content: the height limits the fit, and the bars are at the sides.
      await answered(
        controller.setPixelSize(const Size(400, 400)),
        'the size in use restated as 400 by 400 pixels',
      );
      expect(controller.handle.pixelSize.value, const Size(400, 400));
      await pumpFrame(
        tester,
        'the frame that lays out the preview at its new size',
      );
      final barred = await shownIn(tester);
      expect(
        difference(
          barred,
          expected(
            frameWidth: 225,
            frameHeight: 400,
            seconds: 1,
            width: 400,
            height: 400,
          ),
        ),
        isThePicture,
      );
      expect(pixelAt(barred, 40, 200), [0, 0, 0, 0]);
      expect(pixelAt(barred, 360, 200), [0, 0, 0, 0]);

      // Asked far above a content that is itself wider than tall: the width limits the fit.
      await answered(
        controller.setPixelSize(const Size(1200, 1200)),
        'the size in use restated as 1200 by 1200 pixels',
      );
      final wide = standInSource(width: 480, height: 270);
      await answered(
        controller.show(wide, seconds: 3),
        'the wider content\'s frame showing 3 seconds',
      );
      expect(controller.handle.pixelSize.value, const Size(480, 480));
      await pumpFrame(tester, 'the frame that lays out the wider content');
      final moved = await shownIn(tester);
      expect(
        difference(
          moved,
          expected(
            frameWidth: 480,
            frameHeight: 270,
            seconds: 3,
            width: 480,
            height: 480,
          ),
        ),
        isThePicture,
      );
      // Nothing of the taller picture is left above or below the wider one.
      expect(pixelAt(moved, 240, 20), [0, 0, 0, 0]);
      expect(pixelAt(moved, 240, 460), [0, 0, 0, 0]);
      expect(controller.handle.textureId, textureId);
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a new size reaches the next frame behind the same texture, at '
    'rest and while playing',
    (tester) async {
      final controller = await preview(270, 480);
      final textureId = controller.handle.textureId;
      final source = standInSource();
      await answered(
        controller.show(source, seconds: 1),
        'the frame showing 1 second at the texture\'s first size',
      );
      await mount(tester, controller);
      await answered(
        controller.setPixelSize(const Size(135, 240)),
        'the size in use halved behind the same texture',
      );
      expect(controller.handle.pixelSize.value, const Size(135, 240));
      // At rest the last request is drawn again at the new size by itself.
      await pumpFrame(
        tester,
        'the frame at rest after the new size, which draws the last request again',
        after: const Duration(milliseconds: 300),
      );
      expect(
        difference(
          await shownIn(tester),
          expected(frameWidth: 135, frameHeight: 240, seconds: 1),
        ),
        isThePicture,
      );
      await answered(
        controller.play(source, from: 0, framesPerSecond: 30),
        'the play asked at the texture\'s halved size',
      );
      await answered(
        controller.setPixelSize(const Size(270, 480)),
        'the size in use put back to 270 by 480 pixels mid-play',
      );
      await pumpFrame(
        tester,
        'the frames of the play at the size put back',
        after: const Duration(milliseconds: 300),
      );
      final last = await answered(
        controller.stop(),
        'the play\'s last frame, held by the stop',
      );
      expect(controller.handle.pixelSize.value, const Size(270, 480));
      expect(
        difference(
          await shownIn(tester),
          expected(frameWidth: 270, frameHeight: 480, seconds: last!.seconds),
        ),
        isThePicture,
      );
      expect(controller.handle.textureId, textureId);
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'requests made faster than frames are drawn coalesce to the '
    'newest',
    (tester) async {
      final controller = await preview(270, 480);
      // Each frame holds the engine for 40 ms, and twenty are asked at once.
      final source = standInSource(costMillis: 40);
      final answers = await Future.wait([
        for (var n = 0; n < 20; n++)
          answered(
            controller.show(source, seconds: n / 10),
            'show number $n of the twenty asked at once',
          ),
      ]);
      // The newest is always drawn, whatever became of the rest, and nothing older is drawn after something
      // newer: the native side tells the order they were asked in, on whichever of its threads each arrived.
      expect(answers.last!.seconds, 1.9);
      final drawn = answers.nonNulls.toList();
      expect(drawn.length, inInclusiveRange(1, 19));
      expect(
        [for (final shown in drawn) shown.presentedMicros],
        orderedEquals(
          [for (final shown in drawn) shown.presentedMicros]..sort(),
        ),
      );
      await mount(tester, controller);
      final picture = await shownIn(tester);
      final [red, green, _, _] = pixelAt(picture, 135, 5);
      expect(standInSecondsOf(red: red, green: green), 1.9);
      // The statistics are told at most once a second, and once more when drawing stops.
      await pumpFrame(
        tester,
        'the frames over which the statistics are told',
        after: const Duration(milliseconds: 1300),
      );
      final stats = controller.handle.stats.value;
      expect(stats.drawn, drawn.length);
      expect(stats.replaced, 20 - drawn.length);
      expect(stats.late, 0);
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a play\'s own stop ends that play, started or not, and no other',
    (tester) async {
      final controller = await preview(270, 480);
      final source = standInSource();
      final playback = controller.handle.playback;
      PreviewPlay plays(double from) =>
          controller.play(source, from: from, framesPerSecond: 30);
      final older = plays(1);
      await answered(older, 'the older play asked from 1 second');
      final newer = await answered(
        plays(2),
        'the newer play asked from 2 seconds',
      );
      await answered(older.stop(), 'the stop of the play that is over');
      // An end of the newer one would have been told by then.
      await pumpFrame(
        tester,
        'the frames of the newer play after the older one\'s stop',
        after: const Duration(milliseconds: 300),
      );
      expect(playback.value, same(newer));
      final last = await answered(
        newer.stop(),
        'the newer play\'s last frame, held by its own stop',
      );
      expect(last!.seconds, greaterThanOrEqualTo(2));
      expect(playback.value, isNull);
      final pending = plays(3);
      // It starts where its first frame was being drawn as the stop came, and is refused otherwise.
      final [outcome, _] = await answered(
        Future.wait(<Future<Object?>>[
          pending.then<Object>(
            (playback) => playback,
            onError: (Object refusal) => refusal,
          ),
          pending.stop(),
        ]),
        'a play and the stop asked with it',
      );
      expect(
        outcome,
        anyOf(isA<PreviewPlayback>(), isA<InternalErrorException>()),
      );
      expect(playback.value, isNull);
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a play is paced natively: it answers its clock once the first '
    'frame is in the texture, draws every frame, and stops with the last '
    'one',
    (tester) async {
      final controller = await preview(270, 480);
      final source = standInSource();
      final reports = <PreviewShown>[];
      controller.handle.shown.addListener(
        () => reports.add(controller.handle.shown.value!),
      );
      final playback = await answered(
        controller.play(source, from: 1, framesPerSecond: 30),
        'the play asked from 1 second at thirty frames a second',
      );
      expect(playback.source, same(source));
      expect(playback.from, 1);
      expect(
        (await answered(
          controller.currentShown(),
          'the frame the play had reached by then',
        ))!.seconds,
        greaterThanOrEqualTo(1),
      );
      await mount(tester, controller);
      await pumpFrame(
        tester,
        'two seconds of the play\'s frames on the screen',
        after: const Duration(seconds: 2),
      );
      final last = await answered(
        controller.stop(),
        'the play\'s last frame, held by the stop after two seconds',
      );
      expect(controller.handle.playback.value, isNull);
      final drawnAtStop = await answered(
        controller.currentShown(),
        'the frame shown when the stop answered',
      );
      expect(last, drawnAtStop);
      // Two seconds at thirty frames a second, less what a busy machine's emulator drops.
      expect(last!.seconds, greaterThan(2));
      expect(last.seconds, lessThan(3.6));
      // Each time lands on its frame, and the clock answers the frame the pacer chose for the moment it was put.
      expect(
        (last.seconds * 30 - (last.seconds * 30).round()).abs(),
        lessThan(1e-9),
      );
      expect(
        playback.timeAt(last.presentedMicros),
        inInclusiveRange(last.seconds, last.seconds + 0.5),
      );
      expect(reports, isNotEmpty);
      expect(
        reports.every((report) => identical(report.source, source)),
        isTrue,
      );
      // Nothing is drawn or told after the stop has answered.
      await pumpFrame(
        tester,
        'the frames after the stop, in which nothing is drawn or told',
        after: const Duration(milliseconds: 300),
      );
      expect(
        await answered(
          controller.currentShown(),
          'the shown frame after the stop, which must not have moved',
        ),
        drawnAtStop,
      );
      expect(controller.handle.shown.value, last);
      final picture = await shownIn(tester);
      final [red, green, _, _] = pixelAt(picture, 135, 5);
      expect(
        standInSecondsOf(red: red, green: green),
        closeTo(last.seconds, 0.0006),
      );
      await pumpFrame(
        tester,
        'a second of the play\'s frames',
        after: const Duration(milliseconds: 1100),
      );
      expect(controller.handle.stats.value.drawn, greaterThan(30));
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a play that does not report its frames leaves the report as it '
    'was until it is asked for',
    (tester) async {
      final controller = await preview(270, 480);
      final source = standInSource();
      final before = await answered(
        controller.show(source, seconds: 4),
        'the frame showing 4 seconds the unreported play starts from',
      );
      await pumpFrame(
        tester,
        'the frame of the shown frame the unreported play starts from',
        after: const Duration(milliseconds: 100),
      );
      await answered(
        controller.play(
          source,
          from: 0,
          framesPerSecond: 30,
          reportShown: false,
        ),
        'the play that reports nothing',
      );
      await pumpFrame(
        tester,
        'the frames of the play that reports nothing',
        after: const Duration(milliseconds: 500),
      );
      expect(controller.handle.shown.value, before);
      expect(
        (await answered(
          controller.stop(),
          'the unreported play\'s last frame, held by the stop',
        ))!.seconds,
        lessThan(4),
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a request the engine refuses is a typed failure and leaves the '
    'status as it was, and the next one draws',
    (tester) async {
      final controller = await preview(270, 480);
      await answered(
        controller.show(standInSource(), seconds: 1),
        'the drawn frame before the refusals',
      );
      await pumpFrame(
        tester,
        'the frame of the drawn frame before the refusals',
        after: const Duration(milliseconds: 100),
      );
      await expectLater(
        answered(
          controller.show(
            standInSource(
              fail: {'kind': 'notFound', 'detail': 'no composition'},
            ),
            seconds: 1,
          ),
          'the show the engine is to refuse as no composition',
        ),
        throwsA(
          isA<NotFoundException>().having(
            (error) => error.detail,
            'detail',
            'no composition',
          ),
        ),
      );
      await expectLater(
        answered(
          controller.play(
            standInSource(
              fail: {'kind': 'notFound', 'detail': 'no composition'},
            ),
            from: 0,
            framesPerSecond: 30,
          ),
          'the play the engine is to refuse as no composition',
        ),
        throwsA(isA<NotFoundException>()),
      );
      await pumpFrame(
        tester,
        'the frame after the refusals, which change nothing',
        after: const Duration(milliseconds: 100),
      );
      expect(controller.handle.status.value.state, PreviewState.ready);
      expect(
        (await answered(
          controller.show(standInSource(), seconds: 2),
          'the next show after the refusals, which draws',
        ))!.seconds,
        2,
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a play whose engine refuses its fifth frame ends, and the '
    'status says why until the next frame is drawn',
    (tester) async {
      final controller = await preview(270, 480);
      final status = controller.handle.status;
      final heard = <PreviewPlayback?>[];
      controller.handle.playback.addListener(
        () => heard.add(controller.handle.playback.value),
      );
      final playback = await answered(
        controller.play(
          standInSource(
            fail: {'kind': 'notFound', 'detail': 'the layer is gone'},
            failAfter: 4,
          ),
          from: 0,
          framesPerSecond: 30,
        ),
        'the play whose fifth frame the engine is to refuse',
      );
      // The reports are told as they come: the refusal is the second status, after the first frame's ready.
      await pumpUntil(
        tester,
        () => status.value.error != null,
        'the refusal of the play\'s fifth frame, told as the preview\'s status',
        standsAt: () => status.value,
        every: const Duration(milliseconds: 50),
      );
      expect(status.value.state, PreviewState.ready);
      expect(
        status.value.error,
        isA<NotFoundException>().having(
          (error) => error.detail,
          'detail',
          'the layer is gone',
        ),
      );
      await pumpUntil(
        tester,
        () => controller.handle.playback.value == null,
        'the end of the refused play, told as the play under way',
        standsAt: () => controller.handle.playback.value,
        every: const Duration(milliseconds: 50),
      );
      expect(heard, [same(playback), null]);
      final lastDrawn = controller.handle.stats.value.drawn;
      await pumpFrame(
        tester,
        'the frames after the refused play ended, in which nothing is drawn',
        after: const Duration(milliseconds: 300),
      );
      expect(controller.handle.stats.value.drawn, lastDrawn);
      await answered(
        controller.show(standInSource(), seconds: 2),
        'the show that clears the refused play\'s error',
      );
      await pumpUntil(
        tester,
        () => status.value.error == null,
        'the refused play\'s error, cleared by the next frame drawn',
        standsAt: () => status.value,
        every: const Duration(milliseconds: 50),
      );
      expect(
        status.value,
        const PreviewStatus(PreviewState.ready, feed: PreviewFeed.frame),
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'the status of a play a GPU refusal ended carries the refusal\'s reason',
    (tester) async {
      final controller = await preview(270, 480);
      final status = controller.handle.status;
      await answered(
        controller.play(
          standInSource(
            fail: {'kind': 'gpu', 'reason': GpuRefusal.noSurface.word},
            failAfter: 1,
          ),
          from: 0,
          framesPerSecond: 30,
        ),
        'the play whose second frame the engine is to refuse',
      );
      await pumpUntil(
        tester,
        () => status.value.error != null,
        'the GPU refusal of the play\'s second frame, told as the preview\'s '
        'status',
        standsAt: () => status.value,
        every: const Duration(milliseconds: 50),
      );
      expect(
        status.value.error,
        isA<GpuException>().having(
          (error) => error.reason,
          'reason',
          GpuRefusal.noSurface,
        ),
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a preview\'s frames are asked of the engine from IO workers',
    (tester) async {
      final controller = await preview(270, 480);
      await answered(
        controller.show(standInSource(), seconds: 1),
        'the frame showing 1 second',
      );
      final threads =
          (await answered(
                rig.engine.request('threads', {}),
                'the answer of which threads the engine was used on',
              ))!
              as Map<String, Object?>;
      // The thread the engine was made on, and each call of it entered on: the `recovery` its start reads, the
      // preview's request and frame, and this one.
      expect(threads['seen'], hasLength(5));
      expect(threads['offIo'], isEmpty);
    },
    // Swift runs an async call of an engine off every actor whoever makes it, so where a frame was asked says
    // nothing there; the Swift tests hold what the host does with a preview's calls.
    skip: !Platform.isAndroid,
    timeout: testLimit,
  );

  boundedTestWidgets('two previews of one engine each hold their own picture', (
    tester,
  ) async {
    final first = await preview(270, 480);
    final second = await preview(135, 240);
    expect(second.handle.textureId, isNot(first.handle.textureId));
    await answered(
      first.show(standInSource(), seconds: 1),
      'the first preview\'s own frame',
    );
    await answered(
      second.show(standInSource(), seconds: 2),
      'the second preview\'s own frame',
    );
    await mount(tester, first);
    expect(
      difference(
        await shownIn(tester),
        expected(frameWidth: 270, frameHeight: 480, seconds: 1),
      ),
      isThePicture,
    );
    await mount(tester, second);
    expect(
      difference(
        await shownIn(tester),
        expected(frameWidth: 135, frameHeight: 240, seconds: 2),
      ),
      isThePicture,
    );
  }, timeout: testLimit);

  boundedTestWidgets(
    'dispose at any moment ends the preview: with a frame being '
    'drawn, and during a play',
    (tester) async {
      final drawing = await preview(270, 480);
      // The slow show is asked first and the dispose while it draws, both joined as they are made.
      final shownAndEnded = await Future.wait(<Future<Object?>>[
        answered(
          drawing.show(standInSource(costMillis: 200), seconds: 1),
          'the slow show, which the dispose answers with nothing',
        ),
        answered(
          drawing.dispose(),
          'the end of the preview taken while its frame was being drawn',
        ),
      ]);
      expect(shownAndEnded.first, isNull);
      expect(drawing.handle.status.value.state, PreviewState.disposed);
      await expectLater(
        answered(
          drawing.show(standInSource(), seconds: 1),
          'a show on the ended preview',
        ),
        throwsA(isA<InternalErrorException>()),
      );

      final playing = await preview(270, 480);
      await answered(
        playing.play(standInSource(), from: 0, framesPerSecond: 60),
        'the play asked before the preview is ended mid-run',
      );
      await mount(tester, playing);
      await pumpFrame(
        tester,
        'the frames of the play before the preview is ended',
        after: const Duration(milliseconds: 200),
      );
      await answered(
        playing.dispose(),
        'the end of the preview taken during a play',
      );
      // The texture is gone from the registry; the widget that still names it draws nothing and nothing crashes.
      await pumpFrame(
        tester,
        'the frames after the preview ended, which draw nothing',
        after: const Duration(milliseconds: 300),
      );
      expect(tester.takeException(), isNull);
    },
    timeout: testLimit,
  );

  boundedTestWidgets('an engine that ends takes its previews with it', (
    tester,
  ) async {
    final (other, shutOther) = await startStandIn(
      'the second stand-in engine\'s start',
    );
    final dispose = endsOnce((PreviewController late) => late.dispose());
    final controller = await made(
      PreviewController.create(other, pixelSize: const Size(270, 480)),
      'the making of the preview of the engine that will end',
      end: dispose,
    );
    rig.controllers.add(controller);
    await answered(
      controller.show(standInSource(), seconds: 1),
      'the frame drawn before the engine ends',
    );
    await answered(shutOther(other), 'the end of the second engine');
    await pumpFrame(
      tester,
      'the frames after the engine ended',
      after: const Duration(milliseconds: 200),
    );
    expect(controller.handle.status.value.state, PreviewState.unavailable);
    await expectLater(
      answered(
        controller.show(standInSource(), seconds: 1),
        'a show on a preview whose engine ended',
      ),
      throwsA(
        isA<InternalErrorException>().having(
          (error) => error.message,
          'message',
          startsWith('not-started'),
        ),
      ),
    );
  }, timeout: testLimit);

  boundedTestWidgets('the first preview a new Dart isolate asks for ends every '
      'preview of the isolate before, a second one ends nothing, and the new '
      'preview draws', (tester) async {
    final earlier = await preview(270, 480);
    await answered(
      earlier.play(standInSource(), from: 0, framesPerSecond: 30),
      'the earlier preview\'s play, before the new isolate asks',
    );
    // A bridge with a session of its own is what a Dart that restarted is to the native side.
    final restarted = CraftBridge(session: 1);
    final found = await answered(
      restarted.runningEngines(),
      'the engines this Flutter process found running',
    ).then((found) => found.last);
    final disposeFirst = endsOnce((PreviewController late) => late.dispose());
    final first = await made(
      PreviewController.create(found, pixelSize: const Size(270, 480)),
      'the new isolate\'s first preview, which ends every preview before',
      end: disposeFirst,
    );
    await expectLater(
      answered(
        earlier.currentShown(),
        'the earlier preview, which the new isolate ended natively',
      ),
      throwsA(
        isA<InternalErrorException>().having(
          (error) => error.message,
          'message',
          startsWith('unknown-preview'),
        ),
      ),
    );
    final disposeSecond = endsOnce((PreviewController late) => late.dispose());
    final second = await made(
      PreviewController.create(found, pixelSize: const Size(135, 240)),
      'the new isolate\'s second preview, which ends nothing',
      end: disposeSecond,
    );
    expect(
      (await answered(
        first.show(standInSource(), seconds: 1),
        'the new isolate\'s first preview drawing',
      ))!.seconds,
      1,
    );
    expect(
      (await answered(
        second.show(standInSource(), seconds: 2),
        'the new isolate\'s second preview drawing',
      ))!.seconds,
      2,
    );
    await mount(tester, first);
    expect(
      difference(
        await shownIn(tester),
        expected(frameWidth: 270, frameHeight: 480, seconds: 1),
      ),
      isThePicture,
    );
    await answered(
      disposeFirst(first),
      'the end of the new isolate\'s first preview',
    );
    await answered(
      disposeSecond(second),
      'the end of the new isolate\'s second preview',
    );
    // The earlier isolate's controller was ended natively; its own dispose finds nothing to end.
    rig.controllers.remove(earlier);
    await expectLater(
      answered(
        earlier.dispose(),
        'the earlier preview\'s own end, which found nothing to end',
      ),
      throwsA(isA<InternalErrorException>()),
    );
  }, timeout: testLimit);
}
