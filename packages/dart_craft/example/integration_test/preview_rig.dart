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

  /// The previews the test made through [preview], disposed when it ends.
  final controllers = <PreviewController>[];

  /// Starts an engine before each test and ends it, and every preview made of it, after.
  void useHooks() {
    setUp(
      () async => engine = await answered(
        CraftEngine.start(standInNoun),
        'the stand-in engine start',
      ),
    );
    tearDown(() async {
      for (final controller in controllers) {
        await answered(controller.dispose(), 'the end of a preview made');
      }
      controllers.clear();
      await answered(engine.shutDown(), 'the end of the stand-in engine');
    });
  }

  /// A preview of [engine] asking a texture of [width] by [height] pixels.
  Future<PreviewController> preview(int width, int height) async {
    final controller = await answered(
      PreviewController.create(
        engine,
        pixelSize: Size(width.toDouble(), height.toDouble()),
      ),
      'the making of a preview of $width by $height pixels',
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
