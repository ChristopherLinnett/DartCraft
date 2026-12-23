// How the example's own widget tests wait for what the code under test does off the frames.

import 'package:flutter_test/flutter_test.dart';

/// Waits for the real work of files and answers and draws, until [done].
Future<void> drawUntil(WidgetTester tester, bool Function() done) async {
  for (int waits = 0; !done(); waits++) {
    if (waits > 3000) fail('nothing came');
    await _drawOnce(tester);
  }
}

/// Lets the real work of files and answers and draws run for five of [drawUntil]'s turns, for a
/// test that holds something back and shows what has not come about meanwhile.
Future<void> drawAWhile(WidgetTester tester) async {
  for (int turn = 0; turn < 5; turn++) {
    await _drawOnce(tester);
  }
}

/// One turn: the real clock moves on, and then a frame is drawn.
Future<void> _drawOnce(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 10)),
  );
  await tester.pump(const Duration(milliseconds: 20));
}
