// The app's own window, turned with Flutter's `SystemChrome.setPreferredOrientations`, held over
// a real engine's preview: at rest across a turn to landscape and back; during a play, whose shown
// frames keep advancing to the end the play itself names; and with a composition resized before the
// turn, drawn at its new size after it. Every turn is watched by the view's own physical size, so a
// turn that does not reach the app as a new size ends its test by that name rather than pass on a
// window that never turned. Every test gives the window back to portrait when it ends, so a test
// after a turned one finds the window as it started. Nothing in this file asks which platform it
// runs on.

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'preview_scene.dart';
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  void holdsReady(PreviewController controller, String at) {
    final PreviewStatus status = controller.handle.status.value;
    expect(
      status.state,
      PreviewState.ready,
      reason: 'the preview stands ready $at',
    );
    expect(status.error, isNull, reason: 'the preview carries no error $at');
  }

  /// The window given back to the portrait it started in, whatever its test's own body left it
  /// standing in. The wait for its coming is the next test's, by name; the last test's coming has
  /// no witness but this call.
  void giveTheWindowBack() {
    addTearDown(
      () => answered(
        SystemChrome.setPreferredOrientations(<DeviceOrientation>[
          DeviceOrientation.portraitUp,
        ]),
        'the window given back to portrait',
      ),
    );
  }

  /// What a wait that never saw the window stand a way prints: the view's own physical size.
  String stands(WidgetTester tester) {
    final Size physical = tester.view.physicalSize;
    return 'physical ${physical.width} x ${physical.height}';
  }

  Future<void> windowStands(
    WidgetTester tester, {
    required bool landscape,
    required String what,
  }) => pumpUntil(
    tester,
    () {
      final Size physical = tester.view.physicalSize;
      return landscape
          ? physical.width > physical.height
          : physical.height > physical.width;
    },
    what,
    standsAt: () => stands(tester),
  );

  /// Turns the app's own window with Flutter's own call, and waits, watching the view's physical
  /// size, for it standing that way: the turn's own first proof, so a machine on which the window
  /// never turns ends the test here, with the sizes it saw, rather than pass on a window that
  /// stands as it did.
  Future<void> turn(WidgetTester tester, {required bool landscape}) async {
    final String want = landscape ? 'landscape' : 'portrait';
    await answered(
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        if (landscape)
          DeviceOrientation.landscapeLeft
        else
          DeviceOrientation.portraitUp,
      ]),
      'the window asked to stand $want',
    );
    await windowStands(
      tester,
      landscape: landscape,
      what:
          'the window standing $want, watched by the view\'s own physical '
          'size across the turn',
    );
  }

  boundedTestWidgets(
    'a turn of the window at rest, to landscape and back, holds the '
    'preview ready, error-free, on one texture, drawing the same composition',
    (WidgetTester tester) async {
      giveTheWindowBack();
      await windowStands(
        tester,
        landscape: false,
        what: 'the window standing portrait as it started',
      );
      final PreviewScene scene = await PreviewScene.start(GpuChoice.cpuOnly);
      final ItemReference comp = await scene.compositionOf();
      final PreviewController controller = await scene.previewing();
      final int texture = controller.handle.textureId;
      final PreviewShown? shown = await answered(
        controller.showComp(comp: comp, seconds: 0.5),
        'the frame shown at rest',
      );
      expect(shown?.seconds, 0.5);
      holdsReady(controller, 'before the turn');
      expectPixel(
        (await textureOf(tester, controller)).middle,
        await scene.frameMiddle(comp, 0.5, width),
        'the composition, before the turn',
      );

      await turn(tester, landscape: true);
      holdsReady(controller, 'after the turn to landscape');
      expect(
        controller.handle.textureId,
        texture,
        reason: 'the same texture id after the turn to landscape',
      );
      expect(
        controller.handle.pixelSize.value,
        previewPixels,
        reason: 'the turn of the window changed nothing of the preview\'s size',
      );
      expectPixel(
        (await textureOf(tester, controller)).middle,
        await scene.frameMiddle(comp, 0.5, width),
        'the same composition after the turn to landscape',
      );

      await turn(tester, landscape: false);
      holdsReady(controller, 'after the turn back to portrait');
      expect(
        controller.handle.textureId,
        texture,
        reason: 'the same texture id after the turn back to portrait',
      );
      expectPixel(
        (await textureOf(tester, controller)).middle,
        await scene.frameMiddle(comp, 0.5, width),
        'the same composition after the turn back to portrait',
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a turn of the window during a play keeps the shown frames advancing '
    'to the end the play itself names',
    (WidgetTester tester) async {
      giveTheWindowBack();
      await windowStands(
        tester,
        landscape: false,
        what:
            'the window standing portrait as it started, given back by the '
            'tear-down of the test before',
      );
      final PreviewScene scene = await PreviewScene.start(GpuChoice.cpuOnly);
      final ItemReference comp = await scene.compositionOf();
      final CompositionState figures = await scene.figuresOf(comp);
      final PreviewController controller = await scene.previewing();
      final int texture = controller.handle.textureId;
      await answered(
        controller.showComp(comp: comp, seconds: 0),
        'the frame shown before the play',
      );
      final List<double> reported = <double>[];
      controller.handle.shown.addListener(() {
        if (controller.handle.shown.value case final PreviewShown shown) {
          reported.add(shown.seconds);
        }
      });
      // The play names the composition's last frame as its end: the frame one before the duration.
      final double end = figures.duration - 1 / figures.frameRate;
      final PreviewPlayback playback = await answered(
        controller.playComp(figures, comp: comp, until: end),
        'the play started, ending at the composition\'s last frame',
      );
      expect(
        (playback.from, playback.rate, playback.until, playback.loop),
        (0, 1, end, false),
        reason: 'the play the figures and the named end make',
      );
      await waitUntil(
        () => reported.isNotEmpty && reported.last >= 1,
        'the play to be a second in, with its end still ahead',
      );
      final int beforeTurn = reported.length;
      final double startedAt = reported.last;
      expect(
        startedAt,
        lessThan(end - 1),
        reason:
            'the turn finds the play under way, a second of it at least '
            'still to go',
      );

      await turn(tester, landscape: true);

      // The shown frames go on advancing beyond where the turn found them, all the way to the
      // play's own end, and in order: a play whose frames stop at the turn fails the first wait,
      // and one that jumps or goes back anywhere, turn or no turn, fails the order.
      await waitUntil(
        () => reported.length > beforeTurn + 2 && reported.last > startedAt,
        'the shown frames advancing beyond the turn',
      );
      await waitUntil(
        () => reported.last >= end - 1 / (2 * figures.frameRate),
        'the play reaching its end across the turn, as it would without it',
      );
      for (int at = 1; at < reported.length; at++) {
        expect(
          reported[at],
          greaterThan(reported[at - 1]),
          reason: 'the shown frames keep advancing, the turn among them',
        );
      }
      final PreviewShown? stoppedOn = await answered(
        controller.stop(),
        'the preview stopped after the play reached its end',
      );
      expect(
        stoppedOn?.seconds,
        reported.last,
        reason: 'what it stopped on was what it last showed',
      );
      expect(
        stoppedOn?.seconds,
        closeTo(end, 1 / figures.frameRate),
        reason:
            'the play stands at the end it names, as it would have '
            'without the turn',
      );
      holdsReady(controller, 'after the turn during the play');
      expect(
        controller.handle.textureId,
        texture,
        reason: 'the same texture id across the play and its turn',
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a composition resized before a turn is drawn at its new size after '
    'it, behind the same texture, the window standing landscape',
    (WidgetTester tester) async {
      giveTheWindowBack();
      await windowStands(
        tester,
        landscape: false,
        what:
            'the window standing portrait as it started, given back by the '
            'tear-down of the test before',
      );
      final PreviewScene scene = await PreviewScene.start(GpuChoice.cpuOnly);
      final ItemReference comp = await scene.compositionOf();
      final CompositionState figures = await scene.figuresOf(comp);
      final PreviewController controller = await scene.previewing(
        const Size(1280, 720),
      );
      final int texture = controller.handle.textureId;
      await answered(
        controller.showComp(comp: comp, seconds: 0),
        'the frame shown before the resize',
      );
      expect(controller.handle.pixelSize.value, previewPixels);
      await answered(
        controller.playComp(figures, comp: comp, loop: true),
        'the loop started, so the frames keep coming across the turn',
      );
      await answered(
        scene.engine.comp.settings(comp: comp, width: 640, height: 360),
        'the composition resized to 640 by 360 before the turn',
      );

      await turn(tester, landscape: true);
      expect(
        controller.handle.textureId,
        texture,
        reason:
            'the turn changes the texture only through a new size: the '
            'id stands through it',
      );
      // The frames go on coming across the turn, and one of them brings the new size: the resized
      // composition is drawn at it by a frame drawn after the window turned.
      await waitUntil(
        () => controller.handle.pixelSize.value == const Size(640, 360),
        'the frame after the turn drawn at the new size',
        standsAt: () => controller.handle.pixelSize.value.toString(),
      );
      holdsReady(controller, 'after the turn across the resize');
      final PreviewShown? lastShown = controller.handle.shown.value;
      expectPixel(
        (await textureOf(tester, controller)).middle,
        await scene.frameMiddle(comp, lastShown?.seconds ?? 0, 640),
        'the composition at its new size, after the turn',
      );
      await answered(controller.stop(), 'the loop stopped after the turn');
    },
    timeout: testLimit,
  );
}
