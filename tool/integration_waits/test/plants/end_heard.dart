// A planted file: bounded tests whose body asks a guard for the end of its thing and gives up
// waiting on it, and whose end then fails. The tear-down `made` registers ends the thing through
// the same guard, so it is handed the very ending: in the first test it joins while the ending
// still runs and waits it through under its own bound; in the second another tear-down, which
// runs first, holds the join back until the ending has already failed. Either way no wait had
// handed that failure to anyone, so the end's own words are told in the report beside the
// body's wait — not left unheard between two hands that each took the other for the one
// listening. It is those words, beside the body's, that the parent weighs.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

/// A body whose bounded end, told as [body], gives up at 50 ms while its ending fails at 300 ms
/// with [failure], and whose tear-down is held back by [heldBack] before it joins.
Future<void> givesUpOnItsEnd(
  String body,
  String failure, {
  Duration heldBack = Duration.zero,
}) async {
  final end = endsOnce(
    (String thing) => Future<void>.delayed(
      const Duration(milliseconds: 300),
      () => throw StateError(failure),
    ),
  );
  final String thing = await made(
    Future<String>.value('the thing'),
    'the thing with a slow failing end',
    end: end,
  );
  // Tear-downs run last first: this one, added after `made`'s, runs before it.
  addTearDown(() => Future<void>.delayed(heldBack));
  await answered(end(thing), body, within: const Duration(milliseconds: 50));
  // The body never gets here: its own bounded ask of the end is ended first.
  expect(true, isFalse);
}

void main() {
  boundedTest(
    'a body that gave up on its end, and the tear-down that waits on it',
    () => givesUpOnItsEnd(
      'the end asked by the body',
      'the end went wrong while the tear-down waited',
    ),
  );

  boundedTest(
    'a body that gave up on its end, and a tear-down that joins once the end has failed',
    () => givesUpOnItsEnd(
      'the end asked by the late body',
      'the end went wrong before the tear-down joined',
      heldBack: const Duration(milliseconds: 600),
    ),
  );
}
