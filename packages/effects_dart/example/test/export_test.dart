// The editor's Export part with no device: its pane over an engine that stands in for one, with
// the example's gallery replaced over its channel, as it is behind that one seam. What the pane
// offers, how it ends, which file the editor keeps and which it removes, and what the engine's own
// answer of its formats is given as — all of it is held here; `integration_test/export_test.dart`
// runs the same story over a real engine and the real gallery.

import 'dart:async';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/export/background_export.dart';
import 'package:effects_dart_example/editor/common/project_session.dart';
import 'package:effects_dart_example/editor/export/export_pane.dart';
import 'package:effects_dart_example/editor/export/export_runs.dart';
import 'package:effects_dart_example/editor/export/gallery.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/engine_life.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory projects;
  late ProjectStore store;
  late StandInEngine engine;
  late ProjectSession session;
  late ExportRuns runs;

  /// What the gallery channel was asked, each as its method and arguments.
  final List<MethodCall> galleryCalls = <MethodCall>[];

  /// What the next `add` to the gallery answers with, when the gallery refuses.
  PlatformException? galleryRefusal;

  /// What the export service answers its `start` with, when the system refuses one.
  PlatformException? serviceRefusal;

  /// Where the engine's job writes its movie: the example's temporary file, which the stand-in
  /// engine does not write itself, so every test that ends a job lays the file down first, as an
  /// engine would have while the job was still the engine's to hold.
  File movieOfTheJob() {
    final StandInJob job = engine.life.jobs.last;
    return File(job.params['output']! as String);
  }

  Future<void> open(
    // TEST-OPEN

    WidgetTester tester, {
    Map<String, Object?>? formats,
  }) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ProjectFolder folder =
        await tester.runAsync(() => store.create('Movie Night')) ??
        (throw StateError('the project never came'));
    // The generated facade runs every command of the engine through one `exec` line.
    engine = StandInEngine(
      (String method, Map<String, Object?> params) => switch (method) {
        'exec' => switch (params['command']! as String) {
          'renderQueue.formats' => formats ?? twoMovies,
          _ => null,
        },
        _ => null,
      },
    );
    session = (await tester.runAsync(
      () => ProjectSession.begin(folder, () async => EffectsDocument(engine)),
    ))!;
    runs = ExportRuns.of(session);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ExportPane(session: session)),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    galleryCalls.clear();
    galleryRefusal = null;
    serviceRefusal = null;
    // Widget tests stand on Android's word for their platform, so every export here runs under
    // the example's own service exactly as it does on a phone, over the mocked channel below.
    // One export runs under that service at a time, so every test ends the export it starts.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(galleryChannel, (MethodCall call) async {
          galleryCalls.add(call);
          if (call.method == 'add' && galleryRefusal != null) {
            throw galleryRefusal!;
          }
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('effects_dart_example/export_service'),
          (MethodCall call) {
            if (call.method == 'start' && serviceRefusal != null) {
              throw serviceRefusal!;
            }
            return null;
          },
        );
    root = Directory.systemTemp.createTempSync('export-');
    projects = Directory('${root.path}/projects')..createSync();
    store = ProjectStore(projects);
  });

  tearDown(() {
    // A mock service answers an export's end as its own tests end, too late for the app
    // to hear it on its own: the place is given back here so each test stands on its own.
    BackgroundExport.endServiceForTests();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(galleryChannel, null);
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
      expect(galleryCalls.map((MethodCall c) => c.method), <String>['add']);
      expect(
        (galleryCalls.single.arguments! as Map<Object?, Object?>)['path'],

        movieOfTheJob().path,
      );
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
    expect(galleryCalls, isEmpty);
  });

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
      expect(
        galleryCalls.where((MethodCall c) => c.method == 'add'),
        hasLength(1),
      );
      expect(movieOfTheJob().existsSync(), isFalse);
    },
  );

  testWidgets(
    'a gallery that refuses keeps the rendered file and offers it again; '
    'a later save takes it away',
    (WidgetTester tester) async {
      await open(tester);
      galleryRefusal = PlatformException(
        code: 'refused',
        message: 'adding was not allowed',
      );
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
      galleryRefusal = null;
      await tester.tap(find.text('Save to the gallery again'));
      await tester.pumpAndSettle();
      expect(find.textContaining('The movie is in the gallery'), findsOne);
      expect(movieOfTheJob().existsSync(), isFalse);
      expect(
        galleryCalls.where((MethodCall c) => c.method == 'add'),
        hasLength(2),
      );
    },
  );

  testWidgets('a save asked twice at once is one asking to the gallery', (
    WidgetTester tester,
  ) async {
    await open(tester);
    galleryRefusal = PlatformException(code: 'refused', message: 'not now');
    await startExport(tester);
    layDownTheMovie();
    engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
    await tester.pumpAndSettle();
    // A save that waits, so the second asking finds the first still on its way.
    // What the refused save asked before is no longer counted: only the two askings below are.
    galleryCalls.clear();
    final Completer<void> held = Completer<void>();
    galleryRefusal = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(galleryChannel, (MethodCall call) async {
          galleryCalls.add(call);
          if (call.method == 'add') {
            await held.future;
          }
          return null;
        });
    unawaited(runs.saveTheKeptMovie());
    unawaited(runs.saveTheKeptMovie());
    await tester.pump();
    expect(
      galleryCalls.where((MethodCall c) => c.method == 'add'),
      hasLength(1),
    );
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
      expect(galleryCalls.map((MethodCall c) => c.method), <String>['add']);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ExportPane(session: session)),
        ),
      );
      await tester.pumpAndSettle();
      expect(ExportRuns.of(session), same(runs));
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
            'renderQueue.formats' => twoMovies,
            _ => null,
          },
          _ => null,
        },
      );
      engine.life.recovered = const Recovery(
        removed: <String>['half-written.mp4.part'],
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
          home: Scaffold(body: ExportPane(session: session)),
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
        removed: <String>['half.mp4.part'],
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
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    await open(tester);
    await startExport(tester);
    engine.life.jobs.last.report(4, 10);
    await tester.pump();
    expect(find.text('Rendering 4 of 10'), findsOne);
    expect(tester.takeException(), isNull);
    engine.life.jobs.last.finish(const <String, Object?>{'ok': true});
    await settleWork(tester);
  });
}
