import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/export_offer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Recovery recoveryRemoving(List<String> removed) => Recovery(
  removed: removed,
  untouched: const <String>[],
  refused: const <RecoveryNote>[],
  failed: const <RecoveryNote>[],
  journal: const <String>[],
);

void main() {
  const String interrupted =
      'The app was ended while it exported, and the unfinished files were removed.';
  final Finder exportAgain = find.text('Export again');
  final Finder notNow = find.text('Not now');

  Future<void> show(
    WidgetTester tester,
    List<String> removed,
    Future<void> Function() again,
  ) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: InterruptedExportOffer(
          recovery: recoveryRemoving(removed),
          onExportAgain: again,
        ),
      ),
    ),
  );

  testWidgets('an export the engine removed the files of is offered again, '
      'and the offer goes once the export it leads to has started', (
    WidgetTester tester,
  ) async {
    final Completer<void> started = Completer<void>();
    int asked = 0;
    await show(tester, <String>['/out/shot_000001.png'], () {
      asked++;
      return started.future;
    });
    expect(find.text(interrupted), findsOneWidget);
    await tester.tap(exportAgain);
    await tester.pump();
    // While it starts, neither a second tap nor declining does anything.
    await tester.tap(exportAgain);
    await tester.tap(notNow);
    await tester.pump();
    expect(asked, 1);
    expect(exportAgain, findsOneWidget);
    started.complete();
    await tester.pump();
    expect(find.byType(MaterialBanner), findsNothing);
  });

  testWidgets('two exports that were interrupted are one offer', (
    WidgetTester tester,
  ) async {
    await show(tester, <String>['/out/one.mp4', '/out/two.mp4'], () async {});
    expect(exportAgain, findsOneWidget);
  });

  testWidgets('a person can decline the offer, and nothing is exported', (
    WidgetTester tester,
  ) async {
    await show(tester, <String>[
      '/out/one.mp4',
    ], () async => fail('an export was started'));
    await tester.tap(notNow);
    await tester.pump();
    expect(find.byType(MaterialBanner), findsNothing);
  });

  testWidgets('an export that cannot be started again leaves the offer, with '
      'the engine\'s words, and can be asked for once more', (
    WidgetTester tester,
  ) async {
    int asked = 0;
    await show(tester, <String>['/out/one.mp4'], () async {
      asked++;
      if (asked == 1) {
        throw const InvalidParamsException(
          'no composition',
          message: 'no composition',
        );
      }
    });
    await tester.tap(exportAgain);
    await tester.pump();
    expect(find.textContaining('no composition'), findsOneWidget);
    expect(find.text(interrupted), findsNothing);
    await tester.tap(exportAgain);
    await tester.pump();
    expect(asked, 2);
    expect(find.byType(MaterialBanner), findsNothing);
  });

  testWidgets('an offer that has gone from the screen when its export starts, '
      'or fails to, changes nothing', (WidgetTester tester) async {
    final Completer<void> started = Completer<void>();
    await show(tester, <String>['/out/one.mp4'], () => started.future);
    await tester.tap(exportAgain);
    await tester.pumpWidget(const SizedBox.shrink());
    started.completeError(const CancelledException(message: 'cancelled'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('an engine that found nothing removed offers nothing', (
    WidgetTester tester,
  ) async {
    await show(tester, const <String>[], () async {});
    expect(find.byType(MaterialBanner), findsNothing);
  });
}
