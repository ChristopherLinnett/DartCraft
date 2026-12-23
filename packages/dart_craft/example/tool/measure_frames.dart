// What a frame costs a phone in memory and time, measured against the stand-in engine: build the example in
// release with this file as its target (`flutter build apk --release -t tool/measure_frames.dart`), start it,
// and read the rows it prints, each a line `CORE34 <json>`, and the same lines in `core34_rows.jsonl` in its
// temporary folder. It ends itself with `CORE34 DONE`, or `CORE34 FAILED` and why; a part that has not answered by
// [fixedRunLimit] ends it too, with an `overdue` row naming that part ([endMeasuring]). A phone that locks its screen
// suspends the app, so the app it is built into keeps the screen on, or the phone is kept awake by hand.
//
// - `steady`: frames as bytes at thirty a second for ten seconds, each kept until the next arrives, as an app
//   that shows them keeps them, or let go at once; how many frames are still allocated after each, at the end,
//   after five idle seconds and once the app allocates again.
// - `burst`: ten 4K frames held as bytes, the most memory they took, and whether they are back after they are
//   dropped: with the app idle, with the app drawing, and once it allocates again.
// - `flat`: a hundred frames of one form, taken one straight after another and each let go at once, and how much
//   more memory the process held, and how many byte frames were still allocated, after every tenth of them, at
//   the end, and after a wait; then five hundred, which tell memory that is held back for a while from memory
//   that grows with every frame.
// - `copy`: how long the native side's copy of a frame into C memory takes, by size.
// - `call`: how long one frame call takes from Dart, as bytes and as an image, by size.
//
// How many frames are still allocated is counted, not read off the process's size: a frame's memory is freed in
// the collection that takes the list that views it, which is the collection that clears a weak reference to that
// list.

import 'dart:io';
import 'dart:typed_data';

import 'package:app_trip/measuring_run.dart';
import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/main.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

const _megabyte = 1024 * 1024;
const _sizes = [(540, 960), (1080, 1920), (2160, 3840)];

/// How much memory the process holds beyond [base], in megabytes to one decimal place.
double _extra(int base) =>
    ((ProcessInfo.currentRss - base) / _megabyte * 10).round() / 10;

Map<String, Object?> _sized((int, int) size) => {
  'width': size.$1,
  'height': size.$2,
};

/// The byte frames a part has taken, each held weakly: one the collector has taken has had its memory freed.
final List<WeakReference<Uint8List>> _watched = [];

/// The frame an app that shows frames is showing: kept here, where no compiler can let it go early.
FrameData? _showing;

void _watch(FrameData frame) => _watched.add(WeakReference(frame.bytes));

/// How many of the watched frames are still allocated.
int _allocated() {
  _watched.removeWhere((frame) => frame.target == null);
  return _watched.length;
}

/// Makes garbage until the collector has run several times over, as an app's own allocations would make it.
Future<void> _nudge() async {
  for (var round = 0; round < 10; round++) {
    var garbage = <Uint8List>[];
    for (var made = 0; made < 32; made++) {
      garbage.add(Uint8List(256 * 1024));
    }
    garbage = [];
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

int _median(List<int> values) => (values.toList()..sort())[values.length ~/ 2];

Future<void> _steady(
  CraftEngine engine,
  MeasuringRun run, {
  required bool kept,
}) async {
  const size = (1080, 1920);
  const frames = 300;
  const everySecond = 30;
  await engine.frameBytes(_sized(size));
  await _nudge();
  await Future<void>.delayed(const Duration(seconds: 1));
  _watched.clear();
  final base = ProcessInfo.currentRss;
  var peak = 0.0;
  final allocated = <int>[];
  final clock = Stopwatch()..start();
  for (var taken = 1; taken <= frames; taken++) {
    final frame = await engine.frameBytes(_sized(size));
    _watch(frame);
    // An app that shows the frame keeps it until the next one arrives.
    if (kept) _showing = frame;
    // It also builds a frame of its own for each, after which Flutter tells the collector the app is idle.
    SchedulerBinding.instance.scheduleFrame();
    allocated.add(_allocated());
    final extra = _extra(base);
    if (extra > peak) peak = extra;
    final due =
        Duration(microseconds: taken * 1000000 ~/ everySecond) - clock.elapsed;
    if (due > Duration.zero) await Future<void>.delayed(due);
  }
  final seconds = clock.elapsedMilliseconds / 1000;
  // The frame still shown reads right to its last pixel.
  final shown = _showing;
  final intact =
      shown == null ||
      (shown.bytes[0] == 25 && shown.bytes[shown.bytes.length - 1] == 0xff);
  _showing = null;
  final atEnd = _allocated();
  await Future<void>.delayed(const Duration(seconds: 5));
  final afterIdle = _allocated();
  final extraAfterIdle = _extra(base);
  await _nudge();
  run.row('steady', {
    'size': '${size.$1}x${size.$2}',
    'frameMB': (size.$1 * size.$2 * 4 / _megabyte * 10).round() / 10,
    'frames': frames,
    'seconds': seconds,
    'each': kept ? 'kept until the next arrives' : 'let go at once',
    'lastReadRight': intact,
    'allocatedMost': allocated.reduce((a, b) => a > b ? a : b),
    'allocatedMedian': _median(allocated),
    'allocatedAfterEveryThirtieth': [
      for (var at = everySecond - 1; at < frames; at += everySecond)
        allocated[at],
    ],
    'allocatedAtEnd': atEnd,
    'allocatedAfter5sIdle': afterIdle,
    'allocatedOnceAllocating': _allocated(),
    'peakExtraMB': peak,
    'extraMBAfter5sIdle': extraAfterIdle,
    'extraMBOnceAllocating': _extra(base),
  });
}

Future<void> _flat(
  MeasuringRun run,
  String form,
  (int, int) size,
  Future<void> Function() takeAndLetGo, {
  int frames = 100,
}) async {
  // Once first, so the engine's own copy of its frame and the decoder's own buffers are not counted as growth.
  await takeAndLetGo();
  await _nudge();
  await Future<void>.delayed(const Duration(seconds: 1));
  _watched.clear();
  final base = ProcessInfo.currentRss;
  var peak = 0.0;
  var allocatedMost = 0;
  final everyTenth = <double>[];
  final allocatedEveryTenth = <int>[];
  for (var taken = 1; taken <= frames; taken++) {
    await takeAndLetGo();
    final extra = _extra(base);
    if (extra > peak) peak = extra;
    final allocated = _allocated();
    if (allocated > allocatedMost) allocatedMost = allocated;
    if (taken % (frames ~/ 10) == 0) {
      everyTenth.add(extra);
      allocatedEveryTenth.add(allocated);
    }
  }
  final atEnd = _extra(base);
  await Future<void>.delayed(const Duration(seconds: 1));
  final afterOneSecond = _extra(base);
  await Future<void>.delayed(const Duration(seconds: 2));
  final afterThreeSeconds = _extra(base);
  final allocatedAfterThreeSeconds = _allocated();
  await _nudge();
  run.row('flat', {
    'form': form,
    'size': '${size.$1}x${size.$2}',
    'frameMB': (size.$1 * size.$2 * 4 / _megabyte * 10).round() / 10,
    'frames': frames,
    'baseMB': (base / _megabyte).round(),
    'peakExtraMB': peak,
    'extraMBEveryTenth': everyTenth,
    'extraMBAtEnd': atEnd,
    'extraMBAfter1s': afterOneSecond,
    'extraMBAfter3s': afterThreeSeconds,
    'extraMBAfterNudge': _extra(base),
    // Counted for the byte frames alone: an image's memory is freed by the call that made it.
    if (form == 'bytes') ...{
      'allocatedMost': allocatedMost,
      'allocatedAfterEveryTenth': allocatedEveryTenth,
      'allocatedAfter3s': allocatedAfterThreeSeconds,
      'allocatedAfterNudge': _allocated(),
    },
  });
}

Future<void> _burst(CraftEngine engine, MeasuringRun run) async {
  const size = (2160, 3840);
  const frameMB = 2160 * 3840 * 4 / _megabyte;
  await engine.frameBytes(_sized(size));
  await _nudge();
  await Future<void>.delayed(const Duration(seconds: 1));
  _watched.clear();
  final base = ProcessInfo.currentRss;
  var held = <FrameData>[];
  final whileHeld = <double>[];
  for (var taken = 0; taken < 10; taken++) {
    final frame = await engine.frameBytes(_sized(size));
    _watch(frame);
    held.add(frame);
    whileHeld.add(_extra(base));
  }
  final peak = _extra(base);
  // Every frame still reads right while it is held.
  final intact = held.every(
    (frame) =>
        frame.bytes[0] == 25 && frame.bytes[frame.bytes.length - 1] == 0xff,
  );
  final allocatedWhileHeld = _allocated();
  held = [];
  // With the app idle: nothing allocates and nothing is drawn.
  await Future<void>.delayed(const Duration(seconds: 5));
  final allocatedAfterIdle = _allocated();
  final extraAfterIdle = _extra(base);
  // With the app drawing, and so told that it is idle after every frame of its own, but allocating next to nothing.
  final drawing = Stopwatch()..start();
  while (drawing.elapsedMilliseconds < 5000) {
    SchedulerBinding.instance.scheduleFrame();
    await Future<void>.delayed(const Duration(milliseconds: 16));
  }
  final allocatedAfterDrawing = _allocated();
  final extraAfterDrawing = _extra(base);
  // An app that goes on working allocates, and the collector runs: this is the wait an app sees. Back means every
  // frame freed.
  int? backWorkingMs;
  var allocatedBytes = 0;
  final working = Stopwatch()..start();
  while (working.elapsedMilliseconds < 20000) {
    if (_allocated() == 0) {
      backWorkingMs = working.elapsedMilliseconds;
      break;
    }
    var garbage = <Uint8List>[];
    for (var made = 0; made < 8; made++) {
      garbage.add(Uint8List(256 * 1024));
      allocatedBytes += 256 * 1024;
    }
    garbage = [];
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  run.row('burst', {
    'size': '${size.$1}x${size.$2}',
    'frames': 10,
    'frameMB': (frameMB * 10).round() / 10,
    'baseMB': (base / _megabyte).round(),
    'extraMBAsEachWasHeld': whileHeld,
    'peakExtraMB': peak,
    'allReadRight': intact,
    'allocatedWhileHeld': allocatedWhileHeld,
    'allocatedAfter5sIdle': allocatedAfterIdle,
    'extraMBAfter5sIdle': extraAfterIdle,
    'allocatedAfter5sDrawing': allocatedAfterDrawing,
    'extraMBAfter5sDrawing': extraAfterDrawing,
    'backOnceAllocatingMs': backWorkingMs,
    'allocatedMBUntilBack': (allocatedBytes / _megabyte).round(),
    'allocatedAtEnd': _allocated(),
    'extraMBAtEnd': _extra(base),
  });
}

Future<void> _copy(CraftEngine engine, MeasuringRun run) async {
  for (final size in _sizes) {
    final reply = await engine.request('copyCost', {
      ..._sized(size),
      'reps': 9,
    }) as Map<String, Object?>;
    final copies = (reply['copyMicros']! as List<Object?>).cast<int>();
    final allocations = (reply['allocateMicros']! as List<Object?>).cast<int>();
    run.row('copy', {
      'size': '${size.$1}x${size.$2}',
      'bytes': reply['bytes'],
      'copyMicros': copies,
      'copyMedianMicros': _median(copies),
      'allocateMedianMicros': _median(allocations),
    });
  }
}

Future<void> _call(CraftEngine engine, MeasuringRun run) async {
  for (final size in _sizes) {
    final asBytes = <int>[];
    final asImage = <int>[];
    final clock = Stopwatch();
    for (var taken = 0; taken < 9; taken++) {
      clock
        ..reset()
        ..start();
      await engine.frameBytes(_sized(size));
      asBytes.add(clock.elapsedMicroseconds);
      clock
        ..reset()
        ..start();
      final image = await engine.frameImage(_sized(size));
      asImage.add(clock.elapsedMicroseconds);
      image.dispose();
    }
    run.row('call', {
      'size': '${size.$1}x${size.$2}',
      'asBytesMedianMicros': _median(asBytes),
      'asImageMedianMicros': _median(asImage),
    });
    await _nudge();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  exit(await exitCodeAfter(measureFrames()));
}

/// Runs every part under one deadline, [limit], and says the program's last word.
Future<void> measureFrames({Duration limit = fixedRunLimit}) =>
    measureFixed('CORE34', _measure, limit: limit);

/// Every part in turn, each named in [run] as a whole: a name around each call of a part would be in its figures.
Future<void> _measure(MeasuringRun run) async {
  final engine = await run.on(
    'the engine\'s start',
    () => CraftEngine.start(standInNoun),
  );
  run.row('device', {
    'system': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    'baseMB': (ProcessInfo.currentRss / _megabyte).round(),
  });
  Future<void> flat(
    String form,
    (int, int) size,
    Future<void> Function() takeAndLetGo, {
    int frames = 100,
  }) => run.on(
    'flat, $frames as $form at ${size.$1}x${size.$2}',
    () => _flat(run, form, size, takeAndLetGo, frames: frames),
  );
  Future<void> bytes((int, int) size, {int frames = 100}) => flat(
    'bytes',
    size,
    () async => _watch(await engine.frameBytes(_sized(size))),
    frames: frames,
  );
  Future<void> image((int, int) size, {int frames = 100}) => flat(
    'image',
    size,
    () async => (await engine.frameImage(_sized(size))).dispose(),
    frames: frames,
  );

  await run.on('copy', () => _copy(engine, run));
  await run.on('call', () => _call(engine, run));
  await run.on('burst', () => _burst(engine, run));
  await run.on('steady, kept', () => _steady(engine, run, kept: true));
  await run.on('steady, let go', () => _steady(engine, run, kept: false));
  for (final size in [(1080, 1920), (2160, 3840)]) {
    await bytes(size);
    await image(size);
  }
  const longer = (1080, 1920);
  await bytes(longer, frames: 500);
  await image(longer, frames: 500);
  await run.on('the engine\'s shut down', engine.shutDown);
}
