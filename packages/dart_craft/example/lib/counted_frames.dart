// Frames held as bytes in native memory that a counting free stands in for, so that a test or a tool can see how often
// each block is freed when the Dart isolate group that holds them ends, as a hot restart or the detach of a Flutter
// engine ends it. What the example's tests, tools and second Flutter engine use: the app never imports it.

import 'dart:ffi';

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
  final forms = FrameForms(free: countingFree)..ready();
  final held = <Uint8List>[];
  final addresses = <int>[];
  for (var taken = 0; taken < count; taken++) {
    final frame = await CraftBridgeApi().frame(
      handle,
      encodeJson({'width': 16, 'height': 16}),
      FrameFormatMessage.bgra8Premultiplied,
    );
    addresses.add(frame.address);
    held.add(forms.data(frame, FrameLayout.bgra8Premultiplied).bytes);
  }
  return (held: held, addresses: addresses);
}
