// What the integration tests of the example share: the folders an engine is started in, a document
// that reads nothing a test did not bring about, the files an export left in a folder, the composition of one solid that a test renders, exports, previews or
// measures, a picture an engine imports, and the pixels a test reads back. The waits themselves —
// how long one may wait, and the one helper of each kind of wait — stand in
// `package:integration_waits`, which this file hands on with its own.

export 'package:integration_waits/waits.dart';

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/engine_platforms.dart';
import 'package:flutter/foundation.dart' show ByteData, Uint8List;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

/// Folders inside [container], laid out as an app that names its own does.
Folders foldersIn(String container, {String? config}) => Folders(
  container: container,
  config: config ?? '$container/config',
  cache: '$container/cache',
  models: '$container/models',
  staged: '$container/staged',
  fonts: const <String>[],
);

/// A document over an engine started in [folders], and the core's own engine, the same one: a
/// document that reads nothing more once a [EffectsDocument.refresh] of it has been answered, but
/// for what is done or lands after that. It ends its engine as the test ends.
///
/// It is for a test that shows what a document has *not* read. A document reads again on each word
/// of its engine's background tasks, and two words come with no task behind them
/// (`CraftEngine.tasks`): this Dart's own, to each listener as it begins, and the native side's,
/// once it has heard that this Dart listens. The second comes in its own time, however many rounds
/// a test has waited for by then, and nothing of the document says whether it came. So here the
/// test is the first to listen, before there is a document, and waits for that word; and it listens
/// on until the test ends, so the document joins a subscription that stays open and is told this
/// Dart's own word alone, as it is made and so before the first round asked of it begins.
///
/// A subscription that something else holds open has said its first word already: the wait for it
/// then fails by name.
Future<({EffectsDocument document, CraftEngine core})> documentAtRest(
  Folders folders,
) async {
  final CraftEngine core = await made(
    CraftEngine.start(effectsNoun, folders: folders),
    'the started engine',
    end: (held) => held.shutDown(),
  );
  // The first word is this Dart's own, and the second the native side's.
  int words = 0;
  final Completer<void> nativeSpoke = Completer<void>();
  final StreamSubscription<TaskEvent> telling = core.tasks.listen((_) {
    if (++words == 2) nativeSpoke.complete();
  });
  addTearDown(
    () => answered(telling.cancel(), 'the end of the test\'s own listening'),
  );
  await answered(
    nativeSpoke.future,
    'the native side\'s first word of the engine\'s tasks',
  );
  final EffectsDocument document = await made(
    EffectsDocument.running().then(
      (List<EffectsDocument> found) => found.single,
    ),
    'the document of the started engine',
    end: (held) => held.dispose(),
  );
  return (document: document, core: core);
}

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

/// How the name of the hidden folder an export renders in begins, as the docs of
/// `EffectsEngine.export` give it.
const String exportFolderStart = '.craftbridge-export-';

/// The names of the files the exports into [folder] are rendering: each lies in the hidden folder
/// of its export until it is whole.
List<String> renderingIn(Directory folder) => <String>[
  for (final String own in filesStarting(folder, exportFolderStart))
    ..._filesUnder(Directory('${folder.path}/$own')),
]..sort();

/// The names of the files under [folder], at any depth, and none once it has gone: an export takes
/// its folder away as it ends, which a test that looks meanwhile may meet.
List<String> _filesUnder(Directory folder) {
  try {
    return <String>[
      for (final FileSystemEntity entity in folder.listSync(recursive: true))
        if (entity is File) entity.uri.pathSegments.last,
    ];
  } on PathNotFoundException {
    return const <String>[];
  }
}

/// The frames a composition of [seconds] seconds has at the 30 frames a second [makeSolidComposition]
/// makes it with.
int framesOf(int seconds) => seconds * 30;

/// What [call] is refused with, which must be a failure of the type [T]: [what] names the call, and
/// a call that is taken fails the test in its words.
Future<T> refusalOf<T extends CraftException>(
  Future<Object?> call,
  String what,
) async {
  try {
    await answered(call, what);
  } on T catch (refusal) {
    return refusal;
  }
  fail('the engine took $what, where it was to refuse it');
}

/// The words of the engine's refusal of [key], a key [method] does not take: the method, the key, and
/// [takes], the keys the method takes in the order the refusal recites them, which a test reads from
/// the generated method table, or for a frame from the keys of its request.
String refusedUnknownKey(String method, String key, List<String> takes) =>
    '`$method`: unknown parameter(s) `$key`; it takes '
    '${takes.map((String each) => '`$each`').join(', ')}';

/// Whether the job that answers [result] ended done, and `false` when it ended cancelled: the two
/// ends a job asked to end may have. Any other end is thrown as it is, and so is a wait that
/// outlasts [within], in [what]'s words.
Future<bool> endsDone(
  Future<Object?> result, {
  String what = 'the ended export',
  Duration within = patience,
}) async {
  try {
    await answered(result, what, within: within);
    return true;
  } on CancelledException {
    return false;
  }
}

/// Whether [file] holds exactly [bytes] still: how a test tells a file that stands as it stood
/// before an export from one the export wrote. A file that is not there does not stand untouched.
bool standsUntouched(File file, List<int> bytes) {
  if (!file.existsSync()) {
    return false;
  }
  final Uint8List read = file.readAsBytesSync();
  if (read.length != bytes.length) {
    return false;
  }
  for (final (int at, int byte) in read.indexed) {
    if (byte != bytes[at]) {
      return false;
    }
  }
  return true;
}

/// Everything a test may hold of the end of an export it asked to end, which every test that ends
/// an export holds the same way. Which of its two endings an ask meets is no moment a report
/// before the ask could tell: the export answers done, or cancelled, and [endedDone] says which
/// it was, from the end the test was given and never from a report. What the output then holds is
/// the contract the docs of EffectsEngine.export say: nothing of a cancelled export's where nothing
/// stood, and the whole finished file of one that ended done, with no second file beside it. The
/// hidden folder an export rendered in is gone after either ending, so no other export may be
/// rendering into [out] when this is asked.
///
/// How a finished output is told differs by the format a test exports to:
///
/// - a PNG sequence, for which [pngFrames] gives the count, is told by its frames: a finished
///   sequence holds each of them, numbered from 0, beside the name the export was given.
/// - a movie is told by the engine itself: with [movie] — an [EffectsEngine] that sees the folder
///   and the figures of the whole file, given as `width`, `height` and `frames` — the file at the
///   output is read back by expectFinishedMovie, so a part of a movie, or another file at that
///   name, fails by name.
///
/// Where a file stood at the output before the export, [stood] is what it held: a cancelled export
/// leaves that file as it was, or the finished new one where that had taken its place, which only
/// [movie] can tell.
Future<void> expectEndedExport({
  required Directory out,
  required String name,
  required bool endedDone,
  int? pngFrames,
  ({EffectsEngine engine, int width, int height, int frames})? movie,
  List<int>? stood,
}) async {
  assert(
    stood == null || movie != null,
    'a finished file that replaced another is told by the engine alone',
  );
  expect(
    filesStarting(out, exportFolderStart),
    isEmpty,
    reason: 'an export that has ended leaves no folder it rendered in',
  );
  // What is shared by every name an export may write: a sequence's frames are named after it.
  final String base = name.substring(0, name.lastIndexOf('.'));
  final List<String> written = filesStarting(out, base);
  if (stood == null && !endedDone) {
    expect(
      written,
      isEmpty,
      reason: 'a cancelled export leaves nothing where nothing stood',
    );
    return;
  }
  if (stood != null && standsUntouched(File('${out.path}/$name'), stood)) {
    expect(
      endedDone,
      isFalse,
      reason:
          'the file stands as it was: the export never replaced it, so it '
          'cannot have ended done',
    );
    expect(written, <String>[
      name,
    ], reason: 'the export left nothing beside the file that stood there');
    return;
  }
  if (pngFrames case final int frames) {
    expect(written, <String>[
      for (int frame = 0; frame < frames; frame++)
        '${base}_${'$frame'.padLeft(5, '0')}.png',
    ], reason: 'a sequence that ends done holds every frame, and no more');
    return;
  }
  expect(
    written,
    <String>[name],
    reason:
        'an export that ends done, or that replaced a file before its cancel, '
        'holds its finished file at the output',
  );
  if (movie != null) {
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
/// that is no movie at all is not imported as footage, and either fails here by name. Answers the
/// footage, for a test that looks at its pictures too.
Future<ItemReference> expectFinishedMovie(
  EffectsEngine engine, {
  required String path,
  required int width,
  required int height,
  required int frames,
}) async {
  final Object? imported = await answered(
    engine.file.import_(paths: <String>[path]),
    'the imported file',
  );
  final List<Object?> items =
      (imported! as Map<String, Object?>)['items']! as List<Object?>;
  expect(
    items,
    hasLength(1),
    reason: '$path is no movie the engine imports: $imported',
  );
  final ItemReference movie = ItemReference.number(
    (items.single! as num).toInt(),
  );
  final Map<String, Object?> probed =
      (await answered(engine.item.metadata(item: movie), 'the metadata'))!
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
  return movie;
}

/// Makes a composition named [name] in [engine], of [seconds] seconds at 30 frames a second and
/// [width] by [height] pixels, with nothing in it, and answers the composition, which the engine
/// makes the active one.
Future<ItemReference> makeComposition(
  EffectsEngine engine,
  int seconds, {
  String name = 'Export',
  int width = 640,
  int height = 360,
}) async {
  final Object? made = await answered(
    engine.comp.new_(
      name: name,
      width: width,
      height: height,
      frameRate: 30,
      duration: seconds,
    ),
    'the made composition',
  );
  return ItemReference.number(
    ((made! as Map<String, Object?>)['comp']! as num).toInt(),
  );
}

/// Makes a composition as [makeComposition] does, with one solid of [color] in it, of
/// [solidWidth] by [solidHeight] pixels when they are given and of the composition's size when
/// not, and answers the composition.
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
  final ItemReference made = await makeComposition(
    engine,
    seconds,
    name: name,
    width: width,
    height: height,
  );
  await answered(
    engine.layer.newSolid(
      name: 'Fill',
      color: color,
      width: solidWidth,
      height: solidHeight,
    ),
    'the added solid layer',
  );
  return made;
}

/// The control of [controls] named [name].
TemplateControl controlNamed(List<TemplateControl> controls, String name) =>
    controls.singleWhere((TemplateControl control) => control.name == name);

/// The words the engine answers a call on a template instance that has gone with, after the
/// identity it names. Nothing of this package writes them: they are the engine's.
const String goneWords =
    'no longer exists: its project was replaced, or an undo, a history jump '
    'or a delete removed it';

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

/// The texture [textureId] as a test lays it out, in a repaint boundary of its own, so that what
/// it shows can be read back through [shownPixels].
Widget textureOnScreen(int textureId) => RepaintBoundary(
  child: Texture(textureId: textureId, filterQuality: FilterQuality.none),
);

/// What the texture [texture] finds shows now, the one texture on the screen when it is left out,
/// read back as Flutter composited it, with [pixelRatio] pixels to each point of the screen.
///
/// The texture is read through the repaint boundary that holds it and nothing else, as
/// [textureOnScreen] and the example editor's preview pane lay it out, by the boundary's own
/// `toImage`: that reads the layer a profile build keeps as a debug one does, where
/// `captureImage` of `flutter_test` and a render object's `debugLayer` read one that only a debug
/// build keeps. So a test that reads the screen this way runs on a phone's profile build too. A
/// texture laid out in no such boundary fails here by name, in a debug build as in a profile one.
Future<FrameData> shownPixels(
  WidgetTester tester, {
  Finder? texture,
  double pixelRatio = 1,
}) async {
  final Finder shown = texture ?? find.byType(Texture);
  final RenderRepaintBoundary? holder = boundaryHolding(tester, shown);
  if (holder == null) {
    throw TestFailure(
      '$shown is laid out in no repaint boundary of its own, so what it shows '
      'cannot be read back in a profile build',
    );
  }
  final ui.Image screen = await answered(
    holder.toImage(pixelRatio: pixelRatio),
    'the screen, captured',
    endLate: (ui.Image late) => late.dispose(),
  );
  try {
    return await readBack(screen);
  } finally {
    screen.dispose();
  }
}

/// The repaint boundary that holds the texture [texture] finds and nothing else, through which
/// [shownPixels] reads what it shows, or `null` when the texture is laid out in none.
RenderRepaintBoundary? boundaryHolding(WidgetTester tester, Finder texture) {
  final RenderBox box = tester.renderObject<RenderBox>(texture);
  final RenderObject? holder = box.parent;
  return holder is RenderRepaintBoundary && holder.size == box.size
      ? holder
      : null;
}

/// The pixels of [image] as the frame's own layout, read back after drawing it once: an image
/// reaches the GPU when it is first drawn, and a read before that fails.
Future<FrameData> readBack(ui.Image image) async {
  final ByteData rgba = await _rasterBytes(
    image.width,
    image.height,
    (ui.Canvas canvas) => canvas.drawImage(image, ui.Offset.zero, ui.Paint()),
    ui.ImageByteFormat.rawStraightRgba,
  );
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
}

/// The bytes of a PNG of [color], 64 pixels square: a picture an engine imports.
Future<Uint8List> pngOf(ui.Color color) async => Uint8List.sublistView(
  await _rasterBytes(
    64,
    64,
    (ui.Canvas canvas) => canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 64, 64),
      ui.Paint()..color = color,
    ),
    ui.ImageByteFormat.png,
  ),
);

/// The bytes in [format] of what [paint] draws on a canvas, rasterized to an image of [width] by
/// [height]. The recording is let go as soon as the image is asked of it, since the raster task
/// holds what it draws from; the image is let go once it is read, or as it comes after its wait
/// gave up.
Future<ByteData> _rasterBytes(
  int width,
  int height,
  void Function(ui.Canvas canvas) paint,
  ui.ImageByteFormat format,
) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  paint(ui.Canvas(recorder));
  final ui.Picture picture = recorder.endRecording();
  final Future<ui.Image> rasterizing = picture.toImage(width, height);
  picture.dispose();
  final ui.Image image = await answered(
    rasterizing,
    'the picture rasterized to an image',
    endLate: (ui.Image late) => late.dispose(),
  );
  try {
    return (await answered<ByteData?>(
      image.toByteData(format: format),
      'the image read back as ${format.name}',
    ))!;
  } finally {
    image.dispose();
  }
}
