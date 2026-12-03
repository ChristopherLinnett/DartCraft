// A planted file: a bounded widget test that pumps, asks a wait between the pumps, and fails
// with the wait's own words — the test's time reaches the wait across every pump, which is what
// the zone the body runs in is for. The binding is the live one, as an integration test's is:
// these waits stand in real time, which the default fake clock of a widget test would stop.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();

  boundedTestWidgets('pumps around a wait that fails', (tester) async {
    await tester.pump(const Duration(milliseconds: 10));
    await answered(
      Future<void>.delayed(const Duration(days: 1)),
      'the pumped wait',
      within: const Duration(milliseconds: 50),
    );
    await tester.pump(const Duration(milliseconds: 10));
  });
}
