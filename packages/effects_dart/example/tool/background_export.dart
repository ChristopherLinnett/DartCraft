// An export that outlives the app's foreground, proved on an Android device. From the example's
// folder:
//
//   dart run tool/run_background_export.dart -d <device> [finish] [cancel] [closed] [restart] [killed]
//
// The app starts an export under the example's own foreground service (`BackgroundExport`) and
// says when it is under way, and the driver sends the app to the background. `finish`: the export
// runs to its end while the app is away, and the app says so only if it was in the background when
// the export ended. `cancel`: the driver taps Cancel in the notification, and the export ends
// cancelled and leaves none of its files. `closed`: the app's activity goes away, and its Flutter
// engine with it, and the export ends cancelled with the engine that ran it. `restart`: the driver
// restarts the Dart code, which leaves the export running with nobody to report it. However the
// export or its Dart ended, the driver reads that the service and the lock have, while the app
// still runs. `killed` is two runs: the first ends its own process while the export has written
// part of its files, as the system does a process that low memory takes, and the second starts the
// engine again and finds the engine's journal has removed them. Nothing the library does is asked
// to compensate for any of it.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/background_export.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../integration_test/support.dart' show foldersIn, framesOf;
import 'background_export_lines.dart';

/// Which run of the proof this is.
const String flavor = String.fromEnvironment(
  flavorDefine,
  defaultValue: finishFlavor,
);

/// The seconds of the exported composition: `finish` outlasts the driver's way to the background and
/// ends within minutes even on a busy machine, and the others outlast whatever the driver does to them.
int get exportSeconds => flavor == finishFlavor ? 40 : 600;

/// How many layers of the exported composition carry a full-frame blur, which makes a frame cost
/// enough that the export outlasts the driver even on an idle machine.
const int blurredLayers = 4;

/// How long the proof waits for the export to be under way or to end.
const Duration exportPatience = Duration(minutes: 30);

/// Prints one line of the proof, with the time: a device's log can arrive long after it was said.
void say(String line) =>
    print('$line @${DateTime.now().toIso8601String().substring(11, 23)}');

/// The app's files folder, where the container is: a new install of the same app leaves it, and
/// empties the code cache, where Dart's folder for temporary files is.
late String filesFolder;

/// The folder of the export's files: a fixed path, so the run that follows a killed one finds it.
Directory outputFolder() => Directory('$filesFolder/$outputPath');

/// The container the engine runs in, which holds the folder of the export's files.
String containerPath() => outputFolder().parent.path;

/// What the killed run leaves for the one that recovers: the files its export had written.
File markerFile() => File('${containerPath()}/written.json');

/// The names of the files of the output folder that start with the export's base name.
List<String> writtenFiles() => <String>[
  for (final FileSystemEntity entity in outputFolder().listSync())
    if (entity is File && entity.uri.pathSegments.last.startsWith(outputBase))
      entity.uri.pathSegments.last,
]..sort();

/// Where the app is, as Flutter last told it.
class _Foreground with WidgetsBindingObserver {
  AppLifecycleState? state = WidgetsBinding.instance.lifecycleState;
  final Completer<void> _left = Completer<void>();

  /// Whether the app was in the background at the last time it was told. An app that another window
  /// covers, as the question for a permission does, is not away: it is only inactive.
  bool get away =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused;

  /// Completes when the app first goes to the background.
  Future<void> get left => _left.future;

  @override
  void didChangeAppLifecycleState(AppLifecycleState next) {
    state = next;
    if (away && !_left.isCompleted) {
      _left.complete();
    }
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  try {
    filesFolder = (await exportServiceChannel.invokeMethod<String>(
      'filesDirectory',
    ))!;
    final List<EffectsDocument> found = await EffectsDocument.running();
    if (found.isNotEmpty) {
      await afterTheRestart(found.single);
    } else if (flavor == recoverFlavor) {
      await recover();
    } else {
      await start();
    }
  } on Object catch (failure, trace) {
    say(
      '$proofFailed ${'$failure'.replaceAll('\n', ' ')} $trace'.replaceAll(
        '\n',
        ' ',
      ),
    );
  }
}

/// Starts the export under the service and waits until it has written frames, which is what the
/// driver sends the app to the background on.
Future<void> start() async {
  final Directory container = Directory(containerPath());
  if (container.existsSync()) {
    container.deleteSync(recursive: true);
  }
  outputFolder().createSync(recursive: true);
  final EffectsDocument document = await EffectsDocument.start(
    folders: foldersIn(container.path),
  );
  final _Foreground foreground = _Foreground();
  WidgetsBinding.instance.addObserver(foreground);
  final ItemReference comp = ItemReference.id(
    ((await document.engine.comp.new_(
              name: 'Export',
              width: 1920,
              height: 1080,
              frameRate: 30,
              duration: exportSeconds,
            ))!
            as Map<String, Object?>)['comp']!
        as int,
  );
  await document.engine.layer.newSolid(
    name: 'Fill',
    color: const RgbColor(0.2, 0.4, 0.6),
  );
  for (int layer = 2; layer <= blurredLayers; layer++) {
    await document.engine.layer.newSolid(
      name: 'Fill $layer',
      color: RgbColor(0.1 * layer, 0.4, 0.6),
    );
  }
  for (int layer = 1; layer <= blurredLayers; layer++) {
    await document.engine.effect.apply(
      effect: const ItemReference.name('Gaussian Blur'),
      layers: ItemReference.index(layer),
    );
  }
  if (flavor == finishFlavor) {
    await Future.wait(<Future<void>>[
      exportServiceChannel.invokeMethod<void>('start'),
      exportServiceChannel.invokeMethod<void>('finish'),
    ]);
    say(endedEarly);
    await Future<void>.delayed(beforeExport);
  }
  final BackgroundExport export = await BackgroundExport.start(() async {
    if (flavor == finishFlavor) {
      say(serviceUp);
      await Future<void>.delayed(beforeExport);
    }
    return document.engine.export(
      comp: comp,
      output: '${outputFolder().path}/$outputBase.png',
      format: RenderQueueAddFormat.png,
    );
  });
  // An export that ends with no frame written closes its reports, and how it ended is weighed below.
  await export.job.progress
      .firstWhere(
        (Progress report) => report.done > 0 && report.total > 0,
        orElse: () => const Progress(done: 0, total: 0),
      )
      .timeout(exportPatience);
  say('$underWay ${export.job.id} frames ${framesOf(exportSeconds)}');
  if (flavor == closedFlavor || flavor == killFlavor) {
    await foreground.left;
    await Future<void>.delayed(beforeGoing);
    // Nothing of this Dart runs on after either: the rest is the driver's to read.
    await (flavor == closedFlavor ? SystemNavigator.pop() : killWhileWriting());
    return;
  }
  Object? failure;
  try {
    await export.result.timeout(exportPatience);
  } on CraftException catch (refusal) {
    failure = refusal;
  }
  final bool away = foreground.away;
  final List<String> files = writtenFiles();
  WidgetsBinding.instance.removeObserver(foreground);
  final bool held = flavor == finishFlavor
      ? failure == null && away && files.length == framesOf(exportSeconds)
      : failure is CancelledException && files.isEmpty;
  say(
    '$proofWord RESULT ${failure ?? 'finished'}, app away at its end: $away, '
    'files left: ${files.length}',
  );
  say(held ? proofHeld(flavor) : '$proofFailed $flavor did not hold');
  await document.dispose();
}

/// Says that the Dart before this one left [document]'s engine and its export running.
Future<void> afterTheRestart(EffectsDocument document) async {
  final List<ExportState> exports =
      document.jobs.value?.exports ?? const <ExportState>[];
  say(
    exports.any((ExportState export) => export.isRunning)
        ? restarted
        : '$proofFailed the engine found holds no running export: $exports',
  );
}

/// Ends this process with the export written in part, and leaves the names of the files for the
/// run that recovers.
Future<void> killWhileWriting() async {
  final List<String> written = writtenFiles();
  markerFile().writeAsStringSync(
    jsonEncode(<String, Object?>{'written': written}),
  );
  say('$ending with ${written.length} files written');
  // What low memory does to a process: nothing of the app runs after it, no engine shut down
  // among it.
  await exportServiceChannel.invokeMethod<void>('endProcess');
}

/// Starts the engine again in the container the killed run left, and holds that the engine's own
/// journal removed every file the killed export had written.
Future<void> recover() async {
  final Map<String, Object?> marker =
      jsonDecode(markerFile().readAsStringSync()) as Map<String, Object?>;
  final List<String> written = <String>[
    for (final Object? name in marker['written']! as List<Object?>) '$name',
  ];
  // The kill left them: nothing of this app removed them, and the engine has not started yet. The
  // export wrote on after the marker was made, so the files on disk are at least the marker's.
  final List<String> leftByTheKill = writtenFiles();
  final EffectsDocument document = await EffectsDocument.start(
    folders: foldersIn(containerPath()),
  );
  final Recovery report = await document.engine.recovery();
  final List<String> left = writtenFiles();
  final List<String> unnamed = <String>[
    for (final String name in leftByTheKill)
      if (!report.removed.any((String path) => path.endsWith('/$name'))) name,
  ];
  final bool held =
      written.isNotEmpty &&
      written.every(leftByTheKill.contains) &&
      unnamed.isEmpty &&
      left.isEmpty;
  say(
    '$proofWord RECOVERED the killed export had written ${written.length} files when it said so, '
    '${leftByTheKill.length} were on disk when the engine started, the engine '
    'removed ${report.removed.length}, not reported: ${unnamed.length}, left: ${left.length}',
  );
  say(held ? proofHeld(flavor) : '$proofFailed $flavor did not hold');
  await document.dispose();
}
