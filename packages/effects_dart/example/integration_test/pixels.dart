// The pixels of a frame as a test compares them, whichever layout the frame was asked for in: the
// picture the platform's renderer reads of it, and how two pictures differ. A PNG file of its own
// is read here too, as the straight 8-bit RGBA it holds, and two of them held to a tolerance as
// the desktop runner holds them, in its words: the compositor's rule for a render on the GPU
// against the CPU's, which a phone makes against its own CPU's render.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart' show TestFailure;
import 'package:integration_waits/waits.dart';

import 'conformance/corpus.dart' show Tolerance;

/// [straight], rows of red, green, blue and alpha, with each colour multiplied by its alpha, which is
/// how `dart:ui` takes pixels and the only way it does: pixels handed over straight would be read as
/// premultiplied ones, and a translucent one would be another colour.
Uint8List premultiplied(Uint8List straight) {
  final Uint8List pixels = Uint8List.fromList(straight);
  for (int at = 0; at < pixels.length; at++) {
    final int alpha = straight[at | 3];
    if (at & 3 != 3) pixels[at] = (pixels[at] * alpha + 127) ~/ 255;
  }
  return pixels;
}

/// How [pixels] differs from [others], rows of [width] four-byte pixels both, naming the first pixel
/// that does, or null when they are one picture: no byte is further from the other's than the one
/// level two ways of rounding a premultiplied byte can lie apart.
String? pictureDifference(
  Uint8List pixels,
  Uint8List others, {
  required int width,
}) {
  if (pixels.length != others.length) {
    return '${pixels.length} bytes against ${others.length}';
  }
  for (int at = 0; at < pixels.length; at++) {
    if ((pixels[at] - others[at]).abs() > 1) {
      final int pixel = at ~/ 4;
      List<int> of(Uint8List bytes) =>
          bytes.sublist(pixel * 4, pixel * 4 + 4).toList();
      return 'the pixel at ${pixel % width}, ${pixel ~/ width} is ${of(pixels)} against '
          '${of(others)}, premultiplied';
    }
  }
  return null;
}

/// The picture [frame] holds, straight pixels or a PNG, as the platform's renderer reads it. The
/// caller disposes it.
Future<ui.Image> decoded(FrameData frame) async {
  final bool straight = frame.layout == FrameLayout.rgba8Straight;
  final ui.ImmutableBuffer buffer = await answered(
    ui.ImmutableBuffer.fromUint8List(
      straight ? premultiplied(frame.bytes) : frame.bytes,
    ),
    'the frame\'s bytes becoming a buffer',
    endLate: (ui.ImmutableBuffer late) => late.dispose(),
  );
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    final ui.ImageDescriptor opened = straight
        ? ui.ImageDescriptor.raw(
            buffer,
            width: frame.width,
            height: frame.height,
            pixelFormat: ui.PixelFormat.rgba8888,
          )
        : await answered(
            ui.ImageDescriptor.encoded(buffer),
            'the PNG\'s own descriptor',
            endLate: (ui.ImageDescriptor late) => late.dispose(),
          );
    descriptor = opened;
    final ui.Codec frames = await answered(
      opened.instantiateCodec(),
      'the codec that opens the frame',
      endLate: (ui.Codec late) => late.dispose(),
    );
    codec = frames;
    return (await answered(
      frames.getNextFrame(),
      'the first frame of the codec',
      endLate: (ui.FrameInfo late) => late.image.dispose(),
    )).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

/// The bytes of [picture] in [format], the renderer's own premultiplied red, green, blue and alpha
/// when none is given. A PNG made so holds a translucent pixel's colour only as near as its
/// premultiplied bytes do.
Future<Uint8List> pixelsOf(
  ui.Image picture, {
  ui.ImageByteFormat format = ui.ImageByteFormat.rawRgba,
}) async {
  final ByteData? bytes = await answered(
    picture.toByteData(format: format),
    'the picture read back as ${format.name}',
  );
  if (bytes == null) {
    throw StateError('the picture cannot be read back as ${format.name}');
  }
  return Uint8List.sublistView(bytes);
}

/// A raster of straight 8-bit RGBA: four bytes a pixel, red first, the levels a PNG file holds.
final class Raster {
  const Raster(this.width, this.height, this.pixels);

  final int width;
  final int height;
  final Uint8List pixels;
}

/// The pixels [file]'s PNG holds, as straight 8-bit RGBA with its size, or null when the file is
/// no PNG the renderer reads. The renderer is asked for the levels as they stand, which is the
/// file's own wherever its alpha is full or none — which is where a render's PNG is one level or
/// the other, a translucent pixel kept as near as the renderer rounds it. A file of more than
/// 8 bits a channel comes back down to the 8 the tolerance counts in, the renderer's own read.
Future<Raster?> straightPng(File file) async {
  final ui.ImmutableBuffer buffer;
  try {
    buffer = await answered(
      ui.ImmutableBuffer.fromUint8List(
        await answered(file.readAsBytes(), 'the PNG file read from its place'),
      ),
      'the file\'s bytes becoming a buffer',
      endLate: (ui.ImmutableBuffer late) => late.dispose(),
    );
  } on TestFailure {
    rethrow;
  } on Exception {
    return null;
  }
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    final ui.ImageDescriptor opened = await answered(
      ui.ImageDescriptor.encoded(buffer),
      'the PNG file\'s own descriptor',
      endLate: (ui.ImageDescriptor late) => late.dispose(),
    );
    descriptor = opened;
    final ui.Codec frames = await answered(
      opened.instantiateCodec(),
      'the codec that opens the PNG file',
      endLate: (ui.Codec late) => late.dispose(),
    );
    codec = frames;
    final ui.FrameInfo frame = await answered(
      frames.getNextFrame(),
      'the first frame of the PNG file',
      endLate: (ui.FrameInfo late) => late.image.dispose(),
    );
    final ui.Image picture = frame.image;
    try {
      final ByteData? levels = await answered(
        picture.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
        'the picture\'s levels read back straight',
      );
      if (levels == null) return null;
      return Raster(
        picture.width,
        picture.height,
        Uint8List.sublistView(levels),
      );
    } finally {
      picture.dispose();
    }
  } on TestFailure {
    rethrow;
  } on Exception {
    return null;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

/// The failures of two PNGs' pixels, [actual] against [reference], in the desktop runner's words:
/// each pixel is over when any channel is further than the tolerance's levels from the reference's,
/// no more than its fraction of the pixels may be over, and none may be further than its cap. A
/// file that does not read, and two of another size, are each one failure told before a pixel is
/// counted.
Future<List<String>> pixelFailures(
  File actual,
  File reference,
  Tolerance tolerance,
) async {
  final Raster? ours = await straightPng(actual);
  if (ours == null) return <String>['cannot read ${actual.path}'];
  final Raster? theirs = await straightPng(reference);
  if (theirs == null) return <String>['cannot read ${reference.path}'];
  if (ours.width != theirs.width || ours.height != theirs.height) {
    return <String>[
      "size ${ours.width}x${ours.height} is not the reference's "
          '${theirs.width}x${theirs.height}',
    ];
  }
  int over = 0;
  int furthest = 0;
  final int total = ours.width * ours.height;
  for (int pixel = 0; pixel < total; pixel++) {
    int worst = 0;
    for (int channel = pixel * 4; channel < pixel * 4 + 4; channel++) {
      final int distance = (ours.pixels[channel] - theirs.pixels[channel])
          .abs();
      if (distance > worst) worst = distance;
    }
    if (worst > furthest) furthest = worst;
    if (worst > tolerance.levels) over++;
  }
  final double fraction = total == 0 ? 0.0 : over / total;
  return <String>[
    if (fraction > tolerance.allowedFraction)
      '$over of $total pixels are more than ${tolerance.levels} levels from '
          "the reference's: ${(fraction * 100).toStringAsFixed(3)}% where "
          '${(tolerance.allowedFraction * 100).toStringAsFixed(3)}% is allowed',
    if (furthest > tolerance.cap)
      "a pixel is $furthest levels from the reference's, past the "
          '${tolerance.cap} allowed',
  ];
}
