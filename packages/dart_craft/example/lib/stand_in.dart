// What the example's stand-in engine renders, for whoever checks a frame or a texture against it.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_craft/dart_craft.dart';

/// The frame the stand-in engine renders for a request that names a size and is no preview's, at [width] by
/// [height], as its native sides describe it: premultiplied
/// BGRA whose pixel at x, y is blue `7x + 1`, green `13y + 2`, red `x + y + 3`, each the low byte, and opaque,
/// with the first pixel alone translucent: the straight colour (200, 100, 50) at an alpha of 128.
Uint8List standInFrame(int width, int height) {
  final bytes = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      bytes.setAll((y * width + x) * 4, [
        (x * 7 + 1) & 0xff,
        (y * 13 + 2) & 0xff,
        (x + y + 3) & 0xff,
        0xff,
      ]);
    }
  }
  bytes.setAll(0, standInTranslucentPixel);
  return bytes;
}

/// The stand-in frame's first pixel as it crosses: blue, green, red and alpha, the colours multiplied by the
/// alpha.
const standInTranslucentPixel = [25, 50, 100, 128];

/// What the stand-in engine answers a frame asked for as a PNG with: a PNG file's first eight bytes, and its own
/// name.
final Uint8List standInPng = Uint8List.fromList([
  0x89,
  0x50,
  0x4e,
  0x47,
  13,
  10,
  26,
  10,
  ...'stand-in'.codeUnits,
]);

/// The pixel size of what the stand-in engine draws when a source names none.
const standInWidth = 1080;

/// See [standInWidth].
const standInHeight = 1920;

/// A source the stand-in engine's own plugin reads, which `dart_craft` carries and never reads: the pixel size of
/// what it draws, [width] by [height]; [background], the colour behind it as `0xRRGGBB`; [opaque], which asks for
/// every frame over that background, as a request that left `transparent` out would; [costMillis], how long a
/// frame holds the engine's thread; [fail], the parameters of the stand-in's `fail` request, which refuses every
/// frame; and [failAfter], how many frames of such sources the engine draws before it refuses every later one.
PreviewSource standInSource({
  int width = standInWidth,
  int height = standInHeight,
  int background = 0x000000,
  bool opaque = false,
  int costMillis = 0,
  Map<String, Object?>? fail,
  int? failAfter,
}) => PreviewSource(
  encodeJson({
    'width': width,
    'height': height,
    'background': '#${background.toRadixString(16).padLeft(6, '0')}',
    'opaque': opaque,
    'cost': costMillis,
    'fail': ?fail,
    'failAfter': ?failAfter,
  }),
);

/// The request the stand-in [engine]'s native side builds for a preview's frame of [source] at [seconds], fitted
/// inside [width] by [height] pixels: asked of the engine's own frame call, it answers what a texture of that size
/// in use holds.
Future<Map<String, Object?>> standInFrameRequest(
  CraftEngine engine,
  PreviewSource source, {
  required double seconds,
  required int width,
  required int height,
}) async =>
    (await engine.request('previewRequest', {
          'source': jsonDecode(utf8.decode(source.params)),
          'seconds': seconds,
          'width': width,
          'height': height,
        }))!
        as Map<String, Object?>;

/// What the stand-in [engine]'s own frame call answers for [source] at [seconds], fitted inside [width] by [height]
/// pixels, as bytes: the pixels a texture of that size in use holds.
Future<FrameData> standInFrameOf(
  CraftEngine engine,
  PreviewSource source, {
  required double seconds,
  required int width,
  required int height,
}) async => engine.frameBytes(
  await standInFrameRequest(
    engine,
    source,
    seconds: seconds,
    width: width,
    height: height,
  ),
);

/// The pixel size of what [source], a stand-in source, draws.
({int width, int height}) standInContent(PreviewSource source) {
  final read = jsonDecode(utf8.decode(source.params)) as Map<String, Object?>;
  return (width: read['width']! as int, height: read['height']! as int);
}

/// The frame the stand-in engine draws at [width] by [height] pixels and [seconds], as its native sides describe
/// it, as premultiplied BGRA rows: with its own alpha, or over [background] (`0xRRGGBB`) and opaque when there is
/// one.
///
/// By where a pixel's centre falls, as parts of the width and the height: the top twentieth is opaque and says
/// the time, red and green being the low and the high byte of the time in milliseconds and blue 85; between a
/// tenth and nine tenths of each side lie four blocks, red at an alpha of 128 top left, opaque blue top right,
/// yellow at an alpha of 64 bottom left and green at an alpha of 191 bottom right; everything else is
/// transparent.
Uint8List standInPicture(
  int width,
  int height,
  double seconds, {
  int? background,
}) {
  final millis = (seconds * 1000).round();
  final time = [85, (millis >> 8) & 0xff, millis & 0xff, 255];
  final behind = background == null
      ? null
      : [
          background & 0xff,
          (background >> 8) & 0xff,
          (background >> 16) & 0xff,
        ];
  final bytes = Uint8List(width * height * 4);
  var at = 0;
  for (var y = 0; y < height; y++) {
    final down = (y + 0.5) / height;
    for (var x = 0; x < width; x++) {
      final pixel = down < 0.05 ? time : _block((x + 0.5) / width, down);
      final alpha = pixel[3];
      for (var channel = 0; channel < 3; channel++) {
        final over = behind == null
            ? 0
            : (behind[channel] * (255 - alpha) + 127) ~/ 255;
        bytes[at++] = pixel[channel] + over;
      }
      bytes[at++] = behind == null ? alpha : 255;
    }
  }
  return bytes;
}

/// The time, in seconds, the top rows of a stand-in frame say, read from one of their pixels: [red] and [green]
/// as a frame holds them.
double standInSecondsOf({required int red, required int green}) =>
    ((green << 8) | red) / 1000;

const _halfRed = [0, 0, 128, 128];
const _blue = [255, 0, 0, 255];
const _quarterYellow = [0, 64, 64, 64];
const _mostGreen = [0, 191, 0, 191];
const _nothing = [0, 0, 0, 0];

List<int> _block(double across, double down) {
  if (across < 0.1 || across >= 0.9 || down < 0.1 || down >= 0.9) {
    return _nothing;
  }
  if (down < 0.5) {
    return across < 0.5 ? _halfRed : _blue;
  }
  return across < 0.5 ? _quarterYellow : _mostGreen;
}
