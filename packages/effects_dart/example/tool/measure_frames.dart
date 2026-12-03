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
// - `bytesCopyMicros` and `imageCopyMicros`: what the native frame host says its own copy of that frame took, in
//   microseconds. The host times the copy and nothing beside it, and holds the count of the copies it has timed
//   beside the time of its last. This program reads both around each call, of one frame in flight, and keeps the
//   time only for a call that left the count exactly one further on: the copy of the frame it is beside, no other.

// The rows are this program's output.
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../integration_test/support.dart' show foldersIn, makeSolidComposition;

const List<(int, int)> sizes = <(int, int)>[
  (540, 960),
  (1080, 1920),
  (2160, 3840),
];

/// How many times each call is timed at each size, after one that is not.
const int runs = 9;

/// The channel of the example's own native side, which answers what the core's native frame host holds of its copy.
const MethodChannel _copyClock = MethodChannel(
  'effects_dart_example/copy_clock',
);

late final File _rows;

void _row(String part, Map<String, Object?> row) {
  final String line = jsonEncode(<String, Object?>{'part': part, ...row});
  print('FX4 $line');
  _rows.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
}

int _median(List<int> values) => (values.toList()..sort())[values.length ~/ 2];

/// What the native frame host holds of its own copy of a frame: how many it has timed since the process started,
/// and the nanoseconds of its last one. It holds these two whatever reads them, so a frame's path is what it is
/// when nobody measures; nothing of the time crosses with the frame.
Future<(int copies, int lastNanos)> _clock() async {
  final Object? answer = await _copyClock.invokeMethod<Object?>('last');
  if (answer is! Map<Object?, Object?>) {
    throw StateError(
      'the copy clock answered $answer, which is no map of a count and a time',
    );
  }
  final Object? copies = answer['copies'];
  final Object? lastNanos = answer['nanos'];
  if (copies is! int || lastNanos is! int) {
    throw StateError(
      'the copy clock answered $answer, which holds no whole count and whole time',
    );
  }
  return (copies, lastNanos);
}

/// The copy of the one frame sent since [timedBefore] was read, in microseconds, beside the count the clock stands
/// at now. One frame is in flight here, so its copy is the next one the host times, and a count that moved on by
/// anything but one says the time beside it is not that frame's copy: the row is refused rather than told wrongly.
Future<(int copies, int micros)> _copyOfOneFrame(int timedBefore) async {
  final (int copies, int lastNanos) = await _clock();
  if (copies != timedBefore + 1) {
    throw StateError(
      'the host has timed $copies copies, where the one frame sent from $timedBefore called for exactly one',
    );
  }
  return (copies, (lastNanos / 1000).round());
}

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
  final List<int> bytesCopy = <int>[];
  final List<int> imageCopy = <int>[];
  final Stopwatch clock = Stopwatch();
  for (int taken = 0; taken < runs; taken++) {
    int timed = (await _clock()).$1;
    clock
      ..reset()
      ..start();
    final FrameData frame = await engine.frameBytes(comp: comp, time: 0);
    asBytes.add(clock.elapsedMicroseconds);
    if (frame.bytes.length != size.$1 * size.$2 * FrameData.bytesPerPixel) {
      throw StateError('a frame of ${frame.width} by ${frame.height}');
    }
    final (int timedAfterBytes, int copyOfBytes) = await _copyOfOneFrame(timed);
    timed = timedAfterBytes;
    bytesCopy.add(copyOfBytes);
    if (copyOfBytes > asBytes.last) {
      throw StateError(
        'the call took ${asBytes.last} us and its own copy $copyOfBytes us, over it',
      );
    }
    clock
      ..reset()
      ..start();
    final ui.Image image = await engine.frameImage(comp: comp, time: 0);
    asImage.add(clock.elapsedMicroseconds);
    final (int timedAfterImage, int copyOfImage) = await _copyOfOneFrame(timed);
    timed = timedAfterImage;
    imageCopy.add(copyOfImage);
    if (copyOfImage > asImage.last) {
      throw StateError(
        'the call took ${asImage.last} us and its own copy $copyOfImage us, over it',
      );
    }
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
    'bytesCopyMicros': bytesCopy,
    'bytesCopyMedianMicros': _median(bytesCopy),
    'imageMicros': asImage,
    'imageMedianMicros': _median(asImage),
    'imageCopyMicros': imageCopy,
    'imageCopyMedianMicros': _median(imageCopy),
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
