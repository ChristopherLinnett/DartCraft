// A planted file: a widget test whose pumps stand in real time, waiting on what never comes.
// The wait's own limit is longer than the test's, so it is the test's own remaining time that
// ends it — with the wait's words for what it waited on, saying the test ran out first.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();

  boundedTestWidgets('pumps toward a limit the test runs out of first', (
    tester,
  ) async {
    await pumpUntil(
      tester,
      () => false,
      'the pump that never came',
      within: const Duration(minutes: 10),
    );
    // The body never gets here: the wait above is ended first, by the test's own clock.
    expect(true, isFalse);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
