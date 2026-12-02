import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/export/export_offer.dart';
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

  // One activation, down and up at the middle of what [target] finds, with no
  // frame between it and the next: all of them land before any rebuild, as the
  // events of a fast double tap do when they come in one batch.
  void activateInOneFrame(WidgetTester tester, Finder target, int pointer) {
    final TestPointer tap = TestPointer(pointer);
    final Offset at = tester.getCenter(target);
    tester.binding.handlePointerEventForSource(tap.down(at));
    tester.binding.handlePointerEventForSource(tap.up());
  }

  testWidgets(
    'two activations of the export dispatched in one frame start one export',
    (WidgetTester tester) async {
      final Completer<void> started = Completer<void>();
      int asked = 0;
      await show(tester, <String>['/out/one.mp4'], () {
        asked++;
        return started.future;
      });
      // The buttons keep the handler of the build that made them until the next
      // build, so both activations reach it: only what the handler itself reads
      // can turn the second away.
      activateInOneFrame(tester, exportAgain, 1);
      activateInOneFrame(tester, exportAgain, 2);
      await tester.pump();
      expect(asked, 1);
      expect(exportAgain, findsOneWidget);
      started.complete();
      await tester.pump();
      expect(find.byType(MaterialBanner), findsNothing);
    },
  );

  testWidgets(
    'a decline dispatched in the frame of an activation does nothing while the '
    'export starts',
    (WidgetTester tester) async {
      final Completer<void> started = Completer<void>();
      await show(tester, <String>['/out/one.mp4'], () => started.future);
      activateInOneFrame(tester, exportAgain, 1);
      activateInOneFrame(tester, notNow, 2);
      await tester.pump();
      // As after any build: while it starts, a decline does nothing.
      expect(find.byType(MaterialBanner), findsOneWidget);
      started.completeError(const CancelledException(message: 'no room'));
      await tester.pump();
      expect(find.textContaining('no room'), findsOneWidget);
    },
  );

  testWidgets(
    'two activations of the decline dispatched in one frame are one decline, '
    'and nothing is exported',
    (WidgetTester tester) async {
      await show(tester, <String>[
        '/out/one.mp4',
      ], () async => fail('an export was started'));
      activateInOneFrame(tester, notNow, 1);
      activateInOneFrame(tester, notNow, 2);
      await tester.pump();
      expect(find.byType(MaterialBanner), findsNothing);
    },
  );
}
