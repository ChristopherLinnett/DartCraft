// The editor's history over a running EffectCraft engine: edits made through the editor's screens,
// taken back, brought forward and jumped to by the bar and by the list, with the editor's other
// parts following; what an undo asked during a drag, and one asked while the app knows an export to
// be running, take back and say; and what a cancelled drag, and one whose later call the engine
// refuses, leave on the history. Nothing in this file asks which platform it runs on.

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
import 'every_slice.dart' show opacity;
import 'support.dart';

/// What a test of a drag opens: a new project's document, a composition made in it, the one
/// solid in that composition, and the composition's slices.
typedef SolidScene = ({
  EffectsDocument document,
  int composition,
  int layer,
  CompositionSlices slices,
});

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  setUp(() => scratch = Directory.systemTemp.createTempSync('history-'));
  tearDown(() => scratch.deleteSync(recursive: true));

  /// Starts the editor with its projects and its engine's folders in one container: the engine
  /// reads and writes only inside the one it was started in.
  Future<void> start(WidgetTester tester) async {
    final String container = '${scratch.path}/container';
    await mountFrame(
      tester,
      EditorApp(
        environment: Future<EditorEnvironment>.value(
          EditorEnvironment(
            store: ProjectStore(Directory('$container/projects')),
            startDocument: () {
              final dispose = endsOnce(
                (EffectsDocument late) => late.dispose(),
              );
              return made(
                startOnlyDocument(folders: foldersIn(container)),
                'the document the editor opens',
                end: dispose,
              );
            },
            mediaSources: const <BundledSamples>[BundledSamples()],
          ),
        ),
      ),
      'the editor laid out on the screen, its first frame drawn',
    );
    await until(tester, find.text('New project'));
  }

  /// Opens a new project called [name] and answers the document of its engine.
  Future<EffectsDocument> openNew(WidgetTester tester, String name) async {
    await start(tester);
    await makeProject(tester, name);
    return (await answered(
      EffectsDocument.running(),
      'the running documents',
    )).single;
  }

  /// Shows the pane called [title], which stands under a tab where the screen is too narrow to
  /// show every pane.
  Future<void> showPane(WidgetTester tester, String title) async {
    final Finder tab = find.widgetWithText(Tab, title);
    if (tab.evaluate().isNotEmpty) {
      await tester.ensureVisible(tab);
      await tester.tap(tab);
      await settleFrames(tester, 'the $title pane, shown');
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
    await settleFrames(tester, 'the message, taken away');
  }

  Future<void> untilSaid(WidgetTester tester, String words) =>
      waitFor(tester, () => said(tester) == words, 'the message "$words"');

  /// Presses the button or the row [target] and waits until [words] is said: what the bar's
  /// buttons and the list's rows do when pressed is the one thing, and is asked the one way.
  Future<void> press(WidgetTester tester, Finder target, String words) async {
    await clearSaid(tester);
    await tester.tap(target);
    await untilSaid(tester, words);
    await settleFrames(tester, 'the rest after "$words" was said');
  }

  /// The place, in their order, of the row that stands for the state the document is in.
  int currentIndex(WidgetTester tester) =>
      rows(tester).indexWhere((HistoryStep step) => step.isCurrent);

  /// The engine's words for refusing [call]: the message of the typed failure it answers it
  /// with, which no test copies out.
  Future<String> refused(Future<String> Function() call) async =>
      (await refusalOf<CraftException>(
        call(),
        'the step that was to be refused',
      )).message;

  final Finder undo = find.widgetWithIcon(IconButton, Icons.undo);
  final Finder redo = find.widgetWithIcon(IconButton, Icons.redo);
  final Finder branchRow = find.byWidgetPredicate(
    (Widget widget) => widget is HistoryRow && widget.step.depth > 0,
  );

  /// Draws frames while the engine answers, which takes no frame of its own.
  Future<void> frames(WidgetTester tester, int count) async {
    for (int frame = 0; frame < count; frame++) {
      await spend(
        const Duration(milliseconds: 50),
        'the real time frame $frame gives the engine',
      );
      await pumpFrame(
        tester,
        'frame $frame of the frames drawn while the engine answers',
        after: const Duration(milliseconds: 20),
      );
    }
  }

  /// Makes a composition of [seconds] seconds with a solid in it, in [document]'s engine, and
  /// answers its id.
  Future<int> makeComposition(
    WidgetTester tester,
    EffectsDocument document,
    int seconds,
  ) async {
    final Object? made = await answered(
      document.engine.comp.new_(
        name: 'Made',
        width: 640,
        height: 360,
        frameRate: 30,
        duration: seconds,
      ),
      'the composition made',
    );
    await answered(
      document.engine.layer.newSolid(
        name: 'Fill',
        color: const RgbColor(0.2, 0.4, 0.6),
      ),
      'the solid filling it',
    );
    return ((made! as Map<Object?, Object?>)['comp']! as num).toInt();
  }

  /// Listens to [slice] for the rest of the test, so that every round of its document reads it.
  T listened<T extends Listenable>(T slice) {
    void listener() {}
    slice.addListener(listener);
    addTearDown(() => slice.removeListener(listener));
    return slice;
  }

  /// Opens a new project called [name] and makes a composition of four seconds with a solid in
  /// it, and answers them once the document has read them. Every round reads the composition's
  /// layers and the history, whichever panes are shown.
  Future<SolidScene> openWithSolid(WidgetTester tester, String name) async {
    final EffectsDocument document = await openNew(tester, name);
    final int composition = await makeComposition(tester, document, 4);
    final CompositionSlices slices = document.composition(composition);
    listened(slices.layers);
    listened(document.history);
    await answered(document.refresh(), 'the document read again');
    return (
      document: document,
      composition: composition,
      layer: slices.layers.value!.layers.single.id,
      slices: slices,
    );
  }

  boundedTestWidgets(
    'edits are undone, redone and jumped to by the bar and the list, '
    'with the media and the Save button following, and an edit after an '
    'undo leaves the undone one as a branch',
    (WidgetTester tester) async {
      final EffectsDocument document = await openNew(tester, 'Steps');
      await showPane(tester, 'History');
      expect(labels(tester), <String>['Original']);
      expect(find.byTooltip('Nothing to undo'), findsOneWidget);
      expect(find.byTooltip('Nothing to redo'), findsOneWidget);
      // The refusals are the engine's own words, taken from its own typed failure: the test names
      // no command and copies no sentence of the engine's.
      final String undoRefused = await refused(document.undo);
      final String redoRefused = await refused(document.redo);
      await press(tester, undo, undoRefused);
      await press(tester, redo, redoRefused);

      await showPane(tester, 'Media');
      await importSample(tester, 'sample_image.png');
      await importSample(tester, 'sample_audio.wav');
      expect(canSave(tester), isTrue);
      await showPane(tester, 'History');
      // Every row is the engine's: one for each import, in the engine's own words.
      expect(<String>[
        for (final HistoryStep step in document.history.value!.steps)
          step.label,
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
      expect(
        currentIndex(tester),
        1,
        reason: 'one step ahead, and not the last',
      );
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
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'an undo while a drag runs is the engine\'s: it takes back the '
    'drag\'s step so far, and the drag goes on in a step of its own',
    (WidgetTester tester) async {
      final SolidScene scene = await openWithSolid(tester, 'Drag');
      final TimelineController timeline = TimelineController(scene.document);
      addTearDown(timeline.dispose);
      await showPane(tester, 'History');

      final DocumentGesture<double> drag = timeline.beginMove(
        composition: scene.composition,
        layers: <int>[scene.layer],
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
      await answered(drag.end(), 'the drag\'s end, its edit answered');
      await frames(tester, 5);
      expect(current(tester), 'Layer Timing');
      expect(find.byTooltip('Nothing to redo'), findsOneWidget);
      expect(
        find.descendant(of: branchRow, matching: find.text('on a branch')),
        findsOneWidget,
        reason: 'the step the undo took back is left behind by the drag\'s own',
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a drag cancelled after two calls the engine took leaves its step as the '
    'one step ahead of the history, which the bar\'s Redo brings back with '
    'the value the drag had reached',
    (WidgetTester tester) async {
      final SolidScene scene = await openWithSolid(tester, 'Cancel');
      final TimelineController timeline = TimelineController(scene.document);
      addTearDown(timeline.dispose);
      await showPane(tester, 'History');
      double inPoint() => scene.slices.layers.value!.layers.single.inPoint;
      final double began = inPoint();

      final DocumentGesture<double> drag = timeline.beginMove(
        composition: scene.composition,
        layers: <int>[scene.layer],
        frameRate: 30,
      )..update(0.5);
      await waitFor(
        tester,
        () => drag.answered == 1,
        'the drag\'s first call, answered',
      );
      drag.update(1);
      await waitFor(
        tester,
        () => drag.answered == 2,
        'the drag\'s second call, answered',
      );
      expect(
        await answered(drag.cancel(), 'the cancel of the drag'),
        isTrue,
        reason: 'the cancel took the drag\'s step back',
      );
      // A cancel ends once a round has read every slice, so they hold what the engine does.
      final HistoryState cancelled = scene.document.history.value!;
      expect(cancelled.currentStep.label, 'New Solid');
      expect(
        <String>[
          for (final HistoryStep step in cancelled.steps)
            if (step.isFuture) step.label,
        ],
        <String>['Layer Timing'],
        reason: 'one step stands ahead of the cursor: the drag\'s',
      );
      expect(inPoint(), began);

      await press(tester, redo, 'Redone: Layer Timing');
      await answered(scene.document.refresh(), 'the document read again');
      expect(
        inPoint(),
        began + 1,
        reason: 'the redo brings back where the drag had moved the layer to',
      );
      expect(scene.document.history.value!.canRedo, isFalse);
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a drag whose third call the engine refuses, after two it took, keeps '
    'what the engine took as one step at the history\'s cursor with none '
    'ahead, which the bar\'s one Undo takes back, and its end throws the '
    'refusal in the engine\'s words',
    (WidgetTester tester) async {
      final SolidScene scene = await openWithSolid(tester, 'Refused');
      final DocumentSlice<PropertyState> held = listened(
        scene.document
            .composition(scene.composition)
            .layer(scene.layer)
            .property(opacity),
      );
      await answered(scene.document.refresh(), 'the opacity read');
      double value() => (held.value!.value! as num).toDouble();
      final double began = value();
      final int steps = scene.document.history.value!.steps.length;
      final InspectorController inspector = InspectorController(scene.document);
      addTearDown(inspector.dispose);
      await showPane(tester, 'History');

      final DocumentGesture<Object> drag = inspector.beginValue(
        composition: scene.composition,
        layer: scene.layer,
        path: opacity,
        from: began,
      )..update(40);
      await waitFor(
        tester,
        () => drag.answered == 1,
        'the drag\'s first call, answered',
      );
      drag.update(60);
      await waitFor(
        tester,
        () => drag.answered == 2,
        'the drag\'s second call, answered',
      );
      // A drag of a value is given none as it is given any other value, and a property that
      // holds a number cannot hold none: the engine refuses that call, `prop.set`, as it comes.
      drag.update(jsonNull);
      final CraftException refusal = await refusalOf<CraftException>(
        drag.end(),
        'the end of the drag whose third call the engine refused',
      );
      expect(drag.error.value, same(refusal));
      expect(drag.answered, 2);

      // An end ends once a round has read every slice, so they hold what the engine does.
      final HistoryState refused = scene.document.history.value!;
      expect(
        refused.steps,
        hasLength(steps + 1),
        reason: 'the two calls the engine took are one step',
      );
      expect(refused.currentStep.label, 'Change Property');
      expect(
        refused.canRedo,
        isFalse,
        reason: 'nothing of the drag was taken back, so none of it is ahead',
      );
      expect(value(), 60, reason: 'the last value the engine took stands');

      await press(tester, undo, 'Undone: Change Property');
      await answered(scene.document.refresh(), 'the document read again');
      expect(value(), began, reason: 'one undo takes the whole drag back');
      expect(scene.document.history.value!.currentStep.label, 'New Solid');

      // The words are the engine's: those it refuses the same value with when it is asked alone.
      expect(
        refusal.message,
        (await refusalOf<CraftException>(
          scene.document.engine.prop.set_(
            layer: ItemReference.id(scene.layer),
            path: opacity,
            value: jsonNull,
          ),
          'the same value, asked of the engine alone',
        )).message,
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'an undo asked while the app knows an export to be running takes back '
    'the export\'s own step, and the message says an export was running',
    (WidgetTester tester) async {
      final EffectsDocument document = await openNew(tester, 'Render');
      // Long enough that what the app knows at the first report is what it knows at the tap too:
      // on both platforms several seconds pass between this export's first report and its own
      // answer crossing back, so the tap falls between the two and not by luck.
      final int comp = await makeComposition(tester, document, 120);
      await answered(document.refresh(), 'the document read again');
      await showPane(tester, 'History');
      final Directory out = Directory('${scratch.path}/container/out')
        ..createSync(recursive: true);

      final EngineJob job = (await answered(
        document.engine.export(
          comp: ItemReference.number(comp),
          output: '${out.path}/shot.png',
          format: RenderQueueAddFormat.png,
        ),
        'the export asked of the engine',
      ))!;
      // Every report as it crosses, counted off the stream they come on and not off a snapshot.
      final List<Progress> reports = <Progress>[];
      unawaited(job.progress.forEach(reports.add));
      // The message's claim is that an export was running when the undo was asked. What the app
      // has of that at the asking: the export's own reports have crossed — frames counted, the
      // composition's last still behind — and its answer has not. So the wait is on the reports
      // as they cross, and the check below on the answer not having crossed.
      await waitFor(tester, () {
        final Progress? report = reports.isEmpty ? null : reports.last;
        return report != null && report.total > 0 && report.done < report.total;
      }, 'the engine\'s first report of the export mid-render');
      // The export's own answer, watched as it comes and waited for by nothing here.
      var exportEnded = false;
      unawaited(
        job.result.then<void>(
          (_) => exportEnded = true,
          onError: (Object _) => exportEnded = true,
        ),
      );
      await clearSaid(tester);
      await tester.tap(undo);
      // The app's view at the tap: an export is running, and its own answer is not among what
      // has reached Dart.
      expect(
        exportEnded,
        isFalse,
        reason:
            'the export\'s own answer has not reached Dart when the undo is '
            'asked',
      );
      // Then the undo's own answer, and the export's. The two are answers of two calls and
      // cross in either order: the test waits for the undo's message first and then for the
      // job's own, and claims no order of the engine between them.
      await untilSaid(
        tester,
        'Undone: Add to Render Queue, an export was running',
      );
      await answered(job.result, 'the export answering its own end');
      expect(document.jobs.value!.exports.single.phase, ExportPhase.succeeded);
      // And the history's own words: the step taken back is the export's, and the redo names it.
      await answered(document.refresh(), 'the document read again');
      await frames(tester, 3);
      expect(current(tester), 'New Solid');
      expect(find.byTooltip('Redo Add to Render Queue'), findsOneWidget);
    },
    timeout: testLimit,
  );
}
