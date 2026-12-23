// A planted file: on the live binding a device runs, the app goes off the screen, where Flutter
// draws no frame, and a pumped wait asks for one. The wait fails by its own words, and the frame
// it asked does not stand past it: the binding's own end of the test finds no frame standing,
// and the next test of the run begins and draws. The app comes back on the screen only after the
// binding has ended the first test, so nothing but the wait itself could have drawn that frame.
// What the screen says is read through the tester, which Flutter refuses while a pump runs: the
// screen the words hold is one read once the frame had ended.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

void main() {
  final binding = LiveTestWidgetsFlutterBinding.ensureInitialized();

  /// Tells the app it is [state], as the platform tells it.
  Future<void> lifecycle(AppLifecycleState state) =>
      binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.lifecycle.name,
        SystemChannels.lifecycle.codec.encodeMessage(state.toString()),
        (_) {},
      );

  // A group's tear-down runs after the binding's own end of each test.
  tearDown(() => lifecycle(AppLifecycleState.resumed));

  boundedTestWidgets('a pumped wait while the app is off the screen', (
    tester,
  ) async {
    await mountFrame(
      tester,
      const Text('the only text', textDirection: TextDirection.ltr),
      'the screen the wait reads',
    );
    await lifecycle(AppLifecycleState.paused);
    await pumpUntil(
      tester,
      () => false,
      'the frame of an app off the screen',
      standsAt: () => [
        for (final text in tester.widgetList<Text>(find.byType(Text)))
          text.data,
      ],
      within: const Duration(seconds: 2),
    );
  });

  boundedTestWidgets('the next test, back on the screen', (tester) async {
    await answered(tester.pump(), 'the next test\'s frame');
  });
}
