// What the app's own trip off the screen does to a real engine's preview: the app leaves the
// screen and comes back through `app_trip`, and every holding of this file is watched on the
// preview's own words — its status, its shown reports, its texture id — never on the clock, so
// a trip that never happened ends its test by the name of the wait that never saw its loss or
// its return rather than pass. At rest, the return draws the last request again with no call
// from Dart, on the same texture; during a play, the play is still drawing when the app leaves
// the screen, is over after the return, the return draws once, and no frame follows for a
// second of pumps; a show asked while the app is off the screen is answered only after the
// return, with the frame it asked for; memory running short off the screen adds no loss and no
// error, and the return draws once; and the engine lives through the trip whole, answering
// afterwards the composition made before it.
// Every test sets its own window upright before it starts, so it runs from the window it sets
// rather than one an earlier run left the device standing in. Everything is the scene of
// `preview_scene.dart` — the same engine, composition and readings the preview and rotation
// files hold — and nothing in this file asks which platform it runs on.

import 'dart:async';

import 'package:app_trip/app_trip.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/engine_platforms.dart' show effectsNoun;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'preview_scene.dart';
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// Every status [handle] tells from now on, in the order it tells them.
  List<PreviewStatus> record(PreviewHandle handle) {
    final List<PreviewStatus> heard = <PreviewStatus>[];
    handle.status.addListener(() => heard.add(handle.status.value));
    return heard;
  }

  /// The window set to stand portrait-up for the body, and given back to portrait when the test
  /// ends: a test therefore starts from the window it sets itself, whatever way an earlier run
  /// left the device's window standing, and the next test finds it as it found this one.
  Future<void> windowUpright(WidgetTester tester) async {
    Future<void> portrait() => answered(
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]),
      'the window set to stand portrait-up',
    );
    await portrait();
    addTearDown(portrait);
    await pumpUntil(
      tester,
      () => tester.view.physicalSize.height > tester.view.physicalSize.width,
      'the window standing portrait-up, as this test set it',
      standsAt: () => tester.view.physicalSize.toString(),
    );
  }

  /// Shows [source] at [seconds] and waits until the status of its frame has been told too,
  /// which a `show`'s answer can overtake, and answers what was drawn.
  Future<PreviewShown> showAndSettle(
    PreviewController controller,
    PreviewSource source,
    double seconds,
  ) async {
    final PreviewShown shown = (await answered(
      controller.show(source, seconds: seconds),
      'the frame of $seconds seconds the preview is shown with',
    ))!;
    await waitUntil(
      () => controller.handle.status.value.state == PreviewState.ready,
      'the preview becoming ready after that show',
      standsAt: () => controller.handle.status.value,
    );
    return shown;
  }

  /// Leaves the screen and waits until [handle] is lost.
  Future<void> leave(PreviewHandle handle) async {
    await answered(leaveScreen(), 'the app being sent off the screen');
    await waitUntil(
      () => handle.status.value.state == PreviewState.lost,
      'the preview becoming lost with the screen gone',
      standsAt: () => handle.status.value,
    );
  }

  /// Comes back and waits until [handle] is ready again and has put a drawing into its texture
  /// after [before] — the return's own drawing — and answers that drawing.
  Future<PreviewShown> comeBack(
    PreviewHandle handle,
    PreviewShown before,
  ) async {
    await answered(
      returnToScreen(),
      'the app being brought back to the screen',
    );
    await waitUntil(
      () =>
          handle.status.value.state == PreviewState.ready &&
          (handle.shown.value?.presentedMicros ?? 0) > before.presentedMicros,
      'the preview becoming ready and drawing its last request again',
      standsAt: () => (handle.status.value, handle.shown.value),
    );
    return handle.shown.value!;
  }

  /// How many drawings [handle] reports from now on, in a cell of one so every reader of it
  /// sees the number as it stands.
  List<int> counting(PreviewHandle handle) {
    final List<int> count = <int>[0];
    handle.shown.addListener(() => count[0]++);
    return count;
  }

  for (final GpuChoice gpu in GpuChoice.values) {
    boundedTestWidgets(
      'a trip off the screen at rest loses the preview with no error, and the last '
      'request is drawn again on the return with no call from Dart, on the same '
      'texture, with the engine\'s GPU ${gpu.name}',
      (WidgetTester tester) async {
        final PreviewScene scene = await PreviewScene.start(gpu);
        await windowUpright(tester);
        final ItemReference comp = await scene.compositionOf();
        final PreviewController controller = await scene.previewing();
        final PreviewHandle handle = controller.handle;
        final List<PreviewStatus> heard = record(handle);
        final PreviewSource source = compositionSource(comp);
        final PreviewShown before = await showAndSettle(
          controller,
          source,
          1.25,
        );
        await textureOf(tester, controller);
        final int textureId = handle.textureId;

        await leave(handle);
        expect(
          handle.status.value.error,
          isNull,
          reason: 'a screen taken away is no failure',
        );
        await comeBack(handle, before);

        expect(handle.textureId, textureId);
        final PreviewShown drawn = handle.shown.value!;
        expect(drawn.seconds, 1.25);
        expect(
          drawn.source,
          same(source),
          reason: 'the frame drawn again is the last one that was asked for',
        );
        expect(
          heard.map((PreviewStatus status) => status.state),
          <PreviewState>[
            PreviewState.ready,
            PreviewState.lost,
            PreviewState.ready,
          ],
        );
        expect(
          heard.where((PreviewStatus status) => status.error != null),
          isEmpty,
        );
        final ({Pixel middle, Pixel corner}) texture = await textureOf(
          tester,
          controller,
        );
        expectPixel(
          texture.middle,
          await scene.frameMiddle(comp, 1.25, previewPixels.width.round()),
          'the texture after the return, holding the frame it held before the trip',
        );
      },
      timeout: testLimit,
    );

    boundedTestWidgets(
      'a trip during a play leaves the play over, the return drawn once, and no '
      'frame following for a second of pumps, with the engine\'s GPU ${gpu.name}',
      (WidgetTester tester) async {
        final PreviewScene scene = await PreviewScene.start(gpu);
        await windowUpright(tester);
        final ItemReference comp = await scene.compositionOf();
        final PreviewController controller = await scene.previewing();
        final PreviewHandle handle = controller.handle;
        // The composition is three seconds long, and everything asked of the preview and pumped
        // before the app leaves takes part of those three seconds — about half a second on the
        // devices this runs on, more on a slower one. The play loops the composition, so it is
        // drawing at the leave however long the waits before it take, and it is a play that would
        // otherwise go on: the trip has a live play to end.
        await answered(
          controller.playComp(
            await scene.figuresOf(comp),
            comp: comp,
            from: 0,
            loop: true,
          ),
          'the play running while the app trips off the screen',
        );
        await textureOf(tester, controller);
        await pumpFrame(
          tester,
          'the frames of the play before the app trips off the screen',
          after: const Duration(milliseconds: 300),
        );
        // The preview's own word, just before the leave, that the play is running: the next
        // drawing it puts into its texture after this moment, which nothing but the play puts. A
        // play that had ended draws no more, and ends this test by these words rather than
        // letting the trip off the screen leave a play already over behind it. No clock is
        // asked: the clock a play answers with names the composition time a moment stands at,
        // which a play that stopped answers as readily as one still drawing.
        await presentedAfter(
          controller,
          'a frame of the play, just before the app trips off the screen',
        );

        expect(handle.playback.value, isNotNull);

        await leave(handle);
        await waitUntil(
          () => handle.playback.value == null,
          'the end of the play the trip ended, told as the play under way',
          standsAt: () => handle.playback.value,
        );
        final PreviewShown atLost = handle.shown.value!;
        final List<int> reports = counting(handle);
        await comeBack(handle, atLost);
        final PreviewShown drawn = handle.shown.value!;
        expect(
          reports[0],
          1,
          reason: 'the return drew once: the last request, and nothing besides',
        );

        await pumpFrame(
          tester,
          'a second of pumps after the return, in which a running play would draw',
          after: const Duration(seconds: 1),
        );
        expect(
          handle.shown.value,
          drawn,
          reason: 'the play the trip ended stayed ended: no frame follows',
        );
        expect(handle.status.value.state, PreviewState.ready);
        expect(handle.status.value.error, isNull);
      },
      timeout: testLimit,
    );

    boundedTestWidgets(
      'a show asked while the app is off the screen is answered only after the '
      'return, with the frame it asked for, with the engine\'s GPU ${gpu.name}',
      (WidgetTester tester) async {
        final PreviewScene scene = await PreviewScene.start(gpu);
        await windowUpright(tester);
        final ItemReference comp = await scene.compositionOf();
        final PreviewController controller = await scene.previewing();
        final PreviewHandle handle = controller.handle;
        final PreviewSource source = compositionSource(comp);
        final PreviewShown first = await showAndSettle(controller, source, 1);
        await textureOf(tester, controller);
        await leave(handle);

        // The show's own answer, watched as it comes; its failure is heard where it is waited for.
        final Future<PreviewShown?> asked = controller.show(
          source,
          seconds: 2.5,
        );
        bool answerCame = false;
        unawaited(
          asked.then(
            (PreviewShown? _) => answerCame = true,
            onError: (Object _) {},
          ),
        );
        await spend(
          const Duration(milliseconds: 300),
          'the answer that is to stay away while the app is off the screen',
        );
        expect(
          answerCame,
          isFalse,
          reason:
              'a frame cannot be drawn into a surface the app no longer has',
        );

        await answered(
          returnToScreen(),
          'the app being brought back with a show asked',
        );
        final PreviewShown? shown = await answered(
          asked,
          'the show asked while the app was off the screen, answered on its return',
        );
        expect(shown!.seconds, 2.5);
        expect(
          shown.presentedMicros,
          greaterThan(first.presentedMicros),
          reason: 'the answer came with a drawing, not before it',
        );
        await waitUntil(
          () => handle.status.value.state == PreviewState.ready,
          'the preview becoming ready after the show asked off screen',
          standsAt: () => handle.status.value,
        );
        final ({Pixel middle, Pixel corner}) texture = await textureOf(
          tester,
          controller,
        );
        expectPixel(
          texture.middle,
          await scene.frameMiddle(comp, 2.5, previewPixels.width.round()),
          'the frame the off-screen show asked for, once the app is back',
        );
      },
      timeout: testLimit,
    );

    boundedTestWidgets('memory running short while the app is off the screen adds no loss and no '
        'error, and the return draws once, with the engine\'s GPU '
        '${gpu.name}', (WidgetTester tester) async {
      final PreviewScene scene = await PreviewScene.start(gpu);
      await windowUpright(tester);
      final ItemReference comp = await scene.compositionOf();
      final PreviewController controller = await scene.previewing();
      final PreviewHandle handle = controller.handle;
      final List<PreviewStatus> heard = record(handle);
      final PreviewSource source = compositionSource(comp);
      final PreviewShown before = await showAndSettle(controller, source, 1);
      await textureOf(tester, controller);
      await leave(handle);

      // Two tells of memory running short, one level apart: the levels Android tells a
      // covered app at, and on iOS the system's own memory warning. Each reaches the app's
      // memory path and no surface: the trip took the surface, once, and a memory tell
      // takes no more, while the platform's preview tell says only what has changed — so
      // no second loss is even sent. Repeats are absorbed at that tell upstream, where 'a
      // cleanup gives a write up after its limit, and may come again and again' holds
      // repeated cleanups to the one `lost` Dart is told.
      await answered(
        runShortOfMemory(androidLevel: 40),
        'the device being asked to run short of memory, at the first level',
      );
      await answered(
        runShortOfMemory(androidLevel: 20),
        'the device being asked to run short of memory, at the lower level',
      );
      // Flutter draws no frame while the app is away, so there is none to pump.
      await spend(
        const Duration(milliseconds: 200),
        'any second loss the two tells might have, but may not, tell',
      );
      expect(
        handle.status.value.state,
        PreviewState.lost,
        reason: 'the tells left the preview lost as the trip left it',
      );

      final List<int> reports = counting(handle);
      await comeBack(handle, before);
      expect(
        reports[0],
        1,
        reason: 'the return drew once, and the tells had drawn nothing to add',
      );
      expect(heard.map((PreviewStatus status) => status.state), <PreviewState>[
        PreviewState.ready,
        PreviewState.lost,
        PreviewState.ready,
      ]);
      expect(
        heard.where((PreviewStatus status) => status.error != null),
        isEmpty,
      );
      expect(handle.shown.value!.seconds, 1);
    }, timeout: testLimit);

    boundedTestWidgets(
      'the engine across a trip: after the return, a composition made before the '
      'trip is still there, a new one reads back, and CraftEngine.running() names '
      'the engine, with the engine\'s GPU ${gpu.name}',
      (WidgetTester tester) async {
        final PreviewScene scene = await PreviewScene.start(gpu);
        await windowUpright(tester);
        final ItemReference before = await scene.compositionOf();
        final CompositionState figures = await scene.figuresOf(before);
        final PreviewController controller = await scene.previewing();
        final PreviewShown shown = await showAndSettle(
          controller,
          compositionSource(before),
          0.5,
        );
        await textureOf(tester, controller);

        await leave(controller.handle);
        await comeBack(controller.handle, shown);

        // A composition made before the trip is still there: its figures answer as they did,
        // where a composition the trip had taken would be refused by name.
        expect(await scene.figuresOf(before), figures);
        // A new one reads back.
        final ItemReference fresh = await scene.compositionOf();
        expect(await scene.figuresOf(fresh), figures);
        // And the engine itself is named among the running ones, as it was before the trip.
        expect(
          (await answered(
            CraftEngine.running(noun: effectsNoun),
            'the engines running after the return',
          )).map((CraftEngine engine) => engine.handle),
          contains(scene.core.handle),
        );
      },
      timeout: testLimit,
    );
  }
}
