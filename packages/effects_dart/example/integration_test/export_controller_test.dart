// The export controller on a device: a real engine, an export that completes with the finished
// file at its output, one that is cancelled and leaves no file, one cancelled as it finishes and
// told as the engine answered it, what the engine refuses, and an engine that ends while it
// exports. Nothing in this file asks which platform it runs on.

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
    final EffectsDocument document = await EffectsDocument.start(
      folders: foldersIn(container),
      gpu: GpuChoice.cpuOnly,
    );
    addTearDown(document.dispose);
    final ExportController exporter = ExportController(document);
    addTearDown(exporter.dispose);
    // The engine writes only inside the container it was started in.
    final Directory out = Directory('$container/out')
      ..createSync(recursive: true);
    return (document, exporter, out);
  }

  /// Completes once [exporter]'s export has reported frames written, the one report that says its
  /// render is under way, and fails when the export ended before one.
  Future<void> untilFramesWritten(ExportController exporter) async {
    while ((exporter.status.value.progress?.done ?? 0) == 0) {
      expect(exporter.status.value.isActive, isTrue, reason: 'ended too soon');
      await nextChangeOf(exporter.status);
    }
  }

  test('an export completes through the controller: it was starting, then '
      'running with progress, and ends done with the finished file', () async {
    final (EffectsDocument document, ExportController exporter, Directory out) =
        await rig('export-done-');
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

    final ExportStatus ended = await exporter
        .start(
          comp: comp,
          output: movie.path,
          format: RenderQueueAddFormat.h264,
        )
        .timeout(patience);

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
  });

  test('a cancel leaves no file at the output, and the export ends '
      'cancelled', () async {
    final (EffectsDocument document, ExportController exporter, Directory out) =
        await rig('export-cancel-');
    final ItemReference comp = await makeSolidComposition(document.engine, 60);
    final File movie = File('${out.path}/stopped.mp4');
    final Future<ExportStatus> ended = exporter.start(
      comp: comp,
      output: movie.path,
      format: RenderQueueAddFormat.h264,
    );
    await untilFramesWritten(exporter);

    await exporter.cancel();
    final ExportStatus status = await ended.timeout(patience);

    expect(status.stage, ExportStage.cancelled);
    expect(status.failure, isNull);
    expect(
      filesStarting(out, 'stopped'),
      isEmpty,
      reason:
          'the engine read this cancel while it had work left, and its '
          'wind-down removes what the export had written',
    );
  });

  test('an export cancelled as it finishes is told as the engine answered it: '
      'either ending may come, and a done one leaves its finished file, a '
      'cancelled one what the engine left', () async {
    final (EffectsDocument document, ExportController exporter, Directory out) =
        await rig('export-last-');
    final ItemReference comp = await makeSolidComposition(document.engine, 4);
    // Where a cancel asked as the export writes its last frames lands against that export's end
    // is no moment a test can place without racing a clock: the export ends while the ask is on
    // its way, and the bridge gives every caller the one answer the engine's call ended with.
    // So each round holds what is true of either answer, and says no more than that: the export
    // ends done or cancelled, never refused nor failed; an export told done keeps its finished
    // file at the output; what an export told cancelled left at the output is the engine's own
    // — no file where its wind-down read the cancel, its finished file where the answer had
    // settled on its way before the cancel was read — and nothing here adds to it nor takes
    // from it; either ending may come in any round.
    for (int round = 1; round <= 4; round++) {
      final File movie = File('${out.path}/last$round.mp4');
      final Future<ExportStatus> ended = exporter.start(
        comp: comp,
        output: movie.path,
        format: RenderQueueAddFormat.h264,
      );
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
        await nextChangeOf(exporter.status);
      }
      await exporter.cancel();
      final ExportStatus answer = await ended.timeout(patience);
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
      if (toldDone) {
        expect(
          movie.existsSync(),
          isTrue,
          reason:
              'round $round: told done, its finished file stands at the output',
        );
      }
      // What stands at the output of a round told cancelled is what the engine left, whatever
      // way its own race fell; the controller deletes nothing, and claims nothing beyond the
      // end it was told.
    }
  });

  test('an export the engine refuses is answered as failed, with its typed '
      'failure, and leaves no file; the file of the export before it '
      'stays', () async {
    final (EffectsDocument document, ExportController exporter, Directory out) =
        await rig('export-refused-');
    final ItemReference comp = await makeSolidComposition(document.engine, 1);
    Future<ExportStatus> export(
      String output, {
      ItemReference? of,
      Map<String, Object?> extra = const <String, Object?>{},
    }) => exporter
        .start(
          comp: of ?? comp,
          output: output,
          format: RenderQueueAddFormat.h264,
          extra: extra,
        )
        .timeout(patience);

    final ExportStatus done = await export('${out.path}/done.mp4');
    expect(done.stage, ExportStage.done);
    final int written = File('${out.path}/done.mp4').lengthSync();

    final ExportStatus noComposition = await export(
      '${out.path}/none.mp4',
      of: const ItemReference.id(987654),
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
  });

  test('an engine that ends while it exports ends the export as cancelled, '
      'with no file left, and an export asked of it afterwards is answered as '
      'failed', () async {
    final (EffectsDocument document, ExportController exporter, Directory out) =
        await rig('export-ended-');
    final ItemReference comp = await makeSolidComposition(document.engine, 60);
    Future<ExportStatus> export(String name) => exporter
        .start(
          comp: comp,
          output: '${out.path}/$name.mp4',
          format: RenderQueueAddFormat.h264,
        )
        .timeout(patience);
    final Future<ExportStatus> ended = export('ended');
    await untilFramesWritten(exporter);

    await document.dispose().timeout(patience);
    expect((await ended).stage, ExportStage.cancelled);
    expect(filesStarting(out, ''), isEmpty);

    final ExportStatus after = await export('after');
    expect(after.stage, ExportStage.failed);
    expect(
      after.failure,
      isA<InternalErrorException>().having(
        (InternalErrorException e) => e.message,
        'message',
        startsWith('not-started'),
      ),
    );
    expect(filesStarting(out, ''), isEmpty);
  });
}
