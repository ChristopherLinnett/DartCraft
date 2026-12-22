// The jobs slice: the engine's tasks, followed one read at a time while one runs, and the exports,
// which are jobs of the bridge, from their start through their progress to their end.

import 'dart:async';
import 'dart:convert';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_jobs.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/conformance/corpus_files.dart'
    show containerMarker;
import '../support/document_harness.dart';
import '../support/engine_life.dart';
import '../support/recorded_engine.dart';
import '../support/recorded_session.dart';
import '../support/recording_transport.dart';
import '../support/reply_changes.dart';

/// Time that a test lets pass by hand: the gaps a document waits between two reads of the jobs.
final class HeldTime {
  /// Holds every wait of [document].
  HeldTime(EffectsDocument document) {
    DocumentJobs.pauseBetweenReads(document, (Duration gap) {
      gaps.add(gap);
      final Completer<void> passed = Completer<void>();
      waiting.add(passed);
      return passed.future;
    });
  }

  /// The length of each wait asked for, in order.
  final List<Duration> gaps = <Duration>[];

  /// The waits that have not passed.
  final List<Completer<void>> waiting = <Completer<void>>[];

  /// Lets the oldest wait pass, and what follows it run.
  Future<void> pass() async {
    waiting.removeAt(0).complete();
    await settle();
  }
}

/// How many lines of [transport] are a read of the jobs alone.
int readsAlone(RecordingTransport transport) =>
    transport.lines.where((String line) => line == jobsAloneLine).length;

/// A harness over the history's recorded session case `import`, whose replies a test swaps for those
/// of the case where the import has landed.
final class ImportRig {
  /// A document over the engine as it is when a background import is about to start, with a
  /// listener on the jobs and on the history, and the gaps between reads held.
  ImportRig() : session = RecordedSession('st35.jobs')..open(starts) {
    document = EffectsDocument(session.transport);
    jobs = Calls(document.jobs);
    history = Calls(document.history);
    project = Calls(document.project);
    time = HeldTime(document);
  }

  /// The case where the import is about to start.
  static const String starts = 'a background import starts';

  /// The case where the import has landed.
  static const String landed = 'the import has landed';

  /// The recorded session.
  final RecordedSession session;

  /// The document over it.
  late final EffectsDocument document;

  /// What listens to the jobs.
  late final Calls jobs;

  /// What listens to the history.
  late final Calls history;

  /// What listens to the project.
  late final Calls project;

  /// The time the document waits in.
  late final HeldTime time;

  /// The lines the document sent, as each calls them.
  List<List<String>> get rounds =>
      session.transport.lines.map(callsOf).toList();

  /// Starts the background import through the document, as an app does.
  Future<void> startImport() async {
    await document.engine.exec(
      EngineCommandIds.fileImport,
      params: <String, Object?>{
        FileImportKeys.paths: <String>['$containerMarker/tiny.png'],
        FileImportKeys.background: true,
      },
    );
    await settle();
  }
}

void main() {
  group('a background import that lands with no call from the app', () {
    test('is shown as a task while it runs, and then applied: a full round '
        'reads every slice, and the history shows its step', () async {
      final ImportRig rig = ImportRig();
      await settle();
      expect(rig.document.jobs.value, isNotNull);
      expect(rig.document.jobs.value!.tasks, isEmpty);
      expect(rig.document.jobs.value!.isBusy, isFalse);
      expect(
        rig.time.gaps,
        isEmpty,
        reason: 'nothing runs, so nothing is read',
      );

      await rig.startImport();
      final JobsState running = rig.document.jobs.value!;
      expect(running.tasks.single.id, 'task:1');
      expect(running.tasks.single.label, 'Importing tiny.png');
      expect(running.finished, isEmpty);
      expect(running.isBusy, isTrue);
      expect(rig.time.gaps, <Duration>[const Duration(milliseconds: 100)]);
      final int linesBefore = rig.session.transport.lines.length;
      expect(
        rig.document.history.value!.steps.map((HistoryStep s) => s.label),
        <String>['Original', 'New Composition'],
      );

      // The engine has finished the task while nothing was called.
      rig.session.open(ImportRig.landed);
      await rig.time.pass();
      final List<String> sent = rig.session.transport.lines.sublist(
        linesBefore,
      );
      expect(
        sent.first,
        jobsAloneLine,
        reason: 'the poll reads the jobs alone',
      );
      expect(
        sent.length,
        2,
        reason: 'and the finished task it shows is followed by one round',
      );
      expect(callsOf(sent.last), <String>[...eagerReads, readProject]);
      final JobsState landed = rig.document.jobs.value!;
      expect(landed.tasks, isEmpty);
      expect(landed.finished.single.id, 'task:1');
      expect(landed.finished.single.status, 'done');
      expect(
        rig.document.history.value!.steps.map((HistoryStep s) => s.label),
        <String>['Original', 'New Composition', 'Import'],
      );
      expect(
        rig.document.project.value!.items.map((ProjectItem item) => item.name),
        <String>['Main', 'tiny.png'],
      );
      expect(rig.time.gaps, hasLength(1), reason: 'nothing runs any more');
      expect(rig.time.waiting, isEmpty);
      rig.session.expectDone();
    });

    test(
      'is never waited for: no line asks the engine to wait for its tasks',
      () async {
        final ImportRig rig = ImportRig();
        await settle();
        await rig.startImport();
        for (int read = 0; read < 3; read++) {
          await rig.time.pass();
        }
        expect(
          rig.session.transport.lines.where(
            (String line) => line.contains('jobs.wait'),
          ),
          isEmpty,
        );
      },
    );

    test(
      'an import of a file that is not there lands as the engine says',
      () async {
        final RecordedSession session = RecordedSession('st35.jobs')
          ..open('an import of a file that is not there starts');
        final EffectsDocument document = EffectsDocument(session.transport);
        Calls(document.jobs);
        final HeldTime time = HeldTime(document);
        await settle();
        await document.engine.exec(
          EngineCommandIds.fileImport,
          params: <String, Object?>{
            FileImportKeys.paths: <String>['$containerMarker/missing.png'],
            FileImportKeys.background: true,
          },
        );
        await settle();
        // The engine's own thread may have failed the import before the first
        // read of the jobs asks, as a recording made on a quiet machine
        // holds it, so the task is followed to its end only where it runs.
        if (document.jobs.value!.tasks.isNotEmpty) {
          expect(document.jobs.value!.tasks.single.id, 'task:2');
          session.open('the failed import has landed');
          await time.pass();
        }
        expect(document.jobs.value!.tasks, isEmpty);
        expect(document.jobs.value!.finished.last.id, 'task:2');
        expect(
          document.jobs.value!.finished.last.message,
          // The engine names the file by the path it was sent, which the recording writes as the
          // recipe does.
          startsWith(
            'Imported 0 items. $containerMarker/missing.png: I/O error',
          ),
        );
      },
    );
  });

  group('the jobs are read alone', () {
    test('one read at a time, the next one 100 ms after the one before was '
        'answered, with a stand-in engine that answers slowly', () async {
      final ImportRig rig = ImportRig();
      await settle();
      await rig.startImport();
      rig.session.transport.holdLines = true;
      for (int read = 1; read <= 5; read++) {
        expect(rig.time.gaps, hasLength(read));
        expect(rig.time.gaps.last, const Duration(milliseconds: 100));
        // The wait passes, and the read is sent: the engine is slow, so it is not answered.
        rig.time.waiting.removeAt(0).complete();
        await settle();
        expect(
          rig.session.transport.held.map((HeldLine line) => line.line),
          <String>[jobsAloneLine],
          reason: 'one read in flight, read $read',
        );
        expect(rig.time.gaps, hasLength(read), reason: 'no wait while it is');
        expect(rig.time.waiting, isEmpty);
        await settle();
        expect(rig.session.transport.held, hasLength(1));
        // The engine answers it, and only then is the next wait asked for.
        rig.session.transport.answerHeld();
        await settle();
      }
      expect(rig.time.gaps, hasLength(6));
      expect(readsAlone(rig.session.transport), 5);
      rig.session.transport.holdLines = false;
    });

    test('the wait is a timer of 100 ms that is started when the read before '
        'was answered, never a repeating one', () async {
      final ImportRig rig = ImportRig();
      await settle();
      await rig.startImport();
      expect(rig.time.gaps.single.inMilliseconds, 100);
      expect(rig.time.waiting, hasLength(1));
      // However long nothing is answered, no second wait is asked for.
      await settle();
      await settle();
      expect(rig.time.gaps, hasLength(1));
    });

    testWidgets('and the default wait is 100 ms of the clock: 99 ms send '
        'nothing', (WidgetTester tester) async {
      final Harness h = Harness();
      h.engine.jobs(recorded('facts.job_list.6.exec-jobs.list'));
      Calls(h.document.project);
      await tester.pump();
      await tester.pump();
      final int linesAfterRound = h.transport.lines.length;
      await tester.pump(const Duration(milliseconds: 99));
      expect(h.transport.lines, hasLength(linesAfterRound));
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(h.transport.lines, hasLength(linesAfterRound + 1));
      expect(h.transport.lines.last, jobsAloneLine);
      await tester.pump();
      // The next wait has begun. The document's end cancels its timer: a timer still pending when
      // a test of widgets ends fails it, so a document an app's own tests end leaves none.
      await h.document.dispose();
    });

    test('never beside a round: a wait that passes while a round runs sends '
        'nothing, a round asked for while a read is in flight is sent once it '
        'was answered, and the gap is counted from the round\'s own read of the '
        'jobs', () async {
      final ImportRig rig = ImportRig();
      await settle();
      await rig.startImport();
      final RecordingTransport transport = rig.session.transport;
      List<String> held() => <String>[
        for (final HeldLine line in transport.held) line.line,
      ];
      bool isRound(String line) => callsOf(line).contains(eagerReads[1]);
      transport.holdLines = true;

      unawaited(rig.document.refresh());
      await settle();
      expect(held(), hasLength(1));
      expect(isRound(held().single), isTrue);
      await rig.time.pass();
      expect(held(), hasLength(1), reason: 'no read alone beside the round');
      transport.answerHeld();
      await settle();
      expect(held(), isEmpty);
      final int gaps = rig.time.gaps.length;
      await rig.time.pass();
      expect(
        held(),
        isEmpty,
        reason: 'the round read the jobs since the wait began',
      );
      expect(rig.time.gaps, hasLength(gaps + 1));

      await rig.time.pass();
      expect(held(), <String>[jobsAloneLine]);
      unawaited(rig.document.refresh());
      await settle();
      expect(held(), <String>[jobsAloneLine], reason: 'the round waits');
      transport.answerHeld();
      await settle();
      expect(held(), hasLength(1));
      expect(isRound(held().single), isTrue);
      transport.answerHeld();
      await settle();
      expect(held(), isEmpty);
      transport.holdLines = false;
      expect(readsAlone(transport), 1);
    });

    test('stops when nothing runs any more, and sends nothing then', () async {
      final ImportRig rig = ImportRig();
      await settle();
      await rig.startImport();
      rig.session.open(ImportRig.landed);
      await rig.time.pass();
      final int lines = rig.session.transport.lines.length;
      await settle();
      expect(rig.time.waiting, isEmpty);
      expect(rig.session.transport.lines, hasLength(lines));
    });

    test('stops when the document ends: a wait that passes after sends no '
        'read, and a read in flight starts no wait', () async {
      final ImportRig rig = ImportRig();
      await settle();
      await rig.startImport();
      final int lines = rig.session.transport.lines.length;
      await rig.document.dispose();
      await rig.time.pass();
      expect(rig.session.transport.lines, hasLength(lines));

      final ImportRig slow = ImportRig();
      await settle();
      await slow.startImport();
      slow.session.transport.holdLines = true;
      slow.time.waiting.removeAt(0).complete();
      await settle();
      expect(slow.session.transport.held, hasLength(1));
      await slow.document.dispose();
      slow.session.transport.holdLines = false;
      slow.session.transport.answerHeld();
      await settle();
      expect(slow.time.waiting, isEmpty);
      expect(slow.time.gaps, hasLength(1));
    });

    test('a read that fails is the failure of the document, and the next '
        'round that lists a running task follows the jobs again', () async {
      final ImportRig rig = ImportRig();
      await settle();
      await rig.startImport();
      rig.session.transport.failure = const IoException(
        '/x',
        message: 'cannot read',
      );
      await rig.time.pass();
      expect(
        rig.document.error.value,
        isA<IoException>().having(
          (IoException e) => e.message,
          'message',
          'cannot read',
        ),
      );
      expect(rig.time.waiting, isEmpty, reason: 'it stopped');
      rig.session.transport.failure = null;
      await rig.document.refresh();
      await settle();
      expect(rig.document.error.value, isNull);
      expect(rig.time.waiting, hasLength(1), reason: 'following again');
    });

    test(
      'is not a round: the slices are told only when the jobs changed',
      () async {
        final ImportRig rig = ImportRig();
        await settle();
        await rig.startImport();
        final int told = rig.jobs.count;
        await rig.time.pass();
        await rig.time.pass();
        expect(
          rig.jobs.count,
          told,
          reason: 'the engine answered the same listing',
        );
        expect(rig.history.count, 1);
        expect(rig.project.count, 1);
      },
    );
  });

  group('an export, started through the document', () {
    late Harness h;
    late Calls told;
    late DocumentSlice<JobsState> jobs;

    setUp(() async {
      h = Harness();
      jobs = h.document.jobs;
      told = Calls(jobs);
      await settle();
    });

    /// What the export of a small composition is asked with.
    const Map<String, Object?> request = <String, Object?>{
      'comp': 1,
      'format': 'png',
      'output': 'out.png',
    };

    /// Starts the export [request] holds through [engine], to [output] when one is named.
    Future<EngineJob> startExport(
      EffectsEngine engine, {
      String output = 'out.png',
    }) => engine.export(
      comp: const ItemReference.id(1),
      output: output,
      format: RenderQueueAddFormat.png,
    );

    StandInJob jobOf(int index) => h.transport.life.jobs[index];

    test('is shown from its start, through each report of its progress, to '
        'its end, and the document reads again when it ends', () async {
      expect(jobs.value!.exports, isEmpty);
      final int roundsBefore = h.transport.lines.length;
      final EngineJob job = await startExport(h.document.engine);
      await settle();
      expect(job, same(jobOf(0)));
      expect(jobOf(0).method, 'export');
      expect(jsonDecode(jsonEncode(jobOf(0).params)), request);
      expect(
        h.transport.lines.length,
        roundsBefore + 1,
        reason: 'the call that starts it asks for a round, as every call does',
      );
      expect(jobs.value!.exports, <ExportState>[
        ExportState(id: job.id, phase: ExportPhase.running),
      ]);
      expect(jobs.value!.isBusy, isTrue);
      expect(h.transport.life.shutDowns, 0);

      final int lines = h.transport.lines.length;
      jobOf(0).report(0, 30);
      jobOf(0).report(12, 30, secondsLeft: 1.5);
      expect(
        jobs.value!.exports.single,
        ExportState(
          id: job.id,
          phase: ExportPhase.running,
          progress: const Progress(done: 12, total: 30, secondsLeft: 1.5),
        ),
      );
      expect(
        h.transport.lines,
        hasLength(lines),
        reason: 'a report asks for no round: the engine pushes it',
      );

      // The history shows the export's own step once it ended, and no read can see it earlier.
      h.engine.history(
        withStepOnTop(
          recorded('facts.fields.3.history'),
          id: 'sexported',
          label: 'Add to Render Queue',
        ),
      );
      final Calls history = Calls(h.document.history);
      await settle();
      final HistoryState before = h.document.history.value!;
      expect(before.currentStep.label, isNot('Add to Render Queue'));
      final int beforeEnd = h.transport.lines.length;
      jobOf(0).report(30, 30);
      jobOf(0).finish(<String, Object?>{'frames': 30});
      await settle();
      expect(
        h.transport.lines,
        hasLength(beforeEnd + 1),
        reason: 'one more round when the export ends',
      );
      expect(jobs.value!.exports.single.phase, ExportPhase.succeeded);
      expect(
        jobs.value!.exports.single.progress,
        const Progress(done: 30, total: 30),
      );
      expect(jobs.value!.isBusy, isFalse);
      expect(
        h.document.history.value!.currentStep.label,
        'Add to Render Queue',
      );
      expect(history.count, 1);
      expect(told.count, 6);
    });

    test('a cancelled export is shown as cancelled, with the progress it had, '
        'and the document reads again', () async {
      final EngineJob job = await startExport(h.document.engine);
      await settle();
      jobOf(0).report(5, 30);
      final int lines = h.transport.lines.length;
      await job.cancel();
      await settle();
      expect(jobOf(0).cancels, 1);
      expect(
        jobs.value!.exports.single,
        ExportState(
          id: job.id,
          phase: ExportPhase.cancelled,
          progress: const Progress(done: 5, total: 30),
        ),
      );
      expect(h.transport.lines, hasLength(lines + 1));
      await expectLater(
        job.result,
        throwsA(isA<CancelledException>()),
        reason: 'the app has the job\'s own answer too',
      );
    });

    test('an export the engine fails is shown as failed, in the failure\'s '
        'words', () async {
      await startExport(h.document.engine);
      await settle();
      jobOf(0).fail(const IoException('out.png', message: 'the disk is full'));
      await settle();
      final ExportState export = jobs.value!.exports.single;
      expect(export.phase, ExportPhase.failed);
      expect(export.failure, 'the disk is full');
      expect(export.isRunning, isFalse);
    });

    test('an export that fails with what is no CraftException is shown as '
        'failed, in words that say what it was', () async {
      await startExport(h.document.engine);
      await settle();
      jobOf(0).fail(StateError('boom'));
      await settle();
      final ExportState export = jobs.value!.exports.single;
      expect(export.phase, ExportPhase.failed);
      expect(
        export.failure,
        'an export failed with StateError, which is no CraftException: '
        'Bad state: boom',
      );
    });

    test('one the engine refuses to start is a job whose result fails, and '
        'is shown as failed', () async {
      h.transport.failure = const NotFoundException(
        'no composition 9',
        message: 'no composition 9',
      );
      final EngineJob job = await startExport(h.document.engine);
      await settle();
      h.transport.failure = null;
      await expectLater(job.result, throwsA(isA<NotFoundException>()));
      expect(jobs.value!.exports.single.phase, ExportPhase.failed);
      expect(jobs.value!.exports.single.failure, 'no composition 9');
    });

    test('exports run side by side, each by its own job', () async {
      final EngineJob one = await startExport(h.document.engine);
      final EngineJob two = await startExport(
        h.document.engine,
        output: 'two.png',
      );
      await settle();
      jobOf(1).report(3, 10);
      jobOf(0).finish(null);
      await settle();
      expect(jobs.value!.exports, <ExportState>[
        ExportState(id: one.id, phase: ExportPhase.succeeded),
        ExportState(
          id: two.id,
          phase: ExportPhase.running,
          progress: const Progress(done: 3, total: 10),
        ),
      ]);
    });

    test('of two exports running, each shows only its own job\'s reports, '
        'whichever the engine began first', () async {
      final EngineJob one = await startExport(h.document.engine);
      final EngineJob two = await startExport(
        h.document.engine,
        output: 'two.png',
      );
      await settle();
      jobOf(1).report(3, 10);
      await settle();
      expect(jobs.value!.exports, <ExportState>[
        ExportState(id: one.id, phase: ExportPhase.running),
        ExportState(
          id: two.id,
          phase: ExportPhase.running,
          progress: const Progress(done: 3, total: 10),
        ),
      ]);
      jobOf(0).report(1, 20);
      await settle();
      expect(jobs.value!.exports, <ExportState>[
        ExportState(
          id: one.id,
          phase: ExportPhase.running,
          progress: const Progress(done: 1, total: 20),
        ),
        ExportState(
          id: two.id,
          phase: ExportPhase.running,
          progress: const Progress(done: 3, total: 10),
        ),
      ]);
    });

    test('exports run side by side whichever of the two channels crosses '
        "first: the first's answer may be told before the second's first "
        "report, as the engine's answer runs on a line of its own", () async {
      final EngineJob one = await startExport(h.document.engine);
      final EngineJob two = await startExport(
        h.document.engine,
        output: 'two.png',
      );
      await settle();
      jobOf(0).finish(null);
      jobOf(1).report(3, 10);
      await settle();
      expect(jobs.value!.exports, <ExportState>[
        ExportState(id: one.id, phase: ExportPhase.succeeded),
        ExportState(
          id: two.id,
          phase: ExportPhase.running,
          progress: const Progress(done: 3, total: 10),
        ),
      ]);
    });

    test(
      'keeps the last 50 exports that ended, and every one that runs',
      () async {
        // The engine lists its last 50 ended tasks, and a document keeps as many exports.
        expect(JobsState.keptExports, 50);
        final List<int> ids = <int>[];
        for (int index = 0; index < 55; index++) {
          ids.add((await startExport(h.document.engine)).id);
          jobOf(index).finish(null);
          await settle();
          expect(
            jobs.value!.exports,
            hasLength(index < 50 ? index + 1 : 50),
            reason: 'never more ended exports than are kept, export $index',
          );
        }
        final EngineJob running = await startExport(h.document.engine);
        await settle();
        final List<ExportState> exports = jobs.value!.exports;
        expect(exports, hasLength(51));
        expect(exports.map((ExportState export) => export.id).toList(), <int>[
          ...ids.sublist(5),
          running.id,
        ]);
        expect(exports.last.isRunning, isTrue);
      },
    );

    test('a request that is not JSON is refused by its place, and nothing is '
        'started', () async {
      await expectLater(
        h.document.engine.export(
          output: 'out.png',
          extra: <String, Object?>{'start': Object()},
        ),
        throwsA(
          isA<InvalidParamsException>().having(
            (InvalidParamsException e) => e.message,
            'message',
            contains('extra.start'),
          ),
        ),
      );
      expect(h.transport.life.jobs, isEmpty);
      expect(jobs.value!.exports, isEmpty);
    });

    test('the call is counted as one that changes the document, and reaches '
        'the transport as a job, not as a request', () async {
      await startExport(h.document.engine);
      await settle();
      expect(h.transport.requests, isEmpty);
      expect(jobOf(0).method, 'export');
    });

    test('once the document ended, nothing is told: a report and an end that '
        'come after are dropped', () async {
      await startExport(h.document.engine);
      await settle();
      final int count = told.count;
      final int lines = h.transport.lines.length;
      await h.document.dispose();
      jobOf(0).report(1, 2);
      jobOf(0).finish(null);
      await settle();
      expect(told.count, count);
      expect(h.transport.lines, hasLength(lines));
    });

    test('a document over a transport leaves an export to its job when it '
        'ends: the job is not stopped, and runs on to its end', () async {
      final EngineJob job = await startExport(h.document.engine);
      await settle();
      await h.document.dispose();
      expect(jobOf(0).cancels, 0);
      expect(jobOf(0).hasEnded, isFalse);
      jobOf(0).finish(<String, Object?>{'frames': 30});
      expect(await job.result, <String, Object?>{'frames': 30});
    });

    test(
      'a job started through a document that has ended is not followed',
      () async {
        await h.document.dispose();
        final EngineJob job = await startExport(h.document.engine);
        await settle();
        expect(jobs.value!.exports, isEmpty);
        expect((job as StandInJob).isListened, isFalse);
      },
    );

    test('an export that ends, or a document that ends, lets go of the '
        'job\'s progress', () async {
      final EngineJob job = await startExport(h.document.engine);
      expect((job as StandInJob).isListened, isTrue);
      job.finish(null);
      await settle();
      expect(job.isListened, isFalse);
      final EngineJob running = await startExport(h.document.engine);
      expect((running as StandInJob).isListened, isTrue);
      await h.document.dispose();
      expect(running.isListened, isFalse);
    });

    test('an engine with no document starts one as well, and hands the job '
        'over', () async {
      final RecordingTransport transport = RecordingTransport();
      final EngineJob job = await startExport(EffectsEngine(transport));
      expect(job, same(transport.life.jobs.single));
      expect(
        jsonDecode(jsonEncode(transport.life.jobs.single.params)),
        request,
      );
    });
  });
}
