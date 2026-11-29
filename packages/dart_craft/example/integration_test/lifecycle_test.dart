import 'dart:async';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/app_trip.dart';
import 'package:dart_craft_example/stand_in.dart';
import 'package:dart_craft_example/texture_check.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'preview_rig.dart';

/// What the app's own lifecycle does to a preview on a device, against the stand-in engine, on the frame feed:
/// the app leaves the screen and comes back, and the texture is drawn again by the native side alone.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final rig = PreviewRig()..useHooks();

  /// Waits until [done] holds, checking every 20 ms, for as long as the platform may take to act.
  Future<void> until(bool Function() done, String what) async {
    final limit = Stopwatch()..start();
    while (!done()) {
      if (limit.elapsed.inSeconds >= 20) fail('after 20 s still not: $what');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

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
    final shown = (await controller.show(source, seconds: seconds))!;
    await until(
      () => controller.handle.status.value.state == PreviewState.ready,
      'the preview is ready',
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
    await leaveScreen();
    await until(
      () => handle.status.value.state == PreviewState.lost,
      'the preview is lost',
    );
  }

  /// Comes back and waits until [handle] is `ready` and has been drawn after [before].
  Future<void> comeBack(PreviewHandle handle, PreviewShown before) async {
    await returnToScreen();
    await until(
      () =>
          handle.status.value.state == PreviewState.ready &&
          (handle.shown.value?.presentedMicros ?? 0) > before.presentedMicros,
      'the preview is ready and has drawn its last request again',
    );
  }

  testWidgets('a trip off the screen at rest loses the preview with no error, '
      'and the last request is drawn again on the return with no call from '
      'Dart', (tester) async {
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
  });

  testWidgets('a trip during a play ends the play, and the return draws the '
      'last request once and does not play again', (tester) async {
    final controller = await rig.preview(270, 480);
    final handle = controller.handle;
    final source = standInSource();
    final playback = await controller.play(
      source,
      from: 0,
      framesPerSecond: 30,
    );
    await rig.mount(tester, controller);
    await tester.pump(const Duration(milliseconds: 300));
    expect(playback.startMicros, greaterThan(0));

    await leave(handle);
    final atLost = handle.shown.value!;
    await comeBack(handle, atLost);
    final drawn = handle.shown.value!;
    // A play that was running would put thirty frames a second into the texture and report each.
    await tester.pump(const Duration(seconds: 1));
    expect(handle.shown.value, drawn);
    expect(handle.status.value.state, PreviewState.ready);
    expect(handle.status.value.error, isNull);
  });

  testWidgets('a request made while the app is off the screen is drawn when it '
      'is back, and the ask is answered then', (tester) async {
    final controller = await rig.preview(270, 480);
    final handle = controller.handle;
    final first = (await controller.show(standInSource(), seconds: 1))!;
    await rig.mount(tester, controller);
    await leave(handle);

    final asked = controller.show(standInSource(), seconds: 2.5);
    var answered = false;
    unawaited(asked.then((_) => answered = true));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(answered, isFalse);

    await returnToScreen();
    final shown = await asked.timeout(const Duration(seconds: 20));
    expect(shown!.seconds, 2.5);
    expect(shown.presentedMicros, greaterThan(first.presentedMicros));
    await until(
      () => handle.status.value.state == PreviewState.ready,
      'the preview is ready',
    );
    await expectShows(tester, 2.5);
  });

  testWidgets('a hundred trips leave the preview ready each time on the same '
      'texture, drawing the same picture', (tester) async {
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
  });

  testWidgets('memory running short while the app is off the screen leaves the '
      'preview lost as it was, tells Dart nothing more, and the return draws '
      'once', (tester) async {
    final controller = await rig.preview(270, 480);
    final handle = controller.handle;
    final heard = record(handle);
    final before = await showAndSettle(controller, standInSource(), 1);
    await rig.mount(tester, controller);
    await leave(handle);
    // Android takes the surface again for each trim, with no return between.
    await runShortOfMemory();
    await runShortOfMemory();
    // Flutter draws no frame while the app is away, so there is none to pump.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(handle.status.value.state, PreviewState.lost);
    await comeBack(handle, before);
    expect(heard.map((status) => status.state), [
      PreviewState.ready,
      PreviewState.lost,
      PreviewState.ready,
    ]);
    expect(heard.where((status) => status.error != null), isEmpty);
    await expectShows(tester, 1);
  });
}
