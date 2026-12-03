// The preview part's own tests, over the core's stand-in host: what the pane shows of the
// preview the library answers, what it asks of the preview when the document moves the playhead
// or a finger moves this bar's, where a play's clock puts the document's playhead, and what ends
// when the pane does. `integration_test/editor_preview_test.dart` runs the same screens over a
// real engine, against frames the engine itself renders.

import 'dart:async';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/edit_turn.dart';
import 'package:effects_dart_example/editor/common/project_session.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/preview/preview_pane.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/preview_rig.dart';
import 'drawing.dart';

/// The composition the rig answers: 640 x 360, 30 frames a second, five seconds whole.
const double duration = 5;
const double frameRate = 30;

/// The last frame's time: a play ends on the picture, not past it.
const double lastFrame = duration - 1 / frameRate;

/// The playhead the bar stands at before anything moves it.
const double start = 0;

void main() {
  late PreviewRig rig;
  late Directory root;
  late ProjectStore store;

  setUp(() async {
    // A tap that meets nothing of what it was meant for shows nothing of what that does.
    WidgetController.hitTestWarningShouldBeFatal = true;
    rig = PreviewRig();
    root = Directory.systemTemp.createTempSync('preview-');
    store = ProjectStore(Directory('${root.path}/projects'));
  });

  tearDown(() async {
    await rig.end();
    root.deleteSync(recursive: true);
  });

  /// Opens the project over the rig's document and shows the pane alone.
  Future<ProjectSession> open(WidgetTester tester) async {
    await rig.start();
    final ProjectSession session =
        await tester.runAsync(
          () async => ProjectSession.begin(
            await store.create('Stage'),
            () async => rig.document,
          ),
        ) ??
        (throw StateError('the project never opened'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PreviewPane(session: session)),
      ),
    );
    // The preview ends with the pane, and ends it must before the engine does: every test's own
    // ending therefore goes first, while the host still answers, and gives the end its turns.
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    });
    return session;
  }

  /// Shows the pane and waits until the composition's picture is on the screen.
  Future<ProjectSession> openAndShow(WidgetTester tester) async {
    final ProjectSession session = await open(tester);
    await drawUntil(tester, () => find.byType(Texture).evaluate().isNotEmpty);
    return session;
  }

  /// Takes the pane's finger from [from] along the bar's strip to [to], as fractions of its
  /// width, one frame per step.
  Future<void> dragBar(
    WidgetTester tester,
    double from,
    double to, {
    int steps = 5,
  }) async {
    final Rect strip = tester.getRect(find.byKey(const Key('preview-scrub')));
    final double first = strip.left + strip.width * from;
    final double last = strip.left + strip.width * to;
    final TestGesture finger = await tester.startGesture(
      Offset(first, strip.center.dy),
    );
    for (int step = 1; step <= steps; step++) {
      await finger.moveTo(
        Offset(first + (last - first) * step / steps, strip.center.dy),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await finger.up();
  }

  /// The seconds the bar puts the playhead at when a finger is at [fraction] of its width —
  /// the same arithmetic the bar itself makes, its ends aside.
  double barSeconds(WidgetTester tester, double fraction) {
    final Rect strip = tester.getRect(find.byKey(const Key('preview-scrub')));
    const double edge = 8;
    final double part =
        ((strip.left + strip.width * fraction) - strip.left - edge) /
        (strip.width - 2 * edge);
    return part.clamp(0.0, 1.0) * duration;
  }

  group('the picture', () {
    testWidgets('is Flutter\'s own texture at the composition\'s size', (
      WidgetTester tester,
    ) async {
      await openAndShow(tester);
      expect(find.byType(Texture), findsOneWidget);
      expect(
        tester.getRect(find.byType(Texture)).width /
            tester.getRect(find.byType(Texture)).height,
        closeTo(640 / 360, 0.01),
      );
      // One preview, asked at the composition's own pixels.
      expect(rig.creates, hasLength(1));
      expect(rig.asked.first, 'create 640x360');
    });

    testWidgets('a composition resized keeps its one preview at the new size', (
      WidgetTester tester,
    ) async {
      await openAndShow(tester);
      final int askedBefore = rig.asked.length;
      rig.width = 320;
      rig.height = 240;
      await tester.runAsync(() => rig.document.refresh());
      await drawUntil(tester, () => rig.asked.length > askedBefore);
      expect(rig.creates, hasLength(1), reason: 'the same preview, re-asked');
      expect(rig.asked, contains('size 320x240'));
      await tester.pump();
      expect(
        tester.getRect(find.byType(Texture)).width /
            tester.getRect(find.byType(Texture)).height,
        closeTo(320 / 240, 0.01),
      );
    });

    testWidgets('where no composition is open there is no preview to make', (
      WidgetTester tester,
    ) async {
      rig.hasComp = false;
      await open(tester);
      await drawUntil(
        tester,
        () => find.text('No composition is open').evaluate().isNotEmpty,
      );
      expect(find.byType(Texture), findsNothing);
      expect(rig.creates, isEmpty);
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('preview-play')))
            .onPressed,
        isNull,
      );
    });

    testWidgets('it ends with the pane', (WidgetTester tester) async {
      await openAndShow(tester);
      expect(rig.asked.contains('end'), isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(rig.asked, contains('end'));
    });
  });

  group('the playhead', () {
    testWidgets('the bar tells where it stands of five seconds whole', (
      WidgetTester tester,
    ) async {
      await openAndShow(tester);
      expect(find.text('0.00 s / 5.00 s'), findsOneWidget);
    });

    testWidgets(
      'a drag of the bar puts the playhead and asks the picture there',
      (WidgetTester tester) async {
        final ProjectSession session = await openAndShow(tester);
        rig.drawing = Completer<void>();
        final int askedBefore = rig.shows.length;
        await dragBar(tester, 0.1, 0.7);
        rig.drawing!.complete();
        final double at = barSeconds(tester, 0.7);
        await drawUntil(
          tester,
          () =>
              rig.shows.isNotEmpty &&
              rig.shows.last.seconds >= at - 1 / frameRate &&
              rig.playheadSeconds >= at - 1 / frameRate,
        );
        // Every place the finger passed was asked, in its order, none twice: none waited behind
        // another, and the newest is the last the preview was asked for.
        final List<double> during = <double>[
          for (final ask in rig.shows.skip(askedBefore)) ask.seconds,
        ];
        // None of what the preview was still drawing waited to be drawn: at most one ask
        // stood waiting behind the one being drawn, however many the finger made, and each
        // ask was of a place no earlier than the one before, within the frame's breadth
        // the engine's own time arithmetic moves a place by.
        expect(during.length, lessThanOrEqualTo(4));
        for (int step = 1; step < during.length; step++) {
          expect(
            during[step],
            greaterThanOrEqualTo(during[step - 1] - 1 / frameRate),
            reason:
                'a place the finger left is never asked after one it reached',
          );
        }
        expect(during.last, closeTo(at, 1 / frameRate));
        expect(rig.playheadSeconds, closeTo(at, 1 / frameRate));
        // And the turn the drag held is given back with it.
        expect(session.edits.value, isTrue);
      },
    );

    testWidgets('the picture follows the playhead wherever it is put', (
      WidgetTester tester,
    ) async {
      await openAndShow(tester);
      final int askedBefore = rig.shows.length;
      await tester.runAsync(() async {
        await rig.document.engine.time.set_(time: 3);
        await rig.document.refresh();
      });
      await drawUntil(tester, () => rig.shows.length > askedBefore);
      expect(rig.lastShow, closeTo(3, 1 / frameRate));
      expect(rig.playheadSeconds, closeTo(3, 1 / frameRate));
    });

    testWidgets('the picture is asked again when the project has changed', (
      WidgetTester tester,
    ) async {
      await openAndShow(tester);
      final int askedBefore = rig.shows.length;
      await tester.runAsync(() async {
        rig.steps++;
        await rig.document.refresh();
      });
      await drawUntil(tester, () => rig.shows.length > askedBefore);
      expect(rig.lastShow, closeTo(rig.playheadSeconds, 1 / frameRate));
    });
  });

  group('playing', () {
    testWidgets('play plays to the last frame and pause stops it', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = await openAndShow(tester);
      await tester.tap(find.byKey(const Key('preview-play')));
      await drawUntil(tester, () => rig.plays.isNotEmpty);
      final play = rig.plays.single;
      expect(play.from, start);
      expect(play.until, closeTo(lastFrame, 1 / frameRate));
      expect(play.framesPerSecond, frameRate);
      expect(play.loop, isFalse);
      // The play's clock moves the document's playhead, which is how the timeline follows.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      for (int pump = 0; pump < 4; pump++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      await drawUntil(tester, () => rig.playheadSeconds > start);
      expect(rig.playheadSeconds, greaterThan(start));
      // And the button now pauses.
      expect(find.byIcon(Icons.pause), findsOneWidget);
      await tester.tap(find.byKey(const Key('preview-play')));
      await drawUntil(tester, () => rig.asked.contains('stop'));
      await drawUntil(
        tester,
        () => find.byIcon(Icons.play_arrow).evaluate().isNotEmpty,
      );
      // The turn the play held is given back: the project takes edits again.
      expect(session.edits.value, isTrue);
    });

    testWidgets('play from the bar\'s last frame starts again at the start', (
      WidgetTester tester,
    ) async {
      await openAndShow(tester);
      await tester.runAsync(() async {
        // Where a play that ends at the end leaves the playhead: on the last frame itself.
        await rig.document.engine.time.set_(time: lastFrame);
        await rig.document.refresh();
      });
      await drawUntil(
        tester,
        () => rig.playheadSeconds >= lastFrame - 1 / frameRate,
      );
      await tester.tap(find.byKey(const Key('preview-play')));
      await drawUntil(tester, () => rig.plays.isNotEmpty);
      expect(rig.plays.single.from, 0);
      // The bar shows the pause like any play: the button is the pause before it is tapped again.
      await drawUntil(
        tester,
        () => find.byIcon(Icons.pause).evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(const Key('preview-play')));
      await drawUntil(tester, () => rig.asked.contains('stop'));
    });
  });

  group('the project\'s turn', () {
    testWidgets('play stands aside while another edit holds the turn', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = await openAndShow(tester);
      final EditHold hold = session.edits.take()!;
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('preview-play')))
            .onPressed,
        isNull,
      );
      hold.giveBack();
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('preview-play')))
            .onPressed,
        isNotNull,
      );
    });

    testWidgets('a drag that finds the turn held asks for nothing', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = await openAndShow(tester);
      final EditHold hold = session.edits.take()!;
      await tester.pump();
      final int askedBefore = rig.shows.length;
      final Rect strip = tester.getRect(find.byKey(const Key('preview-scrub')));
      final TestGesture finger = await tester.startGesture(
        Offset(strip.left + 10, strip.center.dy),
      );
      await finger.moveTo(Offset(strip.right - 10, strip.center.dy));
      await tester.pump(const Duration(milliseconds: 20));
      await finger.up();
      await tester.pump();
      expect(rig.shows.length, askedBefore);
      hold.giveBack();
      await tester.pump();
    });
  });
}
