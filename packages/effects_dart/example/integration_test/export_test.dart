// The example editor exporting for real: the pane, the document's `ExportController`, a movie at
// a temporary file of the editor's own, the device's own gallery behind the example's channel —
// MediaStore on Android, the photo library on iOS — and the temporary path empty of an export that
// ended any other way than done. The gallery is only ever asked to add, on either platform, and the
// test asks nothing of it the app does not ask. The test's own gallery stands at that asking: it
// takes its copy of the movie in the very moment the app hands the movie to the platform — the file
// stands then, whole, and the app takes its own back the moment the platform has had it — so the
// movie the test plays back is the one byte the gallery was given, with no watching of a folder
// and no race with a taking back. A second engine plays it: its pictures, its length, its codec,
// and one frame of it read back as pixels; and the first frame the gallery itself read off the
// movie is shown and read back too, so the picture the pane paints of a saved movie is proven to
// be a picture of that movie.
//
// What the platforms are asked of, in words: Android since API 29 — the example's lowest — needs
// nothing allowed to publish its own movie into the gallery, and the example asks for nothing. iOS
// adds to the photo library and never reads nor changes it, from the app or from its tests: listing
// what the library holds is the person's asking, not the example's. The keeping is asked by the app
// itself in the person's words; a test cannot answer that ask, so the round grants the example's
// own permission on the simulator before it runs it — `dart run tool/run_export_gallery.dart`
// does this, and says what it did — and a test that finds the keeping not standing skips itself by
// name rather than fail what it cannot ask for. The standing is read through the example's own
// channel, the same answer the gallery seam gives, never guessed from the platform the test runs
// on. A refusal of the keeping is shown in words and the movie stays at its temporary place,
// offered; that, and every reading, the widget tests hold with a stand-in gallery of their own.
//
// Two of the story's endings cannot be shown from inside one launch of an app, and both stay with
// the proofs that can kill or hide the app: the end of the process while it exported, which is
// `tool/run_background_export.dart`'s and the widget test's, and the app sent to the background,
// which holds the same export the pane-close and tab-change here hold, since the export is held by
// the controller's state and not by any pane. So too an export that fails part way: a movie export
// gives nothing outside the app a safe way to break it mid-render, and what breaks at the engine
// mid-way is held to the pane's own words over the controller by `state_jobs_test.dart`, which
// can fail one faithfully, while the pane's failure words and its taking back are held by the
// widget tests and by the refused-start case below.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/gallery.dart';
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

/// The gallery of this run: the example's own channel gallery, with a copy of every movie it hands
/// over taken into [holdFolder] first, in the same breath — which is the one moment the file
/// surely stands — and the first frame the platform read back kept in [frame].
final class GalleryOfTheRun implements Gallery {
  GalleryOfTheRun(this.holdFolder);

  final String holdFolder;

  /// The movie as the gallery saw it, whole.
  File get held => File('$holdFolder/played.mp4');

  /// The first frame the gallery read off the movie, in PNG bytes, when it read one.
  Uint8List? frame;

  @override
  Future<Uint8List?> addMovie(File movie) async {
    Directory(holdFolder).createSync(recursive: true);
    movie.copySync(held.path);
    final Uint8List? frame = await answered(
      const ChannelGallery().addMovie(movie),
      'the platform gallery keeping the movie',
    );
    this.frame = frame;
    return frame;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  late Directory projects;
  late GalleryOfTheRun gallery;
  setUp(() {
    scratch = Directory.systemTemp.createTempSync('editor-export-');
    projects = Directory('${scratch.path}/projects');
    gallery = GalleryOfTheRun('${scratch.path}/playback');
  });
  tearDown(() => scratch.deleteSync(recursive: true));

  /// Starts the editor over [projects], with the run's own gallery standing where the app's does.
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
              gallery: gallery,
            ),
          ),
        ),
      ),
      'the editor laid out on the screen, its first frame drawn',
    );
    await until(tester, find.text('New project'));
  }

  /// The photo library's keeping as the example itself stands: read through its own channel, which
  /// on Android always stands and on iOS answers what the photo library says of the app. A run
  /// that never granted finds it [not standing] and skips by name what it cannot ask for.
  Future<bool> skipUnlessTheKeepingStands(WidgetTester tester) async {
    final String? standing = await tester.runAsync<String?>(
      () => answered(
        galleryChannel.invokeMethod<String>('standing'),
        'the photo library\'s keeping, as the example stands',
      ),
    );
    if (standing == 'standing') {
      return true;
    }
    // Marked and answered: a marked skip is no end of its own, and a test that goes on past it
    // and fails says nothing of the keeping it stands or falls on.
    markTestSkipped(
      'the keeping is $standing; grant it with: dart run '
      'tool/run_export_gallery.dart -d <this simulator>',
    );
    return false;
  }

  /// The project called [name], as the store holds it.
  Future<ProjectFolder> folderOf(WidgetTester tester, String name) async {
    final ProjectListing? listing = await tester.runAsync(
      () => answered(ProjectStore(projects).list(), 'the projects, listed'),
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
    await settleFrames(tester, 'the tab $title made visible');
    await tester.tap(tab);
    await settleFrames(tester, 'the tab $title opened');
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
      final EffectsDocument open = (await answered(
        EffectsDocument.running(),
        'the running documents',
      )).single;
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
    await settleFrames(tester, 'the Export button made visible');
  }

  /// The export folder the editor chose for the project called [name].
  Future<Directory> exportFolder(WidgetTester tester, String name) async =>
      Directory('${(await folderOf(tester, name)).directory.path}/export');

  boundedTestWidgets(
    'the editor exports a short project: the movie reaches the gallery, '
    'plays back, and the temporary file is gone',
    (WidgetTester tester) async {
      if (!await skipUnlessTheKeepingStands(tester)) {
        return;
      }
      await start(tester);
      await openAndFill(tester, 'Movie Night', 4);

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
      final Directory export = await exportFolder(tester, 'Movie Night');
      expect(
        await tester.runAsync<List<String>>(() async => namesIn(export)),
        isEmpty,
        reason: 'the editor took its temporary movie back after the save',
      );

      // What the gallery was handed is a real movie: long, an MP4 at the head, and below, by an
      // engine that never saw this export, a real picture, a real length, a real codec, and a
      // real frame.
      final File played = gallery.held;
      final Uint8List head = played.readAsBytesSync();
      expect(head.length, greaterThan(1000));
      // An MP4 file's first box is its `ftyp`.
      expect(String.fromCharCodes(head.sublist(4, 8)), 'ftyp');

      // The frame the gallery read off the movie while it held it: shown by the pane as pixels of
      // its own, and the colour the movie was rendered of — the picture of the saved movie, read
      // off the movie, and not of whatever the project is edited into after.
      final Uint8List poster = gallery.frame!;
      final (ui.Image posterImage, Uint8List posterPixels) = (await tester
          .runAsync(() async {
            final ui.Image image = await decodePng(poster);
            final ByteData? data = await answered(
              image.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
              'the gallery\'s frame, read back as pixels',
            );
            return (image, data!.buffer.asUint8List());
          }))!;
      final int centre =
          ((posterImage.height ~/ 2) * posterImage.width +
              posterImage.width ~/ 2) *
          4;
      for (final (int got, int want) in <(int, int)>[
        (posterPixels[centre], (0.85 * 255).round()),
        (posterPixels[centre + 1], (0.35 * 255).round()),
        (posterPixels[centre + 2], (0.1 * 255).round()),
      ]) {
        expect(
          (got - want).abs(),
          lessThan(48),
          reason: 'the frame shown is a frame of the movie, in its own colour',
        );
      }
      posterImage.dispose();

      await tester.runAsync(() async {
        final String container = '${scratch.path}/playback';
        final EffectsDocument viewer = await made(
          EffectsDocument.start(folders: foldersIn(container)),
          'the document that plays the movie back',
          end: (held) => held.dispose(),
        );
        final Object? imported = await answered(
          viewer.engine.file.import_(paths: <String>[played.path]),
          'the movie, imported',
        );
        final Object? item =
            ((imported! as Map<String, Object?>)['items']! as List<Object?>)
                .single;
        final ItemReference footage = ItemReference.id((item! as num).toInt());
        final Map<String, Object?> probed =
            (await answered(
                  viewer.engine.item.metadata(item: footage),
                  'the movie\'s metadata',
                ))!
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
        final Object? shown = await answered(
          viewer.engine.comp.new_(
            name: 'Playback',
            width: 640,
            height: 360,
            frameRate: 30,
            duration: 4,
          ),
          'the composition the movie plays in',
        );
        final ItemReference comp = ItemReference.id(
          ((shown! as Map<String, Object?>)['comp']! as num).toInt(),
        );
        await answered(
          viewer.engine.layer.addItem(item: footage, time: 0),
          'the movie laid over its composition',
        );
        final FrameData frame = await answered(
          viewer.engine.frameBytes(comp: comp),
          'a frame of the movie, played',
        );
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
      });
    },
  );

  boundedTestWidgets(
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
      await settleFrames(tester, 'the Cancel button made visible');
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

  boundedTestWidgets(
    'an export the editor cannot even start says so in words and leaves '
    'nothing where it would have written',
    (WidgetTester tester) async {
      await start(tester);
      await makeProject(tester, 'Nowhere');
      await tester.runAsync(() async {
        final EffectsDocument open = (await answered(
          EffectsDocument.running(),
          'the running documents',
        )).single;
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
      await settleFrames(tester, 'the Export button made visible');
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

  boundedTestWidgets(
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
        final EffectsDocument open = (await answered(
          EffectsDocument.running(),
          'the running documents',
        )).single;
        return answered(open.engine.recovery(), 'the engine\'s recovery');
      }))!;
      expect(found.removed, isEmpty);
    },
  );
}

/// A PNG's bytes made an image of: the decoder is the same one Flutter paints a frame with.
Future<ui.Image> decodePng(Uint8List png) async {
  final ui.Codec codec = await answered(
    ui.instantiateImageCodec(png),
    'the PNG\'s decoder',
  );
  final ui.Image image = (await answered(
    codec.getNextFrame(),
    'the PNG\'s picture, decoded',
  )).image;
  codec.dispose();
  return image;
}
