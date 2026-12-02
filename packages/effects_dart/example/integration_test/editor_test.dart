// The example editor on a device, over a running EffectCraft engine. A process cannot be restarted
// from inside a test: here a restart is everything a restart ends, the widgets, the document and
// its engine, and what is left is what the next start finds, the files. The restart itself, of the
// app's process, is `tool/run_editor_restart.dart`'s.

import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/app_folders.dart';
import 'package:effects_dart_example/editor/common/editor_environment.dart';
import 'package:effects_dart_example/editor/common/project_session.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/editor_app.dart';
import 'package:effects_dart_example/editor/media/bundled_samples.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_samples.dart';
import 'editor_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  late Directory projects;
  setUp(() {
    scratch = Directory.systemTemp.createTempSync('editor-');
    projects = Directory('${scratch.path}/projects');
  });
  tearDown(() => scratch.deleteSync(recursive: true));

  /// Starts the editor over [projects], as the app does when nothing is left of one before.
  Future<void> start(WidgetTester tester) async {
    await answered(
      tester.pumpWidget(const SizedBox()),
      'the frame that clears what an earlier test drew',
    );
    await answered(
      tester.pumpWidget(
        EditorApp(
          environment: Future<EditorEnvironment>.value(
            EditorEnvironment(
              store: ProjectStore(projects),
              mediaSources: const <BundledSamples>[BundledSamples()],
            ),
          ),
        ),
      ),
      'the editor laid out on the screen, its first frame drawn',
    );
    await until(tester, find.text('New project'));
  }

  Future<ProjectFolder> folderOf(WidgetTester tester, String name) async {
    final ProjectListing? listing = await tester.runAsync(
      () => answered(ProjectStore(projects).list(), 'the projects, listed'),
    );
    return listing!.projects.singleWhere(
      (ProjectFolder project) => project.name == name,
    );
  }

  /// Makes the project called [name] with every sample in it, saves it and leaves it.
  Future<void> makeWhole(WidgetTester tester, String name) async {
    await makeProject(tester, name);
    expect(canSave(tester), isFalse, reason: 'a new project is saved');
    for (final String sample in samples.keys) {
      await importSample(tester, sample);
    }
    expect(canSave(tester), isTrue, reason: 'an import changes the project');
    await save(tester);
    await goBack(tester);
    await until(tester, find.widgetWithText(ListTile, name));
  }

  /// Holds the open project to every sample, its media present as the engine finds it.
  Future<void> expectWhole(WidgetTester tester) async {
    samples.forEach((String sample, String detail) {
      expect(mediaDetail(tester, sample), detail);
    });
    expect(
      canSave(tester),
      isFalse,
      reason: 'a reopened project is as it was saved',
    );
    expect(await missingMedia(), isEmpty);
  }

  boundedTestWidgets(
    'a project is made, takes video, an image and audio, is saved, '
    'and after a restart opens with its media present',
    (WidgetTester tester) async {
      await start(tester);
      expect(find.text('No projects yet'), findsOneWidget);
      await makeWhole(tester, 'Holiday');

      await start(tester);
      await openProject(tester, 'Holiday');
      await expectWhole(tester);
    },
    timeout: testLimit,
  );

  boundedTestWidgets('a project whose folder has moved opens with its media '
      'present, as after an update of the app gives it another container', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await makeWhole(tester, 'Moved');

    final Directory elsewhere = Directory('${scratch.path}/elsewhere/kept');
    elsewhere.createSync(recursive: true);
    projects = projects.renameSync('${elsewhere.path}/projects');
    await start(tester);
    await openProject(tester, 'Moved');
    await expectWhole(tester);

    // Saved where it is now, it needs no search any more: it names the files' own place.
    await importSample(tester, 'sample_image.png');
    await save(tester);
    expect(
      (await folderOf(tester, 'Moved')).projectFile.readAsStringSync(),
      isNot(contains('${scratch.path}/projects')),
    );
  }, timeout: testLimit);

  boundedTestWidgets('a media file that is gone shows as missing, and the others as '
      'present', (WidgetTester tester) async {
    await start(tester);
    await makeWhole(tester, 'Lost');
    File(
      '${(await folderOf(tester, 'Lost')).mediaDirectory.path}/sample_image.png',
    ).deleteSync();

    await start(tester);
    await openProject(tester, 'Lost');
    expect(
      mediaDetail(tester, 'sample_image.png'),
      '${samples['sample_image.png']}, file missing',
    );
    for (final String there in <String>[
      'sample_video.mp4',
      'sample_audio.wav',
    ]) {
      expect(mediaDetail(tester, there), samples[there]);
    }
  }, timeout: testLimit);

  boundedTestWidgets(
    'leaving with changes asks, and discarding leaves the saved '
    'project as it was',
    (WidgetTester tester) async {
      await start(tester);
      await makeProject(tester, 'Draft');
      // Left at once, before anything has drawn what the import made of the project.
      await takeSample(tester, 'sample_image.png');
      await waitFor(
        tester,
        () => find.byType(BottomSheet).evaluate().isEmpty,
        'the sheet\'s end',
      );
      await goBack(tester);
      await until(tester, find.text('Unsaved changes'));
      await tester.tap(find.text('Discard'));
      await openProject(tester, 'Draft');
      expect(find.text('No media in this project yet'), findsOneWidget);
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'whether a project has changes to save is what the engine says '
    'now, not what was last read of it',
    (WidgetTester tester) async {
      final ProjectFolder folder = await answered(
        ProjectStore(projects).create('Asked'),
        'the created project',
      );
      final disposeDocument = endsOnce(
        (EffectsDocument late) => late.dispose(),
      );
      final ProjectSession session = await made(
        ProjectSession.begin(
          folder,
          () => made(
            startOnlyDocument(),
            'the session\'s document start',
            end: disposeDocument,
          ),
        ),
        'the opened project',
        end: (ProjectSession held) => held.close(),
      );
      void listener() {}
      session.document.project.addListener(listener);
      expect(
        await answered(session.hasUnsavedChanges(), 'the unsaved changes'),
        isFalse,
      );
      await answered(
        session.document.engine.comp.new_(name: 'A change'),
        'the made composition',
      );
      expect(
        session.document.project.value?.dirty,
        isFalse,
        reason: 'the read that follows the call has not been answered',
      );
      expect(
        await answered(session.hasUnsavedChanges(), 'the unsaved changes'),
        isTrue,
      );
      await answered(session.save(), 'the saved project');
      expect(
        await answered(session.hasUnsavedChanges(), 'the unsaved changes'),
        isFalse,
      );
      session.document.project.removeListener(listener);
    },
    timeout: testLimit,
  );

  boundedTestWidgets('a file the engine takes for no media is refused in the '
      'engine\'s words and leaves no copy in the project', (
    WidgetTester tester,
  ) async {
    final File notes = File('${scratch.path}/notes.txt')
      ..writeAsStringSync('not media');
    await start(tester);
    await makeProject(tester, 'Refusal');
    await importPath(tester, notes.path);
    await until(tester, find.textContaining('notes.txt was not imported: '));
    expect(find.textContaining('unrecognised format'), findsOneWidget);
    expect(
      (await folderOf(tester, 'Refusal')).mediaDirectory.listSync(),
      isEmpty,
    );
  }, timeout: testLimit);

  boundedTestWidgets(
    'a project imported into another brings its media, beside media '
    'of the same names, and a kind the editor does not know shows too',
    (WidgetTester tester) async {
      await start(tester);
      await makeWhole(tester, 'Source');
      final File data = File('${scratch.path}/numbers.json')
        ..writeAsStringSync('{"a": 1}');
      final String source = (await folderOf(tester, 'Source')).projectFile.path;

      await makeProject(tester, 'Target');
      await importSample(tester, 'sample_audio.wav');
      await importPath(tester, data.path);
      await until(tester, mediaRow('numbers.json'));
      await importPath(tester, source);
      await waitFor(
        tester,
        () => find.text('Imported project.ecproj').evaluate().isNotEmpty,
        'the import of the project',
      );
      await waitFor(
        tester,
        () =>
            find
                .text('sample_audio.wav', skipOffstage: false)
                .evaluate()
                .length ==
            2,
        'the media of the project imported',
      );
      expect(tester.takeException(), isNull);
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'the editor starts its document as the only one: what runs '
    'already is ended first',
    (WidgetTester tester) async {
      final disposeLeft = endsOnce((EffectsDocument late) => late.dispose());
      final EffectsDocument left = await made(
        EffectsDocument.start(),
        'the started document',
        end: disposeLeft,
      );
      final dispose = endsOnce((EffectsDocument late) => late.dispose());
      final EffectsDocument document = await made(
        startOnlyDocument(),
        'the only document started',
        end: dispose,
      );
      expect(
        await answered(left.refresh(), 'the refreshed document'),
        RefreshOutcome.disposed,
      );
      expect(
        await answered(EffectsDocument.running(), 'the running documents'),
        <EffectsDocument>[document],
      );
      await answered(dispose(document), 'the deallocation');
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'the app tells its own folders, and an engine started in them '
    'writes and reads the projects there',
    (WidgetTester tester) async {
      final AppFolders app = await answered(
        AppFolders.ask(),
        'the app folders',
      );
      for (final String folder in <String>[app.kept, app.cache]) {
        expect(folder, startsWith('${app.container}/'));
      }
      final EditorEnvironment environment = await answered(
        EditorEnvironment.onDevice(),
        'the editor environment',
      );
      expect(environment.store.root.path, app.projects);
      final ProjectFolder folder = await answered(
        environment.store.create('On device'),
        'the created project',
      );
      addTearDown(() => folder.directory.deleteSync(recursive: true));
      final disposeDocument = endsOnce(
        (EffectsDocument late) => late.dispose(),
      );
      final close = endsOnce((ProjectSession late) => late.close());
      final ProjectSession session = await made(
        ProjectSession.begin(
          folder,
          () => made(
            environment.startDocument(),
            'the session\'s document start, as the app starts one',
            end: disposeDocument,
          ),
        ),
        'the opened project',
        end: close,
      );
      await answered(close(session), 'the closed session');
      expect(folder.projectFile.existsSync(), isTrue);
    },
    timeout: testLimit,
  );
}
