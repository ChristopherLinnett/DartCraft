// An export on a device, through the document: a real engine, a real export of a short
// composition, the jobs slice from the start of the export through its progress to its end, the
// history's own step for it afterwards, an export that is cancelled, one that fails part way, two
// started together, and one whose document ends while it runs. Nothing in this file asks which
// platform it runs on.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support.dart';

/// What a test watches of [document]'s jobs: every state of the one export the document runs.
final class WatchedExport {
  /// Watches [jobs] from now on: the export [id], or the last one when no id is given.
  WatchedExport(this.jobs, {this.id}) {
    jobs.addListener(_seen);
  }

  /// The slice of the jobs.
  final DocumentSlice<JobsState> jobs;

  /// Which export is watched, or `null` for the last one.
  final int? id;

  /// Every state the export was told in, in order, from its first.
  final List<ExportState> states = <ExportState>[];

  void _seen() {
    final List<ExportState> exports =
        jobs.value?.exports ?? const <ExportState>[];
    final ExportState? export = id == null
        ? exports.lastOrNull
        : exports.where((ExportState each) => each.id == id).firstOrNull;
    if (export != null && (states.isEmpty || states.last != export)) {
      states.add(export);
    }
  }

  /// Completes when [reached] holds of the export's last state, and fails rather than waits for
  /// good when it does not, within [within].
  Future<ExportState> until(
    bool Function(ExportState state) reached, {
    Duration within = patience,
  }) async {
    final Stopwatch waited = Stopwatch()..start();
    while (states.isEmpty || !reached(states.last)) {
      if (waited.elapsed > within) {
        throw TimeoutException('the export never reached it: $states');
      }
      await nextChangeOf(jobs, within: within);
    }
    return states.last;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('an export started through the document is shown from its start, '
      'through its progress, to its end, and the history then shows the '
      'step the export made', () async {
    final Directory scratch = Directory.systemTemp.createTempSync('export-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final String container = '${scratch.path}/container';
    final EffectsDocument document = await EffectsDocument.start(
      folders: foldersIn(container),
    );
    addTearDown(document.dispose);
    // The engine writes only inside the container it was started in.
    final Directory out = Directory('$container/out')
      ..createSync(recursive: true);
    const int seconds = 10;
    await makeSolidComposition(document.engine, seconds);
    await document.refresh();
    expect(document.jobs.value!.exports, isEmpty);
    final List<String> labelsBefore = <String>[
      for (final HistoryStep step in document.history.value!.steps) step.label,
    ];
    expect(labelsBefore, isNot(contains('Add to Render Queue')));
    final int stepsBefore = labelsBefore.length;

    final WatchedExport watched = WatchedExport(document.jobs);
    final EngineJob job = await document.engine.export(
      output: '${out.path}/shot.png',
      format: RenderQueueAddFormat.png,
    );
    expect(job.method, 'export');
    final ExportState ended = await watched.until(
      (ExportState state) => !state.isRunning,
    );
    // The job's own answer agrees with what the slice says of it.
    await job.result;

    expect(ended.phase, ExportPhase.succeeded);
    expect(ended.id, job.id);
    expect(watched.states.first.phase, ExportPhase.running);
    final List<Progress> reports = <Progress>[
      for (final ExportState state in watched.states)
        if (state.progress != null) state.progress!,
    ];
    expect(reports, isNotEmpty, reason: 'the engine pushed progress');
    // The job's answer overtakes the reports sent just before it, so a quick export may be heard
    // only at its start, before the engine has counted its frames: a report says none of them, or
    // all of them, and never another count.
    expect(
      reports.map((Progress report) => report.total).toSet().difference(<int>{
        0,
        framesOf(seconds),
      }),
      isEmpty,
      reason: 'a report counted other frames than the composition has',
    );
    expect(reports.last.done, lessThanOrEqualTo(framesOf(seconds)));
    for (int index = 1; index < reports.length; index++) {
      expect(
        reports[index].done,
        greaterThanOrEqualTo(reports[index - 1].done),
        reason: 'progress never goes back',
      );
    }
    expect(
      filesStarting(out, 'shot_'),
      hasLength(framesOf(seconds)),
      reason: 'the export wrote a file for each frame',
    );

    // A round follows the end, and the history then holds the step the export made.
    await document.refresh();
    final HistoryState after = document.history.value!;
    expect(after.steps.length, stepsBefore + 1);
    expect(after.currentStep.label, 'Add to Render Queue');
    expect(after.canUndo, isTrue);
    expect(document.jobs.value!.exports.single.phase, ExportPhase.succeeded);
    expect(document.jobs.value!.isBusy, isFalse);
  });

  test('an export asked to end while it renders is shown as it ended, and '
      'holds its output to nothing or the finished sequence', () async {
    final Directory scratch = Directory.systemTemp.createTempSync('cancel-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final String container = '${scratch.path}/container';
    final EffectsDocument document = await EffectsDocument.start(
      folders: foldersIn(container),
    );
    addTearDown(document.dispose);
    // The engine writes only inside the container it was started in.
    final Directory out = Directory('$container/out')
      ..createSync(recursive: true);
    await makeSolidComposition(document.engine, 40);
    await document.refresh();

    final WatchedExport watched = WatchedExport(document.jobs);
    final EngineJob job = await document.engine.export(
      output: '${out.path}/stopped.png',
      format: RenderQueueAddFormat.png,
    );
    // The first report that counts a frame written, so the cancel below meets a rendering
    // export rather than a waiting one. What it says is only that a frame was counted: it says
    // nothing of where the cancel lands against the export's end, and nothing below leans on
    // it having landed before that end.
    await watched.until((ExportState state) => (state.progress?.done ?? 0) > 0);
    await job.cancel();
    bool toldCancelled = false;
    try {
      await job.result.timeout(patience);
    } on CancelledException {
      toldCancelled = true;
    }
    final ExportState ended = await watched.until(
      (ExportState state) => !state.isRunning,
    );

    // The slice tells the ending the job was answered with. Which ending fell is what the result
    // told, not what any report said; `CraftJob.cancel`'s docs hold how a cancelled job ends.
    expect(
      ended.phase,
      toldCancelled ? ExportPhase.cancelled : ExportPhase.succeeded,
    );
    expect(ended.failure, isNull);
    await expectEndedExport(
      out: out,
      name: 'stopped.png',
      endedDone: !toldCancelled,
      pngFrames: framesOf(40),
    );
    await document.refresh();
    expect(document.jobs.value!.exports.single.phase, ended.phase);
    // The engine makes the export's own undo step for a stopped export too: the round that follows
    // its end is the one that shows it. An export that answered done made its step as it ended.
    expect(<String>[
      for (final HistoryStep step in document.history.value!.steps) step.label,
    ], contains('Add to Render Queue'));
  });

  test('of two exports started together the engine takes either first: each '
      'is shown by its own job, the one it has not begun with no progress, and '
      'both end', () async {
    final Directory scratch = Directory.systemTemp.createTempSync('two-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final String container = '${scratch.path}/container';
    final EffectsDocument document = await EffectsDocument.start(
      folders: foldersIn(container),
    );
    addTearDown(document.dispose);
    final Directory out = Directory('$container/out')
      ..createSync(recursive: true);
    // Long enough that the engine, which reports its progress about every 100 ms whatever its
    // speed, is still under way at its first report: a fast engine, as iOS's, renders 300 frames
    // in less than two of those.
    const int seconds = 60;
    await makeSolidComposition(document.engine, seconds);
    await document.refresh();

    final List<List<ExportState>> seen = <List<ExportState>>[];
    document.jobs.addListener(() => seen.add(document.jobs.value!.exports));
    // A report is one object, which a job's stream hands to each of its listeners, so a report
    // shown for an export can be told to be its own job's whatever the two count.
    final Map<int, Set<Progress>> reportsOf = <int, Set<Progress>>{};
    void hearReportsOf(EngineJob job) =>
        job.progress.listen((reportsOf[job.id] = Set<Progress>.identity()).add);
    final EngineJob first = await document.engine.export(
      output: '${out.path}/first.png',
      format: RenderQueueAddFormat.png,
    );
    hearReportsOf(first);
    final EngineJob second = await document.engine.export(
      output: '${out.path}/second.png',
      format: RenderQueueAddFormat.png,
    );
    hearReportsOf(second);
    expect(second.id, isNot(first.id));
    await first.result;
    await second.result;
    await document.refresh();

    // The engine renders one export at a time and takes either first: each export's job carries
    // its own reports, so the one the engine has not begun shows none, whichever it is. An answer
    // crosses on a call of its own and can reach Dart after the report that follows it, so two
    // exports can both be shown running as one ends and the next begins, and the last report need
    // not count every frame: no single telling may be read as the order the engine answered in.
    // What no crossing can show is two running exports with frames done while one of them still
    // has half its frames to go: the engine is not rendering both.
    bool underHalfway(Progress? progress) =>
        progress != null &&
        progress.total > 0 &&
        progress.done * 2 < progress.total;
    bool hasFrames(Progress? progress) => progress != null && progress.done > 0;
    final List<List<ExportState>> both = <List<ExportState>>[
      for (final List<ExportState> exports in seen)
        if (exports.length == 2) exports,
    ];
    for (final List<ExportState> exports in both) {
      expect(
        <int>[for (final ExportState export in exports) export.id],
        <int>[first.id, second.id],
        reason: 'told in the order they started',
      );
      for (final ExportState export in exports) {
        if (export.progress case final Progress shown) {
          expect(
            reportsOf[export.id]!.contains(shown),
            isTrue,
            reason: 'an export shows only its own job\'s reports: $exports',
          );
        }
      }
      final List<ExportState> running = <ExportState>[
        for (final ExportState export in exports)
          if (export.isRunning) export,
      ];
      expect(
        running.length == 2 &&
            running.any(
              (ExportState export) => underHalfway(export.progress),
            ) &&
            running.every((ExportState export) => hasFrames(export.progress)),
        isFalse,
        reason: 'the engine renders one export at a time: $exports',
      );
    }
    // Told at least once, as the engine runs it: one export with half its frames to go, and the
    // other running and waiting, with nothing to report.
    expect(
      <List<ExportState>>[
        for (final List<ExportState> exports in both)
          if (exports.every((ExportState export) => export.isRunning) &&
              exports.any(
                (ExportState export) => underHalfway(export.progress),
              ) &&
              exports.any((ExportState export) => export.progress == null))
            exports,
      ],
      isNotEmpty,
      reason: 'one is shown waiting while the other has half its frames to go',
    );
    expect(
      document.jobs.value!.exports.map((ExportState export) => export.phase),
      <ExportPhase>[ExportPhase.succeeded, ExportPhase.succeeded],
    );
    expect(filesStarting(out, 'first_'), hasLength(framesOf(seconds)));
    expect(filesStarting(out, 'second_'), hasLength(framesOf(seconds)));
  });

  test('a movie exported through the typed call completes with a file the '
      'engine itself plays, and reports progress on the way', () async {
    final Directory scratch = Directory.systemTemp.createTempSync('movie-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final String container = '${scratch.path}/container';
    final EffectsEngine engine = await EffectsEngine.start(
      folders: foldersIn(container),
      gpu: GpuChoice.cpuOnly,
    );
    addTearDown(engine.shutDown);
    final Directory out = Directory('$container/out')
      ..createSync(recursive: true);
    const int seconds = 4;
    final ItemReference comp = await makeSolidComposition(engine, seconds);
    final File movie = File('${out.path}/movie.mp4');

    final EngineJob job = await engine.export(
      comp: comp,
      output: movie.path,
      format: RenderQueueAddFormat.h264,
    );
    final List<Progress> heard = <Progress>[];
    job.progress.listen(heard.add);
    expect(await job.result.timeout(patience), isA<Map<Object?, Object?>>());

    expect(heard, isNotEmpty, reason: 'the engine pushed progress');
    expect(heard.last.done, lessThanOrEqualTo(framesOf(seconds)));
    expect(movie.existsSync(), isTrue);
    final Uint8List head = movie.readAsBytesSync();
    expect(head.length, greaterThan(1000));
    // An MP4 file's first box is its `ftyp`.
    expect(String.fromCharCodes(head.sublist(4, 8)), 'ftyp');
    // The engine's own read says it is a finished movie of the composition's figures.
    await expectFinishedMovie(
      engine,
      path: movie.path,
      width: 640,
      height: 360,
      frames: framesOf(seconds),
    );
  });

  test(
    'a movie exported through the typed call and asked to end ends as it '
    'was answered, and holds its output to nothing or the finished movie',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync('stopped-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final EffectsDocument document = await EffectsDocument.start(
        folders: foldersIn(container),
        gpu: GpuChoice.cpuOnly,
      );
      addTearDown(document.dispose);
      final Directory out = Directory('$container/out')
        ..createSync(recursive: true);
      final ItemReference comp = await makeSolidComposition(
        document.engine,
        60,
      );
      await document.refresh();

      final WatchedExport watched = WatchedExport(document.jobs);
      final EngineJob job = await document.engine.export(
        comp: comp,
        output: '${out.path}/stopped.mp4',
        format: RenderQueueAddFormat.h264,
      );
      // The first report that counts a frame written, so the cancel below meets a rendering
      // export: what a report counts is one frame counted, nothing of where the cancel lands
      // against the export's end, and the two endings below hold either way it lands.
      await watched.until(
        (ExportState state) => (state.progress?.done ?? 0) > 0,
      );
      await job.cancel();
      bool toldCancelled = false;
      try {
        await job.result.timeout(patience);
      } on CancelledException {
        toldCancelled = true;
      }
      await watched.until((ExportState state) => !state.isRunning);
      await expectEndedExport(
        out: out,
        name: 'stopped.mp4',
        endedDone: !toldCancelled,
        movie: (
          engine: document.engine,
          width: 640,
          height: 360,
          frames: framesOf(60),
        ),
      );
    },
  );

  test('a cancel met before the export reached the output leaves the file '
      'standing there byte for byte as it was', () async {
    final Directory scratch = Directory.systemTemp.createTempSync('untouched-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final String container = '${scratch.path}/container';
    final EffectsEngine engine = await EffectsEngine.start(
      folders: foldersIn(container),
      gpu: GpuChoice.cpuOnly,
    );
    addTearDown(engine.shutDown);
    final Directory out = Directory('$container/out')
      ..createSync(recursive: true);
    // A file stands at the export's output before the export, and the export ends long before
    // it renders its first full-HD frame — the frame the cancel lands in renders for a good
    // while yet, so the export never reaches this name and cannot touch what stands there.
    final ItemReference comp = await makeSolidComposition(
      engine,
      60,
      width: 1920,
      height: 1080,
    );
    final File waiting = File('${out.path}/waiting.mp4');
    final Uint8List bytes = Uint8List.fromList(
      List<int>.generate(4096, (int i) => i % 251),
    );
    waiting.writeAsBytesSync(bytes);

    // The earliest end Dart can bring about: the cancel goes out as the job's start is
    // answered, so it is read while the call runs. The bridge's own earlier moment — refusing
    // the call of a job already cancelled, where the engine hears nothing and no output can be
    // touched at all — is no moment Dart can order, since the call is dispatched before any
    // cancel can cross; it is held in the hosts' own tests.
    final EngineJob job = await engine.export(
      comp: comp,
      output: waiting.path,
      format: RenderQueueAddFormat.h264,
    );
    await job.cancel();
    await expectLater(
      job.result.timeout(patience),
      throwsA(isA<CancelledException>()),
    );

    expect(
      waiting.readAsBytesSync(),
      equals(bytes),
      reason: 'the export never reached the file, so it stands as it was',
    );
    expect(filesStarting(out, 'waiting'), <String>[
      'waiting.mp4',
    ], reason: 'and the export wrote nothing else at the output');
  });

  test('an export that fails part way is the engine\'s typed failure, and '
      'leaves none of the pictures it wrote', () async {
    final Directory scratch = Directory.systemTemp.createTempSync('failed-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final String container = '${scratch.path}/container';
    final EffectsEngine engine = await EffectsEngine.start(
      folders: foldersIn(container),
      gpu: GpuChoice.cpuOnly,
    );
    addTearDown(engine.shutDown);
    final Directory out = Directory('$container/out')
      ..createSync(recursive: true);
    List<String> names() => filesStarting(out, '');
    // Large enough that the render still writes when the engine reports, so its pictures are seen.
    final ItemReference comp = await makeSolidComposition(
      engine,
      20,
      width: 1280,
      height: 720,
    );
    // The engine lists every file the export may write before it renders the first, and refuses
    // the export there, with nothing written, when a folder stands at one of their names. It
    // reports before it lists, so only a report that counts frames written comes after the
    // listing. The folder is put then, at a picture halfway through what is left: writing that
    // picture fails after the render wrote the pictures before it.
    String? blocked;
    final EngineJob job = await engine.export(
      comp: comp,
      output: '${out.path}/frame.png',
      format: RenderQueueAddFormat.png,
    );
    final Set<String> seen = <String>{};
    job.progress.listen((Progress progress) {
      if (blocked == null && progress.done > 0) {
        final int at = progress.done + (progress.total - progress.done) ~/ 2;
        blocked = 'frame_${'$at'.padLeft(5, '0')}.png';
        Directory('${out.path}/$blocked').createSync();
      }
      seen.addAll(names());
    });
    await expectLater(
      job.result.timeout(patience),
      throwsA(isA<CommandFailedException>()),
    );
    expect(
      blocked,
      isNotNull,
      reason: 'the export ended before it reported a frame written',
    );
    expect(
      seen.difference(<String>{blocked!}),
      isNotEmpty,
      reason:
          'the render had written nothing before it failed, so this proves '
          'nothing about what a failure leaves',
    );
    expect(names(), <String>[
      blocked!,
    ], reason: 'the failed export left a picture of its own');
    expect(
      (await engine.frameBytes(comp: comp, maxSide: 16)).width,
      16,
      reason: 'the engine answers after the failed export',
    );
  });

  for (final (String how, Future<void> Function(EffectsDocument) end)
      in <(String, Future<void> Function(EffectsDocument))>[
        ('its dispose', (EffectsDocument document) => document.dispose()),
        (
          'a shut down of its engine',
          (EffectsDocument document) => document.engine.shutDown(),
        ),
      ]) {
    test('a document that started its engine and ends by $how while its '
        'export runs ends the export with the engine: the job ends as it was '
        'answered, its output holds nothing or the finished sequence, and '
        'nothing more is told', () async {
      final Directory scratch = Directory.systemTemp.createTempSync('end-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final EffectsDocument document = await EffectsDocument.start(
        folders: foldersIn(container),
      );
      addTearDown(document.dispose);
      final Directory out = Directory('$container/out')
        ..createSync(recursive: true);
      await makeSolidComposition(document.engine, 40);
      await document.refresh();

      final WatchedExport watched = WatchedExport(document.jobs);
      final EngineJob job = await document.engine.export(
        output: '${out.path}/ended.png',
        format: RenderQueueAddFormat.png,
      );
      await watched.until(
        // The first report that counts a frame written, so the end below meets a rendering
        // export. It is no proof of where the end lands against the export's own answer, and
        // what follows asks no such proof: an end that meets a running call cancels it, and an
        // end that meets an answer already on its way leaves the export its answer.
        (ExportState state) => (state.progress?.done ?? 0) > 0,
      );
      await end(document).timeout(patience);
      bool toldCancelled = false;
      try {
        await job.result.timeout(patience);
      } on CancelledException {
        toldCancelled = true;
      }
      await expectEndedExport(
        out: out,
        name: 'ended.png',
        endedDone: !toldCancelled,
        pngFrames: framesOf(40),
      );
      // A document that has ended tells nothing more of its export, whichever ending it had:
      // what it was told by the time the end was answered is all the slice will ever hold.
      final int told = watched.states.length;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(watched.states, hasLength(told), reason: 'told nothing more');
    });
  }
}
