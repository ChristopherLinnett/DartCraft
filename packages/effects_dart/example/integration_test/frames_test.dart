// The typed frame call on a device, against a real engine: a composition of a known colour read in
// every form, with the composition's alpha kept when asked, at the size, the time and the
// composition that were named. Nothing in this file asks which platform it runs on.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'pixels.dart';
import 'support.dart';

/// The size of the compositions these tests make.
const int width = 320;
const int height = 180;

/// The colour the first composition's solid has, as the engine is asked for it.
const HexColor blue = HexColor('#2060c0');

/// The colour of the second composition's solid.
const HexColor green = HexColor('#20c060');

/// [rgba], straight red, green, blue and alpha pixels, in the layout the other forms are read in:
/// the same four bytes of each pixel, put in the order blue, green, red and alpha. Nothing is
/// computed, so an opaque pixel and a clear one read as the frame has them.
FrameData asBgra(FrameData rgba) {
  final Uint8List bgra = Uint8List.fromList(rgba.bytes);
  for (int at = 0; at < bgra.length; at += FrameData.bytesPerPixel) {
    bgra[at] = rgba.bytes[at + 2];
    bgra[at + 2] = rgba.bytes[at];
  }
  return FrameData(width: rgba.width, height: rgba.height, bytes: bgra);
}

/// Every form of the frame call, asked for with the same arguments, each answering the frame's
/// pixels as the one layout.
final Map<String, Future<FrameData> Function(EffectsEngine, FrameAsk)> forms =
    <String, Future<FrameData> Function(EffectsEngine, FrameAsk)>{
      'as bytes': (EffectsEngine engine, FrameAsk ask) => answered(
        engine.frameBytes(
          comp: ask.comp,
          time: ask.time,
          frame: ask.frame,
          maxSide: ask.maxSide,
          scale: ask.scale,
          transparent: ask.transparent,
        ),
        'the frame as bytes',
      ),
      'as straight RGBA': (EffectsEngine engine, FrameAsk ask) async {
        final FrameData frame = await answered(
          engine.frameRgba(
            comp: ask.comp,
            time: ask.time,
            frame: ask.frame,
            maxSide: ask.maxSide,
            scale: ask.scale,
            transparent: ask.transparent,
          ),
          'the rendered frame',
        );
        expect(frame.layout, FrameLayout.rgba8Straight);
        return asBgra(frame);
      },
      'as a PNG': (EffectsEngine engine, FrameAsk ask) async {
        final Uint8List file = await answered(
          engine.framePng(
            comp: ask.comp,
            time: ask.time,
            frame: ask.frame,
            maxSide: ask.maxSide,
            scale: ask.scale,
            transparent: ask.transparent,
          ),
          'the PNG frame',
        );
        final ui.Codec codec = await answered(
          ui.instantiateImageCodec(file),
          'the PNG decoded far enough to ask its first picture',
          endLate: (ui.Codec late) => late.dispose(),
        );
        try {
          final ui.FrameInfo first = await answered(
            codec.getNextFrame(),
            'the PNG\'s first picture',
            endLate: (ui.FrameInfo late) => late.image.dispose(),
          );
          final ui.Image image = first.image;
          try {
            return await readBack(image);
          } finally {
            image.dispose();
          }
        } finally {
          codec.dispose();
        }
      },
      'as an image': (EffectsEngine engine, FrameAsk ask) async {
        final ui.Image image = await answered(
          engine.frameImage(
            comp: ask.comp,
            time: ask.time,
            frame: ask.frame,
            maxSide: ask.maxSide,
            scale: ask.scale,
            transparent: ask.transparent,
          ),
          'the rendered image',
          endLate: (ui.Image late) => late.dispose(),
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
    engine = await made(
      EffectsEngine.start(gpu: GpuChoice.cpuOnly),
      'the started engine',
      end: (held) => held.shutDown(),
    );
  });

  for (final MapEntry<
        String,
        Future<FrameData> Function(EffectsEngine, FrameAsk)
      >
      form
      in forms.entries) {
    group('a frame ${form.key}', () {
      boundedTest('of a composition of a known colour is that colour, at the '
          'composition\'s size', () async {
        final ItemReference comp = await makeFrames(engine, blue);
        final FrameData frame = await answered(
          form.value(engine, FrameAsk(comp: comp)),
          'the frame ${form.key} of a composition of a known colour',
        );
        expect((frame.width, frame.height), (width, height));
        expect(pixelOf(frame, width ~/ 2, height ~/ 2), isColor(blue));
        expect(pixelOf(frame, 0, 0), isColor(blue));
        expect(pixelOf(frame, width - 1, height - 1), isColor(blue));
      }, timeout: testLimit);

      boundedTest(
        'is of the composition that is named, and of the active one when '
        'none is',
        () async {
          final ItemReference first = await makeFrames(engine, blue);
          await makeFrames(engine, green);
          expect(
            pixelOf(
              await answered(
                form.value(engine, FrameAsk(comp: first)),
                'the frame ${form.key} of the first of two compositions',
              ),
              width ~/ 2,
              height ~/ 2,
            ),
            isColor(blue),
          );
          expect(
            pixelOf(
              await answered(
                form.value(engine, const FrameAsk()),
                'the frame ${form.key} with no composition named',
              ),
              width ~/ 2,
              height ~/ 2,
            ),
            isColor(green),
          );
        },
        timeout: testLimit,
      );

      boundedTest(
        'keeps the composition\'s own alpha when it is transparent, and '
        'composites over its background when it is not',
        () async {
          final ItemReference comp = await makeFrames(
            engine,
            blue,
            solidWidth: width ~/ 2,
            solidHeight: height ~/ 2,
          );
          for (final bool? transparent in <bool?>[null, false]) {
            final FrameData opaque = await answered(
              form.value(
                engine,
                FrameAsk(comp: comp, transparent: transparent),
              ),
              'the frame ${form.key} asked with transparency $transparent',
            );
            expect(
              pixelOf(opaque, 0, 0).a,
              255,
              reason: 'transparent: $transparent',
            );
            expect(pixelOf(opaque, width ~/ 2, height ~/ 2), isColor(blue));
          }
          final FrameData kept = await answered(
            form.value(engine, FrameAsk(comp: comp, transparent: true)),
            'the frame ${form.key} with the background kept',
          );
          expect(pixelOf(kept, 0, 0), (b: 0, g: 0, r: 0, a: 0));
          expect(pixelOf(kept, width - 1, height - 1).a, 0);
          expect(pixelOf(kept, width ~/ 2, height ~/ 2), isColor(blue));
        },
        timeout: testLimit,
      );

      boundedTest(
        'is of the time that is named in seconds, or of the frame that is '
        'named, and of the current time with neither',
        () async {
          final ItemReference comp = await makeFrames(engine, blue);
          // The layer is fully opaque at the start and gone at two seconds.
          for (final (double time, int value) in <(double, int)>[
            (0, 100),
            (2, 0),
          ]) {
            await answered(
              engine.set(
                path: 'transform/opacity',
                layer: const ItemReference.index(1),
                comp: comp,
                value: value,
                time: time,
              ),
              'the value set',
            );
          }
          Future<int> alpha(FrameAsk ask) async => pixelOf(
            await answered(
              form.value(engine, ask),
              'the frame ${form.key} at the time it was asked for',
            ),
            8,
            8,
          ).a;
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
        },
        timeout: testLimit,
      );

      boundedTest(
        'is bounded by the longest side it is given, or by the fraction '
        'of its size',
        () async {
          final ItemReference comp = await makeFrames(engine, blue);
          final FrameData side = await answered(
            form.value(engine, FrameAsk(comp: comp, maxSide: 160)),
            'the frame ${form.key} bounded by its longest side',
          );
          expect((side.width, side.height), (160, 90));
          expect(pixelOf(side, 80, 45), isColor(blue));
          final FrameData scaled = await answered(
            form.value(engine, FrameAsk(comp: comp, scale: 0.25)),
            'the frame ${form.key} at a quarter of its size',
          );
          expect((scaled.width, scaled.height), (80, 45));
          expect(pixelOf(scaled, 40, 22), isColor(blue));
        },
        timeout: testLimit,
      );

      boundedTest(
        'of a composition the engine does not have is a typed refusal, '
        'and the engine answers the next frame',
        () async {
          final ItemReference comp = await makeFrames(engine, blue);
          await expectLater(
            answered(
              form.value(
                engine,
                const FrameAsk(comp: ItemReference.id(987654)),
              ),
              'the frame ${form.key} of no composition, refused',
            ),
            throwsA(isA<CraftException>()),
          );
          expect(
            pixelOf(
              await answered(
                form.value(engine, FrameAsk(comp: comp)),
                'the frame ${form.key} asked beside the refusal',
              ),
              8,
              8,
            ),
            isColor(blue),
          );
        },
        timeout: testLimit,
      );
    });
  }

  group('a half transparent frame', () {
    /// The alpha a layer at 50 % opacity gives, to within what the engine's rounding moves it.
    const int half = 128;
    const int alphaTolerance = 2;
    const int colourTolerance = 3;

    late ItemReference comp;

    setUp(() async {
      comp = await makeFrames(
        engine,
        blue,
        solidWidth: width ~/ 2,
        solidHeight: height ~/ 2,
      );
      await answered(
        engine.set(
          path: 'transform/opacity',
          layer: const ItemReference.index(1),
          comp: comp,
          value: 50,
        ),
        'the value set',
      );
    });

    boundedTest(
      'keeps its colour straight in the straight RGBA form, where the '
      'premultiplied form has the colour multiplied by the alpha',
      () async {
        final FrameData straight = await answered(
          engine.frameRgba(comp: comp, transparent: true),
          'the rendered frame as straight RGBA',
        );
        final FrameData premultiplied = await answered(
          engine.frameBytes(comp: comp, transparent: true),
          'the rendered frame as bytes',
        );
        final int at = ((height ~/ 2) * width + width ~/ 2) * 4;
        final int rgb = int.parse(blue.value.substring(1), radix: 16);
        final List<int> colour = <int>[
          (rgb >> 16) & 0xff,
          (rgb >> 8) & 0xff,
          rgb & 0xff,
        ];
        final int alpha = straight.bytes[at + 3];
        expect(alpha, closeTo(half, alphaTolerance));
        expect(premultiplied.bytes[at + 3], alpha);
        for (int channel = 0; channel < 3; channel++) {
          expect(
            straight.bytes[at + channel],
            closeTo(colour[channel], colourTolerance),
            reason: 'straight channel $channel',
          );
          // The premultiplied pixel holds blue, green, red: the same colour, each multiplied by the alpha.
          expect(
            premultiplied.bytes[at + 2 - channel],
            closeTo(colour[channel] * alpha / 255, colourTolerance),
            reason: 'premultiplied channel $channel',
          );
        }
      },
      timeout: testLimit,
    );

    boundedTest(
      'is one picture in every layout: the premultiplied pixels are the '
      'straight ones multiplied by their alpha, in the other order, and the '
      'PNG decodes to them',
      () async {
        // Turned, so that its edges hold alphas of every kind, beside pixels no layer draws.
        await answered(
          engine.set(
            path: 'transform/rotation',
            layer: const ItemReference.index(1),
            comp: comp,
            value: 17,
          ),
          'the value set',
        );
        final FrameData straight = await answered(
          engine.frameRgba(comp: comp, transparent: true),
          'the rendered frame as straight RGBA',
        );
        final Set<int> alphas = <int>{
          for (int at = 3; at < straight.bytes.length; at += 4)
            straight.bytes[at],
        };
        expect(alphas, contains(0));
        expect(alphas.length, greaterThan(8));
        final Uint8List pixels = premultiplied(straight.bytes);
        final FrameData frame = await answered(
          engine.frameBytes(comp: comp, transparent: true),
          'the rendered frame as bytes',
        );
        expect(
          frame.bytes,
          asBgra(FrameData(width: width, height: height, bytes: pixels)).bytes,
        );
        final ui.Image picture = await decoded(
          await answered(
            engine.frame(<String, Object?>{
              'comp': comp,
              'transparent': true,
            }, FrameLayout.png),
            'the rendered frame as PNG',
          ),
        );
        addTearDown(picture.dispose);
        expect((picture.width, picture.height), (width, height));
        expect(
          pictureDifference(await pixelsOf(picture), pixels, width: width),
          isNull,
        );
      },
      timeout: testLimit,
    );
  });

  group('the generic frame call', () {
    boundedTest(
      'answers each layout of the frame its parameters name, with the '
      'picture\'s size',
      () async {
        final ItemReference comp = await makeFrames(engine, blue);
        final Map<String, Object?> params = <String, Object?>{
          'comp': comp,
          'maxSide': 160,
          'transparent': true,
        };
        final FrameData straight = await answered(
          engine.frame(params, FrameLayout.rgba8Straight),
          'the rendered frame in straight RGBA',
        );
        expect(straight.layout, FrameLayout.rgba8Straight);
        expect((straight.width, straight.height), (160, 90));
        expect(
          straight.bytes,
          (await answered(
            engine.frameRgba(comp: comp, maxSide: 160, transparent: true),
            'the rendered frame as straight RGBA, at most 160 pixels',
          )).bytes,
          reason: 'the typed call is the generic one asked with its six keys',
        );
        final FrameData premultiplied = await answered(
          engine.frame(params, FrameLayout.bgra8Premultiplied),
          'the rendered frame in premultiplied BGRA',
        );
        expect(pixelOf(premultiplied, 80, 45), isColor(blue));
        final FrameData png = await answered(
          engine.frame(params, FrameLayout.png),
          'the rendered frame as PNG',
        );
        expect(png.layout, FrameLayout.png);
        expect((png.width, png.height), (160, 90));
        final ui.Codec codec = await made(
          ui.instantiateImageCodec(png.bytes),
          'the PNG frame decoded far enough to ask its first picture',
          end: (ui.Codec held) => held.dispose(),
        );
        final ui.Image image = (await made(
          codec.getNextFrame(),
          'the PNG frame\'s first picture',
          end: (ui.FrameInfo held) => held.image.dispose(),
        )).image;
        expect((image.width, image.height), (160, 90));
      },
      timeout: testLimit,
    );

    /// What the engine's refusal of a key a frame does not take recites: the keys it takes, in the
    /// order it reads them.
    const String frameTakes =
        'it takes `comp`, `time`, `frame`, `maxSide`, `scale`, `transparent`';

    /// Expects the engine to refuse a frame asked for with [params], in every layout, with a
    /// [Refusal] that says [words].
    Future<void> refuses<Refusal extends CraftException>(
      Map<String, Object?> params,
      String words,
    ) async {
      for (final FrameLayout layout in FrameLayout.values) {
        await expectLater(
          answered(
            engine.frame(params, layout),
            'a frame the engine was to refuse, as ${layout.name}',
          ),
          throwsA(
            isA<Refusal>().having(
              (Refusal refusal) => refusal.message,
              'message',
              words,
            ),
          ),
          reason: '$params as ${layout.name}',
        );
      }
    }

    boundedTest(
      'is the engine\'s own typed refusal of a request it does not take, a '
      'layout asked for by a key among them',
      () async {
        await refuses<NotFoundException>(
          const <String, Object?>{},
          'no active composition: create one (execute_command comp.new) or open a project',
        );
        await makeFrames(engine, blue);
        for (final String key in <String>['noSuchKey', 'format', 'values']) {
          await refuses<InvalidParamsException>(<String, Object?>{
            'time': 0,
            key: 'png',
          }, '`frame`: unknown parameter(s) `$key`; $frameTakes');
        }
        await refuses<InvalidParamsException>(const <String, Object?>{
          'time': 0,
          'frame': 1,
        }, '`frame`: give `time` or `frame`, not both');
        await refuses<InvalidParamsException>(
          const <String, Object?>{
            'template': 'Card.ectemplate',
            'frame': <String, Object?>{'comp': 1},
          },
          '`template.render`: `frame` cannot name `comp`: a template renders a new instance',
        );
        await refuses<NotFoundException>(const <String, Object?>{
          'comp': 'no such composition',
        }, 'no composition "no such composition" (see get_project)');
      },
      timeout: testLimit,
    );
  });

  boundedTest(
    'a frame is no change to the document: its history is as it was',
    () async {
      final EffectsDocument document = await made(
        EffectsDocument.start(gpu: GpuChoice.cpuOnly),
        'the started document',
        end: (held) => held.dispose(),
      );
      final ItemReference comp = await makeFrames(document.engine, blue);
      await answered(document.refresh(), 'the refreshed document');
      final int steps = document.history.value!.steps.length;
      final ui.Image image = await answered(
        document.engine.frameImage(comp: comp),
        'the rendered image',
        endLate: (ui.Image late) => late.dispose(),
      );
      image.dispose();
      await answered(
        document.engine.frameBytes(comp: comp),
        'the rendered frame as bytes',
      );
      await answered(
        document.engine.frameRgba(comp: comp),
        'the rendered frame as straight RGBA',
      );
      await answered(document.engine.framePng(comp: comp), 'the PNG frame');
      await answered(
        document.engine.frame(<String, Object?>{'comp': comp}, FrameLayout.png),
        'the rendered frame as PNG',
      );
      await answered(document.refresh(), 'the refreshed document');
      expect(document.history.value!.steps, hasLength(steps));
    },
    timeout: testLimit,
  );
}
