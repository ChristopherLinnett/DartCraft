// An export on a device, through the document: a real engine, a real export of a short
// composition, the jobs slice from the start of the export through its progress to its end, the
// history's own step for it afterwards, an export that is cancelled, one that is cancelled before
// its turn, one over an earlier file, one that fails part way, one whose frame has no room in the
// memory, two started together, two of two engines, and one whose document ends while it runs; and
// a background import that lands in the document by the engine's own word, with nothing of the
// document's read in between. Nothing in this file asks which platform it runs on. The frame that
// has no room is asked for only where the device tells how much memory it has: one that tells
// nothing may be a simulator, which runs on its computer's and might hold it.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'every_slice.dart' show pastTheDoor;
import 'support.dart';

/// What a file an earlier export finished holds, for a test that exports over one: no movie, and no
/// picture, so nothing an export writes is taken for it.
final Uint8List earlierFile = Uint8List.fromList(
  List<int>.generate(4096, (int at) => at % 251),
);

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
      await nextChangeOf(
        jobs,
        what: 'the export\'s task list, told next',
        within: within,
      );
    }
    return states.last;
  }
}

/// The longest side of a composition the engine makes.
const int largestSide = 30000;

/// The bytes one picture of the largest composition takes as the engine renders it, four numbers of
/// four bytes a pixel. An export holds more than one, so a device with less in all cannot hold it.
const int largestFrame = largestSide * largestSide * 16;

/// The bytes of memory the device says it has in all, or `null` where it tells an app nothing.
int? deviceMemory() {
  final File report = File('/proc/meminfo');
  if (!report.existsSync()) {
    return null;
  }
  final RegExpMatch? total = RegExp(
    r'^MemTotal:\s+(\d+) kB$',
    multiLine: true,
  ).firstMatch(report.readAsStringSync());
  return total == null ? null : int.parse(total.group(1)!) * 1024;
}

/// An engine that renders on the processor, over the folders in [container], which ends with the
/// test.
Future<EffectsEngine> engineOver(String container) => made(
  EffectsEngine.start(folders: foldersIn(container), gpu: GpuChoice.cpuOnly),
  'the started engine',
  end: (held) => held.shutDown(),
);

/// An [engineOver] a container of its own, and the empty folder in there a test exports into. The
/// container's own folder starts with [prefix], and goes with the test.
Future<(EffectsEngine, Directory)> engineWithOutput(String prefix) async {
  final Directory scratch = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() => scratch.deleteSync(recursive: true));
  final String container = '${scratch.path}/container';
  final EffectsEngine engine = await engineOver(container);
  return (engine, Directory('$container/out')..createSync(recursive: true));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  boundedTest('standsUntouched tells the file that stands as it stood from another file at '
      'its path and from none', () {
    final Directory scratch = Directory.systemTemp.createTempSync('stands-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final File file = File('${scratch.path}/stood');
    final List<int> bytes = List<int>.generate(64, (int at) => at % 7);
    // The file as it stood.
    file.writeAsBytesSync(bytes);
    expect(standsUntouched(file, bytes), isTrue);
    // Another file at its path: as long as the file that stood, with one byte other than
    // the byte that stood at its place.
    file.writeAsBytesSync(<int>[1, ...bytes.skip(1)]);
    expect(standsUntouched(file, bytes), isFalse);
    // None at its path.
    file.deleteSync();
    expect(standsUntouched(file, bytes), isFalse);
  });

  boundedTest('an export started through the document is shown from its start, '
      'through its progress, to its end, and the history then shows the '
      'step the export made', () async {
    final Directory scratch = Directory.systemTemp.createTempSync('export-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final String container = '${scratch.path}/container';
    final EffectsDocument document = await made(
      EffectsDocument.start(folders: foldersIn(container)),
      'the started document',
      end: (held) => held.dispose(),
    );
    // The engine writes only inside the container it was started in.
    final Directory out = Directory('$container/out')
      ..createSync(recursive: true);
    const int seconds = 10;
    await makeSolidComposition(document.engine, seconds);
    await answered(document.refresh(), 'the refreshed document');
    expect(document.jobs.value!.exports, isEmpty);
    final List<String> labelsBefore = <String>[
      for (final HistoryStep step in document.history.value!.steps) step.label,
    ];
    expect(labelsBefore, isNot(contains('Add to Render Queue')));
    final int stepsBefore = labelsBefore.length;

    final WatchedExport watched = WatchedExport(document.jobs);
    final EngineJob job = await answered(
      document.engine.export(
        output: '${out.path}/shot.png',
        format: RenderQueueAddFormat.png,
      ),
      'the started export',
    );
    expect(job.method, 'export');
    final ExportState ended = await watched.until(
      (ExportState state) => !state.isRunning,
    );
    // The job's own answer agrees with what the slice says of it.
    await answered(job.result, 'the export at its own end');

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
    await answered(document.refresh(), 'the refreshed document');
    final HistoryState after = document.history.value!;
    expect(after.steps.length, stepsBefore + 1);
    expect(after.currentStep.label, 'Add to Render Queue');
    expect(after.canUndo, isTrue);
    expect(document.jobs.value!.exports.single.phase, ExportPhase.succeeded);
    expect(document.jobs.value!.isBusy, isFalse);
  }, timeout: testLimit);

  boundedTest(
    'an export asked to end while it renders is shown as it ended, and '
    'holds its output to nothing or the finished sequence',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync('cancel-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final EffectsDocument document = await made(
        EffectsDocument.start(folders: foldersIn(container)),
        'the started document',
        end: (held) => held.dispose(),
      );
      // The engine writes only inside the container it was started in.
      final Directory out = Directory('$container/out')
        ..createSync(recursive: true);
      await makeSolidComposition(document.engine, 40);
      await answered(document.refresh(), 'the refreshed document');

      final WatchedExport watched = WatchedExport(document.jobs);
      final EngineJob job = await answered(
        document.engine.export(
          output: '${out.path}/stopped.png',
          format: RenderQueueAddFormat.png,
        ),
        'the started export',
      );
      // The first report that counts a frame written, so the cancel below meets a rendering
      // export rather than a waiting one. What it says is only that a frame was counted: it says
      // nothing of where the cancel lands against the export's end, and nothing below leans on
      // it having landed before that end.
      await watched.until(
        (ExportState state) => (state.progress?.done ?? 0) > 0,
      );
      await answered(job.cancel(), 'the cancellation');
      final bool done = await endsDone(job.result);
      final ExportState ended = await watched.until(
        (ExportState state) => !state.isRunning,
      );

      // The slice tells the ending the job was answered with. Which ending fell is what the result
      // told, not what any report said; `CraftJob.cancel`'s docs hold how a cancelled job ends.
      expect(ended.phase, done ? ExportPhase.succeeded : ExportPhase.cancelled);
      expect(ended.failure, isNull);
      await expectEndedExport(
        out: out,
        name: 'stopped.png',
        endedDone: done,
        pngFrames: framesOf(40),
      );
      await answered(document.refresh(), 'the refreshed document');
      expect(document.jobs.value!.exports.single.phase, ended.phase);
      // The engine makes the export's own undo step for a stopped export too: the round that follows
      // its end is the one that shows it. An export that answered done made its step as it ended.
      expect(<String>[
        for (final HistoryStep step in document.history.value!.steps)
          step.label,
      ], contains('Add to Render Queue'));
    },
    timeout: testLimit,
  );

  boundedTest(
    'of two exports started together the engine takes either first: each '
    'is shown by its own job, the one it has not begun with no progress, and '
    'both end',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync('two-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final EffectsDocument document = await made(
        EffectsDocument.start(folders: foldersIn(container)),
        'the started document',
        end: (held) => held.dispose(),
      );
      final Directory out = Directory('$container/out')
        ..createSync(recursive: true);
      // Long enough that the engine, which reports its progress about every 100 ms whatever its
      // speed, is still under way at its first report: a fast engine, as iOS's, renders 300 frames
      // in less than two of those.
      const int seconds = 60;
      await makeSolidComposition(document.engine, seconds);
      await answered(document.refresh(), 'the refreshed document');

      final List<List<ExportState>> seen = <List<ExportState>>[];
      document.jobs.addListener(() => seen.add(document.jobs.value!.exports));
      // A report is one object, which a job's stream hands to each of its listeners, so a report
      // shown for an export can be told to be its own job's whatever the two count.
      final Map<int, Set<Progress>> reportsOf = <int, Set<Progress>>{};
      void hearReportsOf(EngineJob job) => job.progress.listen(
        (reportsOf[job.id] = Set<Progress>.identity()).add,
      );
      final EngineJob first = await answered(
        document.engine.export(
          output: '${out.path}/first.png',
          format: RenderQueueAddFormat.png,
        ),
        'the first export, started',
      );
      hearReportsOf(first);
      final EngineJob second = await answered(
        document.engine.export(
          output: '${out.path}/second.png',
          format: RenderQueueAddFormat.png,
        ),
        'the second export, started',
      );
      hearReportsOf(second);
      expect(second.id, isNot(first.id));
      await Future.wait(
        <Future<Object?>>[
          answered(first.result, 'the first export at its own end'),
          answered(second.result, 'the second export at its own end'),
        ],
        // One export failing is the test's answer at once: kept lazily, that failure would wait
        // for the other export to be answered or time out before it was told.
        eagerError: true,
      );
      await answered(document.refresh(), 'the refreshed document');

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
      bool hasFrames(Progress? progress) =>
          progress != null && progress.done > 0;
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
        reason:
            'one is shown waiting while the other has half its frames to go',
      );
      expect(
        document.jobs.value!.exports.map((ExportState export) => export.phase),
        <ExportPhase>[ExportPhase.succeeded, ExportPhase.succeeded],
      );
      expect(filesStarting(out, 'first_'), hasLength(framesOf(seconds)));
      expect(filesStarting(out, 'second_'), hasLength(framesOf(seconds)));
    },
    timeout: testLimit,
  );

  boundedTest(
    'a movie exported through the typed call completes with a file the '
    'engine itself plays, and reports progress on the way',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync('movie-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final EffectsEngine engine = await made(
        EffectsEngine.start(
          folders: foldersIn(container),
          gpu: GpuChoice.cpuOnly,
        ),
        'the started engine',
        end: (held) => held.shutDown(),
      );
      final Directory out = Directory('$container/out')
        ..createSync(recursive: true);
      const int seconds = 4;
      final ItemReference comp = await makeSolidComposition(engine, seconds);
      final File movie = File('${out.path}/movie.mp4');

      final EngineJob job = await answered(
        engine.export(
          comp: comp,
          output: movie.path,
          format: RenderQueueAddFormat.h264,
        ),
        'the started export',
      );
      final List<Progress> heard = <Progress>[];
      job.progress.listen(heard.add);
      expect(
        await answered(job.result, 'the movie export\'s own answer'),
        isA<Map<Object?, Object?>>(),
      );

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
    },
    timeout: testLimit,
  );

  boundedTest(
    'a movie exported through the typed call and asked to end ends as it '
    'was answered, and holds its output to nothing or the finished movie',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync('stopped-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final EffectsDocument document = await made(
        EffectsDocument.start(
          folders: foldersIn(container),
          gpu: GpuChoice.cpuOnly,
        ),
        'the started document',
        end: (held) => held.dispose(),
      );
      final Directory out = Directory('$container/out')
        ..createSync(recursive: true);
      final ItemReference comp = await makeSolidComposition(
        document.engine,
        60,
      );
      await answered(document.refresh(), 'the refreshed document');

      final WatchedExport watched = WatchedExport(document.jobs);
      final EngineJob job = await answered(
        document.engine.export(
          comp: comp,
          output: '${out.path}/stopped.mp4',
          format: RenderQueueAddFormat.h264,
        ),
        'the started export',
      );
      // The first report that counts a frame written, so the cancel below meets a rendering
      // export: what a report counts is one frame counted, nothing of where the cancel lands
      // against the export's end, and the two endings below hold either way it lands.
      await watched.until(
        (ExportState state) => (state.progress?.done ?? 0) > 0,
      );
      await answered(job.cancel(), 'the cancellation');
      final bool done = await endsDone(job.result);
      await watched.until((ExportState state) => !state.isRunning);
      await expectEndedExport(
        out: out,
        name: 'stopped.mp4',
        endedDone: done,
        movie: (
          engine: document.engine,
          width: 640,
          height: 360,
          frames: framesOf(60),
        ),
      );
    },
  );

  boundedTest(
    'an export cancelled while it waits behind another is held to whichever '
    'of two things the engine\'s own history says happened',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync(
        'untouched-',
      );
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final EffectsDocument document = await made(
        EffectsDocument.start(
          folders: foldersIn(container),
          gpu: GpuChoice.cpuOnly,
        ),
        'the started document',
        end: (held) => held.dispose(),
      );
      final Directory out = Directory('$container/out')
        ..createSync(recursive: true);
      final ItemReference comp = await makeSolidComposition(
        document.engine,
        120,
      );
      final File standing = File('${out.path}/standing.mp4');
      standing.writeAsBytesSync(earlierFile);

      // The engine renders one export at a time, and its public calls hold no wait point: an export
      // tells its job's reports and its answer, which count only frames already written, and every
      // other read is answered only once the engine is not rendering. Whether a cancel was read
      // before or after the engine began the export that waited is therefore no moment this test can
      // make happen and watch, only tell afterwards: its own history in the engine says which it was,
      // and the export is held to whichever that says.
      final EngineJob rendering = await answered(
        document.engine.export(
          comp: comp,
          output: '${out.path}/rendering.png',
          format: RenderQueueAddFormat.png,
        ),
        'the rendering export, started',
      );
      await answered(
        rendering.progress.firstWhere((Progress report) => report.done > 0),
        'the first frame the rendering export counted written',
      );
      final EngineJob waiting = await answered(
        document.engine.export(
          comp: comp,
          output: standing.path,
          format: RenderQueueAddFormat.h264,
        ),
        'the waiting export, started',
      );
      await answered(
        waiting.cancel(),
        'the cancellation of the waiting export',
      );
      await answered(
        rendering.cancel(),
        'the cancellation of the rendering export',
      );
      final List<bool> ended = await Future.wait(
        <Future<bool>>[
          endsDone(rendering.result, what: 'the rendering export, ended'),
          endsDone(waiting.result, what: 'the waiting export, ended'),
        ],
        // One export ending wrong is the test's answer at once, not after the other is answered.
        eagerError: true,
      );
      final bool done = ended[1];

      // An export the engine has begun makes an undo step, a cancelled one too, so the count of them
      // is the engine's own word: one, that it never began the export that waited; two, that it had
      // begun it before its cancel was read.
      await answered(document.refresh(), 'the refreshed document');
      final List<String> begun = <String>[
        for (final HistoryStep step in document.history.value!.steps)
          step.label,
      ].where((String label) => label == 'Add to Render Queue').toList();
      if (begun.length == 1) {
        expect(
          done,
          isFalse,
          reason:
              'the engine never began the export that waited: its cancel is '
              'told as a CancelledException',
        );
        expect(
          standing.readAsBytesSync(),
          equals(earlierFile),
          reason: 'the export never reached the file, so it stands as it was',
        );
        expect(filesStarting(out, 'standing'), <String>[
          'standing.mp4',
        ], reason: 'and the export wrote nothing else at the output');
      } else if (begun.length == 2) {
        // The engine had begun the export before its cancel was read. What its cancel left at the
        // output is what the docs of EffectsEngine.export give for a begun export that ends
        // cancelled, over a file that stood there.
        await expectEndedExport(
          out: out,
          name: 'standing.mp4',
          endedDone: done,
          stood: earlierFile,
          movie: (
            engine: document.engine,
            width: 640,
            height: 360,
            frames: framesOf(120),
          ),
        );
      } else {
        fail(
          '${begun.length} render-queue steps stand in the history: one says '
          'the engine never began the export that waited, two that it had '
          'begun it before the cancel was read',
        );
      }
    },
    timeout: testLimit,
  );

  boundedTest(
    'an export over an earlier file leaves it as it was until the new one is '
    'whole, whichever encoder makes it and where footage may be missing: a '
    'cancel before then leaves it, and an export that ends done takes its '
    'place',
    () async {
      final (EffectsEngine engine, Directory out) = await engineWithOutput(
        'over-',
      );
      final ItemReference long = await makeSolidComposition(engine, 60);
      for (final (String name, Map<String, Object?> extra)
          in <(String, Map<String, Object?>)>[
            ('plain', <String, Object?>{}),
            ('allowed', <String, Object?>{'allowMissing': true}),
            ('hardware', <String, Object?>{'hardware': true}),
          ]) {
        final File movie = File('${out.path}/$name.mp4')
          ..writeAsBytesSync(earlierFile);
        final EngineJob job = await answered(
          engine.export(
            comp: long,
            output: movie.path,
            format: RenderQueueAddFormat.h264,
            extra: extra,
          ),
          'the $name export, started',
        );
        await answered(
          job.progress.firstWhere((Progress report) => report.done > 0),
          'the first frame the $name export counted',
        );
        expect(
          renderingIn(out),
          isNotEmpty,
          reason: 'the $name export renders in a folder of its own',
        );
        expect(
          standsUntouched(movie, earlierFile),
          isTrue,
          reason: 'the $name export touched the earlier file as it rendered',
        );
        await answered(job.cancel(), 'the cancellation of the $name export');
        await expectEndedExport(
          out: out,
          name: '$name.mp4',
          endedDone: await endsDone(job.result),
          stood: earlierFile,
          movie: (
            engine: engine,
            width: 640,
            height: 360,
            frames: framesOf(60),
          ),
        );
      }
      final File replaced = File('${out.path}/replaced.mp4')
        ..writeAsBytesSync(earlierFile);
      final EngineJob whole = await answered(
        engine.export(
          comp: await makeSolidComposition(engine, 1),
          output: replaced.path,
          format: RenderQueueAddFormat.h264,
        ),
        'the export that is let run, started',
      );
      await answered(whole.result, 'the export that is let run, at its end');
      await expectEndedExport(
        out: out,
        name: 'replaced.mp4',
        endedDone: true,
        stood: earlierFile,
        movie: (engine: engine, width: 640, height: 360, frames: framesOf(1)),
      );
    },
    timeout: testLimit,
  );

  boundedTest(
    'two engines export into one folder at once, each a file of its own, and '
    'an export to the file the other is writing is refused by its name',
    () async {
      // Two engines over the app's one container, as an app with two documents open has.
      final (EffectsEngine first, Directory out) = await engineWithOutput(
        'shared-',
      );
      final EffectsEngine second = await engineOver(out.parent.path);
      // Ten minutes of frames, which only its cancel ends: it still runs when the exports of the
      // second engine have answered.
      final ItemReference long = await makeSolidComposition(first, 600);
      final ItemReference short = await makeSolidComposition(second, 1);
      Future<EngineJob> shortTo(String name) => answered(
        second.export(
          comp: short,
          output: '${out.path}/$name',
          format: RenderQueueAddFormat.h264,
        ),
        'the second engine\'s export to $name, started',
      );

      final EngineJob writing = await answered(
        first.export(
          comp: long,
          output: '${out.path}/first.mp4',
          format: RenderQueueAddFormat.h264,
        ),
        'the first engine\'s export, started',
      );
      bool ended = false;
      writing.result.whenComplete(() => ended = true).ignore();
      await answered(
        writing.progress.firstWhere((Progress report) => report.done > 0),
        'the first frame the first engine\'s export counted',
      );
      final IoException refusal = await refusalOf<IoException>(
        (await shortTo('first.mp4')).result,
        'an export to the file another engine\'s export is writing',
      );
      expect(refusal.message, contains('/container/out/first.mp4'));
      await answered(
        (await shortTo('second.mp4')).result,
        'the second engine\'s export beside the first\'s, at its end',
      );
      expect(
        ended,
        isFalse,
        reason:
            'the first export had ended, so this proves nothing of two at '
            'once',
      );
      expect(
        filesStarting(out, ''),
        <Matcher>[startsWith(exportFolderStart), equals('second.mp4')],
        reason:
            'the first export still renders in a folder of its own, and the '
            'second\'s file is whole beside it',
      );

      await answered(writing.cancel(), 'the cancellation of the first export');
      await expectEndedExport(
        out: out,
        name: 'first.mp4',
        endedDone: await endsDone(writing.result),
        movie: (engine: first, width: 640, height: 360, frames: framesOf(600)),
      );
      await expectFinishedMovie(
        second,
        path: '${out.path}/second.mp4',
        width: 640,
        height: 360,
        frames: framesOf(1),
      );
    },
    timeout: testLimit,
  );

  boundedTest(
    'an export that fails as its pictures are whole is the engine\'s typed '
    'failure, which names the picture something else changed: it shows none of '
    'its pictures as it renders, and leaves none of them and every earlier '
    'file as it was',
    () async {
      final (EffectsEngine engine, Directory out) = await engineWithOutput(
        'failed-',
      );
      // Large enough that the render still runs when its first frame is reported.
      final ItemReference comp = await makeSolidComposition(
        engine,
        20,
        width: 1280,
        height: 720,
      );
      // Two pictures of an earlier export. Something else writes over the second while the new
      // ones render, which the engine finds as it looks at every output before it moves the first.
      final File kept = File('${out.path}/frame_00010.png')
        ..writeAsBytesSync(earlierFile);
      final File changed = File('${out.path}/frame_00020.png')
        ..writeAsBytesSync(earlierFile);
      final List<int> others = <int>[7, 7, 7];
      final EngineJob job = await answered(
        engine.export(
          comp: comp,
          output: '${out.path}/frame.png',
          format: RenderQueueAddFormat.png,
        ),
        'the started export',
      );
      List<String>? shown;
      job.progress.listen((Progress progress) {
        if (shown == null && renderingIn(out).isNotEmpty) {
          changed.writeAsBytesSync(others);
          shown = filesStarting(out, 'frame_');
        }
      });
      final CommandFailedException failure =
          await refusalOf<CommandFailedException>(
            job.result,
            'an export whose output something else changed',
          );
      expect(failure.message, contains('/container/out/frame_00020.png'));
      expect(
        shown,
        <String>['frame_00010.png', 'frame_00020.png'],
        reason:
            'the export was seen rendering, with none of its pictures at '
            'their outputs',
      );
      expect(namesIn(out), <String>[
        'frame_00010.png',
        'frame_00020.png',
      ], reason: 'the failed export left a file or a folder of its own');
      expect(standsUntouched(kept, earlierFile), isTrue);
      expect(standsUntouched(changed, others), isTrue);
      expect(
        (await answered(
          engine.frameBytes(comp: comp, maxSide: 16),
          'the rendered frame',
        )).width,
        16,
        reason: 'the engine answers after the failed export',
      );
    },
    timeout: testLimit,
  );

  boundedTest('an export whose frame has no room in the device\'s memory fails in the '
      'engine\'s words, which name the bytes it needs and those there are, and '
      'writes nothing', () async {
    final int? memory = deviceMemory();
    if (memory == null || memory > largestFrame) {
      markTestSkipped('nothing says the device cannot hold the frame');
      return;
    }
    final (EffectsEngine engine, Directory out) = await engineWithOutput(
      'memory-',
    );
    final ItemReference comp = await makeSolidComposition(
      engine,
      1,
      width: largestSide,
      height: largestSide,
    );
    final EngineJob job = await answered(
      engine.export(
        comp: comp,
        output: '${out.path}/largest.png',
        format: RenderQueueAddFormat.png,
      ),
      'the export of the largest composition, started',
    );
    final CommandFailedException refusal =
        await refusalOf<CommandFailedException>(
          job.result,
          'an export of a frame the memory cannot hold',
        );
    expect(
      refusal.message,
      matches(
        RegExp(
          'a frame of ${largestSide}x$largestSide needs '
          r'\d+ bytes to render .* and the device reports \d+ bytes available',
        ),
      ),
    );
    expect(namesIn(out), isEmpty);
  }, timeout: testLimit);

  for (final (String how, Future<void> Function(EffectsDocument) end)
      in <(String, Future<void> Function(EffectsDocument))>[
        (
          'its dispose',
          (EffectsDocument document) =>
              answered(document.dispose(), 'the document, ended'),
        ),
        (
          'a shut down of its engine',
          (EffectsDocument document) =>
              answered(document.engine.shutDown(), 'the engine, ended'),
        ),
      ]) {
    boundedTest('a document that started its engine and ends by $how while its '
        'export runs ends the export with the engine: the job ends as it was '
        'answered, its output holds nothing or the finished sequence, and '
        'nothing more is told', () async {
      final Directory scratch = Directory.systemTemp.createTempSync('end-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final EffectsDocument document = await made(
        EffectsDocument.start(folders: foldersIn(container)),
        'the started document',
        end: (held) => held.dispose(),
      );
      final Directory out = Directory('$container/out')
        ..createSync(recursive: true);
      await makeSolidComposition(document.engine, 40);
      await answered(document.refresh(), 'the refreshed document');

      final WatchedExport watched = WatchedExport(document.jobs);
      final EngineJob job = await answered(
        document.engine.export(
          output: '${out.path}/ended.png',
          format: RenderQueueAddFormat.png,
        ),
        'the started export',
      );
      await watched.until(
        // The first report that counts a frame written, so the end below meets a rendering
        // export. It is no proof of where the end lands against the export's own answer, and
        // what follows asks no such proof: an end that meets a running call cancels it, and an
        // end that meets an answer already on its way leaves the export its answer.
        (ExportState state) => (state.progress?.done ?? 0) > 0,
      );
      // Counted in the turn the end is asked in, which is the turn the document ends in: a
      // document that tells its export's end after its own has told more by the job's result.
      final int told = watched.states.length;
      await answered(
        end(document),
        'the end of the document that runs an export',
      );
      await expectEndedExport(
        out: out,
        name: 'ended.png',
        endedDone: await endsDone(job.result),
        pngFrames: framesOf(40),
      );
      expect(watched.states, hasLength(told), reason: 'told nothing more');
    }, timeout: testLimit);
  }

  boundedTest(
    'a background import lands in the document by the engine\'s own word: '
    'made past the document\'s door, it is no call of the document\'s, so the '
    'document reads nothing until the engine tells that it landed, and the '
    'round the word asks for shows it in the project, the history and the '
    'jobs',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync('landed-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final (:EffectsDocument document, :CraftEngine core) =
          await documentAtRest(foldersIn(container));
      final DocumentSlice<ProjectState> project = document.project;
      final DocumentSlice<JobsState> jobs = document.jobs;
      void heard() {}
      project.addListener(heard);
      jobs.addListener(heard);
      addTearDown(() {
        project.removeListener(heard);
        jobs.removeListener(heard);
      });
      await answered(document.refresh(), 'the refreshed document');
      final int stepsBefore = document.history.value!.steps.length;
      bool listsThePicture() => project.value!.items.any(
        (ProjectItem item) => item.name == 'picture.png',
      );
      expect(listsThePicture(), isFalse);

      // What the engine tells, and what the document showed at the moment it told it: the
      // document's own listener hears the same word, and reads only after it.
      final List<(TaskEvent, bool)> told = <(TaskEvent, bool)>[];
      final StreamSubscription<TaskEvent> telling = core.tasks.listen(
        (TaskEvent word) => told.add((word, listsThePicture())),
      );
      addTearDown(
        () => answered(telling.cancel(), 'the end of the test\'s listening'),
      );

      final File picture = File('$container/picture.png')
        ..writeAsBytesSync(await pngOf(const ui.Color(0xFF3366CC)));
      // Every round asked for so far has ended, and no word of the start is still to come: from
      // here on the document reads only for a word told after this.
      await answered(
        document.refresh(),
        'the document, read before the import',
      );
      final int toldBefore = told.length;
      // Past the document's door: nothing the document sees is called, so nothing but the engine's
      // word can make it read again, and no read of the jobs of Dart's goes between the import's
      // start and its landing.
      await answered(
        pastTheDoor(core).file
            .import_(paths: <String>[picture.path], background: true),
        'the import started',
      );
      await waitUntil(
        listsThePicture,
        'the imported picture, in the document\'s project',
        standsAt: () => told,
      );

      // The landing is the one word told since, and until it was told the document showed nothing
      // of the import.
      final List<(TaskEvent, bool)> toldAfter = told.sublist(toldBefore);
      expect(toldAfter, <Matcher>[
        isA<(TaskEvent, bool)>()
            .having(
              ((TaskEvent, bool) heard) => heard.$1,
              'the word',
              isA<TaskLanded>(),
            )
            .having(
              ((TaskEvent, bool) heard) => heard.$2,
              'the picture shown as it was told',
              isFalse,
            ),
      ], reason: 'told $told, from $toldBefore on after the import began');
      final Object? record = (toldAfter.single.$1 as TaskLanded).record;
      expect(record, isA<Map<String, Object?>>());
      final Map<String, Object?> landed = record! as Map<String, Object?>;
      expect(landed['status'], 'done');
      expect(landed['kind'], 'import');
      final JobsState after = jobs.value!;
      expect(after.tasks, isEmpty);
      expect(
        after.finished.map((FinishedTask task) => task.id),
        contains(landed['id']),
      );
      expect(document.history.value!.steps.length, stepsBefore + 1);
      expect(document.history.value!.currentStep.label, 'Import');
    },
    timeout: testLimit,
  );
}
