// The scene `preview_test.dart` and `rotation_test.dart` run in, written once: an engine and its
// core handle started together, one solid composition of a known colour at one size, the preview
// that keeps it to its own size, and the readings the two files hold the picture by — the middle
// of the engine's own frame of a composition at a second, what the texture shows in its
// middle, and the wait for a drawing put into the texture only after a moment the preview's own
// clock tells. Every test of both files set all of this up the same way, and a test of one file
// must find the scene as the other would make it, so the scene stands here as one definition and
// each test file keeps only what is its own. Its figures, and the pixels a readback of it is held
// to, are read from the app's asset `sceneAsset`.

import 'dart:convert';
import 'dart:developer' show Timeline;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/engine_platforms.dart' show effectsNoun;
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/reply_value.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'engine_questions.dart';
import 'support.dart';

/// Where the scene's figures and the pixels its readback is held to are written, once, for these
/// tests and for `GpuPreviewAcceptanceTests` in the example's `ios/RunnerTests`, which holds the
/// GPU feed on iOS to the same scene and the same pixels, read from the app's bundle.
const String sceneAsset = 'assets/preview_scene.json';

/// The figures of [sceneAsset], each as its type.
typedef _Figures = ({
  int width,
  int height,
  HexColor solid,
  int solidWidth,
  int solidHeight,
  double shownAt,
  Pixel solidPixel,
  Pixel nothing,
  int tolerance,
});

/// What the first [PreviewScene.start] of the run read of [sceneAsset].
_Figures? _figures;

/// Reads [sceneAsset] into [_figures], once, each figure as its type, or fails naming the asset.
Future<void> _readFigures() async {
  if (_figures != null) return;
  Pixel pixel(Object? read) => switch (read) {
    {'b': final int b, 'g': final int g, 'r': final int r, 'a': final int a} =>
      (b: b, g: g, r: r, a: a),
    _ => throw FormatException('$sceneAsset holds no pixel', read),
  };
  final Object? read = jsonDecode(
    await answered(rootBundle.loadString(sceneAsset), 'the scene asset'),
  );
  _figures = switch (read) {
    {
      'width': final int width,
      'height': final int height,
      'solid': {
        'color': final String color,
        'width': final int solidWidth,
        'height': final int solidHeight,
      },
      'shownAt': final num shownAt,
      'pixels': {
        'solid': final Object? solidPixel,
        'nothing': final Object? nothing,
      },
      'tolerance': final int tolerance,
    } =>
      (
        width: width,
        height: height,
        solid: HexColor(color),
        solidWidth: solidWidth,
        solidHeight: solidHeight,
        shownAt: shownAt.toDouble(),
        solidPixel: pixel(solidPixel),
        nothing: pixel(nothing),
        tolerance: tolerance,
      ),
    _ => throw FormatException('$sceneAsset holds no scene', read),
  };
}

/// What [_readFigures] read, which a test reads only once it has started a scene.
_Figures get _read =>
    _figures ??
    (throw StateError('no scene was started, which reads $sceneAsset'));

/// The size of the compositions these tests make, in whose middle the solid lies.
int get width => _read.width;
int get height => _read.height;

/// The size the preview is asked to keep the composition to: the composition's own, so what is
/// drawn is whole.
Size get previewPixels => Size(width.toDouble(), height.toDouble());

/// What the solid is, as the engine is asked for it.
HexColor get solid => _read.solid;

/// The time of the composition whose frame the scene's readback reads.
double get shownAt => _read.shownAt;

/// The solid, and a part of the picture that holds nothing, each as a pixel of it reads back.
Pixel get solidPixel => _read.solidPixel;
Pixel get nothing => _read.nothing;

/// How far a channel may be from the one expected: the engine's colour handling and the rounding
/// of a premultiplied byte.
int get tolerance => _read.tolerance;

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
  /// Starts the engine with [gpu] and finds its core handle beside it. The engine's GPU has started
  /// by then, so a test draws on the GPU it asks for, unless the test is of an engine
  /// [whileTheGpuStarts].
  static Future<PreviewScene> start(
    GpuChoice gpu, {
    bool whileTheGpuStarts = false,
  }) async {
    await _readFigures();
    final EffectsEngine engine = await made(
      EffectsEngine.start(gpu: gpu),
      'the started engine',
      end: (held) => held.shutDown(),
    );
    if (!whileTheGpuStarts) await infoOnceTheGpuStarted(engine);
    return PreviewScene._(
      engine: engine,
      core: (await answered(
        CraftEngine.running(noun: effectsNoun),
        'the running engines',
      )).single,
    );
  }

  PreviewScene._({required this.engine, required this.core});

  /// The started engine, for the calls a test makes of it directly.
  final EffectsEngine engine;

  /// The core's own handle of the same engine, for what a test asks past the facade.
  final CraftEngine core;

  /// A preview of the engine kept to [pixels], or to [previewPixels], disposed of with the test that
  /// made it.
  Future<PreviewController> previewing([Size? pixels]) async {
    final PreviewController controller = await made(
      engine.startPreview(pixelSize: pixels ?? previewPixels),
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
        solidWidth: _read.solidWidth,
        solidHeight: _read.solidHeight,
      );

  /// A composition [seconds] long of the scene's size that holds nothing, so all of it reads as
  /// [nothing].
  Future<ItemReference> emptyCompositionOf({int seconds = 3}) =>
      makeComposition(
        engine,
        seconds,
        name: 'Empty',
        width: width,
        height: height,
      );

  /// The composition's own figures, as the document's `settings` slice reads them.
  Future<CompositionState> figuresOf(ItemReference comp) async {
    final Object? reply = await askTool(
      core.mcp,
      EngineTools.getComp,
      <String, Object?>{'comp': comp.toJson()},
    );
    return const ReadComposition(null)
        .parse(ReplyValue(EngineTools.getComp, reply))
        .settings;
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
/// back ([shownPixels]) once the newest frame put into it has reached the screen ([pumpTexture]).
Future<({Pixel middle, Pixel corner})> textureOf(
  WidgetTester tester,
  PreviewController controller,
) async {
  await mountFrame(
    tester,
    textureOnScreen(controller.handle.textureId),
    'the texture laid out on the screen',
  );
  await pumpTexture(tester);
  final FrameData read = await shownPixels(tester);
  return (
    middle: pixelOf(read, read.width ~/ 2, read.height ~/ 2),
    corner: pixelOf(read, 2, 2),
  );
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
