// The text part's own tests, over an engine that stands in for one: what the pane shows of what the
// engine answers, what it sends when a finished edit is written, what it shows where the engine
// answers nothing, and how often what it shows is built. `integration_test/text_test.dart` runs the
// same screens over a real engine.
//
// The answers below are the shapes the engine writes, taken from the sessions of its own command
// line that the package's tests hold: a composition is a composition only when the project lists it,
// and a layer's tree is answered as the whole layer.

import 'dart:async';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/project_session.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/text/apply_field.dart';
import 'package:effects_dart_example/editor/text/template_card.dart';
import 'package:effects_dart_example/editor/text/template_fill.dart';
import 'package:effects_dart_example/editor/text/text_layers.dart';
import 'package:effects_dart_example/editor/text/text_pane.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'stand_in_engine.dart';

/// The composition the stand-in answers open.
const int openComp = 1;

/// The text layer of that composition, as the stand-in lists it.
const int textLayer = 2;

/// What an engine answers the jobs listing: none run, none finished.
const Map<String, Object?> noJobs = <String, Object?>{
  'running': <Object?>[],
  'finished': <Object?>[],
};

/// What an engine answers the editor's state, with composition [active] open, and no composition at
/// all where none is given.
Map<String, Object?> stateAnswer({int? active}) => <String, Object?>{
  'state': <String, Object?>{
    'active_comp': active,
    'open_comps': <Object?>[?active],
    'recent_comps': <Object?>[],
    'selected_layers': <Object?>[],
    'selected_props': <Object?>[],
    'selected_keys': <Object?>[],
    'selected_vertices': <Object?>[],
    'comp_selections': <String, Object?>{},
    'project_selection': <Object?>[],
    'times': <String, Object?>{},
  },
};

/// What an engine answers a project of [layerCount] layers in its one composition, called
/// [compName], and nothing at all where it gives no composition.
Map<String, Object?> projectAnswer({
  String? compName = 'Composition 1',
  int layerCount = 2,
  bool dirty = false,
  String? path,
}) => <String, Object?>{
  'activeComp': compName == null ? null : openComp,
  'bitDepth': '8 bpc',
  'dirty': dirty,
  'path': path,
  'items': <Object?>[
    if (compName case final String name)
      <String, Object?>{
        'id': openComp,
        'name': name,
        'type': 'Composition',
        'label': '',
        'missing': false,
        'parent': null,
        'size': <Object?>[320, 240],
        'duration': 5.0,
        'frameRate': 30.0,
        'layers': layerCount,
      },
  ],
};

/// The switches of a layer, as the engine answers them.
Map<String, Object?> theSwitches() => <String, Object?>{
  'video': true,
  'audio': true,
  'solo': false,
  'locked': false,
  'shy': false,
  'collapse': false,
  'quality': 'Draft',
  'sampling': 'Bilinear',
  'effects': true,
  'frame_blend': 'Off',
  'motion_blur': false,
  'adjustment': false,
  'three_d': false,
  'guide': false,
};

/// One layer of a composition's list, called [name], of [type], known as [id].
Map<String, Object?> listedLayer({
  required String name,
  required int id,
  required String type,
}) => <String, Object?>{
  'id': id,
  'index': id,
  'name': name,
  'type': type,
  'label': '',
  'in': 0.0,
  'out': 5.0,
  'start': 0.0,
  'stretch': 100.0,
  'blendMode': 'Normal',
  'parent': null,
  'trackMatte': null,
  'switches': theSwitches(),
};

/// What an engine answers composition [comp], [width] across, holding one text layer for every name
/// in [textNames] and a solid beside them, at [solidAt] in the list as it is answered.
Map<String, Object?> compAnswer({
  required List<String> textNames,
  int comp = openComp,
  int width = 320,
  int? solidAt,
}) {
  final List<String> names = <String>[...textNames];
  names.insert(solidAt ?? names.length, 'Backdrop');
  return <String, Object?>{
    'id': comp,
    'name': 'Composition 1',
    'width': width,
    'height': 240,
    'frameRate': 30.0,
    'duration': 5.0,
    'background': <Object?>[0.0, 0.0, 0.0],
    'resolution': 'Full',
    'resolutionFactor': 1.0,
    'workArea': <Object?>[0.0, 5.0],
    'layers': <Object?>[
      for (final (int at, String name) in names.indexed)
        listedLayer(
          name: name,
          id: at + 2,
          type: name == 'Backdrop' ? 'Solid' : 'Text',
        ),
    ],
  };
}

/// What an engine answers the properties of the layer [layer], called [name]: [text] as its text,
/// which is all this pane shows of the tree, and a position beside it that the pane shows nothing of.
Map<String, Object?> layerAnswer({
  required int layer,
  required String name,
  Object? text = 'Big news',
}) => <String, Object?>{
  'id': layer,
  'index': 1,
  'name': name,
  'type': 'Text',
  'label': '',
  'in': 0.0,
  'out': 5.0,
  'start': 0.0,
  'stretch': 100.0,
  'blendMode': 'Normal',
  'parent': null,
  'trackMatte': null,
  'switches': theSwitches(),
  'time': 0.0,
  'properties': <String, Object?>{
    'path': 'layer',
    'name': 'Layer',
    'match': 'layer',
    'uid': 100,
    'enabled': true,
    'children': <Object?>[
      <String, Object?>{
        'path': 'transform',
        'name': 'Transform',
        'match': 'transform',
        'uid': 101,
        'enabled': true,
        'children': <Object?>[
          <String, Object?>{
            'path': 'transform/position',
            'name': 'Position',
            'match': 'position',
            'uid': 102,
            'type': 'vec3',
            'value': <Object?>[160.0, 120.0, 0.0],
          },
        ],
      },
      <String, Object?>{
        'path': 'text',
        'name': 'Text',
        'match': 'text',
        'uid': 104,
        'enabled': true,
        'children': <Object?>[
          <String, Object?>{
            'path': 'text/sourceText',
            'name': 'Source Text',
            'match': 'sourceText',
            'uid': 105,
            'type': 'text',
            'value': text,
          },
        ],
      },
    ],
  },
};

/// One control of an opened template, as the engine answers it: called [name], of [kind] and [type],
/// holding [value].
Map<String, Object?> controlAnswer({
  required String name,
  String kind = 'property',
  String? type,
  Object? value,
}) => <String, Object?>{
  'name': name,
  'kind': kind,
  'type': type,
  'path': 'text/sourceText',
  'overridden': false,
  'value': value,
};

void main() {
  late Directory root;
  late ProjectStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('text-');
    store = ProjectStore(Directory('${root.path}/projects'));
  });
  tearDown(() => root.deleteSync(recursive: true));

  /// The project of the store that is open over [engine].
  Future<ProjectSession> sessionOver(StandInEngine engine) async =>
      ProjectSession.begin(
        await store.create('Words'),
        () async => EffectsDocument(engine),
      );

  /// Lets the document's own rounds run and be drawn. A stand-in answers at once, but a round is
  /// asked for in real time, and a slice that only one round made worth reading - the layers of the
  /// composition a round just found, the tree of a layer a round just listed - needs the round after
  /// the one that found it.
  Future<void> settle(WidgetTester tester, {int beats = 5}) async {
    for (int beat = 0; beat < beats; beat++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  /// The pane over [session].
  Future<void> show(WidgetTester tester, ProjectSession session) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TextPane(session: session)),
      ),
    );
    await settle(tester);
  }

  /// Runs one round of [session] now, as an app does when it wants the state again.
  Future<void> round(WidgetTester tester, ProjectSession session) async {
    await tester.runAsync(session.document.refresh);
    await tester.pump();
  }

  /// The requests [engine] was sent that are the command [command], each with the keys it sent. A
  /// call of the facade arrives as the engine's one command call; a call that is no command, such as
  /// a template's open, names its method itself.
  List<String> sentOf(StandInEngine engine, String command) => <String>[
    for (final String line in engine.sent)
      if (line.startsWith('exec {"command":"$command"')) line,
  ];

  /// What a request of the stand-in asks for: the command a call of the facade names, or the method
  /// of a call that is no command.
  String asked(String method, Map<String, Object?> params) =>
      method == 'exec' ? params['command']! as String : method;

  /// The parameters a request carries: those of the command it names, or its own where it names none.
  Map<String, Object?> given(String method, Map<String, Object?> params) =>
      method == 'exec' ? params['params']! as Map<String, Object?> : params;

  /// Taps [target] after bringing it into the pane's scroll, as a person who scrolls to it does.
  Future<void> tapIt(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
  }

  /// The field the pane offers in the row of the text layer [layer].
  Finder fieldOf(int layer) => find.descendant(
    of: find.byKey(ValueKey<int>(layer)),
    matching: find.byType(TextField),
  );

  /// The field itself of the text layer [layer], beside its row of the list.
  ApplyField fieldWidgetOf(WidgetTester tester, int layer) =>
      tester.widget<ApplyField>(
        find.descendant(
          of: find.byKey(ValueKey<int>(layer)),
          matching: find.byType(ApplyField),
        ),
      );

  /// The field the pane offers for the control [control].
  Finder fieldNamed(String control) => find.descendant(
    of: find.byKey(ValueKey<String>(control)),
    matching: find.byType(TextField),
  );

  /// What the field [field] holds in it right now.
  String shownIn(WidgetTester tester, Finder field) =>
      tester.widget<TextField>(field).controller!.text;

  /// The field a path of a template is written in.
  final Finder pathField = find.widgetWithText(
    TextField,
    'Or the path of a template',
  );

  /// What the field of the control [control] is labelled with, or `null` where the pane offers that
  /// control no field at all.
  String? labelFor(WidgetTester tester, String control) {
    final Finder field = find.byKey(ValueKey<String>(control));
    return field.evaluate().isEmpty
        ? null
        : tester.widget<ApplyField>(field).label;
  }

  group('the text of a composition', () {
    late List<String> textNames;
    late Object? engineText;
    late CraftException? refusedWrite;
    late int width;
    late Future<Object?>? addHeld;
    late bool failState;
    late bool failComp;
    late bool failLayer;

    setUp(() {
      textNames = <String>['Big news'];
      engineText = 'Big news';
      refusedWrite = null;
      width = 320;
      addHeld = null;
      failState = false;
      failComp = false;
      failLayer = false;
    });

    /// What a tool answers when its read is made to fail: the refusal of that read, after
    /// which the slice keeps the answer it last had.
    Never refusing(String words) => throw StandInRefusal(words);

    /// The engine's answers of one composition open, its text layers named [textNames], the text of
    /// every one held in [engineText], the composition [width] across, and a write refused with
    /// [refusedWrite].
    StandInEngine newsEngine({int? active = openComp}) => StandInEngine(
      (String method, Map<String, Object?> request) {
        final (String command, Map<String, Object?> params) = (
          asked(method, request),
          given(method, request),
        );
        if (command == EngineCommandIds.textInsert) {
          final CraftException? denied = refusedWrite;
          if (denied != null) throw denied;
          engineText = params['text']! as String;
          return <String, Object?>{'inserted': true};
        }
        if (command == EngineCommandIds.layerNewText) {
          // What the call answers and what the project holds afterwards are one thing: a
          // call held up answers the new layer, and the layer is there, when it ends.
          Object? answered() {
            textNames.add('Text');
            return <String, Object?>{'layer': 9};
          }

          return addHeld ?? answered();
        }
        if (command == EngineCommandIds.compNew) {
          return <String, Object?>{'comp': openComp};
        }
        return null;
      },
      tools: (String tool, Map<String, Object?> arguments) => switch (tool) {
        EngineTools.commandRun => noJobs,
        EngineTools.getState =>
          failState
              ? refusing('no state for you')
              : stateAnswer(active: active),
        EngineTools.getProject => projectAnswer(
          compName: active == null ? null : 'Composition 1',
          layerCount: textNames.length + 1,
        ),
        EngineTools.getComp =>
          failComp
              ? refusing('no composition $openComp')
              : compAnswer(textNames: textNames, width: width),
        // A refusal of the tree read is the engine saying the layer is gone, and its slice
        // closes on that; what leaves the last answer standing is a reply that holds nothing
        // to read, which is what [failLayer] answers.
        EngineTools.getLayer =>
          failLayer
              ? <String, Object?>{'nothing': 'to read'}
              : layerAnswer(
                  layer: (arguments['layer']! as num).toInt(),
                  name: textNames.isEmpty
                      ? 'Text'
                      : textNames[(arguments['layer']! as num).toInt() - 2],
                  text: engineText,
                ),
        _ => null,
      },
    );

    testWidgets(
      'every text layer of the composition has its own field, holding '
      'the text the engine answers for it, and a layer of another kind has '
      'none',
      (WidgetTester tester) async {
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(newsEngine()),
        ))!;
        await show(tester, session);

        expect(find.byType(TextRow), findsOneWidget);
        expect(fieldOf(textLayer), findsOneWidget);
        expect(fieldWidgetOf(tester, textLayer).engineText, 'Big news');
        expect(find.text('Backdrop'), findsNothing);
        expect(find.text('Add text'), findsOneWidget);
        await session.document.dispose();
      },
    );

    testWidgets(
      'when the engine answers the layers in another order, the row of a '
      'layer keeps what was typed into its field and stays with its layer',
      (WidgetTester tester) async {
        final Map<int, String> texts = <int, String>{
          2: 'First line',
          3: 'Second line',
        };
        List<int> order = <int>[2, 3];
        final StandInEngine engine = StandInEngine(
          (String method, Map<String, Object?> request) => null,
          tools: (String tool, Map<String, Object?> arguments) =>
              switch (tool) {
                EngineTools.commandRun => noJobs,
                EngineTools.getState => stateAnswer(active: openComp),
                EngineTools.getProject => projectAnswer(
                  layerCount: order.length + 1,
                ),
                EngineTools.getComp => <String, Object?>{
                  ...compAnswer(textNames: <String>[]),
                  'layers': <Object?>[
                    for (final int id in order)
                      listedLayer(name: texts[id]!, id: id, type: 'Text'),
                    listedLayer(name: 'Backdrop', id: 5, type: 'Solid'),
                  ],
                },
                EngineTools.getLayer => layerAnswer(
                  layer: (arguments['layer']! as num).toInt(),
                  name: texts[(arguments['layer']! as num).toInt()]!,
                  text: texts[(arguments['layer']! as num).toInt()]!,
                ),
                _ => null,
              },
        );
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        expect(find.byType(TextRow), findsNWidgets(2));

        // Someone has the field of layer 2 open with an edit not yet finished.
        await tester.enterText(fieldOf(2), 'Half-written');
        await tester.pump();

        // The engine answers the very layers listed in another order.
        order = <int>[3, 2];
        await round(tester, session);
        await settle(tester);

        // The row of layer 2 moved with its layer: what was typed stands in its
        // field, and nothing of it went to the engine.
        expect(shownIn(tester, fieldOf(2)), 'Half-written');
        expect(shownIn(tester, fieldOf(3)), 'Second line');
        expect(sentOf(engine, EngineCommandIds.textInsert), isEmpty);
        await session.document.dispose();
      },
    );

    testWidgets('the button adds a text layer, and makes a composition first '
        'where the project has none', (WidgetTester tester) async {
      List<String> names = <String>[];
      final StandInEngine engine = StandInEngine(
        (String method, Map<String, Object?> request) {
          if (asked(method, request) == EngineCommandIds.compNew) {
            names = <String>['Text'];
            return <String, Object?>{'comp': openComp};
          }
          return null;
        },
        tools: (String tool, Map<String, Object?> arguments) => switch (tool) {
          EngineTools.commandRun => noJobs,
          EngineTools.getState => stateAnswer(
            active: names.isEmpty ? null : openComp,
          ),
          EngineTools.getProject => projectAnswer(
            compName: names.isEmpty ? null : 'Composition 1',
            layerCount: names.length,
          ),
          EngineTools.getComp => compAnswer(textNames: names),
          EngineTools.getLayer => layerAnswer(
            layer: (arguments['layer']! as num).toInt(),
            name: 'Text',
          ),
          _ => null,
        },
      );
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      await show(tester, session);
      expect(find.text('Nothing is open to write in'), findsOneWidget);
      expect(find.text('Add text'), findsOneWidget);

      await tester.tap(find.text('Add text'));
      await settle(tester);
      expect(sentOf(engine, EngineCommandIds.compNew), hasLength(1));
      expect(sentOf(engine, EngineCommandIds.layerNewText), hasLength(1));
      expect(find.byType(TextRow), findsOneWidget);
      expect(fieldOf(textLayer), findsOneWidget);
      await session.document.dispose();
    });

    testWidgets(
      'what is written in the field goes to the engine once, over what '
      'the engine held, and nothing goes while the person is still typing',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        final int beforeTyping = engine.sent.length;

        await tester.enterText(fieldOf(textLayer), 'Big news, then');
        await tester.pump();
        await tester.pump();
        expect(engine.sent.sublist(beforeTyping), isEmpty);

        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);

        expect(sentOf(engine, EngineCommandIds.textInsert), hasLength(1));
        expect(
          sentOf(engine, EngineCommandIds.textInsert).single,
          allOf(
            contains('"text":"Big news, then"'),
            contains('"range":[0,8]'),
            contains('"layer":$textLayer'),
          ),
        );
        expect(engineText, 'Big news, then');
        expect(find.text('Big news, then'), findsOneWidget);
        await session.document.dispose();
      },
    );

    testWidgets(
      'the done key of the keyboard writes what was typed, and a field '
      'clicked into and out of writes nothing',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);

        await tester.enterText(fieldOf(textLayer), 'Written on the done');
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.textInsert), hasLength(1));
        expect(
          sentOf(engine, EngineCommandIds.textInsert).single,
          contains('"text":"Written on the done"'),
        );

        await tester.tap(fieldOf(textLayer));
        await tester.pump();
        await tester.tap(find.text('Templates'));
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.textInsert), hasLength(1));
        await session.document.dispose();
      },
    );

    testWidgets('what the engine refuses a write with is told in the engine '
        'words, and the field is put back to what the engine holds', (
      WidgetTester tester,
    ) async {
      refusedWrite = InvalidParamsException(
        'invalid parameters for `text.insert`: not a text layer',
        message:
            'text.insert: invalid parameters for `text.insert`: '
            'not a text layer',
      );
      final StandInEngine engine = newsEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      await show(tester, session);

      await tester.enterText(
        fieldOf(textLayer),
        'What the engine will not take',
      );
      await tester.pump();
      await tapIt(tester, find.byTooltip('Write it'));
      await settle(tester);

      expect(find.textContaining('not a text layer'), findsOneWidget);
      expect(fieldWidgetOf(tester, textLayer).engineText, 'Big news');
      // The field itself shows what the engine holds again, not the refused edit: what
      // its property says and what the person is shown are held apart.
      expect(shownIn(tester, fieldOf(textLayer)), 'Big news');
      expect(engineText, 'Big news');
      expect(sentOf(engine, EngineCommandIds.textInsert), hasLength(1));
      await session.document.dispose();
    });

    testWidgets('what the engine answers while the field is being written in '
        'does not write over what was typed, and what was typed is what goes', (
      WidgetTester tester,
    ) async {
      final StandInEngine engine = newsEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      await show(tester, session);

      await tester.tap(fieldOf(textLayer));
      await tester.pump();
      await tester.enterText(fieldOf(textLayer), 'Typed, not yet written');
      await tester.pump();

      // The engine answers the layer's text differently while the field is being written in. A read
      // that comes in beside the typing is nobody's to write over what the person has typed.
      engineText = 'Answered from elsewhere';
      await round(tester, session);
      expect(
        tester.widget<TextField>(fieldOf(textLayer)).controller!.text,
        'Typed, not yet written',
      );
      expect(sentOf(engine, EngineCommandIds.textInsert), isEmpty);

      // Leaving the field writes what was typed, and not what was read meanwhile.
      tester.binding.focusManager.primaryFocus?.unfocus();
      await settle(tester);
      expect(sentOf(engine, EngineCommandIds.textInsert), hasLength(1));
      expect(
        sentOf(engine, EngineCommandIds.textInsert).single,
        contains('"text":"Typed, not yet written"'),
      );
      await session.document.dispose();
    });

    testWidgets(
      'a finished edit leaves the field, so the keyboard that held it '
      'has nothing left to answer back over what was written',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);

        await tester.tap(fieldOf(textLayer));
        await round(tester, session);
        expect(
          tester.widget<TextField>(fieldOf(textLayer)).focusNode!.hasFocus,
          isTrue,
          reason: 'the field the person tapped has the focus',
        );
        await tester.enterText(fieldOf(textLayer), 'Late news');
        await round(tester, session);
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);

        // What the field held was said, so the field is left: a keyboard still holding it would else
        // answer some text of its own back over what the engine has just been told, on the one
        // platform whose keyboard does that.
        expect(sentOf(engine, EngineCommandIds.textInsert), hasLength(1));
        expect(
          tester.widget<TextField>(fieldOf(textLayer)).focusNode!.hasFocus,
          isFalse,
          reason: 'the finished edit left the field',
        );
        expect(
          tester.widget<TextField>(fieldOf(textLayer)).controller!.text,
          'Late news',
          reason: 'the field is left with what was written',
        );
        await session.document.dispose();
      },
    );

    testWidgets('a text layer whose value the engine answers as no text at all '
        'is shown as the engine answers it', (WidgetTester tester) async {
      engineText = 7;
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(newsEngine()),
      ))!;
      await show(tester, session);

      expect(find.text('Big news: 7'), findsOneWidget);
      expect(find.byType(ApplyField), findsNothing);
      await session.document.dispose();
    });

    testWidgets(
      'a project with no composition says so, and answers of every one '
      'that the engine will not read',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine(active: null);
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        expect(find.text('Nothing is open to write in'), findsOneWidget);
        await session.document.dispose();
      },
    );

    testWidgets('the field is built when the engine answers its text '
        'differently, and not for a round that changed nothing it shows', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(newsEngine()),
      ))!;
      await show(tester, session);

      int builds = 0;
      debugOnRebuildDirtyWidget = (Element element, bool builtScheduled) {
        if (!builtScheduled && element.widget is ApplyField) builds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);

      // A round that read everything again and found nothing the field shows changed: the
      // composition is another width across now, which no field of this pane holds.
      width = 640;
      await round(tester, session);
      expect(builds, 0);

      engineText = 'Late news';
      await round(tester, session);
      expect(builds, greaterThan(0));
      expect(find.text('Late news'), findsOneWidget);
      await session.document.dispose();
    });

    testWidgets(
      'an add answered after the pane was handed another document says '
      'nothing on the new one',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        final Completer<Object?> held = Completer<Object?>();
        addHeld = held.future;
        await tapIt(tester, find.text('Add text'));
        for (
          int beat = 0;
          beat < 40 && sentOf(engine, EngineCommandIds.layerNewText).isEmpty;
          beat++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }
        addHeld = null;
        expect(sentOf(engine, EngineCommandIds.layerNewText), hasLength(1));

        // The pane is now given another document, and the add owed the first one answers
        // after the move, refused: that refusal is the first document's news, and this
        // pane has none of it to tell.
        final ProjectSession other = (await tester.runAsync(
          () => sessionOver(newsEngine()),
        ))!;
        await show(tester, other);
        held.completeError(
          StandInHistory.refused(
            EngineCommandIds.layerNewText,
            'not while you are away',
          ),
        );
        await settle(tester);
        expect(find.textContaining('not while you are away'), findsNothing);
        expect(find.byType(TextRow), findsOneWidget);

        await session.document.dispose();
        await other.document.dispose();
      },
    );

    testWidgets(
      'a failed read of what the editor has open stands beside the rows it keeps',
      (WidgetTester tester) async {
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(newsEngine()),
        ))!;
        await show(tester, session);
        expect(fieldOf(textLayer), findsOneWidget);

        // The read of what is open fails; the composition it last had stands on beside
        // the refusal, with its rows as the last answer listed them.
        failState = true;
        await round(tester, session);
        await settle(tester);
        expect(fieldOf(textLayer), findsOneWidget);
        expect(fieldWidgetOf(tester, textLayer).engineText, 'Big news');
        expect(find.textContaining('no state for you'), findsOneWidget);
        await session.document.dispose();
      },
    );

    testWidgets(
      'a failed read of a composition\'s listing stands beside the rows it keeps',
      (WidgetTester tester) async {
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(newsEngine()),
        ))!;
        await show(tester, session);
        expect(fieldOf(textLayer), findsOneWidget);

        // The listing fails; the one it last answered stands on beside the refusal.
        failComp = true;
        await round(tester, session);
        await settle(tester);
        expect(fieldOf(textLayer), findsOneWidget);
        expect(fieldWidgetOf(tester, textLayer).engineText, 'Big news');
        expect(find.textContaining('no composition $openComp'), findsOneWidget);
        await session.document.dispose();
      },
    );

    testWidgets(
      'a failed read of a layer\'s tree stands beside the field it keeps',
      (WidgetTester tester) async {
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(newsEngine()),
        ))!;
        await show(tester, session);
        expect(fieldOf(textLayer), findsOneWidget);

        // The read of the layer's own tree answers nothing that can be read; the text it last
        // answered stands in the field beside the refusal, and the field is there to write again.
        failLayer = true;
        await round(tester, session);
        await settle(tester);
        expect(fieldOf(textLayer), findsOneWidget);
        expect(fieldWidgetOf(tester, textLayer).engineText, 'Big news');
        expect(find.textContaining('Big news: '), findsOneWidget);
        await session.document.dispose();
      },
    );

    for (final (String which, void Function(bool) refusing)
        in <(String, void Function(bool))>[
          ('what the editor has open', (bool on) => failState = on),
          ("a composition's listing", (bool on) => failComp = on),
          ("a layer's tree", (bool on) => failLayer = on),
        ]) {
      testWidgets(
        'a read of $which that fails in the middle of an edit leaves the field '
        'where it was, with what was written in it and the focus it holds',
        (WidgetTester tester) async {
          final ProjectSession session = (await tester.runAsync(
            () => sessionOver(newsEngine()),
          ))!;
          await show(tester, session);
          await tester.enterText(fieldOf(textLayer), 'Half an ed');
          await tester.pump();
          final Object field = tester.element(fieldOf(textLayer));
          final Object? focus = tester.binding.focusManager.primaryFocus;

          // One slot holds what the read last answered and one its refusal, so the field is
          // not lifted out of its place by a read that failed: the same field, holding what
          // was written in it and the focus it stood in.
          refusing(true);
          await round(tester, session);
          await settle(tester);
          expect(tester.element(fieldOf(textLayer)), same(field));
          expect(shownIn(tester, fieldOf(textLayer)), 'Half an ed');
          expect(tester.binding.focusManager.primaryFocus, same(focus));

          refusing(false);
          await round(tester, session);
          await settle(tester);
          expect(tester.element(fieldOf(textLayer)), same(field));
          expect(shownIn(tester, fieldOf(textLayer)), 'Half an ed');
          await session.document.dispose();
        },
      );
    }
  });

  group('the templates of a project', () {
    late List<Map<String, Object?>> controls;
    late CraftException? openRefused;
    late CraftException? instanceRefused;
    late List<String> pathsOpened;
    late List<String> writes;

    /// The history the stand-in engine keeps: what its `history` tool lists, and what the
    /// undo, redo and goto it answers for them do. An open template makes [openSteps].
    late StandInHistory history;
    late List<String> openSteps;

    /// Where the project stands, in the answer of the project's own read.
    late String? projectPath;

    /// Answers held for a test to complete: an open awaiting its `template.open`, and a
    /// fill awaiting its `essential.set`.
    late Future<Object?>? openHeld;
    late Future<Object?>? fillHeld;

    /// Words a round is refused its history and its project by, where a test makes one of
    /// those reads fail: what it stands for is the refusal of that one read, and nothing else.
    late String? historyRefused;
    late String? projectRefused;

    setUp(() {
      controls = <Map<String, Object?>>[
        controlAnswer(name: 'Headline', type: 'text', value: 'Big news'),
        controlAnswer(
          name: 'Accent Color',
          type: 'color',
          value: <Object?>[0.0, 1.0, 0.0, 1.0],
        ),
        controlAnswer(name: 'Steps', type: 'number', value: 3),
        controlAnswer(name: 'Photo', kind: 'media', type: 'media', value: 162),
        controlAnswer(name: 'Warp', type: 'shape', value: 'twist'),
        controlAnswer(name: 'Mystery', type: 'shape'),
      ];
      openRefused = null;
      instanceRefused = null;
      pathsOpened = <String>[];
      writes = <String>[];
      openSteps = <String>[
        'Import Template',
        'Duplicate',
        'Clear',
        'Change Property',
      ];
      history = StandInHistory(<String>['Original']);
      projectPath = '/words/Words/project.ecproj';
      openHeld = null;
      fillHeld = null;
      historyRefused = null;
      projectRefused = null;
    });

    /// An engine that opens a template at any path as composition 7 of one layer 8, answering
    /// the round's history as the open makes [openSteps] and as its undo and redo take them
    /// back and forward again; answers the controls of [controls], a fill making the control
    /// hold what it was given; and takes every fill as [writes].
    StandInEngine cardEngine() => StandInEngine(
      (String method, Map<String, Object?> request) {
        final (String command, Map<String, Object?> params) = (
          asked(method, request),
          given(method, request),
        );
        // The engine's own door of a template, which is no command of the facade.
        if (command == 'template.open') {
          pathsOpened.add(params['template']! as String);
          if (openRefused case final CraftException denied) throw denied;
          if (openHeld case final Future<Object?> held) {
            // The steps an open makes stand once the open is answered: none while it waits.
            return held.then((Object? answer) {
              for (final String step in openSteps) {
                history.edit(step);
              }
              return answer;
            });
          }
          for (final String step in openSteps) {
            history.edit(step);
          }
          return <String, Object?>{'comp': 7};
        }
        if (history.command(command, params) case final Object answered) {
          return answered;
        }
        if (command == EngineCommandIds.compInfo) {
          return <String, Object?>{
            'layers': <Object?>[
              {'id': 8},
            ],
          };
        }
        if (command == EngineCommandIds.essentialInstance) {
          if (instanceRefused case final CraftException denied) throw denied;
          return <String, Object?>{
            'controls': <Object?>[...controls],
          };
        }
        if (command == EngineCommandIds.essentialSet) {
          writes.add(
            '${params['control']} ${params['value'] ?? params['item']}',
          );
          // The control is named by a reference, as every such call names one: its plain
          // name is what the answers of controls go by.
          final Object named = params['control']!;
          final Object control = named is ItemReference
              ? named.toJson()
              : named;
          // What the engine answers a control holds is what the last fill gave it, until the
          // read after the fill says so: a fill answers nothing of its own.
          void took() {
            // What the engine answers a media control holds is the item it made of the file, so
            // the answer after a fill names that item and not the one the card was opened with.
            final Object? written = params['value'] ?? params['item'];
            if (written != null) {
              controls.firstWhere(
                (Map<String, Object?> c) => c['name'] == control,
              )['value'] = written;
            }
          }

          // A fill held up takes what it takes when it ends, and answers nothing until then:
          // an answer held back that took nothing would let a test see a fill the engine
          // never made, and show a value the engine was never given.
          if (fillHeld case final Future<Object?> held) {
            return held.then((Object? answer) {
              took();
              return answer;
            });
          }
          took();
          return null;
        }
        if (command == EngineCommandIds.fileImport) {
          return <String, Object?>{
            'items': <Object?>[5],
            'errors': <Object?>[],
          };
        }
        return null;
      },
      tools: (String tool, Map<String, Object?> arguments) => switch (tool) {
        EngineTools.commandRun => noJobs,
        EngineTools.history =>
          historyRefused != null
              ? throw StandInRefusal(historyRefused!)
              : history.listing,
        EngineTools.getState => stateAnswer(active: openComp),
        EngineTools.getProject =>
          projectRefused != null
              ? throw StandInRefusal(projectRefused!)
              : projectAnswer(path: projectPath),
        EngineTools.getComp => compAnswer(textNames: <String>[]),
        EngineTools.getLayer => layerAnswer(layer: 2, name: 'Backdrop'),
        _ => null,
      },
    );

    /// The pane with the template at [path] opened on it.
    Future<(ProjectSession, StandInEngine)> opened(
      WidgetTester tester, {
      String path = '/cards/Birthday Card.ectemplate',
    }) async {
      final StandInEngine engine = cardEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      await show(tester, session);
      await tester.enterText(pathField, path);
      await tester.tap(find.text('Open by path'));
      await settle(tester);
      return (session, engine);
    }

    testWidgets('the controls of an opened template are each shown by the type '
        'the engine gives them, and one this editor has no way of filling is '
        'shown with that type', (WidgetTester tester) async {
      final (ProjectSession session, _) = await opened(tester);

      for (final String name in <String>[
        'Headline',
        'Accent Color',
        'Steps',
        'Photo',
        'Warp',
        'Mystery',
      ]) {
        expect(find.textContaining(name), findsWidgets, reason: name);
      }
      expect(labelFor(tester, 'Headline'), textFieldLabel);
      expect(labelFor(tester, 'Accent Color'), colourFieldLabel);
      expect(labelFor(tester, 'Steps'), numberFieldLabel);
      expect(labelFor(tester, 'Photo'), mediaFieldLabel);
      expect(labelFor(tester, 'Warp'), null);
      expect(labelFor(tester, 'Mystery'), null);
      expect(
        find.text(
          'nothing here can fill it: the engine gives it the type shape',
        ),
        findsNWidgets(2),
      );
      // What the engine answers each control holds is shown as it answers it.
      expect(find.text('#00ff00'), findsOneWidget);
      expect(find.text('nothing yet'), findsOneWidget);
      expect(find.text('twist'), findsOneWidget);
      await session.document.dispose();
    });

    testWidgets(
      'a fill of a control is sent once, named as the engine names it, '
      'and the controls are read again to show what the engine holds',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );

        await tester.enterText(fieldNamed('Headline'), 'Happy birthday');
        await tester.pump();
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);

        expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(1));
        expect(
          sentOf(engine, EngineCommandIds.essentialSet).single,
          allOf(contains('Headline'), contains('"value":"Happy birthday"')),
        );
        await session.document.dispose();
      },
    );

    testWidgets('a text control holding two lines is shown with both lines and '
        'written back with both', (WidgetTester tester) async {
      controls = <Map<String, Object?>>[
        controlAnswer(
          name: 'Headline',
          type: 'text',
          value: 'Big news\ndrops today',
        ),
      ];
      final (ProjectSession session, StandInEngine engine) = await opened(
        tester,
      );

      // What the engine answers with its line break is shown with that line break.
      expect(shownIn(tester, fieldNamed('Headline')), 'Big news\ndrops today');

      // A finished edit of two lines is sent as it was written. A field of one line
      // takes every line break out of the text it is given, and what it then holds is
      // what a finished edit sends: such a field would send these two lines as one.
      await tester.enterText(
        fieldNamed('Headline'),
        'Big news\ndrops today, written',
      );
      await tester.pump();
      expect(
        shownIn(tester, fieldNamed('Headline')),
        'Big news\ndrops today, written',
      );
      await tapIt(tester, find.byTooltip('Write it'));
      await settle(tester);

      expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(1));
      expect(
        sentOf(engine, EngineCommandIds.essentialSet).single,
        contains(r'"value":"Big news\ndrops today, written"'),
      );
      await session.document.dispose();
    });

    testWidgets(
      'a colour control is filled with the colour as the engine writes '
      'one, and a number control with the number it counts',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );

        await tester.enterText(fieldNamed('Accent Color'), '#ff0000');
        await tester.pump();
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(
          sentOf(engine, EngineCommandIds.essentialSet).single,
          contains('"value":"#ff0000"'),
        );

        await tester.enterText(fieldNamed('Steps'), '9');
        await tester.pump();
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(
          sentOf(engine, EngineCommandIds.essentialSet).last,
          contains('"value":9'),
        );
        await session.document.dispose();
      },
    );

    testWidgets('a media control is filled by the engine importing the file '
        'first, and pointing the control at what it made, and shows the item it '
        'answers it holds before and after', (WidgetTester tester) async {
      final (ProjectSession session, StandInEngine engine) = await opened(
        tester,
      );

      // The engine answers a media control's value as the item it holds, which it counts rather than
      // spells: that count is what the field shows, beside the path it asks to be given.
      expect(shownIn(tester, fieldNamed('Photo')), '162');

      await tester.enterText(fieldNamed('Photo'), '/media/photo.png');
      await tester.pump();
      await tapIt(tester, find.byTooltip('Write it'));
      await settle(tester);

      expect(sentOf(engine, EngineCommandIds.fileImport), hasLength(1));
      expect(
        sentOf(engine, EngineCommandIds.fileImport).single,
        contains('/media/photo.png'),
      );
      expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(1));
      expect(
        sentOf(engine, EngineCommandIds.essentialSet).single,
        contains('"item":5'),
      );
      expect(shownIn(tester, fieldNamed('Photo')), '5');
      await session.document.dispose();
    });

    testWidgets('the path written is given to the engine exactly as it stands, '
        'and what it refuses the open with is told in its words', (
      WidgetTester tester,
    ) async {
      final StandInEngine engine = cardEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      await show(tester, session);

      await tester.enterText(pathField, '/nowhere/else.ectemplate');
      await tester.pump();
      await tester.tap(find.text('Open by path'));
      await settle(tester);
      expect(pathsOpened, <String>['/nowhere/else.ectemplate']);

      // What the engine is given is what was written, with nothing taken off it:
      // spaces end a name as much as any other character, and whether a path that
      // stands is the engine's to answer.
      await tester.enterText(pathField, '/nowhere/ends in space.ectemplate ');
      await tester.pump();
      await tester.tap(find.text('Open by path'));
      await settle(tester);
      expect(pathsOpened.last, '/nowhere/ends in space.ectemplate ');

      openRefused = IoException(
        'no such file /gone.ectemplate',
        message: 'template.open: no such file /gone.ectemplate',
      );
      await tester.enterText(pathField, '/gone.ectemplate');
      await tester.pump();
      await tester.tap(find.text('Open by path'));
      await settle(tester);
      expect(
        find.textContaining('no such file /gone.ectemplate'),
        findsOneWidget,
      );
      // The cards of the opens before it are all that is shown: nothing new came in.
      expect(pathsOpened, hasLength(3));
      expect(find.byType(TemplateInstanceCard), findsNWidgets(2));
      await session.document.dispose();
    });

    testWidgets('an instance the engine no longer holds is shown gone, in the '
        'words the engine answers it gone with', (WidgetTester tester) async {
      final (ProjectSession session, _) = await opened(tester);
      expect(fieldNamed('Headline'), findsOneWidget);

      instanceRefused = NotFoundException(
        'no composition 7',
        message: 'essential.instance: no composition 7',
      );
      await tester.tap(find.byTooltip('Read its controls'));
      await settle(tester);

      expect(find.textContaining('no composition 7'), findsOneWidget);
      expect(fieldNamed('Headline'), findsNothing);
      await session.document.dispose();
    });

    testWidgets(
      'a read of the controls that fails leaves the controls the card '
      'last answered where they were, and what was written in them',
      (WidgetTester tester) async {
        final (ProjectSession session, _) = await opened(tester);
        final Object headline = tester.element(fieldNamed('Headline'));
        await tester.enterText(fieldNamed('Headline'), 'Half an ed');
        await tester.pump();

        // The fill went, and the read after it was refused with nothing of the instance said:
        // what the card last answered stands where it was, with what was written in it, and the
        // refusal is told beside it rather than in the place of any of it.
        instanceRefused = CommandFailedException(
          'essential.instance',
          'the engine is busy',
          message: 'essential.instance: the engine is busy',
        );
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(find.textContaining('the engine is busy'), findsOneWidget);
        expect(tester.element(fieldNamed('Headline')), same(headline));
        expect(shownIn(tester, fieldNamed('Headline')), 'Half an ed');

        // The read answering again changes nothing of where anything stands, either.
        instanceRefused = null;
        await tapIt(tester, find.byTooltip('Read its controls'));
        await settle(tester);
        expect(find.textContaining('the engine is busy'), findsNothing);
        expect(tester.element(fieldNamed('Headline')), same(headline));
        expect(shownIn(tester, fieldNamed('Headline')), 'Half an ed');
        await session.document.dispose();
      },
    );

    testWidgets(
      'a card is offered no longer once the history stands before the state '
      'its open landed on, and nothing offers it again',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        expect(fieldNamed('Headline'), findsOneWidget);
        final int reads = sentOf(
          engine,
          EngineCommandIds.essentialInstance,
        ).length;

        // One step back takes the document behind the state the open made. Whatever holds
        // the instance's ids there is another state's work, and the card that would read
        // or fill them is offered no more, in a line of its own, making no call of its own.
        await tester.runAsync(session.document.undo);
        await settle(tester);
        expect(find.byType(TemplateInstanceCard), findsNothing);
        expect(find.byType(ApplyField), findsNothing);
        expect(find.textContaining('an undo took it back'), findsOneWidget);
        expect(
          sentOf(engine, EngineCommandIds.essentialInstance),
          hasLength(reads),
          reason: 'the card that was let go made a call of its own',
        );

        // The way back is no way back. A redo comes over the very state the open made, but
        // it comes having passed the work that was taken back beside it, and what the open
        // made is not offered again: an instance is let go once, or not at all.
        await tester.runAsync(session.document.redo);
        await settle(tester);
        expect(find.byType(TemplateInstanceCard), findsNothing);
        expect(fieldNamed('Headline'), findsNothing);
        expect(
          find.textContaining('nothing here reads or fills it'),
          findsOneWidget,
        );
        expect(
          sentOf(engine, EngineCommandIds.essentialInstance),
          hasLength(reads),
          reason: 'a card that is gone has nothing to read',
        );
        await session.document.dispose();
      },
    );

    testWidgets(
      'a step of another branch that wears the open\'s own place and its very '
      'label is not the step its open landed on',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final int reads = sentOf(
          engine,
          EngineCommandIds.essentialInstance,
        ).length;
        final int landed = session.document.history.value!.current;
        expect(
          session.document.history.value!.steps[landed].label,
          'Change Property',
        );

        // The document moved twice while no round was asked of it: back past the state the
        // open made, and a new edit made there, called as the open's own last step was
        // called. One round then reads both at once, and what it reads back is the very
        // shape the open landed in: that place, on the working line, under that very label,
        // with the document standing in it. What the open stood through and what it was
        // handed cannot be told apart in that answer by anything but the branch the
        // history keeps, and it is on that the card is let go.
        history.undo();
        history.edit('Change Property');
        await round(tester, session);
        await settle(tester);
        final HistoryState readBack = session.document.history.value!;
        expect(readBack.current, landed);
        expect(readBack.steps[landed].label, 'Change Property');
        expect(readBack.steps[landed].depth, 0);
        expect(readBack.steps[landed].isCurrent, isTrue);
        expect(find.byType(TemplateInstanceCard), findsNothing);
        expect(
          find.textContaining('the history moved between two of its reads'),
          findsOneWidget,
        );
        expect(
          sentOf(engine, EngineCommandIds.essentialInstance),
          hasLength(reads),
          reason: 'the card that was let go made a call of its own',
        );
        await session.document.dispose();
      },
    );

    testWidgets(
      'a project opened again from its file stands at the very path its open was '
      'made in, at steps of its own, and the card goes',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        expect(session.document.project.value!.path, projectPath);
        final int reads = sentOf(
          engine,
          EngineCommandIds.essentialInstance,
        ).length;

        // The project is opened again from the file it was opened from: found where it was
        // found, and its history begun again, so no place in it means what it meant before.
        history.startedAnew();
        await round(tester, session);
        await settle(tester);
        expect(session.document.project.value!.path, projectPath);
        expect(find.byType(TemplateInstanceCard), findsNothing);
        expect(
          find.textContaining('the step it landed on is another step now'),
          findsOneWidget,
        );
        expect(
          sentOf(engine, EngineCommandIds.essentialInstance),
          hasLength(reads),
          reason: 'the card that was let go made a call of its own',
        );
        await session.document.dispose();
      },
    );

    testWidgets('an open whose own read of the state it left failed is offered no card at '
        'all, and its reading well afterwards makes none', (WidgetTester tester) async {
      final StandInEngine engine = cardEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      await show(tester, session);

      // The open is made, and the round after it is refused its history: where the open
      // landed is not known, and a card is not offered against a guess at one.
      historyRefused = 'no history just now';
      await tester.enterText(pathField, '/cards/Held.ectemplate');
      await tester.tap(find.text('Open by path'));
      await settle(tester);
      expect(pathsOpened, <String>['/cards/Held.ectemplate']);
      expect(find.byType(TemplateInstanceCard), findsNothing);
      expect(
        find.textContaining('the state its open left was never read back'),
        findsOneWidget,
      );

      // The history reads well again, and says where the open landed: the open was let go
      // at the round that could not read it, and is not picked back up.
      historyRefused = null;
      await round(tester, session);
      await settle(tester);
      expect(session.document.history.value, isNotNull);
      expect(find.byType(TemplateInstanceCard), findsNothing);
      expect(
        find.textContaining('the state its open left was never read back'),
        findsOneWidget,
      );
      await session.document.dispose();
    });

    for (final (String which, void Function(String?) refusing)
        in <(String, void Function(String?))>[
          ('history', (String? words) => historyRefused = words),
          ('project', (String? words) => projectRefused = words),
        ]) {
      testWidgets(
        'a failed read of the $which takes the card off, and reading well offers '
        'it no more',
        (WidgetTester tester) async {
          final (ProjectSession session, StandInEngine engine) = await opened(
            tester,
          );
          expect(fieldNamed('Headline'), findsOneWidget);
          final int reads = sentOf(
            engine,
            EngineCommandIds.essentialInstance,
          ).length;

          // Nothing of the document can be weighed while one of its reads is refused, and
          // what cannot be weighed for an open is taken as the open being gone.
          refusing('no $which for you');
          await round(tester, session);
          await settle(tester);
          expect(find.byType(TemplateInstanceCard), findsNothing);
          expect(find.textContaining('could not be read'), findsOneWidget);
          expect(
            sentOf(engine, EngineCommandIds.essentialInstance),
            hasLength(reads),
            reason: 'the card that was let go made a call of its own',
          );

          refusing(null);
          await round(tester, session);
          await settle(tester);
          expect(find.byType(TemplateInstanceCard), findsNothing);
          await session.document.dispose();
        },
      );
    }

    testWidgets(
      'a card is offered no longer once the project it was opened in is found '
      'at another path, as an opened or replaced project shows',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        expect(fieldNamed('Headline'), findsOneWidget);
        final int reads = sentOf(
          engine,
          EngineCommandIds.essentialInstance,
        ).length;

        // The next round finds the project at another path, which is how the document says
        // a call replaced it: the instance's ids are that call's to give out again, and
        // the card that would use them is offered no more.
        projectPath = '/elsewhere/Another/project.ecproj';
        await round(tester, session);
        await settle(tester);
        expect(find.byType(TemplateInstanceCard), findsNothing);
        expect(
          find.textContaining('nothing here reads or fills it'),
          findsOneWidget,
        );
        expect(
          sentOf(engine, EngineCommandIds.essentialInstance),
          hasLength(reads),
          reason: 'the withdrawn card made a call of its own',
        );
        await session.document.dispose();
      },
    );

    testWidgets(
      'an open answered after the pane was handed another document adds no '
      'card and says nothing on the new one',
      (WidgetTester tester) async {
        final StandInEngine engine = cardEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        final Completer<Object?> held = Completer<Object?>();
        openHeld = held.future;
        await tester.enterText(pathField, '/cards/Held.ectemplate');
        await tester.tap(find.text('Open by path'));
        await tester.pump();

        // The pane is now given another document, as leaving this project for another does.
        final StandInEngine later = cardEngine();
        final ProjectSession other = (await tester.runAsync(
          () => sessionOver(later),
        ))!;
        await show(tester, other);

        // What the open owed the first document is answered now: it belongs to that
        // document's pane, which is gone, and no part of this one's.
        held.complete(<String, Object?>{'comp': 7});
        await settle(tester);
        expect(find.byType(TemplateInstanceCard), findsNothing);
        expect(find.textContaining('Held'), findsNothing);

        await session.document.dispose();
        await other.document.dispose();
      },
    );

    testWidgets(
      'a fill holds the card busy to the end of the read after it, so no read '
      'answered from before the fill is shown as though it answered after it',
      (WidgetTester tester) async {
        final (ProjectSession session, _) = await opened(tester);
        final Completer<Object?> held = Completer<Object?>();
        fillHeld = held.future;

        await tester.enterText(fieldNamed('Headline'), 'Busy all the way');
        await tester.pump();
        await tapIt(tester, find.byTooltip('Write it'));
        await tester.pump();

        // The fill is on its way and its read has not been asked: the card is busy with
        // both, so nobody can start a read beside the fill that could answer from before
        // it and land after it.
        final Finder read = find.ancestor(
          of: find.byTooltip('Read its controls'),
          matching: find.byType(IconButton),
        );
        expect(tester.widget<IconButton>(read).onPressed, isNull);
        expect(
          tester
              .widget<ApplyField>(find.byKey(ValueKey<String>('Headline')))
              .busy,
          isTrue,
        );

        // The engine takes the fill and, read again, answers the control holding what it
        // was given: what the card now holds is what came after the fill.
        held.complete(null);
        await settle(tester);
        // What the engine answers the control holding, and not only what the field was left
        // showing: the read after the fill is what the card now stands on, and it answers the
        // value the fill gave, which a fill held up takes as any other fill takes.
        expect(
          tester
              .widget<ApplyField>(find.byKey(ValueKey<String>('Headline')))
              .engineText,
          'Busy all the way',
        );
        expect(shownIn(tester, fieldNamed('Headline')), 'Busy all the way');
        expect(tester.widget<IconButton>(read).onPressed, isNotNull);
        await session.document.dispose();
      },
    );
  });

  group('the shape a failed read is shown in', () {
    /// The panes that show a read that failed beside the answer that read last gave.
    const List<String> panes = <String>[
      'lib/editor/text/text_layers.dart',
      'lib/editor/text/template_card.dart',
      'lib/editor/text/templates_section.dart',
    ];

    test('each of them tells a refusal in a slot of its own, and never by '
        'wrapping what was kept in what a refusal brings', () {
      for (final String pane in panes) {
        final String source = File(pane).readAsStringSync();
        // The slot is there whether it has anything to say or not: a refusal that comes and
        // goes comes and goes with the luck of a read, and everything beside it moves with it.
        expect(
          RegExp(r'\bRefusalSlot\(').hasMatch(source),
          isTrue,
          reason: '$pane shows a refusal without a slot of its own',
        );
        expect(
          RegExp(r'\bif \([^;]*\)\s*(\{\s*)?RefusalSlot\(').hasMatch(source),
          isFalse,
          reason: '$pane puts the slot there only when the read failed',
        );
        // And what a read kept keeps its own place: nothing wraps it in a column that is
        // there only while another read is refused, which is how a field comes to move.
        expect(
          RegExp(r'case final CraftException \w+\) \{\s*return Column\(')
              .hasMatch(source),
          isFalse,
          reason: '$pane wraps what a read kept in what a refusal brings',
        );
      }
    });
  });
}
