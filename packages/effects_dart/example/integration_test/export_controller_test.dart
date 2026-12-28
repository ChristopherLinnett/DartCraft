// The export controller on a device: a real engine, an export that completes with the finished
// file at its output, one asked to end and told as it ended, holding its output to the contract
// of an ended export, one cancelled as it finishes and told as the engine answered it, what the
// engine refuses, and an engine that ends while it exports. Nothing in this file asks which
// platform it runs on.

import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// A document started in a scratch container, with an export folder inside it, and a controller.
  Future<(EffectsDocument, ExportController, Directory)> rig(
    String name,
  ) async {
    final Directory scratch = Directory.systemTemp.createTempSync(name);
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
    final ExportController exporter = ExportController(document);
    addTearDown(exporter.dispose);
    // The engine writes only inside the container it was started in.
    final Directory out = Directory('$container/out')
      ..createSync(recursive: true);
    return (document, exporter, out);
  }

  /// Completes once [exporter]'s export has reported a frame written, so a cancel or an end asked
  /// after it meets an export that is rendering and not one still waiting — and fails when the
  /// export ended before such a report. What a report counts is one frame counted: it says nothing
  /// of where a cancel asked after it lands against the export's end, and no test below leans
  /// on it having landed before that end.
  Future<void> untilFramesWritten(ExportController exporter) async {
    while ((exporter.status.value.progress?.done ?? 0) == 0) {
      expect(exporter.status.value.isActive, isTrue, reason: 'ended too soon');
      await nextChangeOf(
        exporter.status,
        what: 'the export controller\'s status, told next',
      );
    }
  }

  boundedTest(
    'an export completes through the controller: it was starting, then '
    'running with progress, and ends done with the finished file',
    () async {
      final (
        EffectsDocument document,
        ExportController exporter,
        Directory out,
      ) = await rig(
        'export-done-',
      );
      final ItemReference comp = await makeSolidComposition(document.engine, 4);
      final List<ExportStage> stages = <ExportStage>[];
      final List<Progress> reports = <Progress>[];
      exporter.status.addListener(() {
        final ExportStatus status = exporter.status.value;
        if (stages.isEmpty || stages.last != status.stage) {
          stages.add(status.stage);
        }
        if (status.progress != null) reports.add(status.progress!);
      });
      final File movie = File('${out.path}/card.mp4');

      final ExportStatus ended = await answered(
        exporter.start(
          comp: comp,
          output: movie.path,
          format: RenderQueueAddFormat.h264,
        ),
        'the movie export, run to its end',
      );

      expect(ended.stage, ExportStage.done);
      expect(ended.failure, isNull);
      expect(ended.result, isA<Map<Object?, Object?>>());
      expect(stages, <ExportStage>[
        ExportStage.starting,
        ExportStage.running,
        ExportStage.done,
      ]);
      expect(reports, isNotEmpty, reason: 'the engine pushed progress');
      expect(movie.existsSync(), isTrue);
      expect(movie.lengthSync(), greaterThan(1000));
    },
    timeout: testLimit,
  );

  boundedTest(
    'a cancel ends the export as it was answered, and the output holds '
    'nothing, or the finished file of one that ended done',
    () async {
      final (
        EffectsDocument document,
        ExportController exporter,
        Directory out,
      ) = await rig(
        'export-cancel-',
      );
      final ItemReference comp = await makeSolidComposition(
        document.engine,
        60,
      );
      final File movie = File('${out.path}/stopped.mp4');
      // Its answer is handled from its making: an end that fails before the wait for it below is
      // no uncaught error, and that wait, whose bound starts once the cancel is asked, still
      // receives it.
      final Future<ExportStatus> ended = exporter.start(
        comp: comp,
        output: movie.path,
        format: RenderQueueAddFormat.h264,
      )..ignore();
      await untilFramesWritten(exporter);

      await answered(exporter.cancel(), 'the cancellation');
      final ExportStatus status = await answered(
        ended,
        'the cancelled export\'s end',
      );

      // The controller answers the end it was given — done, or cancelled, whichever moment the
      // ask's arrival met, as the docs of EffectsEngine.export say — and the helper holds the
      // output to what that ending leaves, reading a standing movie back through the engine.
      expect(
        status.stage,
        anyOf(ExportStage.done, ExportStage.cancelled),
        reason: 'the engine neither refused nor failed this export',
      );
      expect(status.failure, isNull);
      expect(status.output, movie.path);
      await expectEndedExport(
        out: out,
        name: 'stopped.mp4',
        endedDone: status.stage == ExportStage.done,
        movie: (
          engine: document.engine,
          width: 640,
          height: 360,
          frames: framesOf(60),
        ),
      );
    },
    timeout: testLimit,
  );

  boundedTest('an export cancelled as it finishes is told as the engine answered it: '
      'either ending may come, and a done one leaves its finished file, a '
      'cancelled one nothing', () async {
    final (EffectsDocument document, ExportController exporter, Directory out) =
        await rig('export-last-');
    final ItemReference comp = await makeSolidComposition(document.engine, 4);
    // Where an ask meets the end of an export that finishes while the ask is on its way is no
    // moment a test can place without racing a clock, and the bridge gives every caller the one
    // answer the engine's call ended with. So each round holds what is true of either answer and
    // says no more than that: done or cancelled, never refused nor failed, and the output held
    // to the contract the docs of EffectsEngine.export say; either ending may come in any round.
    for (int round = 1; round <= 4; round++) {
      final File movie = File('${out.path}/last$round.mp4');
      // Handled from its making, and waited for once the cancel is asked, as above.
      final Future<ExportStatus> ended = exporter.start(
        comp: comp,
        output: movie.path,
        format: RenderQueueAddFormat.h264,
      )..ignore();
      // The last thing a listener can be given before the end: the first report that counts the
      // engine's own total done. The answer may have arrived already, which is the same race.
      while (true) {
        final ExportStatus shown = exporter.status.value;
        final Progress? progress = shown.progress;
        if (!shown.isActive ||
            (progress != null &&
                progress.total > 0 &&
                progress.done == progress.total)) {
          break;
        }
        await nextChangeOf(
          exporter.status,
          what: 'the export controller\'s status',
        );
      }
      await answered(exporter.cancel(), 'the cancellation');
      final ExportStatus answer = await answered(
        ended,
        'the export cancelled at its last report',
      );
      final bool toldDone = answer.stage == ExportStage.done;
      expect(
        toldDone || answer.stage == ExportStage.cancelled,
        isTrue,
        reason:
            'round $round: the engine neither refused nor failed this export, '
            'and it ended ${answer.stage}: ${answer.failure}',
      );
      expect(
        answer.output,
        movie.path,
        reason: 'round $round: the status names the output it was asked for',
      );
      // What stands at the output of either ending is what the contract leaves — none of the
      // export, or its whole finished movie — and a movie that stands is read back through the
      // engine, so a part of one fails by name.
      await expectEndedExport(
        out: out,
        name: 'last$round.mp4',
        endedDone: toldDone,
        movie: (
          engine: document.engine,
          width: 640,
          height: 360,
          frames: framesOf(4),
        ),
      );
    }
  }, timeout: testLimit);

  boundedTest(
    'an export the engine refuses is answered as failed, with its typed '
    'failure, and leaves no file; the file of the export before it '
    'stays',
    () async {
      final (
        EffectsDocument document,
        ExportController exporter,
        Directory out,
      ) = await rig(
        'export-refused-',
      );
      final ItemReference comp = await makeSolidComposition(document.engine, 1);
      Future<ExportStatus> export(
        String output, {
        ItemReference? of,
        Map<String, Object?> extra = const <String, Object?>{},
      }) => answered(
        exporter.start(
          comp: of ?? comp,
          output: output,
          format: RenderQueueAddFormat.h264,
          extra: extra,
        ),
        'an export asked of the controller',
      );

      final ExportStatus done = await export('${out.path}/done.mp4');
      expect(done.stage, ExportStage.done);
      final int written = File('${out.path}/done.mp4').lengthSync();

      final ExportStatus noComposition = await export(
        '${out.path}/none.mp4',
        of: const ItemReference.number(987654),
      );
      expect(noComposition.stage, ExportStage.failed);
      expect(noComposition.failure, isA<NotFoundException>());

      final Directory outside = Directory('${out.parent.parent.path}/outside')
        ..createSync();
      final ExportStatus unwritable = await export('${outside.path}/movie.mp4');
      expect(unwritable.stage, ExportStage.failed);
      expect(unwritable.failure, isA<IoException>());
      expect(filesStarting(outside, ''), isEmpty);

      final ExportStatus noJson = await export(
        '${out.path}/bad.mp4',
        extra: <String, Object?>{'bad': Object()},
      );
      expect(noJson.stage, ExportStage.failed);
      expect(noJson.failure, isA<InvalidParamsException>());
      expect(noJson.jobId, isNull);

      expect(filesStarting(out, ''), <String>['done.mp4']);
      expect(File('${out.path}/done.mp4').lengthSync(), written);
    },
    timeout: testLimit,
  );

  boundedTest('an engine that ends while it exports ends the export as it was '
      'answered, with the finished file of a done one and nothing of a '
      'cancelled one, and an export asked of it afterwards is answered as '
      'failed', () async {
    final (EffectsDocument document, ExportController exporter, Directory out) =
        await rig('export-ended-');
    final ItemReference comp = await makeSolidComposition(document.engine, 60);
    // Handled from its making, and waited for only once the document has ended: the end it
    // waits for is the one the document's end makes, so its bound starts after that end and
    // never covers it.
    final Future<ExportStatus> ended = exporter.start(
      comp: comp,
      output: '${out.path}/ended.mp4',
      format: RenderQueueAddFormat.h264,
    )..ignore();
    await untilFramesWritten(exporter);

    await answered(
      document.dispose(),
      'the end of the document under a running export',
    );
    // The end of the engine meets the export's call, and the export ends as it was answered —
    // which of the two endings that is, and what each leaves at the output, the docs of
    // EffectsEngine.export say; the helper holds the output to that contract.
    final ExportStatus answer = await answered(
      ended,
      'the export its document ended under',
    );
    expect(
      answer.stage,
      anyOf(ExportStage.done, ExportStage.cancelled),
      reason: 'the engine neither refused nor failed this export',
    );
    // The export's own engine is ended; a fresh one over the same folders reads whatever
    // stands at the output, as any app could.
    final EffectsEngine reader = await made(
      EffectsEngine.start(
        folders: foldersIn(out.parent.path),
        gpu: GpuChoice.cpuOnly,
      ),
      'the started engine',
      end: (held) => held.shutDown(),
    );
    await expectEndedExport(
      out: out,
      name: 'ended.mp4',
      endedDone: answer.stage == ExportStage.done,
      movie: (engine: reader, width: 640, height: 360, frames: framesOf(60)),
    );

    final ExportStatus after = await answered(
      exporter.start(
        comp: comp,
        output: '${out.path}/after.mp4',
        format: RenderQueueAddFormat.h264,
      ),
      'the export asked after its document ended',
    );
    expect(after.stage, ExportStage.failed);
    expect(
      after.failure,
      isA<InternalErrorException>().having(
        (InternalErrorException e) => e.message,
        'message',
        startsWith('not-started'),
      ),
    );
    // The refused export never started, so it wrote nothing of its own; whatever the export
    // before it left at its own name is its own, and asked of nothing here.
    expect(filesStarting(out, 'after'), isEmpty);
  }, timeout: testLimit);
}
