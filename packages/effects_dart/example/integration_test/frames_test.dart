// The typed frame call on a device, against a real engine: a composition of a known colour read in
// both forms, with the composition's alpha kept when asked, at the size, the time and the
// composition that were named. Nothing in this file asks which platform it runs on.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support.dart';

/// The size of the compositions these tests make.
const int width = 320;
const int height = 180;

/// The colour the first composition's solid has, as the engine is asked for it.
const HexColor blue = HexColor('#2060c0');

/// The colour of the second composition's solid.
const HexColor green = HexColor('#20c060');

/// One pixel as the frame answers it: blue, green, red and alpha, each colour multiplied by its alpha.
typedef Pixel = ({int b, int g, int r, int a});

/// The pixel at [x], [y] of [frame].
Pixel pixelOf(FrameData frame, int x, int y) {
  final int at = (y * frame.width + x) * FrameData.bytesPerPixel;
  return (
    b: frame.bytes[at],
    g: frame.bytes[at + 1],
    r: frame.bytes[at + 2],
    a: frame.bytes[at + 3],
  );
}

/// The pixels of [image] as the frame's own layout, read back after drawing it once: an image
/// reaches the GPU when it is first drawn, and a read before that fails.
Future<FrameData> readBack(ui.Image image) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImage(image, ui.Offset.zero, ui.Paint());
  final ui.Image drawn = await recorder.endRecording().toImage(
    image.width,
    image.height,
  );
  try {
    final ByteData rgba = (await drawn.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    ))!;
    // The pixels are premultiplied in the frame, and straight in the read back: a pixel whose alpha
    // is 0 or 255 is the same in both.
    final Uint8List bgra = Uint8List(rgba.lengthInBytes);
    for (int at = 0; at < bgra.length; at += FrameData.bytesPerPixel) {
      bgra[at] = rgba.getUint8(at + 2);
      bgra[at + 1] = rgba.getUint8(at + 1);
      bgra[at + 2] = rgba.getUint8(at);
      bgra[at + 3] = rgba.getUint8(at + 3);
    }
    return FrameData(width: image.width, height: image.height, bytes: bgra);
  } finally {
    drawn.dispose();
  }
}

/// Both forms of the frame call, asked for with the same arguments, each answering the frame's
/// pixels as the one layout.
final Map<String, Future<FrameData> Function(EffectsEngine, FrameAsk)> forms =
    <String, Future<FrameData> Function(EffectsEngine, FrameAsk)>{
      'as bytes': (EffectsEngine engine, FrameAsk ask) => engine.frameBytes(
        comp: ask.comp,
        time: ask.time,
        frame: ask.frame,
        maxSide: ask.maxSide,
        scale: ask.scale,
        transparent: ask.transparent,
      ),
      'as an image': (EffectsEngine engine, FrameAsk ask) async {
        final ui.Image image = await engine.frameImage(
          comp: ask.comp,
          time: ask.time,
          frame: ask.frame,
          maxSide: ask.maxSide,
          scale: ask.scale,
          transparent: ask.transparent,
        );
        try {
          return await readBack(image);
        } finally {
          image.dispose();
        }
      },
    };

/// What a test asks of a frame.
final class FrameAsk {
  /// A frame asked for with these arguments, those not given left out.
  const FrameAsk({
    this.comp,
    this.time,
    this.frame,
    this.maxSide,
    this.scale,
    this.transparent,
  });

  /// The composition.
  final ItemReference? comp;

  /// The time in seconds.
  final double? time;

  /// The frame number.
  final int? frame;

  /// The longest side in pixels.
  final int? maxSide;

  /// The fraction of the size.
  final double? scale;

  /// Whether the composition's alpha is kept.
  final bool? transparent;
}

/// Makes a composition of three seconds, [width] by [height], with one solid of [color] in it, of
/// [solidWidth] by [solidHeight] pixels when they are given, and answers the composition.
Future<ItemReference> makeFrames(
  EffectsEngine engine,
  HexColor color, {
  int? solidWidth,
  int? solidHeight,
}) => makeSolidComposition(
  engine,
  3,
  name: 'Frames ${color.value}',
  width: width,
  height: height,
  color: color,
  solidWidth: solidWidth,
  solidHeight: solidHeight,
);

/// Whether [pixel] is [color] to within what the engine's colour handling and the rounding of a
/// premultiplied byte can move it.
Matcher isColor(HexColor color) => _IsColor(color);

final class _IsColor extends Matcher {
  _IsColor(this.color);

  final HexColor color;

  static const int tolerance = 3;

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    if (item is! Pixel) {
      return false;
    }
    final int rgb = int.parse(color.value.substring(1), radix: 16);
    return item.a == 255 &&
        (item.r - ((rgb >> 16) & 0xff)).abs() <= tolerance &&
        (item.g - ((rgb >> 8) & 0xff)).abs() <= tolerance &&
        (item.b - (rgb & 0xff)).abs() <= tolerance;
  }

  @override
  Description describe(Description description) =>
      description.add('the opaque colour ${color.value} to within $tolerance');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late EffectsEngine engine;

  setUp(() async {
    engine = await EffectsEngine.start(gpu: GpuChoice.cpuOnly);
    addTearDown(engine.shutDown);
  });

  for (final MapEntry<
        String,
        Future<FrameData> Function(EffectsEngine, FrameAsk)
      >
      form
      in forms.entries) {
    group('a frame ${form.key}', () {
      test('of a composition of a known colour is that colour, at the '
          'composition\'s size', () async {
        final ItemReference comp = await makeFrames(engine, blue);
        final FrameData frame = await form.value(engine, FrameAsk(comp: comp));
        expect((frame.width, frame.height), (width, height));
        expect(pixelOf(frame, width ~/ 2, height ~/ 2), isColor(blue));
        expect(pixelOf(frame, 0, 0), isColor(blue));
        expect(pixelOf(frame, width - 1, height - 1), isColor(blue));
      });

      test('is of the composition that is named, and of the active one when '
          'none is', () async {
        final ItemReference first = await makeFrames(engine, blue);
        await makeFrames(engine, green);
        expect(
          pixelOf(
            await form.value(engine, FrameAsk(comp: first)),
            width ~/ 2,
            height ~/ 2,
          ),
          isColor(blue),
        );
        expect(
          pixelOf(
            await form.value(engine, const FrameAsk()),
            width ~/ 2,
            height ~/ 2,
          ),
          isColor(green),
        );
      });

      test('keeps the composition\'s own alpha when it is transparent, and '
          'composites over its background when it is not', () async {
        final ItemReference comp = await makeFrames(
          engine,
          blue,
          solidWidth: width ~/ 2,
          solidHeight: height ~/ 2,
        );
        for (final bool? transparent in <bool?>[null, false]) {
          final FrameData opaque = await form.value(
            engine,
            FrameAsk(comp: comp, transparent: transparent),
          );
          expect(
            pixelOf(opaque, 0, 0).a,
            255,
            reason: 'transparent: $transparent',
          );
          expect(pixelOf(opaque, width ~/ 2, height ~/ 2), isColor(blue));
        }
        final FrameData kept = await form.value(
          engine,
          FrameAsk(comp: comp, transparent: true),
        );
        expect(pixelOf(kept, 0, 0), (b: 0, g: 0, r: 0, a: 0));
        expect(pixelOf(kept, width - 1, height - 1).a, 0);
        expect(pixelOf(kept, width ~/ 2, height ~/ 2), isColor(blue));
      });

      test('is of the time that is named in seconds, or of the frame that is '
          'named, and of the current time with neither', () async {
        final ItemReference comp = await makeFrames(engine, blue);
        // The layer is fully opaque at the start and gone at two seconds.
        for (final (double time, int value) in <(double, int)>[
          (0, 100),
          (2, 0),
        ]) {
          await engine.set(
            path: 'transform/opacity',
            layer: const ItemReference.index(1),
            comp: comp,
            value: value,
            time: time,
          );
        }
        Future<int> alpha(FrameAsk ask) async =>
            pixelOf(await form.value(engine, ask), 8, 8).a;
        expect(
          await alpha(FrameAsk(comp: comp, time: 0, transparent: true)),
          255,
        );
        expect(
          await alpha(FrameAsk(comp: comp, time: 2, transparent: true)),
          0,
        );
        expect(
          await alpha(FrameAsk(comp: comp, frame: 0, transparent: true)),
          255,
        );
        // The frame two seconds in is at the time the layer is gone.
        expect(
          await alpha(
            FrameAsk(comp: comp, frame: framesOf(2), transparent: true),
          ),
          0,
        );
        expect(await alpha(FrameAsk(comp: comp, transparent: true)), 255);
        // A time between the two keyframes is between the two values.
        final int between = await alpha(
          FrameAsk(comp: comp, time: 1, transparent: true),
        );
        expect(between, inExclusiveRange(0, 255));
      });

      test('is bounded by the longest side it is given, or by the fraction '
          'of its size', () async {
        final ItemReference comp = await makeFrames(engine, blue);
        final FrameData side = await form.value(
          engine,
          FrameAsk(comp: comp, maxSide: 160),
        );
        expect((side.width, side.height), (160, 90));
        expect(pixelOf(side, 80, 45), isColor(blue));
        final FrameData scaled = await form.value(
          engine,
          FrameAsk(comp: comp, scale: 0.25),
        );
        expect((scaled.width, scaled.height), (80, 45));
        expect(pixelOf(scaled, 40, 22), isColor(blue));
      });

      test('of a composition the engine does not have is a typed refusal, '
          'and the engine answers the next frame', () async {
        final ItemReference comp = await makeFrames(engine, blue);
        await expectLater(
          form.value(engine, const FrameAsk(comp: ItemReference.id(987654))),
          throwsA(isA<CraftException>()),
        );
        expect(
          pixelOf(await form.value(engine, FrameAsk(comp: comp)), 8, 8),
          isColor(blue),
        );
      });
    });
  }

  test(
    'a frame is no change to the document: its history is as it was',
    () async {
      final EffectsDocument document = await EffectsDocument.start(
        gpu: GpuChoice.cpuOnly,
      );
      addTearDown(document.dispose);
      final ItemReference comp = await makeFrames(document.engine, blue);
      await document.refresh();
      final int steps = document.history.value!.steps.length;
      final ui.Image image = await document.engine.frameImage(comp: comp);
      image.dispose();
      await document.engine.frameBytes(comp: comp);
      await document.refresh();
      expect(document.history.value!.steps, hasLength(steps));
    },
  );
}
