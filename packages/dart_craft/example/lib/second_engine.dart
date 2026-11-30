// What the example's integration tests run in a second Flutter engine of the same process, to see that each
// Flutter engine has engines of its own. The app itself shows one Flutter engine and never runs this.

import 'dart:async';

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'counted_frames.dart';
import 'main.dart' show standInNoun;
import 'stand_in.dart';

/// The channel the example's native side answers on the first Flutter engine: `spawn` starts a second Flutter
/// engine on [secondEngine] and answers what it found, `destroy` ends it (on iOS it destroys the context too unless
/// told `destroyContext: false`), `destroyContextKept` (iOS) destroys its context, keeps the object and answers whether
/// it would run again, `secondAlive` (iOS) says whether that Flutter engine is still allocated, and `standIns` counts
/// the stand-in engines the process has started and ended. `spawn` runs the `entrypoint` of this file it is told, or
/// [secondEngine]; `nativeHeap` answers how many bytes the C library's allocator holds, and `nativeFrees` how many
/// blocks the native side has given back.
const enginesChannel = MethodChannel('dart_craft_example/engines');

/// How many replies [secondEngine] is sent and does not take.
const leftReplies = 8;

/// The frames this Flutter engine's Dart holds as bytes, which the end of its isolate group must free.
final _held = <Uint8List>[];

/// The entry point of the second Flutter engine: it starts a stand-in engine of its own, calls it, leaves a preview
/// playing and a job running for the Flutter engine's detach to end, holds five frames as bytes, leaves [leftReplies]
/// replies it does not take, and tells the native side the handle it got and the handles it sees running.
@pragma('vm:entry-point')
Future<void> secondEngine() async {
  WidgetsFlutterBinding.ensureInitialized();
  const second = MethodChannel('dart_craft_example/second');
  try {
    final engine = await CraftEngine.start(standInNoun);
    final echoed = await engine.request('echo', {'from': 'second'});
    // The frames and the play come before the job: the job's work holds the engine's one thread, which a frame needs
    // too.
    final frames = await holdCountedFrames(engine.handle, 5);
    _held.addAll(frames.held);
    await leaveReplies(engine.handle, leftReplies);
    final preview = await PreviewController.create(
      engine,
      pixelSize: const Size(64, 64),
    );
    await preview.play(standInSource(), from: 0, framesPerSecond: 30);
    final job = await engine.startJob('count', {'beats': 6000, 'ms': 10});
    job.result.ignore();
    final running = await CraftEngine.running();
    await second.invokeMethod<void>('found', {
      'handle': engine.handle,
      'echoed': echoed,
      'running': [for (final found in running) found.handle],
      'frames': frames.addresses,
    });
  } on CraftException catch (error) {
    await second.invokeMethod<void>('failed', error.message);
  }
}

/// How many bytes each answer of [engineOfManyAnswers] holds.
const manyAnswersBytes = 4 * 1024 * 1024;

/// How many answers [engineOfManyAnswers] has on their way to it at any moment.
const manyAnswers = 6;

/// The entry point of a second Flutter engine that is ended while answers are on their way to it: it asks its engine
/// for large replies and for frames held as bytes, [manyAnswers] at a time and without end, so some of them have been
/// made, some sent and some taken whenever its Flutter engine goes.
@pragma('vm:entry-point')
Future<void> engineOfManyAnswers() async {
  WidgetsFlutterBinding.ensureInitialized();
  const second = MethodChannel('dart_craft_example/second');
  try {
    final engine = await CraftEngine.start(standInNoun);
    for (var asker = 0; asker < manyAnswers; asker++) {
      unawaited(_askWithoutEnd(engine));
    }
    await second.invokeMethod<void>('found', {'handle': engine.handle});
  } on CraftException catch (error) {
    await second.invokeMethod<void>('failed', error.message);
  }
}

Future<void> _askWithoutEnd(CraftEngine engine) async {
  for (;;) {
    try {
      await engine.request('big', {'bytes': manyAnswersBytes - 2});
      await engine.frameBytes({'width': 1024, 'height': 1024});
    } on CraftException {
      return;
    }
  }
}
