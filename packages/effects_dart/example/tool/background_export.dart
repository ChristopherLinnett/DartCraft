// An export that outlives the app's foreground, proved on an Android device and on an iOS simulator.
// From the example's folder:
//
//   dart run tool/run_background_export.dart -d <device> [finish] [cancel] [closed] [restart] [killed]
//   dart run tool/run_background_export_ios.dart -d <simulator> [finish] [killed]
//
// The app starts an export under the example's own foreground service, or asks iOS for its task
// (`BackgroundExport`), and says when it is under way, and the driver sends the app to the background. `finish`: the export
// runs to its end while the app is away, and the app says so only if it was in the background when
// the export ended. `cancel`: the driver taps Cancel in the notification, and the export ends as
// it was answered — cancelled where the call read the ask, or done where the ask missed the end —
// and its output holds none of its files, or the whole finished set. `closed`: the app's activity
// goes away, and its Flutter engine with it, and the export ends with the engine that ran it, as
// it was answered, and its output holds the same contract. `restart`: the driver
// restarts the Dart code, which leaves the export running with nobody to report it. However the
// export or its Dart ended, the driver reads that the service and the lock have, while the app
// still runs. `killed` is two runs: the first ends its own process while the export has rendered
// part of its files, as the system does a process that low memory takes, and the second starts the
// engine again, finds the engine's journal has removed the folder they were rendered in, and taps
// the offer to export again that is then on its screen (`InterruptedExportOffer`). Nothing the
// library does is asked to compensate for any of it.
//
// On an iPhone the system gives the task that no simulator gives, and no program drives it: the app is
// built for release with `--dart-define=background_export_flavor=<flavor>`, installed, started and
// covered by another app by hand. `finish` with `background_export_seconds` of a minute or so runs on in
// the background for minutes, far past the engine's own seconds, and says for how long the app had been
// away as it ended. `taken-back` tells the system nothing of the export's progress, so the system takes
// its task back within a minute, and the export has to end cancelled, with none of its files left. The
// engine's own seconds end an export no task holds in the same way, so the run holds only where the task's
// expiry asked for the cancel.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/export/background_export.dart';
import 'package:effects_dart_example/editor/export/export_offer.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart'
    show LiveWidgetController, find, FinderBase;
import 'package:material_ui/material_ui.dart';

import '../integration_test/support.dart'
    show
        exportFolderStart,
        filesStarting,
        foldersIn,
        framesOf,
        makeSolidComposition,
        namesIn,
        renderingIn;

import 'background_export_lines.dart';

/// Which run of the proof this is.
const String flavor = String.fromEnvironment(
  flavorDefine,
  defaultValue: finishFlavor,
);

/// The seconds of the exported composition: `finish` outlasts the driver's way to the background and
/// ends within minutes even on a busy machine, and the others outlast whatever the driver does to them.
/// A run that is given [secondsDefine] exports that many instead, as an iOS simulator needs: it gives no
/// continued processing task, so what outlives the app's foreground there is the engine's own grace.
int get exportSeconds =>
    const int.fromEnvironment(secondsDefine, defaultValue: 0) > 0
    ? const int.fromEnvironment(secondsDefine)
    : flavor == finishFlavor
    ? 40
    : 600;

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

/// What the killed run leaves for the one that recovers: the frames its export had rendered.
File markerFile() => File('${containerPath()}/rendered.json');

/// The frames the export has rendered and not yet moved to its output, by name.
List<String> renderedFrames() => <String>[
  for (final String name in renderingIn(outputFolder()))
    if (name.startsWith(outputBase)) name,
];

/// Where the app is, as Flutter last told it.
class _Foreground with WidgetsBindingObserver {
  AppLifecycleState? state = WidgetsBinding.instance.lifecycleState;
  final Completer<void> _left = Completer<void>();
  final Stopwatch _gone = Stopwatch();

  /// For how long the app has been in the background, since it last went there.
  Duration get awayFor => _gone.elapsed;

  /// Whether the app was in the background at the last time it was told. An app that another window
  /// covers, as the question for a permission does, is not away: it is only inactive.
  bool get away =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused;

  /// Completes when the app first goes to the background.
  Future<void> get left => _left.future;

  @override
  void didChangeAppLifecycleState(AppLifecycleState next) {
    state = next;
    if (!away) {
      _gone
        ..stop()
        ..reset();
      return;
    }
    _gone.start();
    if (!_left.isCompleted) {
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

/// Starts the export under the service and waits until it has rendered frames, which is what the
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
  final ItemReference comp = ItemReference.number(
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
      layers: ItemReference.place(layer),
    );
  }
  if (flavor == finishFlavor) {
    // A start and its end name the same export, as any pair does: the end raced against its own
    // start, which is what this flavor asks about, and no later export takes it for its own.
    await Future.wait(<Future<void>>[
      exportServiceChannel.invokeMethod<void>('start', <String, int>{
        'token': 1,
      }),
      exportServiceChannel.invokeMethod<void>('finish', <String, int>{
        'token': 1,
      }),
    ]);
    say(endedEarly);
    await Future<void>.delayed(beforeExport);
  }
  final Completer<EngineJob> begun = Completer<EngineJob>();
  _Unreported? unreported;
  final BackgroundExport export = await BackgroundExport.start((
    bool systemHeld,
  ) async {
    if (flavor == finishFlavor) {
      say(serviceUp);
      await Future<void>.delayed(beforeExport);
    }
    final EngineJob job = await document.engine.export(
      comp: comp,
      output: '${outputFolder().path}/$outputBase.png',
      format: RenderQueueAddFormat.png,
      systemHeld: systemHeld,
    );
    begun.complete(job);
    return flavor == takenBackFlavor ? unreported = _Unreported(job) : job;
  });
  final EngineJob job = await begun.future;
  // An export that ends with no frame rendered closes its reports, and how it ended is weighed below.
  // The first report that counts a frame rendered is what this waits for: it says the render had
  // begun, and nothing of where the end asked below — by the driver, or by this Dart — lands
  // against the export's own answer. A composition of [exportSeconds] blurred seconds outlasts
  // whatever the driver does between this line and the end it asks, and the proof below weighs
  // either ending the same way the contract gives it.
  await job.progress
      .firstWhere(
        (Progress report) => report.done > 0,
        orElse: () => const Progress(done: 0, total: 0),
      )
      .timeout(exportPatience);
  say(
    '$underWay ${job.id} frames ${framesOf(exportSeconds)} '
    '$systemTask${export.noSystemTask ?? systemTaskHeld}',
  );
  if (flavor == closedFlavor || flavor == killFlavor) {
    await foreground.left;
    await Future<void>.delayed(beforeGoing);
    // Nothing of this Dart runs on after either: the rest is the driver's to read.
    await (flavor == closedFlavor
        ? SystemNavigator.pop()
        : killWhileRendering());
    return;
  }
  Object? failure;
  try {
    await export.result.timeout(exportPatience);
  } on CraftException catch (refusal) {
    failure = refusal;
  }
  final bool away = foreground.away;
  final int awaySeconds = foreground.awayFor.inSeconds;
  final List<String> files = namesIn(outputFolder());
  WidgetsBinding.instance.removeObserver(foreground);
  // The output's folder holds the whole sequence of an export that finished and nothing of one that
  // was cancelled, the folder it rendered in neither, whichever ending the ask met: the docs of
  // EffectsEngine.export tell it once.
  final bool finished = failure == null;
  final bool whole =
      files.length == framesOf(exportSeconds) &&
      files.every((String name) => name.startsWith(outputBase));
  final bool cancelled = failure is CancelledException && files.isEmpty;
  final bool held = flavor == finishFlavor
      ? finished && away && whole
      : flavor == takenBackFlavor
      ? cancelled && away && (unreported?.takenBack ?? false)
      : (finished && whole) || cancelled;
  say(
    '$proofWord RESULT ${failure ?? 'finished'}, app away at its end: $away, for $awaySeconds s, '
    'files left: ${files.length}',
  );
  say(held ? proofHeld(flavor) : '$proofFailed $flavor did not hold');
  await document.dispose();
}

/// [_job] as it is, but for its progress, which it never tells: the export of an app that lets its system's task stand
/// still.
final class _Unreported implements EngineJob {
  _Unreported(this._job);

  final EngineJob _job;

  /// Whether the native side has asked for the export's cancel, which on an iPhone it does for one thing alone: the
  /// expiry of the task the system gave.
  bool takenBack = false;

  @override
  int get id => _job.id;

  @override
  String get method => _job.method;

  @override
  Stream<Progress> get progress => const Stream<Progress>.empty();

  @override
  Future<Object?> get result => _job.result;

  @override
  Future<void> cancel() {
    takenBack = true;
    return _job.cancel();
  }

  @override
  Future<void> systemHeld() => _job.systemHeld();

  @override
  Future<void> systemHeldNoLonger() {
    say(
      '$proofWord TAKEN-BACK the export was cancelled, and is told that the hold is gone',
    );
    return _job.systemHeldNoLonger();
  }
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

/// Ends this process with the export rendered in part, and leaves the names of the frames for the
/// run that recovers.
Future<void> killWhileRendering() async {
  final List<String> rendered = renderedFrames();
  markerFile().writeAsStringSync(
    jsonEncode(<String, Object?>{'rendered': rendered}),
  );
  say('$ending with ${rendered.length} frames rendered');
  // What low memory does to a process: nothing of the app runs after it, no engine shut down
  // among it.
  await exportServiceChannel.invokeMethod<void>('endProcess');
}

/// Starts the engine again in the container the killed run left, and holds that the kill left no
/// frame at the output, and that the engine's own journal removed the folder the killed export
/// rendered in, with every frame in it, and named it.
Future<void> recover() async {
  final Map<String, Object?> marker =
      jsonDecode(markerFile().readAsStringSync()) as Map<String, Object?>;
  final List<String> rendered = <String>[
    for (final Object? name in marker['rendered']! as List<Object?>) '$name',
  ];
  // The kill left them: nothing of this app removed them, and the engine has not started yet. The
  // export rendered on after the marker was made, so the frames on disk are at least the marker's.
  final List<String> framesLeft = renderedFrames();
  final List<String> leftByTheKill = namesIn(outputFolder());
  final EffectsDocument document = await EffectsDocument.start(
    folders: foldersIn(containerPath()),
  );
  final Recovery report = await document.engine.recovery();
  final List<String> left = namesIn(outputFolder());
  final List<String> unnamed = <String>[
    for (final String name in leftByTheKill)
      if (!report.removed.any((String path) => path.endsWith('/$name'))) name,
  ];
  final bool removedAll =
      rendered.isNotEmpty &&
      rendered.every(framesLeft.contains) &&
      leftByTheKill.length == 1 &&
      leftByTheKill.single.startsWith(exportFolderStart) &&
      unnamed.isEmpty &&
      left.isEmpty;
  final bool offeredAgain = await offerAndExportAgain(document, report);
  final bool held = removedAll && offeredAgain;
  say(
    '$proofWord RECOVERED the killed export had rendered ${rendered.length} frames when it said so, '
    '${framesLeft.length} were on disk when the engine started, in $leftByTheKill, the engine '
    'removed ${report.removed.length}, not reported: ${unnamed.length}, left: ${left.length}',
  );
  say(held ? proofHeld(flavor) : '$proofFailed $flavor did not hold');
  await document.dispose();
}

/// Shows the offer to export again that [report] makes, as the app shows it, and taps it as a person does, twice:
/// first with no composition to export, which the offer says and stays, then with one, whose export runs under the
/// service again and writes every frame. Answers whether all of that held, and the offer went with it.
Future<bool> offerAndExportAgain(
  EffectsDocument document,
  Recovery report,
) async {
  int asked = 0;
  bool whole = false;
  Future<void> again() async {
    asked++;
    if (asked > 1) {
      whole = await exportAgain(
        document,
        await makeSolidComposition(document.engine, againSeconds),
      );
    } else {
      // The process that made the composition is gone, and with it the composition.
      await exportAgain(document, const ItemReference.name('Export'));
    }
  }

  runApp(
    MaterialApp(
      home: Scaffold(
        body: InterruptedExportOffer(recovery: report, onExportAgain: again),
      ),
    ),
  );
  final LiveWidgetController screen = LiveWidgetController(
    WidgetsBinding.instance,
  );
  final FinderBase<Element> button = find.text('Export again').hitTestable();
  final bool shown = await comesTrue(() => button.evaluate().isNotEmpty);
  say(
    '$offered ${report.removed.length} paths removed, the offer is on the screen: $shown',
  );
  if (!shown) {
    return false;
  }
  await screen.tap(button);
  final bool refused = await comesTrue(
    () => find
        .textContaining('The export could not be started again')
        .hitTestable()
        .evaluate()
        .isNotEmpty,
  );
  await screen.tap(button);
  final bool gone = await comesTrue(() => button.evaluate().isEmpty);
  say(
    '$proofWord OFFER with the composition gone it stays and says so: $refused, '
    'taken up it goes: $gone',
  );
  return refused && gone && whole && asked == 2;
}

/// How long the proof waits for the offer to be on the screen, to say what it was refused, and to go.
const Duration offerPatience = Duration(minutes: 2);

/// Whether [holds] comes to answer `true` while the app goes on drawing, within [offerPatience].
Future<bool> comesTrue(bool Function() holds) async {
  final Stopwatch waited = Stopwatch()..start();
  while (!holds()) {
    if (waited.elapsed > offerPatience) {
      return false;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  return true;
}

/// The seconds of the export the offer leads to.
const int againSeconds = 2;

/// Exports [comp] under the service once more, and answers whether every frame was written.
Future<bool> exportAgain(EffectsDocument document, ItemReference comp) async {
  final BackgroundExport export = await BackgroundExport.start(
    (bool systemHeld) => document.engine.export(
      comp: comp,
      output: '${outputFolder().path}/$againBase.png',
      format: RenderQueueAddFormat.png,
      systemHeld: systemHeld,
    ),
  );
  await export.result;
  final int frames = filesStarting(outputFolder(), againBase).length;
  say('$proofWord EXPORTED-AGAIN $frames of ${framesOf(againSeconds)} frames');
  return frames == framesOf(againSeconds);
}
