// What the typed preview costs a phone with the real engine at 1080 x 1920: build the example with this file as its
// target (`flutter build apk --profile -t tool/measure_preview.dart`), start it, and read the rows it prints, each a
// line `FX4B <json>`, and the same lines in `fx4b_rows.jsonl` in its temporary folder. It ends itself with
// `FX4B DONE`, or `FX4B FAILED` and why; a step that has not answered by [fixedRunLimit] ends it too, with an `overdue`
// row naming that step ([endMeasuring]).
// A phone that locks its screen suspends the app, so the run is one of each part and shorter than the
// shortest time a phone waits before it does (30 seconds): start it again for another run. The engine has no GPU, so
// every preview is drawn by the frame feed.
//
// - `request`: how long the engine's own `previewRequest`, which every preview frame asks for the SDK's frame
//   request, takes from Dart, over a loop of 30 asks.
// - `play`: a play of the composition at 30 frames a second through `playComp`, over a texture Flutter shows. `chosen`
//   is how many frames of the composition the play's clock went through, from the first to the last it
//   drew, and `drawn` how many of them were put into the texture, so the play held its rate where the two are one
//   number; the rest are `replaced`, chosen while another was drawing and never seen. `late` ones are drawn and seen,
//   more than a frame's time after the vsync they were chosen at.
// - `resize`: a composition resized while it is previewed, and the size of the texture's next frame.
// - `twoHandles`: the play of two previews of the engine at once.

import 'dart:io';

import 'package:app_trip/measuring_run.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/widgets.dart';

import '../integration_test/support.dart' show foldersIn, makeSolidComposition;

const int width = 1080;
const int height = 1920;

/// The whole texture a preview here asks for.
const Size pixels = Size(1080, 1920);

/// How long each play runs, in seconds, which is shorter than the composition, so no play wraps.
const int playSeconds = 8;

/// The composition's figures, as [makeSolidComposition] makes it.
const CompositionState figures = CompositionState(
  width: width,
  height: height,
  frameRate: 30,
  duration: 10,
  background: RgbColor(0, 0, 0),
  resolution: 'full',
);

int _median(List<int> values) => (values.toList()..sort())[values.length ~/ 2];

/// The counts of each of [controllers], read once they have stopped: they are told at most once a second, the last time
/// a second at most after the last frame.
Future<List<PreviewStats>> _settled(List<PreviewController> controllers) async {
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  return <PreviewStats>[
    for (final PreviewController each in controllers) each.handle.stats.value,
  ];
}

/// What each of [controllers] put into its texture while all of them played [comp] at once.
Future<List<Map<String, Object?>>> _played(
  List<PreviewController> controllers,
  ItemReference comp,
) async {
  for (final PreviewController each in controllers) {
    await each.showComp(comp: comp, seconds: 0);
  }
  final List<PreviewStats> before = await _settled(controllers);
  final List<PreviewPlayback> plays = <PreviewPlayback>[
    for (final PreviewController each in controllers)
      await each.playComp(figures, comp: comp, until: figures.duration),
  ];
  await Future<void>.delayed(const Duration(seconds: playSeconds));
  // What the counts said a moment ago, since the last second is the one a reading of the render time is of.
  final List<PreviewStats> during = <PreviewStats>[
    for (final PreviewController each in controllers) each.handle.stats.value,
  ];
  final List<PreviewShown?> last = <PreviewShown?>[
    for (final PreviewController each in controllers) await each.stop(),
  ];
  final List<PreviewStats> after = await _settled(controllers);
  return <Map<String, Object?>>[
    for (int at = 0; at < controllers.length; at++)
      () {
        final int drawn = after[at].drawn - before[at].drawn;
        final int chosen = (last[at]!.seconds * figures.frameRate).round() + 1;
        return <String, Object?>{
          'feed': controllers[at].handle.feed.name,
          'seconds':
              (last[at]!.presentedMicros - plays[at].startMicros) / 1000000,
          'chosen': chosen,
          'drawn': drawn,
          'drawnPerSecond': drawn * figures.frameRate / chosen,
          'replaced': after[at].replaced - before[at].replaced,
          'late': after[at].late - before[at].late,
          'renderMillis': during[at].renderMillis,
        };
      }(),
  ];
}

/// How long each of thirty asks for a frame's request of [comp] took, in microseconds, after one that is not counted.
Future<List<int>> _asked(EffectsEngine engine, ItemReference comp) async {
  final List<int> asks = <int>[];
  final Stopwatch clock = Stopwatch();
  for (int taken = 0; taken < 31; taken++) {
    clock
      ..reset()
      ..start();
    await engine.request('previewRequest', <String, Object?>{
      'comp': comp,
      'time': taken / 30,
      'width': width,
      'height': height,
    });
    if (taken > 0) asks.add(clock.elapsedMicroseconds);
  }
  return asks;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  exit(await exitCodeAfter(measurePreview()));
}

/// Measures every part under one deadline, [limit], and says the program's last word.
Future<void> measurePreview({Duration limit = fixedRunLimit}) =>
    measureFixed('FX4B', _measure, limit: limit);

/// Every part in turn, each named in [run] as a whole: a name around each timed call would be in its time.
Future<void> _measure(MeasuringRun run) async {
  final Directory scratch = Directory.systemTemp.createTempSync('fx4b-');
  final EffectsEngine engine = await run.on(
    'the engine\'s start',
    () => EffectsEngine.start(
      folders: foldersIn('${scratch.path}/container'),
      gpu: GpuChoice.cpuOnly,
    ),
  );
  run.row('device', <String, Object?>{
    'system': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    'baseMB': (ProcessInfo.currentRss / 1048576).round(),
  });
  final ItemReference comp = await run.on(
    'the composition',
    () => makeSolidComposition(
      engine,
      figures.duration.round(),
      name: 'Preview',
      width: width,
      height: height,
    ),
  );
  final List<int> asks = await run.on('request', () => _asked(engine, comp));
  run.row('request', <String, Object?>{
    'size': '${width}x$height',
    'micros': asks,
    'medianMicros': _median(asks),
  });

  final List<PreviewController> pair = await run.on(
    'the previews\' start',
    () async => <PreviewController>[
      await engine.startPreview(pixelSize: pixels),
      await engine.startPreview(pixelSize: pixels),
    ],
  );
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        children: <Widget>[
          for (final PreviewController each in pair)
            Expanded(child: Texture(textureId: each.handle.textureId)),
        ],
      ),
    ),
  );
  final List<Map<String, Object?>> alone = await run.on(
    'play',
    () => _played(<PreviewController>[pair.first], comp),
  );
  run.row('play', alone.single);
  run.row('twoHandles', <String, Object?>{
    'handles': await run.on('twoHandles', () => _played(pair, comp)),
  });

  await run.on('resize', () async {
    await engine.comp.settings(comp: comp, width: 540, height: 960);
    await pair.first.showComp(comp: comp, seconds: 0);
  });
  final Size resized = pair.first.handle.pixelSize.value;
  run.row('resize', <String, Object?>{
    'from': '${width}x$height',
    'nextFrameSize': '${resized.width.round()}x${resized.height.round()}',
  });
  await run.on('the previews\' end', () async {
    for (final PreviewController each in pair) {
      await each.dispose();
    }
  });
  await run.on('the engine\'s shut down', engine.shutDown);
  scratch.deleteSync(recursive: true);
}
