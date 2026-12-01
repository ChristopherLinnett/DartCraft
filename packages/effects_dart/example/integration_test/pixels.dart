// The pixels of a frame as a test compares them, whichever layout the frame was asked for in: the
// picture the platform's renderer reads of it, and how two pictures differ.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';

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
  final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
    straight ? premultiplied(frame.bytes) : frame.bytes,
  );
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = straight
        ? ui.ImageDescriptor.raw(
            buffer,
            width: frame.width,
            height: frame.height,
            pixelFormat: ui.PixelFormat.rgba8888,
          )
        : await ui.ImageDescriptor.encoded(buffer);
    codec = await descriptor.instantiateCodec();
    return (await codec.getNextFrame()).image;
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
  final ByteData? bytes = await picture.toByteData(format: format);
  if (bytes == null) {
    throw StateError('the picture cannot be read back as ${format.name}');
  }
  return Uint8List.sublistView(bytes);
}
