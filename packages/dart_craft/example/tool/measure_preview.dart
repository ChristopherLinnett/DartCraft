// What a preview does on a phone, measured against the stand-in engine: the example with another `main`, built
// with this file as its target (`flutter build apk --profile -t tool/measure_preview.dart`, or `ios`), which
// does what it is told, one command at a time, and answers each with a row of JSON.
//
// On Android it is told over HTTP on port 8765 of the phone's own loopback, which `adb forward` brings to the
// machine: `curl 'http://127.0.0.1:<port>/show?id=a&t=1'`. On iOS, where nothing forwards a port, it is told at
// launch through the environment variable `CORE56_SCRIPT`, which the example's native side reads for it, its
// commands separated by `;`, and it prints each
// answer as a line `CORE56 <json>` and writes the same lines to `core56_rows.jsonl` in its temporary folder,
// with a line `BEGIN <command>` before each command runs, and ends itself after the line `DONE`.
//
// The commands, each with its parameters as a query:
// - `engine` (`gpu=cpu`): starts the stand-in engine every later preview is made of.
// - `create` (`id`, `w`, `h`), `size` (`id`, `w`, `h`), `dispose` (`id`): a preview, its asked size, its end.
// - `source` (`id`, `cw`, `ch`, `opaque`, `cost`): what the preview draws from now on: the content's pixel size,
//   whether its frames leave `transparent` out, and how long each holds the engine.
// - `show` (`id`, `t`), `play` (`id`, `from`, `fps`, `rate`, `until`, `loop`, `report`), `stop` (`id`).
// - `mount` (`ids`, `behind`, `layout`): which previews the screen shows, over what, and how: `plain`,
//   `overlay`, `clip`, `opacity`, `transform` or `list`.
// - `check` (`id`, `t`, `against`): reads the first mounted preview back and compares it with the stand-in's
//   picture at `t` seconds (the newest report's when left out), or with what the engine's own frame call answers
//   for the same request when `against` is `frame`, composited over what is behind it; `checkMany` (`id`, `n`)
//   does so for `n` frames at different times.
// - `churn` (`n`): makes a preview, asks it a frame or a play, and disposes it at once, `n` times over.
// - `ask` (`method`, and the stand-in's own parameters as whole numbers): a request of the stand-in engine.
// - `state` (`id`): the handle's values, and every status it has had with the moment it was told.
// - `measurePlay` (`id`, `seconds`, `fps`, `from`, `rate`, `until`, `loop`, `report`, `jank`, `footprint`): a
//   play with no Dart call for so long, with the UI isolate busy `jank` ms a frame: the frames put, replaced and
//   late, how late each report reached Dart, how far the playback clock is from the frame each report names,
//   and the app's memory every `footprint` seconds where the example's native side can say it; `with` names
//   a second preview that plays alongside.
// - `scrub` (`id`, `n`, `gap`): `n` asks, each when the one before has answered, or `gap` microseconds apart
//   without waiting; `askToFrame` (`id`, `n`): from an ask to the end of the Flutter frame after its answer.
// - `image` (`id`, `t`, `on`): shows the first mounted preview's frame at `t` as a `ui.Image` from the engine's
//   own frame call, in place of its texture and over the same background, until `on` is `0`: `check` then reads
//   what Flutter's own blend makes of the same pixels with no texture in the way.
// - `jank` (`ms`), `wait` (`ms`), `shot` (`name`): the whole screen as a PNG, as Flutter composited it.
// - `awaitTrip` (`seconds`, `scrub`): waits for the app to leave the screen and come back, asking a frame every
//   20 ms all the while when `scrub` is 1.
// - `probe` (`what`): asks the example's own native side, where it has something to tell.
// - `trips` (`id`, `n`, `play`, `memory`): `n` trips off the screen and back through the example's own native side,
//   with a play running over each when `play` is 1, and what each trip came to: whether the preview was lost and
//   ready again, how long the return took to draw the last request again, what the native side had drawn and
//   Dart been told of each trip that was not drawn again, and the app's memory every `memory` trips.
//   `memoryRunsShort` (`id`, `settle`, `level`): the app told what the platform tells it when memory runs short, on
//   Android at trim `level` (`runShortOfMemory`'s when left out), with the app's memory before, and `settle`
//   seconds after.

// The rows are this program's output.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/app_trip.dart';
import 'package:dart_craft_example/main.dart' show standInNoun;
import 'package:dart_craft_example/preview_box.dart';
import 'package:dart_craft_example/stand_in.dart';
import 'package:dart_craft_example/texture_check.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const _port = 8765;
const _tan = 0xD2B48C;
const _blue = 0x2D4BFF;
const _probe = MethodChannel('dart_craft_example/probe');

/// One preview the tool holds, with everything it was told.
final class _Held {
  _Held(this.controller) {
    final handle = controller.handle;
    handle.status.addListener(
      () => statuses.add({
        'micros': Timeline.now,
        'state': handle.status.value.state.name,
        'error': ?handle.status.value.error?.message,
      }),
    );
    handle.shown.addListener(() {
      if (handle.shown.value case final shown?) {
        reports.add((Timeline.now, shown));
      }
    });
  }

  final PreviewController controller;
  PreviewSource source = standInSource();
  final List<Map<String, Object?>> statuses = [];
  final List<(int, PreviewShown)> reports = [];
}

/// What the screen shows: which previews, over what, and how they are laid out.
typedef _Stage = ({List<_Held> previews, String behind, String layout});

final _stage = ValueNotifier<_Stage>((
  previews: const [],
  behind: 'none',
  layout: 'plain',
));
final Map<String, _Held> _previews = {};
final List<String> _lifecycle = [];
CraftEngine? _engine;
int _jankMillis = 0;
int _flutterFrames = 0;

void main() {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  binding.addObserver(_Lifecycle());
  // The UI isolate is kept busy here, inside the app, and nowhere else on the machine or the phone.
  binding.addPersistentFrameCallback((_) {
    if (_jankMillis > 0) {
      final spinning = Stopwatch()..start();
      while (spinning.elapsedMilliseconds < _jankMillis) {}
      binding.scheduleFrame();
    }
  });
  binding.addTimingsCallback((timings) => _flutterFrames += timings.length);
  runApp(const _Screen());
  // A phone that locks its screen suspends the app. An example without the probe measures all the same.
  unawaited(
    _probe.invokeMethod<Object?>('keepScreenOn').then((_) {}, onError: (_) {}),
  );
  unawaited(_start());
}

/// Follows the script the program was launched with, when the example's native side has one to give, and
/// otherwise waits to be told over HTTP.
Future<void> _start() async {
  String? script;
  try {
    script = await _probe.invokeMethod<String>('script');
  } on MissingPluginException {
    script = null;
  }
  await (script == null ? _serve() : _follow(script));
}

final class _Lifecycle with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _lifecycle.add('${Timeline.now} ${state.name}');
}

Future<void> _serve() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
  print('CORE56 listening on $_port');
  await for (final request in server) {
    final response = request.response;
    try {
      final answer = await _run(
        request.uri.path.substring(1),
        request.uri.queryParameters,
      );
      if (answer case final List<int> bytes) {
        response.headers.contentType = ContentType('image', 'png');
        response.add(bytes);
      } else {
        response.write(
          jsonEncode(<String, Object?>{'ok': true, ..._row(answer)}),
        );
      }
    } on Object catch (error) {
      response.write(jsonEncode({'ok': false, 'error': '$error'}));
    }
    await response.close();
  }
}

Future<void> _follow(String script) async {
  final rows = File('${Directory.systemTemp.path}/core56_rows.jsonl');
  void row(String line) {
    print('CORE56 $line');
    rows.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
  }

  for (final step in script.split(';').where((step) => step.isNotEmpty)) {
    final uri = Uri.parse(step.trim());
    Object? answer;
    // Said before the step runs: whoever watches the rows acts on a step that waits for them.
    row('BEGIN ${step.trim()}');
    try {
      answer = await _run(uri.path, uri.queryParameters);
      if (answer case final List<int> bytes) {
        final name = uri.queryParameters['name'] ?? 'shot';
        File('${Directory.systemTemp.path}/core56_$name.png')
            .writeAsBytesSync(bytes, flush: true);
        answer = <String, Object?>{'bytes': bytes.length};
      }
      row(
        jsonEncode(<String, Object?>{
          'step': step.trim(),
          'ok': true,
          ..._row(answer),
        }),
      );
    } on Object catch (error) {
      row(jsonEncode({'step': step.trim(), 'ok': false, 'error': '$error'}));
    }
  }
  row('DONE');
  // The program has nothing more to do, and whoever started it is waiting for it to end.
  await Future<void>.delayed(const Duration(milliseconds: 500));
  exit(0);
}

/// What a command answered, as the row it is: every command answers a map, or nothing.
Map<String, Object?> _row(Object? answer) =>
    answer is Map<String, Object?> ? answer : const {};

_Held _held(Map<String, String> query) =>
    _previews[query['id'] ?? 'a'] ??
    (throw StateError('no preview ${query['id'] ?? 'a'}'));

double _number(Map<String, String> query, String name, double otherwise) =>
    double.tryParse(query[name] ?? '') ?? otherwise;

int _whole(Map<String, String> query, String name, int otherwise) =>
    int.tryParse(query[name] ?? '') ?? otherwise;

Map<String, Object?>? _shown(PreviewShown? shown) => shown == null
    ? null
    : {'seconds': shown.seconds, 'presentedMicros': shown.presentedMicros};

Map<String, Object?> _stats(PreviewStats stats) => {
  'drawn': stats.drawn,
  'replaced': stats.replaced,
  'late': stats.late,
  'renderMillis': stats.renderMillis,
};

/// The median, the 95th of a hundred and the greatest of [values], or nothing when there are none.
Map<String, Object?> _spread(List<num> values) {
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

Future<Object?> _run(String command, Map<String, String> query) async {
  switch (command) {
    case 'engine':
      final gpu = query['gpu'] == 'cpu'
          ? GpuChoice.cpuOnly
          : GpuChoice.preferred;
      final engine = _engine = await CraftEngine.start(standInNoun, gpu: gpu);
      return {'handle': engine.handle, 'gpu': gpu.name};
    case 'create':
      final controller = await PreviewController.create(
        _engine!,
        pixelSize: Size(_number(query, 'w', 540), _number(query, 'h', 960)),
      );
      final held = _previews[query['id'] ?? 'a'] = _Held(controller);
      return _state(held);
    case 'source':
      final held = _held(query);
      held.source = standInSource(
        width: _whole(query, 'cw', standInWidth),
        height: _whole(query, 'ch', standInHeight),
        background: 0x203A8F,
        opaque: query['opaque'] == '1',
        costMillis: _whole(query, 'cost', 0),
      );
      return {'content': '${standInContent(held.source)}'};
    case 'show':
      final held = _held(query);
      final began = Timeline.now;
      final shown = await held.controller.show(
        held.source,
        seconds: _number(query, 't', 0),
      );
      return {'shown': _shown(shown), 'micros': Timeline.now - began};
    case 'play':
      final held = _held(query);
      final playback = await _play(held, query);
      return {'startMicros': playback.startMicros, 'now': Timeline.now};
    case 'stop':
      return {'shown': _shown(await _held(query).controller.stop())};
    case 'size':
      final held = _held(query);
      final began = Timeline.now;
      await held.controller.setPixelSize(
        Size(_number(query, 'w', 540), _number(query, 'h', 960)),
      );
      return {'micros': Timeline.now - began, ..._state(held)};
    case 'dispose':
      final held = _previews.remove(query['id'] ?? 'a')!;
      _stage.value = (
        previews: [
          for (final shown in _stage.value.previews)
            if (shown != held) shown,
        ],
        behind: _stage.value.behind,
        layout: _stage.value.layout,
      );
      await held.controller.dispose();
      return {'status': held.controller.handle.status.value.state.name};
    case 'mount':
      _stage.value = (
        previews: [
          for (final id in (query['ids'] ?? query['id'] ?? 'a').split(','))
            if (id.isNotEmpty) _previews[id]!,
        ],
        behind: query['behind'] ?? 'none',
        layout: query['layout'] ?? 'plain',
      );
      await SchedulerBinding.instance.endOfFrame;
      return {'mounted': _stage.value.previews.length};
    case 'check':
      return _check(_held(query), query);
    case 'checkMany':
      final held = _held(query);
      final means = <double>[];
      var greatest = 0;
      for (var n = 0; n < _whole(query, 'n', 30); n++) {
        final seconds = ((n * 37) % 150) / 30;
        await held.controller.show(held.source, seconds: seconds);
        final off = await _check(held, {'t': '$seconds'});
        means.add(off['mean']! as double);
        greatest = math.max(greatest, off['greatest']! as int);
      }
      return {
        'frames': means.length,
        'meanOfMeans': means.reduce((a, b) => a + b) / means.length,
        'worstMean': means.reduce(math.max),
        'greatest': greatest,
        'behind': _stage.value.behind,
      };
    case 'churn':
      var failed = 0;
      final count = _whole(query, 'n', 20);
      for (var n = 0; n < count; n++) {
        try {
          final controller = await PreviewController.create(
            _engine!,
            pixelSize: const Size(540, 960),
          );
          final source = standInSource(costMillis: 5);
          // A frame being drawn, a play that has started and a play that has not: each ended at once.
          final asked = switch (n % 3) {
            0 => controller.show(source, seconds: 1),
            1 => controller.play(source, from: 0, framesPerSecond: 60),
            _ => () async {
              await controller.play(source, from: 0, framesPerSecond: 60);
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }(),
          };
          if (n % 3 == 2) {
            await asked;
          } else {
            // Its answer, or its failure, is the dispose's doing either way.
            unawaited(asked.then((_) {}, onError: (Object _) {}));
          }
          await controller.dispose();
        } on CraftException {
          failed++;
        }
      }
      return {'made': count, 'failed': failed};
    case 'ask':
      return {
        'answer': await _engine!.request(query['method']!, {
          for (final MapEntry(:key, :value) in query.entries)
            if (key != 'method') key: int.parse(value),
        }),
      };
    case 'state':
      return _state(_held(query));
    case 'measurePlay':
      return _measurePlay(_held(query), query);
    case 'scrub':
      return _scrub(_held(query), query);
    case 'askToFrame':
      return _askToFrame(_held(query), query);
    case 'jank':
      _jankMillis = _whole(query, 'ms', 0);
      SchedulerBinding.instance.scheduleFrame();
      return {'jank': _jankMillis};
    case 'wait':
      await Future<void>.delayed(
        Duration(milliseconds: _whole(query, 'ms', 100)),
      );
      return {'lifecycle': _lifecycle};
    case 'awaitTrip':
      return _awaitTrip(
        _whole(query, 'seconds', 30),
        scrubbing: query['scrub'] == '1' ? _held(query) : null,
      );
    case 'image':
      // The same pixels as a `ui.Image` in place of the texture, composited by Flutter over the same background:
      // what Flutter's own blend makes of them, with no texture in the way.
      final held = _held(query);
      final pixels = held.controller.handle.pixelSize.value;
      _image.value?.dispose();
      _image.value = query['on'] == '0'
          ? null
          : await _engine!.frameImage(
              await standInFrameRequest(
                _engine!,
                held.source,
                seconds: _number(query, 't', 0),
                width: pixels.width.round(),
                height: pixels.height.round(),
              ),
            );
      await SchedulerBinding.instance.endOfFrame;
      return {
        'image': _image.value == null
            ? null
            : '${_image.value!.width}x${_image.value!.height}',
      };
    case 'shot':
      return _shot();
    case 'trips':
      return _trips(_held(query), query);
    case 'memoryRunsShort':
      return _memoryRunsShort(query);
    case 'probe':
      final answer = await _probe.invokeMethod<Object?>(
        query['what'] ?? 'state',
        query,
      );
      return {'probe': answer};
    default:
      throw ArgumentError('no command $command');
  }
}

Map<String, Object?> _state(_Held held) {
  final handle = held.controller.handle;
  return {
    'textureId': handle.textureId,
    'feed': handle.feed.name,
    'pixelSize':
        '${handle.pixelSize.value.width.round()}x${handle.pixelSize.value.height.round()}',
    'status': handle.status.value.state.name,
    'error': ?handle.status.value.error?.message,
    'shown': _shown(handle.shown.value),
    'stats': _stats(handle.stats.value),
    'statuses': held.statuses,
    'reports': held.reports.length,
    'now': Timeline.now,
    'lifecycle': _lifecycle,
  };
}

Future<PreviewPlayback> _play(_Held held, Map<String, String> query) =>
    held.controller.play(
      held.source,
      from: _number(query, 'from', 0),
      framesPerSecond: _number(query, 'fps', 30),
      rate: _number(query, 'rate', 1),
      until: double.tryParse(query['until'] ?? ''),
      loop: query['loop'] == '1',
      reportShown: query['report'] != '0',
    );

int Function(int x)? _behind(String name, int width) => switch (name) {
  'tan' => (x) => _tan,
  'split' => (x) => x < width ~/ 2 ? _tan : _blue,
  'black' => (x) => 0,
  _ => null,
};

/// Reads the first mounted preview back and compares it with what the stand-in drew for [held], composited over
/// what the screen paints behind it.
Future<Map<String, Object?>> _check(
  _Held held,
  Map<String, String> query,
) async {
  // A frame is in the texture when its call answers, and Flutter takes it up a moment later.
  await Future<void>.delayed(const Duration(milliseconds: 150));
  await SchedulerBinding.instance.endOfFrame;
  final boundary =
      _previewBoundary.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
  final began = Timeline.now;
  final picture = await readBack(
    boundary,
    ui.PlatformDispatcher.instance.views.first.devicePixelRatio,
  );
  final readMicros = Timeline.now - began;
  final pixels = held.controller.handle.pixelSize.value;
  final width = pixels.width.round();
  final height = pixels.height.round();
  final content = standInContent(held.source);
  final scale = math.min(
    1.0,
    math.min(width / content.width, height / content.height),
  );
  final frameWidth = math.max(1, (content.width * scale).round());
  final frameHeight = math.max(1, (content.height * scale).round());
  final seconds =
      double.tryParse(query['t'] ?? '') ??
      (await held.controller.currentShown())!.seconds;
  // The engine's own frame call for the same request, when asked, and otherwise the picture as the stand-in's
  // native sides describe it.
  final frame = query['against'] == 'frame'
      ? (await standInFrameOf(
          _engine!,
          held.source,
          seconds: seconds,
          width: width,
          height: height,
        )).bytes
      : standInPicture(frameWidth, frameHeight, seconds);
  final expected = composited(
    frame: frame,
    frameWidth: frameWidth,
    frameHeight: frameHeight,
    width: width,
    height: height,
    behind: _behind(_stage.value.behind, width),
  );
  final off = difference(picture, expected);
  // Where the two first part, and how many pixels do: a difference of a level in one block reads differently
  // from one spread over the picture.
  var pixelsOff = 0;
  String? firstOff;
  for (var y = 0; y < height; y++) {
    var a = y * picture.width * 4;
    var b = y * width * 4;
    for (var x = 0; x < width; x++, a += 4, b += 4) {
      if (picture.rgba[a] != expected.rgba[b] ||
          picture.rgba[a + 1] != expected.rgba[b + 1] ||
          picture.rgba[a + 2] != expected.rgba[b + 2] ||
          picture.rgba[a + 3] != expected.rgba[b + 3]) {
        pixelsOff++;
        firstOff ??=
            'at $x,$y shown ${pixelAt(picture, x, y)} '
            'expected ${pixelAt(expected, x, y)}';
      }
    }
  }
  return {
    'mean': off.mean,
    'greatest': off.greatest,
    'pixelsOff': pixelsOff,
    'firstOff': ?firstOff,
    'texture': '${width}x$height',
    'frame': '${frameWidth}x$frameHeight',
    'read': '${picture.width}x${picture.height}',
    'seconds': seconds,
    'behind': _stage.value.behind,
    'readMicros': readMicros,
  };
}

final _previewBoundary = GlobalKey();

/// An image the first mounted preview is shown as in place of its texture, when there is one.
final _image = ValueNotifier<ui.Image?>(null);
final _screenBoundary = GlobalKey();

Future<Map<String, Object?>> _measurePlay(
  _Held held,
  Map<String, String> query,
) async {
  final handle = held.controller.handle;
  final seconds = _number(query, 'seconds', 10);
  // The counts settle first: they are told at most once a second, and once when drawing stops.
  await Future<void>.delayed(const Duration(milliseconds: 1300));
  final before = handle.stats.value;
  held.reports.clear();
  _jankMillis = _whole(query, 'jank', 0);
  SchedulerBinding.instance.scheduleFrame();
  final framesBefore = _flutterFrames;
  // A second preview that plays alongside, when one is named: of the same engine, on its one thread.
  final other = _previews[query['with']];
  final otherBefore = other?.controller.handle.stats.value;
  if (other != null) {
    await other.controller.play(
      other.source,
      from: 0,
      framesPerSecond: _number(query, 'fps', 30),
    );
  }
  final asked = Timeline.now;
  final playback = await _play(held, query);
  final answered = Timeline.now;
  final every = _whole(query, 'footprint', 0);
  final footprints = <double>[];
  if (every > 0) {
    for (var passed = 0; passed < seconds; passed += every) {
      await Future<void>.delayed(Duration(seconds: every));
      final bytes = await _probe.invokeMethod<int>('footprint');
      footprints.add(((bytes ?? 0) / (1024 * 1024) * 10).round() / 10);
    }
  } else {
    await Future<void>.delayed(
      Duration(milliseconds: (seconds * 1000).round()),
    );
  }
  final stopping = Timeline.now;
  final last = await held.controller.stop();
  final stopped = Timeline.now;
  await other?.controller.stop();
  final flutterFrames = _flutterFrames - framesBefore;
  _jankMillis = 0;
  await Future<void>.delayed(const Duration(milliseconds: 1300));
  final after = handle.stats.value;
  final fps = playback.framesPerSecond;
  final reports = [...held.reports];
  return {
    'startMicros': playback.startMicros,
    'askToStartMicros': playback.startMicros - asked,
    'askToAnswerMicros': answered - asked,
    'stopMicros': stopped - stopping,
    'playedMicros': (last?.presentedMicros ?? stopping) - playback.startMicros,
    // The frames the clock had chosen by the last one put: what a play that missed none has drawn.
    'due': last == null
        ? 0
        : ((last.seconds - playback.timeAt(playback.startMicros)) * fps)
                  .round()
                  .abs() +
              1,
    'drawn': after.drawn - before.drawn,
    'replaced': after.replaced - before.replaced,
    'late': after.late - before.late,
    'renderMillis': after.renderMillis,
    'last': _shown(last),
    'reports': reports.length,
    'reportLagMicros': _spread([
      for (final (told, shown) in reports) told - shown.presentedMicros,
    ]),
    // How many frames the clock is ahead of the frame each report names, at the moment it was put.
    'clockAheadFrames': _spread([
      for (final (_, shown) in reports)
        ((playback.timeAt(shown.presentedMicros) - shown.seconds) * fps)
            .round(),
    ]),
    'flutterFrames': flutterFrames,
    if (every > 0) 'footprintMegabytes': footprints,
    if (other != null && otherBefore != null)
      'other': {
        'drawn': other.controller.handle.stats.value.drawn - otherBefore.drawn,
        'replaced':
            other.controller.handle.stats.value.replaced - otherBefore.replaced,
        'late': other.controller.handle.stats.value.late - otherBefore.late,
      },
    'jank': _whole(query, 'jank', 0),
    'status': handle.status.value.state.name,
  };
}

Future<Map<String, Object?>> _scrub(
  _Held held,
  Map<String, String> query,
) async {
  final handle = held.controller.handle;
  await Future<void>.delayed(const Duration(milliseconds: 1300));
  final before = handle.stats.value;
  final count = _whole(query, 'n', 100);
  final gap = _whole(query, 'gap', 0);
  double time(int n) => 2.5 + 2.4 * math.sin(n * 0.37);
  final began = Timeline.now;
  var answered = 0;
  if (gap == 0) {
    for (var n = 0; n < count; n++) {
      if (await held.controller.show(held.source, seconds: time(n)) != null) {
        answered++;
      }
    }
  } else {
    final asks = <Future<PreviewShown?>>[];
    for (var n = 0; n < count; n++) {
      asks.add(held.controller.show(held.source, seconds: time(n)));
      await Future<void>.delayed(Duration(microseconds: gap));
    }
    answered = (await Future.wait(asks)).nonNulls.length;
  }
  final micros = Timeline.now - began;
  await Future<void>.delayed(const Duration(milliseconds: 1300));
  final after = handle.stats.value;
  return {
    'asked': count,
    'drawnAnswers': answered,
    'micros': micros,
    'drawnPerSecond': answered * 1e6 / micros,
    'drawn': after.drawn - before.drawn,
    'replaced': after.replaced - before.replaced,
    'renderMillis': after.renderMillis,
  };
}

Future<Map<String, Object?>> _askToFrame(
  _Held held,
  Map<String, String> query,
) async {
  final count = _whole(query, 'n', 30);
  final toAnswer = <int>[];
  final toFrame = <int>[];
  for (var n = 0; n < count; n++) {
    final asked = Timeline.now;
    await held.controller.show(held.source, seconds: n / 10);
    toAnswer.add(Timeline.now - asked);
    await SchedulerBinding.instance.endOfFrame;
    toFrame.add(Timeline.now - asked);
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return {
    'askToAnswerMicros': _spread(toAnswer),
    'askToFrameMicros': _spread(toFrame),
  };
}

/// What the app holds in memory as the example's native side counts it, in kilobytes: Android's PSS, graphics
/// memory, Java heap and native heap, and iOS's physical footprint.
Future<Map<String, Object?>> _memory() async {
  if (Platform.isAndroid) {
    return {...?(await _probe.invokeMapMethod<String, Object?>('memory'))};
  }
  final bytes = await _probe.invokeMethod<int>('footprint');
  return {'footprintKb': (bytes ?? 0) ~/ 1024};
}

/// Whether [done] holds within [within] seconds, looked at [every] so often.
Future<bool> _reached(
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

/// Sends the app off the screen and back [query]'s `n` times, one trip after the other.
Future<Map<String, Object?>> _trips(
  _Held held,
  Map<String, String> query,
) async {
  final count = _whole(query, 'n', 10);
  final every = _whole(query, 'memory', 10);
  final playing = _whole(query, 'play', 0) == 1;
  final handle = held.controller.handle;
  // Looked at every 5 ms: how long the return takes to draw is one of the figures.
  Future<bool> until(bool Function() done) =>
      _reached(done, within: 20, every: const Duration(milliseconds: 5));

  final backMicros = <int>[];
  final memory = <Map<String, Object?>>[];
  var lostEach = 0;
  var readyEach = 0;
  var withError = 0;
  var playOver = 0;
  final notDrawn = <Map<String, Object?>>[];
  for (var trip = 0; trip < count; trip++) {
    if (every > 0 && trip % every == 0) {
      memory.add({'trip': trip, ...await _memory()});
    }
    if (playing) {
      await held.controller.play(held.source, from: 0, framesPerSecond: 30);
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
      final native = await held.controller.currentShown();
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
  memory.add({'trip': count, ...await _memory()});
  return {
    'trips': count,
    'lostEach': lostEach,
    'readyAndDrawnEach': readyEach,
    'tripsNotDrawn': notDrawn,
    'tripsWithAnError': withError,
    'playOverAfterReturn': playOver,
    'returnToDrawnMicros': _spread(backMicros),
    'memory': memory,
    'status': handle.status.value.state.name,
  };
}

/// Tells the app what the platform tells it when memory runs short, and reads what it holds before and after.
Future<Map<String, Object?>> _memoryRunsShort(Map<String, String> query) async {
  final before = await _memory();
  await runShortOfMemory(androidLevel: int.tryParse(query['level'] ?? ''));
  final at = <String, Map<String, Object?>>{};
  for (final seconds in [0, _whole(query, 'settle', 5)]) {
    await Future<void>.delayed(Duration(seconds: seconds));
    at['after$seconds'] = await _memory();
  }
  return {'before': before, ...at};
}

/// Waits for the app to leave the screen and come back, for no longer than [seconds] each way.
Future<Map<String, Object?>> _awaitTrip(int seconds, {_Held? scrubbing}) async {
  final binding = WidgetsBinding.instance;
  // A frame asked every 20 ms all the while, when there is something to scrub.
  final asks = <Future<PreviewShown?>>[];
  var failed = 0;
  var over = false;
  if (scrubbing != null) {
    unawaited(() async {
      for (var n = 0; !over; n++) {
        asks.add(
          scrubbing.controller
              .show(scrubbing.source, seconds: (n % 150) / 30)
              .then<PreviewShown?>(
                (shown) => shown,
                onError: (Object _) {
                  failed++;
                  return null;
                },
              ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }());
  }
  Future<bool> until(bool Function(AppLifecycleState? state) reached) =>
      _reached(() => reached(binding.lifecycleState), within: seconds);

  // An app not yet resumed when this starts is still arriving, which is no departure.
  await until((state) => state == AppLifecycleState.resumed);
  final left = await until((state) => state != AppLifecycleState.resumed);
  final leftAt = Timeline.now;
  final back =
      left && await until((state) => state == AppLifecycleState.resumed);
  final awayMicros = Timeline.now - leftAt;
  over = true;
  // Every ask made on the way out, in the background and on the way back is answered once the app is back.
  final drawn = (await Future.wait(asks)).nonNulls.length;
  return {
    'left': left,
    'back': back,
    'awayMicros': awayMicros,
    if (scrubbing != null) 'asked': asks.length,
    if (scrubbing != null) 'failedAsks': failed,
    if (scrubbing != null) 'drawnAsks': drawn,
    'lifecycle': _lifecycle,
  };
}

Future<List<int>> _shot() async {
  await SchedulerBinding.instance.endOfFrame;
  final boundary =
      _screenBoundary.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
  final image = await boundary.toImage(
    pixelRatio: ui.PlatformDispatcher.instance.views.first.devicePixelRatio,
  );
  try {
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    image.dispose();
  }
}

/// The measuring screen: the app's own widgets around Flutter's `Texture`, in each of the ways an app lays a
/// preview out.
class _Screen extends StatelessWidget {
  const _Screen();

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: RepaintBoundary(
      key: _screenBoundary,
      child: ColoredBox(
        color: const Color(0xFF30343C),
        child: ValueListenableBuilder<_Stage>(
          valueListenable: _stage,
          builder: (context, stage, _) => _laidOut(stage),
        ),
      ),
    ),
  );
}

Widget? _behindWidget(String name) => switch (name) {
  'tan' => const ColoredBox(color: Color(0xFF000000 | _tan)),
  'split' => const Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(child: ColoredBox(color: Color(0xFF000000 | _tan))),
      Expanded(child: ColoredBox(color: Color(0xFF000000 | _blue))),
    ],
  ),
  'black' => const ColoredBox(color: Color(0xFF000000)),
  _ => null,
};

/// [image] laid out as the first preview's texture is, pixel for pixel over the stage's background.
Widget _imageBox(ui.Image image, _Stage stage) => Builder(
  builder: (context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final pixels = stage.previews.first.controller.handle.pixelSize.value;
    return RepaintBoundary(
      key: _previewBoundary,
      child: SizedBox(
        width: pixels.width / ratio,
        height: pixels.height / ratio,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ?_behindWidget(stage.behind),
            Center(
              child: RawImage(
                image: image,
                width: image.width / ratio,
                height: image.height / ratio,
                filterQuality: FilterQuality.none,
              ),
            ),
          ],
        ),
      ),
    );
  },
);

Widget _laidOut(_Stage stage) {
  if (stage.previews.isEmpty) {
    return const SizedBox.expand();
  }
  Widget box(_Held held, {Key? key}) => RepaintBoundary(
    key: key,
    child: PreviewBox(
      handle: held.controller.handle,
      behind: _behindWidget(stage.behind),
    ),
  );
  final first = ValueListenableBuilder<ui.Image?>(
    valueListenable: _image,
    builder: (context, image, _) => image == null
        ? box(stage.previews.first, key: _previewBoundary)
        : _imageBox(image, stage),
  );
  final laidOut = switch (stage.layout) {
    'overlay' => Stack(
      children: [
        first,
        const Positioned(
          left: 24,
          top: 120,
          child: ColoredBox(
            color: Color(0xAAFFFFFF),
            child: SizedBox(width: 160, height: 60),
          ),
        ),
      ],
    ),
    'clip' => ClipRRect(borderRadius: BorderRadius.circular(48), child: first),
    'opacity' => Opacity(opacity: 0.5, child: first),
    'transform' => Transform.rotate(angle: 0.15, child: first),
    'list' => SizedBox(
      width: 400,
      height: 800,
      child: ListView(
        controller: ScrollController(initialScrollOffset: 90),
        children: [
          const SizedBox(
            height: 160,
            child: ColoredBox(color: Color(0xFF557755)),
          ),
          first,
          const SizedBox(
            height: 400,
            child: ColoredBox(color: Color(0xFF775555)),
          ),
        ],
      ),
    ),
    _ => first,
  };
  // From the screen's top left corner, pixel for pixel, however large the texture is.
  return OverflowBox(
    alignment: Alignment.topLeft,
    minWidth: 0,
    minHeight: 0,
    maxWidth: double.infinity,
    maxHeight: double.infinity,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        laidOut,
        for (final held in stage.previews.skip(1)) box(held),
        // A widget rebuilt for every report: what an app that shows the time drawn does with one.
        ValueListenableBuilder<PreviewShown?>(
          valueListenable: stage.previews.first.controller.handle.shown,
          builder: (context, shown, _) => Text(
            'shown ${shown?.seconds.toStringAsFixed(3)}',
            style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 14),
          ),
        ),
      ],
    ),
  );
}
