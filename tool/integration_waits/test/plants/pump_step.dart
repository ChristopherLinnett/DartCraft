// A planted file: on the live binding a device runs, a pumped wait asks for a frame a long step
// of the clock away and its bound ends inside the step. The wait fails by its own words, and no
// frame it asked stands past it: a pump handed the step would stand pending until the step has
// passed, where the binding's own end of the test finds it and the next test cannot begin. The
// next test of the run begins and draws.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();

  boundedTestWidgets('a frame a long step away, under a short bound', (
    tester,
  ) async {
    await pumpFrame(
      tester,
      'the frame after a long step',
      after: const Duration(seconds: 3),
      within: const Duration(milliseconds: 500),
    );
  });

  boundedTestWidgets('the next test, which draws', (tester) async {
    await pumpFrame(tester, 'the next test\'s frame');
  });
}
