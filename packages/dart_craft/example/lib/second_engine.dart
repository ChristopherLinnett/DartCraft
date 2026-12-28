// What the example's integration tests run in a second Flutter engine of the same process, to see that each
// Flutter engine has engines of its own. The app itself shows one Flutter engine and never runs this.

import 'dart:async';
import 'dart:isolate';

import 'package:dart_craft/dart_craft.dart';
// The bridge itself, to make one that is told of each large reply as it is taken.
// ignore: implementation_imports
import 'package:dart_craft/src/craft_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'counted_frames.dart';
import 'main.dart' show standInNoun;
import 'stand_in.dart';

/// The channel the example's native side answers on the first Flutter engine: `spawn` starts a second Flutter
/// engine on [secondEngine] and answers what it found, `destroy` ends it (on iOS it destroys the context too unless
/// told `destroyContext: false`; what [endWithAnswersOnTheirWay] tells it is when to), `destroyContextKept` (iOS)
/// destroys its context, keeps the object and answers whether it would run again, `secondAlive` (iOS) says whether that
/// Flutter engine is still allocated, and `standIns` counts the stand-in engines the process has `started` and `ended`
/// and the `largeAnswers` they have given, the `big` replies and the frames that are no preview's. `spawn` runs the
/// `entrypoint` of this file it is told, or [secondEngine]; `nativeHeap` answers how many bytes the C library's
/// allocator holds, and `nativeFrees` how many blocks the native side has given back.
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

/// How many answers [engineOfManyAnswers] takes, and how many more are on their way to it as it ends.
const manyAnswers = 6;

/// The entry point of a second Flutter engine that [endWithAnswersOnTheirWay] ends. It takes [manyAnswers] large
/// answers, replies and frames, and then asks for as many again while a job holds its engine's one thread at a gate, so
/// that none of those is given before the gate opens or the engine ends. It tells the native side how many it took,
/// which is all it ever takes, and the gate with the step that opens it.
///
/// It does not wait for the decodes of the replies it took, so its Flutter engine may end while they run.
@pragma('vm:entry-point')
Future<void> engineOfManyAnswers() async {
  WidgetsFlutterBinding.ensureInitialized();
  const second = MethodChannel('dart_craft_example/second');
  var taken = 0;
  final allTaken = Completer<void>();
  void tookOne() {
    if (++taken == manyAnswers) {
      allTaken.complete();
    }
  }

  try {
    final engine = await CraftBridge(
      // Asked to run the decode of each large reply once this Dart has taken it.
      runOffIsolate: <R>(decode) {
        tookOne();
        return Isolate.run(decode);
      },
    ).startEngine(standInNoun);
    await Future.any([
      allTaken.future,
      Future.wait(_askForMany(engine, tookOne), eagerError: true),
    ]);
    final gate = 'the answers of engine ${engine.handle}';
    final job = await engine.startJob('count', {'beats': 1, 'latch': gate});
    job.result.ignore();
    // Its one beat reported, the job has the engine's thread, and waits at the gate once more before it ends.
    final holding = job.progress.first;
    await engine.request('openLatch', {'name': gate, 'to': 1});
    await holding;
    for (final answer in _askForMany(engine)) {
      answer.ignore();
    }
    await second.invokeMethod<void>('found', {
      'handle': engine.handle,
      'taken': taken,
      'gate': gate,
      'step': 2,
    });
  } on CraftException catch (error) {
    await second.invokeMethod<void>('failed', error.message);
  }
}

/// Asks [engine] for [manyAnswers] answers of [manyAnswersBytes] at once, a reply and a frame in turn. [tookFrame] is
/// called for each frame once it is taken; the bridge itself tells of a reply.
List<Future<void>> _askForMany(
  CraftEngine engine, [
  void Function()? tookFrame,
]) => [
  for (var asked = 0; asked < manyAnswers; asked++)
    asked.isEven
        ? engine.request('big', {'bytes': manyAnswersBytes - 2})
        : engine
              .frameBytes({'width': 1024, 'height': 1024})
              .then((_) => tookFrame?.call()),
];

/// Ends the second Flutter engine, whose [engineOfManyAnswers] answered `spawn` with [found], when its engine has given
/// at least [answers] of the [manyAnswers] it was asked for last, and its Dart has taken none of them. That moment is
/// made and not hoped for: the native side opens the gate and waits for the answers on the thread that Dart runs on,
/// and ends the Flutter engine before it lets the thread go.
Future<void> endWithAnswersOnTheirWay(
  Map<String, Object?> found, {
  required int answers,
}) => enginesChannel.invokeMethod<void>('destroy', {
  'gate': found['gate'],
  'step': found['step'],
  'answers': answers,
});
