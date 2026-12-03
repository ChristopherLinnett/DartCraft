// What a failure of a call is called to the person: the engine's own words when the failure has
// them, and the words of whatever else a call failed with beside them.

import 'dart:io';

import 'package:effects_dart/effects_dart.dart';

/// What [failure] is called where a part shows it. A source's own code may throw anything.
///
/// A [CraftException] holds what the engine answered, in its words, and nothing here is put in
/// place of them: what the engine refuses, and why, is the engine's to say.
String wordsOf(Object failure) => switch (failure) {
  final CraftException refusal => refusal.message,
  final FileSystemException fault => '${fault.message}: ${fault.path}',
  final Object other => '$other',
};
