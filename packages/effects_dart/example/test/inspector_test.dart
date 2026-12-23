// The example editor's inspector with no device: the selected layer's properties as the engine's
// own replies give them, what a drag, typing, a keyframe and an effect send an engine that stands in
// for one, and which widgets are built again when a value changes. `integration_test/
// inspector_test.dart` runs it over a real engine.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/edit_turn.dart';
import 'package:effects_dart_example/editor/common/editor_environment.dart';
import 'package:effects_dart_example/editor/common/project_session.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/inspector/add_effect_sheet.dart';
import 'package:effects_dart_example/editor/inspector/effects_section.dart';
import 'package:effects_dart_example/editor/common/held_slice.dart';
import 'package:effects_dart_example/editor/inspector/inspector_pane.dart';
import 'package:effects_dart_example/editor/inspector/keyframe_list.dart';
import 'package:effects_dart_example/editor/inspector/layer_inspector.dart';
import 'package:effects_dart_example/editor/inspector/layer_scope.dart';
import 'package:effects_dart_example/editor/inspector/number_cell.dart';
import 'package:effects_dart_example/editor/inspector/property_group.dart';
import 'package:effects_dart_example/editor/inspector/property_outline.dart';
import 'package:effects_dart_example/editor/inspector/property_row.dart';
import 'package:effects_dart_example/editor/inspector/type_sheet.dart';
import 'package:effects_dart_example/editor/inspector/value_editor.dart';
import 'package:effects_dart_example/editor/inspector/value_words.dart';
import 'package:effects_dart_example/editor/shell/parts.dart';
import 'package:effects_dart_example/editor/shell/workspace_layout.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/sent_params.dart';
import '../integration_test/recorded_refusals.dart';
import 'inspector_finding.dart';
import 'inspector_scene.dart';
import 'stand_in_engine.dart';

/// The size of a phone's screen, and of a tablet's, in logical pixels.
const Size phone = Size(390, 844);
const Size tablet = Size(1180, 820);

/// How the SDKs refuse a value the engine cannot take, as the scene refuses it: the kind and the
/// sentence the recording holds.
final CraftException refusedValue = InspectorScene.refusal(
  EngineCommandIds.propSet,
  'can\'t use "abc" for a scalar property',
);

/// The words of [refusedValue], which the pane shows.
final String refusedWords = refusedValue.message;

/// What happens to a call of [command] before the engine makes it: it may be kept waiting, and it may
/// be refused, by a throw. What the engine makes of it is the scene's alone to say.
typedef Before = FutureOr<void> Function(String command, SentParams params);

/// One test's project, over an engine that [scene] stands in for.
final class Rig {
  Rig._(this.scene, this.engine, this.session);

  final InspectorScene scene;
  final StandInEngine engine;
  final ProjectSession session;

  /// What every read of a round waits for, or `null` when it is answered at once.
  Completer<void>? gate;

  /// How many calls it took to open the project.
  late final int callsToOpen = calls.length;

  EffectsDocument get document => session.document;

  EditTurn get edits => session.edits;

  /// The calls the engine was sent that named a command, each as its command and its keys.
  List<({String command, EngineJson params})> get calls =>
      <({String command, EngineJson params})>[
        for (final String request in engine.sent)
          if (jsonDecode(request.substring(request.indexOf(' '))) case {
            'command': final String command,
            'params': final EngineJson params,
          })
            (command: command, params: params),
      ];

  /// The parameters of each call sent of [command].
  List<SentParams> sentOf(String command) => <SentParams>[
    for (final call in calls)
      if (call.command == command) SentParams(call.params),
  ];
}

/// A call of the engine, or a read, that a test holds back until it lets it go.
final class Held {
  final Completer<void> _arrived = Completer<void>();
  final Completer<void> _answer = Completer<void>();

  /// Where what is held back waits.
  Future<void> here() {
    if (!_arrived.isCompleted) _arrived.complete();
    return _answer.future;
  }

  /// Draws until something waits [here], and fails when nothing comes.
  Future<void> reached(WidgetTester tester) async {
    for (var beat = 0; beat < 50 && !_arrived.isCompleted; beat++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(_arrived.isCompleted, isTrue, reason: 'what is held back came');
  }

  /// Lets it go.
  void letGo() => _answer.complete();
}

/// What a press of the button called [tooltip] does, or `null` while it cannot be pressed.
VoidCallback? pressed(WidgetTester tester, String tooltip) => tester
    .widget<IconButton>(
      find
          .ancestor(
            of: find.byTooltip(tooltip),
            matching: find.byType(IconButton),
          )
          .first,
    )
    .onPressed;

void main() {
  late Directory root;
  late ProjectStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('inspector-');
    store = ProjectStore(Directory('${root.path}/projects'));
  });
  tearDown(() {
    debugOnRebuildDirtyWidget = null;
    root.deleteSync(recursive: true);
  });

  /// Lets what is waiting be answered: the engine's reads, the document's rounds and the frames a
  /// gesture sends on.
  Future<void> settle(WidgetTester tester) async {
    // The files' own zone is the real clock's, where the first round of a project that was just
    // opened is scheduled, so the clock runs too.
    for (var frame = 0; frame < 12; frame++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  /// Taps the empty corner behind an open [sheet], which dismisses it, and holds that the sheet
  /// really is on its way away: its route stands no more as the front one straight after the tap,
  /// even while the sheet itself still stands on the screen for a while longer. A test that tells
  /// what a refusal says with the sheet half gone depends on this, and no finding of the sheet
  /// among the widgets proves it.
  Future<void> dismissSheet(WidgetTester tester, Finder sheet) async {
    final ModalRoute<Object?> route = ModalRoute.of(tester.element(sheet))!;
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    expect(
      route.isCurrent,
      isFalse,
      reason: 'the dismissed sheet is not the route',
    );
  }

  /// A project that is open over an engine that [scene] stands in for, at a screen [width] wide. Its
  /// document reads a slice whose reply is longer than [heavyReadLength] only once no drag is under
  /// way.
  Future<Rig> begin(
    WidgetTester tester, {
    InspectorScene? scene,
    double width = 390,
    Before? before,
    int heavyReadLength = EffectsDocument.defaultHeavyReadLength,
  }) async {
    final InspectorScene shown = scene ?? InspectorScene();
    Rig? rig;
    final StandInEngine standIn = StandInEngine(
      (String method, Map<String, Object?> params) async {
        final String command = params['command']! as String;
        // A call's keys are handed over as the objects a typed call made, and the engine reads them
        // as JSON.
        final SentParams keys = SentParams(
          jsonDecode(jsonEncode(params['params']))! as EngineJson,
        );
        await before?.call(command, keys);
        return shown.command(command, keys);
      },
      tools: (String tool, Map<String, Object?> arguments) async {
        await rig?.gate?.future;
        return shown.read(tool, arguments);
      },
    );
    final ProjectFolder folder = (await tester.runAsync(
      () => store.create('Open'),
    ))!;
    // The document is made here and not in the files' own zone, so that its reads are answered
    // as the test draws.
    final EffectsDocument document = EffectsDocument(
      standIn,
      heavyReadLength: heavyReadLength,
    );
    final ProjectSession session = (await tester.runAsync(
      () => ProjectSession.begin(folder, () async => document),
    ))!;
    // Tall enough to show every row of the transform without scrolling.
    tester.view.physicalSize = Size(width, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    rig = Rig._(shown, standIn, session);
    expect(rig.callsToOpen, 2, reason: 'a project that is made and saved');
    return rig;
  }

  /// A project that is open as [begin] has it, with the inspector in a pane.
  Future<Rig> open(
    WidgetTester tester, {
    InspectorScene? scene,
    double width = 390,
    Before? before,
    int heavyReadLength = EffectsDocument.defaultHeavyReadLength,
  }) async {
    final Rig rig = await begin(
      tester,
      scene: scene,
      width: width,
      before: before,
      heavyReadLength: heavyReadLength,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: InspectorPane(session: rig.session)),
      ),
    );
    await settle(tester);
    return rig;
  }

  /// The cell that shows [text].
  Finder cell(String text) => find.widgetWithText(NumberCell, text);

  /// Puts a finger on [target] and moves it [by] pixels to the left five times, a pump of 20 ms
  /// after each, and answers the finger, which is still down.
  Future<TestGesture> dragLeft(
    WidgetTester tester,
    Finder target,
    double by,
  ) async {
    final TestGesture finger = await tester.startGesture(
      tester.getCenter(target),
    );
    for (var step = 0; step < 5; step++) {
      await finger.moveBy(Offset(-by, 0));
      await tester.pump(const Duration(milliseconds: 20));
    }
    return finger;
  }

  /// The view of the property at [path].
  Finder view(String path) => find.byWidgetPredicate(
    (Widget widget) => widget is PropertyView && widget.node.path == path,
  );

  /// Drags the centre of [finder] by [by], in steps a finger makes.
  Future<void> scrub(WidgetTester tester, Finder finder, double by) async {
    final TestGesture finger = await tester.startGesture(
      tester.getCenter(finder),
    );
    for (var step = 0; step < 10; step++) {
      await finger.moveBy(Offset(by / 10, 0));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await finger.up();
    await settle(tester);
  }

  /// Lets what is waiting be answered, with no frame drawn.
  Future<void> answered(WidgetTester tester) async {
    for (var beat = 0; beat < 100; beat++) {
      await tester.idle();
    }
  }

  /// Lets the edit that is made be answered, and draws the one frame that shows it: the turn is free
  /// then, and what that set going is not drawn yet.
  Future<void> madeAndDrawn(WidgetTester tester, Rig rig) async {
    await answered(tester);
    expect(rig.edits.value, isFalse);
    await tester.pump();
    await answered(tester);
    expect(rig.edits.value, isTrue);
  }

  /// Has what listens to the turn told of it, and draws what came of that.
  Future<void> drawn(WidgetTester tester) async {
    await tester.idle();
    await tester.pump();
  }

  /// Types [text] into the sheet that a tap on [finder] opens, and gives it.
  Future<void> type(WidgetTester tester, Finder finder, String text) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await settle(tester);
  }

  /// Opens the tile called [title].
  Future<void> openTile(WidgetTester tester, String title) async {
    final Finder tile = find.widgetWithText(ExpansionTile, title).last;
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: tile, matching: find.text(title)));
    await tester.pumpAndSettle();
    await settle(tester);
  }

  /// A scene whose layer with a property of each kind is the one selected.
  InspectorScene kinds() => InspectorScene()..select(<int>[kindsLayer]);

  for (final (String, double) screen in <(String, double)>[
    ('a phone', 390),
    ('a tablet\'s pane', 300),
  ]) {
    group('on ${screen.$1}', () {
      testWidgets('the selected layer\'s properties are shown with their values '
          'as the engine holds them', (WidgetTester tester) async {
        final Rig rig = await open(tester, width: screen.$2);
        expect(find.text('Fill'), findsOneWidget);
        expect(find.text('Transform'), findsOneWidget);
        expect(find.text('Opacity'), findsOneWidget);
        expect(cell('100'), findsOneWidget, reason: 'the opacity');
        expect(
          find.text('x 320'),
          findsNWidgets(2),
          reason: 'anchor, position',
        );
        expect(find.text('y 180'), findsNWidgets(2));
        expect(
          rig.scene.asked,
          contains(
            '${EngineTools.getLayer} '
            '${jsonEncode(<String, Object?>{'comp': 1, 'layer': const ItemReference.id(4), 'depth': 3})}',
          ),
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('a value dragged is one gesture, and shows what the engine '
          'holds when it ends', (WidgetTester tester) async {
        final Rig rig = await open(tester, width: screen.$2);
        await scrub(tester, cell('100'), -60);
        final List<SentParams> sets = rig.sentOf(EngineCommandIds.propSet);
        expect(sets, isNotEmpty);
        expect(
          sets.map((SentParams set) => set[PropSetKeys.merge]).toSet(),
          hasLength(1),
          reason:
              'the engine folds calls that carry one key into one undo step',
        );
        expect(sets.first[PropSetKeys.merge], isA<String>());
        final double last = (sets.last[PropSetKeys.value]! as num).toDouble();
        expect(last, lessThan(100));
        expect(cell(shortNumber(last)), findsOneWidget);
        expect(rig.scene.valueOf(opacityPath), last);
      });

      testWidgets('a value typed is set, and the cell shows what the engine '
          'holds', (WidgetTester tester) async {
        final Rig rig = await open(tester, width: screen.$2);
        await type(tester, cell('100'), '50');
        expect(rig.sentOf(EngineCommandIds.propSet), <EngineJson>[
          <String, Object?>{
            PropSetKeys.layer: ItemReference.id(4).toJson(),
            PropSetKeys.path: opacityPath,
            PropSetKeys.value: 50,
            EffectsEngine.compositionKey: 1,
          },
        ]);
        expect(find.byType(TextField), findsNothing);
        expect(cell('50'), findsOneWidget);
      });

      testWidgets('a value the engine refuses is shown in its own words, the '
          'value is put back, and the next call that is taken takes the '
          'words away', (WidgetTester tester) async {
        final Rig rig = await open(tester, width: screen.$2);
        await type(tester, cell('100'), 'abc');
        expect(find.text(refusedWords), findsOneWidget);
        expect(cell('100'), findsOneWidget);
        expect(rig.scene.valueOf(opacityPath), 100);

        await type(tester, cell('100'), '40');
        expect(find.text(refusedWords), findsNothing);
        expect(cell('40'), findsOneWidget);

        // What the engine keeps a value to is what is shown of it.
        await type(tester, cell('40'), '250');
        expect(cell('100'), findsOneWidget);
      });
    });
  }

  group('a layer', () {
    testWidgets('with nothing selected says so', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene()..select(<int>[]);
      await open(tester, scene: scene);
      expect(find.text('Select a layer to see its properties'), findsOneWidget);
    });

    testWidgets('with no composition active says so as well, and shows nothing '
        'that never rests', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene()..deactivate();
      await open(tester, scene: scene);
      expect(find.text('Select a layer to see its properties'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpAndSettle();
    });

    testWidgets('selected after the inspector was shown appears in it', (
      WidgetTester tester,
    ) async {
      final InspectorScene scene = InspectorScene()..select(<int>[]);
      final Rig rig = await open(tester, scene: scene);
      scene.select(<int>[sceneLayer]);
      await rig.document.refresh();
      await settle(tester);
      expect(find.text('Fill'), findsOneWidget);
      expect(cell('100'), findsOneWidget);
    });

    for (final Size size in <Size>[phone, tablet]) {
      testWidgets('is shown in the workspace\'s own pane on $size', (
        WidgetTester tester,
      ) async {
        final Rig rig = await begin(tester, width: size.width);
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          EditorScope(
            environment: EditorEnvironment(store: store),
            child: MaterialApp(
              home: Scaffold(
                body: WorkspaceLayout(parts: editorParts, session: rig.session),
              ),
            ),
          ),
        );
        await settle(tester);
        await tester.ensureVisible(find.widgetWithText(Tab, 'Inspector'));
        await tester.tap(find.widgetWithText(Tab, 'Inspector'));
        await tester.pumpAndSettle();
        await settle(tester);
        // The name is counted in the inspector's pane alone: the workspace beside it shows the
        // same layer in its timeline, which is that pane's own business.
        expect(inInspector(find.text('Fill')), findsOneWidget);
        expect(cell('100'), findsOneWidget);
      });
    }
  });

  group('a keyframe', () {
    testWidgets('is added at the playhead\'s time in the composition, with '
        'the value the property has there', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene()..setPlayhead(1.5);
      final Rig rig = await open(tester, scene: scene);
      expect(find.textContaining('1.5 s'), findsNothing);
      await tester.tap(
        find.descendant(
          of: view(positionPath),
          matching: find.byTooltip('Add keyframe at the playhead'),
        ),
      );
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.propAddKey), <EngineJson>[
        <String, Object?>{
          PropAddKeyKeys.layer: ItemReference.id(4).toJson(),
          PropAddKeyKeys.path: positionPath,
          PropAddKeyKeys.time: 1.5,
          PropAddKeyKeys.timeBase: 'comp',
          PropAddKeyKeys.comp: 1,
        },
      ]);
      expect(find.textContaining('1.5 s: 320, 180, 0'), findsOneWidget);
    });

    testWidgets('the property already has is listed, and moved by a drag in '
        'one gesture', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      expect(find.text('1 s: 100'), findsOneWidget);
      expect(find.text('2 s: 20'), findsOneWidget);
      await scrub(tester, find.text('1 s: 100'), pixelsPerSecond * 0.5);
      final List<SentParams> moves = rig.sentOf(EngineCommandIds.keysSet);
      expect(moves, isNotEmpty);
      expect(
        moves.map((SentParams move) => move[KeysSetKeys.merge]).toSet(),
        hasLength(1),
      );
      expect(moves.first[KeysSetKeys.timeBase], 'comp');
      expect(moves.first[KeysSetKeys.time], 1);
      final double asked = (moves.last[KeysSetKeys.newTime]! as num).toDouble();
      expect(asked, greaterThan(1));
      final List<double> held = rig.scene.keyTimes(opacityPath);
      expect(held, <Matcher>[
        moreOrLessEquals(asked, epsilon: 1 / 60),
        equals(2),
      ]);
      expect(find.text('${shortNumber(held.first)} s: 100'), findsOneWidget);
      expect(rig.scene.steps, <String>['Edit Keyframe']);
    });

    testWidgets('shows the time a drag asks for, and then the one the engine '
        'kept it to', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene();
      await open(tester, scene: scene);
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(find.text('1 s: 100')),
      );
      await finger.moveBy(const Offset(20, 0));
      await finger.moveBy(const Offset(11, 0));
      await settle(tester);
      expect(find.text('${shortNumber(1 + 11 / 60)} s: 100'), findsOneWidget);
      // The engine keeps a keyframe to the composition's frames.
      expect(scene.keyTimes(opacityPath).first, 1.2);
      await finger.up();
      await settle(tester);
      expect(find.text('1.2 s: 100'), findsOneWidget);
    });

    testWidgets(
      'of one of two layers is moved alone: the drag is one layer\'s, '
      'and the other layer\'s keyframe of the same property at the same time '
      'stands',
      (WidgetTester tester) async {
        final InspectorScene scene = InspectorScene()
          ..select(<int>[kindsLayer, sceneLayer])
          ..addKey(opacityPath, 1, 100, layer: kindsLayer);
        tester.view.physicalSize = const Size(390, 4000);
        final Rig rig = await begin(tester, scene: scene);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: InspectorPane(session: rig.session)),
          ),
        );
        await settle(tester);
        expect(find.text('1 s: 100'), findsNWidgets(2));
        await scrub(tester, find.text('1 s: 100').first, pixelsPerSecond * 0.5);
        final List<SentParams> moves = rig.sentOf(EngineCommandIds.keysSet);
        expect(moves, isNotEmpty);
        expect(
          moves.first[KeysSetKeys.layer],
          ItemReference.id(kindsLayer).toJson(),
        );
        expect(rig.scene.keyTimes(opacityPath, layer: kindsLayer), <Matcher>[
          moreOrLessEquals(
            (moves.last[KeysSetKeys.newTime]! as num).toDouble(),
            epsilon: 1 / 60,
          ),
        ], reason: 'the dragged layer\'s keyframe moved');
        expect(rig.scene.keyTimes(opacityPath, layer: sceneLayer), <double>[
          1,
          2,
        ], reason: 'the layer no finger touched stands as it was');
      },
    );

    testWidgets('is moved wherever the finger takes it, before the composition '
        'starts too, for the engine to say what it makes of it', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester);
      await scrub(tester, find.text('1 s: 100'), -pixelsPerSecond * 2.5);
      expect(
        rig.sentOf(EngineCommandIds.keysSet).last[KeysSetKeys.newTime],
        lessThan(-0.5),
      );
      expect(rig.scene.keyTimes(opacityPath).first, lessThan(-0.5));
      expect(find.textContaining(RegExp(r'^-\d.* s: 100')), findsOneWidget);
    });

    testWidgets('dragged outside the time its layer shows, the drag\'s end '
        'tells the engine\'s warning, like the edit it ends', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester);
      final Finder opacity = view(opacityPath);
      await scrub(tester, find.text('1 s: 100'), -pixelsPerSecond * 2.5);
      final double out = rig.scene.keyTimes(opacityPath).first;
      expect(out, lessThan(-0.5), reason: 'the keyframe is kept outside');
      final String words =
          'Keyframe at comp time '
          '${out == out.roundToDouble() ? out.round() : out} s is outside the '
          'layer\'s active range [0 s, 10 s).';
      expect(
        find.descendant(of: opacity, matching: find.text(words)),
        findsOneWidget,
        reason: 'the drag\'s end says what the last call was answered with',
      );
      await tester.tap(
        find.descendant(
          of: opacity,
          matching: find.byTooltip('Add keyframe at the playhead'),
        ),
      );
      await settle(tester);
      expect(
        find.descendant(of: opacity, matching: find.text(words)),
        findsNothing,
        reason: 'said until the next edit, as every word of an edit is',
      );
    });

    testWidgets('the engine takes with a warning shows it, with the keyframe '
        'it added, until the next edit', (WidgetTester tester) async {
      const String words =
          'Keyframe at comp time 6 s is outside the layer\'s active range '
          '[0 s, 5 s).';
      final InspectorScene scene = InspectorScene()
        ..endLayer(5)
        ..setPlayhead(6);
      await open(tester, scene: scene);
      final Finder position = view(positionPath);
      await tester.tap(
        find.descendant(
          of: position,
          matching: find.byTooltip('Add keyframe at the playhead'),
        ),
      );
      await settle(tester);
      expect(
        find.descendant(of: position, matching: find.text(words)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: position, matching: find.text('6 s: 320, 180, 0')),
        findsOneWidget,
        reason: 'the keyframe the engine took is one of the property now',
      );
      expect(scene.steps, <String>['Layer Timing', 'Add Keyframe']);
      await type(
        tester,
        find.descendant(of: position, matching: cell('x 320')),
        '5',
      );
      expect(find.text(words), findsNothing);
    });

    testWidgets('after an undo is added where the playhead is, which the undo '
        'does not move', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      await type(tester, cell('100'), '80');
      rig.scene.setPlayhead(2);
      await rig.document.undo();
      await settle(tester);
      expect(
        cell('20'),
        findsOneWidget,
        reason: 'what the keyframes give at two seconds',
      );
      await tester.tap(
        find.descendant(
          of: view(positionPath),
          matching: find.byTooltip('Add keyframe at the playhead'),
        ),
      );
      await settle(tester);
      expect(
        rig.sentOf(EngineCommandIds.propAddKey).single[PropAddKeyKeys.time],
        2,
      );
    });

    testWidgets('and a value, a keyframe and an effect are one step each, and '
        'an edit that changes nothing is none', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene();
      final Rig rig = await open(tester, scene: scene);
      Future<void> undone(String step) async {
        expect(scene.steps.last, step);
        await rig.document.undo();
        await settle(tester);
      }

      await type(tester, cell('100'), '80');
      await tester.tap(
        find.descendant(
          of: view(positionPath),
          matching: find.byTooltip('Add keyframe at the playhead'),
        ),
      );
      await settle(tester);
      await tester.tap(find.byTooltip('Add effect'));
      await tester.pumpAndSettle();
      await settle(tester);
      await tester.tap(find.text('Invert'));
      await settle(tester);
      await tester.pumpAndSettle();
      // The whole of the value again, which the property holds already.
      await type(tester, cell('80'), '80');
      expect(scene.steps, <String>[
        'Change Property',
        'Add Keyframe',
        'Apply Invert',
      ]);
      expect(scene.effectUids(), hasLength(2));

      await undone('Apply Invert');
      expect(find.text('Invert'), findsNothing);
      expect(scene.keyTimes(positionPath), <double>[0]);
      expect(cell('80'), findsOneWidget);
      await undone('Add Keyframe');
      expect(scene.keyTimes(positionPath), isEmpty);
      expect(cell('80'), findsOneWidget);
      await undone('Change Property');
      expect(cell('100'), findsOneWidget);
      await expectLater(
        rig.document.undo(),
        throwsA(
          recordedAs(
            EngineCommandIds.editUndo,
            'command `edit.undo` is not available right now: nothing to undo',
          ),
        ),
      );
      await rig.document.redo();
      await settle(tester);
      expect(cell('80'), findsOneWidget);
    });

    testWidgets('is removed by its button, as the engine\'s own deletion of '
        'keyframes', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      await tester.tap(find.byTooltip('Remove keyframe').first);
      await settle(tester);
      final List<SentParams> batches = rig.sentOf(EngineCommandIds.engineBatch);
      expect(batches, hasLength(1));
      expect(
        batches.single[EngineBatchKeys.label],
        InspectorController.removeKeyframeStepName,
      );
      // The engine selects and deletes in the composition it has active.
      expect(batches.single[EngineBatchKeys.steps], <Object?>[
        <String, Object?>{
          'command': EngineCommandIds.compOpen,
          'params': <String, Object?>{CompOpenKeys.comp: sceneComposition},
        },
        <String, Object?>{
          'command': EngineCommandIds.keysSelect,
          'params': <String, Object?>{
            // The model types the keyframes a selection names as JSON, so their fields are written
            // as the engine's description of the key spells them.
            KeysSelectKeys.keys: <Object?>[
              <String, Object?>{
                'layer': ItemReference.id(sceneLayer).toJson(),
                'path': opacityPath,
                'time': 1,
              },
            ],
            KeysSelectKeys.timeBase: KeysSelectTimeBase.comp.word,
          },
        },
        <String, Object?>{
          'command': EngineCommandIds.keysDelete,
          'params': const <String, Object?>{},
        },
      ]);
      expect(find.text('1 s: 100'), findsNothing);
      expect(find.text('2 s: 20'), findsOneWidget);
    });
  });

  group('an effect', () {
    testWidgets('is listed with its name, and added from the engine\'s own '
        'list', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      expect(find.text('Gaussian Blur'), findsOneWidget);
      await tester.tap(find.byTooltip('Add effect'));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.text('Invert'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'inv');
      await settle(tester);
      expect(
        rig.sentOf(EngineCommandIds.effectList).last[EffectListKeys.filter],
        'inv',
      );
      await tester.tap(find.text('Invert'));
      await tester.pumpAndSettle();
      await settle(tester);
      final SentParams applied = rig
          .sentOf(EngineCommandIds.effectApply)
          .single;
      expect(applied[EffectApplyKeys.layers], <Object?>[
        ItemReference.id(4).toJson(),
      ]);
      expect(applied.composition, 1);
      expect(applied[EffectApplyKeys.effect], 'ec.channel.invert');
      expect(find.byType(AddEffectSheet), findsNothing);
      expect(find.text('Invert'), findsOneWidget);
    });

    testWidgets('is moved by the buttons of its tile, and the first cannot go '
        'up nor the last down', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene();
      final int blur = scene.effectUids().single;
      final int invert = scene.addEffect('Invert');
      final Rig rig = await open(tester, scene: scene);
      expect(pressed(tester, 'Move Gaussian Blur up'), isNull);
      expect(pressed(tester, 'Move Invert down'), isNull);
      expect(pressed(tester, 'Move Gaussian Blur down'), isNotNull);
      expect(pressed(tester, 'Move Invert up'), isNotNull);
      await tester.tap(find.byTooltip('Move Invert up'));
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.effectReorder), <EngineJson>[
        <String, Object?>{
          EffectReorderKeys.layer: ItemReference.id(4).toJson(),
          EffectReorderKeys.effect: ItemReference.id(invert).toJson(),
          EffectReorderKeys.index: 1,
          EffectsEngine.compositionKey: 1,
        },
      ]);
      expect(scene.effectUids(), <int>[invert, blur]);
      await tester.tap(find.byTooltip('Move Invert down'));
      await settle(tester);
      expect(
        rig
            .sentOf(EngineCommandIds.effectReorder)
            .last[EffectReorderKeys.index],
        2,
      );
      expect(scene.effectUids(), <int>[blur, invert]);
    });

    testWidgets('is removed by the button of its tile', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester);
      await tester.tap(find.byTooltip('Remove Gaussian Blur'));
      await settle(tester);
      expect(
        rig
            .sentOf(EngineCommandIds.effectRemove)
            .single[EffectRemoveKeys.effect],
        ItemReference.id(27).toJson(),
      );
      expect(find.text('Gaussian Blur'), findsNothing);
      expect(find.text('No effects'), findsOneWidget);
    });

    testWidgets(
      'is offered by the latest list asked for, whichever is answered '
      'last',
      (WidgetTester tester) async {
        final Held list = Held();
        await open(
          tester,
          before: (String command, SentParams params) async {
            if (command == EngineCommandIds.effectList &&
                params[EffectListKeys.filter] == null) {
              await list.here();
            }
          },
        );
        Finder offered(String name) => find.descendant(
          of: find.byType(AddEffectSheet),
          matching: find.widgetWithText(ListTile, name),
        );
        await tester.tap(find.byTooltip('Add effect'));
        await list.reached(tester);
        await tester.enterText(find.byType(TextField), 'inv');
        await settle(tester);
        expect(offered('Invert'), findsOneWidget);
        list.letGo();
        await settle(tester);
        expect(offered('Invert'), findsOneWidget);
        expect(offered('Gaussian Blur'), findsNothing);
      },
    );

    testWidgets('is added once, however often its name is tapped before the '
        'sheet has gone', (WidgetTester tester) async {
      final Held apply = Held();
      final Rig rig = await open(
        tester,
        before: (String command, SentParams params) async {
          if (command == EngineCommandIds.effectApply) await apply.here();
        },
      );
      await tester.tap(find.byTooltip('Add effect'));
      await tester.pumpAndSettle();
      await settle(tester);
      final GestureTapCallback again = tester
          .widget<ListTile>(find.widgetWithText(ListTile, 'Invert'))
          .onTap!;
      await tester.tap(find.text('Invert'));
      await apply.reached(tester);
      again();
      apply.letGo();
      // The sheet that has been closed stands until a frame is drawn.
      await madeAndDrawn(tester, rig);
      again();
      await settle(tester);
      await tester.pumpAndSettle();
      expect(rig.sentOf(EngineCommandIds.effectApply), hasLength(1));
      expect(rig.scene.steps, <String>['Apply Invert']);
      expect(find.byType(AddEffectSheet), findsNothing);
      expect(find.byType(InspectorPane), findsOneWidget);
    });

    testWidgets('that is added as the sheet is dismissed takes no other page '
        'with it', (WidgetTester tester) async {
      final Held apply = Held();
      final Rig rig = await open(
        tester,
        before: (String command, SentParams params) async {
          if (command == EngineCommandIds.effectApply) await apply.here();
        },
      );
      await tester.tap(find.byTooltip('Add effect'));
      await tester.pumpAndSettle();
      await settle(tester);
      await tester.tap(find.text('Invert'));
      await apply.reached(tester);
      await dismissSheet(tester, find.byType(AddEffectSheet));
      expect(find.byType(AddEffectSheet), findsOneWidget);
      apply.letGo();
      await settle(tester);
      await tester.pumpAndSettle();
      expect(rig.scene.steps, <String>['Apply Invert']);
      expect(find.byType(AddEffectSheet), findsNothing);
      expect(find.byType(InspectorPane), findsOneWidget);
    });

    testWidgets('that the engine refuses once the sheet was dismissed is told '
        'all the same, whether the sheet has slid away or not', (
      WidgetTester tester,
    ) async {
      const String words = 'not now';
      for (final bool gone in <bool>[false, true]) {
        final Held apply = Held();
        await open(
          tester,
          before: (String command, SentParams params) async {
            if (command != EngineCommandIds.effectApply) return;
            await apply.here();
            throw const NotFoundException(words, message: words);
          },
        );
        await tester.tap(find.byTooltip('Add effect'));
        await tester.pumpAndSettle();
        await settle(tester);
        await tester.tap(find.text('Invert'));
        await apply.reached(tester);
        await dismissSheet(tester, find.byType(AddEffectSheet));
        if (gone) await tester.pumpAndSettle();
        expect(
          find.byType(AddEffectSheet),
          gone ? findsNothing : findsOneWidget,
        );
        apply.letGo();
        await settle(tester);
        expect(
          find.widgetWithText(SnackBar, words),
          findsOneWidget,
          reason: 'gone: $gone',
        );
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
    });

    testWidgets('that the engine does not move or remove stays, and its words '
        'are told', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene()..addEffect('Invert');
      final List<int> uids = scene.effectUids();
      await open(
        tester,
        scene: scene,
        before: (String command, SentParams params) => switch (command) {
          EngineCommandIds.effectReorder => throw const NotFoundException(
            'not moved',
            message: 'not moved',
          ),
          EngineCommandIds.effectRemove => throw const NotFoundException(
            'not removed',
            message: 'not removed',
          ),
          _ => null,
        },
      );
      for (final (String tooltip, String words) in <(String, String)>[
        ('Move Invert up', 'not moved'),
        ('Move Gaussian Blur down', 'not moved'),
        ('Remove Invert', 'not removed'),
      ]) {
        await tester.tap(find.byTooltip(tooltip));
        await settle(tester);
        expect(find.text(words), findsOneWidget, reason: tooltip);
        tester
            .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
            .removeCurrentSnackBar();
        await settle(tester);
      }
      expect(scene.effectUids(), uids);
    });

    testWidgets('that was moved shows its properties at the path it has now', (
      WidgetTester tester,
    ) async {
      final InspectorScene scene = InspectorScene()..addEffect('Invert');
      final Rig rig = await open(tester, scene: scene);
      await openTile(tester, 'Gaussian Blur');
      expect(view(blurrinessPath), findsOneWidget);
      await tester.tap(find.byTooltip('Move Gaussian Blur down'));
      await settle(tester);
      expect(view(blurrinessPath), findsNothing);
      final Finder moved = view('effects/#2/blurriness');
      await type(
        tester,
        find.descendant(of: moved, matching: find.byType(NumberCell)),
        '7',
      );
      expect(
        rig.sentOf(EngineCommandIds.propSet).single[PropSetKeys.path],
        'effects/#2/blurriness',
      );
      expect(find.descendant(of: moved, matching: cell('7')), findsOneWidget);
    });

    testWidgets('that the engine refuses is told in its words, and the sheet '
        'stays', (WidgetTester tester) async {
      const String words = 'not this one';
      final Rig rig = await open(
        tester,
        before: (String command, SentParams params) =>
            command == EngineCommandIds.effectApply
            ? throw const NotFoundException(words, message: words)
            : null,
      );
      await tester.tap(find.byTooltip('Add effect'));
      await tester.pumpAndSettle();
      await settle(tester);
      await tester.tap(find.text('Invert'));
      await settle(tester);
      expect(find.text(words), findsOneWidget);
      expect(find.byType(AddEffectSheet), findsOneWidget);
      // Another tap asks again.
      await tester.tap(find.text('Invert'));
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.effectApply), hasLength(2));
    });
  });

  group('a drag', () {
    /// Holds [rig]'s document to having read everything, which no drag left open lets it, its pane
    /// to showing what the engine holds, and the turn to being free.
    Future<void> holdsNothingOpen(WidgetTester tester, Rig rig) async {
      expect(rig.edits.value, isTrue);
      rig.scene.set(opacityPath, 12);
      expect(await rig.document.refresh(), RefreshOutcome.readEverything);
      await settle(tester);
      expect(cell('12'), findsOneWidget);
    }

    /// The cell of the position's x.
    Finder x() => find
        .descendant(of: view(positionPath), matching: find.byType(NumberCell))
        .first;

    testWidgets('is one finger\'s: a second one, on whichever property or '
        'keyframe it is, drags nothing, then or later', (
      WidgetTester tester,
    ) async {
      for (final Finder other in <Finder>[
        x(),
        find.descendant(of: view(positionPath), matching: cell('y 180')),
        cell('100'),
        find.text('1 s: 100'),
      ]) {
        final Rig rig = await open(tester, heavyReadLength: 0);
        final TestGesture first = await tester.startGesture(
          tester.getCenter(x()),
        );
        await first.moveBy(const Offset(30, 0));
        await first.moveBy(const Offset(30, 0));
        await tester.pump(const Duration(milliseconds: 20));
        final TestGesture second = await tester.startGesture(
          tester.getCenter(other),
        );
        await second.moveBy(const Offset(40, 0));
        await second.moveBy(const Offset(40, 0));
        await tester.pump(const Duration(milliseconds: 20));
        await first.moveBy(const Offset(30, 0));
        await tester.pump(const Duration(milliseconds: 20));
        await first.up();
        await settle(tester);
        // The first has ended, and the second is down still.
        expect(rig.edits.value, isTrue, reason: '$other');
        await second.moveBy(const Offset(40, 0));
        await second.moveBy(const Offset(40, 0));
        await settle(tester);
        await second.up();
        await settle(tester);
        expect(rig.sentOf(EngineCommandIds.keysSet), isEmpty);
        expect(rig.scene.valueOf(positionPath), <Object?>[
          380,
          180,
          0,
        ], reason: '$other');
        expect(rig.scene.steps, <String>['Change Property']);
        await holdsNothingOpen(tester, rig);
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
    });

    testWidgets('is neither taken back nor kept from beginning by a touch of '
        'another finger that ends', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      final TestGesture first = await tester.startGesture(
        tester.getCenter(x()),
      );
      final TestGesture before = await tester.startGesture(
        tester.getCenter(x()),
      );
      await before.up();
      await tester.pumpAndSettle();
      expect(rig.edits.value, isFalse);
      await first.moveBy(const Offset(30, 0));
      await first.moveBy(const Offset(30, 0));
      await settle(tester);
      final TestGesture second = await tester.startGesture(
        tester.getCenter(x()),
      );
      await second.cancel();
      await settle(tester);
      await first.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 20));
      await first.up();
      await settle(tester);
      expect(rig.scene.valueOf(positionPath), <Object?>[360, 180, 0]);
      expect(rig.sentOf(EngineCommandIds.editUndo), isEmpty);
    });

    testWidgets('of a keyframe is one of all that its label covers', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester);
      final Rect chip = tester.getRect(find.byType(KeyframeChip).first);
      final TestGesture finger = await tester.startGesture(
        chip.centerLeft + const Offset(4, 0),
      );
      await finger.moveBy(const Offset(30, 0));
      await finger.moveBy(const Offset(30, 0));
      await finger.up();
      await settle(tester);
      expect(rig.scene.keyTimes(opacityPath), <double>[1.5, 2]);
    });

    testWidgets('is a finger\'s, and not a trackpad\'s that moves over it', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester);
      final TestGesture pad = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      final Offset at = tester.getCenter(x());
      await pad.panZoomStart(at);
      await pad.panZoomUpdate(at, pan: const Offset(40, 0));
      await pad.panZoomUpdate(at, pan: const Offset(80, 0));
      await tester.pump(const Duration(milliseconds: 20));
      await pad.panZoomEnd();
      await settle(tester);
      expect(rig.calls, hasLength(rig.callsToOpen));
      await holdsNothingOpen(tester, rig);
    });

    testWidgets('has the turn from where the finger comes down, until a finger '
        'that drags nothing is lifted or what it is on goes away', (
      WidgetTester tester,
    ) async {
      for (final (String how, Offset by) in <(String, Offset)>[
        ('taps', Offset.zero),
        ('scrolls', const Offset(0, -60)),
        ('is taken away', Offset.zero),
        ('is on what goes away', Offset.zero),
      ]) {
        for (final Finder target in <Finder>[
          cell('100'),
          find.text('1 s: 100'),
        ]) {
          final Rig rig = await open(tester);
          // Low enough for a finger to scroll.
          tester.view.physicalSize = const Size(390, 600);
          await tester.pump();
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          final double top = tester.getTopLeft(target).dy;
          final TestGesture finger = await tester.startGesture(
            tester.getCenter(target),
          );
          expect(rig.edits.value, isFalse, reason: how);
          await finger.moveBy(by / 2);
          await finger.moveBy(by / 2);
          await tester.pump(const Duration(milliseconds: 20));
          expect(rig.edits.value, isFalse, reason: how);
          expect(
            tester.getTopLeft(target).dy,
            how == 'scrolls' ? lessThan(top) : top,
            reason: how,
          );
          switch (how) {
            case 'is taken away':
              await finger.cancel();
            case 'is on what goes away':
              rig.scene.select(<int>[]);
              await rig.document.refresh();
              await tester.pump();
              expect(rig.edits.value, isTrue, reason: how);
              await finger.up();
            default:
              await finger.up();
          }
          expect(rig.edits.value, isTrue, reason: how);
          await settle(tester);
          await tester.pumpAndSettle();
          expect(rig.calls, hasLength(rig.callsToOpen), reason: how);
          await tester.pumpWidget(const SizedBox());
          await settle(tester);
        }
      }
    });

    testWidgets('whose last value waits for the call before it is one step, '
        'whatever is asked for meanwhile', (WidgetTester tester) async {
      var sets = 0;
      final Held set = Held();
      final Rig rig = await open(
        tester,
        before: (String command, SentParams params) async {
          if (command == EngineCommandIds.propSet && ++sets == 2) {
            await set.here();
          }
        },
      );
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(cell('100')),
      );
      await finger.moveBy(const Offset(-20, 0));
      await finger.moveBy(const Offset(-10, 0));
      await settle(tester);
      await finger.moveBy(const Offset(-10, 0));
      await set.reached(tester);
      await finger.moveBy(const Offset(-10, 0));
      await finger.up();
      await tester.pump(const Duration(milliseconds: 20));
      expect(rig.edits.value, isFalse);
      final int calls = rig.calls.length;
      await scrub(tester, x(), 60);
      await scrub(tester, find.text('1 s: 100'), 60);
      expect(pressed(tester, 'Add keyframe at the playhead'), isNull);
      expect(rig.calls, hasLength(calls));
      set.letGo();
      await settle(tester);
      expect(rig.scene.valueOf(opacityPath), 70);
      expect(rig.scene.valueOf(positionPath), <Object?>[320, 180, 0]);
      expect(rig.scene.steps, <String>['Change Property']);
      await holdsNothingOpen(tester, rig);
    });

    testWidgets('keeps the turn until what came of it is read, lifted or taken '
        'from the finger', (WidgetTester tester) async {
      for (final bool lifted in <bool>[true, false]) {
        final Rig rig = await open(tester, heavyReadLength: 0);
        final TestGesture finger = await tester.startGesture(
          tester.getCenter(cell('100')),
        );
        await finger.moveBy(const Offset(-20, 0));
        await finger.moveBy(const Offset(-20, 0));
        await settle(tester);
        expect(rig.scene.steps, <String>['Change Property']);
        rig.gate = Completer<void>();
        lifted ? await finger.up() : await finger.cancel();
        await settle(tester);
        expect(rig.edits.value, isFalse, reason: 'lifted: $lifted');
        await scrub(tester, x(), 60);
        rig.gate!.complete();
        rig.gate = null;
        await answered(tester);
        expect(
          rig.edits.value,
          isFalse,
          reason: 'what was read is not on the screen yet',
        );
        await settle(tester);
        expect(rig.scene.valueOf(positionPath), <Object?>[320, 180, 0]);
        expect(rig.scene.valueOf(opacityPath), lifted ? 80 : 100);
        expect(rig.scene.steps, lifted ? <String>['Change Property'] : isEmpty);
        await holdsNothingOpen(tester, rig);
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
    });

    testWidgets('that its row went away under keeps the turn until the call it '
        'made last is answered', (WidgetTester tester) async {
      final Held set = Held();
      final Rig rig = await open(
        tester,
        before: (String command, SentParams params) async {
          if (command == EngineCommandIds.propSet) await set.here();
        },
      );
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(cell('100')),
      );
      await finger.moveBy(const Offset(-20, 0));
      await finger.moveBy(const Offset(-20, 0));
      await set.reached(tester);
      await finger.moveBy(const Offset(-10, 0));
      await tester.pump(const Duration(milliseconds: 20));
      // The engine answers in order, so what is read after the call waits for it.
      rig.gate = Completer<void>();
      await tester.tap(find.text('Transform'));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(view(opacityPath), findsNothing);
      expect(rig.edits.value, isFalse);
      set.letGo();
      rig.gate!.complete();
      rig.gate = null;
      await settle(tester);
      expect(rig.edits.value, isTrue);
      expect(
        rig.scene.valueOf(opacityPath),
        70,
        reason: 'what the finger last showed, sent as a lift would send it',
      );
      expect(rig.sentOf(EngineCommandIds.propSet), hasLength(2));
      await finger.up();
    });

    testWidgets(
      'a row taken away mid-drag ends the drag as a lift does: what the '
      'finger last showed is sent, and the turn waits for all of it to settle',
      (WidgetTester tester) async {
        final Held set = Held();
        final Rig rig = await open(
          tester,
          before: (String command, SentParams params) async {
            if (command == EngineCommandIds.propSet) await set.here();
          },
        );
        final TestGesture finger = await tester.startGesture(
          tester.getCenter(cell('100')),
        );
        await finger.moveBy(const Offset(-20, 0));
        await finger.moveBy(const Offset(-20, 0));
        await set.reached(tester);
        await finger.moveBy(const Offset(-10, 0));
        await tester.pump(const Duration(milliseconds: 20));
        // The layer is deselected and the row goes away. The call it made last is unanswered,
        // and one more value waits that no frame has sent — the round of a refresh does not
        // wait for either, so nothing of the pane can be trusted yet.
        rig.scene.select(<int>[]);
        await rig.document.refresh();
        await settle(tester);
        expect(view(opacityPath), findsNothing);
        expect(
          rig.edits.value,
          isFalse,
          reason: 'the drag\'s write is unanswered',
        );
        expect(await rig.edits.run(() async {}), isFalse);
        // The answer comes. The last value is sent after it, and only once its round has been
        // read is the turn given back.
        set.letGo();
        await settle(tester);
        expect(rig.sentOf(EngineCommandIds.propSet), hasLength(2));
        expect(rig.scene.valueOf(opacityPath), 70);
        // The turn is back and the document has read everything: nothing of the drag is open.
        expect(rig.edits.value, isTrue);
        expect(await rig.document.refresh(), RefreshOutcome.readEverything);
      },
    );

    testWidgets('whose number goes away while its row stays ends, so that the '
        'tree that says where the property is now is read', (
      WidgetTester tester,
    ) async {
      // Longer than the reply of a property and shorter than a tree's.
      final Rig rig = await open(tester, heavyReadLength: 2000);
      await openTile(tester, 'Gaussian Blur');
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(
          find.descendant(
            of: view(blurrinessPath),
            matching: find.byType(NumberCell),
          ),
        ),
      );
      for (var step = 0; step < 4; step++) {
        await finger.moveBy(const Offset(10, 0));
        await tester.pump(const Duration(milliseconds: 20));
      }
      rig.scene.moveEffect(rig.scene.addEffect('Invert'), 1);
      await rig.document.refresh();
      await settle(tester);
      expect(view(blurrinessPath), findsNothing);
      expect(view('effects/#2/blurriness'), findsOneWidget);
      await finger.up();
      await settle(tester);
      await holdsNothingOpen(tester, rig);
    });

    testWidgets('whose property goes away under the finger ends, and what the '
        'engine took stays', (WidgetTester tester) async {
      for (final Finder target in <Finder>[
        cell('100'),
        find.text('1 s: 100'),
      ]) {
        final Rig rig = await open(tester, heavyReadLength: 0);
        final TestGesture finger = await dragLeft(tester, target, 10);
        rig.scene.select(<int>[]);
        await rig.document.refresh();
        await settle(tester);
        expect(
          find.text('Select a layer to see its properties'),
          findsOneWidget,
        );
        expect(rig.edits.value, isTrue, reason: 'the drag has ended');
        final int calls = rig.calls.length;
        await finger.moveBy(const Offset(-10, 0));
        await finger.up();
        await settle(tester);
        expect(
          rig.calls,
          hasLength(calls),
          reason: 'nothing more is sent of a drag that has ended',
        );
        expect(rig.scene.steps, hasLength(1), reason: 'what the engine took');
        rig.scene.select(<int>[sceneLayer]);
        await rig.document.refresh();
        await settle(tester);
        await holdsNothingOpen(tester, rig);
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
    });

    testWidgets('that was lifted before its property went away is sent whole', (
      WidgetTester tester,
    ) async {
      for (final (Finder target, String command) in <(Finder, String)>[
        (cell('100'), EngineCommandIds.propSet),
        (find.text('1 s: 100'), EngineCommandIds.keysSet),
      ]) {
        final Rig rig = await open(tester, heavyReadLength: 0);
        rig.gate = Completer<void>();
        final TestGesture finger = await dragLeft(tester, target, 10);
        await finger.up();
        await tester.tap(find.text('Transform'));
        await tester.pumpAndSettle();
        expect(view(opacityPath), findsNothing);
        expect(rig.sentOf(command), isEmpty);
        expect(rig.edits.value, isFalse);
        rig.gate!.complete();
        rig.gate = null;
        await settle(tester);
        expect(rig.sentOf(command), isNotEmpty);
        await tester.tap(find.text('Transform'));
        await tester.pumpAndSettle();
        await settle(tester);
        await holdsNothingOpen(tester, rig);
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
    });

    testWidgets('that is taken from the finger is taken back whole', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester, heavyReadLength: 0);
      for (final Finder target in <Finder>[
        cell('100'),
        find.text('1 s: 100'),
      ]) {
        final TestGesture finger = await dragLeft(tester, target, 8);
        expect(rig.scene.steps, hasLength(1));
        await finger.cancel();
        await settle(tester);
        expect(rig.scene.steps, isEmpty);
        expect(rig.scene.valueOf(opacityPath), 100);
        expect(rig.scene.keyTimes(opacityPath), <double>[1, 2]);
        expect(target, findsOneWidget);
      }
      expect(rig.sentOf(EngineCommandIds.editUndo), hasLength(2));
      await holdsNothingOpen(tester, rig);
    });

    testWidgets('that is taken from the finger after an undo beside it takes '
        'back the step it made since, which stands on the state it began '
        'from', (WidgetTester tester) async {
      final Rig rig = await open(tester, heavyReadLength: 0);
      final TestGesture finger = await dragLeft(tester, cell('100'), 8);
      await settle(tester);
      // A call that takes no turn, as the undo of the bar does: it takes back the drag's step so
      // far, and what the drag does after it is a step of its own.
      await rig.document.undo();
      await settle(tester);
      await finger.moveBy(const Offset(-8, 0));
      await settle(tester);
      expect(rig.scene.steps, <String>['Change Property']);
      await finger.cancel();
      await settle(tester);
      expect(find.textContaining('may not be as it was'), findsNothing);
      expect(
        rig.sentOf(EngineCommandIds.editUndo),
        hasLength(2),
        reason: 'the bar\'s, and the drag\'s own',
      );
      expect(rig.scene.steps, isEmpty);
      expect(cell('100'), findsOneWidget);
      await holdsNothingOpen(tester, rig);
    });

    testWidgets('that is taken from the finger after a call beside it whose '
        'step stands on the drag\'s says the document may not be as it was, '
        'and undoes nothing', (WidgetTester tester) async {
      final Rig rig = await open(tester, heavyReadLength: 0);
      final TestGesture finger = await dragLeft(tester, cell('100'), 8);
      await settle(tester);
      // A call that takes no turn, made through the document as an app's own may be.
      await rig.document.engine.prop.set_(
        layer: const ItemReference.id(sceneLayer),
        path: blurrinessPath,
        value: 5,
        extra: <String, Object?>{
          EffectsEngine.compositionKey: sceneComposition,
        },
      );
      await settle(tester);
      expect(rig.scene.steps, <String>['Change Property', 'Change Property']);
      await finger.cancel();
      await settle(tester);
      expect(
        find.textContaining('the document may not be as it was'),
        findsOneWidget,
      );
      expect(
        rig.sentOf(EngineCommandIds.editUndo),
        isEmpty,
        reason: 'an undo would take back the other call\'s step',
      );
      expect(rig.scene.steps, <String>['Change Property', 'Change Property']);
      await tester.tap(
        find.descendant(
          of: view(opacityPath),
          matching: find.byTooltip('Add keyframe at the playhead'),
        ),
      );
      await settle(tester);
      expect(
        find.textContaining('may not be as it was'),
        findsNothing,
        reason: 'the words go with the next edit of the property',
      );
      await holdsNothingOpen(tester, rig);
    });

    testWidgets('that the engine refuses on its way is told in its words, with '
        'the value as the engine holds it', (WidgetTester tester) async {
      final Rig rig = await open(
        tester,
        heavyReadLength: 0,
        before: (String command, SentParams params) =>
            command == EngineCommandIds.propSet ? throw refusedValue : null,
      );
      await scrub(tester, cell('100'), -60);
      expect(find.text(refusedWords), findsOneWidget);
      expect(cell('100'), findsOneWidget);
      expect(rig.sentOf(EngineCommandIds.propSet), hasLength(1));
      await holdsNothingOpen(tester, rig);
    });
  });

  group('one edit at a time', () {
    testWidgets('while one is made what is pressed is shown as it cannot be, '
        'also to a person who hears the screen, and nothing else is built '
        'again', (WidgetTester tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      for (final InspectorScene scene in <InspectorScene>[
        InspectorScene()..addEffect('Invert'),
        kinds(),
      ]) {
        final Rig rig = await open(tester, scene: scene);
        if (find.text('Basic Text').evaluate().isNotEmpty) {
          await openTile(tester, 'Basic Text');
        }
        // What there is to press or to step, and whether it can be.
        Map<String, bool> can() {
          final Map<String, bool> can = <String, bool>{};
          void put(String what, {required bool may}) =>
              can['$what ${can.length}'] = may;
          for (final Element element in find.byType(IconButton).evaluate()) {
            final IconButton button = element.widget as IconButton;
            if (button.tooltip == 'Add effect') continue;
            put(button.tooltip!, may: button.onPressed != null);
            put(
              'heard: ${button.tooltip}',
              may:
                  tester
                      .getSemantics(find.byWidget(button))
                      .flagsCollection
                      .isEnabled ==
                  Tristate.isTrue,
            );
          }
          for (final Switch shown in tester.widgetList<Switch>(
            find.byType(Switch),
          )) {
            put('switch', may: shown.onChanged != null);
          }
          for (final DropdownButton<PropertyOption> menu
              in tester.widgetList<DropdownButton<PropertyOption>>(
                find.byType(DropdownButton<PropertyOption>),
              )) {
            put('menu', may: menu.onChanged != null);
          }
          // A number and a keyframe, which a step of a screen reader changes, tell their value.
          for (final SemanticsNode heard
              in find.semantics
                  .byPredicate((SemanticsNode node) => node.value.isNotEmpty)
                  .evaluate()) {
            final SemanticsData data = heard.getSemanticsData();
            for (final SemanticsAction step in <SemanticsAction>[
              SemanticsAction.increase,
              SemanticsAction.decrease,
            ]) {
              put('step ${heard.label}', may: data.hasAction(step));
            }
          }
          return can;
        }

        final Map<String, bool> before = can();
        final Iterable<String> steps = before.keys.where(
          (String what) => what.startsWith('step '),
        );
        expect(steps, isNotEmpty);
        expect(steps.map((String what) => before[what]), everyElement(isTrue));
        final List<String> built = <String>[];
        debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
          switch (element.widget) {
            case LayerInspector() ||
                PropertyNodes() ||
                EffectTile() ||
                PropertyRow() ||
                PropertyView() ||
                ValueEditor() ||
                NumberCell() ||
                KeyframeChip():
              built.add('${element.widget}');
          }
        };
        final EditHold hold = rig.edits.take()!;
        await drawn(tester);
        expect(can().values, everyElement(isFalse));
        expect(can().keys, before.keys);
        hold.giveBack();
        await drawn(tester);
        expect(can(), before);
        expect(built, isEmpty);
        debugOnRebuildDirtyWidget = null;
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
      semantics.dispose();
    });

    testWidgets('while one is made no effect can be picked, and what is asked '
        'for all the same is said not to be made', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      await tester.tap(find.byTooltip('Add effect'));
      await tester.pumpAndSettle();
      await settle(tester);
      ListTile invert() =>
          tester.widget<ListTile>(find.widgetWithText(ListTile, 'Invert'));
      expect(invert().enabled, isTrue);
      final GestureTapCallback tap = invert().onTap!;
      final EditHold hold = rig.edits.take()!;
      await drawn(tester);
      expect(invert().enabled, isFalse);
      tap();
      await drawn(tester);
      expect(
        find.descendant(
          of: find.byType(AddEffectSheet),
          matching: find.text(anotherEdit),
        ),
        findsOneWidget,
      );
      hold.giveBack();
      await drawn(tester);
      expect(invert().enabled, isTrue);
      expect(rig.sentOf(EngineCommandIds.effectApply), isEmpty);
      await tester.tap(find.text('Invert'));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(rig.scene.steps, <String>['Apply Invert']);
    });

    testWidgets('what is typed while another is made is not made, and stays '
        'to be given again', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      await tester.tap(cell('100'));
      await tester.pumpAndSettle();
      final EditHold hold = rig.edits.take()!;
      await drawn(tester);
      final Finder set = find.widgetWithText(TextButton, 'Set');
      expect(tester.widget<TextButton>(set).onPressed, isNull);
      await tester.enterText(find.byType(TextField), '70');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(find.text(anotherEdit), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '70',
      );
      expect(rig.calls, hasLength(rig.callsToOpen));
      hold.giveBack();
      await drawn(tester);
      await tester.tap(set);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(
        rig.sentOf(EngineCommandIds.propSet).single[PropSetKeys.value],
        70,
      );
      expect(find.byType(TextField), findsNothing);
      expect(cell('70'), findsOneWidget);
    });

    testWidgets('what is typed is given once, though the keyboard and the '
        'button both give it', (WidgetTester tester) async {
      final Held set = Held();
      final Rig rig = await open(
        tester,
        before: (String command, SentParams params) async {
          if (command == EngineCommandIds.propSet) await set.here();
        },
      );
      await tester.tap(cell('100'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '70');
      final VoidCallback press = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Set'))
          .onPressed!;
      await tester.testTextInput.receiveAction(TextInputAction.done);
      press();
      await set.reached(tester);
      press();
      set.letGo();
      // The sheet that has been closed stands until a frame is drawn.
      await madeAndDrawn(tester, rig);
      press();
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.text(anotherEdit), findsNothing);
      expect(rig.sentOf(EngineCommandIds.propSet), hasLength(1));
      expect(find.byType(InspectorPane), findsOneWidget);
    });

    testWidgets('what the engine refuses of what was typed is told when the '
        'sheet was dismissed meanwhile, which takes no other page with it, '
        'whether it has slid away or not', (WidgetTester tester) async {
      for (final bool gone in <bool>[false, true]) {
        final Held set = Held();
        await open(
          tester,
          before: (String command, SentParams params) async {
            if (command == EngineCommandIds.propSet) await set.here();
          },
        );
        await tester.tap(cell('100'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'abc');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await set.reached(tester);
        await dismissSheet(tester, find.byType(BottomSheet));
        if (gone) await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), gone ? findsNothing : findsOneWidget);
        set.letGo();
        await answered(tester);
        await tester.pump();
        await settle(tester);
        await tester.pumpAndSettle();
        expect(find.text(refusedWords), findsOneWidget, reason: 'gone: $gone');
        expect(find.byType(InspectorPane), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
    });

    testWidgets('what is typed for what is not shown any more is not made, and '
        'stays', (WidgetTester tester) async {
      for (final (InspectorScene scene, String tile, Finder place)
          in <(InspectorScene, String, Finder)>[
            (InspectorScene(), '', cell('100')),
            (kinds(), 'Text', find.text('Two\nlines')),
          ]) {
        final Rig rig = await open(tester, scene: scene);
        if (tile.isNotEmpty) await openTile(tester, tile);
        await tester.tap(place);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '70');
        rig.scene.select(<int>[]);
        await rig.document.refresh();
        await settle(tester);
        await tester.tap(find.text('Set'));
        await settle(tester);
        expect(find.text(notShown), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '70',
        );
        expect(rig.calls, hasLength(rig.callsToOpen));
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
    });

    testWidgets('what is pressed again before what came of the first press is '
        'on the screen does nothing: a keyframe\'s neighbour stays', (
      WidgetTester tester,
    ) async {
      final Held batch = Held();
      final Rig rig = await open(
        tester,
        before: (String command, SentParams params) async {
          if (command == EngineCommandIds.engineBatch) await batch.here();
        },
      );
      // As two fingers in one frame would press it: the button is the one of the build before.
      final VoidCallback remove = pressed(tester, 'Remove keyframe')!;
      remove();
      remove();
      await batch.reached(tester);
      rig.gate = Completer<void>();
      batch.letGo();
      await settle(tester);
      expect(rig.scene.keyTimes(opacityPath), <double>[2]);
      expect(rig.edits.value, isFalse, reason: 'nothing was read of it yet');
      remove();
      rig.gate!.complete();
      rig.gate = null;
      await answered(tester);
      expect(rig.edits.value, isFalse, reason: 'nothing was drawn of it yet');
      expect(find.text('1 s: 100'), findsOneWidget);
      remove();
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.engineBatch), hasLength(1));
      expect(rig.scene.keyTimes(opacityPath), <double>[2]);
      expect(find.text('1 s: 100'), findsNothing);
      expect(rig.edits.value, isTrue);
    });

    testWidgets('each is of what was read: none is made of what could not be '
        'read, until it is', (WidgetTester tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      const String words = 'the engine replied with';
      final InspectorScene scene = InspectorScene()..addEffect('Invert');
      final Rig rig = await open(tester, scene: scene);
      scene.misread = (String tool, EngineJson arguments, EngineJson reply) {
        if (arguments['path'] == opacityPath) reply['keys'] = 'none';
        if (tool == EngineTools.getLayer) {
          (reply['properties']! as EngineJson)['uid'] = 'none';
        }
      };
      await rig.document.refresh();
      await settle(tester);
      final Finder opacity = view(opacityPath);
      expect(
        find.descendant(of: opacity, matching: find.textContaining(words)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: opacity, matching: cell('100')),
        findsOneWidget,
        reason: 'the value stands as it was read before',
      );
      for (final IconButton button in tester.widgetList<IconButton>(
        find.descendant(of: opacity, matching: find.byType(IconButton)),
      )) {
        expect(button.onPressed, isNull, reason: button.tooltip);
      }
      expect(pressed(tester, 'Move Invert up'), isNull);
      expect(pressed(tester, 'Remove Invert'), isNull);
      expect(
        find.descendant(
          of: find.byType(EffectsSection),
          matching: find.textContaining(words),
        ),
        findsOneWidget,
        reason: 'and why is told',
      );
      expect(
        tester
            .getSemantics(find.descendant(of: opacity, matching: cell('100')))
            .getSemanticsData()
            .hasAction(SemanticsAction.increase),
        isFalse,
      );
      await scrub(
        tester,
        find.descendant(of: opacity, matching: cell('100')),
        -60,
      );
      await scrub(tester, find.text('1 s: 100'), 60);
      // What is typed is told why it is not made, and stays.
      await tester.tap(find.descendant(of: opacity, matching: cell('100')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '70');
      await tester.tap(find.text('Set'));
      await settle(tester);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.textContaining(words),
        ),
        findsOneWidget,
      );
      await dismissSheet(tester, find.byType(BottomSheet));
      await tester.pumpAndSettle();
      expect(rig.calls, hasLength(rig.callsToOpen));
      expect(rig.edits.value, isTrue);
      expect(
        pressed(tester, 'Remove Gaussian Blur'),
        isNull,
        reason: 'the tree is unread still',
      );

      scene.misread = null;
      await rig.document.refresh();
      await settle(tester);
      expect(find.textContaining(words), findsNothing);
      expect(pressed(tester, 'Move Invert up'), isNotNull);
      await tester.tap(
        find.descendant(
          of: opacity,
          matching: find.byTooltip('Add keyframe at the playhead'),
        ),
      );
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.propAddKey), hasLength(1));
      semantics.dispose();
    });
  });

  group('typing', () {
    testWidgets('happens in a sheet that stands over the keyboard, on a phone '
        'upright and held sideways', (WidgetTester tester) async {
      for (final (Size size, double keyboard) in <(Size, double)>[
        (phone, 336),
        (phone.flipped, 210),
      ]) {
        final Rig rig = await begin(tester, width: size.width);
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          EditorScope(
            environment: EditorEnvironment(store: store),
            child: MaterialApp(
              home: Scaffold(
                resizeToAvoidBottomInset: false,
                body: WorkspaceLayout(
                  key: ValueKey<Size>(size),
                  parts: editorParts,
                  session: rig.session,
                ),
              ),
            ),
          ),
        );
        await settle(tester);
        await tester.ensureVisible(find.widgetWithText(Tab, 'Inspector'));
        await tester.tap(find.widgetWithText(Tab, 'Inspector'));
        await tester.pumpAndSettle();
        await settle(tester);
        await tester.ensureVisible(cell('100'));
        await tester.pumpAndSettle();
        await tester.tap(cell('100'));
        await tester.pumpAndSettle();
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byType(TextField)).bottom,
          lessThanOrEqualTo(size.height - keyboard),
          reason: '$size',
        );
        expect(
          tester
              .widget<TextField>(find.byType(TextField))
              .decoration
              ?.labelText,
          'Opacity',
        );
        tester.view.resetViewInsets();
        await dismissSheet(tester, find.byType(BottomSheet));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byTooltip('Add effect'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add effect'));
        await tester.pumpAndSettle();
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byType(TextField)).bottom,
          lessThanOrEqualTo(size.height - keyboard),
          reason: 'the search for an effect, $size',
        );
        expect(
          tester
              .getRect(
                find.descendant(
                  of: find.byType(AddEffectSheet),
                  matching: find.byType(ListView),
                ),
              )
              .bottom,
          lessThanOrEqualTo(size.height - keyboard),
          reason: 'the effects, $size',
        );
        expect(tester.takeException(), isNull);
        tester.view.resetViewInsets();
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
    });

    testWidgets('gives nothing when the sheet is dismissed, nor when what it '
        'began with is left, even when the property has changed under it', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester);
      await tester.tap(cell('100'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '5');
      await dismissSheet(tester, find.byType(BottomSheet));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      await tester.tap(cell('100'));
      await tester.pumpAndSettle();
      rig.scene.set(opacityPath, 70);
      await rig.document.refresh();
      await settle(tester);
      await tester.tap(find.text('Set'));
      await tester.pumpAndSettle();
      await settle(tester);
      expect(cell('70'), findsOneWidget);
      expect(rig.sentOf(EngineCommandIds.propSet), isEmpty);
    });

    testWidgets('begins with the whole of a value a cell only rounds, so what '
        'is typed is weighed against the value and not the rounding', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester);
      await type(tester, cell('100'), '1.234375');
      expect(
        cell('1.23'),
        findsOneWidget,
        reason: 'the cell shows the value rounded to two places',
      );
      await tester.tap(cell('1.23'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '1.234375',
        reason:
            'the sheet holds the value itself, not the rounding the cell '
            'shows beside its name',
      );
      await tester.enterText(find.byType(TextField), '1.23');
      await tester.tap(find.text('Set'));
      await tester.pumpAndSettle();
      await settle(tester);
      expect(
        rig.sentOf(EngineCommandIds.propSet).last[PropSetKeys.value],
        1.23,
      );
    });

    testWidgets('a part of a vector sets the whole of it, with the others as '
        'they are when it is given', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      final Finder y = find.descendant(
        of: view(positionPath),
        matching: cell('y 180'),
      );
      await type(tester, y, '50');
      expect(
        rig.sentOf(EngineCommandIds.propSet).single[PropSetKeys.value],
        <Object?>[320, 50, 0],
      );
      await type(
        tester,
        find.descendant(of: view(positionPath), matching: cell('x 320')),
        'left',
      );
      expect(
        rig.sentOf(EngineCommandIds.propSet).last[PropSetKeys.value],
        <Object?>['left', 50, 0],
        reason: 'for the engine to refuse in its own words',
      );
      await tester.tap(
        find.descendant(of: view(positionPath), matching: cell('x 320')),
      );
      await tester.pumpAndSettle();
      rig.scene.set(positionPath, <Object?>[320, 60, 7]);
      await rig.document.refresh();
      await settle(tester);
      await tester.enterText(find.byType(TextField), '10');
      await tester.tap(find.text('Set'));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(rig.scene.valueOf(positionPath), <Object?>[10, 60, 7]);
    });

    test(
      'gives a number when it is one that JSON has, and the text itself when '
      'it is not',
      () {
        expect(numberOrText('50'), 50);
        expect(numberOrText('1e2'), 100);
        expect(numberOrText(' 7 '), 7);
        expect(numberOrText('-0.5'), -0.5);
        for (final String text in <String>[
          '50,5',
          'abc',
          '',
          'NaN',
          'Infinity',
          '-Infinity',
          '1e400',
        ]) {
          expect(numberOrText(text), text);
        }
      },
    );
  });

  group('a property of each kind', () {
    testWidgets('a layer\'s text is typed, lines and all', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester, scene: kinds());
      rig.scene.set('text/sourceText', 'One', layer: kindsLayer);
      await rig.document.refresh();
      await openTile(tester, 'Text');
      await tester.tap(find.text('One'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).maxLines,
        greaterThan(1),
      );
      await tester.enterText(find.byType(TextField), 'Three\nother\nlines');
      await tester.tap(find.text('Set'));
      await tester.pumpAndSettle();
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.propSet), <EngineJson>[
        <String, Object?>{
          PropSetKeys.layer: ItemReference.id(kindsLayer).toJson(),
          PropSetKeys.path: 'text/sourceText',
          PropSetKeys.value: 'Three\nother\nlines',
          EffectsEngine.compositionKey: sceneComposition,
        },
      ]);
      expect(find.text('Three\nother\nlines'), findsOneWidget);
    });

    testWidgets('an effect\'s text is typed', (WidgetTester tester) async {
      final Rig rig = await open(tester, scene: kinds());
      await openTile(tester, 'Basic Text');
      await type(
        tester,
        find.descendant(
          of: view('effects/#2/text'),
          matching: find.text('Text').last,
        ),
        'Other',
      );
      expect(
        rig.sentOf(EngineCommandIds.propSet).single[PropSetKeys.value],
        'Other',
      );
      Future<int?> linesTyped(String shown) async {
        await tester.tap(
          find.descendant(
            of: view('effects/#2/text'),
            matching: find.text(shown),
          ),
        );
        await tester.pumpAndSettle();
        final int? lines = tester
            .widget<TextField>(find.byType(TextField))
            .maxLines;
        await dismissSheet(tester, find.byType(BottomSheet));
        await tester.pumpAndSettle();
        return lines;
      }

      expect(await linesTyped('Other'), 1);
      rig.scene.set('effects/#2/text', 'a\nb', layer: kindsLayer);
      await rig.document.refresh();
      await settle(tester);
      expect(await linesTyped('a\nb'), greaterThan(1));
    });

    testWidgets(
      'a layer is picked among the composition\'s, and none is one of '
      'them',
      (WidgetTester tester) async {
        final Rig rig = await open(tester, scene: kinds());
        await openTile(tester, '3D Layer Instance');
        final Finder menu = find.descendant(
          of: view('effects/#1/layer'),
          matching: find.byType(DropdownButton<PropertyOption>),
        );
        Future<void> pick(String name) async {
          await tester.tap(menu);
          await tester.pumpAndSettle();
          await tester.tap(find.text(name).last);
          await tester.pumpAndSettle();
          await settle(tester);
        }

        expect(
          tester
              .widget<DropdownButton<PropertyOption>>(menu)
              .items
              ?.map(
                (DropdownMenuItem<PropertyOption> item) => item.value?.label,
              ),
          <String>['None', 'Two', 'Fill'],
        );
        await pick('Fill');
        expect(rig.sentOf(EngineCommandIds.propSet).last, <String, Object?>{
          PropSetKeys.layer: ItemReference.id(kindsLayer).toJson(),
          PropSetKeys.path: 'effects/#1/layer',
          PropSetKeys.value: sceneLayer,
          EffectsEngine.compositionKey: sceneComposition,
        });
        await pick('None');
        expect(
          rig.sentOf(EngineCommandIds.propSet).last,
          containsPair(PropSetKeys.value, null),
        );
        rig.scene.set('effects/#1/layer', 999, layer: kindsLayer);
        await rig.document.refresh();
        await settle(tester);
        expect(find.text('Layer 999'), findsOneWidget);
      },
    );

    testWidgets('a switch, a choice of a menu and a colour are set', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester, scene: kinds());
      await openTile(tester, 'Basic Text');
      final Finder toggle = find.descendant(
        of: view('effects/#2/compositeOnOriginal'),
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await settle(tester);
      expect(
        rig.sentOf(EngineCommandIds.propSet).last[PropSetKeys.value],
        false,
      );
      await tester.tap(
        find.descendant(
          of: view('effects/#2/alignment'),
          matching: find.byType(DropdownButton<PropertyOption>),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Right').last);
      await tester.pumpAndSettle();
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.propSet).last[PropSetKeys.value], 2);
      await openTile(tester, 'Fill and Stroke');
      await type(
        tester,
        find.descendant(
          of: view('effects/#2/fillAndStroke/fillColor'),
          matching: cell('g 0'),
        ),
        '0.5',
      );
      expect(
        rig.sentOf(EngineCommandIds.propSet).last[PropSetKeys.value],
        <Object?>[1, 0.5, 0, 1],
      );
    });

    testWidgets('a reply that lists a colour wrong is refused in the engine\'s '
        'own words, not drawn', (WidgetTester tester) async {
      final Rig rig = await open(tester, scene: kinds());
      await openTile(tester, 'Basic Text');
      await openTile(tester, 'Fill and Stroke');
      const String fill = 'effects/#2/fillAndStroke/fillColor';
      rig.scene.misread =
          (String tool, EngineJson arguments, EngineJson reply) {
            if (arguments['path'] == fill) reply['value'] = <Object?>[1.0, 0.0];
          };
      await rig.document.refresh();
      await settle(tester);
      expect(
        tester.takeException(),
        isNull,
        reason:
            'a reply of the wrong shape is a typed refusal, never a drawn '
            'half colour nor a crash',
      );
      expect(
        tester.widget<PropertyView>(view(fill)).failure,
        isA<InternalErrorException>().having(
          (InternalErrorException refused) => refused.message,
          'message',
          allOf(
            contains('the engine replied with a list'),
            contains('a list of four numbers'),
          ),
        ),
        reason: 'the read refused the reply by its type, naming both shapes',
      );
      expect(
        find.descendant(
          of: view(fill),
          matching: find.textContaining('the engine replied with a list'),
        ),
        findsOneWidget,
        reason: 'the row tells the refusal in words while it holds a value',
      );
      for (final (String channel, String held) in <(String, String)>[
        ('r', '1'),
        ('g', '0'),
        ('b', '0'),
        ('a', '1'),
      ]) {
        expect(
          find.descendant(of: view(fill), matching: cell('$channel $held')),
          findsOneWidget,
          reason:
              'every channel keeps standing as the engine last answered it, '
              'none drawn half of the reply that was refused',
        );
      }
    });

    testWidgets(
      'a path, a gradient and a menu whose choices the engine does not '
      'list are shown as the engine holds them, and cannot be set',
      (WidgetTester tester) async {
        await open(tester, scene: kinds());
        await openTile(tester, 'Masks');
        await openTile(tester, 'Mask 1');
        await openTile(tester, 'Layer Styles');
        await openTile(tester, 'Gradient Overlay');
        await openTile(tester, '3D Layer Instance');
        for (final (String path, String starts) in <(String, String)>[
          ('masks/mask/path', '{"t":"Path"'),
          ('layerStyles/gradientOverlay/colors', '{"t":"Gradient"'),
          ('effects/#1/layerSource', '2'),
        ]) {
          expect(
            find.descendant(
              of: view(path),
              matching: find.textContaining(
                RegExp('^${RegExp.escape(starts)}'),
              ),
            ),
            findsOneWidget,
            reason: path,
          );
          expect(
            find.descendant(of: view(path), matching: find.byType(InkWell)),
            findsOneWidget,
            reason: 'the keyframe button of $path, and no control of its value',
          );
        }
      },
    );

    testWidgets(
      'an expression\'s is what it gives, and why it gives nothing of '
      'its own',
      (WidgetTester tester) async {
        const String rotation = 'transform/rotation';
        final InspectorScene scene = kinds();
        final Rig rig = await open(tester, scene: scene);
        expect(find.text('Its expression gives 45'), findsOneWidget);
        expect(
          find.descendant(of: view(rotation), matching: cell('0')),
          findsOneWidget,
          reason: 'the property\'s own value is what is changed',
        );
        const String words = 'Error at line 1: ReferenceError';
        scene.misread = (String tool, EngineJson arguments, EngineJson reply) {
          if (arguments['path'] == rotation) reply['expressionError'] = words;
        };
        await rig.document.refresh();
        await settle(tester);
        expect(find.text(words), findsOneWidget);
      },
    );
  });

  group('a group deeper than the tree is read', () {
    testWidgets('is read when it is opened, with what was open left open', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester, scene: kinds());
      Iterable<Object?> depths() => rig.scene.asked
          .where((String read) => read.startsWith('${EngineTools.getLayer} '))
          .map(
            (String read) =>
                (jsonDecode(read.substring(read.indexOf(' ')))
                    as Map<String, Object?>)['depth'],
          );
      await openTile(tester, 'Basic Text');
      expect(depths().toSet(), <Object?>{treeDepth});
      expect(find.text('Fill Color'), findsNothing);
      await openTile(tester, 'Fill and Stroke');
      expect(depths().toSet(), <Object?>{treeDepth, treeDepth + 1});
      expect(find.text('Fill Color'), findsOneWidget);
      expect(cell('r 1'), findsNWidgets(2), reason: 'the fill and the stroke');
      expect(
        find.text('Size'),
        findsOneWidget,
        reason: 'a property of the effect that was open',
      );
      expect(depths().last, treeDepth + 1);
    });

    testWidgets('is read as deep as it is opened', (WidgetTester tester) async {
      await open(tester, scene: kinds());
      await openTile(tester, 'Text');
      await openTile(tester, 'Animators');
      await openTile(tester, 'Animator 1');
      await openTile(tester, 'Properties');
      expect(
        find.descendant(
          of: find.widgetWithText(ExpansionTile, 'Properties'),
          matching: find.text('Opacity'),
        ),
        findsOneWidget,
      );
      expect(find.text('Reading…'), findsNothing);
    });

    testWidgets('whose deeper reading is refused says so in the engine-shaped '
        'words, where it was reading itself, and leaves what was read '
        'standing', (WidgetTester tester) async {
      final Rig rig = await open(
        tester,
        scene: kinds()
          ..misread = (String tool, EngineJson arguments, EngineJson reply) {
            if (arguments case {'depth': final int depth}
                when depth > treeDepth) {
              reply['properties'] = 'no list for it';
            }
          },
      );
      await openTile(tester, 'Basic Text');
      await openTile(tester, 'Fill and Stroke');
      await settle(tester);
      expect(
        find.text('Reading…'),
        findsNothing,
        reason: 'the group tells what happened instead of reading forever',
      );
      expect(
        find.descendant(
          of: find.widgetWithText(ExpansionTile, 'Fill and Stroke').last,
          matching: find.textContaining(
            'the engine replied with text for `properties`',
          ),
        ),
        findsOneWidget,
        reason:
            'the refused reading is told in the words of the shape that '
            'came back wrong',
      );
      expect(
        find.text('Fill Color'),
        findsNothing,
        reason: 'what was not read names nothing',
      );
      expect(
        find.text('Basic Text'),
        findsOneWidget,
        reason: 'what was read stands all the same',
      );
      expect(rig.scene.asked.length, lessThan(mostReads));
    });
  });

  group('a slice that closes', () {
    testWidgets('with every other, as a purge of the history does it, is asked '
        'for again', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      await type(tester, cell('100'), '30');
      rig.scene.purgeHistory();
      await rig.document.refresh();
      await settle(tester);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Fill'), findsOneWidget);
      expect(cell('30'), findsOneWidget);
      // What is shown goes on being read, and to be changed.
      rig.scene.set(opacityPath, 40);
      await rig.document.refresh();
      await settle(tester);
      expect(cell('40'), findsOneWidget);
      await type(tester, cell('40'), '50');
      expect(cell('50'), findsOneWidget);
    });

    testWidgets('before it was read names nothing, and the rounds rest: '
        'nothing is shown as being read', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene()
        ..select(<int>[sceneLayer, 999]);
      final Rig rig = await open(tester, scene: scene);
      final int asked = rig.scene.asked.length;
      expect(asked, lessThan(500), reason: 'the rounds were few');
      await settle(tester);
      await settle(tester);
      expect(rig.scene.asked, hasLength(asked), reason: 'the rounds rest');
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Fill'), findsOneWidget);
    });

    testWidgets('is none that could not be read, which is told in words until '
        'it is read', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene()
        ..misread = (String tool, EngineJson arguments, EngineJson reply) {
          if (tool == EngineTools.getLayer) {
            (reply['properties']! as EngineJson)['uid'] = 'none';
          }
        };
      final Rig rig = await open(tester, scene: scene);
      expect(find.textContaining('the engine replied with'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      scene.misread = null;
      await rig.document.refresh();
      await settle(tester);
      expect(find.textContaining('the engine replied with'), findsNothing);
      expect(cell('100'), findsOneWidget);
    });

    testWidgets('and names another property than the row\'s is not shown as '
        'the row\'s', (WidgetTester tester) async {
      final Rig rig = await begin(tester);
      final InspectorController inspector = InspectorController(rig.document);
      addTearDown(inspector.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PropertyRow(
              scope: LayerScope(
                inspector: inspector,
                edits: rig.edits,
                composition: sceneComposition,
                layer: sceneLayer,
              ),
              node: OutlineNode.of(
                const PropertyNode(
                  path: opacityPath,
                  name: 'Another',
                  match: 'opacity',
                  uid: 4321,
                  type: 'scalar',
                ),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      expect(find.text('Reading…'), findsOneWidget);
      expect(find.byType(NumberCell), findsNothing);
      expect(find.byType(IconButton), findsNothing);
    });

    testWidgets('holds what was read before while a deeper one is read, and no '
        'longer', (WidgetTester tester) async {
      final Rig rig = await begin(tester);
      final LayerSlices slices = rig.document
          .composition(sceneComposition)
          .layer(kindsLayer);
      var depth = 1;
      final HeldSlice<LayerPropertiesState> held =
          HeldSlice<LayerPropertiesState>(
            () => slices.properties(depth: depth),
          );
      addTearDown(held.dispose);
      depth = treeDepth;
      held.askAgain();
      await settle(tester);
      final LayerPropertiesState? shallow = held.value;
      expect(shallow?.root.children, isNotEmpty);
      depth = treeDepth + 1;
      held.askAgain();
      expect(held.value, shallow);
      await settle(tester);
      expect(held.value, isNot(shallow));
      // One that another has read already is told of at once, since no round tells of it again.
      final HeldSlice<LayerPropertiesState> other =
          HeldSlice<LayerPropertiesState>(
            () => slices.properties(depth: treeDepth + 2),
          );
      addTearDown(other.dispose);
      await settle(tester);
      var told = 0;
      held.addListener(() => told++);
      depth = treeDepth + 2;
      held.askAgain();
      expect(held.value, same(other.value));
      expect(told, 1);
      // One that is gone before the new one was read is not shown as it was.
      depth = treeDepth + 3;
      held.askAgain();
      expect(held.value, same(other.value));
      rig.scene.misread =
          (String tool, EngineJson arguments, EngineJson reply) {
            if (namedAmong(arguments['layer'], <int>[kindsLayer]) != null) {
              throw StandInRefusal(
                'invalid parameters for `layer.tree`: no layer '
                '${jsonEncode(arguments['layer'])}',
              );
            }
          };
      await rig.document.refresh();
      await settle(tester);
      expect(held.value, isNull);
      expect(held.isGone, isTrue);
    });
  });

  group('two layers', () {
    testWidgets('that are selected are shown one under the other, and what is '
        'done to one is that one\'s', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene()
        ..select(<int>[kindsLayer, sceneLayer]);
      tester.view.physicalSize = const Size(390, 4000);
      final Rig rig = await begin(tester, scene: scene);
      tester.view.physicalSize = const Size(390, 4000);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: InspectorPane(session: rig.session)),
        ),
      );
      await settle(tester);
      expect(find.text('Two'), findsOneWidget);
      expect(find.text('Fill'), findsOneWidget);
      expect(view(opacityPath), findsNWidgets(2));
      await type(
        tester,
        find.descendant(of: view(opacityPath).last, matching: cell('100')),
        '30',
      );
      expect(
        rig.sentOf(EngineCommandIds.propSet).single[PropSetKeys.layer],
        ItemReference.id(sceneLayer).toJson(),
      );
    });
  });

  group('a person who hears the screen', () {
    for (final (String, double) screen in <(String, double)>[
      ('a phone', 390),
      ('a tablet\'s pane', 300),
    ]) {
      testWidgets(
        'finds a name on everything that is tapped, and everything as '
        'large as a finger asks, on ${screen.$1}',
        (WidgetTester tester) async {
          final SemanticsHandle semantics = tester.ensureSemantics();
          for (final InspectorScene scene in <InspectorScene>[
            InspectorScene()..addEffect('Invert'),
            kinds(),
          ]) {
            await open(tester, scene: scene, width: screen.$2);
            if (find.text('Basic Text').evaluate().isNotEmpty) {
              await openTile(tester, 'Basic Text');
            }
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
            await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
            await tester.pumpWidget(const SizedBox());
            await settle(tester);
          }
          semantics.dispose();
        },
      );
    }

    testWidgets('is told what each value is of, and steps a number and a '
        'keyframe, each step a call of its own', (WidgetTester tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      final Rig rig = await open(tester);
      expect(
        tester.getSemantics(cell('100')),
        isSemantics(
          label: 'Opacity',
          value: '100',
          increasedValue: '101',
          decreasedValue: '99',
          hasIncreaseAction: true,
          hasDecreaseAction: true,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(
          find.descendant(of: view(positionPath), matching: cell('y 180')),
        ),
        isSemantics(label: 'Position y', value: '180'),
      );
      tester.semantics.decrease(find.semantics.byLabel('Opacity').last);
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.propSet), <EngineJson>[
        <String, Object?>{
          PropSetKeys.layer: ItemReference.id(sceneLayer).toJson(),
          PropSetKeys.path: opacityPath,
          PropSetKeys.value: 99,
          EffectsEngine.compositionKey: sceneComposition,
        },
      ]);
      final FinderBase<SemanticsNode> keyframe = find.semantics.byLabel(
        'Keyframe, 100',
      );
      expect(keyframe, findsOne);
      tester.semantics.increase(keyframe);
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.keysSet), <EngineJson>[
        <String, Object?>{
          KeysSetKeys.layer: ItemReference.id(sceneLayer).toJson(),
          KeysSetKeys.path: opacityPath,
          KeysSetKeys.time: 1,
          KeysSetKeys.newTime: 1 + keyframeStep,
          KeysSetKeys.timeBase: 'comp',
          EffectsEngine.compositionKey: sceneComposition,
        },
      ]);
      tester.semantics.decrease(keyframe);
      await settle(tester);
      expect(
        rig.sentOf(EngineCommandIds.keysSet).last[KeysSetKeys.newTime],
        moreOrLessEquals(1),
      );
      semantics.dispose();
    });

    testWidgets('is told of one property at a time, under the name of its '
        'layer', (WidgetTester tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await open(tester);
      for (final String name in <String>['Anchor Point', 'Opacity']) {
        expect(tester.getSemantics(find.text(name)), isSemantics(label: name));
      }
      for (final String header in <String>['Fill', 'Effects']) {
        expect(
          tester.getSemantics(find.text(header)),
          isSemantics(label: header, isHeader: true),
        );
      }
      semantics.dispose();
    });

    testWidgets('is told what the engine refuses as it comes', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await open(tester);
      await type(tester, cell('100'), 'abc');
      expect(
        tester.getSemantics(find.text(refusedWords)),
        isSemantics(label: refusedWords, isLiveRegion: true),
      );
      semantics.dispose();
    });

    testWidgets('is told the name of a switch, a menu and a text', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await open(tester, scene: kinds());
      await openTile(tester, 'Basic Text');
      for (final String path in <String>[
        'effects/#2/compositeOnOriginal',
        'effects/#2/alignment',
        'effects/#2/text',
      ]) {
        final PropertyView shown = tester.widget<PropertyView>(view(path));
        final SemanticsNode node = tester.getSemantics(
          find.descendant(
            of: view(path),
            matching: find.byWidgetPredicate(
              (Widget widget) => widget is MergeSemantics,
            ),
          ),
        );
        expect(node.label, startsWith(shown.node.name), reason: path);
        expect(
          node.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
          reason: path,
        );
      }
      semantics.dispose();
    });
  });

  group('what is built again', () {
    testWidgets('when a value changes is that property alone, and not the '
        'tree nor another property', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene();
      final Rig rig = await open(tester, scene: scene);
      final Map<String, int> views = <String, int>{};
      var trees = 0;
      debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
        switch (element.widget) {
          case PropertyView(:final OutlineNode node):
            views[node.path] = (views[node.path] ?? 0) + 1;
          case PropertyNodes():
            trees++;
        }
      };
      scene.set(opacityPath, 70);
      await rig.document.refresh();
      await settle(tester);
      expect(cell('70'), findsOneWidget);
      expect(views, <String, int>{opacityPath: 1});
      expect(trees, 0, reason: 'the outline of the tree did not change');
    });

    testWidgets('while a value is dragged is the property dragged and no '
        'other', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      final Map<String, int> views = <String, int>{};
      debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
        if (element.widget case PropertyView(:final OutlineNode node)) {
          views[node.path] = (views[node.path] ?? 0) + 1;
        }
      };
      await scrub(tester, cell('100'), -40);
      expect(views.keys, <String>[opacityPath]);
      expect(views[opacityPath], greaterThan(1));
      expect(rig.sentOf(EngineCommandIds.propSet), isNotEmpty);
    });

    testWidgets(
      'when the playhead moves is what is animated, and a keyframe is '
      'added where the playhead is now',
      (WidgetTester tester) async {
        final InspectorScene scene = InspectorScene();
        final Rig rig = await open(tester, scene: scene);
        final List<String> steps = scene.steps;
        final Map<String, int> views = <String, int>{};
        var others = 0;
        debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
          switch (element.widget) {
            case PropertyView(:final OutlineNode node):
              views[node.path] = (views[node.path] ?? 0) + 1;
            case PropertyNodes() || PropertyRow() || LayerInspector():
              others++;
          }
        };
        // From the one keyframe to the other, which hold 100 and 20.
        for (var frame = 1; frame <= 30; frame++) {
          scene.setPlayhead(1 + frame / 30);
          await rig.document.refresh();
          await tester.pump();
          expect(
            find.descendant(
              of: view(opacityPath),
              matching: cell(shortNumber(100 - 80 * frame / 30)),
            ),
            findsOneWidget,
          );
        }
        expect(scene.steps, steps, reason: 'nothing was changed');
        expect(views, <String, int>{opacityPath: 30});
        expect(others, 30, reason: 'the one row whose value changed');
        await tester.tap(
          find.descendant(
            of: view(positionPath),
            matching: find.byTooltip('Add keyframe at the playhead'),
          ),
        );
        await settle(tester);
        expect(
          rig.sentOf(EngineCommandIds.propAddKey).single[PropAddKeyKeys.time],
          2,
        );
      },
    );

    testWidgets('when a property of another layer changes is nothing', (
      WidgetTester tester,
    ) async {
      final InspectorScene scene = InspectorScene();
      final Rig rig = await open(tester, scene: scene);
      var built = 0;
      debugOnRebuildDirtyWidget = (Element element, bool builtOnce) => built++;
      scene.set(opacityPath, 5, layer: kindsLayer);
      await rig.document.refresh();
      await settle(tester);
      expect(built, 0);
    });

    testWidgets('when an effect comes is the tree, which has changed', (
      WidgetTester tester,
    ) async {
      final InspectorScene scene = InspectorScene();
      final Rig rig = await open(tester, scene: scene);
      var trees = 0;
      debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
        if (element.widget is PropertyNodes) trees++;
      };
      scene.addEffect('Invert');
      await rig.document.refresh();
      await settle(tester);
      expect(find.text('Invert'), findsOneWidget);
      expect(trees, greaterThan(0));
    });
  });

  group('the outline of a tree', () {
    PropertyNode property({
      String name = 'Opacity',
      int uid = 15,
      Object? value = 100,
      List<PropertyKey> keys = const <PropertyKey>[],
      String? expression,
    }) => PropertyNode(
      path: opacityPath,
      name: name,
      match: 'opacity',
      uid: uid,
      type: 'scalar',
      value: value,
      keys: keys,
      expression: expression,
    );

    OutlineNode outline(PropertyNode node) => OutlineNode.of(
      PropertyNode(
        path: 'transform',
        name: 'Transform',
        match: 'transform',
        uid: 16,
        children: <PropertyNode>[node],
      ),
    );

    test('is the same when only a value, a keyframe or an expression '
        'changed', () {
      final OutlineNode before = outline(property());
      final OutlineNode after = outline(
        property(
          value: 70,
          expression: 'time',
          keys: const <PropertyKey>[
            PropertyKey(
              time: 1,
              value: 70,
              inInterpolation: 'Linear',
              outInterpolation: 'Linear',
            ),
          ],
        ),
      );
      expect(after, before);
      expect(after.hashCode, before.hashCode);
    });

    test('is another when a name, a uid or a node comes or goes', () {
      final OutlineNode before = outline(property());
      expect(outline(property(name: 'Alpha')), isNot(before));
      expect(outline(property(uid: 99)), isNot(before));
      OutlineNode group({required bool truncated}) => OutlineNode.of(
        PropertyNode(
          path: 'text/animators',
          name: 'Animators',
          match: 'animators',
          uid: 48,
          children: const <PropertyNode>[],
          truncated: truncated,
        ),
      );
      expect(group(truncated: true), isNot(group(truncated: false)));
      expect(
        OutlineNode.of(
          PropertyNode(
            path: 'transform',
            name: 'Transform',
            match: 'transform',
            uid: 16,
            children: const <PropertyNode>[],
          ),
        ),
        isNot(before),
      );
    });
  });

  group('a number', () {
    test('is scrubbed finer below one and coarser above ten', () {
      expect(scrubStep(0), 0.01);
      expect(scrubStep(0.99), 0.01);
      expect(scrubStep(-0.5), 0.01);
      expect(scrubStep(1), 0.1);
      expect(scrubStep(9.9), 0.1);
      expect(scrubStep(10), 1);
      expect(scrubStep(-320), 1);
    });

    test('is written as short as it can be', () {
      expect(shortNumber(100), '100');
      expect(shortNumber(100.0), '100');
      expect(shortNumber(0.5), '0.5');
      expect(shortNumber(1.239), '1.24');
      expect(shortNumber(-3), '-3');
      expect(shortNumber(10), '10');
    });

    test('below one is written with the decimals a part of a colour has, and '
        'nothing is written as a zero below none', () {
      expect(shortNumber(0.3333333), '0.3333');
      expect(shortNumber(-0.004), '-0.004');
      expect(shortNumber(0.00001), '0');
      expect(shortNumber(-0.00001), '0');
    });

    test('too large for decimals keeps the zeros of its exponent', () {
      expect(shortNumber(1.5e30), '1.5e+30');
      expect(shortNumber(100000), '100000');
    });
  });

  group('a value that is only shown', () {
    test('is in a few characters, and anything but numbers as the engine holds '
        'it', () {
      expect(valueWords(1.239), '1.24');
      expect(valueWords(<Object?>[1, 0.5, 0.0]), '1, 0.5, 0');
      expect(valueWords(null), 'none');
      expect(valueWords('a text'), 'a text');
      expect(valueWords(true), 'true');
      expect(valueWords(<String, Object?>{'t': 'Path'}), '{"t":"Path"}');
    });
  });

  group('the engine\'s list of effects', () {
    test('is read for what it offers and no more', () {
      expect(
        effectChoicesIn(<Object?>[
          <String, Object?>{
            'id': 'a',
            'name': 'A',
            'category': 'C',
            'params': 1,
          },
          <String, Object?>{'id': 'b'},
          'c',
        ]),
        <EffectChoice>[(id: 'a', name: 'A', category: 'C')],
      );
      expect(effectChoicesIn(null), isEmpty);
      expect(effectChoicesIn(<String, Object?>{}), isEmpty);
    });
  });
}
