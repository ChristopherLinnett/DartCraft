// The editor's history part with no device: its bar and its list over an engine that stands in for
// one and keeps a history of its own. `integration_test/history_test.dart` runs it over a real one.

import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/editor_environment.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/history/history_pane.dart';
import 'package:effects_dart_example/editor/shell/workspace_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/sent_params.dart';
import 'drawing.dart';
import 'stand_in_engine.dart';

void main() {
  late Directory root;
  late ProjectStore store;
  var projectIsDirty = false;

  setUp(() {
    projectIsDirty = false;
    root = Directory.systemTemp.createTempSync('history-');
    store = ProjectStore(Directory('${root.path}/projects'));
  });
  tearDown(() => root.deleteSync(recursive: true));

  /// What the engine was asked to run, by command and parameters, in order.
  List<Map<String, Object?>> ranOn(StandInEngine engine) =>
      <Map<String, Object?>>[
        for (final String request in engine.sent)
          if (request.startsWith('exec '))
            jsonDecode(request.substring(request.indexOf(' ')))
                as Map<String, Object?>,
      ];

  /// An engine whose history is [history], which refuses [undo] with [refusal] when it is given.
  StandInEngine engineOver(StandInHistory history) => StandInEngine(
    (String method, Map<String, Object?> params) => switch (method) {
      'exec' => history.command(
        params['command']! as String,
        SentParams(params['params']! as Map<String, Object?>),
      ),
      _ => null,
    },
    tools: (String tool, Map<String, Object?> arguments) => switch (tool) {
      EngineTools.getProject => <String, Object?>{
        'path': null,
        'dirty': projectIsDirty,
        'bitDepth': '8',
        'items': <Object?>[],
      },
      _ => history.tool(tool, arguments),
    },
  );

  /// Opens the workspace of a new project over [engine], on a screen of [size].
  Future<EffectsDocument> open(
    WidgetTester tester,
    StandInEngine engine,
    Size size,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ProjectFolder folder =
        await tester.runAsync(() => store.create('Open')) ??
        (throw StateError('the project never came'));
    late final EffectsDocument document;
    await tester.pumpWidget(
      EditorScope(
        environment: EditorEnvironment(
          store: store,
          startDocument: () async => document = EffectsDocument(engine),
        ),
        child: MaterialApp(home: WorkspaceScreen(folder: folder)),
      ),
    );
    await drawUntil(tester, () => undoButton.evaluate().isNotEmpty);
    await showPane(tester);
    await drawUntil(
      tester,
      () => find.byType(HistoryRow).evaluate().isNotEmpty,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(document.dispose);
    });
    return document;
  }

  for (final (String screen, Size size) in <(String, Size)>[
    ('a phone', const Size(360, 640)),
    ('a tablet', const Size(1280, 800)),
  ]) {
    group('on $screen', () {
      testWidgets('the steps are the engine\'s, in its order, with the one the '
          'document is in marked and those ahead told apart', (
        WidgetTester tester,
      ) async {
        final StandInHistory history = StandInHistory(<String>[
          'Original',
          'New Solid',
          'Move Layer',
        ]);
        final StandInEngine engine = engineOver(history);
        final EffectsDocument document = await open(tester, engine, size);
        expect(labels(tester), <String>['Original', 'New Solid', 'Move Layer']);
        expect(selected(tester), <String>['Move Layer']);

        history.command(
          EngineCommandIds.editUndo,
          SentParams(const <String, Object?>{}),
        );
        await tester.runAsync(document.refresh);
        await tester.pump();
        expect(selected(tester), <String>['New Solid']);
        expect(
          tester.widget<ListTile>(rowOf('Move Layer')).subtitle,
          isA<Text>().having((Text t) => t.data, 'data', 'ahead'),
        );
      });

      testWidgets('undo and redo are named by the steps the engine takes, and '
          'ask the engine and say which it took', (WidgetTester tester) async {
        final StandInEngine engine = engineOver(
          StandInHistory(<String>[
            'Original',
            'New Solid',
            'Move Layer',
            'Trim Layer',
          ]),
        );
        await open(tester, engine, size);
        expect(find.byTooltip('Undo Trim Layer'), findsOneWidget);
        expect(find.byTooltip('Nothing to redo'), findsOneWidget);

        await press(tester, undoButton);
        expect(
          ranOn(engine).map((Map<String, Object?> run) => run['command']),
          contains(EngineCommandIds.editUndo),
        );
        expect(said(tester), 'Undone: Trim Layer');
        expect(find.byTooltip('Undo Move Layer'), findsOneWidget);
        expect(find.byTooltip('Redo Trim Layer'), findsOneWidget);
        expect(selected(tester), <String>['Move Layer']);

        // With two steps ahead, a redo takes the nearer.
        await press(tester, undoButton);
        expect(said(tester), 'Undone: Move Layer');
        expect(find.byTooltip('Redo Move Layer'), findsOneWidget);

        await press(tester, redoButton);
        expect(said(tester), 'Redone: Move Layer');
        expect(find.byTooltip('Redo Trim Layer'), findsOneWidget);
        expect(selected(tester), <String>['Move Layer']);
      });

      testWidgets('a tap on a step goes to it, and the step the document is '
          'in goes nowhere', (WidgetTester tester) async {
        final StandInHistory history = StandInHistory(<String>[
          'Original',
          'New Solid',
          'Move Layer',
        ]);
        // The ids the list was read with: the first state's, and the one the document is in.
        final List<Object?> states =
            history.listing['states']! as List<Object?>;
        String idOf(int place) =>
            (states[place]! as Map<String, Object?>)['id']! as String;
        final StandInEngine engine = engineOver(history);
        await open(tester, engine, size);
        await press(tester, rowOf('Move Layer'));
        expect(
          ranOn(engine).where(
            (Map<String, Object?> run) =>
                run['command'] == EngineCommandIds.editHistoryGoto,
          ),
          isEmpty,
        );

        await press(tester, rowOf('Original'));
        expect(
          ranOn(engine)
              .where(
                (Map<String, Object?> run) =>
                    run['command'] == EngineCommandIds.editHistoryGoto,
              )
              .map(
                (Map<String, Object?> run) =>
                    SentParams(run['params']! as Map<String, Object?>),
              ),
          <Object?>[
            <String, Object?>{
              EditHistoryGotoKeys.id: idOf(0),
              EditHistoryGotoKeys.expect: idOf(2),
            },
          ],
        );
        expect(said(tester), 'Went to: Original');
        expect(selected(tester), <String>['Original']);
        expect(find.byTooltip('Nothing to undo'), findsOneWidget);
        expect(find.byTooltip('Redo New Solid'), findsOneWidget);
      });

      testWidgets('with nothing to undo the engine is asked all the same, and '
          'its words are what is said', (WidgetTester tester) async {
        final StandInEngine engine = engineOver(
          StandInHistory(<String>['Original']),
        );
        await open(tester, engine, size);
        expect(find.byTooltip('Nothing to undo'), findsOneWidget);
        expect(find.byTooltip('Nothing to redo'), findsOneWidget);

        await press(tester, undoButton);
        expect(
          said(tester),
          StandInHistory.refused(
            EngineCommandIds.editUndo,
            'nothing to undo',
          ).message,
        );
        await press(tester, redoButton);
        expect(
          said(tester),
          StandInHistory.refused(
            EngineCommandIds.editRedo,
            'nothing to redo',
          ).message,
        );
        expect(selected(tester), <String>['Original']);
      });

      testWidgets('what the engine answers an undo with is said as it is, '
          'and the history stays what the engine lists', (
        WidgetTester tester,
      ) async {
        final StandInHistory history = StandInHistory(<String>[
          'Original',
          'Export',
        ]);
        final CommandFailedException busy = CommandFailedException(
          EngineCommandIds.editUndo,
          'an export is rendering',
          message: '${EngineCommandIds.editUndo}: an export is rendering',
        );
        final StandInEngine engine = StandInEngine(
          (String method, Map<String, Object?> params) =>
              params['command'] == EngineCommandIds.editUndo
              ? throw busy
              : null,
          tools: history.tool,
        );
        await open(tester, engine, size);
        await press(tester, undoButton);
        expect(said(tester), busy.message);
        expect(selected(tester), <String>['Export']);
      });
    });
  }

  testWidgets('a row is built again when the history changes, and not when a '
      'round finds it as it was', (WidgetTester tester) async {
    final StandInHistory history = StandInHistory(<String>[
      'Original',
      'New Solid',
    ]);
    final EffectsDocument document = await open(
      tester,
      engineOver(history),
      const Size(1280, 800),
    );
    int builds = 0;
    debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
      if (element.widget is HistoryRow) builds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    for (int round = 0; round < 3; round++) {
      await tester.runAsync(document.refresh);
      await tester.pump();
    }
    expect(builds, 0, reason: 'the engine listed the same history each round');

    // An edit that changes the project and no step of the history, as a save does, is read by a
    // round too.
    projectIsDirty = true;
    await tester.runAsync(document.refresh);
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.save))
          .onPressed,
      isNotNull,
      reason: 'the round read the project',
    );
    expect(builds, 0, reason: 'the history was the same');

    history.edit('Move Layer');
    await tester.runAsync(document.refresh);
    await tester.pump();
    expect(builds, 3, reason: 'one build of each of the three rows');
    expect(labels(tester), <String>['Original', 'New Solid', 'Move Layer']);
  });
}

/// The labels the rows show, in their order.
List<String> labels(WidgetTester tester) => <String>[
  for (final HistoryRow row in tester.widgetList<HistoryRow>(
    find.byType(HistoryRow),
  ))
    row.step.label,
];

/// The labels of the rows that stand for the state the document is in.
List<String> selected(WidgetTester tester) => <String>[
  for (final HistoryRow row in tester.widgetList<HistoryRow>(
    find.byType(HistoryRow),
  ))
    if (row.step.isCurrent) row.step.label,
];

/// The row of the step called [label].
Finder rowOf(String label) => find.widgetWithText(ListTile, label);

/// What the message at the foot of the screen says.
String? said(WidgetTester tester) {
  final Finder bar = find.byType(SnackBar);
  if (bar.evaluate().isEmpty) return null;
  return tester
      .widget<Text>(find.descendant(of: bar, matching: find.byType(Text)))
      .data;
}

/// Shows the History pane where the screen has it under a tab.
Future<void> showPane(WidgetTester tester) async {
  final Finder tab = find.widgetWithText(Tab, 'History');
  if (tab.evaluate().isNotEmpty) {
    await tester.ensureVisible(tab);
    await tester.tap(tab);
    await tester.pumpAndSettle();
  }
}

/// Taps [target] and lets the engine's answer come and show: a button and a row are pressed
/// the one way.
Future<void> press(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await settle(tester);
}

/// Lets the engine's answers come, which take no frame, and draws what they changed.
Future<void> settle(WidgetTester tester) async {
  for (int frames = 0; frames < 10; frames++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The bar's Undo button.
final Finder undoButton = find.widgetWithIcon(IconButton, Icons.undo);

/// The bar's Redo button.
final Finder redoButton = find.widgetWithIcon(IconButton, Icons.redo);
