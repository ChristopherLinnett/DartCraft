// A planted file: a body whose many short waits together eat past its own limit. By the last of
// them less of the test is left than patience, so that wait keeps what the test has left, fails
// with its own name and says the test ran out first — the test ends by the last wait's words,
// not by the bare limit's.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

void main() {
  boundedTest(
    'many short waits, and a last one that outlasts what is left',
    () async {
      // The short waits are spent to a clock of the body's own, so that a slow machine
      // stops on the same moment it reaches, not on the same count it reaches: what is
      // left of the test when the last wait starts is its share, whatever the load.
      final Stopwatch spent = Stopwatch()..start();
      while (spent.elapsed < const Duration(seconds: 250)) {
        await answered(
          Future<void>.delayed(const Duration(milliseconds: 500)),
          'a short wait',
        );
      }
      await answered(
        Future<void>.delayed(const Duration(days: 1)),
        'the last wait',
      );
      // The body never gets here: the wait above is ended first, by the test's own clock.
      expect(true, isFalse);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
