// A planted file: a bounded test whose body asks a guard for the end of its thing and gives up
// waiting while that end still runs. The tear-down `made` registers ends the thing through the
// same guard, so it is handed the very ending still running: it waits it through under its own
// bound, and the end's own failure is told in the report beside the body's wait — not left
// unheard between two hands that each took the other for the one listening. A guard that took
// the second call for nothing, and returned at once, hides the end's words from the report, and
// it is those words, beside the body's, that the parent weighs.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

void main() {
  boundedTest('a body that gave up on its end, and the tear-down that waits on it', () async {
    final end = endsOnce(
      (String thing) => Future<void>.delayed(
        const Duration(milliseconds: 300),
        () => throw StateError('the end went wrong in the plant'),
      ),
    );
    final String thing = await made(
      Future<String>.value('the thing'),
      'the thing with a slow failing end',
      end: end,
    );
    await answered(
      end(thing),
      'the end asked by the body',
      within: const Duration(milliseconds: 50),
    );
    // The body never gets here: its own bounded ask of the end is ended first.
    expect(true, isFalse);
  });
}
