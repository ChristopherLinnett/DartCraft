import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/main.dart';
import 'package:dart_craft_example/preview_box.dart';
import 'package:dart_craft_example/stand_in.dart';
import 'package:dart_craft_example/texture_check.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

/// What the preview's integration tests share: an engine for each test, the previews made of it, and the way a
/// preview's texture is laid out, read back as Flutter composited it, and compared with what it should hold.
class PreviewRig {
  /// The key of the boundary the texture is read back from.
  static const boundary = Key('preview');

  /// Within one level of 8-bit arithmetic, which is Flutter's blend and not the feed's.
  static final Matcher isThePicture = isA<PictureDifference>()
      .having((off) => off.mean, 'mean', lessThan(0.01))
      .having((off) => off.greatest, 'greatest', lessThanOrEqualTo(2));

  /// The stand-in engine of the running test.
  late CraftEngine engine;

  /// The previews the test holds to be disposed when it ends: each one [preview] made, until the
  /// test takes it out to end it itself, and any the test adds of an engine of its own.
  final controllers = <PreviewController>[];

  /// Starts an engine before each test and ends it after, once every preview made of it has
  /// ended; a start that answers only after its wait gave up is ended as it comes.
  void useHooks() {
    setUp(
      () async => engine = await made(
        CraftEngine.start(standInNoun),
        'the stand-in engine start',
        end: (CraftEngine started) => started.shutDown(),
      ),
    );
    // The previews a test added of an engine of its own, which no preview made here ended.
    tearDown(() async {
      for (final controller in controllers) {
        await answered(controller.dispose(), 'the end of a preview added');
      }
      controllers.clear();
    });
  }

  /// A preview of [engine] asking a texture of [width] by [height] pixels, ended before its
  /// engine when the test ends unless the test took it out of [controllers] to end it itself. A
  /// preview made only after its wait gave up never reached the test, or [controllers], and is
  /// ended as it comes.
  Future<PreviewController> preview(int width, int height) async {
    var handed = false;
    final controller = await made(
      PreviewController.create(
        engine,
        pixelSize: Size(width.toDouble(), height.toDouble()),
      ),
      'the making of a preview of $width by $height pixels',
      end: (PreviewController made) =>
          !handed || controllers.remove(made) ? made.dispose() : null,
    );
    handed = true;
    controllers.add(controller);
    return controller;
  }

  /// Lays the preview out pixel for pixel from the screen's top left corner, over [behind] when there is one,
  /// however large it is.
  Future<void> mount(
    WidgetTester tester,
    PreviewController controller, {
    Widget? behind,
  }) => answered(
    tester.pumpWidget(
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
    ),
    'the preview laid out on the screen, its frame drawn',
  );

  /// What the screen shows of the preview once a frame put into the texture has had time to reach it: a frame
  /// is in the texture when its call answers, and Flutter takes it up a moment later, on its own thread.
  Future<Picture> shownIn(WidgetTester tester) async {
    await answered(
      tester.pump(const Duration(milliseconds: 150)),
      'the frame that takes the texture up onto the screen',
    );
    // The read-back itself is the example lib's plain pixel work; the wait of it is the
    // test's, so it ends the test with its name when the compositor never answers.
    return answered(
      readBack(
        tester.renderObject<RenderRepaintBoundary>(find.byKey(boundary)),
        tester.view.devicePixelRatio,
      ),
      'the texture, read back as the screen composited it',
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
}
