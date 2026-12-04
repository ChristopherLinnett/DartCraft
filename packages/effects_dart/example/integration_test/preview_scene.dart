// The scene `preview_test.dart` and `rotation_test.dart` run in, written once: an engine and its
// core handle started together, one solid composition of a known colour at one size, the preview
// that keeps it to its own size, and the readings the two files hold the picture by — the middle
// of the engine's own frame of a composition at a second, what the texture shows in its
// middle, and the wait for a drawing put into the texture only after a moment the preview's own
// clock tells. Every test of both files set all of this up the same way, and a test of one file
// must find the scene as the other would make it, so the scene stands here as one definition and
// each test file keeps only what is its own.

import 'dart:developer' show Timeline;
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/engine_platforms.dart' show effectsNoun;
import 'package:effects_dart/src/state/reply_parsers.dart';
import 'package:effects_dart/src/state/reply_value.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'engine_questions.dart';
import 'support.dart';

/// The size of the compositions these tests make, in which a solid of half the size lies in the
/// middle.
const int width = 320;
const int height = 180;

/// The size the preview is asked to keep the composition to: the composition's own, so what is
/// drawn is whole.
const Size previewPixels = Size(320, 180);

/// What the solid is, as the engine is asked for it.
const HexColor solid = HexColor('#2060c0');

/// How far a channel may be from the one expected: the engine's colour handling and the rounding
/// of a premultiplied byte.
const int tolerance = 3;

/// Holds each channel of [pixel] to [expected] within [tolerance], naming [what] was read.
void expectPixel(Pixel pixel, Pixel expected, String what) {
  for (final (int channel, int wanted) in <(int, int)>[
    (pixel.b, expected.b),
    (pixel.g, expected.g),
    (pixel.r, expected.r),
    (pixel.a, expected.a),
  ]) {
    expect(channel, closeTo(wanted, tolerance), reason: '$what: $pixel');
  }
}

/// The started engine and its core handle, which every test of both files starts before it makes
/// a preview or a composition through them. What the scene starts is given back with the test
/// that started it: the engine shuts down, every preview disposes.
final class PreviewScene {
  /// Starts the engine with [gpu] and finds its core handle beside it.
  static Future<PreviewScene> start(GpuChoice gpu) async => PreviewScene._(
    engine: await made(
      EffectsEngine.start(gpu: gpu),
      'the started engine',
      end: (held) => held.shutDown(),
    ),
    core: (await answered(
      CraftEngine.running(noun: effectsNoun),
      'the running engines',
    )).single,
  );

  PreviewScene._({required this.engine, required this.core});

  /// The started engine, for the calls a test makes of it directly.
  final EffectsEngine engine;

  /// The core's own handle of the same engine, for what a test asks past the facade.
  final CraftEngine core;

  /// A preview of the engine kept to [pixels], disposed of with the test that made it.
  Future<PreviewController> previewing([Size pixels = previewPixels]) async {
    final PreviewController controller = await made(
      engine.startPreview(pixelSize: pixels),
      'the started preview',
      end: (held) => held.dispose(),
    );
    return controller;
  }

  /// A composition [seconds] long of the scene's size, with the solid in its middle.
  Future<ItemReference> compositionOf({int seconds = 3}) =>
      makeSolidComposition(
        engine,
        seconds,
        width: width,
        height: height,
        color: solid,
        solidWidth: width ~/ 2,
        solidHeight: height ~/ 2,
      );

  /// The composition's own figures, as the document's `settings` slice reads them.
  Future<CompositionState> figuresOf(ItemReference comp) async {
    final Object? reply = await askTool(
      core.mcp,
      EngineTools.getComp,
      <String, Object?>{'comp': comp.toJson()},
    );
    return readComposition(ReplyValue(EngineTools.getComp, reply)).settings;
  }

  /// The middle of the engine's own frame of [comp] at [seconds], at the size the preview was
  /// asked to keep it to: what the middle of the texture is held to.
  Future<Pixel> frameMiddle(
    ItemReference comp,
    double seconds,
    int side,
  ) async {
    final FrameData frame = await answered(
      engine.frameBytes(
        comp: comp,
        time: seconds,
        maxSide: side,
        transparent: true,
      ),
      'the engine frame at $seconds seconds',
    );
    return pixelOf(frame, frame.width ~/ 2, frame.height ~/ 2);
  }
}

/// What the texture shows in its middle and in its corner, stretched over the screen and read
/// back with Flutter's own capture once a frame put into it has had time to reach the screen.
Future<({Pixel middle, Pixel corner})> textureOf(
  WidgetTester tester,
  PreviewController controller,
) async {
  await mountFrame(
    tester,
    Texture(
      textureId: controller.handle.textureId,
      filterQuality: FilterQuality.none,
    ),
    'the texture laid out on the screen',
  );
  await pumpFrame(
    tester,
    'the frame that takes the texture up onto the screen',
    after: const Duration(milliseconds: 150),
  );
  final ui.Image screen = await answered(
    captureImage(tester.element(find.byType(Texture))),
    'the screen, captured',
    endLate: (ui.Image late) => late.dispose(),
  );
  try {
    final FrameData read = await readBack(screen);
    return (
      middle: pixelOf(read, read.width ~/ 2, read.height ~/ 2),
      corner: pixelOf(read, 2, 2),
    );
  } finally {
    screen.dispose();
  }
}

/// The first drawing [controller]'s preview puts into its texture after this moment. The wait
/// reads, as it is asked, the clock the preview stamps its shown reports on — Dart's
/// `Timeline.now`, the clock of `PreviewShown.presentedMicros` — and answers the first report
/// stamped later than that moment, so a drawing the texture has been holding since before the
/// moment cannot answer it, however it came to stand there. Returns that report; [what] names
/// what the wait waits for.
Future<PreviewShown> presentedAfter(
  PreviewController controller,
  String what,
) async {
  final int moment = Timeline.now;
  PreviewShown? drawing;
  await waitUntil(
    () {
      final PreviewShown? shown = controller.handle.shown.value;
      if (shown == null || shown.presentedMicros <= moment) {
        return false;
      }
      drawing = shown;
      return true;
    },
    what,
    standsAt: () =>
        controller.handle.shown.value?.toString() ?? 'nothing presented yet',
  );
  return drawing!;
}
