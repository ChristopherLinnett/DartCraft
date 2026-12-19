// What both examples' measuring programs measure of a preview the same way, whichever engine it previews: its
// trips off the screen and back, what memory running short does to the app, and the small helpers their rows
// are made with.

import 'dart:developer' show Timeline;

import 'package:dart_craft/dart_craft.dart';

import 'app_trip.dart';

/// Whether [done] holds within [within] seconds, looked at [every] so often.
Future<bool> reached(
  bool Function() done, {
  required int within,
  Duration every = const Duration(milliseconds: 20),
}) async {
  final limit = Stopwatch()..start();
  while (!done()) {
    if (limit.elapsed.inSeconds >= within) {
      return false;
    }
    await Future<void>.delayed(every);
  }
  return true;
}

/// The median, the 95th of a hundred and the greatest of [values], or nothing when there are none.
Map<String, Object?> spread(List<num> values) {
  if (values.isEmpty) {
    return {'n': 0};
  }
  final sorted = [...values]..sort();
  num at(double part) => sorted[((sorted.length - 1) * part).round()];
  return {
    'n': sorted.length,
    'p50': at(0.5),
    'p95': at(0.95),
    'max': sorted.last,
  };
}

/// [count] trips of [controller]'s preview off the screen and back through this plugin's own native side, with a
/// play started by [play] before each trip when it is given, and what each came to: whether the preview was lost
/// and ready again, how long the return took to draw the last request again with no ask from Dart, what the native
/// side had drawn and Dart been told of each trip that was not drawn again, and the app's memory ([memoryNow])
/// every [every] trips and after the last.
Future<Map<String, Object?>> measureTrips(
  PreviewController controller, {
  required int count,
  int every = 10,
  Future<void> Function()? play,
}) async {
  final handle = controller.handle;
  // Looked at every 5 ms: how long the return takes to draw is one of the figures.
  Future<bool> until(bool Function() done) =>
      reached(done, within: 20, every: const Duration(milliseconds: 5));

  final backMicros = <int>[];
  final memory = <Map<String, Object?>>[];
  var lostEach = 0;
  var readyEach = 0;
  var withError = 0;
  var playOver = 0;
  final notDrawn = <Map<String, Object?>>[];
  for (var trip = 0; trip < count; trip++) {
    if (every > 0 && trip % every == 0) {
      memory.add({'trip': trip, ...await memoryNow()});
    }
    if (play != null) {
      await play();
    }
    await leaveScreen();
    if (await until(() => handle.status.value.state == PreviewState.lost)) {
      lostEach++;
    }
    if (handle.status.value.error != null) {
      withError++;
    }
    // Read once the preview is lost: a play reports its frames up to then, and none of them is the return's.
    final before = handle.shown.value?.presentedMicros ?? 0;
    final returned = Timeline.now;
    await returnToScreen();
    final drawn = await until(
      () =>
          handle.status.value.state == PreviewState.ready &&
          (handle.shown.value?.presentedMicros ?? 0) > before,
    );
    if (drawn) {
      readyEach++;
      backMicros.add(Timeline.now - returned);
    } else {
      // What the native side last drew, beside what Dart was told: a picture drawn and never told is another
      // miss than one never drawn.
      final native = await controller.currentShown();
      notDrawn.add({
        'trip': trip,
        'status': handle.status.value.state.name,
        'error': handle.status.value.error?.toString(),
        'toldSeconds': handle.shown.value?.seconds,
        'drawnSeconds': native?.seconds,
        'drawnSinceLost': (native?.presentedMicros ?? 0) > before,
      });
    }
    // A play that the trip did not end would report frames to the end of this wait.
    final reported = handle.shown.value?.presentedMicros;
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (handle.shown.value?.presentedMicros == reported) {
      playOver++;
    }
  }
  memory.add({'trip': count, ...await memoryNow()});
  return {
    'trips': count,
    'lostEach': lostEach,
    'readyAndDrawnEach': readyEach,
    'tripsNotDrawn': notDrawn,
    'tripsWithAnError': withError,
    'playOverAfterReturn': playOver,
    'returnToDrawnMicros': spread(backMicros),
    'memory': memory,
    'status': handle.status.value.state.name,
  };
}

/// Tells the app what the platform tells it when memory runs short, on Android at trim [androidLevel]
/// ([runShortOfMemory]'s when null), and reads what it holds ([memoryNow]) before, at once after, and [settle]
/// seconds after.
Future<Map<String, Object?>> measureMemoryRunsShort({
  int? androidLevel,
  int settle = 5,
}) async {
  final before = await memoryNow();
  await runShortOfMemory(androidLevel: androidLevel);
  final at = <String, Map<String, Object?>>{};
  for (final seconds in [0, settle]) {
    await Future<void>.delayed(Duration(seconds: seconds));
    at['after$seconds'] = await memoryNow();
  }
  return {'before': before, ...at};
}
