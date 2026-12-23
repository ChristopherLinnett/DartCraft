// How large a reply the bridge carries, measured against the stand-in engine: the example built with this file as
// its target, which asks the engine for a reply of each size in turn, one call at a time, and prints a line for
// each, `CORE7 <json>`, and writes the same lines to `core7_rows.jsonl` in its temporary folder. It ends itself
// with the line `CORE7 DONE`, or `CORE7 FAILED` and why; a step that has not answered by [fixedRunLimit] ends it too,
// with an `overdue` row naming that step ([endMeasuring]).
//
// Build and run it (one build at a time), on an Android device in release and on an iOS simulator in debug, which
// is the one build mode a simulator runs:
//
//   flutter build apk --release -t tool/measure_replies.dart
//   adb -s <device> install -r build/app/outputs/flutter-apk/app-release.apk
//   adb -s <device> shell am start -n io.github.christopherlinnett.dartcraft.dart_craft_example/.MainActivity
//   adb -s <device> logcat -d -s flutter | grep CORE7        # read after the app has ended
//
//   flutter run -d <simulator> -t tool/measure_replies.dart  # prints the lines as they come
//
// `--dart-define=CORE7_SIZES=1,8,32` walks the sizes given, in megabytes (1,000,000 bytes), in place of the
// default ones; the word `limit` is the largest reply the bridge carries, `maxReplyBytes`. The bridge refuses a reply
// over `maxReplyBytes`, so where a device itself gives out is found with a copy of the package whose three constants
// are raised.
//
// On Android the walk can be made on a heap with little room, as an app that holds much of its own has: the stand-in
// engine keeps that many megabytes (1,048,576 bytes) of the Java heap in use through the whole walk, which
// `--dart-define=CORE7_HOLD_MB=128` says. A hold the heap cannot give is a typed error and the walk goes on without
// it, which its first row says. A reply that ends the app, as one does when the heap is too full for it, leaves the
// rows written so far.
//
// `--dart-define=CORE7_FRAMES=false` leaves the frames out.
//
// A line is written before each call (`begin`), every five seconds while it is awaited (`waiting`) and after it. So
// a walk that stops at a `begin` or a `waiting` line did not get that size back, and whether its process is still
// there says how: on Android the system ends the app, and on an iPhone near its limit the process can stay with its
// Dart stopped, which writes no further line, the deadline's own included, and never answers.
//
// Each size is one call of the stand-in engine's `big`, which keeps its reply, so what the engine holds is part of
// the process's memory from the size's first call. A row says the size asked, what came back (`ok`) or the typed
// error (`error`), the milliseconds the whole call took (the channel's copy and the decode, which `Isolate.run`
// makes of a reply this large), the process's memory before and after and the most it has held so far, in
// megabytes, and what the platform says is left of its own limit. A call of the engine that follows each size says
// whether the app still answers.
//
// Then a frame of each of the sizes in `_frameSizes`, as bytes, which does not cross as a reply: only its address
// does, so a frame larger than the limit a reply is held to comes back, and the rows say so, with the memory it
// took.

import 'dart:async';
import 'dart:io';

import 'package:app_trip/measuring_run.dart';
import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/main.dart';
import 'package:flutter/widgets.dart';

const _megabyte = 1024 * 1024;

/// The sizes walked when none are given, in megabytes of reply: steps of the size a reply was known to come
/// back at, 30, and of the sizes a phone has failed at.
const _defaultSizes = '1,2,4,8,10,16,24,30,32,40,48,56,64,96,128';

/// The size word for the largest reply the bridge carries. The stand-in's reply is its letters between two quotes.
const _limitWord = 'limit';

/// The frames asked for after the replies: the pixel sizes of a 960 by 540 thumbnail, 1080p portrait, 4K portrait
/// and 8K portrait, which are 2, 8, 33 and 133 MB of pixels.
const _frameSizes = [(540, 960), (1080, 1920), (2160, 3840), (4320, 7680)];

double _mb(int bytes) => (bytes / _megabyte * 10).round() / 10;

/// What the engine's own runtime says of the limit it works under, as the stand-in words it.
Future<Object?> _platformMemory(CraftEngine engine) =>
    engine.request('memory', {});

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  exit(await exitCodeAfter(measureReplies()));
}

/// Walks every size under one deadline, [limit], and says the program's last word. A row here has no part: what it tells
/// is its first key, and the end's rows are written so too.
Future<void> measureReplies({Duration limit = fixedRunLimit}) => measureFixed(
  'CORE7',
  _measure,
  limit: limit,
  written: (kind, row) => switch (kind) {
    'done' => {kind: true},
    'failed' => {kind: row['error']},
    'overdue' => {kind: row},
    _ => row,
  },
);

/// The kind of every row of the walk's own, which is not written: the row is told by its first key.
const _step = 'step';

Future<void> _measure(MeasuringRun run) async {
  const given = String.fromEnvironment(
    'CORE7_SIZES',
    defaultValue: _defaultSizes,
  );
  final engine = await run.on(
    'the engine\'s start',
    () => CraftEngine.start(standInNoun),
  );
  run.row(_step, {
    'device': {
      'system':
          '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'baseMB': _mb(ProcessInfo.currentRss),
      'platform': await run.on(
        'the platform\'s memory',
        () => _platformMemory(engine),
      ),
      'limit': maxReplyBytes,
    },
  });
  const hold = int.fromEnvironment('CORE7_HOLD_MB');
  if (hold > 0) {
    await run.on('the hold of $hold MB', () => _hold(engine, hold, run));
  }
  for (final word in given.split(',')) {
    final bytes = word == _limitWord
        ? maxReplyBytes - 2
        : int.parse(word) * 1000000;
    await run.on('the reply of $bytes bytes', () => _reply(engine, bytes, run));
  }
  for (final (width, height)
      in const bool.fromEnvironment('CORE7_FRAMES', defaultValue: true)
          ? _frameSizes
          : <(int, int)>[]) {
    await run.on(
      'the frame of ${width}x$height',
      () => _frame(engine, width, height, run),
    );
  }
  await run.on('the engine\'s shut down', engine.shutDown);
}

/// Has the engine keep [megabytes] in use through the whole walk.
Future<void> _hold(CraftEngine engine, int megabytes, MeasuringRun run) async {
  Object? held;
  try {
    held = await engine.request('hold', {'bytes': megabytes * 1024 * 1024});
  } on CraftException catch (error) {
    held = {'error': error.message};
  }
  run.row(_step, {'hold': held, 'platform': await _platformMemory(engine)});
}

/// Asks the engine for a reply of [bytes], and then whether it still answers.
Future<void> _reply(CraftEngine engine, int bytes, MeasuringRun run) async {
  final before = ProcessInfo.currentRss;
  run.row(_step, {'begin': bytes});
  final clock = Stopwatch()..start();
  Object? outcome;
  try {
    final watch = Timer.periodic(const Duration(seconds: 5), (_) {
      run.row(_step, {
        'waiting': bytes,
        'ms': clock.elapsedMilliseconds,
        'rssMB': _mb(ProcessInfo.currentRss),
      });
    });
    final Object? reply;
    try {
      reply = await engine.request('big', {'bytes': bytes});
    } finally {
      watch.cancel();
    }
    outcome = {'ok': (reply! as String).length};
  } on CraftException catch (error) {
    outcome = {'error': error.message};
  }
  clock.stop();
  Object? next;
  try {
    next = await engine.request('echo', {'next': true});
  } on CraftException catch (error) {
    next = {'error': error.message};
  }
  run.row(_step, {
    'bytes': bytes,
    ...(outcome as Map<String, Object?>),
    'ms': clock.elapsedMilliseconds,
    'beforeMB': _mb(before),
    'afterMB': _mb(ProcessInfo.currentRss),
    'peakMB': _mb(ProcessInfo.maxRss),
    'platform': await _platformMemory(engine),
    'next': next,
  });
}

/// Asks the engine for a frame of [width] by [height], as bytes.
Future<void> _frame(
  CraftEngine engine,
  int width,
  int height,
  MeasuringRun run,
) async {
  final before = ProcessInfo.currentRss;
  run.row(_step, {'beginFrame': '${width}x$height'});
  final clock = Stopwatch()..start();
  Object? outcome;
  try {
    final frame = await engine.frameBytes({'width': width, 'height': height});
    outcome = {'ok': frame.bytes.length};
  } on CraftException catch (error) {
    outcome = {'error': error.message};
  }
  clock.stop();
  run.row(_step, {
    'frame': '${width}x$height',
    'bytes': width * height * 4,
    ...(outcome as Map<String, Object?>),
    'ms': clock.elapsedMilliseconds,
    'beforeMB': _mb(before),
    'afterMB': _mb(ProcessInfo.currentRss),
    'peakMB': _mb(ProcessInfo.maxRss),
    'platform': await _platformMemory(engine),
  });
}
