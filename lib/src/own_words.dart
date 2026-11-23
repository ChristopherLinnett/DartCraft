// The failure this package makes itself, where no engine said anything.

import 'craft_exception.dart';

/// The internal failure this package makes in [words] of its own, which are both its detail and its sentence, as
/// the core's own internal failure reads: what Dart finds wrong with something that crossed the bridge is a
/// failure too, and an app still gets one type.
InternalErrorException ownWords(String words) =>
    InternalErrorException(words, message: words);
