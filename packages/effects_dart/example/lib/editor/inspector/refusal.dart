import 'package:effects_dart/effects_dart.dart';

/// Runs [call] and answers the engine's own words when it refuses it, or `null` when it does not.
///
/// A person is shown what the engine said and nothing the inspector makes up, so a refusal is
/// told by its [CraftException.message]. Anything else a call fails with is not caught: it is a
/// fault of the editor, not a refusal.
Future<String?> refusalOf(Future<void> Function() call) async {
  try {
    await call();
    return null;
  } on CraftException catch (failure) {
    return failure.message;
  }
}
