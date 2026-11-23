import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/main.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The app with an engine is the integration tests'. Here, on a machine
  // that has none, it is held to what it does when a start is refused: it
  // shows the refusal in the words it came in, and goes on.
  testWidgets('where the package registers no engine, the app shows the '
      'refusal that names the platform', (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await tester.pumpWidget(const ExampleApp());
    await tester.pumpAndSettle();
    expect(
      find.text(
        'refused: effects_dart registers no engine on macOS: it starts one '
        'on Android and iOS',
      ),
      findsOneWidget,
    );
    expect(find.text(finished), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  test('the app says of the document\'s compositions that nothing was read '
      'yet, that there is none, or each by its name, size and layers', () {
    CompositionSummary composition(String name, int layers) =>
        CompositionSummary(
          id: 1,
          name: name,
          size: const ItemSize(1920, 1080),
          duration: 10,
          frameRate: 30,
          layerCount: layers,
        );
    expect(describeCompositions(null), 'the document holds: nothing read yet');
    expect(
      describeCompositions(const CompositionsState(<CompositionSummary>[])),
      'the document holds: no composition',
    );
    expect(
      describeCompositions(
        CompositionsState(<CompositionSummary>[
          composition('Title card', 1),
          composition('Credits', 0),
        ]),
      ),
      'the document holds: "Title card", 1920 by 1080, layers: 1; '
      '"Credits", 1920 by 1080, layers: 0',
    );
  });
}
