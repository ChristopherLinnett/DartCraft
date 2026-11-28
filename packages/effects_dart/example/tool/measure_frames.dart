// What a frame costs a phone with the real engine, at the three sizes a phone's frames come in: build the
// example in release with this file as its target (`flutter build apk --release -t tool/measure_frames.dart`),
// start it, and read the rows it prints, each a line `FX4 <json>`, and the same lines in `fx4_rows.jsonl` in its
// temporary folder. It ends itself with `FX4 DONE`. A phone that locks its screen suspends the app, so the phone
// is kept awake by hand.
//
// For each size, a composition of that size with one solid in it:
//
// - `bytes` and `image`: how long one frame call takes from Dart, as bytes and as an image, with the engine
//   rendering the frame and the native side copying it once into memory from the C library's `malloc`. Both are
//   the time the UI isolate waits, and the app is free meanwhile.
// - `render`: how long the engine itself says rendering the same frame takes (`timings`), which has no copy in it.
// - `callLessRender`: the call as bytes less that render. It bounds nothing: `timings` renders without the layer
//   cache, along a path of its own, so the frame call's own render can take less than it or more, and the two
//   medians are of different calls.
//
// The native copy cannot be timed from Dart: no call of the engine does only that, and the copy is the core's
// own, inside its native frame host, which holds no clock of it.

// The rows are this program's output.
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/widgets.dart';

import '../integration_test/support.dart' show foldersIn, makeSolidComposition;

const List<(int, int)> sizes = <(int, int)>[
  (540, 960),
  (1080, 1920),
  (2160, 3840),
];

/// How many times each call is timed at each size, after one that is not.
const int runs = 9;

late final File _rows;

void _row(String part, Map<String, Object?> row) {
  final String line = jsonEncode(<String, Object?>{'part': part, ...row});
  print('FX4 $line');
  _rows.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
}

int _median(List<int> values) => (values.toList()..sort())[values.length ~/ 2];

/// The engine's own median for rendering one frame of [comp] at its first second, in microseconds, as `timings`
/// answers it.
Future<int> _render(EffectsEngine engine, ItemReference comp) async {
  final Map<String, Object?> timings = await engine.timings(
    comp: comp,
    time: 0,
    runs: 5,
  );
  final Object? frame = timings['frame'];
  final Object? median = frame is Map<String, Object?>
      ? frame['wallMedianMs']
      : null;
  if (median is! num) {
    throw StateError('timings answered no wallMedianMs: $timings');
  }
  return (median * 1000).round();
}

Future<void> _size(EffectsEngine engine, (int, int) size) async {
  final ItemReference comp = await makeSolidComposition(
    engine,
    2,
    name: 'Frame ${size.$1}',
    width: size.$1,
    height: size.$2,
  );
  // One of each first, so the engine's own buffers and the decoder's are not counted.
  await engine.frameBytes(comp: comp, time: 0);
  (await engine.frameImage(comp: comp, time: 0)).dispose();
  final List<int> asBytes = <int>[];
  final List<int> asImage = <int>[];
  final Stopwatch clock = Stopwatch();
  for (int taken = 0; taken < runs; taken++) {
    clock
      ..reset()
      ..start();
    final FrameData frame = await engine.frameBytes(comp: comp, time: 0);
    asBytes.add(clock.elapsedMicroseconds);
    if (frame.bytes.length != size.$1 * size.$2 * FrameData.bytesPerPixel) {
      throw StateError('a frame of ${frame.width} by ${frame.height}');
    }
    clock
      ..reset()
      ..start();
    final ui.Image image = await engine.frameImage(comp: comp, time: 0);
    asImage.add(clock.elapsedMicroseconds);
    image.dispose();
  }
  final int render = await _render(engine, comp);
  _row('frame', <String, Object?>{
    'size': '${size.$1}x${size.$2}',
    'frameMB':
        (size.$1 * size.$2 * FrameData.bytesPerPixel / 1048576 * 10).round() /
        10,
    'bytesMicros': asBytes,
    'bytesMedianMicros': _median(asBytes),
    'imageMicros': asImage,
    'imageMedianMicros': _median(asImage),
    'renderMedianMicros': render,
    'callLessRenderMicros': _median(asBytes) - render,
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  _rows = File('${Directory.systemTemp.path}/fx4_rows.jsonl');
  if (_rows.existsSync()) {
    _rows.deleteSync();
  }
  try {
    final Directory scratch = Directory.systemTemp.createTempSync('fx4-');
    final EffectsEngine engine = await EffectsEngine.start(
      folders: foldersIn('${scratch.path}/container'),
    );
    _row('device', <String, Object?>{
      'system':
          '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'baseMB': (ProcessInfo.currentRss / 1048576).round(),
    });
    for (final (int, int) size in sizes) {
      await _size(engine, size);
    }
    await engine.shutDown();
    scratch.deleteSync(recursive: true);
    _row('done', <String, Object?>{});
    print('FX4 DONE');
  } on Object catch (error) {
    _row('failed', <String, Object?>{'error': '$error'});
    print('FX4 FAILED $error');
  }
  exit(0);
}
