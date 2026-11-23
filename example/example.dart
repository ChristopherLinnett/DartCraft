// What an app does with this package's values: it builds the parameters of a
// call from typed values, which are checked as JSON before any of them is
// sent, and it tells each kind of refusal apart. A plugin built on this
// package makes the call and the check itself; the parameters and the
// refusals are the same whichever engine answers.

import 'dart:convert';
import 'dart:io';

import 'package:dart_craft/dart_craft.dart';

void main() {
  _check(<String, Object?>{
    'position': const Vec2(960, 540),
    'tint': const HexColor('#ff8800'),
    'size': const Vec3(1, 1, 1),
  });

  // A value no JSON can write is refused before it reaches an engine.
  _check(<String, Object?>{'position': const Vec2(double.nan, 0)});
}

/// Checks [params] as a call does before it sends them, then says what the
/// call would carry, or what to do about the refusal.
void _check(Map<String, Object?> params) {
  try {
    checkJson(params);
    stdout.writeln('a call would carry ${jsonEncode(params)}');
  } on CraftException catch (refusal) {
    stdout.writeln(_whatToDo(refusal));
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
  GpuException() => 'choose another GPU: ${refusal.message}',
  InternalErrorException() => 'report this: ${refusal.message}',
};
