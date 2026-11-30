// The failure this package makes itself, where no engine said anything.

import 'craft_exception.dart';

/// The internal failure this package makes in [words] of its own, which are both its detail and its sentence, as
/// the core's own internal failure reads: what Dart finds wrong with something that crossed the bridge is a
/// failure too, and an app still gets one type.
InternalErrorException ownWords(String words) =>
    InternalErrorException(words, message: words);

/// Reads one reply of the bridge, and turns a reply that is not the shape the bridge declares into
/// a failure of this package in the [words] of its own, with what Dart found wrong about it beside
/// them. This is the one rule every reply of the bridge keeps where it is read: nothing that crosses
/// is trusted to have the shape Dart expects, and a wrong shape is a typed error like any other,
/// in the words of the kind it failed to be.
Future<T> readReply<T>(String words, Future<T> Function() read) async {
  try {
    return await read();
  } on TypeError catch (error) {
    throw ownWords('$words: $error');
  }
}
