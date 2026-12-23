import 'dart:async';

import 'package:app_trip/app_trip.dart';
import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/stand_in.dart';
import 'package:dart_craft_example/texture_check.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';

import 'preview_rig.dart';

/// What the app's own lifecycle does to a preview on a device, against the stand-in engine, on the frame feed:
/// the app leaves the screen and comes back, and the texture is drawn again by the native side alone.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final rig = PreviewRig()..useHooks();

  /// Every status [handle] tells from now on.
  List<PreviewStatus> record(PreviewHandle handle) {
    final heard = <PreviewStatus>[];
    handle.status.addListener(() => heard.add(handle.status.value));
    return heard;
  }

  /// Shows [seconds], and waits until the status of its frame has been told too, which a `show`'s answer can overtake.
  Future<PreviewShown> showAndSettle(
    PreviewController controller,
    PreviewSource source,
    double seconds,
  ) async {
    final shown = (await answered(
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

  /// The texture, as Flutter composites it, is the stand-in's picture at [seconds], at 270 by 480.
  Future<void> expectShows(WidgetTester tester, double seconds) async {
    expect(
      difference(
        await rig.shownIn(tester),
        rig.expected(frameWidth: 270, frameHeight: 480, seconds: seconds),
      ),
      PreviewRig.isThePicture,
    );
  }

  /// Leaves the screen and waits until [handle] is `lost`.
  Future<void> leave(PreviewHandle handle) async {
    await answered(leaveScreen(), 'the app being sent off the screen');
    await waitUntil(
      () => handle.status.value.state == PreviewState.lost,
      'the preview becoming lost with the screen gone',
      standsAt: () => handle.status.value,
    );
  }

  /// Comes back and waits until [handle] is `ready` and has been drawn after [before].
  Future<void> comeBack(PreviewHandle handle, PreviewShown before) async {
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
  }

  boundedTestWidgets(
    'a trip off the screen at rest loses the preview with no error, '
    'and the last request is drawn again on the return with no call from '
    'Dart',
    (tester) async {
      final controller = await rig.preview(270, 480);
      final handle = controller.handle;
      final source = standInSource();
      final heard = record(handle);
      final before = await showAndSettle(controller, source, 1.25);
      await rig.mount(tester, controller);
      final textureId = handle.textureId;

      await leave(handle);
      expect(handle.status.value.error, isNull);
      await comeBack(handle, before);

      expect(handle.textureId, textureId);
      expect(handle.shown.value!.seconds, 1.25);
      expect(handle.shown.value!.source, same(source));
      // `ready` with the first frame, then `lost` and `ready`, in that order, and nothing else.
      expect(heard.map((status) => status.state), [
        PreviewState.ready,
        PreviewState.lost,
        PreviewState.ready,
      ]);
      await expectShows(tester, 1.25);
    },
    timeout: testLimit,
  );

  boundedTestWidgets('a trip during a play ends the play, and the return draws the '
      'last request once and does not play again', (tester) async {
    final controller = await rig.preview(270, 480);
    final handle = controller.handle;
    final source = standInSource();
    final playback = await answered(
      controller.play(source, from: 0, framesPerSecond: 30),
      'the play running while the app trips off the screen',
    );
    await rig.mount(tester, controller);
    await pumpFrame(
      tester,
      'the frames of the play before the app trips off the screen',
      after: const Duration(milliseconds: 300),
    );
    expect(playback.startMicros, greaterThan(0));
    expect(handle.playback.value, same(playback));

    await leave(handle);
    await waitUntil(
      () => handle.playback.value == null,
      'the end of the play the trip ended, told as the play under way',
      standsAt: () => handle.playback.value,
    );
    final atLost = handle.shown.value!;
    await comeBack(handle, atLost);
    final drawn = handle.shown.value!;
    // A play that was running would put thirty frames a second into the texture and report each.
    await pumpFrame(
      tester,
      'a second of frames after the return, in which a running play would draw',
      after: const Duration(seconds: 1),
    );
    expect(handle.shown.value, drawn);
    expect(handle.status.value.state, PreviewState.ready);
    expect(handle.status.value.error, isNull);
  }, timeout: testLimit);

  boundedTestWidgets('a request made while the app is off the screen is drawn when it '
      'is back, and the ask is answered then', (tester) async {
    final controller = await rig.preview(270, 480);
    final handle = controller.handle;
    final first = (await answered(
      controller.show(standInSource(), seconds: 1),
      'the frame drawn before the app leaves the screen',
    ))!;
    await rig.mount(tester, controller);
    await leave(handle);

    // The show's own answer, watched as it comes; its failure is heard where it is waited for.
    final asked = controller.show(standInSource(), seconds: 2.5);
    var answerCame = false;
    unawaited(asked.then((_) => answerCame = true, onError: (Object _) {}));
    await spend(
      const Duration(milliseconds: 300),
      'the answer that is to stay away while the app is off the screen',
    );
    expect(answerCame, isFalse);

    await answered(
      returnToScreen(),
      'the app being brought back with a show asked',
    );
    final shown = await answered(
      asked,
      'the show asked while the app was off the screen, answered on its return',
    );
    expect(shown!.seconds, 2.5);
    expect(shown.presentedMicros, greaterThan(first.presentedMicros));
    await waitUntil(
      () => handle.status.value.state == PreviewState.ready,
      'the preview becoming ready after the show asked off screen',
      standsAt: () => handle.status.value,
    );
    await expectShows(tester, 2.5);
  }, timeout: testLimit);

  boundedTestWidgets(
    'a hundred trips leave the preview ready each time on the same '
    'texture, drawing the same picture',
    (tester) async {
      final controller = await rig.preview(270, 480);
      final handle = controller.handle;
      final heard = record(handle);
      await showAndSettle(controller, standInSource(), 1.25);
      await rig.mount(tester, controller);
      final textureId = handle.textureId;
      for (var trip = 0; trip < 100; trip++) {
        final before = handle.shown.value!;
        await leave(handle);
        await comeBack(handle, before);
        expect(handle.status.value.error, isNull, reason: 'trip $trip');
      }
      expect(handle.textureId, textureId);
      // The first frame's, and two for each trip.
      expect(heard.length, 201);
      await expectShows(tester, 1.25);
    },
    // A hundred trips off the screen and back take more wall than a suite's test
    // limit, so this test names a longer one of its own; every wait inside still keeps
    // its patience' share of this longer time, and no single wait grows with it.
    timeout: const Timeout(Duration(minutes: 5)),
  );

  boundedTestWidgets(
    'memory running short while the app is off the screen leaves the '
    'preview lost as it was, tells Dart nothing more, and the return draws '
    'once',
    (tester) async {
      final controller = await rig.preview(270, 480);
      final handle = controller.handle;
      final heard = record(handle);
      final before = await showAndSettle(controller, standInSource(), 1);
      await rig.mount(tester, controller);
      await leave(handle);
      // A memory tell reaches the app's own memory path and touches no surface, on
      // either platform: the surface is taken on leaving and handed back on return,
      // and nothing in between.
      await answered(
        runShortOfMemory(),
        'the device being asked to run short of memory, the first time',
      );
      await answered(
        runShortOfMemory(),
        'the device being asked to run short of memory, the second time',
      );
      // Flutter draws no frame while the app is away, so there is none to pump.
      await spend(
        const Duration(milliseconds: 200),
        'the loss to reach the status with no frame to carry it',
      );
      expect(handle.status.value.state, PreviewState.lost);
      await comeBack(handle, before);
      expect(heard.map((status) => status.state), [
        PreviewState.ready,
        PreviewState.lost,
        PreviewState.ready,
      ]);
      expect(heard.where((status) => status.error != null), isEmpty);
      await expectShows(tester, 1);
    },
    timeout: testLimit,
  );
}
