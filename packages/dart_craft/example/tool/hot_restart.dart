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
// It makes one of two CORE18 scenarios, told apart by `--dart-define=hot_restart_flavor`, and never both in one
// process. `left`, which is the run when none is named: it is then sent four large replies that it does not take, as
// a reply is that Flutter dropped, and says what the native side had given back and the handle of the engine they
// were asked of, to `CORE18 STARTED`. No second Flutter engine is started and no answers are on their way in this
// run, so from that file on the only blocks the native side has left to give back are those four: the Dart that
// restarted must find the native side gave back those four and no other block, none of them twice, which would end
// the process, to `CORE18 DONE`. Fewer than the four, or a fifth block, is `CORE18 FAILED` in words and no
// `CORE18 DONE`. It needs no wait for a count to settle and no reading of what the allocator holds, because nothing
// else in this process is dying to free anything.
//
// `traffic` (`--dart-define=hot_restart_flavor=traffic`): it ends a second Flutter engine while large replies and
// frames are on their way to its Dart, and says what it saw — how many blocks the native side gave back while that
// engine was started, ran and ended, and what the allocator holds where it held before that engine was started — to
// `CORE18 SEEN`. That is a sight and no judgement: it says no DONE and no FAILED. A process counts frees and cannot
// say which block any one of them was of, and that engine's own engine, previews and answers are among the blocks it
// counts and frees, so no count of them can be the rule. That every block on its way goes back exactly once as the
// Dart it was made for ends is held where a block can be named, on each platform: `BlockDeliveryTest` in Kotlin and
// `BlockDeliveryTests` in Swift, each running the host's own detach and end before a memory that counts each
// address it gives back. `dropped_blocks_test` on a device counts the blocks that came back over the engines and
// isolates it ends — at least how many, never which — and `block_session_test` holds Dart's own take of every
// block before it is read or freed. This flavour leaves no replies, so it says nothing more of CORE18 after the
// restart.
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

/// Which CORE18 scenario this run makes, named on the command line as `--dart-define=hot_restart_flavor=traffic`.
const String _flavor = String.fromEnvironment(
  _flavorDefine,
  defaultValue: _leftFlavor,
);

/// The define the two CORE18 scenarios are told apart by, as this tool's other runs are told apart by a define.
const String _flavorDefine = 'hot_restart_flavor';

/// The scenario that leaves replies untaken and checks what the native side gives back of them, which is the run
/// when no flavour is named.
const String _leftFlavor = 'left';

/// The scenario that ends a Flutter engine while answers are on their way to it, and says what it saw.
const String _trafficFlavor = 'traffic';

/// How many replies the first Dart is sent and does not take.
const _leftReplies = 4;

/// Where the Dart that restarts is told how many blocks the native side had given back before those replies were
/// made, and which engine they were asked of.
final _leftFile = File('${Directory.systemTemp.path}/core18_left_replies.txt');

Future<int> _nativeFrees() async =>
    (await enginesChannel.invokeMethod<int>('nativeFrees'))!;

Future<int> _nativeHeap() async =>
    (await enginesChannel.invokeMethod<int>('nativeHeap'))!;

/// The CORE18 this Dart makes, which is the flavour the command line named, and never both of them at once.
///
/// As `left`, and as the run stands when none is named, it is sent the replies it does not take, of an engine of its
/// own since the running job holds the other's one thread, and writes what the native side had given back before
/// them. As `traffic` it ends a Dart that has answers on their way to it, and says what it saw.
Future<void> _leave() async {
  if (_flavor == _trafficFlavor) {
    await _traffic();
    return;
  }
  final asked = await CraftEngine.start(standInNoun);
  final before = await _nativeFrees();
  await leaveReplies(asked.handle, _leftReplies);
  await _leftFile.writeAsString('$before ${asked.handle}');
  print(
    'CORE18 STARTED left $_leftReplies replies of ${leftReplyBytes ~/ 1024} KiB untaken, with no answers on '
    'their way in this process; the native side had given back $before blocks before them',
  );
}

/// Ends a Dart that has answers on their way to it, and says what the native side gave back and what the allocator
/// holds.
///
/// This is a sight and no judgement. The count is read before that Flutter engine was started, so that none of its
/// blocks are outside it, and it holds that engine's own engine, previews and taken answers along with the answers
/// on their way; a process counts frees and cannot say which block any one of them was of, so no count of it can be
/// the rule that none was kept. That rule is held where a block can be named and a memory counts what it gives back,
/// on each platform: `BlockDeliveryTest` in Kotlin and `BlockDeliveryTests` in Swift, each running the host's own
/// detach and end before a memory that counts each address. `dropped_blocks_test` on a device ends engines and
/// isolates that have answers on their way too, and counts their frees: at least how many blocks came back, never
/// which. `block_session_test` holds Dart's own side of the count, every block taken before it is read or freed.
/// This line says SEEN and says no more.
Future<void> _traffic() async {
  final frees = await _nativeFrees();
  final held = await _nativeHeap();
  await enginesChannel.invokeMapMethod<String, Object?>('spawn', {
    'entrypoint': 'engineOfManyAnswers',
  });
  // The first batch of its answers is made, sent or taken by now: the rest are on their way when it goes.
  await Future<void>.delayed(const Duration(milliseconds: 60));
  await enginesChannel.invokeMethod<void>('destroy');
  // The blocks go back as that Dart's engines and sessions end, and as the answers reach an isolate that runs no
  // more. The count grows for a while and then stops, which is when there is nothing more to be seen.
  final clock = Stopwatch()..start();
  var seen = await _nativeFrees();
  var stoppedAt = clock.elapsedMilliseconds;
  while (clock.elapsedMilliseconds < 20000) {
    final now = await _nativeFrees();
    if (now != seen) {
      seen = now;
      stoppedAt = clock.elapsedMilliseconds;
    } else if (clock.elapsedMilliseconds - stoppedAt >= 500) {
      break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  final holds = await _nativeHeap();
  print(
    'CORE18 SEEN ${seen - frees} blocks were given back while a second Flutter engine was started, had '
    '$manyAnswers answers of ${manyAnswersBytes ~/ 1024} KiB on their way to it and ended; the allocator '
    'holds ${holds ~/ 1024} KiB where it held ${held ~/ 1024} KiB before it was started',
  );
}

/// What the native side gave back of what the Dart before was sent and did not take: the four left replies, and them
/// alone — no other Dart in this process was started with answers on their way, and none is ending now but the one
/// that wrote the file.
Future<void> _leftAfterRestart() async {
  if (!_leftFile.existsSync()) {
    print('CORE18 NONE: no earlier Dart left replies');
    return;
  }
  final [frees, handle] = _leftFile
      .readAsStringSync()
      .split(' ')
      .map(int.parse)
      .toList();
  _leftFile.deleteSync();
  await CraftBridgeApi().shutDown(handle);
  // The four are given back as the isolate that was sent them ends, which is when the restart is made. The count is
  // read as soon as it holds four: nothing else in this process has a block to give back, so there is nothing for a
  // quiet period to wait for and nothing for a reading of the allocator to tell.
  final clock = Stopwatch()..start();
  while (await _nativeFrees() - frees < _leftReplies &&
      clock.elapsed < const Duration(seconds: 10)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  final freed = await _nativeFrees() - frees;
  if (freed < _leftReplies) {
    // The wait had its ten seconds and nothing else came back: a reply the Dart before was sent and did not take is
    // still allocated, and this process has no other block that was ever on its way to anyone.
    print(
      'CORE18 FAILED the native side gave back only $freed blocks of the '
      '$_leftReplies left',
    );
    return;
  }
  if (freed > _leftReplies) {
    // A block was given back besides the four, in a process that started no answers and has nothing else to give
    // back: the run is not the one the count reads.
    print(
      'CORE18 FAILED the native side gave back $freed blocks, more than the '
      '$_leftReplies it left: something gave back a block beside them',
    );
    return;
  }
  print(
    'CORE18 FOUND the native side gave back every one of the $_leftReplies '
    'left replies, and none beside',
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
    // The engine the Dart before asked without end is ended first, which leaves the one this Dart is to find. Only
    // the flavour that left replies has a count for this Dart to read: the traffic run said what it saw and left
    // nothing here.
    if (_flavor == _leftFlavor) {
      await _leftAfterRestart();
    }
    await _find((await CraftEngine.running(noun: standInNoun)).last, ending);
  }
}
