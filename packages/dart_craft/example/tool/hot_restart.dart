// A hot restart for real, which no test can make: run the example in debug with this file as its target
// (`flutter run -d <device> -t tool/hot_restart.dart`), wait for the line `CORE56 STARTED`, press `R`, and read
// what the Dart that restarted prints, to `CORE34 DONE`.
//
// The first Dart starts the stand-in engine and three jobs on it:
// - one it hears the answer of, and says so to the native side, as every job's Dart does;
// - one whose answer it hears but never gets to say so, as a Dart that restarts in the moment a job ends does not;
// - one still running when it is restarted.
//
// The Dart that restarted finds the engine still running, and must find the second job, with its answer, and the
// third, whose progress goes on and whose answer arrives; the first is not found again.
//
// It holds five frames as bytes, each in native memory that a counting free stands in for, and says where they are in
// a file of the app's temporary folder, to `LC2 FRAMES STARTED`. The Dart that restarted must find each of them freed
// exactly once, by the finalizers of the isolate group that held them, to `LC2 FRAMES DONE`.
//
// It is sent four large replies that it does not take, as a reply is that Flutter dropped, and says how many blocks the
// native side has given back and how many bytes the allocator holds in a file of the same folder, to `CORE18 STARTED`.
// From then on it asks another engine for large replies and frames without end, so some are on their way to it whenever
// it is restarted. The Dart that restarted must find that the native side gave back the four, and none of them twice,
// which would end the process, to `CORE18 DONE`. It says what the allocator holds more, which a restart that leaves
// nothing adds to as well: 14 to 21 MiB either way on an Android emulator, and nothing on an iOS simulator.
//
// It also shuts down an engine twice while its end is held up for eight seconds, and is restarted meanwhile; the Dart
// that restarted shuts that engine down a third time, which must answer only once the end is due, to `LC2 WAIT`.
//
// It also makes two previews of the engine, one showing a frame and one playing, and says how many pacer threads
// the native side runs, to `CORE56 STARTED`. The Dart that restarted holds none of them: its first preview must end
// both natively, with the play's pacer thread, a second preview must end nothing, and both must draw, to
// `CORE56 DONE`. The native side notes the end of the earlier previews in the device's log, under `dart_craft`.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';
// The generated API, to shut down a handle the new Dart holds no engine object for.
// ignore: implementation_imports
import 'package:dart_craft/src/generated/bridge.g.dart';
// The bridge itself, to make one whose Dart never tells the native side that it heard an answer.
// ignore: implementation_imports
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft_example/counted_frames.dart';
import 'package:dart_craft_example/main.dart';
import 'package:dart_craft_example/second_engine.dart';
import 'package:dart_craft_example/stand_in.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

// The package's own test support, which counts frees by address: one definition of it.
import '../../test/support/native_blocks.dart';

/// The frames this Dart holds as bytes, which the isolate group's shutdown must free.
final _held = <Uint8List>[];

/// Where the Dart that restarts is told which blocks the one before held.
final _heldAddresses = File('${Directory.systemTemp.path}/lc2_held_frames.txt');

/// A messenger whose Dart never gets to say that it heard a job's answer.
final class _NeverTells implements BinaryMessenger {
  _NeverTells(this.inner);

  final BinaryMessenger inner;

  @override
  Future<ByteData?> send(String channel, ByteData? message) async =>
      channel == 'dev.flutter.pigeon.dart_craft.CraftBridgeApi.forgetJob'
      ? null
      : inner.send(channel, message);

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      inner.setMessageHandler(channel, handler);

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    ui.PlatformMessageResponseCallback? callback,
  ) async {
    // What the messenger's own method has given way to.
    ui.channelBuffers.push(channel, data, callback ?? (_) {});
  }
}

Future<void> _start() async {
  final engine = await CraftEngine.start(standInNoun);
  // The Dart that never says so goes first: the bridge that listens last is the one the job events reach.
  final untold =
      await (await CraftBridge(
            binaryMessenger: _NeverTells(
              ServicesBinding.instance.defaultBinaryMessenger,
            ),
          ).runningEngines())
          .singleWhere((found) => found.handle == engine.handle)
          .startJob('count', {'beats': 2, 'ms': 10});
  await untold.result;
  final heard = await engine.startJob('count', {'beats': 1});
  await heard.result;
  // So do the frames, which are asked of the engine's one thread as well.
  final frames = await holdCountedFrames(engine.handle, _heldFrames);
  _held.addAll(frames.held);
  await _heldAddresses.writeAsString(frames.addresses.join('\n'));
  // The previews come before the running job: its work holds the engine's one thread, which a frame needs too.
  final showing = await PreviewController.create(
    engine,
    pixelSize: const Size(270, 480),
  );
  await showing.show(standInSource(), seconds: 1);
  final playing = await PreviewController.create(
    engine,
    pixelSize: const Size(270, 480),
  );
  await playing.play(standInSource(), from: 0, framesPerSecond: 30);
  final running = await engine.startJob('count', {'beats': 200, 'ms': 50});
  await running.progress.first;
  print(
    'CORE34 STARTED engine ${engine.handle}: heard and said so ${heard.id}, '
    'heard and never said so ${untold.id}, running ${running.id}',
  );
  print('LC2 FRAMES STARTED held ${_held.length} frames as bytes');
  await _leave();
  await _startEnding();
  print(
    'CORE56 STARTED previews with textures ${showing.handle.textureId} and '
    '${playing.handle.textureId}, the second playing; pacer threads '
    '${await _pacerThreads()}',
  );
}

const _heldFrames = 5;

/// How many replies the first Dart is sent and does not take.
const _leftReplies = 4;

/// Where the Dart that restarts is told what the native side had given back, and what the allocator held, before.
final _leftFile = File('${Directory.systemTemp.path}/core18_left_replies.txt');

Future<int> _nativeFrees() async =>
    (await enginesChannel.invokeMethod<int>('nativeFrees'))!;

Future<int> _nativeHeap() async =>
    (await enginesChannel.invokeMethod<int>('nativeHeap'))!;

/// Is sent the replies this Dart does not take, and from then on has answers on their way to it, of an engine of their
/// own, since the running job holds the other's one thread. The Dart that restarts ends it.
Future<void> _leave() async {
  final asked = await CraftEngine.start(standInNoun);
  final heap = await _nativeHeap();
  final frees = await _nativeFrees();
  await leaveReplies(asked.handle, _leftReplies);
  final now = await _nativeFrees();
  await _leftFile.writeAsString('$now $heap ${asked.handle}');
  final line = 'x' * leftReplyBytes;
  for (var asker = 0; asker < manyAnswers; asker++) {
    _askWithoutEnd(asked, line).ignore();
  }
  print(
    'CORE18 STARTED left $_leftReplies replies untaken; the native side gave '
    'back ${now - frees} blocks meanwhile',
  );
}

/// Asks [engine] for a large reply and a frame held as bytes, one after the other and without end. Neither is decoded
/// on an isolate of its own: the tool that restarts this Dart ends every other isolate first, and one that comes and
/// goes meanwhile may hold it up.
Future<void> _askWithoutEnd(CraftEngine engine, String line) async {
  for (;;) {
    await engine.mcp(line);
    await engine.frameBytes({'width': 1024, 'height': 1024});
  }
}

/// What the native side gave back of what it sent the Dart before: the replies that Dart did not take at the least, and
/// beside them the answers that were on their way to it.
Future<void> _leftAfterRestart() async {
  if (!_leftFile.existsSync()) {
    print('CORE18 NONE: no earlier Dart left replies');
    return;
  }
  final [frees, heap, handle] = _leftFile
      .readAsStringSync()
      .split(' ')
      .map(int.parse)
      .toList();
  _leftFile.deleteSync();
  await CraftBridgeApi().shutDown(handle);
  final clock = Stopwatch()..start();
  while (await _nativeFrees() - frees < _leftReplies &&
      clock.elapsed < const Duration(seconds: 10)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  await Future<void>.delayed(const Duration(milliseconds: 500));
  final freed = await _nativeFrees() - frees;
  final grew = await _nativeHeap() - heap;
  if (freed < _leftReplies) {
    // The wait had its ten seconds and the answers kept coming: fewer than the left replies came
    // back, which is the one thing this check exists to say no about. Frees past the four are the
    // answers on their way, and stand.
    print(
      'CORE18 FAILED the native side gave back only $freed blocks of the '
      '$_leftReplies left; the allocator holds ${grew ~/ 1024} KiB more than '
      'before them',
    );
    return;
  }
  print(
    'CORE18 FOUND the native side gave back $freed blocks since: the '
    '$_leftReplies left and ${freed - _leftReplies} of the answers on their '
    'way; the allocator holds ${grew ~/ 1024} KiB more than before them',
  );
  print('CORE18 DONE');
}

/// Where the Dart that restarts is told which engine was ending when its predecessor went, and when that end is due.
final _endingFile = File('${Directory.systemTemp.path}/lc2_ending_engine.txt');

/// How long the engine that is ending is held up, so that the restart is made while it ends.
const _endHoldMs = 8000;

/// Starts an engine whose end is held up for [_endHoldMs], and shuts it down twice, the second while the first is
/// still ending: both answers go to a Dart that is restarted before the end.
Future<void> _startEnding() async {
  final ending = await CraftEngine.start(standInNoun);
  final busy = await ending.startJob('count', {
    'beats': 1,
    'ms': 0,
    'hold': _endHoldMs,
  });
  busy.result.ignore();
  await busy.progress.first;
  final dueAt = DateTime.now().millisecondsSinceEpoch + _endHoldMs;
  unawaited(ending.shutDown().then<void>((_) {}, onError: (Object _) {}));
  while ((await CraftEngine.running(noun: standInNoun))
      .any((found) => found.handle == ending.handle)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  unawaited(ending.shutDown().then<void>((_) {}, onError: (Object _) {}));
  await _endingFile.writeAsString('${ending.handle} $dueAt');
  print(
    'LC2 WAIT STARTED engine ${ending.handle} ending, a second shutDown waiting',
  );
}

/// A shut down made by the Dart that restarted, of the engine the one before it was ending: it answers only once the
/// end is due, and the replies the old Dart never heard harmed nothing.
Future<void> _endingAfterRestart() async {
  if (!_endingFile.existsSync()) {
    print('LC2 WAIT NONE: no earlier Dart left an engine ending');
    return;
  }
  final [handle, dueAt] = _endingFile
      .readAsStringSync()
      .split(' ')
      .map(int.parse)
      .toList();
  _endingFile.deleteSync();
  final askedAt = DateTime.now().millisecondsSinceEpoch;
  await CraftBridgeApi().shutDown(handle);
  final answeredAt = DateTime.now().millisecondsSinceEpoch;
  final running = [
    for (final found in await CraftEngine.running(noun: standInNoun))
      found.handle,
  ];
  print(
    'LC2 WAIT a shutDown made after the restart answered '
    '${askedAt >= dueAt - 500
        ? 'TOO LATE TO TELL, the end was already due'
        : answeredAt >= dueAt - 500
        ? 'once the end was due'
        : 'BEFORE THE END WAS DUE'}'
    '; engine $handle running: ${running.contains(handle)}',
  );
}

/// How often the finalizers of the isolate group that held [_heldFrames] frames freed each block: once, for each.
Future<void> _framesAfterRestart() async {
  if (!_heldAddresses.existsSync()) {
    print('LC2 FRAMES NONE: no earlier Dart left its frames');
    return;
  }
  final blocks = CountedBlocks();
  for (final line in _heldAddresses.readAsLinesSync()) {
    blocks.watch(int.parse(line), firstWord: standInFirstWord);
  }
  _heldAddresses.deleteSync();
  // The old isolate group's finalizers run as it is shut down, which is when the restart is made.
  await collectUntil(
    () => !blocks.counts.contains(0),
    timeout: const Duration(seconds: 10),
  );
  await collectHard();
  print(
    'LC2 FRAMES FOUND ${blocks.addresses.length} blocks, each freed: '
    '${[for (final address in blocks.addresses) blocks.frees(address)]}',
  );
  print('LC2 FRAMES DONE');
}

const _probe = MethodChannel('dart_craft_example/probe');

Future<int?> _pacerThreads() => _probe.invokeMethod<int>('pacerThreads');

/// What the Dart that restarted finds of the previews the one before it made, which it holds none of.
Future<void> _previewsAfterRestart(CraftEngine engine) async {
  print('CORE56 FOUND pacer threads ${await _pacerThreads()}');
  final first = await PreviewController.create(
    engine,
    pixelSize: const Size(270, 480),
  );
  // A pacer's thread ends a moment after its play does.
  var threads = await _pacerThreads();
  for (var tries = 0; tries < 20 && threads != 0; tries++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    threads = await _pacerThreads();
  }
  print(
    'CORE56 FIRST texture ${first.handle.textureId}; pacer threads $threads',
  );
  final second = await PreviewController.create(
    engine,
    pixelSize: const Size(270, 480),
  );
  final drawn = [
    for (final preview in [first, second])
      (await preview.show(standInSource(), seconds: 2))?.seconds,
  ];
  print(
    'CORE56 SECOND texture ${second.handle.textureId}; both draw: $drawn; '
    'statuses ${first.handle.status.value.state.name} '
    '${second.handle.status.value.state.name}',
  );
  await first.dispose();
  await second.dispose();
  print('CORE56 DONE');
}

Future<void> _find(CraftEngine engine, Future<void> ending) async {
  final found = await engine.jobs();
  print(
    'CORE34 FOUND engine ${engine.handle}: '
    '${[for (final job in found) job.id]}',
  );
  for (final job in found) {
    final reports = <int>[];
    job.progress.listen((progress) => reports.add(progress.done));
    final Object? answer;
    try {
      answer = await job.result;
    } on CraftException catch (error) {
      print('CORE34 FAILED job ${job.id}: $error');
      continue;
    }
    final inOrder = [...reports]..sort();
    print(
      'CORE34 RESULT job ${job.id}: $answer after ${reports.length} reports '
      '${reports.isEmpty ? '' : 'from ${reports.first} to ${reports.last}, '}'
      '${'$inOrder' == '$reports' ? 'in order' : 'OUT OF ORDER'}',
    );
  }
  // What the native side has been told was heard, it lists no more.
  await Future<void>.delayed(const Duration(milliseconds: 300));
  print('CORE34 LEFT ${[for (final job in await engine.jobs()) job.id]}');
  await _framesAfterRestart();
  await _previewsAfterRestart(engine);
  await ending;
  final before = await engine.recovery();
  await engine.shutDown();
  // The end is one rule: a second shut down succeeds, recovery answers as before, and any other call is refused.
  await engine.shutDown();
  final after = await engine.recovery();
  var refused = 'ANSWERED';
  try {
    await engine.request('echo', {});
  } on InternalErrorException catch (error) {
    refused = error.message.split(':').first;
  }
  print(
    'LC2 END second shutDown ok; recovery as before: '
    '${after.journal.join() == before.journal.join()}; a call after it: '
    '$refused',
  );
  print('CORE34 DONE');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  final running = await CraftEngine.running(noun: standInNoun);
  if (running.isEmpty) {
    await _start();
  } else {
    // Asked first: the wait below can run longer than the end has left to run, and a shut down made
    // after the end is due says nothing; its answer is still waited for where it was.
    final ending = _endingAfterRestart();
    // The engine the Dart before asked without end is ended first, which leaves the one this Dart is to find.
    await _leftAfterRestart();
    await _find((await CraftEngine.running(noun: standInNoun)).last, ending);
  }
}
