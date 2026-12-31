// An export started through `BackgroundExport` on a device, over a real engine: it completes with
// the finished files, and one asked to end ends as it was answered, with the finished frames where
// that is done and nothing where it is cancelled. Where the platform has the example's foreground
// service the export runs under it, and a service that is ended before Android has brought it to the
// foreground ends with the app running on; that the export outlives the app's foreground, that
// Cancel in the notification stops it, and that the service ends with the export, are what
// `tool/run_background_export.dart` proves, which needs the app sent to the background and the
// notification tapped. Nothing in this file asks which platform it runs on.

import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/export/background_export.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<(EffectsDocument, Directory)> started(
    String prefix,
    int seconds,
  ) async {
    final Directory scratch = Directory.systemTemp.createTempSync(prefix);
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
    await makeSolidComposition(document.engine, seconds);
    return (document, out);
  }

  boundedTest(
    'an export started through the background export finishes with every '
    'frame written, and reported its progress',
    () async {
      const int seconds = 4;
      final (EffectsDocument document, Directory out) = await started(
        'background-',
        seconds,
      );
      final List<Progress> reports = <Progress>[];
      final BackgroundExport export = await answered(
        BackgroundExport.start((bool systemHeld) async {
          final EngineJob job = await answered(
            document.engine.export(
              output: '${out.path}/shot.png',
              format: RenderQueueAddFormat.png,
              systemHeld: systemHeld,
            ),
            'the started export',
          );
          job.progress.listen(reports.add);
          return job;
        }),
        'the background export: its service\'s start, then the started export '
        'asked inside it',
      );
      await answered(export.result, 'the export at its own end');
      await expectEndedExport(
        out: out,
        name: 'shot.png',
        endedDone: true,
        pngFrames: framesOf(seconds),
      );
      expect(reports, isNotEmpty);
    },
    timeout: testLimit,
  );

  boundedTest(
    'a background export asked to end ends as it was answered, and holds '
    'its output to nothing or the finished sequence',
    () async {
      final (EffectsDocument document, Directory out) = await started(
        'background-cancel-',
        40,
      );
      final BackgroundExport export = await answered(
        BackgroundExport.start(
          (bool systemHeld) => answered(
            document.engine.export(
              output: '${out.path}/stopped.png',
              format: RenderQueueAddFormat.png,
              systemHeld: systemHeld,
            ),
            'the export of the sequence that is to be stopped',
          ),
        ),
        'the background export: its service\'s start, then the export of the '
        'sequence that is to be stopped, asked inside it',
      );
      // The first report that counts a frame written, so the cancel below meets a rendering
      // export. A report says one frame counted, nothing of where the cancel lands against the
      // export's end, and what follows holds either way it lands: the relay's own being told a
      // cancel, over an engine whose job ends only when the test lets it, is the example's Dart
      // unit tests that hold it, not this device run.
      await answered(
        export.job.progress.firstWhere((Progress report) => report.done > 0),
        'the first report of a frame written',
      );
      await answered(export.job.cancel(), 'the cancellation');
      await expectEndedExport(
        out: out,
        name: 'stopped.png',
        endedDone: await endsDone(export.result),
        pngFrames: framesOf(40),
      );
    },
    timeout: testLimit,
  );

  boundedTest(
    'an export started held by a task of the system, and told as it runs that '
    'none holds it and that one does again, writes every frame, and a word '
    'after its end is answered',
    () async {
      // Long enough to be met while it renders, twice.
      const int seconds = 40;
      final (EffectsDocument document, Directory out) = await started(
        'held-',
        seconds,
      );
      final EngineJob job = await answered(
        document.engine.export(
          output: '${out.path}/held.png',
          format: RenderQueueAddFormat.png,
          systemHeld: true,
        ),
        'the started export',
      );
      Future<void> rendering(String when) => answered(
        job.progress.firstWhere((Progress report) => report.done > 0),
        'a report of a frame written $when',
      );
      await rendering('before either word');
      await answered(
        job.systemHeldNoLonger(),
        'the word that the hold is gone',
      );
      await answered(job.systemHeld(), 'the word that a task holds it again');
      await rendering('after both');
      await answered(job.result, 'the export at its own end');
      await answered(job.systemHeldNoLonger(), 'the word of an ended export');
      await expectEndedExport(
        out: out,
        name: 'held.png',
        endedDone: true,
        pngFrames: framesOf(seconds),
      );
    },
    timeout: testLimit,
  );

  // Android ends the process of an app that stops a foreground service it has asked for and not yet
  // brought to the foreground, so a fault here ends the run itself, at the latest when the next
  // export starts.
  boundedTest(
    'a service whose end is asked for while it starts ends, and the app '
    'runs on',
    () async {
      /// Asks the service for [method], naming the export by [token] — a start and its finish name
      /// the same, so an end asked while its service starts is still its own — and which a platform
      /// that has no service does not have either.
      Future<void> ask(String method, int token) async {
        try {
          await answered(
            exportServiceChannel.invokeMethod<void>(method, <String, int>{
              'token': token,
            }),
            'the service\'s answer to $method of the export $token',
          );
        } on MissingPluginException {
          // Nothing to start, and nothing to end.
        }
      }

      for (int round = 0; round < 5; round++) {
        await Future.wait(<Future<void>>[
          ask('start', round),
          ask('finish', round),
        ]);
        await spend(
          const Duration(milliseconds: 500),
          'the end and the next start to cross, however they arrive',
        );
      }
      // A start after an end that waits is a start of its own, and takes the end back.
      await Future.wait(<Future<void>>[
        ask('start', 5),
        ask('finish', 5),
        ask('start', 6),
      ]);
      await ask('finish', 6);
      final (EffectsDocument document, Directory out) = await started(
        'background-after-',
        1,
      );
      final BackgroundExport export = await answered(
        BackgroundExport.start(
          (bool systemHeld) => answered(
            document.engine.export(
              output: '${out.path}/after.png',
              format: RenderQueueAddFormat.png,
              systemHeld: systemHeld,
            ),
            'the export asked after the ended one',
          ),
        ),
        'the background export: its service\'s start, then the export asked '
        'after the ended one, asked inside it',
      );
      await answered(export.result, 'the export at its own end');
      expect(filesStarting(out, 'after_'), hasLength(framesOf(1)));
    },
    timeout: testLimit,
  );
}
