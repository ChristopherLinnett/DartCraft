import 'dart:io';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/craft_engine.dart' show CraftBridge;
import 'package:dart_craft_example/main.dart';
import 'package:dart_craft_example/preview_box.dart';
import 'package:dart_craft_example/stand_in.dart';
import 'package:dart_craft_example/texture_check.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// The preview on a device, against the stand-in engine: a real texture, the real feed and its threads, and
/// Flutter's own `Texture` in a widget this test builds, read back as Flutter composited it.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const boundary = Key('preview');
  const tan = 0xD2B48C;
  const blue = 0x2D4BFF;

  late CraftEngine engine;
  final controllers = <PreviewController>[];

  setUp(() async => engine = await CraftEngine.start(standInNoun));

  tearDown(() async {
    for (final controller in controllers) {
      await controller.dispose();
    }
    controllers.clear();
    await engine.shutDown();
  });

  Future<PreviewController> preview(int width, int height) async {
    final controller = await PreviewController.create(
      engine,
      pixelSize: Size(width.toDouble(), height.toDouble()),
    );
    controllers.add(controller);
    return controller;
  }

  /// Lays the preview out pixel for pixel from the screen's top left corner, over [behind] when there is one,
  /// however large it is.
  Future<void> mount(
    WidgetTester tester,
    PreviewController controller, {
    Widget? behind,
  }) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: 0,
        minHeight: 0,
        maxWidth: double.infinity,
        maxHeight: double.infinity,
        child: RepaintBoundary(
          key: boundary,
          child: PreviewBox(handle: controller.handle, behind: behind),
        ),
      ),
    ),
  );

  /// What the screen shows of the preview once a frame put into the texture has had time to reach it: a frame
  /// is in the texture when its call answers, and Flutter takes it up a moment later, on its own thread.
  Future<Picture> shownIn(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 150));
    return readBack(
      tester.renderObject<RenderRepaintBoundary>(find.byKey(boundary)),
      tester.view.devicePixelRatio,
    );
  }

  /// What the texture should show: the stand-in's frame of [frameWidth] by [frameHeight] at [seconds], in the
  /// middle of a texture of [width] by [height].
  Picture expected({
    required int frameWidth,
    required int frameHeight,
    required double seconds,
    int? width,
    int? height,
    int Function(int x)? behind,
  }) => composited(
    frame: standInPicture(frameWidth, frameHeight, seconds),
    frameWidth: frameWidth,
    frameHeight: frameHeight,
    width: width ?? frameWidth,
    height: height ?? frameHeight,
    behind: behind,
  );

  Matcher isThePicture = isA<PictureDifference>()
      .having((off) => off.mean, 'mean', lessThan(0.01))
      .having((off) => off.greatest, 'greatest', lessThanOrEqualTo(2));

  testWidgets('a frame the stand-in drew shows in a Texture the app builds '
      'itself, alpha and all, and the handle says what fills it', (
    tester,
  ) async {
    final controller = await preview(270, 480);
    expect(controller.handle.feed, PreviewFeed.frame);
    expect(controller.handle.status.value.state, PreviewState.starting);
    final source = standInSource();
    final shown = await controller.show(source, seconds: 1.25);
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
    await tester.pump(const Duration(milliseconds: 50));
    expect(controller.handle.status.value.state, PreviewState.ready);
    expect(controller.handle.shown.value, shown);
    expect((await controller.currentShown())!.seconds, 1.25);
  });

  testWidgets(
    'with nothing behind it, the texture holds what the engine\'s own '
    'frame call answers for the same request at the size in use',
    (tester) async {
      final controller = await preview(270, 480);
      final source = standInSource(width: 1080, height: 1440);
      await controller.show(source, seconds: 1.5);
      await mount(tester, controller);
      final inUse = controller.handle.pixelSize.value;
      final frame = await standInFrameOf(
        engine,
        source,
        seconds: 1.5,
        width: inUse.width.round(),
        height: inUse.height.round(),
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
  );

  testWidgets('over tan, over tan and blue, and over black, the texture is the '
      'picture composited by arithmetic; a frame asked without its alpha is '
      'not', (tester) async {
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
      await controller.show(standInSource(), seconds: 2);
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
      await controller.show(
        standInSource(opaque: true, background: 0x203A8F),
        seconds: 2,
      );
      expect(
        difference(await shownIn(tester), over).mean,
        greaterThan(3),
        reason: '$name, without the alpha',
      );
    }
  });

  testWidgets('a size asked above the content settles at the content\'s own '
      'pixels, another aspect shows it centred between transparent bars, and '
      'a content that changes size moves the size in use behind one texture', (
    tester,
  ) async {
    final small = standInSource(width: 270, height: 480);
    final controller = await preview(1080, 1920);
    final textureId = controller.handle.textureId;
    await controller.show(small, seconds: 1);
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
    await controller.setPixelSize(const Size(400, 400));
    expect(controller.handle.pixelSize.value, const Size(400, 400));
    await tester.pump();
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
    await controller.setPixelSize(const Size(1200, 1200));
    final wide = standInSource(width: 480, height: 270);
    await controller.show(wide, seconds: 3);
    expect(controller.handle.pixelSize.value, const Size(480, 480));
    await tester.pump();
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
  });

  testWidgets('a new size reaches the next frame behind the same texture, at '
      'rest and while playing', (tester) async {
    final controller = await preview(270, 480);
    final textureId = controller.handle.textureId;
    final source = standInSource();
    await controller.show(source, seconds: 1);
    await mount(tester, controller);
    await controller.setPixelSize(const Size(135, 240));
    expect(controller.handle.pixelSize.value, const Size(135, 240));
    // At rest the last request is drawn again at the new size by itself.
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      difference(
        await shownIn(tester),
        expected(frameWidth: 135, frameHeight: 240, seconds: 1),
      ),
      isThePicture,
    );
    await controller.play(source, from: 0, framesPerSecond: 30);
    await controller.setPixelSize(const Size(270, 480));
    await tester.pump(const Duration(milliseconds: 300));
    final last = await controller.stop();
    expect(controller.handle.pixelSize.value, const Size(270, 480));
    expect(
      difference(
        await shownIn(tester),
        expected(frameWidth: 270, frameHeight: 480, seconds: last!.seconds),
      ),
      isThePicture,
    );
    expect(controller.handle.textureId, textureId);
  });

  testWidgets('requests made faster than frames are drawn coalesce to the '
      'newest', (tester) async {
    final controller = await preview(270, 480);
    // Each frame holds the engine for 40 ms, and twenty are asked at once.
    final source = standInSource(costMillis: 40);
    final answers = await Future.wait([
      for (var n = 0; n < 20; n++) controller.show(source, seconds: n / 10),
    ]);
    // The newest is always drawn, whatever became of the rest, and nothing older is drawn after something
    // newer: the native side tells the order they were asked in, on whichever of its threads each arrived.
    expect(answers.last!.seconds, 1.9);
    final drawn = answers.nonNulls.toList();
    expect(drawn.length, inInclusiveRange(1, 19));
    expect(
      [for (final shown in drawn) shown.presentedMicros],
      orderedEquals([for (final shown in drawn) shown.presentedMicros]..sort()),
    );
    await mount(tester, controller);
    final picture = await shownIn(tester);
    final [red, green, _, _] = pixelAt(picture, 135, 5);
    expect(standInSecondsOf(red: red, green: green), 1.9);
    // The statistics are told at most once a second, and once more when drawing stops.
    await tester.pump(const Duration(milliseconds: 1300));
    final stats = controller.handle.stats.value;
    expect(stats.drawn, drawn.length);
    expect(stats.replaced, 20 - drawn.length);
    expect(stats.late, 0);
  });

  testWidgets('a play is paced natively: it answers its clock once the first '
      'frame is in the texture, draws every frame, and stops with the last '
      'one', (tester) async {
    final controller = await preview(270, 480);
    final source = standInSource();
    final reports = <PreviewShown>[];
    controller.handle.shown.addListener(
      () => reports.add(controller.handle.shown.value!),
    );
    final playback = await controller.play(
      source,
      from: 1,
      framesPerSecond: 30,
    );
    expect(playback.source, same(source));
    expect(playback.from, 1);
    expect((await controller.currentShown())!.seconds, greaterThanOrEqualTo(1));
    await mount(tester, controller);
    await tester.pump(const Duration(seconds: 2));
    final last = await controller.stop();
    final drawnAtStop = (await controller.currentShown())!;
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
    expect(reports.every((report) => identical(report.source, source)), isTrue);
    // Nothing is drawn or told after the stop has answered.
    await tester.pump(const Duration(milliseconds: 300));
    expect(await controller.currentShown(), drawnAtStop);
    expect(controller.handle.shown.value, last);
    final picture = await shownIn(tester);
    final [red, green, _, _] = pixelAt(picture, 135, 5);
    expect(
      standInSecondsOf(red: red, green: green),
      closeTo(last.seconds, 0.0006),
    );
    await tester.pump(const Duration(milliseconds: 1100));
    expect(controller.handle.stats.value.drawn, greaterThan(30));
  });

  testWidgets('a play that does not report its frames leaves the report as it '
      'was until it is asked for', (tester) async {
    final controller = await preview(270, 480);
    final source = standInSource();
    final before = await controller.show(source, seconds: 4);
    await tester.pump(const Duration(milliseconds: 100));
    await controller.play(
      source,
      from: 0,
      framesPerSecond: 30,
      reportShown: false,
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(controller.handle.shown.value, before);
    expect((await controller.stop())!.seconds, lessThan(4));
  });

  testWidgets('a request the engine refuses is a typed failure and leaves the '
      'status as it was, and the next one draws', (tester) async {
    final controller = await preview(270, 480);
    await controller.show(standInSource(), seconds: 1);
    await tester.pump(const Duration(milliseconds: 100));
    await expectLater(
      controller.show(
        standInSource(fail: {'kind': 'notFound', 'detail': 'no composition'}),
        seconds: 1,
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
      controller.play(
        standInSource(fail: {'kind': 'notFound', 'detail': 'no composition'}),
        from: 0,
        framesPerSecond: 30,
      ),
      throwsA(isA<NotFoundException>()),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.handle.status.value.state, PreviewState.ready);
    expect((await controller.show(standInSource(), seconds: 2))!.seconds, 2);
  });

  testWidgets('a play whose engine refuses its fifth frame ends, and the '
      'status says why until the next frame is drawn', (tester) async {
    final controller = await preview(270, 480);
    final status = controller.handle.status;
    await controller.play(
      standInSource(
        fail: {'kind': 'notFound', 'detail': 'the layer is gone'},
        failAfter: 4,
      ),
      from: 0,
      framesPerSecond: 30,
    );
    // The reports are told as they come: the refusal is the second status, after the first frame's ready.
    for (var wait = 0; status.value.error == null && wait < 100; wait++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(status.value.state, PreviewState.ready);
    expect(
      status.value.error,
      isA<NotFoundException>().having(
        (error) => error.detail,
        'detail',
        'the layer is gone',
      ),
    );
    final lastDrawn = controller.handle.stats.value.drawn;
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.handle.stats.value.drawn, lastDrawn);
    await controller.show(standInSource(), seconds: 2);
    for (var wait = 0; status.value.error != null && wait < 100; wait++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(status.value, const PreviewStatus(PreviewState.ready));
  });

  testWidgets(
    'a preview\'s frames are asked of the engine from IO workers',
    (tester) async {
      final controller = await preview(270, 480);
      await controller.show(standInSource(), seconds: 1);
      final threads =
          (await engine.request('threads', {}))! as Map<String, Object?>;
      // The thread the engine was made on, and each call of it entered on: the `recovery` its start reads, the
      // preview's request and frame, and this one.
      expect(threads['seen'], hasLength(5));
      expect(threads['offIo'], isEmpty);
    },
    // Swift runs an async call of an engine off every actor whoever makes it, so where a frame was asked says
    // nothing there; the Swift tests hold what the host does with a preview's calls.
    skip: !Platform.isAndroid,
  );

  testWidgets('two previews of one engine each hold their own picture', (
    tester,
  ) async {
    final first = await preview(270, 480);
    final second = await preview(135, 240);
    expect(second.handle.textureId, isNot(first.handle.textureId));
    await first.show(standInSource(), seconds: 1);
    await second.show(standInSource(), seconds: 2);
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
  });

  testWidgets('dispose at any moment ends the preview: with a frame being '
      'drawn, and during a play', (tester) async {
    final drawing = await preview(270, 480);
    final pending = drawing.show(standInSource(costMillis: 200), seconds: 1);
    await drawing.dispose();
    expect(await pending, isNull);
    expect(drawing.handle.status.value.state, PreviewState.disposed);
    await expectLater(
      drawing.show(standInSource(), seconds: 1),
      throwsA(isA<InternalErrorException>()),
    );

    final playing = await preview(270, 480);
    await playing.play(standInSource(), from: 0, framesPerSecond: 60);
    await mount(tester, playing);
    await tester.pump(const Duration(milliseconds: 200));
    await playing.dispose();
    // The texture is gone from the registry; the widget that still names it draws nothing and nothing crashes.
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('an engine that ends takes its previews with it', (tester) async {
    final other = await CraftEngine.start(standInNoun);
    final controller = await PreviewController.create(
      other,
      pixelSize: const Size(270, 480),
    );
    controllers.add(controller);
    await controller.show(standInSource(), seconds: 1);
    await other.shutDown();
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.handle.status.value.state, PreviewState.unavailable);
    await expectLater(
      controller.show(standInSource(), seconds: 1),
      throwsA(
        isA<InternalErrorException>().having(
          (error) => error.message,
          'message',
          startsWith('not-started'),
        ),
      ),
    );
  });

  testWidgets('the first preview a new Dart isolate asks for ends every '
      'preview of the isolate before, a second one ends nothing, and the new '
      'preview draws', (tester) async {
    final earlier = await preview(270, 480);
    await earlier.play(standInSource(), from: 0, framesPerSecond: 30);
    // A bridge with a session of its own is what a Dart that restarted is to the native side.
    final restarted = CraftBridge(session: 1);
    final found = (await restarted.runningEngines()).last;
    final first = await PreviewController.create(
      found,
      pixelSize: const Size(270, 480),
    );
    await expectLater(
      earlier.currentShown(),
      throwsA(
        isA<InternalErrorException>().having(
          (error) => error.message,
          'message',
          startsWith('unknown-preview'),
        ),
      ),
    );
    final second = await PreviewController.create(
      found,
      pixelSize: const Size(135, 240),
    );
    expect((await first.show(standInSource(), seconds: 1))!.seconds, 1);
    expect((await second.show(standInSource(), seconds: 2))!.seconds, 2);
    await mount(tester, first);
    expect(
      difference(
        await shownIn(tester),
        expected(frameWidth: 270, frameHeight: 480, seconds: 1),
      ),
      isThePicture,
    );
    await first.dispose();
    await second.dispose();
    // The earlier isolate's controller was ended natively; its own dispose finds nothing to end.
    controllers.remove(earlier);
    await expectLater(
      earlier.dispose(),
      throwsA(isA<InternalErrorException>()),
    );
  });
}
