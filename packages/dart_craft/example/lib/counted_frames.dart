// What a Dart isolate leaves in native memory when it ends, as a hot restart or the detach of a Flutter engine ends it:
// frames it holds as bytes, whose blocks a counting free stands in for, and replies it was sent and did not take, whose
// blocks the native side counts. What the example's tests, tools and second Flutter engine use: the app never imports
// it.

import 'dart:ffi';

// The session that blocks are sent to, to begin one whose blocks this file alone takes, or does not.
// ignore: implementation_imports
import 'package:dart_craft/src/block_session.dart';
// The generated API, to learn where the native side put each frame.
// ignore: implementation_imports
import 'package:dart_craft/src/generated/bridge.g.dart';
// The frame's forms, to free with a free that counts.
// ignore: implementation_imports
import 'package:dart_craft/src/frames.dart';
// The C library's functions, to find the counting free.
// ignore: implementation_imports
import 'package:dart_craft/src/native_blocks.dart';
// The one writer of what crosses to an engine.
// ignore: implementation_imports
import 'package:dart_craft/src/json_values.dart';
import 'package:flutter/services.dart';

import 'stand_in.dart';

/// The free that counts, as the package's own tests have it (`test/support/native_blocks.dart`): that file is
/// reached by a relative path from a test or a tool and by none from a library of this package, which the second
/// Flutter engine runs, so this one line is its twin and nothing else is.
Pointer<NativeFinalizerFunction> countingFree() =>
    cLibrary().lookup<NativeFinalizerFunction>('rand_r');

/// What the first word of every stand-in frame holds before anything frees it: its translucent first pixel. A count
/// starts from this rather than from what a block holds when it is first read, which a free made before that read
/// would already have stepped.
final standInFirstWord = Uint8List.fromList(standInTranslucentPixel).buffer
    .asUint32List()
    .first;

/// [count] frames of the engine under [handle] held as bytes, and where each block of them is.
typedef HeldFrames = ({List<Uint8List> held, List<int> addresses});

/// Takes [count] frames of the engine under [handle] as bytes, each in native memory that the counting free stands
/// in for. A block is freed when the returned list is collected, or when its isolate group ends.
Future<HeldFrames> holdCountedFrames(int handle, int count) async {
  final api = CraftBridgeApi();
  final session = BlockSession.begin(await api.beginSession());
  final forms = FrameForms(free: countingFree)
    ..ready()
    ..blocks.session = session;
  final held = <Uint8List>[];
  final addresses = <int>[];
  for (var taken = 0; taken < count; taken++) {
    final frame = await api.frame(
      session.number,
      handle,
      encodeJson({'width': 16, 'height': 16}),
      FrameFormatMessage.bgra8Premultiplied,
    );
    addresses.add(frame.address);
    held.add(forms.data(frame, FrameLayout.bgra8Premultiplied).bytes);
  }
  return (held: held, addresses: addresses);
}

/// How many bytes each reply of [leaveReplies] holds, which is more than crosses as bytes.
const leftReplyBytes = 2 * 1024 * 1024;

/// Asks the engine under [handle] for [count] large replies, and takes none of them: each stays as the native side's, as
/// one does that Flutter dropped, or that reached an isolate too late for it to run on.
Future<void> leaveReplies(int handle, int count) async {
  final api = CraftBridgeApi();
  final session = BlockSession.begin(await api.beginSession());
  for (var left = 0; left < count; left++) {
    _checkLeft(
      await api.request(session.number, handle, 'big', _leftReplyParams()),
    );
  }
}

/// Runs a job of the engine under [handle] whose answer is a large reply, and neither takes the answer nor says that it
/// was heard, as an isolate does that ends as it arrives. The native side holds the job, for whoever joins it.
Future<void> leaveJob(int handle) async {
  final api = CraftBridgeApi();
  final session = BlockSession.begin(await api.beginSession());
  final job = await api.reserveJob();
  _checkLeft(
    await api.runJob(
      session.number,
      handle,
      job,
      'big',
      _leftReplyParams(),
      false,
    ),
  );
}

Uint8List _leftReplyParams() => encodeJson({'bytes': leftReplyBytes - 2});

void _checkLeft(ReplyMessage reply) {
  if (reply.address == 0) {
    throw StateError('a reply of $leftReplyBytes bytes crossed as bytes');
  }
}
