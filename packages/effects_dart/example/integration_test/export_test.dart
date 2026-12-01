// The example editor exporting for real: the pane, the document's `ExportController`, a movie at
// a temporary file of the editor's own, the device's own gallery behind the example's channel —
// MediaStore on Android, the photo library on iOS — and the temporary path empty of an export that
// ended any other way than done. The gallery is only ever asked to add, on either platform, and the
// test asks nothing of it the app does not ask: the movie it takes to play is taken from the
// editor's own temporary place in the moment between the render ending and the gallery's answer —
// the whole file, one copy, and the editor takes its own back as it always does — and a second
// engine plays it: its pictures, its length, its codec, and one frame of it read back as pixels.
//
// What the platforms are asked of, in words: Android since API 29 — the example's lowest — needs
// nothing allowed to publish its own movie into the gallery, and the example asks for nothing. iOS
// adds to the photo library and never reads nor changes it, from the app or from its tests: listing
// what the library holds is the person's asking, not the example's, and the round grants only the
// example's own, on the simulator, before it runs and renews it right after each
// install — after the app stands installed at least once, since a first install of a new binary
// lays down its own permissions and leaves none standing before it:
//
//     xcrun simctl privacy <udid> grant photos-add io.github.christopherlinnett.effectsdart.effectsDartExample
//
// and shuts the simulator down after. A refusal of the keeping is shown in words and the movie
// stays at its temporary place, offered; that, and every reading, the widget tests hold with a
// stand-in gallery of their own.
//
// Two of the story's endings cannot be shown from inside one launch of an app, and both stay with
// the proofs that can kill or hide the app: the end of the process while it exported, which is
// `tool/run_background_export.dart`'s and the widget test's, and the app sent to the background,
// which holds the same export the pane-close and tab-change here hold, since the export is held by
// the controller's state and not by any pane.

import 'dart:io';
import 'dart:typed_data';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/editor_app.dart';
import 'package:effects_dart_example/editor/media/bundled_samples.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_steps.dart';
import 'support.dart';

/// The colour the tests' compositions are solid of, kept well of grey so a played-back frame of it
/// says the pictures came through.
const RgbColor movieColour = RgbColor(0.85, 0.35, 0.1);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  late Directory projects;
  setUp(() {
    scratch = Directory.systemTemp.createTempSync('editor-export-');
    projects = Directory('${scratch.path}/projects');
  });
  tearDown(() => scratch.deleteSync(recursive: true));

  /// Starts the editor over [projects].
  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      EditorApp(
        environment: Future<EditorEnvironment>.value(
          EditorEnvironment(
            store: ProjectStore(projects),
            mediaSources: const <BundledSamples>[BundledSamples()],
          ),
        ),
      ),
    );
    await until(tester, find.text('New project'));
  }

  /// The project called [name], as the store holds it.
  Future<ProjectFolder> folderOf(WidgetTester tester, String name) async {
    final ProjectListing? listing = await tester.runAsync(
      () => ProjectStore(projects).list(),
    );
    return listing!.projects.singleWhere(
      (ProjectFolder project) => project.name == name,
    );
  }

  /// Opens the workspace tab called [title]. The row of tabs scrolls, and a tab may be waiting
  /// off the screen rather than under the finger.
  Future<void> openTab(WidgetTester tester, String title) async {
    final Finder tab = find.descendant(
      of: find.byType(TabBar),
      matching: find.text(title),
    );
    await until(tester, tab);
    await tester.ensureVisible(tab);
    await tester.pumpAndSettle();
    await tester.tap(tab);
    await tester.pumpAndSettle();
  }

  /// Opens a project called [name] and fills it with a solid composition of [seconds], as the
  /// open document's own engine makes it; saves it, and stands at the Export tab.
  Future<void> openAndFill(
    WidgetTester tester,
    String name,
    int seconds,
  ) async {
    await makeProject(tester, name);
    await tester.runAsync(() async {
      final EffectsDocument open = (await EffectsDocument.running()).single;
      await makeSolidComposition(
        open.engine,
        seconds,
        name: 'Title card',
        color: movieColour,
      );
    });
    await save(tester);
    await openTab(tester, 'Export');
    await until(tester, find.widgetWithText(FilledButton, 'Export'));
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Export'));
    await tester.pumpAndSettle();
  }

  /// The export folder the editor chose for the project called [name].
  Future<Directory> exportFolder(WidgetTester tester, String name) async =>
      Directory('${(await folderOf(tester, name)).directory.path}/export');

  testWidgets(
    'the editor exports a short project: the movie reaches the gallery, '
    'plays back, and the temporary file is gone',
    (WidgetTester tester) async {
      await start(tester);
      await openAndFill(tester, 'Movie Night', 4);
      final Directory export = await exportFolder(tester, 'Movie Night');

      // The exported movie is taken from the editor's own temporary place as it stands there.
      // The copier below runs on the real event loop for the whole time the export and the
      // gallery's answer take — through the tab change, the render, and the save — taking each
      // file it finds whenever it has more bytes than the copy it holds. While the engine is
      // writing, the movie only ever grows, so the copy that stands when all is over is the whole
      // movie, exactly as the gallery was given it; the editor's code takes its own back the
      // moment the gallery has had it, which the check after the save's words holds.
      // The capture stands in the folder the playback engine is started in: an engine
      // reads only files the system gave it, and this one is given this folder.
      final File played = File('${scratch.path}/playback/played.mp4');
      int widest = 0;
      final List<String> copierFaults = <String>[];
      bool copierDone = false;
      addTearDown(() => copierDone = true);
      late Future<void> copier;
      Directory('${scratch.path}/playback').createSync(recursive: true);
      await tester.runAsync<void>(() async {
        copier = () async {
          while (!copierDone) {
            try {
              if (export.existsSync()) {
                for (final String name in namesIn(export)) {
                  final File movie = File('${export.path}/$name');
                  final int bytes = movie.lengthSync();
                  if (bytes > widest) {
                    try {
                      movie.copySync(played.path);
                      widest = bytes;
                    } on FileSystemException catch (_) {
                      // Gone mid-copy: the editor took it back, and what was held stands.
                    }
                  }
                }
              }
            } catch (fault) {
              copierFaults.add('$fault');
            }
            await Future<void>.delayed(const Duration(milliseconds: 40));
          }
        }();
      });

      await tester.tap(find.widgetWithText(FilledButton, 'Export'));

      // Mid-export the pane may close and reopen: the tab changed, the same export came back.
      await waitFor(
        tester,
        () => find.textContaining('Rendering').evaluate().isNotEmpty,
        'the export to report progress',
      );
      await openTab(tester, 'History');
      await openTab(tester, 'Export');
      // The same export came back: running, or ended by the very time the tab did. A second
      // export would have shown neither this progress nor that ending, and the checks after
      // hold that exactly one movie of this project ever existed.
      expect(
        find.textContaining('Rendering').evaluate().isNotEmpty ||
            find
                .textContaining('Putting the movie in the gallery')
                .evaluate()
                .isNotEmpty ||
            find
                .textContaining('The movie is in the gallery')
                .evaluate()
                .isNotEmpty,
        isTrue,
        reason: 'the tab changed and the same export came back',
      );

      await waitFor(
        tester,
        () => find
            .textContaining('The movie is in the gallery')
            .evaluate()
            .isNotEmpty,
        'the gallery to have taken the movie',
      );
      copierDone = true;
      await tester.runAsync<void>(() async => copier);
      expect(
        widest,
        greaterThan(0),
        reason: copierFaults.isEmpty
            ? 'the temporary movie was never found at ${export.path}'
            : 'the temporary movie was never found at ${export.path}; '
                  'the copier faults: ${copierFaults.take(4).join("; ")}',
      );
      expect(
        await tester.runAsync<List<String>>(() async => namesIn(export)),
        isEmpty,
        reason: 'the editor took its temporary movie back after the save',
      );

      // What was taken is a real movie: long, an MP4 at the head, and below, by an engine that
      // never saw this export, a real picture, a real length, a real codec, and a real frame.
      final Uint8List head = played.readAsBytesSync();
      expect(head.length, greaterThan(1000));
      // An MP4 file's first box is its `ftyp`.
      expect(String.fromCharCodes(head.sublist(4, 8)), 'ftyp');

      await tester.runAsync(() async {
        final String container = '${scratch.path}/playback';
        final EffectsDocument viewer = await EffectsDocument.start(
          folders: foldersIn(container),
        );
        final Object? imported = await viewer.engine.file.import_(
          paths: <String>[played.path],
        );
        final Object? item =
            ((imported! as Map<String, Object?>)['items']! as List<Object?>)
                .single;
        final ItemReference footage = ItemReference.id((item! as num).toInt());
        final Map<String, Object?> probed =
            (await viewer.engine.item.metadata(item: footage))!
                as Map<String, Object?>;
        expect(
          probed['item']! as Map<String, Object?>,
          allOf(
            containsPair('hasVideo', true),
            containsPair('missing', false),
            containsPair('width', 640),
            containsPair('height', 360),
            containsPair('frames', framesOf(4)),
          ),
        );
        // One frame of it, played: the film laid over a composition of its own size and shown.
        final Object? shown = await viewer.engine.comp.new_(
          name: 'Playback',
          width: 640,
          height: 360,
          frameRate: 30,
          duration: 4,
        );
        final ItemReference comp = ItemReference.id(
          ((shown! as Map<String, Object?>)['comp']! as num).toInt(),
        );
        await viewer.engine.layer.addItem(item: footage, time: 0);
        final FrameData frame = await viewer.engine.frameBytes(comp: comp);
        final Pixel centre = pixelOf(frame, 320, 180);
        for (final (int got, int want) in <(int, int)>[
          (centre.r, (0.85 * 255).round()),
          (centre.g, (0.35 * 255).round()),
          (centre.b, (0.1 * 255).round()),
        ]) {
          expect(
            (got - want).abs(),
            lessThan(32),
            reason: 'the frame came back the colour it was exported as',
          );
        }
        expect(
          (probed['item']! as Map<String, Object?>)['codec'],
          startsWith('H.264'),
        );
        await viewer.dispose();
      });
    },
  );

  testWidgets(
    'a cancel from the pane ends the export and leaves nothing at the '
    'temporary path, in the gallery or in words',
    (WidgetTester tester) async {
      await start(tester);
      // Long enough that it is still rendering when the cancel is asked of it.
      await openAndFill(tester, 'Long Take', 60);
      await tester.tap(find.widgetWithText(FilledButton, 'Export'));
      await waitFor(
        tester,
        () => find.textContaining('Rendering').evaluate().isNotEmpty,
        'the export to report progress',
      );
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await waitFor(
        tester,
        () =>
            find.textContaining('The export was stopped').evaluate().isNotEmpty,
        'the cancelled export',
      );
      final Directory export = await exportFolder(tester, 'Long Take');
      expect(
        await tester.runAsync<List<String>>(() async => namesIn(export)),
        isEmpty,
        reason:
            'a stopped export leaves no file where the editor still offers it',
      );
      expect(
        find.textContaining('Putting the movie in the gallery'),
        findsNothing,
        reason: 'a stopped export never asks the gallery at all',
      );
    },
  );

  testWidgets(
    'an export the editor cannot even start says so in words and leaves '
    'nothing where it would have written',
    (WidgetTester tester) async {
      await start(tester);
      await makeProject(tester, 'Nowhere');
      await tester.runAsync(() async {
        final EffectsDocument open = (await EffectsDocument.running()).single;
        await makeSolidComposition(
          open.engine,
          4,
          name: 'Title card',
          color: movieColour,
        );
      });
      await save(tester);
      // Where the editor would make its temporary movies there stands a file instead: the export
      // has nowhere to be written, and the pane says so rather than losing anything.
      final File inTheWay = File(
        '${(await folderOf(tester, 'Nowhere')).directory.path}/export',
      );
      await tester.runAsync<void>(
        () async => inTheWay.writeAsStringSync('in the way'),
      );
      await openTab(tester, 'Export');
      await until(tester, find.widgetWithText(FilledButton, 'Export'));
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Export'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Export'));
      await waitFor(
        tester,
        () => find
            .textContaining('The export was not started')
            .evaluate()
            .isNotEmpty,
        'the export refused at its start',
      );
      expect(inTheWay.existsSync(), isTrue);
      expect(inTheWay.readAsBytesSync(), isNotEmpty);
      expect(
        find.textContaining('Putting the movie in the gallery'),
        findsNothing,
        reason: 'an export that never started never asked the gallery',
      );
    },
  );

  testWidgets(
    'an editor that starts after a clean run says nothing of an export left '
    'behind, and the engine found nothing to remove',
    (WidgetTester tester) async {
      await start(tester);
      await makeProject(tester, 'Quiet Start');
      expect(
        find.textContaining('The app was ended while it exported'),
        findsNothing,
      );
      final Recovery found = (await tester.runAsync(() async {
        final EffectsDocument open = (await EffectsDocument.running()).single;
        return open.engine.recovery();
      }))!;
      expect(found.removed, isEmpty);
    },
  );
}
