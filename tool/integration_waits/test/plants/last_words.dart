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
      // The short waits are spent to a clock of the body's own until nine tenths of a patience of
      // the body is left, the last of them cut to land on that moment. What is left when the last
      // wait starts is then less than that wait's own bound, so the test's clock ends it, and more
      // than nothing, whatever the machine's pace, so long as no timer comes later than nine
      // tenths of a patience.
      final Duration body = testLimit.duration! - tearMargin;
      final Duration last = body - patience * 9 ~/ 10;
      final Stopwatch spent = Stopwatch()..start();
      while (spent.elapsed < last) {
        final Duration rest = last - spent.elapsed;
        const Duration step = Duration(milliseconds: 500);
        await answered(
          Future<void>.delayed(rest < step ? rest : step),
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
  );
}
