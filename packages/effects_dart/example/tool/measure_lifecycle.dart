// What a real engine's preview does on a phone across its lifecycle: build the example in profile, for measuring,
// with this file as its target (`flutter build apk --profile -P measuringBuild=true -t tool/measure_lifecycle.dart`,
// or `flutter build ios --profile -t tool/measure_lifecycle.dart`), start it naming the part to run (see [_part]),
// and read the rows it prints, each a line `LC1B <json>`, and the same lines in `lc1b_rows.jsonl` in its temporary
// folder. Where a part needs a hand, the screen says what the hand is to do next. The program ends itself with
// `LC1B DONE`, after the part is done or [handLimit] has passed; one deadline, [programLimit], bounds every call it
// waits on, so a call that never answers ends it too, with an `overdue` row naming that call ([endMeasuring]).
// `LC1B DONE` is its last line: whatever answers late, no row comes after it, nothing is begun after the call in
// flight, which goes on to its own answer, and the screen asks the hand for nothing more.
//
// The engine is started with the GPU it prefers, so the preview has the GPU feed where the phone offers one, and the
// frame feed where its platform falls back: on Android when the engine refuses to attach the preview's surface, before
// anything is presented; on iOS when the preview's first present fails for anything but the frame itself, as when
// the engine refuses the GPU or the buffer, fails within, or the pool cannot make the buffer. `start` names the feed
// the preview started on; every other row's `feed` is the one that drew the last frame shown, as the status says it,
// which is what was measured. For the two parts a hand makes, the preview is asked for
// the whole of the window in physical pixels, as an app that fills the screen with it does; for the others, for the
// composition's own 1080 x 1920. `memory` rows are what the app holds as the platform counts it (`memoryNow` of
// `app_trip`).
//
// - `turn`: the phone turned to landscape and back, twice: at rest, and during a looped play. Each turn is seen as
//   the window's new physical size, which the preview is then asked for. A `turn` row says what the window and the
//   preview came to: the size asked, the size in use, the texture, the statuses told since the turn, and the first
//   frame put into the texture after the size was in use, at rest the answer of a `show` asked then, and during the
//   play the play's own next report. A rotation fires no callback of the platform's, so on Android the device's log
//   under `dart_craft` is read beside these rows for a cleanup.
// - `freeze`: a frame call of the engine after another, with no pause, while the preview plays, until the screen
//   has been off long enough for the platform to freeze the app, and the app is back on the screen. Each call that
//   took longer than [slowCall], or failed, is a `call` row with its start and end on the wall clock; a `gap` row is
//   a second's timer that ran late, which is the time the whole process stood still; `life` and `status` rows are
//   the app's lifecycle and the preview's status as they were told. Once the app has been back for [settleAfter]
//   the `thawed` row says how the call in flight across the longest gap ended and whether the calls after it
//   answered.
// - `trips`: [tripCount] trips off the screen and back through `app_trip`'s native side with a play started before
//   each, then as many at rest, as `measureTrips` of `app_trip` counts them, with the memory every ten trips.
// - `memory`: what a memory warning does to the app once the engine has drawn the composition at its size, three
//   times for each warning the platform gives (on Android the trim levels 20 and 40), as `measureMemoryRunsShort`
//   of `app_trip` reads them; beside the memory before the engine started and once it had drawn, which is the
//   engine's share.
// - `playhead`: the composition played at each of [plays], with the UI isolate idle and then busy 40 ms a frame.
//   A `playhead` row says, of each frame the play reported, how far the playhead an app draws from the play's own
//   clock (`PreviewPlayback.timeAt`) stood from that frame at the moment it was put into the texture, in
//   milliseconds of the composition's time and in its frames: the offset of that phone.
// - `gpu`, on Android: the engine gives its GPU up while the preview draws on the GPU feed, and takes one again, the
//   two calls the parent offers an app for leaving the foreground and coming back. Nothing in Dart asks them, so the
//   example's own native probe (`GpuProbe.kt` beside its `MainActivity`) starts the engine of this launch and asks the
//   parent's `suspendGpu` and `resumeGpu` of it; only a build made for measuring (`-P measuringBuild=true`) launched
//   with the part's route does so, and in any other build the probe refuses by name. A `gpu` row says, at each
//   step, what a draw was answered and what the preview's status, feed and texture were, and the `gpuHeld` row what
//   the steps came to.

// The rows are this program's output.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:app_trip/app_trip.dart';
import 'package:app_trip/measuring_run.dart';
import 'package:app_trip/preview_measures.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter/widgets.dart';

import '../integration_test/engine_questions.dart' show infoOnceTheGpuStarted;
import '../integration_test/support.dart' show foldersIn, makeSolidComposition;

// The rules this program ends by, which its tests hold it to.
export 'package:app_trip/measuring_run.dart'
    show MeasuringRun, doneWord, endMeasuring;

/// The part this start runs, `turn`, `freeze`, `trips`, `memory`, `playhead` or `gpu`, so that one build installed once
/// runs each: on Android the route the launch names (`am start ... --es route /freeze`); on iOS the word in the file
/// `lc1b_part` of the app's temporary folder, put there before the launch (`devicectl device copy to ... --domain-type
/// appDataContainer --destination tmp/lc1b_part`); and otherwise the define of the build.
String _part() {
  final String route = PlatformDispatcher.instance.defaultRouteName;
  if (route.length > 1) {
    return route.substring(1);
  }
  final File named = File('${Directory.systemTemp.path}/lc1b_part');
  return named.existsSync()
      ? named.readAsStringSync().trim()
      : const String.fromEnvironment('LC1B', defaultValue: 'turn');
}

/// How long the hand is waited for before the program ends without it.
const Duration handLimit = Duration(minutes: 14);

/// What the program is given beyond [handLimit] to start the engine before a part and to end it after.
const Duration endAllowance = Duration(minutes: 1);

/// The one deadline of the program, over every call it waits on, a call in flight across a freeze, the last show
/// and the end of the preview and the engine among them: a call that never answers ends the program here.
final Duration programLimit = handLimit + endAllowance;

/// The beat of the `freeze` part: a timer of this period that runs later than [standstill] says the whole process
/// stood still.
const Duration beat = Duration(seconds: 1);

/// A call that took longer than this is a row of its own.
const Duration slowCall = Duration(seconds: 2);

/// A second's timer that ran later than this says the process stood still.
const Duration standstill = Duration(seconds: 3);

/// How long the screen must be away before its return ends the `freeze` part: longer than the freeze's own delay.
const Duration awayEnough = Duration(seconds: 30);

/// How long the app runs on once it is back, so that the calls after the thaw are seen.
const Duration settleAfter = Duration(seconds: 20);

/// How many trips the `trips` part makes with a play, and as many at rest.
const int tripCount = 100;

/// The plays of the `playhead` part: forwards at the rates 1, 0.5 and 2, and at 1 across a loop of [loopSeconds].
const List<(double rate, bool loop)> plays = <(double, bool)>[
  (1, false),
  (0.5, false),
  (2, false),
  (1, true),
];

/// Where the loop of the `playhead` part wraps, so that a play of [playSeconds] wraps more than once.
const double loopSeconds = 2;

/// How long each play of the `playhead` part runs.
const double playSeconds = 4.5;

/// How long the UI isolate is held each Flutter frame, in milliseconds: 0 while it is idle.
int _jankMillis = 0;

/// The composition's figures, as [makeSolidComposition] makes it.
const CompositionState figures = CompositionState(
  width: 1080,
  height: 1920,
  frameRate: 30,
  duration: 10,
  background: RgbColor(0, 0, 0),
  resolution: 'full',
);

late File _rows;
final ValueNotifier<String> _say = ValueNotifier<String>('Starting...');

/// Says [words] on the screen, what the hand is to do next in [run], or nothing once the run has ended: the screen then
/// says that it has.
void _tell(MeasuringRun run, String words) {
  if (!run.ended) {
    _say.value = words;
  }
}

/// Prints [line] as one of this program's.
void _print(String line) => print('LC1B $line');

/// Prints [row] of [kind] and keeps it in the rows' file: the run's own writer, [MeasuringRun.row], is the one way a
/// part writes a row, and only the end writes here itself.
void _writeRow(String kind, Map<String, Object?> row) {
  final String line = jsonEncode(<String, Object?>{
    'kind': kind,
    'wallMillis': DateTime.now().millisecondsSinceEpoch,
    ...row,
  });
  _print(line);
  _rows.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
}

String _size(Size size) => '${size.width.round()}x${size.height.round()}';

/// The window's own size in physical pixels.
Size _window() =>
    WidgetsBinding.instance.platformDispatcher.views.first.physicalSize;

Map<String, Object?>? _shown(PreviewShown? shown) => shown == null
    ? null
    : <String, Object?>{
        'seconds': shown.seconds,
        'presentedMicros': shown.presentedMicros,
      };

/// Every status [controller] is told, with the moment it was told on the preview's clock, each a row of [run].
List<Map<String, Object?>> _statusesOf(
  PreviewController controller,
  MeasuringRun run,
) {
  final List<Map<String, Object?>> told = <Map<String, Object?>>[];
  final PreviewHandle handle = controller.handle;
  handle.status.addListener(() {
    final PreviewStatus status = handle.status.value;
    final Map<String, Object?> one = <String, Object?>{
      'micros': Timeline.now,
      'state': status.state.name,
      'error': ?status.error?.toString(),
    };
    told.add(one);
    run.row('status', one);
  });
  return told;
}

Future<void> main() async {
  final WidgetsBinding binding = WidgetsFlutterBinding.ensureInitialized();
  // The UI isolate is kept busy here, inside the app, and nowhere else on the phone.
  binding.addPersistentFrameCallback((_) {
    if (_jankMillis > 0) {
      final Stopwatch spinning = Stopwatch()..start();
      while (spinning.elapsedMilliseconds < _jankMillis) {}
      binding.scheduleFrame();
    }
  });
  runApp(const MeasuringScreen());
  final int code = await exitCodeAfter(measureLifecycle(_part()));
  _say.value = 'Done: thank you.';
  // The last row has reached the log and the file, and whoever started the program waits for its end.
  await Future<void>.delayed(const Duration(seconds: 2));
  exit(code);
}

/// Runs [part] under one deadline, [limit], which is [programLimit] when null, and says the program's last word.
Future<void> measureLifecycle(String part, {Duration? limit}) async {
  _rows = File('${Directory.systemTemp.path}/lc1b_rows.jsonl');
  if (_rows.existsSync()) {
    _rows.deleteSync();
  }
  await endMeasuring(
    limit ?? programLimit,
    (MeasuringRun run) => _measure(part, run),
    row: _writeRow,
    say: _print,
  );
}

/// The engine started, the composition made and previewed, [part] measured, and the preview and the engine ended,
/// each call named in [run] while it is waited on, and each row written through it. A part names each call it waits on
/// too, so that the deadline says which of them it was and none is begun after it.
Future<void> _measure(String part, MeasuringRun run) async {
  // Made before the first call, since a run that has ended by the time one answers keeps nothing more.
  final Directory scratch = Directory.systemTemp.createTempSync('lc1b-');
  final bool byHand = part == 'turn' || part == 'freeze';
  if (!byHand) {
    // No hand is there to keep the phone awake, and a phone that locks stops the app.
    await run.on('keepScreenOn', keepScreenOn);
  }
  run.row('memory', <String, Object?>{
    'at': 'before the engine started',
    ...await run.on('memoryNow', memoryNow),
  });
  final EffectsEngine engine = await run.on(
    'the engine\'s start',
    () => EffectsEngine.start(folders: foldersIn('${scratch.path}/container')),
  );
  // What is measured is the engine on its GPU, which it answers before.
  await run.on('the GPU\'s start', () => infoOnceTheGpuStarted(engine));
  final ItemReference comp = await run.on(
    'the composition',
    () => makeSolidComposition(
      engine,
      figures.duration.round(),
      name: 'Lifecycle',
      width: figures.width,
      height: figures.height,
      solidWidth: figures.width ~/ 2,
      solidHeight: figures.height ~/ 2,
    ),
  );
  final PreviewController controller = await run.on(
    'the preview\'s start',
    () => engine.startPreview(
      pixelSize: byHand
          ? _window()
          : Size(figures.width.toDouble(), figures.height.toDouble()),
    ),
  );
  // A preview that starts once the run has ended is not shown.
  if (run.ended) {
    return;
  }
  _texture.value = controller.handle.textureId;
  run.row('start', <String, Object?>{
    'part': part,
    'system': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    'feed': controller.handle.feed.name,
    'textureId': controller.handle.textureId,
    'window': _size(_window()),
    'inUse': _size(controller.handle.pixelSize.value),
  });
  final List<Map<String, Object?>> statuses = _statusesOf(controller, run);
  await run.on(
    'the part $part',
    () => switch (part) {
      'freeze' => _freeze(engine, comp, controller, run),
      'trips' => _trips(comp, controller, run),
      'memory' => _memory(comp, controller, run),
      'playhead' => _playhead(comp, controller, run),
      'gpu' => _gpu(comp, controller, run),
      _ => _turns(comp, controller, statuses, run),
    },
  );
  await run.on('the preview\'s end', controller.dispose);
  await run.on('the engine\'s shut down', engine.shutDown);
  scratch.deleteSync(recursive: true);
}

/// Whether the window stands wider than it is tall.
bool _landscape() => _window().width > _window().height;

/// Waits for the window to stand [landscape] or not, as the hand turns the phone, and answers false when
/// [until] passes first. A turn is taken as done once one frame has been laid out at the new size.
Future<bool> _windowStands(bool landscape, DateTime until) async {
  while (_landscape() != landscape) {
    if (DateTime.now().isAfter(until)) {
      return false;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  await SchedulerBinding.instance.endOfFrame;
  return true;
}

/// The first report of a frame put into the texture after [moment], or null when none comes within ten seconds.
Future<PreviewShown?> _presentedAfter(
  PreviewController controller,
  int moment,
) async {
  final Stopwatch waited = Stopwatch()..start();
  while (waited.elapsed < const Duration(seconds: 10)) {
    final PreviewShown? shown = controller.handle.shown.value;
    if (shown != null && shown.presentedMicros > moment) {
      return shown;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return null;
}

Future<void> _turns(
  ItemReference comp,
  PreviewController controller,
  List<Map<String, Object?>> statuses,
  MeasuringRun run,
) async {
  final DateTime until = DateTime.now().add(handLimit);
  final PreviewHandle handle = controller.handle;
  for (final bool playing in <bool>[false, true]) {
    final String phase = playing ? 'play' : 'rest';
    if (playing) {
      final PreviewPlayback playback = await run.on(
        'the play',
        () => controller.playComp(figures, comp: comp, loop: true),
      );
      run.row('played', <String, Object?>{'startMicros': playback.startMicros});
    } else {
      run.row('shown', <String, Object?>{
        'shown': _shown(
          await run.on(
            'the show at rest',
            () => controller.showComp(comp: comp, seconds: 1),
          ),
        ),
      });
    }
    for (final bool landscape in <bool>[true, false]) {
      final String way = landscape ? 'landscape' : 'portrait';
      _tell(
        run,
        '${playing ? 'Playing' : 'At rest'}.\nTurn the phone to $way.',
      );
      final int statusesBefore = statuses.length;
      final int drawnBefore = handle.stats.value.drawn;
      if (!await run.on(
        'the turn to $way, $phase',
        () => _windowStands(landscape, until),
      )) {
        run.row('timeout', <String, Object?>{
          'phase': phase,
          'waitingFor': way,
          'window': _size(_window()),
        });
        return;
      }
      final Size asked = _window();
      // The clock is read next to the call, so that naming it is no part of its time.
      final (int turnedAt, int inUseAt) = await run.on(
        'the size ${_size(asked)}, $phase',
        () async {
          final int asking = Timeline.now;
          await controller.setPixelSize(asked);
          return (asking, Timeline.now);
        },
      );
      final PreviewShown? after = await run.on(
        'the frame at the size ${_size(asked)}, $phase',
        () => playing
            ? _presentedAfter(controller, inUseAt)
            : controller.showComp(comp: comp, seconds: 1),
      );
      run.row('turn', <String, Object?>{
        'phase': phase,
        'to': way,
        'window': _size(asked),
        'inUse': _size(handle.pixelSize.value),
        'textureId': handle.textureId,
        'sizeAnsweredMillis': (inUseAt - turnedAt) / 1000,
        'frameAfter': _shown(after),
        'frameAfterIsLater': after != null && after.presentedMicros > inUseAt,
        'drawnSinceTurn': handle.stats.value.drawn - drawnBefore,
        'statusesSinceTurn': statuses.sublist(statusesBefore),
        'state': handle.status.value.state.name,
      });
    }
    if (playing) {
      run.row('stopped', <String, Object?>{
        'shown': _shown(await run.on('the play\'s stop', controller.stop)),
      });
    }
  }
}

Future<void> _freeze(
  EffectsEngine engine,
  ItemReference comp,
  PreviewController controller,
  MeasuringRun run,
) async {
  final DateTime until = DateTime.now().add(handLimit);
  final _Life life = _Life(run);
  WidgetsBinding.instance.addObserver(life);
  await run.on(
    'the play',
    () => controller.playComp(figures, comp: comp, loop: true),
  );
  _tell(
    run,
    'Calls running.\nPress the power button, leave the screen dark '
    'for two minutes, then wake and unlock the phone.',
  );

  // A beat: one that runs late says the whole process stood still for the time it was late.
  final List<(int, int)> gaps = <(int, int)>[];
  DateTime last = DateTime.now();
  final Timer beating = Timer.periodic(beat, (_) {
    final DateTime now = DateTime.now();
    final Duration late = now.difference(last) - beat;
    if (late > standstill) {
      gaps.add((last.millisecondsSinceEpoch, now.millisecondsSinceEpoch));
      run.row('gap', <String, Object?>{
        'fromMillis': last.millisecondsSinceEpoch,
        'toMillis': now.millisecondsSinceEpoch,
        'seconds': late.inMilliseconds / 1000,
      });
    }
    if (now.second % 10 == 0) {
      run.row('beat', <String, Object?>{'life': life.state});
    }
    last = now;
  });

  final List<Map<String, Object?>> calls = <Map<String, Object?>>[];
  int asked = 0;
  // Asked here, since the catch below would take the run's refusal of a call for what the call came to.
  while (!run.ended && DateTime.now().isBefore(until)) {
    final DateTime began = DateTime.now();
    String outcome = 'answered';
    try {
      await run.on(
        'frameBytes call $asked',
        () => engine.frameBytes(
          comp: comp,
          time: (asked % 300) / 30,
          maxSide: figures.height,
        ),
      );
    } on CraftException catch (error) {
      outcome = '${error.runtimeType}: $error';
    } on Object catch (error) {
      outcome = 'untyped ${error.runtimeType}: $error';
    }
    final DateTime ended = DateTime.now();
    final Map<String, Object?> call = <String, Object?>{
      'n': asked++,
      'startMillis': began.millisecondsSinceEpoch,
      'endMillis': ended.millisecondsSinceEpoch,
      'millis': ended.difference(began).inMilliseconds,
      'outcome': outcome,
    };
    calls.add(call);
    if (ended.difference(began) > slowCall || outcome != 'answered') {
      run.row('call', call);
    }
    if (life.backFor(awayEnough) > settleAfter) {
      break;
    }
  }
  beating.cancel();
  WidgetsBinding.instance.removeObserver(life);

  // The call in flight across the longest gap, and what the calls after it did.
  final (int, int)? longest = gaps.isEmpty
      ? null
      : gaps.reduce((a, b) => (b.$2 - b.$1) > (a.$2 - a.$1) ? b : a);
  final int across = longest == null ? -1 : callAcross(longest, calls);
  final List<Map<String, Object?>> afterwards = across < 0
      ? const <Map<String, Object?>>[]
      : calls.sublist(across + 1);
  final PreviewShown? shown = await run.on(
    'the show after the thaw',
    () => controller.showComp(comp: comp, seconds: 2),
  );
  run.row('thawed', <String, Object?>{
    'gaps': gaps.length,
    'longestGapSeconds': longest == null
        ? null
        : (longest.$2 - longest.$1) / 1000,
    'callAcross': across < 0 ? null : calls[across],
    'callsAfter': afterwards.length,
    'callsAfterAnswered': afterwards
        .where((Map<String, Object?> call) => call['outcome'] == 'answered')
        .length,
    'callsInAll': calls.length,
    'awaySeconds': life.awaySeconds,
    'showAfter': _shown(shown),
    'state': controller.handle.status.value.state.name,
  });
}

/// Which of [calls], made one after another, each with its `startMillis` and `endMillis`, was in flight across the
/// standstill [gap], or -1 for none. [gap] runs from the beat that last ran on time to the late beat: the process
/// stood still from before the next beat was due, within a [beat] of the gap's start, until it came back, within a
/// beat of the gap's end, since a late beat runs as soon as the process can. So the call in flight is the one that
/// began within the first of those beats or before it and ended within the last or after it, by its own times:
/// whatever ran first once the process came back, its answer or the late beat. A gap is kept only for a beat later
/// than [standstill], which is longer than a beat, so a gap is longer than two beats, and the call before the
/// standstill and the call after it are each outside one of the two.
int callAcross(
  (int fromMillis, int toMillis) gap,
  List<Map<String, Object?>> calls,
) => calls.indexWhere(
  (Map<String, Object?> call) =>
      (call['startMillis']! as int) <= gap.$1 + beat.inMilliseconds &&
      (call['endMillis']! as int) >= gap.$2 - beat.inMilliseconds,
);

Future<void> _trips(
  ItemReference comp,
  PreviewController controller,
  MeasuringRun run,
) async {
  _tell(run, 'Trips off the screen and back.\nNo hand needed.');
  for (final bool playing in <bool>[true, false]) {
    final String phase = playing ? 'with a play' : 'at rest';
    await run.on(
      'the show before the trips $phase',
      () => controller.showComp(comp: comp, seconds: 1),
    );
    final Map<String, Object?> trips = await run.on(
      'the trips $phase',
      () => measureTrips(
        controller,
        count: tripCount,
        play: playing
            ? () async {
                await controller.playComp(figures, comp: comp, loop: true);
              }
            : null,
      ),
    );
    // A row of each reading, since Android's log cuts a line of more than about a thousand characters.
    final Object? memory = trips.remove('memory');
    run.row('trips', <String, Object?>{'play': playing, ...trips});
    if (memory is List<Object?>) {
      for (final Object? reading in memory) {
        run.row('tripMemory', <String, Object?>{
          'play': playing,
          if (reading is Map<String, Object?>) ...reading,
        });
      }
    }
  }
}

Future<void> _memory(
  ItemReference comp,
  PreviewController controller,
  MeasuringRun run,
) async {
  _tell(run, 'Memory warnings.\nNo hand needed.');
  run.row('shown', <String, Object?>{
    'shown': _shown(
      await run.on(
        'the show before the warnings',
        () => controller.showComp(comp: comp, seconds: 1),
      ),
    ),
    'inUse': _size(controller.handle.pixelSize.value),
  });
  run.row('memory', <String, Object?>{
    'at': 'the composition drawn at its size',
    ...await run.on('memoryNow', memoryNow),
  });
  for (final int? level in Platform.isAndroid ? <int?>[20, 40] : <int?>[null]) {
    for (int time = 1; time <= 3; time++) {
      run.row('memoryRunsShort', <String, Object?>{
        'level': level,
        'run': time,
        ...await run.on(
          'the memory warning${level == null ? '' : ' at level $level'}, '
          'time $time',
          () => measureMemoryRunsShort(androidLevel: level),
        ),
      });
    }
  }
}

Future<void> _playhead(
  ItemReference comp,
  PreviewController controller,
  MeasuringRun run,
) async {
  _tell(run, 'Plays at three rates and a loop.\nNo hand needed.');
  final PreviewHandle handle = controller.handle;
  final double frame = 1000 / figures.frameRate;
  for (final int jank in <int>[0, 40]) {
    // The deadline may come in the wait at the end of the round before, which no call follows.
    if (run.ended) {
      return;
    }
    _jankMillis = jank;
    SchedulerBinding.instance.scheduleFrame();
    for (final (double rate, bool loop) in plays) {
      final String play =
          'the play at $rate${loop ? ', looped' : ''}, a frame busy $jank ms';
      await run.on(
        'the show before $play',
        () => controller.showComp(comp: comp, seconds: 0),
      );
      final List<(int, PreviewShown)> reports = <(int, PreviewShown)>[];
      void heard() {
        if (handle.shown.value case final PreviewShown shown) {
          reports.add((Timeline.now, shown));
        }
      }

      final PreviewStats before = handle.stats.value;
      handle.shown.addListener(heard);
      final PreviewPlayback playback = await run.on(
        play,
        () => controller.playComp(
          figures,
          comp: comp,
          rate: rate,
          until: loop ? loopSeconds : null,
          loop: loop,
        ),
      );
      await Future<void>.delayed(
        Duration(milliseconds: (playSeconds * 1000).round()),
      );
      await run.on('the stop of $play', controller.stop);
      handle.shown.removeListener(heard);
      // The counts are told at most once a second, the last a second at most after the last frame.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final PreviewStats after = handle.stats.value;
      final double span = loopSeconds * 1000;
      final List<double> offsets = <double>[
        for (final (_, PreviewShown shown) in reports)
          if (shown.presentedMicros >= playback.startMicros)
            () {
              final double ahead =
                  (playback.timeAt(shown.presentedMicros) - shown.seconds) *
                  1000;
              // Across a wrap the clock has gone back to the start while the frame drawn is the last before it:
              // the offset is the distance the other way round the loop.
              return loop && ahead.abs() > span / 2
                  ? ahead - ahead.sign * span
                  : ahead;
            }(),
      ];
      run.row('playhead', <String, Object?>{
        'jankMillis': jank,
        'rate': rate,
        'loop': loop,
        'feed': handle.status.value.feed?.name,
        'reports': offsets.length,
        'offsetMillis': spread(<num>[
          for (final double offset in offsets) (offset * 10).round() / 10,
        ]),
        'offsetFrames': spread(<num>[
          for (final double offset in offsets) (offset / frame).round(),
        ]),
        'reportLagMillis': spread(<num>[
          for (final (int told, PreviewShown shown) in reports)
            ((told - shown.presentedMicros) / 100).round() / 10,
        ]),
        'drawn': after.drawn - before.drawn,
        'late': after.late - before.late,
        'replaced': after.replaced - before.replaced,
        'state': handle.status.value.state.name,
      });
    }
  }
  _jankMillis = 0;
}

/// The example's own probe of the engine this launch started, on Android (`GpuProbe.kt` beside its `MainActivity`): it
/// asks the parent's engine to give its GPU up and to take one again.
const MethodChannel _gpuProbe = MethodChannel('effects_dart_example/gpu_probe');

Future<void> _gpu(
  ItemReference comp,
  PreviewController controller,
  MeasuringRun run,
) async {
  if (!Platform.isAndroid) {
    run.row('gpu', <String, Object?>{
      'step': 'not run',
      'why': 'the probe that gives the GPU up is Android\'s alone',
    });
    return;
  }
  _tell(
    run,
    'The engine gives its GPU up and takes one again.\nNo hand needed.',
  );
  final PreviewHandle handle = controller.handle;
  final int texture = handle.textureId;
  final List<Map<String, Object?>> steps = <Map<String, Object?>>[];

  /// The preview as it stands after [step], with [answered] beside it, kept and printed as a row.
  Map<String, Object?> stands(String step, Map<String, Object?> answered) {
    final PreviewStatus status = handle.status.value;
    final Map<String, Object?> row = <String, Object?>{
      'step': step,
      ...answered,
      'state': status.state.name,
      'error': ?status.error?.toString(),
      'errorType': ?status.error?.runtimeType.toString(),
      'feed': status.feed?.name,
      'textureId': handle.textureId,
    };
    steps.add(row);
    run.row('gpu', row);
    return row;
  }

  /// What a show at [seconds] is answered: the frame it drew, or the refusal it failed with.
  Future<Map<String, Object?>> show(double seconds) async {
    try {
      return <String, Object?>{
        'shown': _shown(
          await run.on(
            'the show at $seconds s',
            () => controller.showComp(comp: comp, seconds: seconds),
          ),
        ),
      };
    } on CraftException catch (refused) {
      return <String, Object?>{'refused': '$refused'};
    }
  }

  /// What the probe answers [method]: what the parent's call answered, or its refusal in its words.
  Future<Map<String, Object?>> ask(String method) async {
    try {
      return <String, Object?>{
        'answer': await run.on(
          'the probe\'s $method',
          () => _gpuProbe.invokeMethod<String>(method),
        ),
      };
    } on PlatformException catch (refused) {
      return <String, Object?>{
        'refused': '${refused.code}: ${refused.message}',
      };
    }
  }

  /// Waits until the preview's status is [state], for at most five seconds, and answers how long it took, or
  /// `null` when it did not come: a status is told on its own channel, after the call that brought it may have
  /// answered.
  Future<int?> statusComes(PreviewState state) async {
    final Stopwatch waited = Stopwatch()..start();
    final Completer<void> come = Completer<void>();
    void look() {
      if (handle.status.value.state == state && !come.isCompleted) {
        come.complete();
      }
    }

    handle.status.addListener(look);
    look();
    try {
      await come.future.timeout(const Duration(seconds: 5));
      return waited.elapsedMilliseconds;
    } on TimeoutException {
      return null;
    } finally {
      handle.status.removeListener(look);
    }
  }

  stands('drawn before', await show(0));
  stands('suspendGpu', await ask('suspend'));
  stands('drawn while suspended', await show(1));
  final Map<String, Object?> lost = stands('lost told', <String, Object?>{
    'afterMillis': await run.on(
      'the status lost',
      () => statusComes(PreviewState.lost),
    ),
  });
  final Map<String, Object?> again = stands(
    'drawn again while suspended',
    await show(1.5),
  );
  final Map<String, Object?> resumed = stands('resumeGpu', await ask('resume'));
  final Map<String, Object?> after = stands(
    'drawn after resume',
    await show(2),
  );
  final Map<String, Object?> ready = stands('ready told', <String, Object?>{
    'afterMillis': await run.on(
      'the status ready',
      () => statusComes(PreviewState.ready),
    ),
  });
  run.row('gpuHeld', <String, Object?>{
    'feed': handle.status.value.feed?.name,
    'lostUntilResume': <Map<String, Object?>>[lost, again, resumed].every(
      (Map<String, Object?> row) => row['state'] == PreviewState.lost.name,
    ),
    'errorWhileSuspended': lost['error'],
    'drawnAfterResume': after['shown'] != null,
    'readyAfterResume':
        ready['state'] == PreviewState.ready.name && ready['error'] == null,
    'sameTexture': steps.every(
      (Map<String, Object?> row) => row['textureId'] == texture,
    ),
  });
}

/// The app's lifecycle as it is told, and how long it was away from the screen.
final class _Life with WidgetsBindingObserver {
  _Life(this.run);

  /// The run each change is a row of.
  final MeasuringRun run;

  String state = 'resumed';
  DateTime? _leftAt;
  DateTime? _backAt;
  double? awaySeconds;

  @override
  void didChangeAppLifecycleState(AppLifecycleState next) {
    state = next.name;
    final DateTime now = DateTime.now();
    run.row('life', <String, Object?>{'state': state});
    if (next == AppLifecycleState.resumed) {
      if (_leftAt != null) {
        awaySeconds = now.difference(_leftAt!).inMilliseconds / 1000;
        _backAt = now;
      }
    } else if (_leftAt == null || _backAt != null) {
      _leftAt = now;
      _backAt = null;
    }
  }

  /// How long the app has been back on the screen after an absence of at least [away], or zero.
  Duration backFor(Duration away) {
    final DateTime? left = _leftAt;
    final DateTime? back = _backAt;
    if (left == null || back == null || back.difference(left) < away) {
      return Duration.zero;
    }
    return DateTime.now().difference(back);
  }
}

final ValueNotifier<int?> _texture = ValueNotifier<int?>(null);

/// The preview over the whole window, and what the hand is to do next over it.
final class MeasuringScreen extends StatelessWidget {
  /// The screen, which shows what the program's own state says.
  const MeasuringScreen({super.key});

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ValueListenableBuilder<int?>(
          valueListenable: _texture,
          builder: (_, int? id, _) =>
              id == null ? const SizedBox.expand() : Texture(textureId: id),
        ),
        Center(
          child: ValueListenableBuilder<String>(
            valueListenable: _say,
            builder: (_, String words, _) => Text(
              words,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 30,
                color: Color(0xFFFFFFFF),
                backgroundColor: Color(0xCC000000),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
