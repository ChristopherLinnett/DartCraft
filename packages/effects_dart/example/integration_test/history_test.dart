// The editor's history over a running EffectCraft engine: edits made through the editor's screens,
// taken back, brought forward and jumped to by the bar and by the list, with the editor's other
// parts following, and what the engine does with an undo while a drag runs and while an export
// renders. Nothing in this file asks which platform it runs on.

import 'dart:async';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/editor_environment.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/editor_app.dart';
import 'package:effects_dart_example/editor/history/history_pane.dart';
import 'package:effects_dart_example/editor/media/bundled_samples.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_steps.dart';
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  setUp(() => scratch = Directory.systemTemp.createTempSync('history-'));
  tearDown(() => scratch.deleteSync(recursive: true));

  /// Starts the editor with its projects and its engine's folders in one container: the engine
  /// reads and writes only inside the one it was started in.
  Future<void> start(WidgetTester tester) async {
    final String container = '${scratch.path}/container';
    await tester.pumpWidget(
      EditorApp(
        environment: Future<EditorEnvironment>.value(
          EditorEnvironment(
            store: ProjectStore(Directory('$container/projects')),
            startDocument: () =>
                startOnlyDocument(folders: foldersIn(container)),
            mediaSources: const <BundledSamples>[BundledSamples()],
          ),
        ),
      ),
    );
    await until(tester, find.text('New project'));
  }

  /// Opens a new project called [name] and answers the document of its engine.
  Future<EffectsDocument> openNew(WidgetTester tester, String name) async {
    await start(tester);
    await makeProject(tester, name);
    return (await EffectsDocument.running()).single;
  }

  /// Shows the pane called [title], which stands under a tab where the screen is too narrow to
  /// show every pane.
  Future<void> showPane(WidgetTester tester, String title) async {
    final Finder tab = find.widgetWithText(Tab, title);
    if (tab.evaluate().isNotEmpty) {
      await tester.ensureVisible(tab);
      await tester.tap(tab);
      await tester.pumpAndSettle();
    }
  }

  /// The history's rows, in their order.
  List<HistoryStep> rows(WidgetTester tester) => <HistoryStep>[
    for (final HistoryRow row in tester.widgetList<HistoryRow>(
      find.byType(HistoryRow),
    ))
      row.step,
  ];

  /// The labels of the history's rows, in their order.
  List<String> labels(WidgetTester tester) => <String>[
    for (final HistoryStep step in rows(tester)) step.label,
  ];

  /// The label of the row that stands for the state the document is in.
  String current(WidgetTester tester) =>
      rows(tester).singleWhere((HistoryStep step) => step.isCurrent).label;

  /// What the message at the foot of the screen says, or `null` when there is none.
  String? said(WidgetTester tester) {
    final Finder bar = find.byType(SnackBar);
    if (bar.evaluate().isEmpty) return null;
    return tester
        .widget<Text>(find.descendant(of: bar, matching: find.byType(Text)))
        .data;
  }

  /// Takes away the message at the foot of the screen, so the next one is the next one's.
  Future<void> clearSaid(WidgetTester tester) async {
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
        .clearSnackBars();
    await tester.pumpAndSettle();
  }

  Future<void> untilSaid(WidgetTester tester, String words) =>
      waitFor(tester, () => said(tester) == words, 'the message "$words"');

  /// Presses the button or the row [target] and waits until [words] is said: what the bar's
  /// buttons and the list's rows do when pressed is the one thing, and is asked the one way.
  Future<void> press(WidgetTester tester, Finder target, String words) async {
    await clearSaid(tester);
    await tester.tap(target);
    await untilSaid(tester, words);
    await tester.pumpAndSettle();
  }

  /// The place, in their order, of the row that stands for the state the document is in.
  int currentIndex(WidgetTester tester) =>
      rows(tester).indexWhere((HistoryStep step) => step.isCurrent);

  /// The engine's words for refusing [call]: the message of the typed failure it answers it
  /// with, which no test copies out.
  Future<String> refused(Future<String> Function() call) async {
    try {
      await call();
    } on CraftException catch (failure) {
      return failure.message;
    }
    throw StateError('the engine took a step where it was to refuse');
  }

  final Finder undo = find.widgetWithIcon(IconButton, Icons.undo);
  final Finder redo = find.widgetWithIcon(IconButton, Icons.redo);
  final Finder branchRow = find.byWidgetPredicate(
    (Widget widget) => widget is HistoryRow && widget.step.depth > 0,
  );

  /// Draws frames while the engine answers, which takes no frame of its own.
  Future<void> frames(WidgetTester tester, int count) async {
    for (int frame = 0; frame < count; frame++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  /// Makes a composition of [seconds] seconds with a solid in it, in [document]'s engine, and
  /// answers its id.
  Future<int> makeComposition(
    WidgetTester tester,
    EffectsDocument document,
    int seconds,
  ) async {
    final Object? made = await tester.runAsync<Object?>(
      () => document.engine.comp.new_(
        name: 'Made',
        width: 640,
        height: 360,
        frameRate: 30,
        duration: seconds,
      ),
    );
    await tester.runAsync(
      () => document.engine.layer.newSolid(
        name: 'Fill',
        color: const RgbColor(0.2, 0.4, 0.6),
      ),
    );
    return ((made! as Map<Object?, Object?>)['comp']! as num).toInt();
  }

  testWidgets('edits are undone, redone and jumped to by the bar and the list, '
      'with the media and the Save button following, and an edit after an '
      'undo leaves the undone one as a branch', (WidgetTester tester) async {
    final EffectsDocument document = await openNew(tester, 'Steps');
    await showPane(tester, 'History');
    expect(labels(tester), <String>['Original']);
    expect(find.byTooltip('Nothing to undo'), findsOneWidget);
    expect(find.byTooltip('Nothing to redo'), findsOneWidget);
    // The refusals are the engine's own words, taken from its own typed failure: the test names
    // no command and copies no sentence of the engine's.
    final String undoRefused = (await tester.runAsync(
      () => refused(document.undo),
    ))!;
    final String redoRefused = (await tester.runAsync(
      () => refused(document.redo),
    ))!;
    await press(tester, undo, undoRefused);
    await press(tester, redo, redoRefused);

    await showPane(tester, 'Media');
    await importSample(tester, 'sample_image.png');
    await importSample(tester, 'sample_audio.wav');
    expect(canSave(tester), isTrue);
    await showPane(tester, 'History');
    // Every row is the engine's: one for each import, in the engine's own words.
    expect(<String>[
      for (final HistoryStep step in document.history.value!.steps) step.label,
    ], labels(tester));
    expect(labels(tester), hasLength(3));
    final String imported = labels(tester).last;
    expect(find.byTooltip('Undo $imported'), findsOneWidget);

    // An undo takes back the step the bar names, and the media follows.
    await press(tester, undo, 'Undone: $imported');
    expect(current(tester), labels(tester)[1]);
    expect(find.byTooltip('Redo $imported'), findsOneWidget);
    await showPane(tester, 'Media');
    expect(mediaRow('sample_image.png'), findsOneWidget);
    expect(mediaRow('sample_audio.wav'), findsNothing);

    await showPane(tester, 'History');
    await press(tester, redo, 'Redone: $imported');
    await showPane(tester, 'Media');
    expect(mediaRow('sample_audio.wav'), findsOneWidget);

    // A tap on the first state goes there: no media, as at the start.
    await showPane(tester, 'History');
    await press(tester, find.byType(HistoryRow).first, 'Went to: Original');
    expect(current(tester), 'Original');
    expect(find.byTooltip('Nothing to undo'), findsOneWidget);
    // There the redo names the step the row next after the current one shows. The engine gives
    // the two imports one word, so no name tells them apart: the redo, and what it brings back,
    // is what says which step it took.
    expect(find.byTooltip('Redo ${labels(tester)[1]}'), findsOneWidget);
    await showPane(tester, 'Media');
    expect(find.text('No media in this project yet'), findsOneWidget);

    // And the redo makes just the step it names: one step forward from where the jump went, the
    // one image back and not the other, and never the last of all at once.
    await showPane(tester, 'History');
    await press(tester, redo, 'Redone: ${labels(tester)[1]}');
    expect(currentIndex(tester), 1, reason: 'one step ahead, and not the last');
    await showPane(tester, 'Media');
    expect(mediaRow('sample_image.png'), findsOneWidget);
    expect(mediaRow('sample_audio.wav'), findsNothing);

    // And the last of all next, where both are back.
    await showPane(tester, 'History');
    await press(tester, redo, 'Redone: ${labels(tester).last}');
    expect(currentIndex(tester), labels(tester).length - 1);
    await showPane(tester, 'Media');
    expect(mediaRow('sample_image.png'), findsOneWidget);
    expect(mediaRow('sample_audio.wav'), findsOneWidget);

    // An edit after an undo keeps the undone step as a branch, which no redo reaches and a tap on
    // its row does.
    await showPane(tester, 'History');
    await press(tester, undo, 'Undone: $imported');
    await showPane(tester, 'Media');
    await importSample(tester, 'sample_video.mp4');
    await showPane(tester, 'History');
    expect(find.byTooltip('Nothing to redo'), findsOneWidget);
    expect(document.history.value!.branches, 1);
    expect(
      find.descendant(of: branchRow, matching: find.text('on a branch')),
      findsOneWidget,
    );
    await press(tester, branchRow, 'Went to: $imported');
    await showPane(tester, 'Media');
    expect(mediaRow('sample_audio.wav'), findsOneWidget);
    expect(mediaRow('sample_video.mp4'), findsNothing);
  });

  testWidgets('an undo while a drag runs is the engine\'s: it takes back the '
      'drag\'s step so far, and the drag goes on in a step of its own', (
    WidgetTester tester,
  ) async {
    final EffectsDocument document = await openNew(tester, 'Drag');
    final int comp = await makeComposition(tester, document, 4);
    final CompositionSlices slices = document.composition(comp);
    void listener() {}
    slices.layers.addListener(listener);
    addTearDown(() => slices.layers.removeListener(listener));
    await tester.runAsync(document.refresh);
    final int layer = slices.layers.value!.layers.single.id;
    final TimelineController timeline = TimelineController(document);
    addTearDown(timeline.dispose);
    await showPane(tester, 'History');

    final DocumentGesture<double> drag = timeline.beginMove(
      composition: comp,
      layers: <int>[layer],
      frameRate: 30,
    )..update(0.5);
    await waitFor(
      tester,
      () => labels(tester).contains('Layer Timing'),
      'the drag\'s step',
    );
    expect(current(tester), 'Layer Timing');

    await press(tester, undo, 'Undone: Layer Timing');
    expect(current(tester), 'New Solid');

    // The drag goes on, and what it does after the undo is a step of its own.
    drag.update(1);
    await waitFor(
      tester,
      () =>
          labels(tester)
              .where((String name) => name == 'Layer Timing')
              .length ==
          2,
      'the drag\'s next step',
    );
    await tester.runAsync(drag.end);
    await frames(tester, 5);
    expect(current(tester), 'Layer Timing');
    expect(find.byTooltip('Nothing to redo'), findsOneWidget);
    expect(
      find.descendant(of: branchRow, matching: find.text('on a branch')),
      findsOneWidget,
      reason: 'the step the undo took back is left behind by the drag\'s own',
    );
  });

  testWidgets(
    'an undo while an export renders is the engine\'s: it is answered '
    'once the export has ended, takes back the export\'s own step, and says '
    'an export was running',
    (WidgetTester tester) async {
      final EffectsDocument document = await openNew(tester, 'Render');
      // Long enough that none of what follows is a race: this render runs for seconds on any
      // platform, while what the test proves after the undo takes four report gaps of its own.
      final int comp = await makeComposition(tester, document, 120);
      await tester.runAsync(document.refresh);
      await showPane(tester, 'History');
      final Directory out = Directory('${scratch.path}/container/out')
        ..createSync(recursive: true);

      final EngineJob job = (await tester.runAsync(
        () => document.engine.export(
          comp: ItemReference.id(comp),
          output: '${out.path}/shot.png',
          format: RenderQueueAddFormat.png,
        ),
      ))!;
      // Every report as it crosses, counted off the stream they come on and not off a snapshot.
      final List<Progress> reports = <Progress>[];
      unawaited(job.progress.forEach(reports.add));
      // That the export is rendering at all is what the engine alone can say, and it says it by
      // its own reports: frames counted, with the composition's last still behind. The
      // document's snapshot alone could say `running` of an export that had ended.
      await waitFor(tester, () {
        final Progress? report = reports.isEmpty ? null : reports.last;
        return report != null && report.total > 0 && report.done < report.total;
      }, 'the engine\'s first report of the export mid-render');
      var exportEnded = false;
      unawaited(
        job.result.then<void>(
          (_) => exportEnded = true,
          onError: (Object _) => exportEnded = true,
        ),
      );
      await clearSaid(tester);
      await tester.tap(undo);
      expect(
        exportEnded,
        isFalse,
        reason:
            'the export\'s own answer has not reached Dart when the undo is '
            'asked',
      );
      // What reached Dart a moment ago proves nothing on its own: a report below the total and an
      // answer that has not crossed are both still things in transit. Order is what proves, and
      // what Dart and the host send each other crosses in order. So the undo is followed, on the
      // same road, by a question the host answers from its own table without a turn of the
      // engine: a list of the engines it holds running, which it therefore answers while the
      // engine renders. Once that is answered, the host has the undo that was asked before it.
      final List<CraftEngine>? hostsEngines = await tester.runAsync(
        () => CraftEngine.running().timeout(
          patience,
          onTimeout: () => throw TestFailure(
            'the host did not answer a list of its own engines while an export '
            'rendered',
          ),
        ),
      );
      expect(
        hostsEngines,
        isNotNull,
        reason:
            'the host answered the list, and so had the undo asked before it',
      );
      expect(
        hostsEngines!,
        isNotEmpty,
        reason:
            'the engine the undo was asked of is one the host holds running',
      );
      // Then the reports that cross after that answer. The host sends a job one report at most
      // every 16 ms, and sends nothing for an export once it has ended: at most one or two of
      // the reports already on their way when the host took the undo can still cross after the
      // answer. Four that cross after it, each counting ahead of the one before and none of them
      // the whole, can only be a render that ran on with the undo in the host's hands — an
      // export that had ended before the undo got there says no more about itself.
      final int answeredAt = reports.length;
      await waitFor(tester, () {
        if (reports.length - answeredAt < 4) return false;
        for (int report = answeredAt; report <= answeredAt + 3; report++) {
          if (reports[report].done >= reports[report].total) return false;
          if (report > answeredAt &&
              reports[report].done <= reports[report - 1].done) {
            return false;
          }
        }
        return true;
      }, 'four reports ahead of each other after the host had the undo');
      // And then the undo's own answer: the engine takes the step once it is done rendering, so
      // this is said only once the export has ended at the engine. The undo's reply and the
      // export's own cross in either order, being answers of two calls of the host, so the test
      // hears the undo's word first and then the job's own.
      await untilSaid(
        tester,
        'Undone: Add to Render Queue, an export was running',
      );
      await tester.runAsync(() => job.result);
      expect(document.jobs.value!.exports.single.phase, ExportPhase.succeeded);
      await tester.runAsync(document.refresh);
      await frames(tester, 3);
      expect(current(tester), 'New Solid');
      expect(find.byTooltip('Redo Add to Render Queue'), findsOneWidget);
    },
  );
}
