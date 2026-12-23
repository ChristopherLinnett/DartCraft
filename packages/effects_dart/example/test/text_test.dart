// The text part's own tests, over an engine that stands in for one: what the pane shows of what the
// engine answers, what it sends when a finished edit is written, what it shows where the engine
// answers nothing, and how often what it shows is built. `integration_test/text_test.dart` runs the
// same screens over a real engine.
//
// The answers below are the shapes the engine writes, taken from the sessions of its own command
// line that the package's tests hold: a composition is a composition only when the project lists it,
// and a layer's tree is answered as the whole layer.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/card_asset.dart';
import 'package:effects_dart_example/editor/common/editor_environment.dart';
import 'package:effects_dart_example/editor/common/edit_turn.dart';
import 'package:effects_dart_example/editor/common/project_session.dart';
import 'package:effects_dart_example/editor/history/history_pane.dart';
import 'package:effects_dart_example/editor/history/history_part.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/shell/parts.dart';
import 'package:effects_dart_example/editor/shell/workspace_layout.dart';
import 'package:effects_dart_example/editor/shell/workspace_screen.dart';
import 'package:effects_dart_example/editor/text/apply_field.dart';
import 'package:effects_dart_example/editor/text/gone.dart';
import 'package:effects_dart_example/editor/text/opened_template.dart';
import 'package:effects_dart_example/editor/text/slice_view.dart';
import 'package:effects_dart_example/editor/text/text_calls.dart';
import 'package:effects_dart_example/editor/text/template_card.dart';
import 'package:effects_dart_example/editor/text/template_fill.dart';
import 'package:effects_dart_example/editor/text/text_layers.dart';
import 'package:effects_dart_example/editor/text/text_pane.dart';
import 'package:effects_dart_example/editor/text/text_part.dart';
import 'package:effects_dart_example/editor/timeline/timeline_pane.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/sent_params.dart';
import '../integration_test/card_rows.dart';
import '../integration_test/recorded_refusals.dart';
import '../integration_test/timeline_steps.dart';
import 'drawing.dart';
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
/// all where none is given, in the project of identity [projectEpoch].
Map<String, Object?> stateAnswer({int? active, int projectEpoch = 1}) =>
    <String, Object?>{
      'projectEpoch': projectEpoch,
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
/// [compName], and nothing at all where it gives no composition, in the project of identity
/// [projectEpoch].
Map<String, Object?> projectAnswer({
  int projectEpoch = 1,
  String? compName = 'Composition 1',
  int layerCount = 2,
  bool dirty = false,
  String? path,
  List<Object?> media = const <Object?>[],
}) => <String, Object?>{
  'projectEpoch': projectEpoch,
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
    ...media,
  ],
};

/// What the engine lists the imported file called [name] as: the item 5 an import answers.
Map<String, Object?> mediaItem({String name = 'photo.png'}) =>
    <String, Object?>{
      'id': 5,
      'name': name,
      'type': 'Footage',
      'label': '',
      'missing': false,
      'parent': null,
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

/// The ids of the layers [compAnswer] lists for [textNames].
List<int> listedIds(List<String> textNames) => <int>[
  for (final Object? row
      in compAnswer(textNames: textNames)['layers']! as List<Object?>)
    (row! as Map<String, Object?>)['id']! as int,
];

/// The layer of [ids] that a read of a layer, called with [arguments], names: by its id alone, as
/// the document's reads name one.
int layerRead(Map<String, Object?> arguments, Iterable<int> ids) =>
    namedAmong(arguments['layer'], ids) ??
    (throw TestFailure('a read of no layer the stand-in lists: $arguments'));

/// What an engine answers the properties of the layer [layer], called [name]: [text] as its text,
/// which is all this pane shows of the tree, and a position beside it, [across] from the left, that
/// the pane shows nothing of.
Map<String, Object?> layerAnswer({
  required int layer,
  required String name,
  Object? text = 'Big news',
  double across = 160,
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
            'value': <Object?>[across, 120.0, 0.0],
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
    // A tap that meets nothing of what it was meant for shows nothing of what that does.
    WidgetController.hitTestWarningShouldBeFatal = true;
    root = Directory.systemTemp.createTempSync('text-');
    store = ProjectStore(Directory('${root.path}/projects'));
  });
  tearDown(() => root.deleteSync(recursive: true));

  /// The project of the store that is open over [engine], in a document that reads a slice whose
  /// reply is longer than [heavyReadLength] only in a round that is the last for now.
  Future<ProjectSession> sessionOver(
    StandInEngine engine, {
    int heavyReadLength = EffectsDocument.defaultHeavyReadLength,
  }) async => ProjectSession.begin(
    await store.create('Words'),
    () async => EffectsDocument(engine, heavyReadLength: heavyReadLength),
  );

  /// What [matching] finds of the pane's own widgets, whatever is shown beside it.
  Finder inThePane(Finder matching) =>
      find.descendant(of: find.byType(TextPane), matching: matching);

  /// Whether nothing the pane asked for is on its way: no edit has the project's turn, which each
  /// keeps until it has ended, a card's that was let go meanwhile among them; whatever makes a call
  /// switches something of the pane off until the call has ended; and what was not read yet is
  /// shown as that.
  bool idle(WidgetTester tester) =>
      tester
          .widgetList<TextPane>(find.byType(TextPane))
          .every((TextPane pane) => pane.session.edits.value) &&
      tester
          .widgetList<TextField>(inThePane(find.byType(TextField)))
          .every((TextField field) => field.enabled ?? true) &&
      tester
          .widgetList<ButtonStyleButton>(
            inThePane(
              find.byWidgetPredicate(
                (Widget each) => each is ButtonStyleButton,
              ),
            ),
          )
          .every((ButtonStyleButton button) => button.enabled) &&
      inThePane(find.byType(CircularProgressIndicator)).evaluate().isEmpty;

  /// Draws until everything the pane asked for has been answered and is shown.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await drawUntil(tester, () => idle(tester));
  }

  /// The pane over [session].
  Future<void> show(WidgetTester tester, ProjectSession session) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextPane(session: session, part: textPart),
        ),
      ),
    );
    await settle(tester);
  }

  /// The pane over [session] beside the timeline of the composition that is active, which shares the
  /// project's turn with it, as the workspace lays them out on a tablet.
  Future<void> showBesideTheTimeline(
    WidgetTester tester,
    ProjectSession session,
  ) async {
    tester.view
      ..physicalSize = const Size(1000, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: <Widget>[
              Expanded(
                child: TimelinePane(
                  document: session.document,
                  edits: session.edits,
                ),
              ),
              Expanded(
                child: TextPane(session: session, part: textPart),
              ),
            ],
          ),
        ),
      ),
    );
    await settle(tester);
  }

  /// Drags the bar of the layer called [layer] on the timeline, and holds the finger down: the drag
  /// has the project's turn until the finger is lifted and what it sent has settled.
  Future<TestGesture> holdADrag(
    WidgetTester tester,
    ProjectSession session, {
    String layer = 'Backdrop',
  }) async {
    final TestGesture finger = await holdFinger(
      tester,
      barOf(tester, layer).center,
      const Offset(40, 0),
    );
    await tester.pump();
    expect(session.edits.value, isFalse, reason: 'the drag has the turn');
    return finger;
  }

  /// Lifts the finger of a drag, and draws until the drag has settled and given the turn back.
  Future<void> letTheDragGo(
    WidgetTester tester,
    ProjectSession session,
    TestGesture finger,
  ) async {
    await finger.up();
    await settle(tester);
    expect(session.edits.value, isTrue, reason: 'the drag gave the turn back');
  }

  /// Runs one round of [session] now, as an app does when it wants the state again.
  Future<void> round(WidgetTester tester, ProjectSession session) async {
    await tester.runAsync(session.document.refresh);
    await tester.pump();
  }

  /// The requests [engine] was sent that are the command [command], each with the keys it sent: a
  /// call of the facade arrives as the engine's one command call. A call that is no command, such as
  /// a template's open, names its method itself, and is not among them.
  List<String> sentOf(StandInEngine engine, String command) => <String>[
    for (final String line in engine.sent)
      if (line.startsWith('exec {"command":"$command"')) line,
  ];

  /// What a request of the stand-in asks for: the command a call of the facade names, or the method
  /// of a call that is no command.
  String asked(String method, Map<String, Object?> params) =>
      method == 'exec' ? params['command']! as String : method;

  /// Runs [call] and answers what it threw, or `null` where it threw nothing: what a call of the
  /// part refuses comes back through no `tester.runAsync`, so a refusal is caught to be seen.
  Future<Object?> refused(Future<Object?> Function() call) async {
    try {
      await call();
      return null;
    } on Object catch (problem) {
      return problem;
    }
  }

  /// The parameters the command a request names was sent with, and none where it names no command:
  /// a call that is no command, as a template's open is, is read by its own parameters.
  SentParams given(String method, Map<String, Object?> params) => SentParams(
    method == 'exec'
        ? params['params']! as Map<String, Object?>
        : const <String, Object?>{},
  );

  /// The parameters of each request [engine] was sent that is the command [command], as the engine
  /// reads them: the JSON [sentOf] holds them as.
  List<SentParams> paramsOf(StandInEngine engine, String command) =>
      <SentParams>[
        for (final String line in sentOf(engine, command))
          SentParams(
            (jsonDecode(line.substring('exec '.length))!
                    as Map<String, Object?>)['params']!
                as Map<String, Object?>,
          ),
      ];

  /// Whether what holds [label], a button or the check of a field, may be pressed as it is built.
  bool mayPress(WidgetTester tester, Finder label) => switch (tester.widget(
    find
        .ancestor(
          of: label,
          matching: find.byWidgetPredicate(
            (Widget each) => each is IconButton || each is ButtonStyleButton,
          ),
        )
        .first,
  )) {
    final IconButton button => button.onPressed != null,
    final ButtonStyleButton button => button.enabled,
    final Widget other => fail('$other is pressed by nothing'),
  };

  /// What the press of the button that holds [label] does, as it was built: a press that lands in
  /// the frame it was built for, before the next one.
  VoidCallback pressOf(WidgetTester tester, Finder label) => tester
      .widget<ButtonStyleButton>(
        find
            .ancestor(
              of: label,
              matching: find.byWidgetPredicate(
                (Widget each) => each is ButtonStyleButton,
              ),
            )
            .first,
      )
      .onPressed!;

  /// Leaves the field that holds the keyboard, as a person does who taps elsewhere.
  void leaveTheField(WidgetTester tester) =>
      tester.binding.focusManager.primaryFocus!.unfocus();

  /// Taps [target] after bringing it into the pane's scroll, as a person who scrolls to it does.
  Future<void> tapIt(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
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

  /// Presses the key the keyboard offers [field] for its action, as the field is built, and answers
  /// which action that is: a test sends what a keyboard would, and never an action the field does
  /// not ask for.
  Future<TextInputAction?> pressKeyboardAction(
    WidgetTester tester,
    Finder field,
  ) async {
    final TextInputAction action = tester
        .widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        )
        .textInputAction!;
    await tester.testTextInput.receiveAction(action);
    return action;
  }

  /// The check that writes what was typed in the field of [row], a row of a text layer or of a
  /// control, without a frame: as a tap does that lands in the moment the check is offered.
  VoidCallback checkOf(WidgetTester tester, Key row) => tester
      .widget<IconButton>(
        find.descendant(
          of: find.byKey(row),
          matching: find.widgetWithIcon(IconButton, Icons.check),
        ),
      )
      .onPressed!;

  /// The field the pane offers for the control [control].
  Finder fieldNamed(String control) => find.descendant(
    of: find.byKey(ValueKey<String>(control)),
    matching: find.byType(TextField),
  );

  /// The labels of the fields that are built again from here on, each as it is.
  List<String> builtFields() {
    final List<String> built = <String>[];
    debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
      if (element.widget case final ApplyField field) built.add(field.label);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    return built;
  }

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

    /// Where a test holds the answer of a written text until it lets it go.
    late Future<Object?>? writeHeld;

    /// Where a test holds the answer of a read of the project until it lets it go.
    late Future<Object?>? projectHeld;
    late bool failState;
    late bool failComp;
    late bool failLayer;

    /// Where a test makes the engine refuse the making of a text layer.
    late CraftException? refusedAdd;

    /// What the engine keeps of a text it is given.
    late String Function(String text) keeps;
    late StandInHistory history;

    /// Whether the project is gone to a reading of it, as one is whose changes left it among
    /// what there is to save: a leave that cannot read the project counts it as changed.
    late bool projectGone;

    /// Whether the writing of a text is what carries the project away, as an engine does
    /// whose project went of a sudden after an edit.
    late bool goneWhenWritten;

    setUp(() {
      projectGone = false;
      goneWhenWritten = false;
      keeps = (String text) => text;
      history = StandInHistory(<String>['Original', 'New Composition']);
      textNames = <String>['Big news'];
      engineText = 'Big news';
      refusedWrite = null;
      width = 320;
      addHeld = null;
      writeHeld = null;
      projectHeld = null;
      failState = false;
      failComp = false;
      failLayer = false;
      refusedAdd = null;
    });

    /// What a tool answers when its read is made to fail: the refusal of that read, after
    /// which the slice keeps the answer it last had.
    Never refusing(String words) => throw StandInRefusal(words);

    /// What the news engine answers of the project now that it is heard.
    Object? newsProject({required int? active, required int layerCount}) =>
        projectAnswer(
          projectEpoch: history.projectEpoch,
          compName: active == null ? null : 'Composition 1',
          layerCount: layerCount,
        );

    /// The engine's answers of one composition open, its text layers named [textNames], the text of
    /// every one held in [engineText], the composition [width] across, and a write refused with
    /// [refusedWrite].
    StandInEngine newsEngine({int? active = openComp}) => StandInEngine(
      (String method, Map<String, Object?> request) {
        final (String command, SentParams params) = (
          asked(method, request),
          given(method, request),
        );
        if (command == EngineCommandIds.layerSetText) {
          final CraftException? denied = refusedWrite;
          if (denied != null) throw denied;
          final String text = params[LayerSetTextKeys.text]! as String;
          // What the call answers and what the project holds afterwards are one thing: a
          // call held up answers the text, and the text is there, when it ends.
          Future<Object?> answer() async {
            engineText = keeps(text);
            if (goneWhenWritten) projectGone = true;
            return null;
          }

          return writeHeld?.then((_) => answer()) ?? answer();
        }
        if (command == EngineCommandIds.editUndo ||
            command == EngineCommandIds.editRedo ||
            command == EngineCommandIds.editHistoryGoto) {
          return history.command(command, params);
        }
        if (command == EngineCommandIds.layerNewText) {
          if (refusedAdd case final CraftException denied) throw denied;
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
        EngineTools.history => history.listing,
        EngineTools.getState =>
          failState
              ? refusing('no state for you')
              : stateAnswer(active: active, projectEpoch: history.projectEpoch),
        EngineTools.getProject =>
          projectGone
              ? refusing('the project is gone')
              : switch (projectHeld) {
                  final Future<Object?> held => held.then(
                    (_) => newsProject(
                      active: active,
                      layerCount: textNames.length + 1,
                    ),
                  ),
                  null => newsProject(
                    active: active,
                    layerCount: textNames.length + 1,
                  ),
                },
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
              // The composition lists its text layers first, from the id 2, and its solid last.
              : switch (namedAmong(
                  arguments['layer'],
                  listedIds(textNames).take(textNames.length),
                )) {
                  final int layer => layerAnswer(
                    layer: layer,
                    name: textNames[layer - 2],
                    text: engineText,
                  ),
                  null => refusing(
                    'no layer ${jsonEncode(arguments['layer'])}',
                  ),
                },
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
                EngineTools.getState => stateAnswer(
                  active: openComp,
                  projectEpoch: history.projectEpoch,
                ),
                EngineTools.getProject => projectAnswer(
                  projectEpoch: history.projectEpoch,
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
                  layer: layerRead(arguments, texts.keys),
                  name: texts[layerRead(arguments, texts.keys)]!,
                  text: texts[layerRead(arguments, texts.keys)]!,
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
        expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);
        await session.document.dispose();
      },
    );

    testWidgets('the button adds a text layer, and makes a composition first '
        'where the project has none', (WidgetTester tester) async {
      // What the project holds, as the engine makes it: the composition by `comp.new`, and the text
      // layer only by a `layer.newText` naming that composition.
      int? made;
      List<String> names = <String>[];
      final StandInEngine engine = StandInEngine(
        (String method, Map<String, Object?> request) {
          switch (asked(method, request)) {
            case EngineCommandIds.compNew:
              made = openComp;
              return <String, Object?>{'comp': openComp};
            case EngineCommandIds.layerNewText:
              final Object? comp = given(method, request).composition;
              if (made != null && comp == made) names = <String>['Text'];
              return <String, Object?>{'layer': textLayer};
          }
          return null;
        },
        tools: (String tool, Map<String, Object?> arguments) => switch (tool) {
          EngineTools.commandRun => noJobs,
          EngineTools.getState => stateAnswer(
            active: made,
            projectEpoch: history.projectEpoch,
          ),
          EngineTools.getProject => projectAnswer(
            projectEpoch: history.projectEpoch,
            compName: made == null ? null : 'Composition 1',
            layerCount: names.length,
          ),
          EngineTools.getComp => compAnswer(textNames: names),
          EngineTools.getLayer => layerAnswer(
            layer: layerRead(arguments, listedIds(names)),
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
      // One command, one step of the undo history, for both.
      expect(sentOf(engine, EngineCommandIds.engineBatch), hasLength(1));
      expect(find.byType(TextRow), findsOneWidget);
      expect(fieldOf(textLayer), findsOneWidget);
      await session.document.dispose();
    });

    testWidgets(
      'a composition and its first text layer ride one batch, the layer '
      'naming the composition the first step made',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine(active: null);
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.tap(find.text('Add text'));
        await settle(tester);

        // One command of the engine, one step of the undo history: a refused step rolls the
        // whole back, and one undo takes the pair. The layer names its composition by the
        // engine's own reference to the first step's answer, so it cannot land in another
        // composition meanwhile made active.
        final List<String> batches = sentOf(
          engine,
          EngineCommandIds.engineBatch,
        );
        expect(batches, hasLength(1));
        expect(batches.single, contains(EngineCommandIds.compNew));
        expect(batches.single, contains(EngineCommandIds.layerNewText));
        final List<Object?> steps =
            paramsOf(
                  engine,
                  EngineCommandIds.engineBatch,
                ).single[EngineBatchKeys.steps]!
                as List<Object?>;
        expect(
          SentParams(
            (steps.last! as Map<String, Object?>)['params']!
                as Map<String, Object?>,
          ),
          containsPair(EffectsEngine.compositionKey, r'$1.comp'),
        );
        expect(batches.single, contains(addTextWords));
        expect(sentOf(engine, EngineCommandIds.compNew), isEmpty);
        expect(sentOf(engine, EngineCommandIds.layerNewText), isEmpty);
        await session.document.dispose();
      },
    );

    // What the engine's atomic batch rolls back of a refused one is the engine's, and is held over a
    // real engine (`integration_test/text_test.dart`); what is the pane's is the one batch and the
    // refusal's words.
    testWidgets(
      'a batch refused at its text layer step is told in the engine\'s words',
      (WidgetTester tester) async {
        refusedAdd = InvalidParamsException(
          'no place for it here',
          message: 'layer.newText: no place for it here',
        );
        final StandInEngine engine = newsEngine(active: null);
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.tap(find.text('Add text'));
        await settle(tester);
        expect(
          find.textContaining('no place for it here'),
          findsOneWidget,
          reason: 'the refusal is told in its own words',
        );
        expect(sentOf(engine, EngineCommandIds.engineBatch), hasLength(1));
        expect(sentOf(engine, EngineCommandIds.compNew), isEmpty);
        await session.document.dispose();
      },
    );

    // A closed document keeps what it last heard of the composition that is active, and the call
    // that adding a text layer would be follows from it: the layer alone, or the batch of a
    // composition and its layer, which the stand-in hears as one request.
    for (final int? active in <int?>[openComp, null]) {
      testWidgets(
        'no text layer is added to a project that has been closed where the '
        'document last heard ${active == null ? 'no composition' : 'a composition'} '
        'active, nor anything asked of the engine that goes on living after it',
        (WidgetTester tester) async {
          final StandInEngine engine = newsEngine(active: active);
          final ProjectSession session = (await tester.runAsync(
            () => sessionOver(engine),
          ))!;
          final EffectsDocument document = session.document;
          document.activeComposition.addListener(() {});
          await tester.runAsync(document.refresh);
          expect(document.activeComposition.value!.active, active);
          await tester.runAsync(document.dispose);

          final Object? refusal = await tester.runAsync<Object?>(
            () => refused(() => addTextLayer(document)),
          );
          expect(refusal, isA<Gone>());
          for (final String command in <String>[
            EngineCommandIds.engineBatch,
            EngineCommandIds.compNew,
            EngineCommandIds.layerNewText,
          ]) {
            expect(sentOf(engine, command), isEmpty, reason: command);
          }
        },
      );
    }

    testWidgets('no text is written into a layer of a project that has been closed, though its transport '
        'stands ready to apply it', (WidgetTester tester) async {
      final StandInEngine engine = newsEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      final EffectsDocument document = session.document;
      // The row is heard while it is listened to, as the pane listens to its own: what a closed
      // document keeps is what it last heard while it lived, and a call that does not look for
      // the end would take that for a living project.
      document.composition(openComp).layer(textLayer).row.addListener(() {});
      await tester.runAsync(document.refresh);
      await tester.runAsync(
        () => writeText(
          document,
          comp: openComp,
          layer: textLayer,
          text: 'Written while open',
        ),
      );
      expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
      await tester.runAsync(document.dispose);

      final Object? refusal = await tester.runAsync<Object?>(
        () => refused(
          () => writeText(
            document,
            comp: openComp,
            layer: textLayer,
            text: 'Written after the close',
          ),
        ),
      );
      expect(refusal, isA<Gone>());
      expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
    });

    testWidgets('what is written in the field goes to the engine once, as the whole text of '
        'its layer in its composition, and nothing goes while the person is still '
        'typing', (WidgetTester tester) async {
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

      expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
      expect(
        paramsOf(engine, EngineCommandIds.layerSetText).single,
        allOf(
          containsPair(LayerSetTextKeys.text, 'Big news, then'),
          containsPair(
            LayerSetTextKeys.layer,
            ItemReference.id(textLayer).toJson(),
          ),
          containsPair(EffectsEngine.compositionKey, openComp),
          isNot(contains(LayerSetTextKeys.range)),
        ),
      );
      expect(engineText, 'Big news, then');
      expect(find.text('Big news, then'), findsOneWidget);
      await session.document.dispose();
    });

    testWidgets(
      'the key a keyboard offers a text\'s field makes a new line and writes '
      'nothing, the check writes what was typed, and a field clicked into and '
      'out of writes nothing',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);

        await tester.enterText(fieldOf(textLayer), 'Written on the check');
        await tester.pump();
        // A text takes several lines, so its keyboard's key is a new line, and finishes nothing.
        expect(
          await pressKeyboardAction(tester, fieldOf(textLayer)),
          TextInputAction.newline,
        );
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);
        expect(shownIn(tester, fieldOf(textLayer)), 'Written on the check');

        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
        expect(
          paramsOf(engine, EngineCommandIds.layerSetText).single,
          containsPair(LayerSetTextKeys.text, 'Written on the check'),
        );

        await tester.tap(fieldOf(textLayer));
        await tester.pump();
        await tester.tap(find.text('Templates'));
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
        await session.document.dispose();
      },
    );

    testWidgets('what the engine refuses a write with is told in the engine '
        'words, and the field is put back to what the engine holds', (
      WidgetTester tester,
    ) async {
      refusedWrite = InvalidParamsException(
        'invalid parameters for `layer.setText`: not a text layer',
        message:
            'layer.setText: invalid parameters for `layer.setText`: '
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
      expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
      await session.document.dispose();
    });

    // A write the engine took and no read has answered is what the engine holds: a refusal after
    // it puts the field back to that, and not to the text last read, unless a read has told
    // something newer since.
    for (final (String what, String? toldSince) in <(String, String?)>[
      ('no read has answered since', null),
      ('a read has told another text since', 'Changed elsewhere'),
    ]) {
      testWidgets(
        'a write refused after one the engine took and no read answered puts '
        'the field back to what the engine holds, where $what',
        (WidgetTester tester) async {
          final StandInEngine engine = newsEngine();
          final ProjectSession session = (await tester.runAsync(
            () => sessionOver(engine),
          ))!;
          await show(tester, session);
          await tester.enterText(fieldOf(textLayer), 'Taken, not read');
          await tester.pump();
          failLayer = true;
          await tapIt(tester, find.byTooltip('Write it'));
          await settle(tester);
          expect(engineText, 'Taken, not read');
          expect(fieldWidgetOf(tester, textLayer).engineText, 'Big news');
          if (toldSince case final String told) {
            engineText = told;
            failLayer = false;
            await round(tester, session);
            expect(shownIn(tester, fieldOf(textLayer)), told);
          }

          refusedWrite = InvalidParamsException(
            'invalid parameters for `layer.setText`: not now',
            message: 'layer.setText: invalid parameters for `layer.setText`: not now',
          );
          await tester.enterText(fieldOf(textLayer), 'Refused');
          await tester.pump();
          await tapIt(tester, find.byTooltip('Write it'));
          await settle(tester);
          expect(find.textContaining('not now'), findsOneWidget);
          expect(engineText, toldSince ?? 'Taken, not read');
          expect(shownIn(tester, fieldOf(textLayer)), engineText);
          expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(2));
          await session.document.dispose();
        },
      );
    }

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
      expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);

      // Leaving the field writes what was typed, and not what was read meanwhile.
      tester.binding.focusManager.primaryFocus?.unfocus();
      await settle(tester);
      expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
      expect(
        paramsOf(engine, EngineCommandIds.layerSetText).single,
        containsPair(LayerSetTextKeys.text, 'Typed, not yet written'),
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
        expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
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

    testWidgets(
      'a tap anywhere else leaves the field, and writes what was typed',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.enterText(fieldOf(textLayer), 'Left by a tap');
        await tester.pump();

        await tester.tap(find.text('Templates'));
        await settle(tester);
        expect(
          paramsOf(engine, EngineCommandIds.layerSetText).single,
          containsPair(LayerSetTextKeys.text, 'Left by a tap'),
        );
        await session.document.dispose();
      },
    );

    testWidgets(
      'a press that rose where it fell, elsewhere, is the field left, and what was typed is written',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.tap(fieldOf(textLayer));
        await tester.pump();
        await tester.enterText(fieldOf(textLayer), 'Left by a press ended');
        await tester.pump();

        // A press that falls elsewhere and rises there without travelling is a tap completed
        // elsewhere: the field is left then, and what it held is written. It falls on nothing that
        // makes an edit of its own, which would have the project's turn first.
        final Offset fell = tester.getCenter(find.text('Templates'));
        final TestPointer press = TestPointer(8);
        await tester.sendEventToBinding(press.down(fell));
        await tester.pump();
        await tester.sendEventToBinding(press.up());
        await settle(tester);

        expect(
          paramsOf(engine, EngineCommandIds.layerSetText).single,
          containsPair(LayerSetTextKeys.text, 'Left by a press ended'),
        );
        await session.document.dispose();
      },
    );

    /// The pane over a field of a text row that holds the keyboard and [typed], on [engine].
    Future<ProjectSession> typedIn(
      WidgetTester tester,
      StandInEngine engine,
      String typed,
    ) async {
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      await show(tester, session);
      await tester.tap(fieldOf(textLayer));
      await tester.pump();
      await tester.enterText(fieldOf(textLayer), typed);
      await tester.pump();
      return session;
    }

    /// Holds that the field of the text row still holds the keyboard and [typed], and that nothing
    /// was written.
    void expectStillTyping(
      WidgetTester tester,
      StandInEngine engine,
      String typed,
    ) {
      expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);
      expect(
        tester.widget<TextField>(fieldOf(textLayer)).focusNode!.hasFocus,
        isTrue,
        reason: 'the field is not left',
      );
      expect(shownIn(tester, fieldOf(textLayer)), typed);
    }

    testWidgets(
      'a press held while the field loses its focus and gets it back is no leaving of it: '
      'what is typed after the focus went and came back stays the person\'s, and the next '
      'tap of one finger elsewhere is what leaves the field',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.tap(fieldOf(textLayer));
        await tester.pump();

        // A finger falls elsewhere and stays there: it weighed itself against the field as
        // it stood then, and nothing of it has moved since.
        final Offset fell = tester.getCenter(find.text('Templates'));
        final TestPointer held = TestPointer(9);
        await tester.sendEventToBinding(held.down(fell));
        await tester.pump();

        // The focus is taken from the field and given back, by no finger: a second one coming
        // down would be what spoils the held press, and this is the focus alone. The field was
        // left clean, and the press still held weighed itself against a field that no longer held
        // the focus: it can say nothing of what the field is given after its focus comes back.
        leaveTheField(tester);
        await tester.pump();
        tester.widget<TextField>(fieldOf(textLayer)).focusNode!.requestFocus();
        await tester.pump();
        await tester.enterText(fieldOf(textLayer), 'Typed after');
        await tester.pump();

        // The held finger lifts where it fell. That fall was against the field as it was
        // before the focus went and came back, and what was typed since is none of its doing.
        await tester.sendEventToBinding(held.up());
        await settle(tester);
        expectStillTyping(tester, engine, 'Typed after');

        // A tap of one finger that falls while the field holds its focus is weighed as it
        // falls, and is the field left.
        final TestPointer leaving = TestPointer(11);
        await tester.sendEventToBinding(leaving.down(fell));
        await tester.pump();
        await tester.sendEventToBinding(leaving.up());
        await settle(tester);
        expect(
          paramsOf(engine, EngineCommandIds.layerSetText).single,
          containsPair(LayerSetTextKeys.text, 'Typed after'),
        );
        await session.document.dispose();
      },
    );

    // A tap outside the field is one pointer's press of the primary button that never travelled
    // farther than a tap may, with no other coming down while it was down (`OutsideTap`): each
    // press below is none, and the next tap of one finger is weighed by itself.
    for (final (String what, Future<void> Function(WidgetTester, Offset) end)
        in <(String, Future<void> Function(WidgetTester, Offset))>[
          (
            'that travelled, as a scroll of the pane does',
            (WidgetTester tester, Offset at) async {
              final TestPointer press = TestPointer(21);
              await tester.sendEventToBinding(press.down(at));
              await tester.pump();
              await tester.sendEventToBinding(
                press.move(at + const Offset(0, -60)),
              );
              await tester.pump();
              await tester.sendEventToBinding(press.up());
              await tester.pump();
            },
          ),
          (
            'that travelled and came back to where it fell',
            (WidgetTester tester, Offset at) async {
              final TestPointer press = TestPointer(21);
              await tester.sendEventToBinding(press.down(at));
              await tester.pump();
              await tester.sendEventToBinding(
                press.move(at + const Offset(0, 60)),
              );
              await tester.pump();
              await tester.sendEventToBinding(press.move(at));
              await tester.pump();
              await tester.sendEventToBinding(press.up());
              await tester.pump();
            },
          ),
          (
            'set down where another ended a drag, while that one was still down, both lifted',
            (WidgetTester tester, Offset at) async {
              final Offset travelled = at + const Offset(0, 60);
              final TestPointer first = TestPointer(21);
              final TestPointer second = TestPointer(22);
              await tester.sendEventToBinding(first.down(at));
              await tester.pump();
              await tester.sendEventToBinding(first.move(travelled));
              await tester.pump();
              await tester.sendEventToBinding(second.down(travelled));
              await tester.pump();
              await tester.sendEventToBinding(first.up());
              await tester.pump();
              await tester.sendEventToBinding(second.up());
              await tester.pump();
            },
          ),
          (
            'of a mouse\'s secondary button, which rose where it fell',
            (WidgetTester tester, Offset at) async {
              final TestGesture click = await tester.createGesture(
                kind: PointerDeviceKind.mouse,
                buttons: kSecondaryMouseButton,
              );
              await click.down(at);
              await tester.pump();
              await click.up();
              await tester.pump();
              await click.removePointer();
            },
          ),
          (
            'of a mouse the second button joined after it fell, and rose where it fell',
            (WidgetTester tester, Offset at) async {
              final TestPointer mouse = TestPointer(
                21,
                PointerDeviceKind.mouse,
              );
              await tester.sendEventToBinding(mouse.addPointer(location: at));
              await tester.sendEventToBinding(mouse.down(at));
              await tester.pump();
              await tester.sendEventToBinding(
                mouse.move(at, buttons: kPrimaryButton | kSecondaryButton),
              );
              await tester.pump();
              await tester.sendEventToBinding(mouse.up());
              await tester.pump();
              await tester.sendEventToBinding(mouse.removePointer());
            },
          ),
          (
            'that a screen reader made, activating a control elsewhere',
            (WidgetTester tester, Offset _) async {
              // A screen reader's tap of a control reaches the field as a press through the
              // semantics channel (`TapRegionSurface`): a down for a pointer the pointer router
              // never sees come down, and that no up or cancel will ever answer.
              final SemanticsHandle seen = tester.ensureSemantics();
              await tester.pump();
              final SemanticsNode elsewhere = tester.getSemantics(
                find.text('Templates'),
              );
              tester.binding.platformDispatcher.onSemanticsActionEvent!(
                ui.SemanticsActionEvent(
                  type: ui.SemanticsAction.tap,
                  nodeId: elsewhere.id,
                  viewId: tester.view.viewId,
                ),
              );
              await tester.pump();
              seen.dispose();
            },
          ),
          (
            'taken away by the system',
            (WidgetTester tester, Offset at) async {
              final TestPointer press = TestPointer(21);
              await tester.sendEventToBinding(press.down(at));
              await tester.pump();
              await tester.sendEventToBinding(press.cancel());
              await tester.pump();
            },
          ),
          (
            'lifted after another finger that came down beside it, and rose where it fell',
            (WidgetTester tester, Offset at) async {
              final TestPointer press = TestPointer(22);
              final TestPointer beside = TestPointer(23);
              await tester.sendEventToBinding(press.down(at));
              await tester.pump();
              await tester.sendEventToBinding(
                beside.down(at + const Offset(8, 0)),
              );
              await tester.pump();
              await tester.sendEventToBinding(beside.up());
              await tester.pump();
              await tester.sendEventToBinding(press.up());
              await tester.pump();
            },
          ),
        ]) {
      testWidgets(
        'a press outside the field $what leaves it as it was, and the next tap of one finger is '
        'the field left',
        (WidgetTester tester) async {
          final StandInEngine engine = newsEngine();
          final ProjectSession session = await typedIn(
            tester,
            engine,
            'After a press',
          );
          final Offset elsewhere = tester.getCenter(find.text('Templates'));
          await end(tester, elsewhere);
          expectStillTyping(tester, engine, 'After a press');

          final TestPointer tap = TestPointer(24);
          await tester.sendEventToBinding(tap.down(elsewhere));
          await tester.pump();
          await tester.sendEventToBinding(tap.up());
          await settle(tester);
          expect(
            paramsOf(engine, EngineCommandIds.layerSetText).single,
            containsPair(LayerSetTextKeys.text, 'After a press'),
          );
          await session.document.dispose();
        },
      );
    }

    testWidgets('a text layer that goes while a drag of the timeline holds its composition\'s read back is '
        'written nothing: the field left then sends nothing, and its row goes once the drag has '
        'settled', (WidgetTester tester) async {
      final StandInEngine engine = newsEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine, heavyReadLength: 0),
      ))!;
      await showBesideTheTimeline(tester, session);
      await tester.enterText(fieldOf(textLayer), 'Into a layer that went');
      await tester.pump();
      final TestGesture finger = await holdADrag(tester, session);

      // The layer goes while the drag goes on: the composition is read again only once the drag's
      // burst has ended, and lists the layer till then.
      textNames.clear();
      expect(
        await tester.runAsync(session.document.refresh),
        RefreshOutcome.leftForBurst,
      );
      await tester.pump();
      expect(
        find.byType(TextRow),
        findsOneWidget,
        reason: 'the burst holds the composition as it was last read',
      );
      leaveTheField(tester);
      await tester.pump();
      await tester.pump();
      expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);
      expect(inThePane(find.text(anotherEdit)), findsOneWidget);

      await letTheDragGo(tester, session, finger);
      expect(find.byType(TextRow), findsNothing);
      expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);
      await session.document.dispose();
    });

    testWidgets(
      'what the engine keeps of a write is what the field shows, though it '
      'is what it held before',
      (WidgetTester tester) async {
        keeps = (String text) => text.trim();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(newsEngine()),
        ))!;
        await show(tester, session);

        await tester.enterText(fieldOf(textLayer), '  Big news  ');
        await tester.pump();
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(engineText, 'Big news');
        expect(shownIn(tester, fieldOf(textLayer)), 'Big news');
        expect(find.byTooltip('Write it'), findsNothing);
        await session.document.dispose();
      },
    );

    testWidgets(
      'a write whose text could not be read afterwards leaves the field with '
      'what was written',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.enterText(fieldOf(textLayer), 'Written, not read');
        await tester.pump();
        failLayer = true;
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
        expect(shownIn(tester, fieldOf(textLayer)), 'Written, not read');
        expect(find.byTooltip('Write it'), findsNothing);
        await session.document.dispose();
      },
    );

    testWidgets(
      'a cursor moved and a composition underlined in the shown text are no '
      'typing: nothing is owed and nothing is sent',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        final TextEditingController field = tester
            .widget<TextField>(fieldOf(textLayer))
            .controller!;

        // The caret goes for a walk, and the input method marks what it is composing: the text
        // it carries is none of its own, and carries no draft either.
        field.selection = const TextSelection.collapsed(offset: 2);
        await tester.pump();
        field.value = TextEditingValue(
          text: field.text,
          selection: const TextSelection.collapsed(offset: 4),
          composing: const TextRange(start: 0, end: 4),
        );
        await tester.pump();
        expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);
        expect(find.byTooltip('Write it'), findsNothing);
        await session.document.dispose();
      },
    );

    testWidgets(
      'a cursor moved in a field left with an unread write asks the engine '
      'for nothing, and calls that text nobody\'s to write',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.enterText(fieldOf(textLayer), 'Written, not read');
        await tester.pump();
        failLayer = true;
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));

        // The write was taken and not read: its text is the engine's already, however much the
        // read is owed. A caret moved in it, and a composition underlined over it, are no typing
        // and cannot wake a second write of the same text.
        final TextEditingController field = tester
            .widget<TextField>(fieldOf(textLayer))
            .controller!;
        field.selection = const TextSelection.collapsed(offset: 0);
        await tester.pump();
        field.value = TextEditingValue(
          text: field.text,
          selection: const TextSelection.collapsed(offset: 3),
          composing: const TextRange(start: 0, end: 3),
        );
        await tester.pump();
        expect(
          sentOf(engine, EngineCommandIds.layerSetText),
          hasLength(1),
          reason:
              'a cursor and a composition carry no text of their own to send',
        );
        expect(find.byTooltip('Write it'), findsNothing);
        await session.document.dispose();
      },
    );

    testWidgets(
      'what the engine held before an unread write is the person\'s again '
      'when typed after it: it is what was sent once, not what was heard',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.enterText(fieldOf(textLayer), 'Written, not read');
        await tester.pump();
        failLayer = true;
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));

        // The engine has the written text, not the text heard before it — though nothing heard it
        // back. Typing that older text is saying something the engine does not hold: the person's
        // to write.
        await tester.enterText(fieldOf(textLayer), 'Big news');
        await tester.pump();
        expect(
          find.byTooltip('Write it'),
          findsOneWidget,
          reason: 'the text heard before the unread write is owed to the engine again',
        );
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(2));
        expect(
          paramsOf(engine, EngineCommandIds.layerSetText).last,
          containsPair(LayerSetTextKeys.text, 'Big news'),
        );
        await session.document.dispose();
      },
    );

    testWidgets(
      'what was typed stands under a read that answers it, and under a read '
      'that answers something else, and what was typed is what is sent',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.tap(fieldOf(textLayer));
        await tester.pump();
        await tester.enterText(fieldOf(textLayer), 'Typed over what is held');
        await tester.pump();

        // The engine comes to hold exactly what was typed. The field's text is the person's still:
        // the engine was told nothing, and a read of what it holds meanwhile is the person's text
        // answered back, not an answer that makes the text the engine's.
        engineText = 'Typed over what is held';
        await round(tester, session);
        expect(find.byTooltip('Write it'), findsOneWidget);

        // The engine comes to hold something else, from elsewhere: it is nobody's to show that
        // over what was typed and not sent yet.
        engineText = 'Answered from elsewhere';
        await round(tester, session);
        expect(shownIn(tester, fieldOf(textLayer)), 'Typed over what is held');

        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(
          paramsOf(engine, EngineCommandIds.layerSetText).single,
          containsPair(LayerSetTextKeys.text, 'Typed over what is held'),
        );
        await session.document.dispose();
      },
    );

    testWidgets(
      'a write the engine sends back is given up to the next read that '
      'succeeds, whose text is shown though it is the one last heard',
      (WidgetTester tester) async {
        // The engine keeps nothing of a text it is given: it answers what it held instead.
        keeps = (String text) => 'Big news';
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.enterText(fieldOf(textLayer), 'Typed, and sent back');
        await tester.pump();
        failLayer = true;
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
        expect(shownIn(tester, fieldOf(textLayer)), 'Typed, and sent back');

        // The next read succeeds. The engine holds 'Big news' again — the very text the field heard
        // before it was typed in: the read is told to the field all the same, and what was written
        // gives way to what the engine answers.
        failLayer = false;
        await round(tester, session);
        expect(shownIn(tester, fieldOf(textLayer)), 'Big news');
        await session.document.dispose();
      },
    );

    testWidgets(
      'a text typed back to what the engine holds is nobody\'s to write, and '
      'the next read of the engine is shown as it reads',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.enterText(fieldOf(textLayer), 'Half typed, then undone');
        await tester.pump();
        expect(find.byTooltip('Write it'), findsOneWidget);
        await tester.enterText(fieldOf(textLayer), 'Big news');
        await tester.pump();
        expect(find.byTooltip('Write it'), findsNothing);

        // Nothing is the person's any more: what the engine answers next is the engine's to show.
        engineText = 'Answered from elsewhere';
        await round(tester, session);
        expect(shownIn(tester, fieldOf(textLayer)), 'Answered from elsewhere');
        expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);
        await session.document.dispose();
      },
    );
    testWidgets(
      'what was typed back to what the engine held, after it came to hold '
      'something else, is the person\'s still',
      (WidgetTester tester) async {
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.enterText(fieldOf(textLayer), 'Big news, half');
        await tester.pump();
        engineText = 'Answered from elsewhere';
        await round(tester, session);
        await tester.enterText(fieldOf(textLayer), 'Big news');
        await tester.pump();
        expect(find.byTooltip('Write it'), findsOneWidget);

        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(
          paramsOf(engine, EngineCommandIds.layerSetText).single,
          containsPair(LayerSetTextKeys.text, 'Big news'),
        );
        expect(engineText, 'Big news');
        await session.document.dispose();
      },
    );

    testWidgets(
      'a text is added to no composition, and none is made, where what is '
      'active could not be read',
      (WidgetTester tester) async {
        failState = true;
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        expect(
          find.text('${EngineTools.getState}: no state for you'),
          findsOneWidget,
        );

        await tester.tap(find.text('Add text'));
        await settle(tester);
        // The batch of a composition and its first layer is one request of its own.
        expect(sentOf(engine, EngineCommandIds.engineBatch), isEmpty);
        expect(sentOf(engine, EngineCommandIds.compNew), isEmpty);
        expect(sentOf(engine, EngineCommandIds.layerNewText), isEmpty);
        expect(find.textContaining('no state for you'), findsNWidgets(2));

        failState = false;
        await tester.tap(find.text('Add text'));
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.engineBatch), isEmpty);
        expect(sentOf(engine, EngineCommandIds.compNew), isEmpty);
        expect(sentOf(engine, EngineCommandIds.layerNewText), hasLength(1));
        await session.document.dispose();
      },
    );

    testWidgets('a text is not written while its composition cannot be read, and the field '
        'is put back', (WidgetTester tester) async {
      final StandInEngine engine = newsEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      await show(tester, session);
      await tester.enterText(fieldOf(textLayer), 'Nobody knows where');
      await tester.pump();
      failComp = true;
      await tapIt(tester, find.byTooltip('Write it'));
      await settle(tester);
      expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);
      expect(shownIn(tester, fieldOf(textLayer)), 'Big news');
      // Told once by the list, and once under the field that was not written.
      expect(
        find.text('${EngineTools.getComp}: no composition $openComp'),
        findsNWidgets(2),
      );
      await session.document.dispose();
    });

    for (final (String what, bool drawn) in <(String, bool)>[
      ('before the frame that takes its row off', false),
      ('behind the call that took it away', true),
    ]) {
      testWidgets('a text is not written for a layer that went, $what', (
        WidgetTester tester,
      ) async {
        textNames = <String>['Big news', 'Second', 'Third'];
        final StandInEngine engine = newsEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);
        await tester.enterText(fieldOf(textLayer + 2), 'For the third');
        await tester.pump();
        // The engine lists the composition without the layer the field stands under.
        textNames = <String>['Big news'];
        final VoidCallback check = checkOf(
          tester,
          const ValueKey<int>(textLayer + 2),
        );
        if (!drawn) await tester.runAsync(session.document.refresh);
        check();
        await settle(tester);
        await round(tester, session);
        expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);
        expect(find.byType(TextRow), findsOneWidget);
        await session.document.dispose();
      });
    }

    testWidgets(
      'where the document closes the slices of the composition that is still '
      'the active one, as another project in its place does, the rows are read '
      'anew',
      (WidgetTester tester) async {
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(newsEngine()),
        ))!;
        await show(tester, session);
        final DocumentSlice<CompositionLayers> layers = session.document
            .composition(openComp)
            .layers;
        history.startedAnew();
        engineText = 'Of the other project';
        await round(tester, session);
        expect(layers.isClosed, isTrue);
        await settle(tester);
        expect(shownIn(tester, fieldOf(textLayer)), 'Of the other project');
        await session.document.dispose();
      },
    );

    testWidgets('a refusal takes no room until there is one', (
      WidgetTester tester,
    ) async {
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(newsEngine()),
      ))!;
      await show(tester, session);
      final Iterable<Element> slots = find.byType(RefusalSlot).evaluate();
      expect(slots, isNotEmpty);
      for (final Element slot in slots) {
        expect(slot.size!.height, 0);
      }
      await session.document.dispose();
    });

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

    testWidgets(
      'a row is built when the engine answers what it shows differently, '
      'alone, and for nothing else that changes',
      (WidgetTester tester) async {
        final Map<int, String> texts = <int, String>{2: 'First', 3: 'Second'};
        double start = 0;
        double across = 160;
        final StandInEngine engine = StandInEngine(
          (String method, Map<String, Object?> request) => null,
          tools: (String tool, Map<String, Object?> arguments) =>
              switch (tool) {
                EngineTools.commandRun => noJobs,
                EngineTools.history => history.listing,
                EngineTools.getState => stateAnswer(
                  active: openComp,
                  projectEpoch: history.projectEpoch,
                ),
                EngineTools.getProject => projectAnswer(
                  projectEpoch: history.projectEpoch,
                  layerCount: texts.length,
                ),
                EngineTools.getComp => <String, Object?>{
                  ...compAnswer(textNames: <String>[], width: width),
                  'layers': <Object?>[
                    for (final int id in texts.keys)
                      <String, Object?>{
                        ...listedLayer(name: 'Layer $id', id: id, type: 'Text'),
                        'start': start,
                      },
                  ],
                },
                EngineTools.getLayer => layerAnswer(
                  layer: layerRead(arguments, texts.keys),
                  name: 'Layer ${layerRead(arguments, texts.keys)}',
                  across: across,
                  text: texts[layerRead(arguments, texts.keys)],
                ),
                _ => null,
              },
        );
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        await show(tester, session);

        final List<String> built = builtFields();
        // A round that found nothing different, then another width of the composition, a step of the
        // history, every layer moved in time, and something else of every layer's own tree.
        for (final void Function() change in <void Function()>[
          () {},
          () => width = 640,
          () => history.edit('Move Layer'),
          () => start = 1,
          () => across = 200,
        ]) {
          change();
          await round(tester, session);
          await settle(tester);
        }
        expect(built, isEmpty);

        texts[3] = 'Late news';
        await round(tester, session);
        await settle(tester);
        expect(built, isNotEmpty);
        expect(built.toSet(), <String>{'Layer 3'});
        expect(shownIn(tester, fieldOf(3)), 'Late news');
        await session.document.dispose();
      },
    );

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
        await drawUntil(
          tester,
          () => sentOf(engine, EngineCommandIds.layerNewText).isNotEmpty,
        );
        addHeld = null;

        // The pane is now given another document, and the add owed the first one answers
        // after the move, refused: that refusal is the first document's news, and this
        // pane has none of it to tell.
        final ProjectSession other = (await tester.runAsync(
          () => sessionOver(newsEngine()),
        ))!;
        await show(tester, other);
        // A refusal of the test's own, in words no engine gives, so that what is told of it is
        // told of this one alone.
        held.completeError(
          const CommandFailedException(
            EngineCommandIds.layerNewText,
            'not while you are away',
            message: 'not while you are away',
          ),
        );
        await round(tester, session);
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
    // What the history asks of the engine — the undo, the redo, and the jump to a step — is an
    // edit of the project like every other, and is made with its turn: a jump taken between a
    // write's reading and the write itself could take back what the write read, and the write
    // would then land on whatever else holds the place it read. So while another edit has the
    // turn, the history is shown disabled, an ask that reaches it sends the engine nothing and
    // says why, and each sends its own call when it is asked again once the turn is free.
    group('the history asked while another edit has the project\'s turn', () {
      /// The press of the bar's button of [icon], as it stands built.
      VoidCallback buttonAsked(WidgetTester tester, IconData icon) => tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, icon))
          .onPressed!;

      /// What the row of the history called [label] does when tapped, or `null` where it can
      /// go nowhere.
      VoidCallback? rowAsked(WidgetTester tester, String label) =>
          tester.widget<ListTile>(find.widgetWithText(ListTile, label)).onTap;

      /// The pane of text and the history of the same project, which share its turn, with the
      /// bar's undo and redo under them; with [withTimeline], the timeline of the composition
      /// among them, as the workspace lays the parts out.
      Future<void> showBesideTheHistory(
        WidgetTester tester,
        ProjectSession session, {
        bool withTimeline = false,
      }) async {
        tester.view
          ..physicalSize = const Size(1000, 2400)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: <Widget>[
                  HistoryButtons(session: session),
                  if (withTimeline)
                    Expanded(
                      flex: 2,
                      child: TimelinePane(
                        document: session.document,
                        edits: session.edits,
                      ),
                    ),
                  Expanded(
                    flex: 3,
                    child: TextPane(session: session, part: textPart),
                  ),
                  Expanded(flex: 2, child: HistoryPane(session: session)),
                ],
              ),
            ),
          ),
        );
        await settle(tester);
      }

      testWidgets(
        'the undo, the redo and a row of the history asked between a text\'s reading '
        'and its write send the engine nothing, are shown disabled, say why, and send their '
        'calls when asked again once the write has settled',
        (WidgetTester tester) async {
          final StandInEngine engine = newsEngine();
          final ProjectSession session = (await tester.runAsync(
            () => sessionOver(engine),
          ))!;
          await showBesideTheHistory(tester, session);

          // The history can be asked, and what asking it is, is taken as it stands built.
          expect(mayPress(tester, find.byIcon(Icons.undo)), isTrue);
          expect(mayPress(tester, find.byIcon(Icons.redo)), isTrue);
          expect(rowAsked(tester, 'Original'), isNotNull);
          final VoidCallback undoAsked = buttonAsked(tester, Icons.undo);
          final VoidCallback redoAsked = buttonAsked(tester, Icons.redo);
          final VoidCallback rowTap = rowAsked(tester, 'Original')!;

          // The field was read with its row; its write goes, and the turn with it, and has
          // not answered while it is held.
          final Completer<Object?> write = Completer<Object?>();
          writeHeld = write.future;
          await tester.enterText(fieldOf(textLayer), 'On hold');
          await tester.pump();
          leaveTheField(tester);
          await drawUntil(
            tester,
            () => sentOf(engine, EngineCommandIds.layerSetText).isNotEmpty,
          );
          expect(
            session.edits.value,
            isFalse,
            reason: 'the write has the turn',
          );

          // The history is read as disabled meanwhile, and every ask of it sends the engine
          // nothing and says why: what it would take back is what the write is about to change.
          expect(mayPress(tester, find.byIcon(Icons.undo)), isFalse);
          expect(mayPress(tester, find.byIcon(Icons.redo)), isFalse);
          expect(
            rowAsked(tester, 'Original'),
            isNull,
            reason: 'the row goes nowhere',
          );
          for (final VoidCallback asked in <VoidCallback>[
            undoAsked,
            redoAsked,
            rowTap,
          ]) {
            asked();
            await tester.pump();
            await tester.pump();
            expect(
              find.text(anotherEdit),
              findsWidgets,
              reason: 'the ask says why it came to nothing',
            );
          }
          expect(sentOf(engine, EngineCommandIds.editUndo), isEmpty);
          expect(sentOf(engine, EngineCommandIds.editRedo), isEmpty);
          expect(sentOf(engine, EngineCommandIds.editHistoryGoto), isEmpty);

          // Once the write has settled the history is free to ask again, and each of the
          // three sends its own call when it is asked.
          write.complete();
          await settle(tester);
          expect(
            session.edits.value,
            isTrue,
            reason: 'the write gave the turn back',
          );
          expect(shownIn(tester, fieldOf(textLayer)), 'On hold');
          expect(mayPress(tester, find.byIcon(Icons.undo)), isTrue);

          await tapIt(tester, find.widgetWithIcon(IconButton, Icons.undo));
          await settle(tester);
          expect(sentOf(engine, EngineCommandIds.editUndo), hasLength(1));
          await tapIt(tester, find.widgetWithIcon(IconButton, Icons.redo));
          await settle(tester);
          expect(sentOf(engine, EngineCommandIds.editRedo), hasLength(1));
          await tapIt(tester, find.widgetWithText(ListTile, 'Original'));
          await settle(tester);
          expect(
            sentOf(engine, EngineCommandIds.editHistoryGoto),
            hasLength(1),
          );
          await session.document.dispose();
        },
      );

      testWidgets(
        'the same three asked while a drag of the timeline has the project\'s turn send '
        'nothing, say why, and send their calls once the drag has settled',
        (WidgetTester tester) async {
          final StandInEngine engine = newsEngine();
          final ProjectSession session = (await tester.runAsync(
            () => sessionOver(engine),
          ))!;
          await showBesideTheHistory(tester, session, withTimeline: true);
          expect(mayPress(tester, find.byIcon(Icons.undo)), isTrue);
          expect(rowAsked(tester, 'Original'), isNotNull);
          final VoidCallback undoAsked = buttonAsked(tester, Icons.undo);
          final VoidCallback redoAsked = buttonAsked(tester, Icons.redo);
          final VoidCallback rowTap = rowAsked(tester, 'Original')!;

          final TestGesture finger = await holdADrag(tester, session);
          expect(mayPress(tester, find.byIcon(Icons.undo)), isFalse);
          expect(mayPress(tester, find.byIcon(Icons.redo)), isFalse);
          expect(rowAsked(tester, 'Original'), isNull);
          for (final VoidCallback asked in <VoidCallback>[
            undoAsked,
            redoAsked,
            rowTap,
          ]) {
            asked();
            await tester.pump();
            await tester.pump();
            expect(find.text(anotherEdit), findsWidgets);
          }
          expect(sentOf(engine, EngineCommandIds.editUndo), isEmpty);
          expect(sentOf(engine, EngineCommandIds.editRedo), isEmpty);
          expect(sentOf(engine, EngineCommandIds.editHistoryGoto), isEmpty);

          await letTheDragGo(tester, session, finger);
          expect(mayPress(tester, find.byIcon(Icons.undo)), isTrue);
          await tapIt(tester, find.widgetWithIcon(IconButton, Icons.undo));
          await settle(tester);
          expect(sentOf(engine, EngineCommandIds.editUndo), hasLength(1));
          await session.document.dispose();
        },
      );
    });
    // The whole screen now, not the pane alone: leaving the project asks the text pane to
    // finish what the person was typing before it asks the project anything.

    /// The workspace screen of a made project whose document runs on [engine], with the
    /// pane of text come to the front.
    Future<void> onTheScreen(WidgetTester tester, StandInEngine engine) async {
      final ProjectFolder folder = (await tester.runAsync(
        () => store.create('Words'),
      ))!;
      await tester.pumpWidget(
        EditorScope(
          environment: EditorEnvironment(
            store: store,
            startDocument: () async => EffectsDocument(engine),
          ),
          child: MaterialApp(home: WorkspaceScreen(folder: folder)),
        ),
      );
      await drawUntil(
        tester,
        () => find.widgetWithText(Tab, 'Text').evaluate().isNotEmpty,
      );
      await tester.tap(find.widgetWithText(Tab, 'Text'));
      await settle(tester);
      await drawUntil(tester, () => fieldOf(textLayer).evaluate().isNotEmpty);
    }

    testWidgets('a draft that was not finished is written before the project '
        'is asked what it owes, and the leave then asks to save', (
      WidgetTester tester,
    ) async {
      final StandInEngine engine = newsEngine();
      goneWhenWritten = true;
      await onTheScreen(tester, engine);
      await tester.tap(fieldOf(textLayer));
      await tester.enterText(fieldOf(textLayer), 'Half writ');
      await tester.pump();
      expect(shownIn(tester, fieldOf(textLayer)), 'Half writ');
      await tester.binding.handlePopRoute();
      // The ask to save stands only where the engine calls the project changed, and this
      // one says so only once the draft has been written and carried the project away:
      // the dialog's coming is the proof that the part finished before the asking.
      await drawUntil(
        tester,
        () => find.text('Unsaved changes').evaluate().isNotEmpty,
      );
      final List<String> writes = sentOf(engine, EngineCommandIds.layerSetText);
      expect(writes, hasLength(1));
      // The write names the layer its own field stands under: the draft could have
      // been sent to no other layer than this field's.
      expect(writes.single, contains('Half writ'));
      expect(
        paramsOf(engine, EngineCommandIds.layerSetText).single,
        containsPair(
          LayerSetTextKeys.layer,
          ItemReference.id(textLayer).toJson(),
        ),
      );
      // The dirty query — the reading of the project that answered it changed, the one
      // that opened the dialog — stands recorded apart from the write, in the line
      // order the engine was sent: the write came before it. A write sent after that
      // query would be found after it here, and this line would name it.
      final List<String> asked = List<String>.of(engine.sent);
      expect(
        asked.lastIndexWhere(
          (String line) => line.contains(EngineTools.getProject),
        ),
        greaterThan(
          asked.lastIndexWhere(
            (String line) => line.startsWith(
              'exec {"command":"${EngineCommandIds.layerSetText}"',
            ),
          ),
        ),
        reason: 'a write of the draft reached the engine after the dirty query',
      );
      await tester.tap(find.text('Discard'));
      await drawUntil(
        tester,
        () => find.byType(WorkspaceScreen).evaluate().isEmpty,
      );
    });

    testWidgets('a draft the engine refuses to take keeps the person in the '
        'project, in the words the engine gave', (WidgetTester tester) async {
      final StandInEngine engine = newsEngine();
      await onTheScreen(tester, engine);
      refusedWrite = InvalidParamsException(
        'invalid parameters for `layer.setText`: not now',
        message: 'layer.setText: the layer will not take it now',
      );
      await tester.tap(fieldOf(textLayer));
      await tester.enterText(fieldOf(textLayer), 'Not writ');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await drawUntil(
        tester,
        () => find
            .textContaining('the layer will not take it now')
            .evaluate()
            .isNotEmpty,
      );
      // The refusal stopped the leaving: nothing was asked of the project, and the
      // person stands in it yet, the engine's own words shown beside the field.
      expect(find.byType(WorkspaceScreen), findsOneWidget);
      expect(find.text('Unsaved changes'), findsNothing);
    });

    testWidgets('a draft held while another edit has the project\'s turn '
        'stays the draft it is, and keeps the person in the project', (
      WidgetTester tester,
    ) async {
      final StandInEngine engine = newsEngine();
      await onTheScreen(tester, engine);
      final ProjectSession screen = tester
          .widget<TextPane>(find.byType(TextPane))
          .session;
      final EditHold turn = screen.edits.take()!;
      await tester.tap(fieldOf(textLayer));
      await tester.enterText(fieldOf(textLayer), 'Not yet');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await drawUntil(
        tester,
        () => find.text(anotherEdit).evaluate().isNotEmpty,
      );
      // The field keeps what was typed, with the reason beside it, and nobody left.
      expect(shownIn(tester, fieldOf(textLayer)), 'Not yet');
      expect(find.byType(WorkspaceScreen), findsOneWidget);
      expect(find.text('Unsaved changes'), findsNothing);
      expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);
      turn.giveBack();
      // The next back asks the field again, and now it finishes and the leave goes on.
      goneWhenWritten = true;
      await tester.binding.handlePopRoute();
      await drawUntil(
        tester,
        () => find.text('Unsaved changes').evaluate().isNotEmpty,
      );
      expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
      await tester.tap(find.text('Discard'));
      await drawUntil(
        tester,
        () => find.byType(WorkspaceScreen).evaluate().isEmpty,
      );
    });

    testWidgets('the workspace takes no typing while a leave is on its way: '
        'what is typed at a focused field while a write is held changes '
        'nothing, and once a refusal ends the leave the field takes typing '
        'again', (WidgetTester tester) async {
      textNames = <String>['First', 'Second'];
      final StandInEngine engine = newsEngine();
      final Completer<Object?> held = Completer<Object?>();
      writeHeld = held.future;
      await onTheScreen(tester, engine);
      final Finder later = fieldOf(3);
      await tester.tap(later);
      await tester.enterText(later, 'Later');
      final Finder earlier = fieldOf(2);
      // Leaving the later field starts its write, and that write stands held: a
      // leave asked now waits on it, and the earlier field stands under the
      // keyboard meanwhile, its own words untouched.
      await tester.tap(earlier);
      await drawUntil(
        tester,
        () => sentOf(engine, EngineCommandIds.layerSetText).isNotEmpty,
      );
      // The one write sent so far is the later field's, and it names the layer that
      // field stands under: no draft of this pane is ever sent to another layer.
      expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(1));
      expect(
        sentOf(engine, EngineCommandIds.layerSetText).single,
        contains('Later'),
      );
      expect(
        paramsOf(engine, EngineCommandIds.layerSetText).single,
        containsPair(LayerSetTextKeys.layer, ItemReference.id(3).toJson()),
        reason: 'the held write named no layer, or another field\'s',
      );
      await tester.binding.handlePopRoute();
      await tester.pump();
      // The leave is on its way and stands waiting on the held write. Whatever the
      // keyboard brings now is none of that leave's: the whole workspace takes no
      // typing until the leave has ended or been refused, so what the asking weighed
      // is all the person had to say and nothing arrives after it was weighed.
      try {
        await tester.enterText(earlier, 'Late draft');
      } on StateError {
        // The field has no keyboard standing at it to type into: the leave took the
        // focus out of the typing's reach, which is the same nothing typed.
      }
      expect(
        shownIn(tester, earlier),
        'Big news',
        reason:
            'typing during the leave changed the field the leave stands beside',
      );
      expect(
        sentOf(engine, EngineCommandIds.layerSetText),
        hasLength(1),
        reason: 'the typing of the leave made a write of its own',
      );
      expect(find.text('Unsaved changes'), findsNothing);
      // The held write is refused: the leave ends on that refusal, and what the
      // leave had asked of that field stands the person's draft, under the words.
      held.completeError(
        InvalidParamsException(
          'invalid parameters for `layer.setText`: not now',
          message: 'layer.setText: the layer will not take it now',
        ),
      );
      await drawUntil(
        tester,
        () => find
            .textContaining('the layer will not take it now')
            .evaluate()
            .isNotEmpty,
      );
      expect(find.byType(WorkspaceScreen), findsOneWidget);
      expect(find.text('Unsaved changes'), findsNothing);
      expect(
        shownIn(tester, later),
        'Later',
        reason: 'the refusal dropped the draft it was refused with',
      );
      // The leave has ended; the workspace takes typing again: what the refusal
      // left behind is the person's to go on with.
      await tester.enterText(later, 'Later still');
      await tester.pump();
      expect(shownIn(tester, later), 'Later still');
      expect(
        sentOf(engine, EngineCommandIds.layerSetText),
        hasLength(1),
        reason: 'typing after the refused leave wrote behind the person',
      );
    });

    testWidgets('a key that reaches a settled field after the leave has '
        'started its asking is refused at the field: the asking weighed all '
        'the person could still send, and the project closes on the read it '
        'weighed', (WidgetTester tester) async {
      final StandInEngine engine = newsEngine();
      await onTheScreen(tester, engine);
      final Finder settled = fieldOf(textLayer);
      await tester.tap(settled);
      await settle(tester);
      // The leave's read of the project stands held on its way, and so would
      // any write that somehow arrived after the asking had weighed: the
      // leave now stands between the asking and the closing.
      final Completer<Object?> readHeld = Completer<Object?>();
      final Completer<Object?> lateWrite = Completer<Object?>();
      projectHeld = readHeld.future;
      writeHeld = lateWrite.future;
      await tester.binding.handlePopRoute();
      // The first rebuild, which takes the workspace out of the keyboard's
      // reach, has not come. A key sent in this moment can be neither weighed
      // nor lost: the field refuses it at its source, so what arrives after
      // the weighing neither stands dropped over a closing project nor
      // writes from behind the read that weighed the drafts.
      tester.testTextInput.enterText('Big news late');
      await tester.idle();
      expect(
        shownIn(tester, settled),
        'Big news',
        reason: 'the leave closed the project beside a draft its asking never weighed',
      );
      readHeld.complete();
      await drawUntil(
        tester,
        () => find.byType(WorkspaceScreen).evaluate().isEmpty,
      );
      expect(
        find.text('Unsaved changes'),
        findsNothing,
        reason: 'nothing stood unwritten when the clean read was weighed',
      );
      expect(
        sentOf(engine, EngineCommandIds.layerSetText),
        isEmpty,
        reason: 'what arrived after the weighing wrote from under the read',
      );
      lateWrite.complete();
    });

    testWidgets('a leave refused by a pane standing behind the tabs brings '
        'that pane to the front, with the refusal\'s own words shown', (
      WidgetTester tester,
    ) async {
      final StandInEngine engine = newsEngine();
      await onTheScreen(tester, engine);
      final ProjectSession screen = tester
          .widget<TextPane>(find.byType(TextPane))
          .session;
      // Another edit holds the project's turn — a drag somewhere else has it — so
      // what the Text field holds cannot be written while it lasts.
      final EditHold turn = screen.edits.take()!;
      addTearDown(turn.giveBack);
      await tester.tap(fieldOf(textLayer));
      await tester.enterText(fieldOf(textLayer), 'Not yet');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await drawUntil(
        tester,
        () => find.text(anotherEdit).evaluate().isNotEmpty,
      );
      // The person goes to look at the timeline. The Text pane goes behind the
      // tabs, its draft and its refusal standing in it out of sight.
      await tester.tap(find.widgetWithText(Tab, 'Timeline'));
      await settle(tester);
      expect(find.text(anotherEdit), findsNothing);
      // The next back is kept by the Text pane while it stands behind the tabs.
      // Nobody is left in a project on the strength of a refusal they cannot see:
      // the pane that kept the leave comes to the front, and what was typed and
      // the refusal's own words stand there to be seen.
      await tester.binding.handlePopRoute();
      await drawUntil(
        tester,
        () => find.text(anotherEdit).evaluate().isNotEmpty,
      );
      expect(find.byType(WorkspaceScreen), findsOneWidget);
      expect(find.text('Unsaved changes'), findsNothing);
      expect(
        shownIn(tester, fieldOf(textLayer)),
        'Not yet',
        reason: 'the kept draft stands somewhere offstage, not in front',
      );
      // Nothing of the draft reached the engine while the turn was held, on the way
      // to the front or after it: the pane moved, the write did not.
      expect(sentOf(engine, EngineCommandIds.layerSetText), isEmpty);
    });

    testWidgets('a refusal met by a leave keeps what was typed in its field, '
        'and the next back asks again and keeps the person', (
      WidgetTester tester,
    ) async {
      final StandInEngine engine = newsEngine();
      await onTheScreen(tester, engine);
      refusedWrite = InvalidParamsException(
        'invalid parameters for `layer.setText`: not now',
        message: 'layer.setText: the layer will not take it now',
      );
      await tester.tap(fieldOf(textLayer));
      await tester.enterText(fieldOf(textLayer), 'Not writ');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await drawUntil(
        tester,
        () => find
            .textContaining('the layer will not take it now')
            .evaluate()
            .isNotEmpty,
      );
      // The person stands in the project still — with what they typed standing
      // there too, the engine's words under it: a leave refused keeps the draft
      // it was refused, rather than erase the typing it came for.
      expect(find.byType(WorkspaceScreen), findsOneWidget);
      expect(find.text('Unsaved changes'), findsNothing);
      expect(shownIn(tester, fieldOf(textLayer)), 'Not writ');
      // The next back asks the field again; the engine refuses again; and the
      // person stands in the project still, the draft in its field both times.
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byType(WorkspaceScreen), findsOneWidget);
      expect(find.text('Unsaved changes'), findsNothing);
      expect(shownIn(tester, fieldOf(textLayer)), 'Not writ');
      expect(sentOf(engine, EngineCommandIds.layerSetText), hasLength(2));
    });
  });

  group('the templates of a project', () {
    late List<Map<String, Object?>> controls;
    late CraftException? openRefused;
    late CraftException? instanceRefused;
    late List<String> pathsOpened;

    /// What the engine keeps of a value it is given.
    late Object? Function(Object? written) keeps;

    /// What the engine took of each fill, in order.
    late List<String> writes;

    /// The history the stand-in engine keeps. An open makes [openSteps], a fill one step and an
    /// import one, as the engine's do.
    late StandInHistory history;
    const List<String> openSteps = <String>[
      'Import Template',
      'Duplicate',
      'Clear',
      'Add Footage to Comp',
    ];

    /// Where the project stands, in the answer of the project's own read.
    late String? projectPath;

    /// Answers held for a test to complete: an open awaiting its `template.open`, a reading
    /// of the controls its `essential.instance`, a fill its `essential.set`, an import its
    /// `file.import`.
    late Future<Object?>? openHeld;
    late Future<Object?>? readHeld;
    late Future<Object?>? fillHeld;
    late Future<Object?>? importHeld;

    /// What another part asks the engine behind the pane's open, before anything of it is read.
    late void Function() behindTheOpen;

    /// Words a round is refused its history and its project by, where a test makes one of
    /// those reads fail: what it stands for is the refusal of that one read, and nothing else.
    late String? historyRefused;
    late String? projectRefused;
    late bool dirty;

    /// Where a test makes the engine refuse the pointing of a media control at what imported:
    /// the import stands as a step of its own, and only the pointing is refused.
    late bool mediaSetRefused;

    /// The words a test makes the engine answer an import with, where it takes nothing of the
    /// file; `null` while it makes one item of it, as it does by default.
    late List<Object?>? importRefused;

    /// Whether the project's own reading lists the item the import made: what a test takes back
    /// from the engine's history says so, and a fill weighing a standing item reads it there.
    late bool mediaListed;

    /// Where a test makes the engine take the file it is given as a whole project, which it merges
    /// and makes no item of: the reads of the project from then on are answered once this
    /// completes, so a test sees what waits for them.
    late Future<Object?>? importMerges;

    /// The read of the project, held until this completes, where it is not `null`.
    late Future<Object?>? projectHeld;

    /// What the engine does as it is asked each command, or each method that is no command, before
    /// it answers it.
    late void Function(String command) whenAsked;

    /// What the project's own read answers now.
    Map<String, Object?> projectNow() => projectAnswer(
      projectEpoch: history.projectEpoch,
      path: projectPath,
      dirty: dirty,
      media: <Object?>[if (mediaListed) mediaItem()],
    );

    /// The text layers above the cards.
    late List<String> textNames;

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
      history = StandInHistory(<String>['Original']);
      projectPath = '/words/Words/project.ecproj';
      openHeld = null;
      readHeld = null;
      fillHeld = null;
      importHeld = null;
      behindTheOpen = () {};
      keeps = (Object? written) => written;
      historyRefused = null;
      projectRefused = null;
      mediaSetRefused = false;
      importRefused = null;
      mediaListed = false;
      importMerges = null;
      projectHeld = null;
      whenAsked = (String _) {};
      dirty = false;
      textNames = <String>[];
    });

    /// What the line of the history is called, up to the state the document is in.
    List<Object?> stepsNow() => <Object?>[
      for (final Object? state in history.listing['states']! as List<Object?>)
        if (state case {
          'line': true,
          'future': false,
          'label': final Object? label,
        })
          label,
    ];

    /// What the engine refuses [command] with, for [why], where it finds the parameters it was given
    /// wrong: its own words for it, thrown as the SDKs refuse the command in them
    /// ([recordedRefusal]).
    CraftException invalidFor(String command, String why) =>
        recordedRefusal(command, 'invalid parameters for `$command`: $why');

    /// An engine that opens a template at any path as composition 7, the instance's identity 8,
    /// answers the controls of [controls] of that instance alone, and takes every fill of it as
    /// [writes], the control then holding what it was given. The item an import makes is 5, and goes
    /// with the step that made it.
    StandInEngine cardEngine() => StandInEngine(
      (String method, Map<String, Object?> request) {
        final (String command, SentParams params) = (
          asked(method, request),
          given(method, request),
        );
        whenAsked(command);
        // The engine's own door of a template, which is no command of the facade.
        if (command == 'template.open') {
          pathsOpened.add(request['template']! as String);
          if (openRefused case final CraftException denied) throw denied;
          Object? took([Object? _]) {
            openSteps.forEach(history.edit);
            behindTheOpen();
            return <String, Object?>{'comp': 7, 'instance': 8};
          }

          // The steps an open makes stand once the open is answered: none while it waits.
          return openHeld?.then(took) ?? took();
        }
        if (history.command(command, params) case final Object answered) {
          return answered;
        }
        // A control is read and set on the instance named by its identity, 8: a call that names
        // none is read on the selected layer, as the text layer of another, which holds none.
        final Object? instance = switch (command) {
          EngineCommandIds.essentialInstance =>
            params[EssentialInstanceKeys.instance],
          EngineCommandIds.essentialSet => params[EssentialSetKeys.instance],
          _ => null,
        };
        if ((command == EngineCommandIds.essentialInstance ||
                command == EngineCommandIds.essentialSet) &&
            plain(instance) != 8) {
          throw invalidFor(
            command,
            'the layer is not a precomp with Essential Properties',
          );
        }
        if (command == EngineCommandIds.essentialInstance) {
          Object? told([Object? _]) {
            if (instanceRefused case final CraftException denied) throw denied;
            return <String, Object?>{
              'controls': <Object?>[...controls],
            };
          }

          return readHeld?.then(told) ?? told();
        }
        if (command == EngineCommandIds.essentialSet) {
          // The control is named by a reference, as every such call names one: its plain
          // name is what the answers of controls go by.
          final Object? named = plain(params[EssentialSetKeys.control]);
          final Object? written = plain(
            params[EssentialSetKeys.value] ?? params[EssentialSetKeys.item],
          );
          // A fill held up takes what it takes when it ends, and answers nothing until then:
          // an answer held back that took nothing would let a test see a fill the engine
          // never made, and show a value the engine was never given.
          Object? took([Object? _]) {
            if (params[EssentialSetKeys.item] != null &&
                (mediaSetRefused || !stepsNow().contains('Import'))) {
              throw invalidFor(
                command,
                'replacement media must be footage with video',
              );
            }
            writes.add('$named $written');
            history.edit('Change Property');
            controls.firstWhere(
              (Map<String, Object?> c) => c['name'] == named,
            )['value'] = keeps(
              written,
            );
            return null;
          }

          return fillHeld?.then(took) ?? took();
        }
        if (command == EngineCommandIds.fileImport) {
          // The import commits its step, and the item it made joins what the project lists,
          // once it is answered: none while it waits.
          Object? took([Object? _]) {
            if (importRefused case final List<Object?> words) {
              return <String, Object?>{'items': <Object?>[], 'errors': words};
            }
            if (importMerges case final Future<Object?> merged) {
              history.edit('Import');
              projectHeld = merged;
              return <String, Object?>{
                'items': <Object?>[],
                'errors': <Object?>[],
                'projects': <Object?>['/elsewhere/Other.ecproj'],
              };
            }
            history.edit('Import');
            mediaListed = true;
            return <String, Object?>{
              'items': <Object?>[5],
              'errors': <Object?>[],
            };
          }

          return importHeld?.then(took) ?? took();
        }
        return null;
      },
      tools: (String tool, Map<String, Object?> arguments) => switch (tool) {
        EngineTools.commandRun => noJobs,
        EngineTools.history =>
          historyRefused != null
              ? throw StandInRefusal(historyRefused!)
              : history.listing,
        EngineTools.getState => stateAnswer(
          active: openComp,
          projectEpoch: history.projectEpoch,
        ),
        EngineTools.getProject => switch ((projectRefused, projectHeld)) {
          (final String words, _) => throw StandInRefusal(words),
          (null, final Future<Object?> held) => held.then((_) => projectNow()),
          (null, null) => projectNow(),
        },
        EngineTools.getComp => compAnswer(textNames: textNames),
        EngineTools.getLayer => layerAnswer(
          layer: layerRead(arguments, listedIds(textNames)),
          name: 'A text',
        ),
        _ => null,
      },
    );

    /// Opens the template at [path] by the pane's own field.
    Future<void> openByPath(WidgetTester tester, String path) async {
      await tester.enterText(pathField, path);
      await tester.pump();
      await tapIt(tester, find.text('Open by path'));
    }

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
      await openByPath(tester, path);
      await settle(tester);
      return (session, engine);
    }

    /// Types [text] in the field of the control [control].
    Future<void> type(WidgetTester tester, String control, String text) async {
      await tester.enterText(fieldNamed(control), text);
      await tester.pump();
    }

    /// Writes [text] in the field of the control [control], and waits for the card to have read it.
    Future<void> fill(WidgetTester tester, String control, String text) async {
      await type(tester, control, text);
      await tapIt(tester, find.byTooltip('Write it'));
      await settle(tester);
    }

    /// What is said under the field of the control [control], or `null` where nothing is.
    String? saidUnder(WidgetTester tester, String control) => tester
        .widget<RefusalSlot>(
          find.descendant(
            of: find.byKey(ValueKey<String>(control)),
            matching: find.byType(RefusalSlot),
          ),
        )
        .words;

    /// What was asked of the instance: each read of its controls and each fill, as they were sent.
    List<String> askedOfInstance(StandInEngine engine) => <String>[
      for (final String line in engine.sent)
        for (final String command in <String>[
          EngineCommandIds.essentialInstance,
          EngineCommandIds.essentialSet,
        ])
          if (line.startsWith('exec {"command":"$command"')) command,
    ];

    /// Holds that the open [name] is not offered, and why — where [why] is not given, that something
    /// may have been undone — and that nothing was asked of what it made beyond [before].
    void expectGone(
      StandInEngine engine,
      List<String> before, {
      String? why,
      String name = 'Birthday Card.ectemplate',
      String? also,
    }) {
      expect(find.byType(TemplateInstanceCard), findsNothing);
      expect(find.byType(ApplyField), findsNothing);
      final String said =
          why ?? 'something may have been undone, or the project replaced';
      final String line = also == null
          ? '$name: $said, so nothing here reads or fills it'
          : '$name: $said, so nothing here reads or fills it. $also';
      expect(find.text(line), findsOneWidget);
      expect(askedOfInstance(engine), before);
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
      // Each control in a row of its own, in the engine's order, and the two of one type each
      // saying so in its own row.
      const String noShape =
          'nothing here can fill it: the engine gives it the type shape';
      expect(cardRows(), <List<String>>[
        <String>['Headline (property)'],
        <String>['Accent Color (property)'],
        <String>['Steps (property)'],
        <String>['Photo (media)'],
        <String>['Warp (property)', noShape],
        <String>['Mystery (property)', noShape],
      ]);
      // What the engine answers each control holds is shown as it answers it.
      expect(find.text('#00ff00'), findsOneWidget);
      expect(find.text('nothing yet'), findsOneWidget);
      expect(find.text('twist'), findsOneWidget);
      await session.document.dispose();
    });

    testWidgets(
      'a colour is shown with its alpha, and one no digits write is shown as '
      'the engine answers it',
      (WidgetTester tester) async {
        controls = <Map<String, Object?>>[
          for (final (String name, List<Object?> value)
              in <(String, List<Object?>)>[
                ('Opaque', <Object?>[1.0, 0.41960784792900085, 0, 1]),
                ('Glass', <Object?>[0.0, 1.0, 0.0, 0.501960813999176]),
                ('Plain', <Object?>[0.0, 0.0, 1.0]),
                ('Bright', <Object?>[1.5, 0.0, 0.0, 1.0]),
                ('Short', <Object?>[1.0, 0.0]),
              ])
            controlAnswer(name: name, type: 'color', value: value),
        ];
        final (ProjectSession session, _) = await opened(tester);
        expect(shownIn(tester, fieldNamed('Opaque')), '#ff6b00');
        expect(shownIn(tester, fieldNamed('Glass')), '#00ff0080');
        expect(shownIn(tester, fieldNamed('Plain')), '#0000ff');
        expect(labelFor(tester, 'Bright'), null);
        expect(find.text('[1.5, 0.0, 0.0, 1.0]'), findsOneWidget);
        expect(labelFor(tester, 'Short'), null);
        await session.document.dispose();
      },
    );

    testWidgets(
      'a fill of a control is sent once, named as the engine names it, '
      'and the controls are read again to show what the engine holds',
      (WidgetTester tester) async {
        keeps = (Object? written) => '$written!';
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        await fill(tester, 'Headline', 'Happy birthday');

        expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(1));
        expect(
          paramsOf(engine, EngineCommandIds.essentialSet).single,
          allOf(
            containsPair(EssentialSetKeys.control, 'Headline'),
            containsPair(EssentialSetKeys.value, 'Happy birthday'),
          ),
        );
        expect(askedOfInstance(engine), <String>[
          EngineCommandIds.essentialInstance,
          EngineCommandIds.essentialSet,
          EngineCommandIds.essentialInstance,
        ]);
        expect(shownIn(tester, fieldNamed('Headline')), 'Happy birthday!');
        await session.document.dispose();
      },
    );

    testWidgets(
      'a fill sent to a layer that holds no instance is refused in the engine\'s words, '
      'and fills no control of the one the card was opened with',
      (WidgetTester tester) async {
        final (ProjectSession session, _) = await opened(tester);
        final Object? refusal = await tester.runAsync<Object?>(
          () => refused(
            () => session.document.engine.essential.set_(
              layer: textLayer,
              control: ItemReference.name('Headline'),
              value: 'Elsewhere',
              extra: <String, Object?>{EffectsEngine.compositionKey: openComp},
            ),
          ),
        );
        expect(
          refusal,
          recordedAs(
            EngineCommandIds.essentialSet,
            'invalid parameters for `essential.set`: the layer is not a '
            'precomp with Essential Properties',
          ),
        );
        expect(writes, isEmpty);
        await tapIt(tester, find.byTooltip('Read its controls'));
        await settle(tester);
        expect(shownIn(tester, fieldNamed('Headline')), 'Big news');
        await session.document.dispose();
      },
    );

    testWidgets(
      'what the engine keeps of a fill is what the field shows, though it is '
      'what the control held before',
      (WidgetTester tester) async {
        keeps = (Object? written) => '$written'.toLowerCase();
        controls.first['value'] = 'big news';
        final (ProjectSession session, _) = await opened(tester);
        await fill(tester, 'Headline', 'BIG NEWS');
        expect(writes, <String>['Headline BIG NEWS']);
        expect(shownIn(tester, fieldNamed('Headline')), 'big news');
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
      await type(tester, 'Headline', 'Big news\ndrops today, written');
      expect(
        shownIn(tester, fieldNamed('Headline')),
        'Big news\ndrops today, written',
      );
      await tapIt(tester, find.byTooltip('Write it'));
      await settle(tester);

      expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(1));
      expect(
        paramsOf(engine, EngineCommandIds.essentialSet).single,
        containsPair(EssentialSetKeys.value, 'Big news\ndrops today, written'),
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

        await fill(tester, 'Accent Color', '#ff000080');
        expect(
          paramsOf(engine, EngineCommandIds.essentialSet).single,
          containsPair(EssentialSetKeys.value, '#ff000080'),
        );

        await fill(tester, 'Steps', '9');
        expect(
          paramsOf(engine, EngineCommandIds.essentialSet).last,
          containsPair(EssentialSetKeys.value, 9),
        );

        // What is no number, and what JSON has none for, goes as it was written, for the engine to
        // answer in its own words.
        for (final String text in <String>[
          'nine',
          'NaN',
          'Infinity',
          '1e999',
        ]) {
          controls[2]['value'] = 3;
          await tapIt(tester, find.byTooltip('Read its controls'));
          await settle(tester);
          await fill(tester, 'Steps', text);
          expect(
            paramsOf(engine, EngineCommandIds.essentialSet).last,
            containsPair(EssentialSetKeys.value, text),
          );
        }
        await session.document.dispose();
      },
    );

    testWidgets('a media control is filled by the editor importing a copy of '
        'the file into the project first, and pointing the control at the item '
        'the engine made of it, and shows the item it answers it holds before '
        'and after', (WidgetTester tester) async {
      final (ProjectSession session, StandInEngine engine) = await opened(
        tester,
      );
      final File original = File('${root.path}/photo.png')
        ..writeAsBytesSync(<int>[1, 2, 3]);

      // What the engine answers a media control holds is the item it made of the file, which it
      // counts rather than spells: that count is what the field shows, beside the path it asks
      // to be given.
      expect(shownIn(tester, fieldNamed('Photo')), '162');
      await fill(tester, 'Photo', original.path);

      // The engine is given the file as the editor's own copy in the project's media folder.
      final File copy = File('${session.folder.mediaDirectory.path}/photo.png');
      expect(
        copy.existsSync(),
        isTrue,
        reason: 'the project keeps a copy of its own of what it imported',
      );
      expect(sentOf(engine, EngineCommandIds.fileImport), hasLength(1));
      expect(
        sentOf(engine, EngineCommandIds.fileImport).single,
        contains(copy.path),
      );
      expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(1));
      expect(
        paramsOf(engine, EngineCommandIds.essentialSet).single,
        containsPair(EssentialSetKeys.item, 5),
      );
      expect(shownIn(tester, fieldNamed('Photo')), '5');

      // What the control holds now is the copy the project keeps: the original can go.
      original.deleteSync();
      await tapIt(tester, find.byTooltip('Read its controls'));
      await settle(tester);
      expect(shownIn(tester, fieldNamed('Photo')), '5');
      await session.document.dispose();
    });

    testWidgets(
      'a whole project given to a media control is told as merged, with nothing set, '
      'and the fill keeps the turn until the document has read what the merge changed',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final File other = File('${root.path}/Other.ecproj')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        final Completer<Object?> mergeRead = Completer<Object?>();
        importMerges = mergeRead.future;
        await type(tester, 'Photo', other.path);
        checkOf(tester, const ValueKey<String>('Photo'))();
        await drawUntil(
          tester,
          () => sentOf(engine, EngineCommandIds.fileImport).isNotEmpty,
        );
        await tester.pump();
        expect(
          session.edits.value,
          isFalse,
          reason: 'what the merge changed is not read yet',
        );

        mergeRead.complete();
        await settle(tester);
        expect(session.edits.value, isTrue);
        expect(sentOf(engine, EngineCommandIds.essentialSet), isEmpty);
        expect(
          saidUnder(tester, 'Photo'),
          '${other.path} is a whole project: the engine merged it into this '
          'one, so it made nothing to put in the control.',
        );
        await session.document.dispose();
      },
    );

    testWidgets(
      'when a media file has imported and the control then refuses it, the '
      'refusal is told beside the import that stands in the project',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final File original = File('${root.path}/photo.png')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        mediaSetRefused = true;
        await fill(tester, 'Photo', original.path);
        expect(sentOf(engine, EngineCommandIds.fileImport), hasLength(1));
        expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(1));
        expect(
          find.textContaining('replacement media must be footage with video'),
          findsOneWidget,
          reason: 'the control says what it refused, in the engine\'s words',
        );
        expect(
          find.textContaining('imported in the project as a step of its own'),
          findsOneWidget,
          reason: 'what the import committed stands in the line too',
        );
        expect(
          File('${session.folder.mediaDirectory.path}/photo.png').existsSync(),
          isTrue,
          reason: 'the copy the standing import names stays with it',
        );
        expect(
          shownIn(tester, fieldNamed('Photo')),
          '162',
          reason: 'the field is left with what the engine holds',
        );
        await session.document.dispose();
      },
    );

    testWidgets(
      'an import the engine answers nothing of is told in its words, leaves '
      'no copy in the project, and gives the control nothing',
      (WidgetTester tester) async {
        importRefused = <Object?>['cannot read what was given'];
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final File original = File('${root.path}/photo.png')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        await fill(tester, 'Photo', original.path);
        expect(
          find.textContaining(
            'photo.png was not imported: cannot read what was given',
          ),
          findsOneWidget,
          reason: 'the engine\'s reasons are told as it wrote them',
        );
        expect(
          sentOf(engine, EngineCommandIds.essentialSet),
          isEmpty,
          reason:
              'nothing was made of the file, so the control was given nothing',
        );
        expect(
          File('${session.folder.mediaDirectory.path}/photo.png').existsSync(),
          isFalse,
          reason: 'a file the engine made nothing of is not kept',
        );
        expect(shownIn(tester, fieldNamed('Photo')), '162');
        await session.document.dispose();
      },
    );

    testWidgets(
      'the item an import made is set again without importing twice while '
      'the project lists it, and a finished fill lets it go again',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final File original = File('${root.path}/photo.png')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        mediaSetRefused = true;
        await fill(tester, 'Photo', original.path);
        expect(sentOf(engine, EngineCommandIds.fileImport), hasLength(1));
        expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(1));

        // The item the import made still stands in the project: the second try is the set alone.
        mediaSetRefused = false;
        await fill(tester, 'Photo', original.path);
        expect(
          sentOf(engine, EngineCommandIds.fileImport),
          hasLength(1),
          reason: 'what stands is set to, not imported again',
        );
        expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(2));
        expect(shownIn(tester, fieldNamed('Photo')), '5');

        // The fill that ended lets the standing item go: this file starts at its import again.
        await fill(tester, 'Photo', original.path);
        expect(sentOf(engine, EngineCommandIds.fileImport), hasLength(2));
        await session.document.dispose();
      },
    );

    testWidgets(
      'an item the project no longer lists is set no more: the same file is '
      'imported afresh, and another path starts afresh whatever stood',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final File photo = File('${root.path}/photo.png')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        final File other = File('${root.path}/other.png')
          ..writeAsBytesSync(<int>[4, 5]);
        mediaSetRefused = true;
        await fill(tester, 'Photo', photo.path);
        expect(sentOf(engine, EngineCommandIds.fileImport), hasLength(1));

        // The engine stopped listing the item it made — the import it stood for is gone — and a
        // fill weighing the standing item reads the project and finds it gone there.
        mediaListed = false;
        await round(tester, session);
        await fill(tester, 'Photo', photo.path);
        expect(
          sentOf(engine, EngineCommandIds.fileImport),
          hasLength(2),
          reason: 'a gone item is named no more: the file is imported afresh',
        );

        // The other path starts where it stands, whatever path the standing item was for.
        await fill(tester, 'Photo', other.path);
        expect(sentOf(engine, EngineCommandIds.fileImport), hasLength(3));
        await session.document.dispose();
      },
    );

    /// The whole screen — with a back to press — holding the template at [path] opened
    /// on its text pane.
    Future<(ProjectFolder, StandInEngine)> openedOnScreen(
      WidgetTester tester, {
      String path = '/cards/Birthday Card.ectemplate',
    }) async {
      final StandInEngine engine = cardEngine();
      final ProjectFolder folder = (await tester.runAsync(
        () => store.create('Cards'),
      ))!;
      await tester.pumpWidget(
        EditorScope(
          environment: EditorEnvironment(
            store: store,
            startDocument: () async => EffectsDocument(engine),
          ),
          child: MaterialApp(home: WorkspaceScreen(folder: folder)),
        ),
      );
      await drawUntil(
        tester,
        () => find.widgetWithText(Tab, 'Text').evaluate().isNotEmpty,
      );
      await tester.tap(find.widgetWithText(Tab, 'Text'));
      await settle(tester);
      await openByPath(tester, path);
      await settle(tester);
      return (folder, engine);
    }

    /// Whether the project's media folder holds nothing at all.
    bool mediaUnwritten(ProjectFolder folder) =>
        !folder.mediaDirectory.existsSync() ||
        folder.mediaDirectory.listSync().isEmpty;

    testWidgets('back on a control that takes a file writes nothing of it: the copy and the '
        'import wait for the person, and the field asks them to write the path or let '
        'it go', (WidgetTester tester) async {
      final (ProjectFolder folder, StandInEngine engine) = await openedOnScreen(
        tester,
      );
      // Where a leaving did write the pick, this is the refusal it would meet: the
      // engine takes the file but the control will not hold it — and a copy made by
      // the leaving would stand in the project whatever the person then answered.
      mediaSetRefused = true;
      final File original = File('${root.path}/photo.png')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      await type(tester, 'Photo', original.path);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byType(WorkspaceScreen), findsOneWidget);
      expect(
        saidUnder(tester, 'Photo'),
        unwrittenFileWords,
        reason:
            'the person is asked, as for any draft, to write it or let it go',
      );
      expect(
        sentOf(engine, EngineCommandIds.fileImport),
        isEmpty,
        reason:
            'the leaving copied nothing and asked the engine to import nothing',
      );
      expect(
        sentOf(engine, EngineCommandIds.essentialSet),
        isEmpty,
        reason: 'the leaving set nothing the control would refuse',
      );
      expect(
        mediaUnwritten(folder),
        isTrue,
        reason: 'nothing stands in the project to be left behind',
      );
      expect(
        shownIn(tester, fieldNamed('Photo')),
        original.path,
        reason: 'what was typed stands as the person typed it',
      );
      // Letting the path go is typing it back, as for any draft. The next back then
      // finds the field finished, and the project — to which nothing has been told
      // of the file — lets the person go.
      await type(tester, 'Photo', '162');
      await tester.binding.handlePopRoute();
      await drawUntil(
        tester,
        () => find.byType(WorkspaceScreen).evaluate().isEmpty,
      );
      expect(sentOf(engine, EngineCommandIds.fileImport), isEmpty);
      expect(mediaUnwritten(folder), isTrue);
    });

    testWidgets('a layout switch that hides the pane a file draft was typed '
        'in copies nothing and imports nothing: the draft stands where it was '
        'typed, for the person to write or let go', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (ProjectFolder folder, StandInEngine engine) = await openedOnScreen(
        tester,
      );
      final File original = File('${root.path}/photo.png')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      await type(tester, 'Photo', original.path);
      // The workspace turns itself narrow: the pane with the draft goes behind
      // a tab. The field keeps the focus it holds — an excluded pane takes
      // focus away from no one, it only lets none in — and no finish runs: the
      // person left nothing. Nothing may be copied into the project, nothing
      // asked of the engine, and the draft stands for when the pane is next
      // looked at.
      tester.view.physicalSize = const Size(820, 1180);
      await tester.pump(const Duration(milliseconds: 20));
      await settle(tester);
      expect(
        sentOf(engine, EngineCommandIds.fileImport),
        isEmpty,
        reason: 'the switch imported the person\'s file from behind them',
      );
      expect(
        mediaUnwritten(folder),
        isTrue,
        reason: 'the switch copied the file into the project from behind them',
      );
      // What the hidden field still shows says the switch started no write: a
      // write of the draft takes the 'Write it' affordance off the field from
      // its first moment, and the draft stands or goes with it.
      TextField? typed;
      IconButton? writeIt;
      void lookAt(Element element) {
        if (typed != null && writeIt != null) return;
        switch (element.widget) {
          case final TextField field:
            typed ??= field;
          case final IconButton button when button.tooltip == 'Write it':
            writeIt = button;
        }
        element.visitChildren(lookAt);
      }

      lookAt(
        tester.element(
          find.byKey(const ValueKey<String>('Photo'), skipOffstage: false),
        ),
      );
      expect(
        writeIt,
        isNotNull,
        reason: 'the switch began to write the draft the person never left',
      );
      expect(
        typed!.controller!.text,
        original.path,
        reason: 'the switch that hid the pane took the draft off the person',
      );
    });

    testWidgets('what the leaving left unwritten the person can write, and a back after that '
        'asks nothing of the file again', (WidgetTester tester) async {
      final (ProjectFolder folder, StandInEngine engine) = await openedOnScreen(
        tester,
      );
      final File original = File('${root.path}/photo.png')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      await type(tester, 'Photo', original.path);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(
        sentOf(engine, EngineCommandIds.fileImport),
        isEmpty,
        reason: 'the leaving asked the engine for nothing',
      );
      // The person writes it themselves: the file is copied into the project, the
      // engine imports the copy, and the control holds the item it made of it.
      await tapIt(tester, find.byTooltip('Write it'));
      await settle(tester);
      expect(sentOf(engine, EngineCommandIds.fileImport), hasLength(1));
      expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(1));
      expect(shownIn(tester, fieldNamed('Photo')), '5');
      expect(
        File('${folder.mediaDirectory.path}/photo.png').existsSync(),
        isTrue,
        reason: 'the project keeps a copy of its own of what it imported',
      );
      // The back after that finds the field finished: what the person wrote stands
      // written, and the leaving neither imports nor sets it a second time.
      await tester.binding.handlePopRoute();
      await drawUntil(
        tester,
        () => find.byType(WorkspaceScreen).evaluate().isEmpty,
      );
      expect(
        sentOf(engine, EngineCommandIds.fileImport),
        hasLength(1),
        reason: 'the import stands from the person\'s own write, asked once',
      );
      expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(1));
    });

    testWidgets(
      'back on a whole project standing in the field asks the engine for nothing, '
      'and no copies pile however often back is pressed',
      (WidgetTester tester) async {
        final (ProjectFolder folder, StandInEngine engine) =
            await openedOnScreen(tester);
        final File other = File('${root.path}/Other.ecproj')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        await type(tester, 'Photo', other.path);
        // The engine answers this file as a whole project it merges, which is no item
        // for the control. A leaving that asked the engine would hear that refusal
        // again at every back, submitting the merge again and piling a copy each time.
        // This one never reaches the engine at all.
        for (int backs = 1; backs <= 3; backs++) {
          await tester.binding.handlePopRoute();
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(
            sentOf(engine, EngineCommandIds.fileImport),
            isEmpty,
            reason: 'back number $backs asked the engine to import nothing',
          );
          expect(
            mediaUnwritten(folder),
            isTrue,
            reason: 'back number $backs copied nothing to pile up',
          );
          expect(find.byType(WorkspaceScreen), findsOneWidget);
        }
        expect(
          saidUnder(tester, 'Photo'),
          unwrittenFileWords,
          reason:
              'what is said under the field is the asking, not a merge refusal',
        );
        // Letting the path go ends it: the project, told nothing of the whole project
        // standing in the field, lets the person go.
        await type(tester, 'Photo', '162');
        await tester.binding.handlePopRoute();
        await drawUntil(
          tester,
          () => find.byType(WorkspaceScreen).evaluate().isEmpty,
        );
        expect(sentOf(engine, EngineCommandIds.fileImport), isEmpty);
      },
    );

    testWidgets(
      'the path written is given to the engine exactly as it stands, '
      'and what it refuses the open with is told in its words, with the cards '
      'and what is typed in them where they were',
      (WidgetTester tester) async {
        final (ProjectSession session, _) = await opened(
          tester,
          path: '/nowhere/else.ectemplate',
        );
        expect(pathsOpened, <String>['/nowhere/else.ectemplate']);

        // What the engine is given is what was written, with nothing taken off it:
        // spaces end a name as much as any other character, and whether a path that
        // stands is the engine's to answer.
        await openByPath(tester, '/nowhere/ends in space.ectemplate ');
        await settle(tester);
        expect(pathsOpened.last, '/nowhere/ends in space.ectemplate ');

        final Object headline = tester.element(fieldNamed('Headline').first);
        openRefused = IoException(
          'no such file /gone.ectemplate',
          message: 'template.open: no such file /gone.ectemplate',
        );
        await openByPath(tester, '/gone.ectemplate');
        await settle(tester);
        expect(
          find.textContaining('no such file /gone.ectemplate'),
          findsOneWidget,
        );
        // The cards of the opens before it are all that is shown: nothing new came in.
        expect(pathsOpened, hasLength(3));
        expect(find.byType(TemplateInstanceCard), findsNWidgets(2));
        expect(tester.element(fieldNamed('Headline').first), same(headline));
        await session.document.dispose();
      },
    );

    testWidgets('an instance the engine no longer holds is shown gone, in the '
        'words the engine answers it gone with', (WidgetTester tester) async {
      final (ProjectSession session, StandInEngine engine) = await opened(
        tester,
      );
      expect(fieldNamed('Headline'), findsOneWidget);

      instanceRefused = NotFoundException(
        'no composition 7',
        message: 'essential.instance: no composition 7',
      );
      await tapIt(tester, find.byTooltip('Read its controls'));
      await settle(tester);
      expectGone(engine, <String>[
        EngineCommandIds.essentialInstance,
        EngineCommandIds.essentialInstance,
      ], why: 'essential.instance: no composition 7');
      await session.document.dispose();
    });

    testWidgets(
      'a read of the controls that fails leaves the controls the card '
      'last answered where they were, and what was written in them',
      (WidgetTester tester) async {
        final (ProjectSession session, _) = await opened(tester);
        final Object headline = tester.element(fieldNamed('Headline'));

        // The engine takes the fill, and refuses the read after it with nothing of the instance said:
        // what the card last answered stands where it was, with what was written in it, and the
        // refusal is told beside it rather than in the place of any of it.
        instanceRefused = CommandFailedException(
          'essential.instance',
          'the engine is busy',
          message: 'essential.instance: the engine is busy',
        );
        await fill(tester, 'Headline', 'Written, not read');
        expect(writes, <String>['Headline Written, not read']);
        expect(find.textContaining('the engine is busy'), findsOneWidget);
        expect(tester.element(fieldNamed('Headline')), same(headline));
        expect(shownIn(tester, fieldNamed('Headline')), 'Written, not read');

        // The read answering again changes nothing of where anything stands, either.
        instanceRefused = null;
        await tapIt(tester, find.byTooltip('Read its controls'));
        await settle(tester);
        expect(find.textContaining('the engine is busy'), findsNothing);
        expect(tester.element(fieldNamed('Headline')), same(headline));
        expect(shownIn(tester, fieldNamed('Headline')), 'Written, not read');
        await session.document.dispose();
      },
    );

    testWidgets(
      'a card stays through every edit of the project, at the limit of the '
      'steps the engine keeps too, and is filled',
      (WidgetTester tester) async {
        for (int step = 2; step < StandInHistory.levels; step++) {
          history.edit('Step $step');
        }
        final (ProjectSession session, _) = await opened(tester);
        expect(
          history.listing['states'],
          hasLength(StandInHistory.levels + 1),
          reason: 'the open made more steps than the engine had room for',
        );
        for (int edit = 0; edit < 2 * StandInHistory.levels; edit++) {
          history.edit('Step of another part');
          dirty = edit.isEven;
          await round(tester, session);
        }
        await fill(tester, 'Headline', 'Filled');
        await fill(tester, 'Steps', '4');
        expect(writes, <String>['Headline Filled', 'Steps 4']);
        expect(find.byType(TemplateInstanceCard), findsOneWidget);
        await session.document.dispose();
      },
    );

    for (final (String what, void Function() calls)
        in <(String, void Function())>[
          ('an undo, of the card\'s own last fill too', () => history.undo()),
          (
            'an undo past its open',
            () {
              while (stepsNow().length > 1) {
                history.undo();
              }
            },
          ),
          (
            'an undo, and the very step made again',
            () {
              final String label = history.undo();
              history.edit(label);
            },
          ),
          (
            'an undo past its open, and the very steps made again',
            () {
              while (stepsNow().length > 1) {
                history.undo();
              }
              openSteps.forEach(history.edit);
            },
          ),
          ('a jump back', () => history.goTo(0)),
          (
            'another project at the same path',
            () {
              history.startedAnew();
            },
          ),
          (
            'another project at the same path, with steps of its own',
            () {
              history.startedAnew();
              for (int step = 0; step < 9; step++) {
                history.edit('New Text Layer');
              }
            },
          ),
          (
            'a project at another path',
            () {
              projectPath = '/elsewhere/Another/project.ecproj';
            },
          ),
        ]) {
      testWidgets(
        '$what lets a card go for good, and nothing more is asked of its '
        'instance',
        (WidgetTester tester) async {
          final (ProjectSession session, StandInEngine engine) = await opened(
            tester,
          );
          await fill(tester, 'Headline', 'Filled');
          await type(tester, 'Headline', 'Typed, not written');
          final List<String> before = askedOfInstance(engine);

          calls();
          await round(tester, session);
          await settle(tester);
          expectGone(engine, before);
          expect(writes, <String>['Headline Filled']);

          // Nothing brings it back: not the redo to the very state it stood in, nor another edit.
          while (history.canRedo) {
            history.redo();
          }
          projectPath = '/words/Words/project.ecproj';
          await round(tester, session);
          history.edit('New Solid');
          await round(tester, session);
          await settle(tester);
          expectGone(engine, before);
          await session.document.dispose();
        },
      );
    }

    testWidgets(
      'a jump to another branch lets a card go, where that branch has an open '
      'of its own with the same ids and as many states',
      (WidgetTester tester) async {
        // The same template was opened before, filled, and taken back: the engine gives the second open
        // the ids of the first.
        openSteps.forEach(history.edit);
        history
          ..edit('Change Property')
          ..goTo(0);
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final List<String> before = askedOfInstance(engine);
        final HistoryState shown = session.document.history.value!;

        await tester.runAsync(() => session.document.goTo(shown.steps.last));
        await round(tester, session);
        final HistoryState now = session.document.history.value!;
        expect(now.branches, shown.branches);
        expect(now.steps, hasLength(shown.steps.length));
        expect(now.steps[shown.current].label, shown.currentStep.label);
        expect(now.canRedo, isFalse);
        await settle(tester);
        expectGone(engine, before);
        await session.document.dispose();
      },
    );

    for (final (String which, String tool, void Function(String?) refusing)
        in <(String, String, void Function(String?))>[
          (
            'history',
            EngineTools.history,
            (String? words) => historyRefused = words,
          ),
          (
            'project',
            EngineTools.getProject,
            (String? words) => projectRefused = words,
          ),
        ]) {
      testWidgets(
        'a failed read of the $which lets a card go in its words, and reading '
        'well offers it no more',
        (WidgetTester tester) async {
          final (ProjectSession session, StandInEngine engine) = await opened(
            tester,
          );
          final List<String> before = askedOfInstance(engine);
          refusing('no $which for you');
          await round(tester, session);
          await settle(tester);
          expectGone(engine, before, why: '$tool: no $which for you');

          refusing(null);
          await round(tester, session);
          await settle(tester);
          expectGone(engine, before, why: '$tool: no $which for you');
          await session.document.dispose();
        },
      );

      for (final bool before in <bool>[true, false]) {
        testWidgets(
          'an open whose read of the $which ${before ? 'before' : 'after'} it '
          'failed ${before ? 'opens nothing and is told in its words' : 'is offered no card, and nothing is asked of what it made'}',
          (WidgetTester tester) async {
            final StandInEngine engine = cardEngine();
            final ProjectSession session = (await tester.runAsync(
              () => sessionOver(engine),
            ))!;
            await show(tester, session);
            if (before) {
              refusing('no $which just now');
              behindTheOpen = () => refusing(null);
            } else {
              behindTheOpen = () => refusing('no $which just now');
            }
            await openByPath(tester, '/cards/Birthday Card.ectemplate');
            await settle(tester);
            if (before) {
              // What cannot be read before the open is not opened at all: the open would change
              // the project and move what is active, and nothing would weigh what it changed.
              expect(pathsOpened, isEmpty);
              expect(find.textContaining('no $which just now'), findsOneWidget);
            } else {
              expect(pathsOpened, hasLength(1));
              expectGone(
                engine,
                const <String>[],
                why: '$tool: no $which just now',
                also:
                    'What it opened stands in the project until it is undone.',
              );

              refusing(null);
              await round(tester, session);
              await settle(tester);
              expectGone(
                engine,
                const <String>[],
                why: '$tool: no $which just now',
                also:
                    'What it opened stands in the project until it is undone.',
              );
            }
            await session.document.dispose();
          },
        );
      }
    }

    for (final (String what, void Function() calls)
        in <(String, void Function())>[
          ('an undo', () => history.undo()),
          (
            'an undo past it and an edit',
            () {
              for (int step = 0; step < openSteps.length; step++) {
                history.undo();
              }
              history.edit('New Solid');
            },
          ),
          ('another project', () => history.startedAnew()),
        ]) {
      testWidgets(
        'an open is offered no card where $what got behind it before it was '
        'read back',
        (WidgetTester tester) async {
          history.edit('New Composition');
          behindTheOpen = calls;
          final (ProjectSession session, StandInEngine engine) = await opened(
            tester,
          );
          expect(pathsOpened, hasLength(1));
          expectGone(
            engine,
            const <String>[],
            also: 'What it opened stands in the project until it is undone.',
          );
          await session.document.dispose();
        },
      );
    }

    testWidgets('an open whose reading before it was refused opens nothing and says why in '
        'the words the read was refused with', (WidgetTester tester) async {
      historyRefused = 'no history just now';
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(cardEngine()),
      ))!;
      final Object? refusal = await tester.runAsync<Object?>(
        () => refused(
          () => OpenedTemplate.open(
            session.document,
            name: 'Held',
            path: '/cards/Held.ectemplate',
          ),
        ),
      );
      historyRefused = null;
      expect(
        refusal,
        isA<Gone>().having(
          (Gone gone) => gone.words,
          'words',
          'Held: ${EngineTools.history}: no history just now, so it is not opened',
        ),
      );
      expect(pathsOpened, isEmpty);
      await session.document.dispose();
    });

    testWidgets('an open of a document that has ended opens nothing, though its transport '
        'stands ready to take it', (WidgetTester tester) async {
      final StandInEngine engine = cardEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      await tester.runAsync(session.document.dispose);
      final Object? refusal = await tester.runAsync<Object?>(
        () => refused(
          () => OpenedTemplate.open(
            session.document,
            name: 'Held',
            path: '/cards/Held.ectemplate',
          ),
        ),
      );
      expect(
        refusal,
        isA<Gone>().having(
          (Gone gone) => gone.words,
          'words',
          'Held: ${projectClosed.words}, so it is not opened',
        ),
      );
      expect(pathsOpened, isEmpty);
    });

    // A round inside a burst leaves the heavy slices of compositions, layers and properties for its
    // end, and reads the history and the project all the same: a card is weighed by the present
    // either way, never let go for a burst alone, and never waits for one.
    for (final (String what, bool undone) in <(String, bool)>[
      ('a fill of a card that stands is sent', false),
      (
        'an undo past the open lets the card go, and its fill sends nothing',
        true,
      ),
    ]) {
      testWidgets(
        'while a burst of another part is open and its heavy reads are left '
        'for its end, an open is offered its card, and $what',
        (WidgetTester tester) async {
          final StandInEngine engine = cardEngine();
          final ProjectSession session = (await tester.runAsync(
            () => sessionOver(engine, heavyReadLength: 0),
          ))!;
          await show(tester, session);
          final Completer<void> burst = Completer<void>();
          unawaited(session.document.burst(() => burst.future));
          expect(
            await tester.runAsync(session.document.refresh),
            RefreshOutcome.leftForBurst,
          );
          await openByPath(tester, '/cards/Birthday Card.ectemplate');
          await settle(tester);
          expect(fieldNamed('Headline'), findsOneWidget);

          await type(tester, 'Headline', 'In a burst');
          final List<String> before = askedOfInstance(engine);
          if (undone) {
            while (stepsNow().length > 1) {
              history.undo();
            }
          }
          await tapIt(tester, find.byTooltip('Write it'));
          await settle(tester);
          expect(
            await tester.runAsync(session.document.refresh),
            RefreshOutcome.leftForBurst,
            reason: 'the burst is open still, and its heavy reads left out',
          );
          if (undone) {
            expectGone(engine, before);
            expect(writes, isEmpty);
          } else {
            expect(writes, <String>['Headline In a burst']);
            expect(find.byType(TemplateInstanceCard), findsOneWidget);
          }
          burst.complete();
          await round(tester, session);
          await session.document.dispose();
        },
      );
    }

    // Every write of the pane is an edit of the project, made with its turn as every edit of the
    // timeline and the inspector is: while a drag of the timeline has the turn, what would write is
    // shown disabled, and a write asked all the same sends nothing, says why, and is not kept for
    // later. Each is asked as it can be then: a field by being left, a button by a press that lands
    // in the frame before the one that shows it disabled.
    group('an edit of the pane asked while a drag of the timeline has the project\'s turn', () {
      for (final (
            String what,
            Future<VoidCallback> Function(WidgetTester) ask,
            Finder press,
            String command,
          )
          in <
            (
              String,
              Future<VoidCallback> Function(WidgetTester),
              Finder,
              String,
            )
          >[
            (
              'the text of a layer finished in its row',
              (WidgetTester tester) async {
                await tester.enterText(fieldOf(textLayer), 'After the drag');
                await tester.pump();
                return () => leaveTheField(tester);
              },
              find.byIcon(Icons.check),
              EngineCommandIds.layerSetText,
            ),
            (
              'a control of a card finished in its field',
              (WidgetTester tester) async {
                await type(tester, 'Headline', 'After the drag');
                return () => leaveTheField(tester);
              },
              find.byIcon(Icons.check),
              EngineCommandIds.essentialSet,
            ),
            (
              'Add text',
              (WidgetTester tester) async =>
                  pressOf(tester, find.text(addTextWords)),
              find.text(addTextWords),
              EngineCommandIds.layerNewText,
            ),
            (
              'an open by path',
              (WidgetTester tester) async {
                await tester.enterText(pathField, '/cards/Another.ectemplate');
                await tester.pump();
                return pressOf(tester, find.text('Open by path'));
              },
              find.text('Open by path'),
              'template.open',
            ),
          ]) {
        testWidgets(
          '$what is shown disabled, sends nothing, keeps what was asked '
          'with why, and is made when asked again once the drag has settled, '
          'keeping the turn until the document has read what came of it',
          (WidgetTester tester) async {
            textNames = <String>['A text'];
            final StandInEngine engine = cardEngine();
            final List<String> calls = <String>[];
            whenAsked = calls.add;
            int made() => calls.where((String each) => each == command).length;
            final ProjectSession session = (await tester.runAsync(
              () => sessionOver(engine),
            ))!;
            await showBesideTheTimeline(tester, session);
            await openByPath(tester, '/cards/Birthday Card.ectemplate');
            await settle(tester);
            final int before = made();
            final VoidCallback asked = await ask(tester);
            expect(mayPress(tester, press), isTrue);

            final TestGesture finger = await holdADrag(tester, session);
            expect(mayPress(tester, press), isFalse, reason: 'shown disabled');
            asked();
            await tester.pump();
            await tester.pump();
            expect(made(), before, reason: 'the drag has the turn');
            expect(inThePane(find.text(anotherEdit)), findsOneWidget);

            await letTheDragGo(tester, session, finger);
            expect(made(), before, reason: 'nothing is kept for later');
            expect(mayPress(tester, press), isTrue);

            // Made again, the edit keeps the turn while the read after its call is held.
            final Completer<Object?> read = Completer<Object?>();
            whenAsked = (String asked) {
              calls.add(asked);
              if (asked == command) projectHeld = read.future;
            };
            await tapIt(tester, press);
            await drawUntil(tester, () => made() == before + 1);
            await tester.pump();
            expect(
              session.edits.value,
              isFalse,
              reason: 'what came of it is not read yet',
            );
            read.complete();
            await settle(tester);
            expect(session.edits.value, isTrue);
            expect(made(), before + 1);
            expect(inThePane(find.text(anotherEdit)), findsNothing);
            await session.document.dispose();
          },
        );
      }
    });

    group('a card that is let go', () {
      /// The document is taken back, and read: the card stands until the next frame, and nothing is
      /// drawn yet.
      Future<void> takeBack(WidgetTester tester, ProjectSession session) async {
        history.undo();
        await tester.runAsync(session.document.refresh);
        expect(find.byType(TemplateInstanceCard), findsOneWidget);
      }

      testWidgets('fills nothing before the frame that takes it off', (
        WidgetTester tester,
      ) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        await type(tester, 'Headline', 'Too late');
        await tester.ensureVisible(find.byTooltip('Write it'));
        await tester.pumpAndSettle();
        final List<String> before = askedOfInstance(engine);
        await takeBack(tester, session);
        await tester.tap(find.byTooltip('Write it'));
        await settle(tester);
        await round(tester, session);
        expectGone(engine, before);
        expect(writes, isEmpty);
        await session.document.dispose();
      });

      testWidgets('reads nothing before the frame that takes it off', (
        WidgetTester tester,
      ) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final List<String> before = askedOfInstance(engine);
        await takeBack(tester, session);
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.refresh))
            .onPressed!();
        await settle(tester);
        await round(tester, session);
        expectGone(engine, before);
        await session.document.dispose();
      });

      testWidgets('tells a refused read to nobody once it is gone', (
        WidgetTester tester,
      ) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final Completer<Object?> held = Completer<Object?>();
        readHeld = held.future;
        instanceRefused = InvalidParamsException(
          'no controls just now',
          message: 'no controls just now',
        );
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.refresh))
            .onPressed!();
        await drawUntil(
          tester,
          () => sentOf(engine, EngineCommandIds.essentialInstance).length > 1,
        );
        final List<String> before = askedOfInstance(engine);
        await takeBack(tester, session);
        await round(tester, session);
        await settle(tester);
        // The card is gone and its fields, and the notifier holding their refusal, with it;
        // what the read the refresh started answers then is told to none of them.
        expectGone(engine, before);
        held.complete(null);
        await settle(tester);
        expect(find.textContaining('no controls just now'), findsNothing);
        await session.document.dispose();
      });
    });

    testWidgets(
      'a fill asked for while another part\'s undo is on its way is not sent',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        await type(tester, 'Headline', 'Behind an undo');
        final List<String> before = askedOfInstance(engine);
        // The engine has taken the undo, and no round has read it yet: nothing on the pane says so.
        history.undo();
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expectGone(engine, before);
        expect(writes, isEmpty);
        await session.document.dispose();
      },
    );

    testWidgets('a fill asked for once the document has ended is not sent', (
      WidgetTester tester,
    ) async {
      final (ProjectSession session, StandInEngine engine) = await opened(
        tester,
      );
      await type(tester, 'Headline', 'After the end');
      final List<String> before = askedOfInstance(engine);
      // The engine goes on, as one a document was made over does: only the document says it ended.
      await tester.runAsync(session.document.dispose);
      await tapIt(tester, find.byTooltip('Write it'));
      await settle(tester);
      expectGone(engine, before, why: 'the project has been closed');
      expect(writes, isEmpty);
    });

    testWidgets('an open is offered its card where steps lay ahead of it, and something of the '
        'project was read between the two', (WidgetTester tester) async {
      history
        ..edit('New Solid')
        ..undo();
      final Completer<Object?> held = Completer<Object?>();
      openHeld = held.future;
      final StandInEngine engine = cardEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      await show(tester, session);
      await openByPath(tester, '/cards/Birthday Card.ectemplate');
      await drawUntil(tester, () => pathsOpened.isNotEmpty);
      dirty = true;
      await round(tester, session);
      held.complete(null);
      await settle(tester);
      expect(fieldNamed('Headline'), findsOneWidget);
      await session.document.dispose();
    });

    group('a card made invalid while an action of it awaits', () {
      /// What makes the instance a card stands on invalid, done to the engine before any round has
      /// read it, and why the card says it is gone, where that is not that something may have been
      /// undone.
      final List<(String, void Function(), String?)> invalidations =
          <(String, void Function(), String?)>[
            (
              'an undo past its open',
              () {
                while (stepsNow().length > 1) {
                  history.undo();
                }
              },
              null,
            ),
            (
              'an undo past its open and a redo of part of it',
              () {
                while (stepsNow().length > 1) {
                  history.undo();
                }
                history
                  ..redo()
                  ..redo();
              },
              null,
            ),
            (
              'another project at the same path',
              () => history.startedAnew(),
              null,
            ),
            (
              'the same ids given out again',
              () {
                while (stepsNow().length > 1) {
                  history.undo();
                }
                openSteps.forEach(history.edit);
              },
              null,
            ),
            (
              'a read of the history that fails',
              () => historyRefused = 'no history just now',
              '${EngineTools.history}: no history just now',
            ),
          ];

      /// A file the person writes the path of in the card's media field.
      File photo() =>
          File('${root.path}/photo.png')..writeAsBytesSync(<int>[1, 2, 3]);

      /// Each await of a card's action before an engine call the action makes: what starts the
      /// action and holds it there, answering what lets it go on; what the line the card becomes
      /// adds; and how many copies of a file the project keeps after.
      final List<
        (
          String,
          Future<void Function()> Function(WidgetTester, StandInEngine),
          String?,
          int,
        )
      >
      waits =
          <
            (
              String,
              Future<void Function()> Function(WidgetTester, StandInEngine),
              String?,
              int,
            )
          >[
            (
              'a fill waits its turn behind a read',
              (WidgetTester tester, StandInEngine engine) async {
                final Completer<Object?> held = Completer<Object?>();
                await type(tester, 'Headline', 'Behind a read');
                readHeld = held.future;
                final int reads = sentOf(
                  engine,
                  EngineCommandIds.essentialInstance,
                ).length;
                tester
                    .widget<IconButton>(
                      find.widgetWithIcon(IconButton, Icons.refresh),
                    )
                    .onPressed!();
                // The read makes the card busy, which takes the field's focus: the field is finished,
                // and its fill waits for the read.
                await drawUntil(
                  tester,
                  () =>
                      sentOf(
                            engine,
                            EngineCommandIds.essentialInstance,
                          ).length >
                          reads &&
                      !tester
                          .widget<TextField>(fieldNamed('Headline'))
                          .focusNode!
                          .hasFocus,
                );
                return () => held.complete(null);
              },
              null,
              0,
            ),
            (
              'a media fill copies its file',
              (WidgetTester tester, StandInEngine engine) async {
                final Completer<void> held = Completer<void>();
                final CopyHeld copy = CopyHeld(photo().path, held.future);
                IOOverrides.global = copy;
                addTearDown(() => IOOverrides.global = null);
                await type(tester, 'Photo', copy.path);
                await tapIt(tester, find.byTooltip('Write it'));
                await drawUntil(tester, () => copy.started);
                return held.complete;
              },
              null,
              0,
            ),
            (
              'a media fill imports its file',
              (WidgetTester tester, StandInEngine engine) async {
                final Completer<Object?> held = Completer<Object?>();
                importHeld = held.future;
                await type(tester, 'Photo', photo().path);
                await tapIt(tester, find.byTooltip('Write it'));
                await drawUntil(
                  tester,
                  () => sentOf(engine, EngineCommandIds.fileImport).isNotEmpty,
                );
                return () => held.complete(null);
              },
              'The file is imported in the project as a step of its own and '
                  'stands there until it is undone.',
              1,
            ),
            (
              'a fill is being set',
              (WidgetTester tester, StandInEngine engine) async {
                final Completer<Object?> held = Completer<Object?>();
                fillHeld = held.future;
                await type(tester, 'Headline', 'On its way');
                await tapIt(tester, find.byTooltip('Write it'));
                await drawUntil(
                  tester,
                  () =>
                      sentOf(engine, EngineCommandIds.essentialSet).isNotEmpty,
                );
                return () => held.complete(null);
              },
              null,
              0,
            ),
          ];

      for (final (
            String wait,
            Future<void Function()> Function(WidgetTester, StandInEngine) hold,
            String? also,
            int copies,
          )
          in waits) {
        for (final (String what, void Function() invalidate, String? why)
            in invalidations) {
          testWidgets(
            'where $wait and $what meanwhile, nothing is sent from then on',
            (WidgetTester tester) async {
              final (ProjectSession session, StandInEngine engine) =
                  await opened(tester);
              final void Function() release = await hold(tester, engine);
              expect(
                session.edits.value,
                isFalse,
                reason: 'the action has the turn',
              );
              final List<String> asked = askedOfInstance(engine);
              final int sent = engine.sent.length;
              invalidate();
              release();
              // The pane settles once the action has given the turn back, which it does once it has
              // ended: an import that was not made has taken its copy away by then.
              await settle(tester);
              final Directory media = session.folder.mediaDirectory;
              expect(media.existsSync() ? media.listSync().length : 0, copies);
              await round(tester, session);
              await settle(tester);
              expect(
                <String>[
                  for (final String line in engine.sent.skip(sent))
                    if (!line.startsWith('mcp ')) line,
                ],
                isEmpty,
                reason: 'a call was sent after the instance was made invalid',
              );
              expectGone(engine, asked, why: why, also: also);
              await session.document.dispose();
            },
          );
        }
      }
    });

    testWidgets(
      'the key a keyboard offers a field of one line is its done, which writes '
      'what was typed once',
      (WidgetTester tester) async {
        final (ProjectSession session, _) = await opened(tester);
        await type(tester, 'Accent Color', '#112233');
        expect(
          await pressKeyboardAction(tester, fieldNamed('Accent Color')),
          TextInputAction.done,
        );
        await settle(tester);
        expect(writes, <String>['Accent Color #112233']);
        await session.document.dispose();
      },
    );

    testWidgets(
      'of two fields finished in one frame, the first is filled and read, and the '
      'second, finished while the first has the project\'s turn, sends nothing and keeps what '
      'was typed, with why, until it is finished again',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final int before = askedOfInstance(engine).length;
        // Both fields are finished at once, by their checks in one moment.
        for (final (String control, String text) in <(String, String)>[
          ('Headline', 'One'),
          ('Steps', '2'),
        ]) {
          tester.widget<TextField>(fieldNamed(control)).controller!.text = text;
        }
        await tester.pump();
        final List<VoidCallback> checks = <VoidCallback>[
          for (final String control in <String>['Headline', 'Steps'])
            checkOf(tester, ValueKey<String>(control)),
        ];
        for (final VoidCallback check in checks) {
          check();
        }
        await settle(tester);
        expect(writes, <String>['Headline One']);
        expect(askedOfInstance(engine).skip(before), <String>[
          EngineCommandIds.essentialSet,
          EngineCommandIds.essentialInstance,
        ]);
        expect(shownIn(tester, fieldNamed('Headline')), 'One');
        expect(shownIn(tester, fieldNamed('Steps')), '2');
        expect(saidUnder(tester, 'Steps'), anotherEdit);

        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(writes, <String>['Headline One', 'Steps 2']);
        expect(askedOfInstance(engine).skip(before), <String>[
          EngineCommandIds.essentialSet,
          EngineCommandIds.essentialInstance,
          EngineCommandIds.essentialSet,
          EngineCommandIds.essentialInstance,
        ]);
        expect(saidUnder(tester, 'Steps'), isNull);
        await session.document.dispose();
      },
    );

    testWidgets(
      'a fill holds the card busy to the end of the read after it, and a field '
      'left then sends nothing and keeps what was typed, with why, until it is '
      'finished again',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final Completer<Object?> held = Completer<Object?>();
        fillHeld = held.future;

        // The field of Steps holds the keyboard, with what is typed in it, while the headline is
        // written by its check.
        await type(tester, 'Steps', '9');
        tester.widget<TextField>(fieldNamed('Headline')).controller!.text =
            'Busy all the way';
        await tester.pump();
        checkOf(tester, const ValueKey<String>('Headline'))();
        await tester.pump();

        final Finder read = find.widgetWithIcon(IconButton, Icons.refresh);
        final Finder forget = find.widgetWithIcon(IconButton, Icons.close);
        expect(tester.widget<IconButton>(read).onPressed, isNull);
        expect(tester.widget<IconButton>(forget).onPressed, isNull);
        expect(
          tester
              .widget<ApplyField>(find.byKey(const ValueKey<String>('Steps')))
              .busy,
          isTrue,
        );
        await drawUntil(
          tester,
          () => sentOf(engine, EngineCommandIds.essentialSet).isNotEmpty,
        );
        // The card's being busy took the keyboard from the field of Steps, which is finished so,
        // while the fill of the headline has the project's turn: nothing is sent of it.
        expect(
          tester.widget<TextField>(fieldNamed('Steps')).focusNode!.hasFocus,
          isFalse,
        );
        await round(tester, session);
        expect(sentOf(engine, EngineCommandIds.essentialSet), hasLength(1));

        // What the engine answers the control holding, and not only what the field was left showing.
        fillHeld = null;
        held.complete(null);
        await settle(tester);
        expect(writes, <String>['Headline Busy all the way']);
        expect(saidUnder(tester, 'Steps'), anotherEdit);
        expect(shownIn(tester, fieldNamed('Steps')), '9');
        await tapIt(tester, find.byTooltip('Write it'));
        await settle(tester);
        expect(writes, <String>['Headline Busy all the way', 'Steps 9']);
        expect(
          tester
              .widget<ApplyField>(
                find.byKey(const ValueKey<String>('Headline')),
              )
              .engineText,
          'Busy all the way',
        );
        expect(shownIn(tester, fieldNamed('Headline')), 'Busy all the way');
        expect(shownIn(tester, fieldNamed('Steps')), '9');
        expect(tester.widget<IconButton>(read).onPressed, isNotNull);
        await session.document.dispose();
      },
    );

    testWidgets('a control is built when the engine answers it, and not on an edit of the '
        'project', (WidgetTester tester) async {
      final (ProjectSession session, _) = await opened(tester);
      final List<String> built = builtFields();
      for (int edit = 0; edit < 3; edit++) {
        history.edit('Move Layer');
        dirty = edit.isEven;
        await round(tester, session);
      }
      await settle(tester);
      expect(built, isEmpty);
      // The engine comes to hold another headline by nothing typed here: the read the person asks
      // for answers it, and the field of that control is built with it and shows it.
      controls.first['value'] = 'Read again';
      await tapIt(tester, find.byTooltip('Read its controls'));
      await settle(tester);
      expect(built, contains(textFieldLabel));
      expect(shownIn(tester, fieldNamed('Headline')), 'Read again');
      await session.document.dispose();
    });

    testWidgets(
      'a card taken off the pane is gone from it, and asks for nothing more',
      (WidgetTester tester) async {
        final (ProjectSession session, StandInEngine engine) = await opened(
          tester,
        );
        final List<String> before = askedOfInstance(engine);
        await tester.ensureVisible(find.byTooltip('Take it off this pane'));
        await tester.pumpAndSettle();
        // Twice in one frame: the button is up until the next one.
        await tester.tap(find.byTooltip('Take it off this pane'));
        await tester.tap(find.byTooltip('Take it off this pane'));
        await settle(tester);
        expect(find.byType(TemplateInstanceCard), findsNothing);
        expect(find.textContaining('nothing here reads'), findsNothing);
        history.undo();
        await round(tester, session);
        expect(find.textContaining('nothing here reads'), findsNothing);
        expect(askedOfInstance(engine), before);
        await session.document.dispose();
      },
    );

    testWidgets('the cards, and what is typed in them, stay while another tab is looked at '
        'and while they are scrolled out of reach', (WidgetTester tester) async {
      // Enough above the cards that they are out of a list's reach at its top.
      textNames = List<String>.generate(20, (int row) => 'Text $row');
      final StandInEngine engine = cardEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      await tester.pumpWidget(
        MaterialApp(
          home: DefaultTabController(
            length: 3,
            child: Scaffold(
              body: TabBarView(
                children: <Widget>[
                  TextPane(session: session, part: textPart),
                  const Text('Another pane'),
                  const Text('A third'),
                ],
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await openByPath(tester, '/cards/Birthday Card.ectemplate');
      await settle(tester);
      // Nothing focused: a field that is keeps whatever page it is on.
      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      tester.widget<TextField>(fieldNamed('Headline')).controller!.text =
          'Half an ed';
      await tester.pump();
      final Object headline = tester.element(fieldNamed('Headline'));
      final TabController tabs = DefaultTabController.of(
        tester.element(find.byType(TabBarView)),
      );
      for (final int tab in <int>[2, 0]) {
        tabs.animateTo(tab);
        await tester.pumpAndSettle();
      }
      expect(tester.element(fieldNamed('Headline')), same(headline));
      expect(shownIn(tester, fieldNamed('Headline')), 'Half an ed');

      // A screen as small as one line, scrolled to its top and back.
      tester.view.physicalSize = const Size(400, 120);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Add text'));
      await tester.pumpAndSettle();
      expect(tester.element(fieldNamed('Headline')), same(headline));
      await tester.ensureVisible(fieldNamed('Headline'));
      await tester.pumpAndSettle();
      expect(shownIn(tester, fieldNamed('Headline')), 'Half an ed');
      expect(writes, isEmpty);
      await session.document.dispose();
    });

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
        await openByPath(tester, '/cards/Held.ectemplate');
        await drawUntil(tester, () => pathsOpened.isNotEmpty);

        // The pane is now given another document, as leaving this project for another does.
        final StandInEngine later = cardEngine();
        final ProjectSession other = (await tester.runAsync(
          () => sessionOver(later),
        ))!;
        await show(tester, other);

        // What the open owed the first document is answered now: it belongs to that
        // document's pane, which is gone, and no part of this one's.
        held.complete(null);
        await round(tester, session);
        await settle(tester);
        expect(find.byType(TemplateInstanceCard), findsNothing);
        expect(find.textContaining('Held'), findsNothing);
        expect(askedOfInstance(engine), isEmpty);
        // A round reads the project while something listens to it: nothing of that pane does.
        await round(tester, session);
        expect(
          engine.sent.last,
          allOf(startsWith('mcp '), isNot(contains(EngineTools.getProject))),
        );

        await session.document.dispose();
        await other.document.dispose();
      },
    );

    testWidgets('the card the app carries is copied into the project once for two taps in '
        'one frame, its own bytes and no more', (WidgetTester tester) async {
      // The bundle may hand out a view into a buffer that holds more than the asset.
      final List<String> loaded = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/assets',
        (ByteData? message) async {
          loaded.add(const StringCodec().decodeMessage(message)!);
          return ByteData.sublistView(
            Uint8List.fromList(<int>[9, 9, 1, 2, 3, 9]),
            2,
            5,
          );
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMessageHandler(
          'flutter/assets',
          null,
        ),
      );
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(cardEngine()),
      ))!;
      await show(tester, session);
      final VoidCallback open = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Open'))
          .onPressed!;
      open();
      open();
      await settle(tester);
      expect(loaded.map(Uri.decodeFull), <String>[cardAsset]);
      expect(pathsOpened, hasLength(1));
      expect(File(pathsOpened.single).readAsBytesSync(), <int>[1, 2, 3]);
      expect(find.byType(TemplateInstanceCard), findsOneWidget);
      await session.document.dispose();
    });

    testWidgets('an open card and a draft in it stand whole across the '
        'workspace switching its layout', (WidgetTester tester) async {
      final StandInEngine engine = cardEngine();
      final ProjectSession session = (await tester.runAsync(
        () => sessionOver(engine),
      ))!;
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> onScreen() => tester.pumpWidget(
        EditorScope(
          environment: EditorEnvironment(store: store),
          child: MaterialApp(
            home: Scaffold(
              body: WorkspaceLayout(parts: editorParts, session: session),
            ),
          ),
        ),
      );
      await onScreen();
      await drawUntil(
        tester,
        () => find.widgetWithText(Tab, 'Text').evaluate().isNotEmpty,
      );
      await tester.tap(find.widgetWithText(Tab, 'Text'));
      await settle(tester);
      await openByPath(tester, '/cards/Birthday Card.ectemplate');
      await drawUntil(
        tester,
        () => find.byType(TemplateInstanceCard).evaluate().isNotEmpty,
      );
      await settle(tester);
      await type(tester, 'Headline', 'Half an ed');
      final Element pane = tester.element(find.byType(TextPane));
      final Element card = tester.element(find.byType(TemplateInstanceCard));
      expect(shownIn(tester, fieldNamed('Headline')), 'Half an ed');
      // The narrow way, where the pane stands among the tabs of every region.
      tester.view.physicalSize = const Size(820, 1180);
      await tester.pump(const Duration(milliseconds: 20));
      await settle(tester);
      expect(
        tester.element(find.byType(TextPane, skipOffstage: false)),
        same(pane),
        reason: 'the out-of-place pane is the same pane',
      );
      expect(
        tester.element(find.byType(TemplateInstanceCard, skipOffstage: false)),
        same(card),
        reason: 'the open card stands in that same pane',
      );
      expect(
        sentOf(engine, EngineCommandIds.essentialSet),
        isEmpty,
        reason: 'the switch wrote the draft the person never left',
      );
      await tester.ensureVisible(find.widgetWithText(Tab, 'Text'));
      await tester.tap(find.widgetWithText(Tab, 'Text'));
      await settle(tester);
      expect(shownIn(tester, fieldNamed('Headline')), 'Half an ed');
      // And back to the wide way: the card and the draft as they were.
      tester.view.physicalSize = const Size(1180, 820);
      await tester.pump(const Duration(milliseconds: 20));
      await settle(tester);
      await tester.tap(find.widgetWithText(Tab, 'Text'));
      await settle(tester);
      expect(tester.element(find.byType(TextPane)), same(pane));
      expect(tester.element(find.byType(TemplateInstanceCard)), same(card));
      expect(shownIn(tester, fieldNamed('Headline')), 'Half an ed');
      // The draft is the person's still: none of it was written from under them.
      expect(tester.takeException(), isNull);
      await session.document.dispose();
    });

    testWidgets(
      'text delivered to the dark finds no field: the switch hides the pane, '
      'its field lays its focus down, and the draft stands as it was typed',
      (WidgetTester tester) async {
        final StandInEngine engine = cardEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        tester.view.physicalSize = const Size(1180, 820);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          EditorScope(
            environment: EditorEnvironment(store: store),
            child: MaterialApp(
              home: Scaffold(
                body: WorkspaceLayout(parts: editorParts, session: session),
              ),
            ),
          ),
        );
        await drawUntil(
          tester,
          () => find.widgetWithText(Tab, 'Text').evaluate().isNotEmpty,
        );
        await tester.tap(find.widgetWithText(Tab, 'Text'));
        await settle(tester);
        await openByPath(tester, '/cards/Birthday Card.ectemplate');
        await drawUntil(
          tester,
          () => find.byType(TemplateInstanceCard).evaluate().isNotEmpty,
        );
        await settle(tester);
        final File typed = File('${root.path}/typed.png')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        final File sneaky = File('${root.path}/sneaky.png')
          ..writeAsBytesSync(<int>[4, 5, 6]);
        await type(tester, 'Photo', typed.path);
        // The narrow way, where the text pane stands behind the tabs.
        tester.view.physicalSize = const Size(820, 1180);
        await tester.pump(const Duration(milliseconds: 20));
        await settle(tester);
        final Finder hidden = find.descendant(
          of: find.byKey(const ValueKey<String>('Photo'), skipOffstage: false),
          matching: find.byType(TextField, skipOffstage: false),
        );
        final FocusNode field = tester.widget<TextField>(hidden).focusNode!;
        expect(
          field.hasFocus,
          isFalse,
          reason:
              'the switch left the keyboard standing over a field no one sees',
        );
        // Where the focus stood, the dark has somewhere to send to: send, and let what the
        // draft becomes weigh it. Where none stands, as it must not, nothing answers the key.
        if (field.hasFocus) {
          tester.testTextInput.enterText(sneaky.path);
          await tester.pump();
        }
        expect(
          shownIn(tester, hidden),
          typed.path,
          reason: 'the hidden draft stood as it was typed',
        );
        expect(
          sentOf(engine, EngineCommandIds.fileImport),
          isEmpty,
          reason: 'nothing of a hidden field reaches the importer',
        );
        await session.document.dispose();
      },
    );

    testWidgets(
      "the draft a hidden pane stands behind waits whole for the person's own "
      'finish, and the finish imports the path they typed',
      (WidgetTester tester) async {
        final StandInEngine engine = cardEngine();
        final ProjectSession session = (await tester.runAsync(
          () => sessionOver(engine),
        ))!;
        tester.view.physicalSize = const Size(1180, 820);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          EditorScope(
            environment: EditorEnvironment(store: store),
            child: MaterialApp(
              home: Scaffold(
                body: WorkspaceLayout(parts: editorParts, session: session),
              ),
            ),
          ),
        );
        await drawUntil(
          tester,
          () => find.widgetWithText(Tab, 'Text').evaluate().isNotEmpty,
        );
        await tester.tap(find.widgetWithText(Tab, 'Text'));
        await settle(tester);
        await openByPath(tester, '/cards/Birthday Card.ectemplate');
        await drawUntil(
          tester,
          () => find.byType(TemplateInstanceCard).evaluate().isNotEmpty,
        );
        await settle(tester);
        final File typed = File('${root.path}/typed.png')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        final File sneaky = File('${root.path}/sneaky.png')
          ..writeAsBytesSync(<int>[4, 5, 6]);
        await type(tester, 'Photo', typed.path);
        tester.view.physicalSize = const Size(820, 1180);
        await tester.pump(const Duration(milliseconds: 20));
        await settle(tester);
        final Finder hidden = find.descendant(
          of: find.byKey(const ValueKey<String>('Photo'), skipOffstage: false),
          matching: find.byType(TextField, skipOffstage: false),
        );
        final FocusNode field = tester.widget<TextField>(hidden).focusNode!;
        if (field.hasFocus) {
          tester.testTextInput.enterText(sneaky.path);
          await tester.pump();
        }
        // The person shows the pane again. What they typed stands there, whole: no dark text,
        // and no finish of the field from the laying of it aside.
        await tester.ensureVisible(find.widgetWithText(Tab, 'Text'));
        await tester.tap(find.widgetWithText(Tab, 'Text'));
        await settle(tester);
        expect(
          shownIn(tester, fieldNamed('Photo')),
          typed.path,
          reason: 'the draft stood whole across the pane standing unseen',
        );
        // Their own finish, their own path: the copy the project keeps is of what they typed.
        checkOf(tester, const ValueKey<String>('Photo'))();
        await settle(tester);
        expect(sentOf(engine, EngineCommandIds.fileImport), hasLength(1));
        expect(
          sentOf(engine, EngineCommandIds.fileImport).single,
          contains('typed.png'),
          reason: 'the finish imported what the person typed, and only that',
        );
        await session.document.dispose();
      },
    );
  });
}

/// The file system while a test holds the copy of the file at [path] at its start: the copy waits
/// for [held], and [started] tells that it was asked for. Every other file is the file system's own.
final class CopyHeld extends IOOverrides {
  /// Holds the copy of [path] until [held] completes.
  CopyHeld(this.path, this.held);

  /// The file whose copy is held.
  final String path;

  /// What the copy waits for.
  final Future<void> held;

  /// Whether the copy was asked for.
  bool started = false;

  @override
  File createFile(String path) => path == this.path
      ? _HeldSource(this, super.createFile(path))
      : super.createFile(path);
}

/// The file a held copy is made from, of which nothing but its copy is asked.
final class _HeldSource implements File {
  _HeldSource(this._holding, this._file);

  final CopyHeld _holding;
  final File _file;

  @override
  String get path => _file.path;

  @override
  Future<File> copy(String newPath) async {
    _holding.started = true;
    await _holding.held;
    return _file.copy(newPath);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'only the copy is asked of a file whose copy is held',
  );
}
