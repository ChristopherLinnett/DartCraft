// A hot restart for real, which no test can make. From the example's folder:
//
//   dart run tool/run_hot_restart.dart -d <device> [succeed] [cancel] [ended]
//
// The first Dart starts a document, makes the recorded scene and a composition slow enough to
// outlive the restart, starts its export, and asks for the restart. The Dart that restarted calls
// `EffectsDocument.running()`, and must be shown the export running at once, while the engine,
// which answers nothing else as it renders, has answered no round. Then either the export runs on
// to its end with a second one queued behind it, and every slice equals the engine's own answer,
// its history step among them (`succeed`), or the document is disposed of under it, whose
// result is then told as it was answered — cancelled where the engine read the end of a
// running call, or the answer the export had already given — and its output holds none or
// the finished frames (`cancel`), or the restart is asked while the export still has
// its last seconds to render, so that it ends while no Dart exists and the one that restarted
// hears its end from the result the engine kept (`ended`). Nothing here asks which platform it
// runs on.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/engine_platforms.dart' show effectsNoun;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/every_slice.dart' show Slices, agreeing;
import '../integration_test/state_engine_test.dart' show Scene, makeScene;
import '../integration_test/state_jobs_test.dart' show WatchedExport;
import '../integration_test/support.dart'
    show
        endsDone,
        expectEndedExport,
        filesStarting,
        foldersIn,
        framesOf,
        makeSolidComposition,
        renderingIn;
import 'hot_restart_lines.dart';

/// Which proof this run makes.
const String flavor = String.fromEnvironment(
  flavorDefine,
  defaultValue: succeedFlavor,
);

/// How long the proof waits for the export, on a machine whose load swings its speed a hundredfold.
const Duration exportPatience = Duration(minutes: 30);

/// The seconds of the composition that is exported. With [blurredLayers] full-frame blurs, a frame
/// costs enough that the export outlasts the restart even on an idle machine, where a bare
/// composition renders thousands of frames a second.
const int exportSeconds = 200;

/// How many layers of the exported composition carry a full-frame blur.
const int blurredLayers = 4;

/// The seconds of the `ended` flavor's composition: small enough that its end lands within
/// seconds of the last report this Dart reads, which is the seconds a restart takes.
const int endedSeconds = 60;

/// The remaining rendering, as the engine itself reports it, that the restart of the `ended`
/// flavor is asked inside: the first report of no more than this many left asks, so the engine's
/// own end falls inside the seconds the restart takes — no Dart is there to hear it, which is
/// what the TIMING line of the Dart that restarts then weighs. Reports come about every half
/// second and the engine's estimate drifts under the tail's slowing, so the ask is late-biased:
/// a report that already sees less than a blink left asks too, and the timing says what fell.
const Duration gapHigh = Duration(milliseconds: 400);

/// The label of the undo step an export makes.
const String exportStep = 'Add to Render Queue';

/// What the export's files are called: each flavor's apart, so a count weighs only its own.
const String outputBase = flavor == cancelFlavor
    ? 'stopped'
    : flavor == endedFlavor
    ? 'quick'
    : 'shot';

/// What the files of the export queued behind the first are called.
const String queuedBase = 'queued';

/// Prints one line of the proof, with the time: a device's log can arrive long after it was said.
void say(String line) => print(
  '$proofWord $line @${DateTime.now().toIso8601String().substring(11, 23)}',
);

/// The container the engine runs in: a fixed path, so the Dart that restarted finds it.
String containerPath() =>
    '${Directory.systemTemp.path}/hot_restart-$flavor/container';

/// What the first Dart leaves for the one that restarts.
File markerFile() => File('${containerPath()}/first.json');

Directory outputFolder() => Directory('${containerPath()}/out');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  test('a document over an engine that outlived a hot restart', () async {
    try {
      final List<EffectsDocument> found = await EffectsDocument.running();
      if (found.isEmpty) {
        await beforeTheRestart();
      } else {
        await afterTheRestart(found.single);
      }
    } on Object catch (failure) {
      print('$proofFailed ${'$failure'.replaceAll('\n', ' ')}');
      rethrow;
    }
  }, timeout: Timeout.none);
}

/// Starts the document and its export, asks for the restart, and waits for it.
Future<void> beforeTheRestart() async {
  final Directory container = Directory(containerPath());
  if (container.existsSync()) {
    container.deleteSync(recursive: true);
  }
  outputFolder().createSync(recursive: true);
  final EffectsDocument document = await EffectsDocument.start(
    folders: foldersIn(container.path),
  );
  expect(
    (await EffectsDocument.running()).single,
    same(document),
    reason: 'running answers the document start made',
  );
  await makeScene(document.engine);
  final CraftEngine core = (await CraftEngine.running(noun: effectsNoun))
      .single;
  final Scene scene = await Scene.read(core);
  final ItemReference exported = flavor == endedFlavor
      // The `ended` flavor's export must end within seconds of its last report: small and short,
      // and how long it renders is the rate the reports measure, not a guess at the device.
      ? await makeSolidComposition(document.engine, endedSeconds)
      : await makeSolidComposition(
          document.engine,
          exportSeconds,
          width: 1920,
          height: 1080,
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
  // The scene's composition is the active one again, as it is at every checkpoint of
  // `state_engine_test.dart`, so the slices compared after the restart are of the same scene.
  await document.engine.comp.open(comp: ItemReference.number(scene.alpha));
  await document.refresh();
  // The engine's history is capped, so the export's step is told by its label and not by a count.
  expect(<String>[
    for (final HistoryStep step in document.history.value!.steps) step.label,
  ], isNot(contains(exportStep)));
  final EngineJob export = await document.engine.export(
    comp: exported,
    output: '${outputFolder().path}/$outputBase.png',
    format: RenderQueueAddFormat.png,
  );
  final Progress under = flavor == endedFlavor
      ? await lastSecondsOf(export)
      : await firstReport(export);
  // The engine renders one export at a time and, of two started together, takes either first
  // (`EffectsEngine.export`'s doc), so this one starts only now the first has reported its
  // first progress: it then waits behind the first across the restart, with nothing to report,
  // and both are found running because the first is the long one that has begun.
  final EngineJob? queued = flavor == succeedFlavor
      ? await document.engine.export(
          comp: ItemReference.number(scene.beta),
          output: '${outputFolder().path}/$queuedBase.png',
          format: RenderQueueAddFormat.png,
        )
      : null;
  final int askedAt = DateTime.now().millisecondsSinceEpoch;
  markerFile().writeAsStringSync(
    jsonEncode(<String, Object?>{
      'job': export.id,
      'queued': queued?.id,
      'alpha': scene.alpha,
      'beta': scene.beta,
      'front': scene.front,
      'betaFill': scene.betaFill,
      'seconds': flavor == endedFlavor ? endedSeconds : exportSeconds,
      // The first Dart's clock, and where it expects its export to end on that same wall: the
      // Dart that restarts weighs its own arrival against them.
      'asked': askedAt,
      'estEnd': estEnd,
    }),
  );
  say(
    'STARTED $flavor engine ${core.handle} job ${export.id} at $under'
    '${estEnd == null ? '' : ', expecting its end about $estEnd'}',
  );
  print(restartNow);
  await Completer<void>().future;
}

/// The estimate of when [export] ends, from the report the `ended` flavor asked its restart on.
int? estEnd;

/// The flavor's own failure for a first export whose first progress never arrives, written once
/// for every wait for that report: without it a stream that closes before a report counted
/// answers with Dart's bare `No element`, and one that stays quiet past the patience with a
/// nameless timeout. Named, the flavor fails by these words, ahead of any limit the driver puts
/// on the whole flavor.
TimeoutException neverReportedFirstProgress() => TimeoutException(
  'the first export never reported its first progress',
  exportPatience,
);

/// The first progress report of [export] that counts its work, with the patience every export
/// of this proof is given: a stream that closes before a report counted, and one that stays
/// quiet past the patience, both end the flavor by [neverReportedFirstProgress].
Future<Progress> firstReport(EngineJob export) async {
  try {
    return await export.progress
        .firstWhere(
          (Progress report) => report.total > 0,
          orElse: () => throw neverReportedFirstProgress(),
        )
        .timeout(exportPatience);
  } on TimeoutException {
    throw neverReportedFirstProgress();
  }
}

/// The progress report of [export] whose own secondsLeft answer says the engine will end it
/// within [gapHigh] — the seconds a restart takes. The restart asked there ends the export in
/// the seconds no Dart exists, and [estEnd] carries the moment the engine predicted, on this
/// wall clock, for the timing lines of the Dart that restarts. A report that already sees every
/// frame done asks at once, its end unheard still. Where no report answers with a secondsLeft in
/// time, the last one answers and the timing lines say the end is unestimated; where the stream
/// answers no report at all, the flavor ends by [neverReportedFirstProgress].
Future<Progress> lastSecondsOf(EngineJob export) async {
  final Completer<Progress> near = Completer<Progress>();
  Progress? last;
  late final StreamSubscription<Progress> reports;
  reports = export.progress.listen(
    (Progress report) {
      last = report;
      if (near.isCompleted) {
        return;
      }
      final int now = DateTime.now().millisecondsSinceEpoch;
      final double? left = report.secondsLeft;
      if (left != null && left > 0 && left * 1000 <= gapHigh.inMilliseconds) {
        estEnd = now + (left * 1000).round();
        reports.cancel();
        near.complete(report);
      } else if (report.total > 0 && report.done == report.total) {
        estEnd = now;
        reports.cancel();
        near.complete(report);
      }
    },
    onDone: () {
      final Progress? seen = last;
      if (near.isCompleted) {
        return;
      }
      if (seen != null) {
        near.complete(seen);
      } else {
        near.completeError(neverReportedFirstProgress());
      }
    },
  );
  return near.future.timeout(
    exportPatience,
    onTimeout: () => throw neverReportedFirstProgress(),
  );
}

/// Takes up [document], found over the engine that outlived the Dart before this one.
Future<void> afterTheRestart(EffectsDocument document) async {
  final int foundAt = DateTime.now().millisecondsSinceEpoch;
  final Map<String, Object?> marker =
      jsonDecode(markerFile().readAsStringSync()) as Map<String, Object?>;
  final int job = marker['job']! as int;
  final int? queued = marker['queued'] as int?;
  expect(
    document.jobs.value,
    isNotNull,
    reason: 'an export the engine is rendering shows as soon as it is found',
  );
  final List<ExportState> exports = document.jobs.value!.exports;
  expect(exports.map((ExportState export) => export.id), <int>[
    job,
    ?queued,
  ], reason: 'the exports the Dart before this one started, in their order');
  if (flavor == endedFlavor) {
    // The export may have ended unheard while no Dart existed already: what phase it shows at
    // discovery this flavor weighs, on its own timing lines, and never assumes.
    say('AT-DISCOVERY ${exports.single.phase.name}');
  } else {
    expect(exports.every((ExportState export) => export.isRunning), isTrue);
  }
  if (queued != null) {
    expect(exports.last.progress, isNull, reason: 'it waits behind the first');
  }
  expect(
    document.history.value,
    isNull,
    reason: 'the engine answers no round while it renders',
  );
  say('SHOWN running ${exports.length} found, before any round was answered');
  final WatchedExport watched = WatchedExport(document.jobs, id: job);
  final WatchedExport? behind = queued == null
      ? null
      : WatchedExport(document.jobs, id: queued);
  final Slices slices = Slices(
    document,
    Scene(
      alpha: marker['alpha']! as int,
      beta: marker['beta']! as int,
      front: marker['front']! as int,
      betaFill: marker['betaFill']! as int,
    ).held,
  );
  final ExportState moving = await watched.until(
    (ExportState state) =>
        !state.isRunning ||
        (state.progress != null && state.progress!.done > 0),
    within: exportPatience,
  );
  if (flavor != endedFlavor) {
    expect(moving.isRunning, isTrue, reason: 'the export outlived the restart');
  }
  say('PROGRESS ${moving.progress} running ${moving.isRunning}');
  final CraftEngine core = (await CraftEngine.running(noun: effectsNoun))
      .single;
  if (flavor == cancelFlavor) {
    await disposedUnderTheExport(document, core, watched);
  } else if (flavor == endedFlavor) {
    await endedDuringTheRestart(document, watched, marker, foundAt);
  } else {
    await runsToItsEnd(document, core, watched, behind!, slices);
  }
  Directory(containerPath()).deleteSync(recursive: true);
  print(proofHeld(flavor));
}

/// The export ended during the restart, where no Dart existed to hear it: the document found over
/// the engine is told its end by the result the engine kept unheard, and the step the export made
/// stands in the history once the engine answers a round again. Where the end fell — before this
/// Dart arrived or after — is weighed on the one wall clock and said, never assumed.
Future<void> endedDuringTheRestart(
  EffectsDocument document,
  WatchedExport watched,
  Map<String, Object?> marker,
  int foundAt,
) async {
  final ExportState ended = await watched.until(
    (ExportState state) => !state.isRunning,
    within: exportPatience,
  );
  expect(ended.phase, ExportPhase.succeeded);
  final int heardAt = DateTime.now().millisecondsSinceEpoch;
  final Object? est = marker['estEnd'];
  say(
    'TIMING end heard ${heardAt - foundAt} ms after this Dart arrived; '
    '${est is int ? 'the engine had expected it about ${(est - foundAt).abs()} ms '
              '${est <= foundAt ? 'before' : 'after'} that arrival' : 'no report answered a secondsLeft inside the asking, so the end is unestimated'}',
  );
  await document.refresh();
  final HistoryState history = document.history.value!;
  expect(
    history.currentStep.label,
    exportStep,
    reason: 'the export ended unheard by any Dart, and the engine still remembers it',
  );
  say('STEP ${history.currentStep.label}');
  expect(
    filesStarting(outputFolder(), '${outputBase}_'),
    hasLength(framesOf(marker['seconds']! as int)),
  );
  say('FILES ${framesOf(marker['seconds']! as int)} of the export');
  expect((await EffectsDocument.running()).single, same(document));
  await document.dispose();
  expect(await CraftEngine.running(noun: effectsNoun), isEmpty);
  expect(await EffectsDocument.running(), isEmpty);
  say('ENDED-ENGINE the document ended it');
}

/// The export ends under the found document, which then equals the engine in every slice.
Future<void> runsToItsEnd(
  EffectsDocument document,
  CraftEngine core,
  WatchedExport watched,
  WatchedExport behind,
  Slices slices,
) async {
  final ExportState ended = await watched.until(
    (ExportState state) => !state.isRunning,
    within: exportPatience,
  );
  expect(ended.phase, ExportPhase.succeeded);
  final List<int> done = <int>[
    for (final ExportState state in watched.states)
      if (state.progress != null) state.progress!.done,
  ];
  for (int index = 1; index < done.length; index++) {
    expect(
      done[index],
      greaterThanOrEqualTo(done[index - 1]),
      reason: 'a found export\'s progress never goes back',
    );
  }
  say('ENDED ${ended.phase.name} after ${done.length} reports');
  final ExportState second = await behind.until(
    (ExportState state) => !state.isRunning,
    within: exportPatience,
  );
  expect(second.phase, ExportPhase.succeeded);
  expect(filesStarting(outputFolder(), '${queuedBase}_'), isNotEmpty);
  say('ENDED the queued export ${second.phase.name}');
  await document.refresh();
  // Both exports made their step. The last one is of the queued export too: it took the one before
  // it off the engine's render queue.
  final Iterable<HistoryStep> made = document.history.value!.steps.where(
    (HistoryStep step) => step.label == exportStep,
  );
  expect(made, hasLength(2));
  say('STEP $exportStep, ${made.length} times');
  expect(
    filesStarting(outputFolder(), '${outputBase}_'),
    hasLength(framesOf(exportSeconds)),
  );
  await agreeing(slices, core, 'after the restart');
  say('EQUAL every slice is the engine\'s own answer');
  expect((await EffectsDocument.running()).single, same(document));
  await document.dispose();
  expect(await CraftEngine.running(noun: effectsNoun), isEmpty);
  expect(await EffectsDocument.running(), isEmpty);
  say('ENDED-ENGINE the document ended it');
}

/// The found document is disposed of while the export runs: its result is told as it was
/// answered — cancelled where the engine read the end of the running call, or the answer the
/// export had already given — the output holds the ended export's contract, and the document
/// tells nothing more.
Future<void> disposedUnderTheExport(
  EffectsDocument document,
  CraftEngine core,
  WatchedExport watched,
) async {
  // Asked of the bridge, which answers while the engine renders: the job the document follows.
  final CraftJob job = (await core.jobs()).single;
  expect(
    renderingIn(outputFolder()),
    isNotEmpty,
    reason: 'the export was rendering frames when its document ended',
  );
  // Counted in the turn the document ends in: one that tells its export's end after its own has
  // told more by the job's result.
  final int told = watched.states.length;
  await document.dispose();
  final bool done = await endsDone(job.result, within: exportPatience);
  say(done ? 'ANSWERED the job\'s result' : 'CANCELLED the job\'s result');
  // The helper holds the output to the contract: nothing of the export, or its whole finished
  // sequence — which of the two endings the end met is what the docs of CraftJob.cancel say.
  await expectEndedExport(
    out: outputFolder(),
    name: '$outputBase.png',
    endedDone: done,
    pngFrames: framesOf(exportSeconds),
  );
  expect(watched.states, hasLength(told), reason: 'told nothing more');
  await expectLater(
    core.mcp('{}'),
    throwsA(
      isA<InternalErrorException>().having(
        (InternalErrorException refusal) => refusal.message,
        'message',
        startsWith('not-started'),
      ),
    ),
  );
  expect(await EffectsDocument.running(), isEmpty);
  say(
    'ENDED-ENGINE the output holds its end, the engine refuses, nothing is found',
  );
}
