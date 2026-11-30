// The example editor's inspector with no device: the selected layer's properties as the engine's
// own replies give them, what a drag, typing, a keyframe and an effect send an engine that stands in
// for one, and which widgets are built again when a value changes. `integration_test/
// inspector_test.dart` runs it over a real engine.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/project_session.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/inspector/add_effect_sheet.dart';
import 'package:effects_dart_example/editor/inspector/held_slice.dart';
import 'package:effects_dart_example/editor/inspector/inspector_pane.dart';
import 'package:effects_dart_example/editor/inspector/keyframe_list.dart';
import 'package:effects_dart_example/editor/inspector/layer_inspector.dart';
import 'package:effects_dart_example/editor/inspector/layer_scope.dart';
import 'package:effects_dart_example/editor/inspector/number_cell.dart';
import 'package:effects_dart_example/editor/inspector/property_calls.dart';
import 'package:effects_dart_example/editor/inspector/property_group.dart';
import 'package:effects_dart_example/editor/inspector/property_outline.dart';
import 'package:effects_dart_example/editor/inspector/property_row.dart';
import 'package:effects_dart_example/editor/inspector/value_editor.dart';
import 'package:effects_dart_example/editor/inspector/value_words.dart';
import 'package:effects_dart_example/editor/shell/parts.dart';
import 'package:effects_dart_example/editor/shell/workspace_layout.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'inspector_scene.dart';
import 'stand_in_engine.dart';

/// The size of a phone's screen, and of a tablet's, in logical pixels.
const Size phone = Size(390, 844);
const Size tablet = Size(1180, 820);

/// How the engine refuses a value it cannot take, as its command line words it.
const String refusedWords =
    'invalid parameters for `prop.set`: can\'t use "abc" for a scalar property';

/// What the engine answers a call of [command] with: it makes the change a call of the inspector
/// makes to [scene], as the engine does, and answers as it does.
typedef Answering = FutureOr<Object?> Function(
  String command,
  Map<String, Object?> params,
);

/// One test's project, over an engine that answers the reads of [scene] and the calls of
/// [answering].
final class Rig {
  Rig._(this.scene, this.engine, this.session);

  final InspectorScene scene;
  final StandInEngine engine;
  final ProjectSession session;

  /// What every read of a round waits for, or `null` when it is answered at once.
  Completer<void>? gate;

  EffectsDocument get document => session.document;

  /// The calls the engine was sent that named a command, each as its command and its keys.
  List<({String command, Map<String, Object?> params})> get calls =>
      <({String command, Map<String, Object?> params})>[
        for (final String request in engine.sent)
          if (jsonDecode(request.substring(request.indexOf(' '))) case {
            'command': final String command,
            'params': final Map<String, Object?> params,
          })
            (command: command, params: params),
      ];

  /// The calls sent of [command].
  List<Map<String, Object?>> sentOf(String command) => <Map<String, Object?>>[
    for (final call in calls)
      if (call.command == command) call.params,
  ];
}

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

  /// A scene's answers to the calls of the inspector, as the engine makes them.
  /// The effects the stand-in's list answers with, whole. An apply names one listed here and no
  /// other, so the stand-in cannot take an effect its own list never named.
  const List<Map<String, Object?>> effectCatalog = <Map<String, Object?>>[
    <String, Object?>{
      'id': 'ec.channel.invert',
      'name': 'Invert',
      'category': 'Channel',
      'params': <Object?>[],
    },
    <String, Object?>{
      'id': 'ec.blur.gaussian',
      'name': 'Gaussian Blur',
      'category': 'Blur & Sharpen',
      'params': <Object?>[],
    },
  ];

  Answering engineOf(
    InspectorScene scene, {
    Answering? refusing,
  }) => (String command, Map<String, Object?> params) async {
    final Object? refused = await refusing?.call(command, params);
    if (refused != null) return refused;
    final String path = '${params['path']}';
    switch (command) {
      case EngineCommandIds.propSet:
        scene.step(
          'Change Property',
          params['merge'],
          () => scene.setValue(
            path,
            params['value'],
            layer: (params['layer']! as num).toInt(),
          ),
        );
        return params['value'];
      case EngineCommandIds.editUndo:
        // The engine refuses an undo in the first state, and takes no step for the refusal.
        if (!scene.canUndo) {
          final String words =
              'command `${EngineCommandIds.editUndo}` is not available right '
              'now: nothing to undo';
          throw CommandFailedException(
            EngineCommandIds.editUndo,
            words,
            message: '${EngineCommandIds.editUndo}: $words',
          );
        }
        return <String, Object?>{'undone': scene.undo()};
      case EngineCommandIds.editRedo:
        // And a redo with nothing ahead, all the same.
        if (!scene.canRedo) {
          final String words =
              'command `${EngineCommandIds.editRedo}` is not available right '
              'now: nothing to redo';
          throw CommandFailedException(
            EngineCommandIds.editRedo,
            words,
            message: '${EngineCommandIds.editRedo}: $words',
          );
        }
        return <String, Object?>{'redone': scene.redo()};
      case EngineCommandIds.propAddKey:
        // A keyframe the engine takes is a step of its own, named 'Add Keyframe' as the recorded
        // sessions name it, and it belongs to the layer the call names.
        final int layer = (params['layer']! as num).toInt();
        final double time = (params['time']! as num).toDouble();
        final Object? value =
            params['value'] ?? scene.valueOf(path, layer: layer);
        scene.step(
          'Add Keyframe',
          null,
          () => scene.addKey(path, time, value, layer: layer),
        );
        return <String, Object?>{
          'compTime': time,
          'count': scene.keyTimes(path, layer: layer).length,
          'layerTime': time,
          'time': time,
        };
      case EngineCommandIds.keysSet:
        final int layer = (params['layer']! as num).toInt();
        final double to = (params['newTime']! as num).toDouble();
        scene.step(
          'Edit Keyframe',
          params['merge'],
          () => scene.moveKey(
            path,
            (params['time']! as num).toDouble(),
            to,
            layer: layer,
          ),
        );
        return <String, Object?>{'compTime': to, 'layerTime': to};
      case EngineCommandIds.engineBatch:
        final List<Object?> steps = params['steps']! as List<Object?>;
        // The engine selects and deletes keyframes in the composition it has active, so a
        // removing batch opens the composition, selects the keyframe, and deletes it, in that
        // order and no other: the step that deletes names nothing of its own.
        expect(
          <Object?>[
            for (final Object? step in steps)
              (step! as Map<String, Object?>)['command'],
          ],
          <Object?>[
            EngineCommandIds.compOpen,
            EngineCommandIds.keysSelect,
            EngineCommandIds.keysDelete,
          ],
        );
        // The step that opens makes the composition the pane asked in active, not whichever one
        // the engine was standing in.
        expect(
          (steps[0]! as Map<String, Object?>)['params']!
              as Map<String, Object?>,
          <String, Object?>{'comp': sceneComposition},
        );
        expect(
          (steps[2]! as Map<String, Object?>)['params']!
              as Map<String, Object?>,
          isEmpty,
        );
        final Map<String, Object?> select =
            (steps[1]! as Map<String, Object?>)['params']!
                as Map<String, Object?>;
        final Map<String, Object?> key =
            (select['keys']! as List<Object?>).single! as Map<String, Object?>;
        final double time = (key['time']! as num).toDouble();
        // The removal is a step of the history too, under the name the controller gives the
        // batch, and the keyframe is removed from the layer the selection names it on.
        scene.step(
          InspectorController.removeKeyframeStepName,
          null,
          () => scene.removeKey(
            key['path']! as String,
            time,
            layer: (key['layer']! as num).toInt(),
          ),
        );
        return <String, Object?>{
          'results': <Object?>[
            <String, Object?>{},
            <String, Object?>{
              'keys': <Object?>[
                <String, Object?>{'compTime': time, 'layerTime': time},
              ],
            },
            <String, Object?>{},
          ],
        };
      case EngineCommandIds.effectList:
        return effectCatalog;
      case EngineCommandIds.effectApply:
        final String effect = params['effect']! as String;
        String? listed;
        for (final Map<String, Object?> entry in effectCatalog) {
          if (entry['id'] == effect) {
            listed = entry['name']! as String;
          }
        }
        if (listed == null) {
          final String words = 'no such effect `$effect`';
          throw NotFoundException(words, message: words);
        }
        // An effect the engine takes is a step of its own, named as the recorded sessions name
        // it, `Apply` and the effect's name.
        late final ({int uid, String path}) added;
        scene.step(
          'Apply $listed',
          null,
          () => added = scene.addEffect(effect, listed!),
        );
        return <String, Object?>{
          'effect': effect,
          'effects': <Object?>[added.uid],
          'paths': <Object?>[added.path],
        };
      case EngineCommandIds.effectReorder:
        final int effect = (params['effect']! as num).toInt();
        final int index = (params['index']! as num).toInt();
        scene.step(
          'Move Effect',
          null,
          () => scene.reorderEffect(effect, index),
        );
        return <String, Object?>{};
      case EngineCommandIds.effectRemove:
        final int effect = (params['effect']! as num).toInt();
        scene.step('Remove Effect', null, () => scene.removeEffect(effect));
        return <String, Object?>{};
    }
    return null;
  };

  /// A project that is open over an engine that answers [scene], at a screen [width] wide. Its
  /// document reads a slice whose reply is longer than [heavyReadLength] only once no drag is under
  /// way.
  Future<Rig> begin(
    WidgetTester tester, {
    InspectorScene? scene,
    double width = 390,
    Answering? refusing,
    int heavyReadLength = EffectsDocument.defaultHeavyReadLength,
  }) async {
    final InspectorScene shown = scene ?? InspectorScene();
    final Answering engine = engineOf(shown, refusing: refusing);
    Rig? rig;
    final StandInEngine standIn = StandInEngine(
      // A call's keys are handed over as the objects a typed call made, and the engine reads them
      // as JSON.
      (String method, Map<String, Object?> params) => engine(
        params['command']! as String,
        jsonDecode(jsonEncode(params['params']))! as Map<String, Object?>,
      ),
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
    return rig = Rig._(shown, standIn, session);
  }

  /// A project that is open as [begin] has it, with the inspector in a pane.
  Future<Rig> open(
    WidgetTester tester, {
    InspectorScene? scene,
    double width = 390,
    Answering? refusing,
    int heavyReadLength = EffectsDocument.defaultHeavyReadLength,
  }) async {
    final Rig rig = await begin(
      tester,
      scene: scene,
      width: width,
      refusing: refusing,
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
            '${jsonEncode(<String, Object?>{'comp': 1, 'layer': 4, 'depth': 3})}',
          ),
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('a value dragged is one gesture, and shows what the engine '
          'holds when it ends', (WidgetTester tester) async {
        final Rig rig = await open(tester, width: screen.$2);
        await scrub(tester, cell('100'), -60);
        final List<Map<String, Object?>> sets = rig.sentOf(
          EngineCommandIds.propSet,
        );
        expect(sets, isNotEmpty);
        expect(
          sets.map((Map<String, Object?> set) => set['merge']).toSet(),
          hasLength(1),
          reason:
              'the engine folds calls that carry one key into one undo step',
        );
        expect(sets.first['merge'], isA<String>());
        final double last = (sets.last['value']! as num).toDouble();
        expect(last, lessThan(100));
        expect(cell(shortNumber(last)), findsOneWidget);
        expect(rig.scene.valueOf(opacityPath), last);
      });

      testWidgets('a value typed is set, and the cell shows what the engine '
          'holds', (WidgetTester tester) async {
        final Rig rig = await open(tester, width: screen.$2);
        await type(tester, cell('100'), '50');
        expect(rig.sentOf(EngineCommandIds.propSet), <Map<String, Object?>>[
          <String, Object?>{
            'layer': 4,
            'path': opacityPath,
            'value': 50,
            'comp': 1,
          },
        ]);
        expect(find.byType(TextField), findsNothing);
        expect(cell('50'), findsOneWidget);
      });

      testWidgets('a value the engine refuses is shown in its own words, the '
          'value is put back, and the next call that is taken takes the '
          'words away', (WidgetTester tester) async {
        final Rig rig = await open(
          tester,
          width: screen.$2,
          refusing: (String command, Map<String, Object?> params) =>
              command == EngineCommandIds.propSet && params['value'] == 'abc'
              ? throw const InvalidParamsException(
                  refusedWords,
                  message: refusedWords,
                )
              : null,
        );
        await type(tester, cell('100'), 'abc');
        expect(find.text(refusedWords), findsOneWidget);
        expect(cell('100'), findsOneWidget);
        expect(rig.scene.valueOf(opacityPath), 100);

        await type(tester, cell('100'), '40');
        expect(find.text(refusedWords), findsNothing);
        expect(cell('40'), findsOneWidget);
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
          MaterialApp(
            home: Scaffold(
              body: WorkspaceLayout(parts: editorParts, session: rig.session),
            ),
          ),
        );
        await settle(tester);
        await tester.ensureVisible(find.widgetWithText(Tab, 'Inspector'));
        await tester.tap(find.widgetWithText(Tab, 'Inspector'));
        await tester.pumpAndSettle();
        await settle(tester);
        expect(find.text('Fill'), findsOneWidget);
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
      expect(rig.sentOf(EngineCommandIds.propAddKey), <Map<String, Object?>>[
        <String, Object?>{
          'layer': 4,
          'path': positionPath,
          'time': 1.5,
          'timeBase': 'comp',
          'comp': 1,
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
      final List<Map<String, Object?>> moves = rig.sentOf(
        EngineCommandIds.keysSet,
      );
      expect(moves, isNotEmpty);
      expect(
        moves.map((Map<String, Object?> move) => move['merge']).toSet(),
        hasLength(1),
      );
      expect(moves.first['timeBase'], 'comp');
      expect(moves.first['time'], 1);
      final double to = (moves.last['newTime']! as num).toDouble();
      expect(to, greaterThan(1));
      expect(rig.scene.keyTimes(opacityPath), <double>[to, 2]);
      expect(find.text('${shortNumber(to)} s: 100'), findsOneWidget);
    });

    testWidgets('shows the time a drag asks for, and then the one the engine '
        'kept it to', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene();
      await open(
        tester,
        scene: scene,
        refusing: (String command, Map<String, Object?> params) {
          if (command != EngineCommandIds.keysSet) return null;
          // The engine keeps a keyframe to the composition's frames.
          final double kept =
              ((params['newTime']! as num) * 30).roundToDouble() / 30;
          scene.moveKey(opacityPath, (params['time']! as num).toDouble(), kept);
          return <String, Object?>{'compTime': kept, 'layerTime': kept};
        },
      );
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(find.text('1 s: 100')),
      );
      await finger.moveBy(const Offset(20, 0));
      await finger.moveBy(const Offset(11, 0));
      await settle(tester);
      expect(find.text('${shortNumber(1 + 11 / 60)} s: 100'), findsOneWidget);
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
        final List<Map<String, Object?>> moves = rig.sentOf(
          EngineCommandIds.keysSet,
        );
        expect(moves, isNotEmpty);
        expect(moves.first['layer'], kindsLayer);
        final double to = (moves.last['newTime']! as num).toDouble();
        expect(rig.scene.keyTimes(opacityPath, layer: kindsLayer), <double>[
          to,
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
        rig.sentOf(EngineCommandIds.keysSet).last['newTime'],
        lessThan(-0.5),
      );
      expect(rig.scene.keyTimes(opacityPath).first, lessThan(-0.5));
      expect(find.textContaining(RegExp(r'^-\d.* s: 100')), findsOneWidget);
    });

    testWidgets('under one finger is the only one that moves, and a second '
        'finger on another takes none', (WidgetTester tester) async {
      final Rig rig = await open(tester, heavyReadLength: 0);
      final TestGesture first = await tester.startGesture(
        tester.getCenter(find.text('1 s: 100')),
      );
      await first.moveBy(const Offset(-20, 0));
      await first.moveBy(const Offset(-20, 0));
      await tester.pump(const Duration(milliseconds: 20));
      final TestGesture second = await tester.startGesture(
        tester.getCenter(find.text('2 s: 20')),
      );
      await second.moveBy(const Offset(20, 0));
      await second.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 20));
      await first.up();
      await second.up();
      await settle(tester);
      expect(rig.scene.keyTimes(opacityPath).first, lessThan(1));
      expect(rig.scene.keyTimes(opacityPath).last, 2);
      rig.scene.setValue(opacityPath, 12);
      expect(await rig.document.refresh(), RefreshOutcome.readEverything);
      await settle(tester);
      expect(cell('12'), findsOneWidget);
    });

    testWidgets('the engine takes with a warning shows it, with the keyframe '
        'it added, until the next call', (WidgetTester tester) async {
      const String words =
          'Keyframe at comp time 20 s is outside the layer\'s active range '
          '[0 s, 10 s).';
      final InspectorScene scene = InspectorScene()..setPlayhead(20);
      await open(
        tester,
        scene: scene,
        refusing: (String command, Map<String, Object?> params) {
          if (command != EngineCommandIds.propAddKey) {
            return null;
          }
          // The engine took the call: the keyframe is in, and the warning only
          // says where it lies.
          scene.addKey(
            positionPath,
            (params['time']! as num).toDouble(),
            scene.valueOf(positionPath),
          );
          return <String, Object?>{
            'compTime': 20,
            'count': 1,
            'layerTime': 20,
            'time': 20,
            'warning': words,
          };
        },
      );
      await tester.tap(
        find.descendant(
          of: view(positionPath),
          matching: find.byTooltip('Add keyframe at the playhead'),
        ),
      );
      await settle(tester);
      expect(
        find.descendant(of: view(positionPath), matching: find.text(words)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: view(positionPath),
          matching: find.text('20 s: 320, 180, 0'),
        ),
        findsOneWidget,
        reason:
            'the keyframe the engine took is a keyframe of the property now',
      );
      await type(
        tester,
        find.descendant(of: view(positionPath), matching: cell('x 320')),
        '5',
      );
      expect(find.text(words), findsNothing);
    });

    testWidgets('after an undo is added at the time the undo leaves the '
        'composition standing at', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      await type(tester, cell('100'), '80');
      rig.scene.setPlayhead(2);
      await rig.document.undo();
      await settle(tester);
      expect(
        cell('20'),
        findsOneWidget,
        reason:
            'the undo left the composition standing at two seconds, and the '
            'read answers there what the keyframes give there, as the engine '
            'answers every read at the time its composition stands at',
      );
      await tester.tap(
        find.descendant(
          of: view(positionPath),
          matching: find.byTooltip('Add keyframe at the playhead'),
        ),
      );
      await settle(tester);
      expect(
        rig.sentOf(EngineCommandIds.propAddKey).single['time'],
        2,
        reason:
            'the engine answers every read at the time its composition '
            'now stands at, which the undo leaves at two seconds',
      );
    });

    testWidgets('gives back one step at a time: an undo takes the last call '
        'back and leaves the one before, and the engine refuses to go past '
        'either end', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      await type(tester, cell('100'), '80');
      await tester.tap(
        find.descendant(
          of: view(positionPath),
          matching: find.byTooltip('Add keyframe at the playhead'),
        ),
      );
      await settle(tester);
      expect(rig.scene.keyTimes(positionPath), <double>[0]);
      await rig.document.undo();
      await settle(tester);
      expect(
        rig.scene.keyTimes(positionPath),
        isEmpty,
        reason: 'the undo takes back the keyframe step, which is one step',
      );
      expect(
        cell('80'),
        findsOneWidget,
        reason: 'and leaves the change made before it standing',
      );
      await rig.document.undo();
      await settle(tester);
      expect(
        cell('100'),
        findsOneWidget,
        reason: 'the next undo takes the change itself back',
      );
      await expectLater(
        rig.document.undo(),
        throwsA(
          isA<CommandFailedException>().having(
            (CommandFailedException refused) => refused.message,
            'message',
            allOf(contains('edit.undo'), contains('nothing to undo')),
          ),
        ),
        reason: 'the engine refuses an undo in its first state, taking none',
      );
      await rig.document.redo();
      await settle(tester);
      expect(cell('80'), findsOneWidget, reason: 'a redo makes a step again');
      await rig.document.redo();
      await settle(tester);
      expect(rig.scene.keyTimes(positionPath), <double>[
        0,
      ], reason: 'and the next redo makes the step it was ahead of');
      await expectLater(
        rig.document.redo(),
        throwsA(
          isA<CommandFailedException>().having(
            (CommandFailedException refused) => refused.message,
            'message',
            allOf(contains('edit.redo'), contains('nothing to redo')),
          ),
        ),
        reason: 'and it refuses a redo with nothing ahead of it',
      );
    });

    testWidgets('is removed by its button, as the engine\'s own deletion of '
        'keyframes', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      await tester.tap(find.byTooltip('Remove keyframe').first);
      await settle(tester);
      final List<Map<String, Object?>> batches = rig.sentOf(
        EngineCommandIds.engineBatch,
      );
      expect(batches, hasLength(1));
      expect(
        batches.single['label'],
        InspectorController.removeKeyframeStepName,
      );
      expect(
        ((batches.single['steps']! as List<Object?>)[1]!
            as Map<String, Object?>)['params'],
        <String, Object?>{
          'keys': <Object?>[
            <String, Object?>{
              'layer': sceneLayer,
              'path': opacityPath,
              'time': 1,
            },
          ],
          'timeBase': 'comp',
        },
      );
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
      expect(rig.sentOf(EngineCommandIds.effectList).last['filter'], 'inv');
      await tester.tap(find.text('Invert'));
      await tester.pumpAndSettle();
      await settle(tester);
      final Map<String, Object?> applied = rig
          .sentOf(EngineCommandIds.effectApply)
          .single;
      expect(applied['layers'], <Object?>[4]);
      expect(applied['comp'], 1);
      expect(applied['effect'], 'ec.channel.invert');
      expect(find.byType(AddEffectSheet), findsNothing);
      expect(find.text('Invert'), findsOneWidget);
    });

    test('the scene gives a freshly added effect a uid no other effect holds, '
        'however many came and went', () {
      final InspectorScene scene = InspectorScene()
        ..addEffect('ec.channel.invert', 'Invert')
        ..removeEffect(27);
      final ({int uid, String path}) again = scene.addEffect(
        'ec.channel.invert',
        'Invert',
      );
      expect(again.path, 'effects/#2');
      expect(
        scene.effectUids.toSet(),
        hasLength(2),
        reason:
            'the engine gives each effect a uid of its own, and so does '
            'the scene that stands in for it',
      );
    });

    testWidgets('is moved by the buttons of its tile, and the first cannot go '
        'up nor the last down', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene()
        ..addEffect('ec.channel.invert', 'Invert');
      final Rig rig = await open(tester, scene: scene);
      VoidCallback? pressed(String tooltip) => tester
          .widget<IconButton>(
            find
                .ancestor(
                  of: find.byTooltip(tooltip),
                  matching: find.byType(IconButton),
                )
                .first,
          )
          .onPressed;
      expect(pressed('Move Gaussian Blur up'), isNull);
      expect(pressed('Move Invert down'), isNull);
      expect(pressed('Move Gaussian Blur down'), isNotNull);
      expect(pressed('Move Invert up'), isNotNull);
      await tester.tap(find.byTooltip('Move Invert up'));
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.effectReorder), <Map<String, Object?>>[
        <String, Object?>{'layer': 4, 'effect': 1001, 'index': 1, 'comp': 1},
      ]);
      expect(rig.scene.effectUids, <int>[1001, 27]);
      await tester.tap(find.byTooltip('Move Invert down'));
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.effectReorder).last['index'], 2);
      expect(rig.scene.effectUids, <int>[27, 1001]);
    });

    testWidgets('is removed by the button of its tile', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester);
      await tester.tap(find.byTooltip('Remove Gaussian Blur'));
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.effectRemove).single['effect'], 27);
      expect(find.text('Gaussian Blur'), findsNothing);
      expect(find.text('No effects'), findsOneWidget);
    });

    testWidgets(
      'is offered by the latest list asked for, whichever is answered '
      'last',
      (WidgetTester tester) async {
        final Completer<void> slow = Completer<void>();
        final Completer<void> unfilteredAsked = Completer<void>();
        await open(
          tester,
          refusing: (String command, Map<String, Object?> params) async {
            if (command != EngineCommandIds.effectList) return null;
            if (params['filter'] == null) {
              if (!unfilteredAsked.isCompleted) unfilteredAsked.complete();
              await slow.future;
              return null;
            }
            return <Object?>[
              <String, Object?>{'id': 'a', 'name': 'Narrowed', 'category': 'C'},
            ];
          },
        );
        await tester.tap(find.byTooltip('Add effect'));
        await tester.pump();
        // The unfiltered list the sheet asks for as it opens is under way before the first filter
        // is typed: that is the race the sheet must lose well.
        for (var beat = 0; beat < 20 && !unfilteredAsked.isCompleted; beat++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(
          unfilteredAsked.isCompleted,
          isTrue,
          reason: 'the sheet asked for its whole list before it was narrowed',
        );
        await tester.enterText(find.byType(TextField), 'narrow');
        await settle(tester);
        expect(find.text('Narrowed'), findsOneWidget);
        slow.complete();
        await settle(tester);
        expect(find.text('Narrowed'), findsOneWidget);
        expect(find.text('Invert'), findsNothing);
      },
    );

    testWidgets('is added once, however often its name is tapped before the '
        'sheet has gone', (WidgetTester tester) async {
      final Completer<void> adding = Completer<void>();
      final Rig rig = await open(
        tester,
        refusing: (String command, Map<String, Object?> params) async {
          if (command == EngineCommandIds.effectApply) await adding.future;
          return null;
        },
      );
      await tester.tap(find.byTooltip('Add effect'));
      await tester.pumpAndSettle();
      await settle(tester);
      await tester.tap(find.text('Invert'));
      await tester.pump();
      await tester.tap(find.text('Invert'));
      adding.complete();
      await settle(tester);
      await tester.pumpAndSettle();
      expect(rig.sentOf(EngineCommandIds.effectApply), hasLength(1));
      expect(find.byType(AddEffectSheet), findsNothing);
      expect(find.byType(InspectorPane), findsOneWidget);
    });

    testWidgets('that is added as the sheet is dismissed takes no other page '
        'with it', (WidgetTester tester) async {
      final Completer<void> adding = Completer<void>();
      await open(
        tester,
        refusing: (String command, Map<String, Object?> params) async {
          if (command == EngineCommandIds.effectApply) await adding.future;
          return null;
        },
      );
      await tester.tap(find.byTooltip('Add effect'));
      await tester.pumpAndSettle();
      await settle(tester);
      await tester.tap(find.text('Invert'));
      await tester.pump();
      final ModalRoute<Object?> sheet = ModalRoute.of(
        tester.element(find.byType(AddEffectSheet)),
      )!;
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      expect(
        sheet.isCurrent,
        isFalse,
        reason:
            'the sheet stood dismissed with the call it started still waiting '
            'for its answer: the add must not be let to take the page under '
            'the going one with it',
      );
      adding.complete();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pumpAndSettle();
      expect(find.byType(AddEffectSheet), findsNothing);
      expect(find.byType(InspectorPane), findsOneWidget);
    });

    testWidgets('that the engine does not move or remove stays, and its words '
        'are told', (WidgetTester tester) async {
      final InspectorScene scene = InspectorScene()
        ..addEffect('ec.channel.invert', 'Invert');
      final Rig rig = await open(
        tester,
        scene: scene,
        refusing: (String command, Map<String, Object?> params) =>
            switch (command) {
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
      expect(rig.scene.effectUids, <int>[27, 1001]);
    });

    testWidgets('that was moved shows its properties at the path it has now', (
      WidgetTester tester,
    ) async {
      final InspectorScene scene = InspectorScene()
        ..addEffect('ec.channel.invert', 'Invert');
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
        rig.sentOf(EngineCommandIds.propSet).single['path'],
        'effects/#2/blurriness',
      );
      expect(find.descendant(of: moved, matching: cell('7')), findsOneWidget);
    });

    testWidgets('that the engine refuses is told in its words, and the sheet '
        'stays', (WidgetTester tester) async {
      const String words = 'no such effect `Invert`';
      final Rig rig = await open(
        tester,
        refusing: (String command, Map<String, Object?> params) =>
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
    /// Holds [rig]'s document to having read everything, which no drag left open lets it, and
    /// its pane to showing what the engine holds.
    Future<void> holdsNothingOpen(WidgetTester tester, Rig rig) async {
      rig.scene.setValue(opacityPath, 12);
      expect(await rig.document.refresh(), RefreshOutcome.readEverything);
      await settle(tester);
      expect(cell('12'), findsOneWidget);
    }

    testWidgets('of a second finger is none, on whichever property or keyframe '
        'it is: the first is the one gesture, and ends whole', (
      WidgetTester tester,
    ) async {
      for (final Finder other in <Finder>[
        find.descendant(of: view(positionPath), matching: cell('y 180')),
        cell('100'),
        find.text('1 s: 100'),
      ]) {
        final Rig rig = await open(tester, heavyReadLength: 0);
        final TestGesture first = await tester.startGesture(
          tester.getCenter(
            find.descendant(of: view(positionPath), matching: cell('x 320')),
          ),
        );
        await first.moveBy(const Offset(30, 0));
        await first.moveBy(const Offset(30, 0));
        await tester.pump(const Duration(milliseconds: 20));
        final TestGesture second = await tester.startGesture(
          tester.getCenter(other),
        );
        await second.moveBy(const Offset(30, 0));
        await second.moveBy(const Offset(30, 0));
        await tester.pump(const Duration(milliseconds: 20));
        await first.moveBy(const Offset(30, 0));
        await tester.pump(const Duration(milliseconds: 20));
        await first.up();
        await second.up();
        await settle(tester);
        final List<Map<String, Object?>> calls = <Map<String, Object?>>[
          ...rig.sentOf(EngineCommandIds.propSet),
          ...rig.sentOf(EngineCommandIds.keysSet),
        ];
        expect(
          calls.map((Map<String, Object?> call) => call['merge']).toSet(),
          hasLength(1),
          reason: '$other',
        );
        final List<Object?> held =
            rig.scene.valueOf(positionPath)! as List<Object?>;
        expect(held[0], greaterThan(320));
        expect(held.sublist(1), <Object?>[180, 0]);
        await holdsNothingOpen(tester, rig);
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
    });

    testWidgets('that begins before the one before it has been read to its end '
        'is a gesture of its own, and ends whole', (WidgetTester tester) async {
      final Rig rig = await open(tester);
      Future<TestGesture> drag(double by) async {
        final TestGesture finger = await tester.startGesture(
          tester.getCenter(
            find.descendant(
              of: view(opacityPath),
              matching: find.byType(NumberCell),
            ),
          ),
        );
        for (var step = 0; step < 5; step++) {
          await finger.moveBy(Offset(by / 5, 0));
          await tester.pump(const Duration(milliseconds: 20));
        }
        return finger;
      }

      final TestGesture first = await drag(-60);
      rig.gate = Completer<void>();
      await first.up();
      await tester.pump(const Duration(milliseconds: 20));
      final TestGesture second = await drag(-60);
      rig.gate!.complete();
      rig.gate = null;
      await settle(tester);
      // What it asks for is shown, though nothing of it has been read.
      rig.gate = Completer<void>();
      await second.moveBy(const Offset(-20, 0));
      await tester.pump(const Duration(milliseconds: 20));
      expect(
        find.descendant(of: view(opacityPath), matching: cell('8')),
        findsOneWidget,
      );
      rig.gate!.complete();
      rig.gate = null;
      await second.up();
      await settle(tester);
      final List<Map<String, Object?>> sets = rig.sentOf(
        EngineCommandIds.propSet,
      );
      expect(
        sets.map((Map<String, Object?> set) => set['merge']).toSet(),
        hasLength(2),
      );
      expect(rig.scene.valueOf(opacityPath), 8);
      expect(
        find.descendant(of: view(opacityPath), matching: cell('8')),
        findsOneWidget,
      );
    });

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
      final ({int uid, String path}) added = rig.scene.addEffect(
        'ec.channel.invert',
        'Invert',
      );
      rig.scene.reorderEffect(added.uid, 1);
      await rig.document.refresh();
      await settle(tester);
      expect(view(blurrinessPath), findsNothing);
      expect(view('effects/#2/blurriness'), findsOneWidget);
      await finger.up();
      await holdsNothingOpen(tester, rig);
    });

    testWidgets('whose property goes away under the finger ends, and what the '
        'engine took stays', (WidgetTester tester) async {
      for (final Finder target in <Finder>[
        cell('100'),
        find.text('1 s: 100'),
      ]) {
        final Rig rig = await open(tester, heavyReadLength: 0);
        final TestGesture finger = await tester.startGesture(
          tester.getCenter(target),
        );
        for (var step = 0; step < 5; step++) {
          await finger.moveBy(const Offset(-10, 0));
          await tester.pump(const Duration(milliseconds: 20));
        }
        rig.scene.select(<int>[]);
        await rig.document.refresh();
        await settle(tester);
        expect(
          find.text('Select a layer to see its properties'),
          findsOneWidget,
        );
        final int calls = rig.calls.length;
        await finger.moveBy(const Offset(-10, 0));
        await finger.up();
        await settle(tester);
        expect(
          rig.calls,
          hasLength(calls),
          reason: 'nothing more is sent of a drag that has ended',
        );
        expect(
          <Object?>[
            rig.scene.valueOf(opacityPath),
            rig.scene.keyTimes(opacityPath),
          ],
          isNot(<Object?>[
            100,
            <double>[1, 2],
          ]),
        );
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
        final TestGesture finger = await tester.startGesture(
          tester.getCenter(target),
        );
        for (var step = 0; step < 5; step++) {
          await finger.moveBy(const Offset(-10, 0));
          await tester.pump(const Duration(milliseconds: 20));
        }
        await finger.up();
        await tester.tap(find.text('Transform'));
        await tester.pumpAndSettle();
        expect(view(opacityPath), findsNothing);
        expect(rig.sentOf(command), isEmpty);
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
      final List<String> steps = rig.scene.stepLabels;
      for (final Finder target in <Finder>[
        cell('100'),
        find.text('1 s: 100'),
      ]) {
        final TestGesture finger = await tester.startGesture(
          tester.getCenter(target),
        );
        for (var step = 0; step < 5; step++) {
          await finger.moveBy(const Offset(-8, 0));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(rig.scene.stepLabels, hasLength(steps.length + 1));
        await finger.cancel();
        await settle(tester);
        expect(rig.scene.stepLabels, steps);
        expect(rig.scene.valueOf(opacityPath), 100);
        expect(rig.scene.keyTimes(opacityPath), <double>[1, 2]);
        expect(target, findsOneWidget);
      }
      expect(rig.sentOf(EngineCommandIds.editUndo), hasLength(2));
      await holdsNothingOpen(tester, rig);
    });

    testWidgets('that is taken from the finger after a call beside it says '
        'the document may not be as it was, and undoes nothing', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester, heavyReadLength: 0);
      final List<String> steps = rig.scene.stepLabels;
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(cell('100')),
      );
      for (var step = 0; step < 5; step++) {
        await finger.moveBy(const Offset(-8, 0));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await settle(tester);
      // A call beside the drag goes through the same document: the step an undo would take
      // next is that call's, and the gesture cannot tell its own from it.
      final InspectorController beside = InspectorController(rig.document);
      await beside.setValue(
        composition: sceneComposition,
        layer: sceneLayer,
        path: positionPath,
        value: <Object?>[9, 9, 9],
      );
      await settle(tester);
      expect(rig.scene.stepLabels, hasLength(steps.length + 2));
      await finger.cancel();
      await settle(tester);
      expect(
        find.textContaining('the document may not be as it was'),
        findsOneWidget,
        reason:
            'the drag could not take its own step back without taking the '
            'other call\'s with it, so it took nothing and says so',
      );
      expect(
        rig.sentOf(EngineCommandIds.editUndo),
        isEmpty,
        reason: 'an undo that would take the wrong step is sent none',
      );
      expect(rig.scene.valueOf(positionPath), <Object?>[9, 9, 9]);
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
        reason: 'the words go with the next call the property makes',
      );
      await holdsNothingOpen(tester, rig);
    });

    testWidgets('that the engine refuses on its way is told in its words, with '
        'the value as the engine holds it', (WidgetTester tester) async {
      final Rig rig = await open(
        tester,
        heavyReadLength: 0,
        refusing: (String command, Map<String, Object?> params) =>
            command == EngineCommandIds.propSet
            ? throw const InvalidParamsException(
                refusedWords,
                message: refusedWords,
              )
            : null,
      );
      await scrub(tester, cell('100'), -60);
      expect(find.text(refusedWords), findsOneWidget);
      expect(cell('100'), findsOneWidget);
      expect(rig.sentOf(EngineCommandIds.propSet), hasLength(1));
      await holdsNothingOpen(tester, rig);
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
          MaterialApp(
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              body: WorkspaceLayout(
                key: ValueKey<Size>(size),
                parts: editorParts,
                session: rig.session,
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
        await tester.tapAt(Offset(size.width / 2, 4));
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
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      await tester.tap(cell('100'));
      await tester.pumpAndSettle();
      rig.scene.setValue(opacityPath, 70);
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
      expect(rig.sentOf(EngineCommandIds.propSet).last['value'], 1.23);
    });

    testWidgets('a part of a vector sets the whole of it', (
      WidgetTester tester,
    ) async {
      final Rig rig = await open(tester);
      final Finder y = find.descendant(
        of: view(positionPath),
        matching: cell('y 180'),
      );
      await type(tester, y, '50');
      expect(rig.sentOf(EngineCommandIds.propSet).single['value'], <Object?>[
        320,
        50,
        0,
      ]);
      await type(
        tester,
        find.descendant(of: view(positionPath), matching: cell('x 320')),
        'left',
      );
      expect(rig.sentOf(EngineCommandIds.propSet).last['value'], <Object?>[
        'left',
        50,
        0,
      ], reason: 'for the engine to refuse in its own words');
    });

    testWidgets('is answered for by the last call alone, whichever is answered '
        'last', (WidgetTester tester) async {
      final Completer<void> slow = Completer<void>();
      await open(
        tester,
        refusing: (String command, Map<String, Object?> params) async {
          if (command == EngineCommandIds.propSet && params['value'] == 'abc') {
            await slow.future;
            throw const InvalidParamsException(
              refusedWords,
              message: refusedWords,
            );
          }
          return null;
        },
      );
      await type(tester, cell('100'), 'abc');
      await type(tester, cell('100'), '40');
      slow.complete();
      await settle(tester);
      expect(find.text(refusedWords), findsNothing);
      expect(cell('40'), findsOneWidget);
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
      rig.scene.setValue('text/sourceText', 'One', layer: kindsLayer);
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
      expect(rig.sentOf(EngineCommandIds.propSet), <Map<String, Object?>>[
        <String, Object?>{
          'layer': kindsLayer,
          'path': 'text/sourceText',
          'value': 'Three\nother\nlines',
          'comp': sceneComposition,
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
      expect(rig.sentOf(EngineCommandIds.propSet).single['value'], 'Other');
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
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        return lines;
      }

      expect(await linesTyped('Other'), 1);
      rig.scene.setValue('effects/#2/text', 'a\nb', layer: kindsLayer);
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
          'layer': kindsLayer,
          'path': 'effects/#1/layer',
          'value': sceneLayer,
          'comp': sceneComposition,
        });
        await pick('None');
        expect(
          rig.sentOf(EngineCommandIds.propSet).last,
          containsPair('value', null),
        );
        rig.scene.setValue('effects/#1/layer', 999, layer: kindsLayer);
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
      expect(rig.sentOf(EngineCommandIds.propSet).last['value'], false);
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
      expect(rig.sentOf(EngineCommandIds.propSet).last['value'], 2);
      await openTile(tester, 'Fill and Stroke');
      await type(
        tester,
        find.descendant(
          of: view('effects/#2/fillAndStroke/fillColor'),
          matching: cell('g 0'),
        ),
        '0.5',
      );
      expect(rig.sentOf(EngineCommandIds.propSet).last['value'], <Object?>[
        1,
        0.5,
        0,
        1,
      ]);
    });

    testWidgets('a reply that lists a colour wrong is refused in the engine\'s '
        'own words, not drawn', (WidgetTester tester) async {
      final Rig rig = await open(tester, scene: kinds());
      await openTile(tester, 'Basic Text');
      await openTile(tester, 'Fill and Stroke');
      const String fill = 'effects/#2/fillAndStroke/fillColor';
      rig.scene.setValue(fill, <Object?>[1.0, 0.0], layer: kindsLayer);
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
        scene.failExpression(rotation, words, layer: kindsLayer);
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
        scene: kinds()..refuseTreePast(kindsLayer, treeDepth),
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
        find.textContaining('the engine replied with text for `properties`'),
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
      rig.scene
        ..purgeHistory()
        ..setValue(opacityPath, 30);
      await rig.document.refresh();
      await settle(tester);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Fill'), findsOneWidget);
      expect(cell('30'), findsOneWidget);
    });

    testWidgets('before it was read names nothing: it is not asked for again, '
        'and nothing is shown as being read', (WidgetTester tester) async {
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
        ..rootUid('none', layer: sceneLayer);
      final Rig rig = await open(tester, scene: scene);
      expect(find.textContaining('the engine replied with'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      scene.rootUid(5, layer: sceneLayer);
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
                drag: OneDrag(),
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
      rig.scene.forget(kindsLayer);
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
      expect(rig.sentOf(EngineCommandIds.propSet).single['layer'], sceneLayer);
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
            InspectorScene()..addEffect('ec.channel.invert', 'Invert'),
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
      expect(rig.sentOf(EngineCommandIds.propSet), <Map<String, Object?>>[
        <String, Object?>{
          'layer': sceneLayer,
          'path': opacityPath,
          'value': 99,
          'comp': sceneComposition,
        },
      ]);
      final FinderBase<SemanticsNode> keyframe = find.semantics.byLabel(
        'Keyframe, 100',
      );
      expect(keyframe, findsOne);
      tester.semantics.increase(keyframe);
      await settle(tester);
      expect(rig.sentOf(EngineCommandIds.keysSet), <Map<String, Object?>>[
        <String, Object?>{
          'layer': sceneLayer,
          'path': opacityPath,
          'time': 1,
          'newTime': 1 + keyframeStep,
          'timeBase': 'comp',
          'comp': sceneComposition,
        },
      ]);
      tester.semantics.decrease(keyframe);
      await settle(tester);
      expect(
        rig.sentOf(EngineCommandIds.keysSet).last['newTime'],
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
      await open(
        tester,
        refusing: (String command, Map<String, Object?> params) =>
            command == EngineCommandIds.propSet
            ? throw const InvalidParamsException(
                refusedWords,
                message: refusedWords,
              )
            : null,
      );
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
      scene.setValue(opacityPath, 70);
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
        for (var frame = 1; frame <= 30; frame++) {
          scene
            ..setPlayhead(1 + frame / 30)
            ..setValue(opacityPath, 100 - frame);
          await rig.document.refresh();
          await tester.pump();
        }
        expect(views, <String, int>{opacityPath: 30});
        expect(others, 30, reason: 'the one row whose value changed');
        await tester.tap(
          find.descendant(
            of: view(positionPath),
            matching: find.byTooltip('Add keyframe at the playhead'),
          ),
        );
        await settle(tester);
        expect(rig.sentOf(EngineCommandIds.propAddKey).single['time'], 2);
      },
    );

    testWidgets('when a property of another layer changes is nothing', (
      WidgetTester tester,
    ) async {
      final InspectorScene scene = InspectorScene();
      final Rig rig = await open(tester, scene: scene);
      var built = 0;
      debugOnRebuildDirtyWidget = (Element element, bool builtOnce) => built++;
      scene.setValue(opacityPath, 5, layer: kindsLayer);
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
      scene.addEffect('ec.channel.invert', 'Invert');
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
