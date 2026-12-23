// A planted file: on the live binding a device runs, a frame is asked that neither the app nor
// the warm-up frame completes in the wait's time: the pump is handed a step of the clock longer
// than the wait, so it stands pending past it. The wait fails with words that say the binding is
// lost, and a frame asked of the binding after that fails at once with the same words rather than
// meeting the pump still standing. What the screen says is read through the tester, which Flutter
// refuses while a pump runs, so the wait does not ask it. The binding then fails the end of that
// test and the start of the next by its own checks, at once: nothing waits on the frame.
import 'package:flutter/widgets.dart' show Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

/// The live tester with one change: a pump it is asked for waits five seconds of the clock first,
/// which no warm-up frame completes before then.
class _HeldPump implements WidgetTester {
  _HeldPump(this.live);

  final WidgetTester live;

  @override
  TestWidgetsFlutterBinding get binding => live.binding;

  @override
  Future<void> pump([
    Duration? duration,
    EnginePhase phase = EnginePhase.sendSemanticsUpdate,
  ]) => live.pump(const Duration(seconds: 5));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();

  boundedTestWidgets('a frame held past its wait, and a frame asked after it', (
    tester,
  ) async {
    try {
      await pumpUntil(
        _HeldPump(tester),
        () => false,
        'the frame held in the binding',
        standsAt: () => tester.widgetList<Text>(find.byType(Text)).length,
        within: const Duration(milliseconds: 500),
      );
    } on TestFailure catch (failure) {
      // ignore: avoid_print
      print('first: ${failure.message}');
    }
    await pumpFrame(tester, 'the frame asked after the binding was lost');
  });

  boundedTestWidgets('the next test', (tester) async {
    await pumpFrame(tester, 'the next test\'s frame');
  });
}
