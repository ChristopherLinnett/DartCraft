import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

/// Matches the internal failure this package makes in its own words, which are both its detail
/// and its sentence: exactly [words].
Matcher internalError(String words) => isA<InternalErrorException>()
    .having((InternalErrorException e) => e.detail, 'detail', words)
    .having((InternalErrorException e) => e.message, 'message', words);

/// Matches the refusal of an argument by a check of this package or of the core, in the check's own
/// words, which are both its detail and its sentence: exactly [words].
Matcher refusedArgument(String words) => isA<InvalidParamsException>()
    .having((InvalidParamsException e) => e.detail, 'detail', words)
    .having((InvalidParamsException e) => e.message, 'message', words);

/// Matches the failed command a stand-in makes of the engine's recorded refusal of [command]:
/// its detail is exactly [words], the engine's own.
Matcher refusedCommand(String command, String words) =>
    isA<CommandFailedException>()
        .having((CommandFailedException e) => e.command, 'command', command)
        .having((CommandFailedException e) => e.detail, 'detail', words)
        .having(
          (CommandFailedException e) => e.message,
          'message',
          '$command: $words',
        );

/// The switches every layer of the recordings' first document has.
const LayerSwitches recordedSwitches = LayerSwitches(
  video: true,
  audio: true,
  solo: false,
  locked: false,
  shy: false,
  collapse: false,
  quality: 'Best',
  sampling: 'Bilinear',
  effects: true,
  frameBlend: 'Off',
  motionBlur: false,
  adjustment: false,
  threeD: false,
  guide: false,
);
