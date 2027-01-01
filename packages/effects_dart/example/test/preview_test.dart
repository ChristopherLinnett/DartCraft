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
import 'package:effects_dart_example/editor/preview/preview_bar.dart'
    show PreviewBar;
import 'package:effects_dart_example/editor/preview/preview_pane.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/engine_frames.dart' show playheadPutAt;
import '../../test/support/preview_rig.dart';
import '../integration_test/support.dart' show boundaryHolding;
import 'drawing.dart';
import 'inspector_scene.dart' show opacityPath;

/// The composition the rig answers: 640 x 360, 30 frames a second, five seconds whole.
const double duration = 5;
const double frameRate = 30;

/// The last frame's time: a play ends on the picture, not past it.
const double lastFrame = duration - 1 / frameRate;

/// The playhead the bar stands at before anything moves it.
const double start = 0;

/// How far two times of one place may lie apart: the engine's playhead is a whole number of its own
/// ticks, far finer than a frame.
const double tick = 1e-3;

/// What an Android preview refuses a shown frame with while the engine renders an export.
const BusyException exporting = BusyException(
  'export',
  message: 'the engine is running export',
);

/// What ends a play whose frame the engine cannot draw. [exporting] ends none: the play goes on.
const InternalErrorException undrawn = InternalErrorException(
  'the frame',
  message: 'the engine could not draw the frame',
);

/// The edge of the bar that says no place, at either end of it.
const double barEdge = 8;

/// What ends a scrub and tells of it.
enum _Moment {
  /// The preview refuses the last frame the scrub asked for.
  refusal,

  /// The finger leaves the bar.
  lift,

  /// The document has read where the scrub left the playhead.
  settling,
}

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

  /// Opens a project called [name] over [document], the rig's own where none is given.
  Future<ProjectSession> begin(
    WidgetTester tester,
    String name, [
    EffectsDocument? document,
  ]) async =>
      await tester.runAsync(
        () async => ProjectSession.begin(
          await store.create(name),
          () async => document ?? rig.document,
        ),
      ) ??
      (throw StateError('the project $name never opened'));

  /// Shows the pane of [session] alone.
  Future<void> show(WidgetTester tester, ProjectSession session) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PreviewPane(session: session)),
        ),
      );

  /// The preview ends with the pane, and ends it must before the engine does: every test's own
  /// ending therefore goes first, while the host still answers, and gives the end its turns.
  void endPaneFirst(WidgetTester tester) => addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
  });

  /// Opens the project over the rig's document and shows the pane alone.
  Future<ProjectSession> open(WidgetTester tester) async {
    await rig.start();
    final ProjectSession session = await begin(tester, 'Stage');
    await show(tester, session);
    endPaneFirst(tester);
    return session;
  }

  /// Shows the pane and waits until the composition's picture is on the screen.
  Future<ProjectSession> openAndShow(WidgetTester tester) async {
    final ProjectSession session = await open(tester);
    await drawUntil(tester, () => find.byType(Texture).evaluate().isNotEmpty);
    return session;
  }

  /// The width over the height of the texture on the screen.
  double textureShape(WidgetTester tester) =>
      tester.getRect(find.byType(Texture)).width /
      tester.getRect(find.byType(Texture)).height;

  /// What the play button does when it is pressed, or `null` while it is disabled.
  VoidCallback? playPress(WidgetTester tester) => tester
      .widget<IconButton>(find.byKey(const Key('preview-play')))
      .onPressed;

  /// Puts the pane's finger at [from] along the bar's strip, a fraction of its width, and takes it
  /// to each of [to] in turn, one frame for each.
  Future<TestGesture> fingerOnBar(
    WidgetTester tester,
    double from,
    List<double> to,
  ) async {
    final Rect strip = tester.getRect(find.byKey(const Key('preview-scrub')));
    Offset at(double fraction) =>
        Offset(strip.left + strip.width * fraction, strip.center.dy);
    final TestGesture finger = await tester.startGesture(at(from));
    for (final double fraction in to) {
      await finger.moveTo(at(fraction));
      await tester.pump(const Duration(milliseconds: 20));
    }
    return finger;
  }

  /// The seconds the bar puts the playhead at when a finger is at [fraction] of its width —
  /// the same arithmetic the bar itself makes, its ends aside.
  double barSeconds(WidgetTester tester, double fraction) {
    final Rect strip = tester.getRect(find.byKey(const Key('preview-scrub')));
    final double part =
        ((strip.left + strip.width * fraction) - strip.left - barEdge) /
        (strip.width - 2 * barEdge);
    return part.clamp(0.0, 1.0) * duration;
  }

  /// The fraction of the bar's width a finger is at to put the playhead at [seconds]: what
  /// [barSeconds] reads, the other way round.
  double fractionAt(WidgetTester tester, double seconds) {
    final double width = tester
        .getSize(find.byKey(const Key('preview-scrub')))
        .width;
    return (barEdge + (width - 2 * barEdge) * seconds / duration) / width;
  }

  /// Moves [finger] on to [seconds] and holds the answer of the frame that asks for, once every
  /// frame before it is drawn: the completer is the answer, for the test to give.
  Future<Completer<void>> holdFrameAt(
    WidgetTester tester,
    TestGesture finger,
    double seconds,
  ) async {
    await drawUntil(tester, () => rig.presented.length == rig.shows.length);
    final Completer<void> answer = rig.drawing = Completer<void>();
    final int begun = rig.shows.length;
    final Rect strip = tester.getRect(find.byKey(const Key('preview-scrub')));
    await finger.moveTo(
      Offset(
        strip.left + strip.width * fractionAt(tester, seconds),
        strip.center.dy,
      ),
    );
    await drawUntil(tester, () => rig.shows.length > begun);
    return answer;
  }

  /// Where the playhead stands once the engine has taken the place of a finger at [fraction] of the
  /// bar's width: on a frame, where that place lies between two.
  double standsAt(WidgetTester tester, double fraction) => playheadPutAt(
    barSeconds(tester, fraction),
    frameRate: frameRate,
    duration: duration,
  );

  /// The seconds of every frame asked of the preview after the first [asked] and before the
  /// document's playhead is put at 3 s from beside the pane, which the pane asks for in turn:
  /// whatever an edit's end asked for came before that.
  Future<List<double>> asksUntilMoved(WidgetTester tester, int asked) async {
    List<double> since() =>
        rig.host.previewShows.skip(asked).map((show) => show.seconds).toList();
    await tester.runAsync(() async {
      await rig.document.engine.time.set_(time: 3);
      await rig.document.refresh();
    });
    await drawUntil(tester, () => since().contains(3));
    return since()..removeLast();
  }

  /// Plays from the bar, and waits until the play runs.
  Future<void> play(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('preview-play')));
    await drawUntil(
      tester,
      () => find.byIcon(Icons.pause).evaluate().isNotEmpty,
    );
  }

  group('the picture', () {
    testWidgets('is Flutter\'s own texture at the composition\'s size', (
      WidgetTester tester,
    ) async {
      await openAndShow(tester);
      expect(find.byType(Texture), findsOneWidget);
      expect(
        boundaryHolding(tester, find.byType(Texture)),
        isNotNull,
        reason:
            'the integration test reads the picture back through the repaint '
            'boundary that holds the texture alone, the one read a profile '
            'build keeps',
      );
      expect(textureShape(tester), closeTo(640 / 360, 0.01));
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
      expect(textureShape(tester), closeTo(320 / 240, 0.01));
    });

    testWidgets('a composition resized while its preview is made is the size '
        'the preview takes', (WidgetTester tester) async {
      rig.creating = Completer<void>();
      await open(tester);
      await drawUntil(tester, () => rig.creates.isNotEmpty);
      rig.width = 320;
      rig.height = 240;
      await tester.runAsync(() => rig.document.refresh());
      await tester.pump();
      rig.creating!.complete();
      await drawUntil(tester, () => rig.asked.contains('size 320x240'));
      await tester.pump();
      expect(rig.asked.first, 'create 640x360');
      expect(textureShape(tester), closeTo(320 / 240, 0.01));
    });

    testWidgets('a size the preview refused is asked again when the figures '
        'come again', (WidgetTester tester) async {
      await openAndShow(tester);
      rig.refuseSize = const InvalidParamsException(
        'no room',
        message: 'no room for 320x240',
      );
      rig.width = 320;
      rig.height = 240;
      await tester.runAsync(() => rig.document.refresh());
      await drawUntil(
        tester,
        () => find.text('no room for 320x240').evaluate().isNotEmpty,
      );
      // The same size, read again with another of the composition's figures.
      rig.duration = 6;
      await tester.runAsync(() => rig.document.refresh());
      await drawUntil(
        tester,
        () =>
            rig.asked.where((String ask) => ask == 'size 320x240').length == 2,
      );
      await tester.pump();
      expect(textureShape(tester), closeTo(320 / 240, 0.01));
    });

    testWidgets('a composition whose figures the document closes while it '
        'stays the active one is followed still', (WidgetTester tester) async {
      await openAndShow(tester);
      final DocumentSlice<CompositionState> held = rig.document
          .composition(rig.comp)
          .settings;
      // The project replaced by another that holds the same composition id: the document closes
      // every slice that holds an id, and the composition keeps its id and stays active.
      rig.replaceProject();
      await tester.runAsync(() => rig.document.refresh());
      expect(held.isClosed, isTrue);
      expect(rig.document.activeComposition.value?.active, rig.comp);
      rig.width = 320;
      rig.height = 240;
      await tester.runAsync(() => rig.document.refresh());
      await drawUntil(tester, () => rig.asked.contains('size 320x240'));
      await tester.pump();
      expect(textureShape(tester), closeTo(320 / 240, 0.01));
      expect(playPress(tester), isNotNull);
    });

    testWidgets(
      'a composition asked for between the project\'s replacement and '
      'the round that reads it there is followed in the new project',
      (WidgetTester tester) async {
        await rig.start();
        final ProjectSession session = await begin(tester, 'Stage');
        // Something reads the project where it stands before the save.
        void heard() {}
        rig.document.project.addListener(heard);
        addTearDown(() => rig.document.project.removeListener(heard));
        await tester.runAsync(rig.document.refresh);
        // The pane asks for the figures after the replacement, and the round that reads them is the
        // one that finds the new identity, which closes them before they are read.
        rig.replaceProject();
        await show(tester, session);
        endPaneFirst(tester);
        await drawUntil(
          tester,
          () => find.byType(Texture).evaluate().isNotEmpty,
        );
        expect(rig.asked.first, 'create 640x360');
        rig.width = 320;
        rig.height = 240;
        await tester.runAsync(() => rig.document.refresh());
        await drawUntil(tester, () => rig.asked.contains('size 320x240'));
      },
    );

    testWidgets('where no composition is open there is no preview to make', (
      WidgetTester tester,
    ) async {
      rig.hasComp = false;
      await open(tester);
      // The pane says so before anything is read, so it is the read that is waited for.
      await drawUntil(
        tester,
        () => rig.document.activeComposition.value != null,
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      expect(rig.document.activeComposition.value?.active, isNull);
      expect(find.text('No composition is open'), findsOneWidget);
      expect(find.byType(Texture), findsNothing);
      expect(rig.creates, isEmpty);
      expect(playPress(tester), isNull);
    });

    testWidgets('it ends with the pane', (WidgetTester tester) async {
      await openAndShow(tester);
      expect(rig.asked.contains('end'), isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(rig.asked, contains('end'));
    });
  });

  group('another project in the same place', () {
    /// A second document over the rig's engine, and the project opened over it, which [read]
    /// has read its active composition before the pane is given it.
    Future<(EffectsDocument, ProjectSession)> second(
      WidgetTester tester, {
      required bool read,
    }) async {
      final EffectsDocument document = rig.anotherDocument();
      final ProjectSession session = await begin(tester, 'Next', document);
      if (read) {
        void listening() {}
        document.activeComposition.addListener(listening);
        addTearDown(() => document.activeComposition.removeListener(listening));
        await tester.runAsync(document.refresh);
        expect(document.activeComposition.value?.active, rig.comp);
      }
      return (document, session);
    }

    testWidgets('ends the first project\'s preview and makes the second its '
        'own, though its composition has the same id', (
      WidgetTester tester,
    ) async {
      await openAndShow(tester);
      final (_, ProjectSession next) = await second(tester, read: true);
      await show(tester, next);
      await drawUntil(
        tester,
        () =>
            rig.creates.length == 2 &&
            find.byType(Texture).evaluate().isNotEmpty,
      );
      expect(rig.asked.where((String ask) => ask == 'end'), hasLength(1));
    });

    testWidgets('lets the first project\'s document go', (
      WidgetTester tester,
    ) async {
      final ProjectSession first = await openAndShow(tester);
      final (_, ProjectSession next) = await second(tester, read: false);
      await show(tester, next);
      await drawUntil(tester, () => rig.creates.length == 2);
      await drawUntil(tester, () => rig.presented.isNotEmpty);
      final int shownBefore = rig.host.previewShows.length;
      // The first document reads a new playhead and a new history: nothing of the pane hears it.
      rig.playhead = 2;
      rig.steps++;
      await tester.runAsync(first.document.refresh);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      expect(rig.host.previewShows, hasLength(shownBefore));
    });

    testWidgets('never takes a preview made for the first project', (
      WidgetTester tester,
    ) async {
      rig.creating = Completer<void>();
      await open(tester);
      await drawUntil(tester, () => rig.creates.isNotEmpty);
      final (_, ProjectSession next) = await second(tester, read: true);
      await show(tester, next);
      await tester.pump();
      rig.creating!.complete();
      await drawUntil(
        tester,
        () =>
            rig.creates.length == 2 &&
            find.byType(Texture).evaluate().isNotEmpty,
      );
      // The first project's preview came after its pane had gone, and ended unseen.
      await drawUntil(tester, () => rig.asked.contains('end'));
    });
  });

  group('the playhead', () {
    testWidgets('the bar tells where it stands of five seconds whole', (
      WidgetTester tester,
    ) async {
      await openAndShow(tester);
      expect(find.text('0.00 s / 5.00 s'), findsOneWidget);
    });

    testWidgets('a drag of the bar puts the playhead, and the frame shown last '
        'is the one it stands on, whichever way the finger went', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = await openAndShow(tester);
      // Nothing is drawn while the finger moves, so every ask meets one being drawn.
      rig.drawing = Completer<void>();
      final int drawnBefore = rig.shows.length;
      final TestGesture finger = await fingerOnBar(tester, 0.1, <double>[
        0.3,
        0.5,
        0.7,
        0.6,
        0.4,
      ]);
      await finger.up();
      rig.drawing!.complete();
      final double at = standsAt(tester, 0.4);
      await drawUntil(tester, () => session.edits.value);
      await drawUntil(tester, () => rig.presented.length == rig.shows.length);
      expect(rig.presented.last, closeTo(at, tick));
      expect(rig.playheadSeconds, closeTo(at, tick));
      // No frame waited behind another: of the six places asked, the one being drawn as the
      // finger came down and the newest that waited were drawn, and then the place it stands at.
      expect(rig.shows.length - drawnBefore, lessThanOrEqualTo(3));
    });

    testWidgets('a scrub whose last place falls between two frames ends on the '
        'frame where the playhead stands', (WidgetTester tester) async {
      final ProjectSession session = await openAndShow(tester);
      // Between the frames at 1.2 s and at 1.2333 s: the engine takes it, and puts the playhead on
      // the nearer of them.
      const double between = 1.21;
      final TestGesture finger = await fingerOnBar(tester, 0.1, <double>[
        0.3,
        fractionAt(tester, between),
      ]);
      expect(
        rig.host.previewShows.last.seconds,
        closeTo(between, tick),
        reason: 'the picture runs to where the finger is',
      );
      final int asked = rig.host.previewShows.length;
      await finger.up();
      await drawUntil(tester, () => session.edits.value);
      expect(rig.playheadSeconds, closeTo(1.2, tick));
      expect(
        rig.host.previewShows.last.seconds,
        closeTo(1.2, tick),
        reason: 'the last ask is for the frame where the playhead stands',
      );
      await drawUntil(tester, () => (rig.presented.last - 1.2).abs() < tick);
      expect(await asksUntilMoved(tester, asked), <Matcher>[
        closeTo(1.2, tick),
      ]);
    });

    testWidgets('a scrub whose last place is the frame where the playhead '
        'stands asks for nothing more', (WidgetTester tester) async {
      final ProjectSession session = await openAndShow(tester);
      const double frame = 1.2;
      // No round reads the playhead while the finger is down: what the document holds as it lifts is
      // where the playhead stood before, which is not to be taken for where it stands.
      rig.round = Completer<void>();
      final TestGesture finger = await fingerOnBar(tester, 0.1, <double>[
        0.3,
        fractionAt(tester, frame),
      ]);
      expect(rig.host.previewShows.last.seconds, closeTo(frame, tick));
      final int asked = rig.host.previewShows.length;
      await finger.up();
      expect(rig.playheadSeconds, start);
      rig.round!.complete();
      rig.round = null;
      await drawUntil(tester, () => session.edits.value);
      expect(rig.playheadSeconds, closeTo(frame, tick));
      expect(await asksUntilMoved(tester, asked), isEmpty);
    });

    // The refusal of a scrub's last frame is told by the preview, the finger's lift by the system and
    // the settling by the document, each on a way of its own.
    const _Moment refusal = _Moment.refusal;
    const _Moment lift = _Moment.lift;
    const _Moment settling = _Moment.settling;
    for (final List<_Moment> order in <List<_Moment>>[
      <_Moment>[refusal, lift, settling],
      <_Moment>[lift, refusal, settling],
      <_Moment>[lift, settling, refusal],
    ]) {
      for (final (String where, double place, double frame)
          in <(String, double, double)>[
            ('on a frame', 1.2, 1.2),
            ('between two frames', 1.21, 1.2),
          ]) {
        for (final bool again in <bool>[false, true]) {
          testWidgets(
            'a scrub that ends $where, its last frame refused in the order '
            '${order.map((_Moment moment) => moment.name).join(', ')}, asks '
            'once for the frame where the playhead stands, and '
            '${again ? 'not again once that is refused too' : 'shows it'}',
            (WidgetTester tester) async {
              final ProjectSession session = await openAndShow(tester);
              final TestGesture finger = await fingerOnBar(
                tester,
                0.1,
                <double>[0.3],
              );
              await drawUntil(tester, () => rig.playheadSeconds > start);
              // From here on the round that settles the scrub and the answer of its last frame are
              // the test's to give.
              final Completer<void> read = rig.round = Completer<void>();
              final Completer<void> answer = await holdFrameAt(
                tester,
                finger,
                place,
              );
              expect(rig.shows.last.seconds, closeTo(place, tick));
              final int asked = rig.host.previewShows.length;
              final int drawn = rig.presented.length;
              for (final _Moment moment in order) {
                switch (moment) {
                  case _Moment.refusal:
                    rig.drawing = null;
                    if (again) rig.refuseShow = exporting;
                    answer.completeError(exporting);
                    await drawUntil(tester, () => answer.isCompleted);
                    await drawAWhile(tester);
                  case _Moment.lift:
                    await finger.up();
                    await drawAWhile(tester);
                    expect(session.edits.value, isFalse);
                  case _Moment.settling:
                    rig.round = null;
                    read.complete();
                    await drawUntil(tester, () => session.edits.value);
                    expect(rig.playheadSeconds, closeTo(frame, tick));
                }
              }
              await drawAWhile(tester);
              expect(
                rig.presented.skip(drawn),
                again ? isEmpty : <Matcher>[closeTo(frame, tick)],
              );
              expect(
                find.text(exporting.message),
                again ? findsOneWidget : findsNothing,
              );
              expect(await asksUntilMoved(tester, asked), <Matcher>[
                closeTo(frame, tick),
              ]);
            },
          );
        }
      }
    }

    testWidgets('a scrub whose last frame is refused once a newer place was '
        'asked for asks for nothing more', (WidgetTester tester) async {
      final ProjectSession session = await openAndShow(tester);
      const double frame = 1.2;
      final TestGesture finger = await fingerOnBar(tester, 0.1, <double>[0.3]);
      final Completer<void> answer = await holdFrameAt(tester, finger, frame);
      await finger.up();
      await drawUntil(tester, () => session.edits.value);
      final int asked = rig.host.previewShows.length;
      await tester.runAsync(() async {
        await rig.document.engine.time.set_(time: 2);
        await rig.document.refresh();
      });
      await drawUntil(tester, () => rig.host.previewShows.length > asked);
      rig.drawing = null;
      answer.completeError(exporting);
      await drawUntil(tester, () => (rig.presented.last - 2).abs() < tick);
      expect(await asksUntilMoved(tester, asked), <Matcher>[closeTo(2, tick)]);
    });

    testWidgets('a scrub whose last frame is refused once the next scrub has '
        'begun leaves the frame to that one\'s end', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = await openAndShow(tester);
      const double frame = 1.2;
      final TestGesture finger = await fingerOnBar(tester, 0.1, <double>[0.3]);
      final Completer<void> answer = await holdFrameAt(tester, finger, frame);
      await finger.up();
      await drawUntil(tester, () => session.edits.value);
      final int asked = rig.host.previewShows.length;
      final Rect strip = tester.getRect(find.byKey(const Key('preview-scrub')));
      final TestGesture next = await tester.startGesture(
        Offset(
          strip.left + strip.width * fractionAt(tester, frame),
          strip.center.dy,
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));
      expect(session.edits.value, isFalse);
      final int drawn = rig.host.previewShows.length;
      rig.drawing = null;
      answer.completeError(exporting);
      await drawAWhile(tester);
      expect(rig.host.previewShows, hasLength(drawn));
      await next.up();
      await drawUntil(tester, () => session.edits.value);
      await drawAWhile(tester);
      expect(rig.presented.last, closeTo(frame, tick));
      expect(await asksUntilMoved(tester, asked), <Matcher>[
        closeTo(frame, tick),
      ]);
    });

    testWidgets('a scrub whose last frame is refused once its pane has gone '
        'asks for nothing', (WidgetTester tester) async {
      final ProjectSession session = await openAndShow(tester);
      final TestGesture finger = await fingerOnBar(tester, 0.1, <double>[0.3]);
      final Completer<void> answer = await holdFrameAt(tester, finger, 1.2);
      await finger.up();
      await drawUntil(tester, () => session.edits.value);
      final int asked = rig.host.previewShows.length;
      await tester.pumpWidget(const SizedBox());
      rig.drawing = null;
      answer.completeError(exporting);
      await drawAWhile(tester);
      expect(rig.host.previewShows, hasLength(asked));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a scrub that came back to a place whose first frame was '
        'refused is shown the frame it asked for as it came back, and asks for '
        'nothing more', (WidgetTester tester) async {
      final ProjectSession session = await openAndShow(tester);
      const double frame = 1.2;
      final TestGesture finger = await fingerOnBar(tester, 0.1, <double>[0.3]);
      final Completer<void> answer = await holdFrameAt(tester, finger, frame);
      final Rect strip = tester.getRect(find.byKey(const Key('preview-scrub')));
      Offset at(double fraction) =>
          Offset(strip.left + strip.width * fraction, strip.center.dy);
      await finger.moveTo(at(0.6));
      await tester.pump(const Duration(milliseconds: 20));
      await finger.moveTo(at(fractionAt(tester, frame)));
      await tester.pump(const Duration(milliseconds: 20));
      final int asked = rig.host.previewShows.length;
      final int drawn = rig.presented.length;
      rig.drawing = null;
      answer.completeError(exporting);
      await drawUntil(tester, () => rig.presented.length > drawn);
      await finger.up();
      await drawUntil(tester, () => session.edits.value);
      expect(rig.presented.last, closeTo(frame, tick));
      expect(rig.playheadSeconds, closeTo(frame, tick));
      expect(await asksUntilMoved(tester, asked), isEmpty);
    });

    testWidgets('a scrub that ends before its preview could be asked for a '
        'place shows the frame where the playhead stands', (
      WidgetTester tester,
    ) async {
      rig.creating = Completer<void>();
      final ProjectSession session = await open(tester);
      // The bar takes a finger once the composition's length is read, and the preview is being made.
      await drawUntil(
        tester,
        () => find.text('0.00 s / 5.00 s').evaluate().isNotEmpty,
      );
      // The finger ends at the start, where the playhead stands, and has moved for the last time
      // when the preview is there to be asked.
      final TestGesture finger = await fingerOnBar(tester, 0.1, <double>[
        0.3,
        0,
      ]);
      rig.creating!.complete();
      await drawUntil(tester, () => find.byType(Texture).evaluate().isNotEmpty);
      expect(rig.host.previewShows, isEmpty);
      await finger.up();
      await drawUntil(tester, () => session.edits.value);
      expect(await asksUntilMoved(tester, 0), <double>[start]);
    });

    testWidgets(
      'a drag whose last write the engine refuses shows the place the '
      'playhead came to stand at, not the place the finger left',
      (WidgetTester tester) async {
        final ProjectSession session = await openAndShow(tester);
        // The finger coming down on the bar is a write the engine takes: the playhead
        // stands on the frame of that place, and the place itself was the last one asked.
        final TestGesture finger = await fingerOnBar(tester, 0.1, <double>[
          0.3,
        ]);
        final double passed = barSeconds(tester, 0.3);
        final double stood = standsAt(tester, 0.3);
        await drawUntil(
          tester,
          () =>
              (rig.playheadSeconds - stood).abs() < tick &&
              (rig.presented.last - passed).abs() < tick,
        );
        // The engine refuses the next write of the playhead, once, as an engine with no
        // room for what a write asks refuses it. The picture runs to where the finger
        // went and stays there: the refused write moved nothing.
        rig.refuseTime = const InvalidParamsException(
          'no room',
          message: 'no room for the place',
        );
        final Rect strip = tester.getRect(
          find.byKey(const Key('preview-scrub')),
        );
        final double refused = barSeconds(tester, 0.6);
        await finger.moveTo(
          Offset(strip.left + strip.width * 0.6, strip.center.dy),
        );
        await drawUntil(
          tester,
          () => (rig.presented.last - refused).abs() < tick,
        );
        // The refusal ended the drag's burst, and the document reads the playhead to the
        // place it stands at while the finger is still down: the bar's own reading says
        // the place has come to stand. Nothing is asked of the preview then: the pane
        // has its own edit in its slot.
        await drawUntil(
          tester,
          () => tester
              .widget<Text>(find.byKey(const Key('preview-time')))
              .data!
              .startsWith(PreviewBar.seconds(stood)),
        );
        final int askedAtEnd = rig.shows.length;
        await finger.up();
        await drawUntil(tester, () => session.edits.value);
        // The end of the drag asks for the frame where the playhead stands: once, and
        // no second asking when the turn's telling comes through.
        expect(rig.shows.length - askedAtEnd, 1);
        await drawUntil(
          tester,
          () => (rig.presented.last - stood).abs() < tick,
        );
        expect(rig.playheadSeconds, closeTo(stood, tick));
      },
    );

    testWidgets('a drag the system takes away leaves the playhead where the '
        'last move put it', (WidgetTester tester) async {
      final ProjectSession session = await openAndShow(tester);
      final TestGesture finger = await fingerOnBar(tester, 0.1, <double>[
        0.3,
        0.6,
      ]);
      await finger.cancel();
      final double at = standsAt(tester, 0.6);
      await drawUntil(tester, () => session.edits.value);
      await drawUntil(
        tester,
        () =>
            rig.presented.isNotEmpty && (rig.presented.last - at).abs() < tick,
      );
      expect(rig.playheadSeconds, closeTo(at, tick));
    });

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
      expect(rig.lastShow, closeTo(3, tick));
      expect(rig.playheadSeconds, closeTo(3, tick));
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
      expect(rig.lastShow, closeTo(rig.playheadSeconds, tick));
    });

    testWidgets('the picture after another part\'s drag is of its last write, '
        'though its writes after the first make no step of their own', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = await openAndShow(tester);
      // What the inspector's finger does: it takes the turn, and its drag writes each value under
      // one undo step, which the engine folds every write after the first into.
      final EditHold hold = session.edits.take()!;
      final InspectorController inspector = InspectorController(rig.document);
      addTearDown(inspector.dispose);
      final DocumentGesture<Object> drag = inspector.beginValue(
        composition: rig.comp,
        layer: 2,
        path: opacityPath,
        from: 100.0,
      );
      drag.update(80.0);
      // The first write's step is a change of the history, and the picture it asks for is drawn
      // before the next write, which the engine folds into that step as it does every later one.
      await drawUntil(
        tester,
        () => rig.drawnAt.isNotEmpty && rig.drawnAt.last == 1,
      );
      rig.folds = true;
      for (final (int write, double value) in <(int, double)>[
        (2, 60.0),
        (3, 40.0),
      ]) {
        drag.update(value);
        await drawUntil(tester, () => rig.writes == write);
      }
      bool ended = false;
      unawaited(drag.end().then((_) => ended = true));
      await drawUntil(tester, () => ended);
      hold.giveBack();
      await drawUntil(
        tester,
        () =>
            rig.drawnAt.last == rig.writes &&
            rig.presented.length == rig.shows.length,
      );
      expect(
        rig.drawnAt.last,
        3,
        reason: 'the picture shown is of the drag\'s last write',
      );
      expect(rig.lastShow, closeTo(rig.playheadSeconds, tick));
    });
  });

  group('playing', () {
    testWidgets('play plays to the last frame and pause stops it', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = await openAndShow(tester);
      await play(tester);
      final play0 = rig.plays.single;
      expect(play0.from, start);
      expect(play0.until, lastFrame);
      expect(play0.framesPerSecond, frameRate);
      expect(play0.loop, isFalse);
      // The play's clock moves the document's playhead, which is how the timeline follows.
      await drawUntil(tester, () => rig.playheadSeconds > start);
      await tester.tap(find.byKey(const Key('preview-play')));
      await drawUntil(tester, () => rig.asked.contains('stop'));
      await drawUntil(
        tester,
        () => find.byIcon(Icons.play_arrow).evaluate().isNotEmpty,
      );
      // The turn the play held is given back: the project takes edits again.
      await drawUntil(tester, () => session.edits.value);
    });

    testWidgets('a pause leaves the document\'s playhead at the frame last '
        'drawn, and the turn is held until the document has read it', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = await openAndShow(tester);
      await play(tester);
      // The play has put the playhead once, which reads where the history stands before its first
      // call: a round held from here on holds back no call of the play's, only its reads.
      await drawUntil(tester, () => rig.playhead != null);
      // A frame of the play the clock is nowhere near, so only the pause's own answer says it.
      await tester.runAsync(() => rig.drew(2.5));
      final int asked = rig.host.previewShows.length;
      rig.round = Completer<void>();
      await tester.tap(find.byKey(const Key('preview-play')));
      await drawUntil(tester, () => rig.asked.contains('stop'));
      await drawUntil(tester, () => ((rig.playhead ?? 0) - 2.5).abs() < tick);
      // The engine has the place, and the document has not read it: the play still has the turn.
      await drawAWhile(tester);
      expect(session.edits.value, isFalse);
      rig.round!.complete();
      await drawUntil(tester, () => session.edits.value);
      expect(
        rig.document.playhead.value?.secondsOf(rig.comp),
        closeTo(2.5, tick),
      );
      // The frame on the screen is the one the playhead stands on, so the pause asks for none. The
      // rounds from here on are held back no more.
      rig.round = null;
      expect(await asksUntilMoved(tester, asked), isEmpty);
    });

    testWidgets('a pause the preview refuses asks for the frame where the '
        'playhead stands, though the play was there already', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = await openAndShow(tester);
      await play(tester);
      await drawUntil(tester, () => rig.playheadSeconds > start);
      // The preview may be drawing the play still, since it was not stopped: only a newer ask ends
      // that.
      rig.stopping = Completer<void>()
        ..future.ignore()
        ..completeError(
          const InternalErrorException('no stop', message: 'no stop came'),
        );
      final int asked = rig.host.previewShows.length;
      await tester.tap(find.byKey(const Key('preview-play')));
      await drawUntil(tester, () => session.edits.value);
      final double stood = rig.playheadSeconds;
      expect(await asksUntilMoved(tester, asked), <Matcher>[
        closeTo(stood, tick),
      ]);
    });

    testWidgets('a play that a refused frame ends asks for the frame where '
        'the playhead stands', (WidgetTester tester) async {
      final ProjectSession session = await openAndShow(tester);
      await play(tester);
      await drawUntil(tester, () => rig.playheadSeconds > start);
      final int asked = rig.host.previewShows.length;
      await tester.runAsync(() => rig.refusedPlay(undrawn));
      await drawUntil(tester, () => session.edits.value);
      final double stood = rig.playheadSeconds;
      expect(await asksUntilMoved(tester, asked), <Matcher>[
        closeTo(stood, tick),
      ]);
    });

    // A play's clock comes to stand while its last frame is drawn still, so that frame can be
    // refused before the play has settled and after.
    for (final bool settled in <bool>[false, true]) {
      for (final bool again in <bool>[false, true]) {
        testWidgets('a play at its end whose last frame is refused '
            '${settled ? 'once it has settled' : 'before it has settled'} asks '
            'once for the frame where the playhead stands, and '
            '${again ? 'not again once that is refused too' : 'shows it'}', (
          WidgetTester tester,
        ) async {
          final ProjectSession session = await openAndShow(tester);
          await tester.runAsync(() async {
            await rig.document.engine.time.set_(time: lastFrame - 0.2);
            await rig.document.refresh();
          });
          await drawUntil(
            tester,
            () => (rig.lastShow! - (lastFrame - 0.2)).abs() < tick,
          );
          await play(tester);
          final Completer<void> read = rig.round = Completer<void>();
          await drawUntil(
            tester,
            () => find.byIcon(Icons.play_arrow).evaluate().isNotEmpty,
          );
          Future<void> settle() async {
            rig.round = null;
            read.complete();
            await drawUntil(tester, () => session.edits.value);
          }

          expect(session.edits.value, isFalse);
          if (settled) await settle();
          final int asked = rig.host.previewShows.length;
          final int drawn = rig.presented.length;
          if (again) rig.refuseShow = exporting;
          await tester.runAsync(() => rig.refusedPlay(undrawn));
          if (!settled) await settle();
          expect(rig.playheadSeconds, closeTo(lastFrame, tick));
          await drawAWhile(tester);
          expect(
            rig.presented.skip(drawn),
            again ? isEmpty : <Matcher>[closeTo(lastFrame, tick)],
          );
          expect(await asksUntilMoved(tester, asked), <Matcher>[
            closeTo(lastFrame, tick),
          ]);
        });
      }
    }

    testWidgets('a pause pressed again before the bar is drawn anew asks '
        'nothing more of the preview', (WidgetTester tester) async {
      final ProjectSession session = await openAndShow(tester);
      await play(tester);
      // What a pause that finds nothing playing would ask of the preview, refused: an answer no
      // one waits for would be an error no one hears.
      rig.host.onPreviewShown((_) {
        rig.asked.add('shown');
        throw const InternalErrorException(
          'gone',
          message: 'the preview is gone',
        );
      });
      // Both presses land on the button as it was built while the play ran.
      await tester.tap(find.byKey(const Key('preview-play')));
      await tester.tap(find.byKey(const Key('preview-play')));
      await drawUntil(tester, () => session.edits.value);
      expect(rig.asked.where((String ask) => ask == 'stop'), hasLength(1));
      expect(rig.asked, isNot(contains('shown')));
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
      await drawUntil(tester, () => rig.playheadSeconds == lastFrame);
      await play(tester);
      expect(rig.plays.single.from, 0);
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
      expect(playPress(tester), isNull);
      hold.giveBack();
      await tester.pump();
      expect(playPress(tester), isNotNull);
    });

    testWidgets('a stage built anew while its pause is answered sends nothing '
        'after it has gone, and the new one takes the turn once the old one '
        'has settled', (WidgetTester tester) async {
      final ProjectSession session = await open(tester);
      await drawUntil(tester, () => find.byType(Texture).evaluate().isNotEmpty);
      // From here on the engine answers no command, and the preview no stop, until the test lets
      // it.
      rig
        ..commanding = Completer<void>()
        ..stopping = Completer<void>();
      await play(tester);
      // The play's first place is with the engine, unanswered, and its clock has gone past it, as
      // the bar says: the place after it waits to be sent.
      await drawUntil(tester, () => rig.playhead != null);
      final double sent = rig.playhead!;
      double barSays() => double.parse(
        tester
            .widget<Text>(find.byKey(const Key('preview-time')))
            .data!
            .split(' ')[0],
      );
      await drawUntil(tester, () => barSays() > sent + 0.02);
      await tester.tap(find.byKey(const Key('preview-play')));
      await drawUntil(tester, () => rig.asked.contains('stop'));
      // The stage whose pause is being answered goes, and another is made over the same project.
      // The layout keeps a standing pane through a switch of its own, so here it is the pane that
      // goes and is put back.
      await tester.pumpWidget(const SizedBox());
      final int placed = rig.commands[EngineCommandIds.timeSet]!;
      await drawUntil(tester, () => rig.asked.contains('end'));
      await show(tester, session);
      await drawUntil(
        tester,
        () =>
            rig.creates.length == 2 &&
            find.byType(Texture).evaluate().isNotEmpty,
      );
      expect(rig.asked, contains('end'), reason: 'the first stage\'s preview');
      // What the first stage sent is with the engine still: the turn is the first stage's.
      expect(session.edits.value, isFalse);
      expect(playPress(tester), isNull);
      rig.commanding!.complete();
      rig.stopping!.complete();
      await drawUntil(tester, () => playPress(tester) != null);
      expect(
        rig.commands[EngineCommandIds.timeSet],
        placed,
        reason: 'the stage that went away sent nothing after it went',
      );
      await play(tester);
      expect(rig.plays, hasLength(2));
      await tester.tap(find.byKey(const Key('preview-play')));
      await drawUntil(tester, () => session.edits.value);
    });

    /// Opens the stage and scrubs its bar, lifts the finger while the place it was last given is
    /// with the engine, which answers no command from then on until the test completes
    /// `rig.commanding`, and puts another stage over the same project in place of the first. The
    /// layout keeps a standing pane through a switch of its own, so here it is the pane that goes
    /// and is put back. Answers the project, how many places the engine was sent before that last
    /// one, and where the playhead stands once the engine has taken it.
    Future<(ProjectSession, int, double)> scrubLeftWithTheEngine(
      WidgetTester tester,
    ) async {
      final ProjectSession session = await open(tester);
      await drawUntil(tester, () => find.byType(Texture).evaluate().isNotEmpty);
      final Rect strip = tester.getRect(find.byKey(const Key('preview-scrub')));
      Offset at(double fraction) =>
          Offset(strip.left + strip.width * fraction, strip.center.dy);
      final TestGesture finger = await tester.startGesture(at(0.2));
      await finger.moveTo(at(0.3));
      // The places the finger has passed are answered; from here on the engine answers no
      // command until the test lets it.
      await drawUntil(
        tester,
        () => (rig.playheadSeconds - standsAt(tester, 0.3)).abs() < tick,
      );
      rig.commanding = Completer<void>();
      final int armed = rig.commands[EngineCommandIds.timeSet] ?? 0;
      final double lastPlace = standsAt(tester, 0.4);
      await finger.moveTo(at(0.4));
      // The drag ends with its last place still with the engine: its end waits on that answer.
      await drawUntil(
        tester,
        () => rig.commands[EngineCommandIds.timeSet] == armed + 1,
      );
      await finger.up();
      await tester.pumpWidget(const SizedBox());
      await drawUntil(tester, () => rig.asked.contains('end'));
      await show(tester, session);
      await drawUntil(tester, () => rig.creates.length == 2);
      return (session, armed, lastPlace);
    }

    testWidgets('a scrub whose last write is with the engine when its stage '
        'goes gives the turn back only once that write is answered', (
      WidgetTester tester,
    ) async {
      final (ProjectSession session, int armed, double lastPlace) =
          await scrubLeftWithTheEngine(tester);
      // What the scrub sent is with the engine still: the turn is the first stage's, and giving
      // back gives it nothing early — only the write's answer does.
      await drawAWhile(tester);
      expect(session.edits.value, isFalse);
      expect(playPress(tester), isNull);
      rig.commanding!.complete();
      await drawUntil(tester, () => session.edits.value);
      expect(rig.playheadSeconds, closeTo(lastPlace, tick));
      expect(
        rig.commands[EngineCommandIds.timeSet],
        armed + 1,
        reason: 'the stage that went away sent nothing after it went',
      );
    });

    testWidgets('a scrub whose last write is answered after its stage has gone '
        'keeps the turn until the document has read where that write put the '
        'playhead', (WidgetTester tester) async {
      final (ProjectSession session, int armed, double lastPlace) =
          await scrubLeftWithTheEngine(tester);
      // The write is answered, and the round the document asks for after it, which reads where
      // the write put the playhead, is held on its way.
      final int roundsBefore = rig.rounds;
      rig.round = Completer<void>();
      rig.commanding!.complete();
      await drawUntil(tester, () => rig.rounds > roundsBefore);
      await drawAWhile(tester);
      expect(
        session.edits.value,
        isFalse,
        reason: 'the write is answered, and the document has not read it',
      );
      expect(playPress(tester), isNull);
      rig.round!.complete();
      await drawUntil(tester, () => session.edits.value);
      expect(
        rig.playheadSeconds,
        closeTo(lastPlace, tick),
        reason: 'the document has read where the write put the playhead',
      );
      // The pane that stands in its place shows the frame there, not the place the finger left.
      await drawUntil(
        tester,
        () => (rig.presented.last - lastPlace).abs() < tick,
      );
      expect(
        rig.commands[EngineCommandIds.timeSet],
        armed + 1,
        reason: 'the stage that went away sent nothing after it went',
      );
    });

    testWidgets('a drag that finds the turn held asks for nothing', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = await openAndShow(tester);
      final EditHold hold = session.edits.take()!;
      await tester.pump();
      final int askedBefore = rig.host.previewShows.length;
      final TestGesture finger = await fingerOnBar(tester, 0.05, <double>[
        0.95,
      ]);
      await finger.up();
      await tester.pump();
      expect(rig.host.previewShows, hasLength(askedBefore));
      hold.giveBack();
      await tester.pump();
    });

    testWidgets('a finger that comes down while the last drag ends moves '
        'nothing', (WidgetTester tester) async {
      final ProjectSession session = await openAndShow(tester);
      // No round reads the first drag's place until the test lets it, so the drag keeps the turn.
      rig.round = Completer<void>();
      final Rect strip = tester.getRect(find.byKey(const Key('preview-scrub')));
      Offset at(double fraction) =>
          Offset(strip.left + strip.width * fraction, strip.center.dy);
      // No frame is drawn between the two: the second finger comes down on the bar as it was
      // built before the first drag began.
      final TestGesture first = await tester.startGesture(at(0.1));
      await first.moveTo(at(0.3));
      await first.moveTo(at(0.4));
      await first.up();
      final TestGesture second = await tester.startGesture(at(0.6));
      await second.moveTo(at(0.8));
      await second.moveTo(at(0.9));
      await second.up();
      await tester.pump();
      final double firstEnd = barSeconds(tester, 0.4);
      expect(
        rig.host.previewShows.where((show) => show.seconds > firstEnd + tick),
        isEmpty,
      );
      rig.round!.complete();
      await drawUntil(tester, () => session.edits.value);
      expect(rig.playheadSeconds, closeTo(standsAt(tester, 0.4), tick));
    });
  });
}
