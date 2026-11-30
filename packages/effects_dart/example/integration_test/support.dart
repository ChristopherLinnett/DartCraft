// What the integration tests of the example share: how long a test waits, how it waits for a
// listenable, the folders an engine is started in, the files an export left in a folder, the
// composition of one solid that a test renders, exports, previews or measures, and the pixels a test
// reads back.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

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

/// Whether this report of the engine says its render is under way: it counts some frames written
/// and a total it has not reached. A test that ends the export on the line after such a report
/// reads the end while the render runs, and may then say what its output holds — in one sentence,
/// [windDownRemoves].
bool renderUnderWay(Progress? report) =>
    report != null &&
    report.total > 0 &&
    report.done > 0 &&
    report.done < report.total;

/// The one sentence for what a test that ends an export on the line after [renderUnderWay]'s
/// report guarantees of its output, which every such test says the same way: the engine's own
/// report at the ask counted frames written against a total it cannot have reached in the moment
/// before it — all the export's remaining frames would have had to fit there — so the end was
/// read while the render ran. The wind-down of an export read with work left removes what it had
/// written; only an end that met an answer already on its way from a finished export keeps the
/// finished file at the output, and the report rules that moment out.
const String windDownRemoves =
    'the engine\'s own report counted frames written and a total it cannot '
    'have reached in the moment before this end: the render was under way when '
    'the end was read, and the wind-down removes what had been written';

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
