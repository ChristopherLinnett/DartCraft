// What an app does with this package's values: it builds the parameters of a
// call from typed values, which are checked as JSON and written by the one
// writer before any of them is sent, and it tells each kind of refusal apart.
// A plugin built on this package makes the call and the check itself; the
// parameters and the refusals are the same whichever engine answers.

import 'dart:convert';

import 'package:dart_craft/dart_craft.dart';

/// Checks two calls' parameters, one that is JSON and one that no JSON can
/// write, and says through [say] what each would carry or what to do about
/// its refusal.
void showValues(void Function(String line) say) {
  _check(<String, Object?>{
    'position': const Vec2(960, 540),
    'tint': const HexColor('#ff8800'),
    'size': const Vec3(1, 1, 1),
  }, say);

  // A value no JSON can write is refused before it reaches an engine.
  _check(<String, Object?>{'position': const Vec2(double.nan, 0)}, say);
}

/// Writes [params] as a call does before it sends them, then says what the
/// call would carry, a whole number written whole, or what to do about the
/// refusal.
void _check(Map<String, Object?> params, void Function(String line) say) {
  try {
    say('a call would carry ${utf8.decode(encodeJson(params))}');
  } on CraftException catch (refusal) {
    say(_whatToDo(refusal));
  }
}

/// What an app does about each kind of refusal. The switch names every type,
/// so a kind a later version adds is a compile error here, not a missed case.
String _whatToDo(CraftException refusal) => switch (refusal) {
  InvalidParamsException() => 'fix the parameters: ${refusal.message}',
  CommandFailedException() => 'the engine refused: ${refusal.message}',
  NotFoundException() => 'make what is missing first: ${refusal.message}',
  UnsupportedException() => 'stop making this call: ${refusal.message}',
  CancelledException() => 'the call was stopped: ${refusal.message}',
  IoException() => 'mend the file, the folder or the disk: ${refusal.message}',
  // Why the GPU refused says what comes next, as `GpuRefusal` tells for each reason: two are shown here.
  GpuException(reason: GpuRefusal.noDevice || GpuRefusal.surfaceRefused) =>
    'draw frames instead of a GPU preview: ${refusal.message}',
  GpuException() => 'draw the frame again: ${refusal.message}',
  ReplyTooLargeException() => 'ask for it in parts: ${refusal.message}',
  InternalErrorException() => 'report this: ${refusal.message}',
  BusyException() => 'ask again once the job has ended: ${refusal.message}',
};
