// How the example checks what a texture shows against what the stand-in engine drew: Flutter's own read-back of a
// repaint boundary, and arithmetic. `dart_craft` has no read-back call, and needs none.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

/// A picture as rows of four-byte pixels, red first, the colours multiplied by the alpha: what Flutter's raw
/// read-back answers.
typedef Picture = ({Uint8List rgba, int width, int height});

/// How far one picture is from another: over the three colours and the alpha of every pixel, the mean difference
/// and the greatest, in levels of 255.
typedef PictureDifference = ({double mean, int greatest});

/// What the repaint boundary [boundary] shows, pixel for pixel on a screen of [pixelRatio]: every layer under it,
/// a texture included, as Flutter composites them.
Future<Picture> readBack(
  RenderRepaintBoundary boundary,
  double pixelRatio,
) async {
  final image = await boundary.toImage(pixelRatio: pixelRatio);
  try {
    // Raw and premultiplied, as the pixels are held: a texture's alpha is part of what is checked.
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) {
      throw StateError('the read-back answered no bytes');
    }
    return (
      rgba: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      width: image.width,
      height: image.height,
    );
  } finally {
    image.dispose();
  }
}

/// What a texture of [width] by [height] pixels shows when it holds [frame], premultiplied BGRA rows of
/// [frameWidth] by [frameHeight] pixels, in its middle and nothing around it, over what [behind] paints at each
/// pixel across (`0xRRGGBB`, opaque), or over nothing when there is no [behind]: composited by arithmetic.
Picture composited({
  required Uint8List frame,
  required int frameWidth,
  required int frameHeight,
  required int width,
  required int height,
  int Function(int x)? behind,
}) {
  final rgba = Uint8List(width * height * 4);
  final left = (width - frameWidth) ~/ 2;
  final top = (height - frameHeight) ~/ 2;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final inside =
          x >= left &&
          x < left + frameWidth &&
          y >= top &&
          y < top + frameHeight;
      final from = inside ? ((y - top) * frameWidth + (x - left)) * 4 : -1;
      final blue = inside ? frame[from] : 0;
      final green = inside ? frame[from + 1] : 0;
      final red = inside ? frame[from + 2] : 0;
      final alpha = inside ? frame[from + 3] : 0;
      final to = (y * width + x) * 4;
      if (behind == null) {
        rgba[to] = red;
        rgba[to + 1] = green;
        rgba[to + 2] = blue;
        rgba[to + 3] = alpha;
      } else {
        final colour = behind(x);
        int over(int channel) => (channel * (255 - alpha) + 127) ~/ 255;
        rgba[to] = red + over((colour >> 16) & 0xff);
        rgba[to + 1] = green + over((colour >> 8) & 0xff);
        rgba[to + 2] = blue + over(colour & 0xff);
        rgba[to + 3] = 255;
      }
    }
  }
  return (rgba: rgba, width: width, height: height);
}

/// How far [shown] is from [expected] over the pixels of [expected], which [shown] holds from its top left corner
/// on: a read-back may be a pixel larger than the box it read, where the box's size is no whole number of pixels.
PictureDifference difference(Picture shown, Picture expected) {
  if (shown.width < expected.width || shown.height < expected.height) {
    throw ArgumentError(
      'the picture read back is ${shown.width} x ${shown.height}, smaller than '
      'the ${expected.width} x ${expected.height} expected',
    );
  }
  var total = 0;
  var greatest = 0;
  for (var y = 0; y < expected.height; y++) {
    var a = y * shown.width * 4;
    var b = y * expected.width * 4;
    for (var n = expected.width * 4; n > 0; n--, a++, b++) {
      final off = (shown.rgba[a] - expected.rgba[b]).abs();
      total += off;
      if (off > greatest) {
        greatest = off;
      }
    }
  }
  return (
    mean: total / (expected.width * expected.height * 4),
    greatest: greatest,
  );
}

/// The pixel of [picture] at [x], [y], as red, green, blue and alpha.
List<int> pixelAt(Picture picture, int x, int y) {
  final at = (y * picture.width + x) * 4;
  return picture.rgba.sublist(at, at + 4);
}
