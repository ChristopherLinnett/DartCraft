// The failures this package makes in words of its own that are no reply of the wrong shape: an
// argument one of its own checks refuses, and a failure that came untyped.

import 'package:dart_craft/dart_craft.dart';

/// The refusal of an argument by a check of this package, in [words] that name it, which are both
/// its detail and its sentence: a wrong argument is refused by name, as a parameter that is not
/// JSON is, and never passed on for the engine to take for something else.
InvalidParamsException argumentRefusal(String words) =>
    InvalidParamsException(words, message: words);

/// The failure of [what], which failed with [error], something that is no [CraftException]: it is
/// typed all the same, in words that keep what it was, so that no failure of this package reaches
/// an app untyped.
InternalErrorException failedUntyped(String what, Object error) {
  final String words =
      '$what failed with ${error.runtimeType}, which is no CraftException: $error';
  return InternalErrorException(words, message: words);
}
