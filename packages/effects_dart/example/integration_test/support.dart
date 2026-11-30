// What the integration tests of the example share: how long a test waits, how it waits for a
// listenable, the folders an engine is started in, the files an export left in a folder, the
// composition of one solid that a test renders, exports, previews or measures, and the pixels a test
// reads back.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// How long a test waits for what an engine is sure to answer before it fails
/// instead: nothing here is allowed to wait for good.
const Duration patience = Duration(seconds: 30);

/// Completes when [listenable] next tells its listeners, and fails rather than
/// waits for good when it does not, within [within].
Future<void> nextChangeOf(Listenable listenable, {Duration within = patience}) {
  final Completer<void> told = Completer<void>();
  void listener() {
    if (!told.isCompleted) told.complete();
  }

  listenable.addListener(listener);
  return told.future
      .timeout(within)
      .whenComplete(() => listenable.removeListener(listener));
}

/// Folders inside [container], laid out as an app that names its own does.
Folders foldersIn(String container, {String? config}) => Folders(
  container: container,
  config: config ?? '$container/config',
  cache: '$container/cache',
  models: '$container/models',
  staged: '$container/staged',
  fonts: const <String>[],
);

/// The names of what [folder] holds, a folder as well as a file, in their order.
List<String> namesIn(Directory folder) => <String>[
  for (final FileSystemEntity entity in folder.listSync())
    entity.uri.pathSegments.lastWhere((String part) => part.isNotEmpty),
]..sort();

/// The names of what [folder] holds, a folder as well as a file, that start with [prefix].
List<String> filesStarting(Directory folder, String prefix) => <String>[
  for (final String name in namesIn(folder))
    if (name.startsWith(prefix)) name,
];

/// The frames a composition of [seconds] seconds has at the 30 frames a second [makeSolidComposition]
/// makes it with.
int framesOf(int seconds) => seconds * 30;

/// Everything a test may hold of the end of an export it asked to end, which every test that ends
/// an export holds the same way. An export asked to end ends one of two ways, and no report the
/// engine gave before the ask can tell a test in advance which it will be: no report says where an
/// ask made after it lands against an export that may answer done before the ask is read. A cancel
/// read while the call runs ends the export as cancelled even where the engine finished the work
/// and answered it, and the engine's wind-down removes what the export had written, even had it
/// finished writing; an ask that meets an answer already on its way from a finished export ends
/// cancelled with that finished file standing at the output; and an ask read too late to catch
/// anything changes nothing, and the export ends done with its file. So: an export asked to end
/// ends cancelled, and then its output holds no file, or the finished file, and never part of one;
/// or it ends done, and its output holds the finished file. [endedDone] says which of the two the
/// test was answered, from the end it was given and never from a report.
///
/// How a finished output is told from a part of one differs by the format a test exports to:
///
/// - a PNG sequence, for which [pngFrames] gives the count, is told by its frames and its last
///   one: a finished sequence holds [pngFrames] frames beside the name the export was given, with
///   the file of frame [pngFrames] among them; a sequence of fewer frames is part of one, and is
///   named as such here.
/// - a movie is told by nothing a test of this package can see: it has no player, and the engine
///   answers nothing about a file it has left. So a movie's output is held to its one file — for
///   an export told done, the file standing there, and for one told cancelled, that file either
///   standing or gone, with nothing beside it under its name. A standing file of a cancelled
///   export is the finished file by the contract above, and that no test here can tell it from a
///   part of one, or from nothing more than its name and presence, is why this holds no more.
void expectEndedExport({
  required Directory out,
  required String name,
  required bool endedDone,
  int? pngFrames,
}) {
  if (pngFrames case final int frames) {
    final String base = name.substring(0, name.length - '.png'.length);
    final String lastFrame = '${base}_${frames.toString().padLeft(5, '0')}.png';
    final List<String> written = filesStarting(out, '${base}_');
    if (!endedDone && written.isEmpty) {
      // The wind-down removed what had been written; nothing was there to remove as well.
      return;
    }
    expect(
      written,
      hasLength(frames),
      reason:
          'an export asked to end leaves no file, or the finished one, and '
          'never part of one: ${written.length} of $frames frames stand here',
    );
    expect(
      written,
      contains(lastFrame),
      reason: 'the whole sequence holds its last frame, $lastFrame',
    );
    return;
  }
  final List<String> written = filesStarting(out, name);
  if (endedDone) {
    expect(
      written,
      <String>[name],
      reason: 'an export that ends done holds its finished file at the output',
    );
  } else {
    expect(
      written.length <= 1 && (written.isEmpty || written.single == name),
      isTrue,
      reason:
          'the movie an export asked to end left stands there whole, by the '
          'contract, or the output holds no file of it at all — never a part '
          'of one, and never a second file',
    );
  }
}

/// Makes a composition named [name] in [engine], of [seconds] seconds at 30 frames a second and
/// [width] by [height] pixels, with one solid of [color] in it, of [solidWidth] by [solidHeight]
/// pixels when they are given and of the composition's size when not, and answers the composition.
Future<ItemReference> makeSolidComposition(
  EffectsEngine engine,
  int seconds, {
  String name = 'Export',
  int width = 640,
  int height = 360,
  CraftColor color = const RgbColor(0.2, 0.4, 0.6),
  int? solidWidth,
  int? solidHeight,
}) async {
  final Object? made = await engine.comp.new_(
    name: name,
    width: width,
    height: height,
    frameRate: 30,
    duration: seconds,
  );
  await engine.layer.newSolid(
    name: 'Fill',
    color: color,
    width: solidWidth,
    height: solidHeight,
  );
  return ItemReference.id(
    ((made! as Map<String, Object?>)['comp']! as num).toInt(),
  );
}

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
