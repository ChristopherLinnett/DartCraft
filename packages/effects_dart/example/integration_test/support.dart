// What the integration tests of the example share: how long a test waits, how it waits for a
// listenable, the folders an engine is started in, the files an export left in a folder, the
// composition of one solid that a test renders, exports, previews or measures, a picture an engine
// imports, and the pixels a test reads back.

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

/// Whether the job that answers [result] ended done, and `false` when it ended cancelled: the two
/// ends a job asked to end may have. Any other end is thrown as it is, and so is a wait that
/// outlasts [within].
Future<bool> endsDone(
  Future<Object?> result, {
  Duration within = patience,
}) async {
  try {
    await result.timeout(within);
    return true;
  } on CancelledException {
    return false;
  }
}

/// Everything a test may hold of the end of an export it asked to end, which every test that ends
/// an export holds the same way. Which of its two endings an ask meets is no moment a report
/// before the ask could tell: the export answers done, or cancelled, and [endedDone] says which
/// it was, from the end the test was given and never from a report. What the output then holds is
/// the contract the docs of EffectsEngine.export say: none of what the export wrote, or its whole
/// finished file — never part of one, and never a second file beside it.
///
/// How an output is told differs by the format a test exports to:
///
/// - a PNG sequence, for which [pngFrames] gives the count, is told by its frames and its last
///   one: a finished sequence holds [pngFrames] frames beside the name the export was given, with
///   the file of frame [pngFrames] among them; a sequence of fewer frames is part of one, and is
///   named as such here.
/// - a movie is told by the engine itself: with [movie] — an [EffectsEngine] that sees the folder
///   and the figures of the whole file, given as `width`, `height` and `frames` — every file
///   standing at the output is read back by expectFinishedMovie, so a part of a movie, or another
///   file at that name, fails by name.
Future<void> expectEndedExport({
  required Directory out,
  required String name,
  required bool endedDone,
  int? pngFrames,
  ({EffectsEngine engine, int width, int height, int frames})? movie,
}) async {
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
  if (movie != null && written.isNotEmpty) {
    await expectFinishedMovie(
      movie.engine,
      path: '${out.path}/$name',
      width: movie.width,
      height: movie.height,
      frames: movie.frames,
    );
  }
}

/// Reads the file at [path] back through [engine] — imported as footage, its metadata asked —
/// and holds it to a finished movie: video, not missing, [width] by [height], exactly [frames]
/// frames, and H.264. This is how a movie standing at an export's output is told to be that
/// export's own whole file: a truncated movie answers other frames or no footage, and a file
/// that is no movie at all is not imported as footage, and either fails here by name.
Future<void> expectFinishedMovie(
  EffectsEngine engine, {
  required String path,
  required int width,
  required int height,
  required int frames,
}) async {
  final Object? imported = await engine.file.import_(paths: <String>[path]);
  final Object? item =
      ((imported! as Map<String, Object?>)['items']! as List<Object?>).single;
  final Map<String, Object?> probed =
      (await engine.item.metadata(
            item: ItemReference.id((item! as num).toInt()),
          ))!
          as Map<String, Object?>;
  final Map<String, Object?> footage = probed['item']! as Map<String, Object?>;
  expect(footage, containsPair('hasVideo', true));
  expect(footage, containsPair('missing', false));
  expect(footage, containsPair('width', width));
  expect(footage, containsPair('height', height));
  expect(
    footage,
    containsPair('frames', frames),
    reason:
        'a movie standing at an export\'s output is that export\'s whole '
        'file, with every frame it was asked to render',
  );
  expect(footage['codec'], startsWith('H.264'));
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

/// The bytes of a PNG of [color], 64 pixels square: a picture an engine imports.
Future<Uint8List> pngOf(ui.Color color) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  ui.Canvas(
    recorder,
  ).drawRect(const ui.Rect.fromLTWH(0, 0, 64, 64), ui.Paint()..color = color);
  final ui.Image image = await recorder.endRecording().toImage(64, 64);
  final ByteData png = (await image.toByteData(
    format: ui.ImageByteFormat.png,
  ))!;
  return Uint8List.sublistView(png);
}
