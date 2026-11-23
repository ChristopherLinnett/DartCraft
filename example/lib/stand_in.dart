// What the example's stand-in engine renders, for whoever checks a frame against it.

import 'dart:typed_data';

/// The frame the stand-in engine renders at [width] by [height], as its native sides describe it: premultiplied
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
