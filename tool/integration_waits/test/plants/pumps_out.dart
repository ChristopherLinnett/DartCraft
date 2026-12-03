// A planted file: a widget test under the shared default limit, whose pumps stand in real time,
// waiting on what never comes. The wait's own limit is twice the test's, so it is the test's own
// remaining time that ends it — with the wait's words for what it waited on, saying the test ran
// out first. The condition says how often it was asked, so the run shows frames drawn between
// the asks.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();

  boundedTestWidgets('pumps toward a limit the test runs out of first', (
    tester,
  ) async {
    var asked = 0;
    await pumpUntil(
      tester,
      () {
        asked++;
        return false;
      },
      'the pump that never came',
      standsAt: () => 'asked $asked times',
      within: testLimit.duration! * 2,
    );
    // The body never gets here: the wait above is ended first, by the test's own clock.
    expect(true, isFalse);
  });
}
