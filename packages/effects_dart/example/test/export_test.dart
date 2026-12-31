// The editor's Export part with no device: its pane over an engine that stands in for one, handed
// a gallery of the test's own the way the app hands it the device's. What the pane offers, how it
// ends, which file the editor keeps and which it removes, and what the engine's own answer of its
// formats is given as — all of it is held here; `integration_test/export_test.dart` runs the same
// story over a real engine and the real gallery.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/common/project_session.dart';
import 'package:effects_dart_example/editor/export/export_pane.dart';
import 'package:effects_dart_example/editor/export/export_runs.dart';
import 'package:effects_dart_example/editor/common/gallery.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/engine_life.dart';
import 'export_service.dart';
import 'stand_in_engine.dart';

/// One line of what the engine's `renderQueue.formats` can answer.
Map<String, Object?> engineFormat(
  String id,
  String label,
  String extension, {
  bool available = true,
  bool sequence = false,
  bool video = true,
}) => <String, Object?>{
  'id': id,
  'label': label,
  'extension': extension,
  'available': available,
  'sequence': sequence,
  'video': video,
};

final Map<String, Object?> twoMovies = <String, Object?>{
  'formats': <Object?>[
    engineFormat('H264', 'H.264 (MP4)', 'mp4'),
    engineFormat('Hevc', 'HEVC (MP4)', 'mp4'),
  ],
};

/// One pixel of a PNG, whole in its own bytes: what a gallery hands as a movie's first frame in
/// a test needs to be nothing more than a picture the pane can stand on.
const String onePixelPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

/// What a gallery of a test ends with when it does not answer at all, in whatever shape it came:
/// not an Exception, because a gallery's own code is whatever its author wrote, and the example
/// is told everything that keeps a movie out, in whatever it is wrapped.
class OddFailure extends Error {
  OddFailure(this.words);

  final String words;

  @override
  String toString() => words;
}

/// The gallery the tests hand the pane, as the app hands it the device's own: what it was asked to
/// add, in the order of the asking; what the next asking answers with, when the gallery refuses;
/// the frame it reads off a movie, when it reads any; and a standing of a moment every asking must
/// wait for, when the test holds the answer back.
final class GalleryOfTheTest implements Gallery {
  /// The movies it was asked to add, in order.
  final List<File> asks = <File>[];

  /// What the next asking is answered with, when the gallery refuses it.
  GalleryRefusal? refusal;

  /// What the next asking fails with, when the gallery comes apart in some other shape.
  Error? odd;

  /// The frame bytes read off a movie, when the gallery reads one.
  Uint8List? frame;

  /// When given, every asking waits for it before the gallery answers.
  Completer<void>? held;

  @override
  Future<Uint8List?> addMovie(File movie) async {
    asks.add(movie);
    if (refusal != null) throw refusal!;
    if (odd != null) throw odd!;
    if (held != null) await held!.future;
    return frame;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory projects;
  late ProjectStore store;
  late StandInEngine engine;
  late ProjectSession session;
  late ExportRuns runs;

  /// The gallery handed to every pane and every run of every test, asked as the real one is.
  final GalleryOfTheTest gallery = GalleryOfTheTest();

  /// What the export service answers its `start` with, when the system refuses one.
  PlatformException? serviceRefusal;

  /// The name of the export the service was last asked to start for.
  int? serviceToken;

  /// What the export service's `start` waits for before it answers, when set.
  Future<void>? serviceStartsWhen;

  /// Where the engine's job writes its movie: the example's temporary file, which the stand-in
  /// engine does not write itself, so every test that ends a job lays the file down first, as an
  /// engine would have while the job was still the engine's to hold.
  File movieOfTheJob() {
    final StandInJob job = engine.life.jobs.last;
    return File(job.params['output']! as String);
  }

  Future<void> open(
    WidgetTester tester, {
    Map<String, Object?>? formats,
    CraftException? recoveryFault,
    Size size = const Size(360, 640),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ProjectFolder folder =
        await tester.runAsync(() => store.create('Movie Night')) ??
        (throw StateError('the project never came'));
    // The generated facade runs every command of the engine through one `exec` line.
    engine = StandInEngine(
      (String method, Map<String, Object?> params) => switch (method) {
        'exec' => switch (params['command']! as String) {
          EngineCommandIds.renderQueueFormats => formats ?? twoMovies,
          _ => null,
        },
        _ => null,
      },
    );
    engine.recoveryFault = recoveryFault;
    session = (await tester.runAsync(
      () => ProjectSession.begin(folder, () async => EffectsDocument(engine)),
    ))!;
    runs = ExportRuns.of(session, gallery);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExportPane(session: session, gallery: gallery),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    gallery.asks.clear();
    gallery.refusal = null;
    gallery.odd = null;
    gallery.frame = null;
    gallery.held = null;
    serviceRefusal = null;
    serviceStartsWhen = null;
    // Widget tests stand on Android's word for their platform, so every export here runs under
    // the example's own service exactly as it does on a phone, over the mocked channel below.
    // One export runs under that service at a time, so every test ends the export it starts.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('effects_dart_example/export_service'),
          (MethodCall call) {
            if (call.method == 'start' && serviceRefusal != null) {
              throw serviceRefusal!;
            }
            if (call.method == 'start') {
              serviceToken = (call.arguments as Map)['token'] as int;
              return serviceStartsWhen;
            }
            return null;
          },
        );
    root = Directory.systemTemp.createTempSync('export-');
    projects = Directory('${root.path}/projects')..createSync();
    store = ProjectStore(projects);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('effects_dart_example/export_service'),
          null,
        );
    root.deleteSync(recursive: true);
  });

  /// Room for the export's real work — making its folder, the codec of a frame, the channel's
  /// answer — to have been taken in. The test clock stands still while it runs, so a `pumpAndSettle`
  /// of an export in flight would never end: what settles here is the real clock's doing.
  Future<void> settleWork(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump();
    // The clock moves too, so whatever the service has scheduled between its calls gets its
    // turn before the test asks anything of it again.
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> startExport(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Export'));
    await settleWork(tester);
  }

  void layDownTheMovie() => movieOfTheJob()
    ..createSync(recursive: true)
    ..writeAsStringSync('movie');

  testWidgets(
    'the pane shows the formats the engine lists, in the engine’s own words',
    (WidgetTester tester) async {
      await open(tester);
      // The chosen format stands open on the pane; the others wait inside the dropdown.
      expect(find.text('H.264 (MP4)'), findsOne);
      await tester.tap(find.byType(DropdownButton<ExportFormat>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('H.264 (MP4)'), findsNWidgets(2));
      expect(find.text('HEVC (MP4)'), findsOne);
      await tester.tap(find.text('HEVC (MP4)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets(
    'a format the engine says is not there, and one that is no single movie, '
    'are not offered',
    (WidgetTester tester) async {
      await open(
        tester,
        formats: <String, Object?>{
          'formats': <Object?>[
            engineFormat('H264', 'H.264 (MP4)', 'mp4'),
            engineFormat('Hevc', 'HEVC (MP4)', 'mp4', available: false),
            engineFormat('PngSequence', 'PNG Sequence', 'png', sequence: true),
            engineFormat('Aiff', 'AIFF Sound', 'aiff', video: false),
          ],
        },
      );
      await tester.tap(find.byType(DropdownButton<ExportFormat>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // The one format shows twice: on the button and in the open list. The refused and the
      // unsuitable never show at all.
      expect(find.text('H.264 (MP4)'), findsNWidgets(2));
      expect(find.text('HEVC (MP4)'), findsNothing);
      expect(find.text('PNG Sequence'), findsNothing);
      expect(find.text('AIFF Sound'), findsNothing);
      await tester.tap(find.text('H.264 (MP4)').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets(
    'an engine that will not list its formats says so, and no export is '
    'offered over the fault',
    (WidgetTester tester) async {
      await open(tester, formats: <String, Object?>{'nothing': 'of the kind'});
      expect(
        find.textContaining('The engine answered its formats oddly'),
        findsOne,
      );
      // No format is chosen, so there is no export button beside a format to press.
      expect(find.widgetWithText(FilledButton, 'Export'), findsNothing);
    },
  );

  testWidgets(
    'an export that finishes saves the movie to the gallery and its own '
    'temporary file is gone after it',
    (WidgetTester tester) async {
      await open(tester);
      await startExport(tester);
      expect(engine.life.jobs, hasLength(1));
      expect(engine.life.jobs.single.method, 'export');
      expect(
        (engine.life.jobs.single.params['format']! as RenderQueueAddFormat)
            .word,
        'H264',
      );
      expect(
        movieOfTheJob().path,
        startsWith('${session.folder.directory.path}/export/Movie Night-'),
      );
      layDownTheMovie();
      engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
      await tester.pumpAndSettle();
      expect(find.textContaining('The movie is in the gallery'), findsOne);
      expect(gallery.asks, hasLength(1));
      expect(gallery.asks.single.path, movieOfTheJob().path);
      expect(movieOfTheJob().existsSync(), isFalse);
    },
  );

  testWidgets(
    'the export runs through the platform’s recipe: the engine call the '
    'pane made is the job the service follows',
    (WidgetTester tester) async {
      await open(tester);
      await startExport(tester);
      final StandInJob job = engine.life.jobs.last;
      job.report(2, 10);
      await tester.pump();
      expect(find.text('Rendering 2 of 10'), findsOne);
      expect(find.text('Cancel'), findsOne);
      // The test ends its own export: the platform's service holds one at a time, and it is
      // freed only when the export it holds has ended.
      job.finish(const <String, Object?>{'ok': true});
      await settleWork(tester);
    },
  );

  testWidgets(
    'a task the system takes back is the export’s it was given for: one started '
    'before the cancel has answered keeps its own',
    (WidgetTester tester) async {
      await open(tester);
      await startExport(tester);
      final StandInJob first = engine.life.jobs.last;
      final Completer<void> answer = Completer<void>();
      first.cancelAnswersWhen = answer.future;
      unawaited(serviceCalls('cancel', token: serviceToken));
      await settleWork(tester);
      expect(first.cancels, 1);
      expect(find.text('The export was stopped.'), findsOne);

      await startExport(tester);
      final StandInJob second = engine.life.jobs.last;
      expect(second.startedHeld, isTrue);
      // Nothing of the first is told while its cancel waits: the word comes
      // with the answer, which is what keeps it behind the second's start.
      expect(first.heldWords, isEmpty);
      answer.complete();
      await settleWork(tester);
      // Ended before anything is judged: one export runs under the service at a time, over the tests too.
      second.finish(const <String, Object?>{'ok': true});
      await settleWork(tester);
      expect(second.heldWords, isEmpty);
      expect(first.heldWords, <bool>[false]);
    },
  );

  testWidgets(
    'an export the engine would not start is told in its words, to the offer '
    'that asked for it too, and the next one starts',
    (WidgetTester tester) async {
      await open(tester);
      engine.life.startsWhen = Future<void>.error(
        const InternalErrorException('no job', message: 'no job was to be had'),
      )..ignore();
      final Completer<void> started = Completer<void>();
      final Future<void> told = expectLater(
        started.future,
        throwsA(isA<ExportRefusedToStart>()),
      );
      unawaited(runs.export(runs.formats.value!.first, started: started));
      await settleWork(tester);
      await told;
      expect(
        find.text('The export was not started: no job was to be had'),
        findsOne,
      );
      expect(engine.life.jobs, isEmpty);

      engine.life.startsWhen = null;
      await startExport(tester);
      expect(engine.life.jobs, hasLength(1));
      engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
      await settleWork(tester);
    },
  );

  testWidgets(
    'a project that closes while the service is starting exports nothing, and '
    'says so',
    (WidgetTester tester) async {
      await open(tester);
      final Completer<void> starts = Completer<void>();
      serviceStartsWhen = starts.future;
      final Future<void> asked = runs.export(runs.formats.value!.first);
      await tester.pump();
      await tester.runAsync(session.close);
      starts.complete();
      await settleWork(tester);
      await asked;
      expect(engine.life.jobs, isEmpty);
      expect(runs.outcome.value?.kind, ExportEnd.refused);
      expect(runs.outcome.value?.words, contains('the project is closing'));
    },
  );

  testWidgets('one export at a time, held by the controller’s own state', (
    WidgetTester tester,
  ) async {
    await open(tester);
    await startExport(tester);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Export'))
          .onPressed,
      isNull,
    );
    // And the second asking, were it made, starts nothing.
    unawaited(runs.export(runs.formats.value!.first));
    await tester.pump();
    expect(engine.life.jobs, hasLength(1));
    engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
    await settleWork(tester);
  });

  testWidgets(
    'a second export and the offer’s asking, refused while one renders, '
    'leave the running export’s phase standing and its own ending the last word',
    (WidgetTester tester) async {
      await open(tester);
      await startExport(tester);
      expect(runs.phase.value, ExportOperation.rendering);
      runs.interrupted.value = const Recovery(
        removed: <String>['out/.craftbridge-export-abcdefghijklmnop'],
        untouched: <String>[],
        refused: <RecoveryNote>[],
        failed: <RecoveryNote>[],
        journal: <String>[],
      );
      final File kept =
          File('${session.folder.directory.path}/export/Movie Night-kept.mp4')
            ..createSync(recursive: true)
            ..writeAsStringSync('movie');
      await tester.pump();
      // The offer’s ‘Export again’ passes the same guard and is refused: it stays, and says why.
      await tester.tap(find.text('Export again'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('could not be started again'), findsOne);
      expect(runs.outcome.value!.kind, ExportEnd.refused);
      // A second asking beside it, and a save of the kept movie asked then, are refused too.
      unawaited(runs.export(runs.formats.value!.first));
      unawaited(runs.saveAgain(kept));
      await settleWork(tester);
      // None of the askings that never started touched the phase: the render still runs, and
      // nothing of the kept movie was touched while it stood in the way.
      expect(runs.phase.value, ExportOperation.rendering);
      expect(engine.life.jobs, hasLength(1));
      expect(gallery.asks, isEmpty);
      expect(kept.existsSync(), isTrue);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Save to the gallery again'),
            )
            .onPressed,
        isNull,
      );
      // When the render ends, the ending told is its own.
      layDownTheMovie();
      engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
      await settleWork(tester);
      await tester.pumpAndSettle();
      expect(runs.phase.value, ExportOperation.idle);
      expect(gallery.asks, hasLength(1));
      expect(kept.existsSync(), isTrue);
      expect(find.textContaining('The movie is in the gallery'), findsOne);
    },
  );

  testWidgets(
    'a second export and a second save, refused while a save runs, leave '
    'the saving standing and the save’s own ending the last word',
    (WidgetTester tester) async {
      await open(tester);
      final File kept =
          File('${session.folder.directory.path}/export/Movie Night-kept.mp4')
            ..createSync(recursive: true)
            ..writeAsStringSync('movie');
      final File alsoKept =
          File(
              '${session.folder.directory.path}/export/Movie Night-kept-two.mp4',
            )
            ..createSync(recursive: true)
            ..writeAsStringSync('movie');
      await tester.pumpAndSettle();
      gallery.held = Completer<void>();
      unawaited(runs.saveAgain(kept));
      await settleWork(tester);
      expect(runs.phase.value, ExportOperation.saving);
      expect(find.textContaining('Putting the movie in the gallery'), findsOne);
      // The second export and the second save never start, and the phase the save took stands.
      unawaited(runs.export(runs.formats.value!.first));
      unawaited(runs.saveAgain(alsoKept));
      await settleWork(tester);
      expect(runs.phase.value, ExportOperation.saving);
      expect(engine.life.jobs, isEmpty);
      expect(gallery.asks, hasLength(1));
      expect(alsoKept.existsSync(), isTrue);
      // The save ends as itself: its movie reaches the gallery, and its words are the last told.
      gallery.held!.complete();
      await settleWork(tester);
      await tester.pumpAndSettle();
      expect(runs.phase.value, ExportOperation.idle);
      expect(gallery.asks, hasLength(1));
      expect(gallery.asks.single.path, kept.path);
      expect(kept.existsSync(), isFalse);
      expect(alsoKept.existsSync(), isTrue);
      expect(find.textContaining('The movie is in the gallery'), findsOne);
    },
  );

  testWidgets('a cancelled export leaves nothing at the temporary path', (
    WidgetTester tester,
  ) async {
    await open(tester);
    await startExport(tester);
    layDownTheMovie();
    await tester.tap(find.text('Cancel'));
    await settleWork(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('The export was stopped'), findsOne);
    expect(movieOfTheJob().existsSync(), isFalse);
    expect(gallery.asks, isEmpty);
  });

  testWidgets(
    'an export the engine fails part way is told in the engine’s own words, '
    'and what it left at the temporary path is taken back',
    (WidgetTester tester) async {
      // The pane cannot be shown a movie export breaking mid-render on a device — nothing outside
      // the process breaks one faithfully there — so the ending itself is held here, as answered
      // by a real controller over a job that failed, and its engine-side twin is held against a
      // real engine by `state_jobs_test.dart`’s export that fails part way.
      await open(tester);
      await startExport(tester);
      layDownTheMovie();
      final StandInJob job = engine.life.jobs.last;
      job.report(2, 4);
      job.fail(
        const CommandFailedException(
          'export',
          'a frame would not render',
          message: 'a frame would not render',
        ),
      );
      await settleWork(tester);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The export failed: a frame would not render'),
        findsOne,
      );
      expect(movieOfTheJob().existsSync(), isFalse);
      expect(gallery.asks, isEmpty);
    },
  );

  testWidgets(
    'a cancel that reaches an export whose answer is on its way is done, and '
    'the editor saves it and then removes its own file',
    (WidgetTester tester) async {
      // The ending of this race is the controller’s, told in `ExportController.cancel`’s own doc:
      // the answer on its way stands, and what it left at the output is the app’s to deal with.
      // The editor’s rule for a finished export stands here too: save, then remove.
      await open(tester);
      await startExport(tester);
      final StandInJob job = engine.life.jobs.last;
      layDownTheMovie();
      job.finish(const <String, Object?>{'ok': true});
      await runs.controller.cancel();
      await settleWork(tester);
      expect(gallery.asks, hasLength(1));
      expect(movieOfTheJob().existsSync(), isFalse);
    },
  );

  testWidgets(
    'a gallery that refuses keeps the rendered file and offers it again; '
    'a later save takes it away',
    (WidgetTester tester) async {
      await open(tester);
      gallery.refusal = const GalleryRefusal('adding was not allowed');
      await startExport(tester);
      layDownTheMovie();
      engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'The gallery would not take the movie: adding was not allowed',
        ),
        findsOne,
      );
      expect(movieOfTheJob().existsSync(), isTrue);
      gallery.refusal = null;
      await tester.tap(find.text('Save to the gallery again'));
      await tester.pumpAndSettle();
      expect(find.textContaining('The movie is in the gallery'), findsOne);
      expect(movieOfTheJob().existsSync(), isFalse);
      expect(gallery.asks, hasLength(2));
    },
  );

  testWidgets('a save asked twice at once is one asking to the gallery', (
    WidgetTester tester,
  ) async {
    await open(tester);
    gallery.refusal = const GalleryRefusal('not now');
    await startExport(tester);
    layDownTheMovie();
    engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
    await tester.pumpAndSettle();
    final File kept = movieOfTheJob();
    // A save that waits, so the second asking finds the first still on its way.
    // What the refused save asked before is no longer counted: only the two askings below are.
    gallery.asks.clear();
    final Completer<void> held = Completer<void>();
    gallery.refusal = null;
    gallery.held = held;
    unawaited(runs.saveAgain(kept));
    unawaited(runs.saveAgain(kept));
    await tester.pump();
    expect(gallery.asks, hasLength(1));
    // While the save is on its way the pane says so and offers no second export: the movie is
    // ended but not over, and it still lies where the export wrote it.
    expect(
      find.textContaining('Putting the movie in the gallery'),
      findsOne,
      reason: 'the save is told in words while it waits',
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Export'))
          .onPressed,
      isNull,
      reason: 'no second export while the first is still being saved',
    );
    held.complete();
    await tester.pumpAndSettle();
    expect(movieOfTheJob().existsSync(), isFalse);
  });

  testWidgets('a system that will not hold the export running is said, and no '
      'export was started and nothing stands at the temporary path', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    serviceRefusal = PlatformException(
      code: 'service-refused',
      message: 'Android would not take the export service',
    );
    await open(tester);
    await startExport(tester);
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpAndSettle();
    expect(
      find.textContaining('The system would not hold the export running'),
      findsOne,
    );
    expect(engine.life.jobs, isEmpty);
    expect(
      Directory('${session.folder.directory.path}/export').listSync(),
      isEmpty,
    );
  });

  testWidgets(
    'an export outlives the pane that started it, and the pane that comes '
    'back shows the same one',
    (WidgetTester tester) async {
      await open(tester);
      await startExport(tester);
      engine.life.jobs.last.report(3, 10);
      await tester.pump();
      // The pane goes away — the tab changed, the app moved on. The export does not go with it.
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('elsewhere'))),
      );
      await tester.pump();
      expect(find.text('elsewhere'), findsOne);
      expect(runs.controller.status.value.isActive, isTrue);
      layDownTheMovie();
      engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
      await tester.pumpAndSettle();
      expect(
        find.text('elsewhere'),
        findsOne,
      ); // still no pane, yet the movie was saved
      expect(gallery.asks, hasLength(1));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExportPane(session: session, gallery: gallery),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(ExportRuns.of(session, gallery), same(runs));
      expect(find.textContaining('The movie is in the gallery'), findsOne);
      expect(movieOfTheJob().existsSync(), isFalse);
    },
  );

  testWidgets(
    'the engine finding an export the last process left behind shows its '
    'offer once, and its asking exports again',
    (WidgetTester tester) async {
      engine = StandInEngine(
        (String method, Map<String, Object?> params) => switch (method) {
          'exec' => switch (params['command']! as String) {
            EngineCommandIds.renderQueueFormats => twoMovies,
            _ => null,
          },
          _ => null,
        },
      );
      engine.life.recovered = const Recovery(
        removed: <String>['out/.craftbridge-export-abcdefghijklmnop'],
        untouched: <String>[],
        refused: <RecoveryNote>[],
        failed: <RecoveryNote>[],
        journal: <String>[],
      );
      final ProjectFolder folder =
          await tester.runAsync(() => store.create('Again')) ??
          (throw StateError('the project never came'));
      session = (await tester.runAsync(
        () => ProjectSession.begin(folder, () async => EffectsDocument(engine)),
      ))!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExportPane(session: session, gallery: gallery),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The app was ended while it exported'),
        findsOne,
      );
      await tester.tap(find.text('Export again'));
      await tester.pump();
      await tester.pump();
      expect(
        find.textContaining('The app was ended while it exported'),
        findsNothing,
      );
      engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
      await settleWork(tester);
      expect(engine.life.jobs, hasLength(1));
    },
  );

  testWidgets(
    'an export again that could not be started keeps the offer and says '
    'why',
    (WidgetTester tester) async {
      await open(tester);
      runs.interrupted.value = const Recovery(
        removed: <String>['out/.craftbridge-export-abcdefghijklmnop'],
        untouched: <String>[],
        refused: <RecoveryNote>[],
        failed: <RecoveryNote>[],
        journal: <String>[],
      );
      await tester.pumpAndSettle();
      serviceRefusal = PlatformException(
        code: 'service-refused',
        message: 'no task for you',
      );
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.tap(find.text('Export again'));
      debugDefaultTargetPlatformOverride = null;
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('could not be started again'), findsOne);
      expect(engine.life.jobs, isEmpty);
    },
  );

  testWidgets('the export pane keeps its place on a tablet', (
    WidgetTester tester,
  ) async {
    await open(tester, size: const Size(1280, 800));
    // The pane was opened on a tablet's width and stayed on it: nothing in the open gave the
    // view back to a phone's, and the pane fills the whole of what it was given.
    expect(tester.getSize(find.byType(SingleChildScrollView)).width, 1280);
    await startExport(tester);
    engine.life.jobs.last.report(4, 10);
    await tester.pump();
    expect(find.text('Rendering 4 of 10'), findsOne);
    expect(tester.takeException(), isNull);
    engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
    await settleWork(tester);
  });

  testWidgets(
    'a gallery that comes apart in whatever shape it came in is told in words, '
    'and the movie it would not take is kept',
    (WidgetTester tester) async {
      await open(tester);
      gallery.odd = OddFailure('the gallery came apart');
      await startExport(tester);
      layDownTheMovie();
      engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'The gallery would not take the movie: the gallery came apart',
        ),
        findsOne,
      );
      expect(movieOfTheJob().existsSync(), isTrue);
      expect(find.text('Save to the gallery again'), findsOne);
    },
  );

  testWidgets(
    'a kept movie is offered again when the pane opens again, from the '
    'folder it stands in and not from any memory of the export that made it',
    (WidgetTester tester) async {
      await open(tester);
      final File kept =
          File('${session.folder.directory.path}/export/Movie Night-kept.mp4')
            ..createSync(recursive: true)
            ..writeAsStringSync('movie');
      // The pane goes away and another takes its place — the tab changed, the app moved on.
      // The new pane has never seen the export that left the movie; the folder is its whole story.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExportPane(session: session, gallery: gallery),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Save to the gallery again'), findsOne);
      await tester.tap(find.text('Save to the gallery again'));
      await tester.pumpAndSettle();
      expect(gallery.asks.single.path, kept.path);
      expect(kept.existsSync(), isFalse);
      expect(find.textContaining('The movie is in the gallery'), findsOne);
    },
  );

  testWidgets(
    'two exports made in one second write to two files, and a kept one '
    'stands with the next one beside it',
    (WidgetTester tester) async {
      await open(tester);
      gallery.refusal = const GalleryRefusal('the gallery is closed');
      await startExport(tester);
      layDownTheMovie();
      engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
      await tester.pumpAndSettle();
      final File first = movieOfTheJob();
      expect(first.existsSync(), isTrue);
      // The second export is asked within the same second as the first. The first movie still
      // stands where it was kept, so the second takes a name of its own rather than writing over
      // a movie the person was offered and could not be given.
      await startExport(tester);
      expect(movieOfTheJob().path, isNot(first.path));
      layDownTheMovie();
      engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
      await tester.pumpAndSettle();
      final List<File> standing = Directory(
        '${session.folder.directory.path}/export',
      ).listSync().whereType<File>().toList();
      expect(standing, hasLength(2));
      expect(find.text('Save to the gallery again'), findsNWidgets(2));
    },
  );

  testWidgets(
    'a start the system refused takes back the file it named and leaves a '
    'kept movie standing',
    (WidgetTester tester) async {
      await open(tester);
      final File kept =
          File('${session.folder.directory.path}/export/Movie Night-kept.mp4')
            ..createSync(recursive: true)
            ..writeAsStringSync('movie');
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      serviceRefusal = PlatformException(
        code: 'service-refused',
        message: 'no task for you',
      );
      await startExport(tester);
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpAndSettle();
      expect(
        find.textContaining('would not hold the export running'),
        findsOne,
      );
      expect(kept.existsSync(), isTrue);
      // The refused start named one file and takes back that one: the kept movie it never
      // named stands where it stood.
      expect(
        Directory('${session.folder.directory.path}/export').listSync(),
        hasLength(1),
      );
    },
  );

  testWidgets(
    'the frame the gallery reads off the movie shows on the pane, as the '
    'movie was saved and not as the project has since become',
    (WidgetTester tester) async {
      await open(tester);
      // One pixel of a PNG, standing on its own bytes: the frame the gallery hands back was
      // read off the movie it holds, and the pane shows what it was given and nothing more.
      gallery.frame = base64Decode(onePixelPng);
      await startExport(tester);
      layDownTheMovie();
      engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
      await tester.pumpAndSettle();
      expect(find.textContaining('The movie is in the gallery'), findsOne);
      expect(find.byType(RawImage), findsOne);
    },
  );

  testWidgets(
    'an engine that will not say what its start found is told so, and asked '
    'again when the pane opens again',
    (WidgetTester tester) async {
      await open(
        tester,
        recoveryFault: const NotFoundException(
          'recovery',
          message: 'the engine will not say',
        ),
      );
      expect(
        find.textContaining('The engine would not say what it found'),
        findsOne,
      );
      // The next pane asks again: a failed asking is no answer and is not kept against the
      // engine, so whatever the engine says now is what the person is shown.
      engine.recoveryFault = null;
      engine.life.recovered = const Recovery(
        removed: <String>['out/.craftbridge-export-abcdefghijklmnop'],
        untouched: <String>[],
        refused: <RecoveryNote>[],
        failed: <RecoveryNote>[],
        journal: <String>[],
      );
      // The pane goes away wholly and another takes its place: the asking belongs to the pane
      // opening, not to the one that heard the refusal.
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExportPane(session: session, gallery: gallery),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The engine would not say what it found'),
        findsNothing,
      );
      expect(
        find.textContaining('The app was ended while it exported'),
        findsOne,
      );
    },
  );

  testWidgets(
    'an engine that answered its formats oddly is asked again, and what it '
    'answers now is what the pane shows',
    (WidgetTester tester) async {
      Object? formatsAnswer = <String, Object?>{'nothing': 'of the kind'};
      engine = StandInEngine(
        (String method, Map<String, Object?> params) => switch (method) {
          'exec' => switch (params['command']! as String) {
            EngineCommandIds.renderQueueFormats => formatsAnswer,
            _ => null,
          },
          _ => null,
        },
      );
      final ProjectFolder folder =
          await tester.runAsync(() => store.create('Odd')) ??
          (throw StateError('the project never came'));
      session = (await tester.runAsync(
        () => ProjectSession.begin(folder, () async => EffectsDocument(engine)),
      ))!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExportPane(session: session, gallery: gallery),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The engine answered its formats oddly'),
        findsOne,
      );
      // The engine would answer now. The asking that failed is not kept: the pane shows what
      // the engine answers of its formats when it is asked again.
      formatsAnswer = twoMovies;
      await ExportRuns.of(session, gallery).showFormats();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The engine answered its formats oddly'),
        findsNothing,
      );
      expect(find.text('H.264 (MP4)'), findsOne);
    },
  );
}
