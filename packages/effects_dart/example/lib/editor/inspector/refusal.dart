import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

/// What is said of an edit that was not made since another has the turn.
const String anotherEdit = 'Not changed: another change is still being made.';

/// What there is to say of [call]: what the engine refused it with, in its own words, and otherwise
/// what [call] answers.
///
/// A person is shown what the engine said and nothing the inspector makes up, so a refusal is
/// told by its [CraftException.message]. Anything else a call fails with is not caught: it is a
/// fault of the editor, not a refusal.
Future<String?> wordsOf(Future<String?> Function() call) async {
  try {
    return await call();
  } on CraftException catch (failure) {
    return failure.message;
  }
}

/// What the engine refused [call] with, in its own words, or `null` when it did not.
Future<String?> refusalOf(Future<void> Function() call) => wordsOf(() async {
  await call();
  return null;
});

/// Says [words], if there are any, at the foot of the screen [messenger] is of.
void sayBelow(ScaffoldMessengerState? messenger, String? words) {
  if (words != null) messenger?.showSnackBar(SnackBar(content: Text(words)));
}
