// The example editor's inspector on a device, over a running EffectCraft engine, with no branch on
// the platform: what a person does in it, and what the engine's own state says came of it. An edit
// that is made through `oneStep` is also held to be one step of the history, and where a test says
// `draws` the engine's own frame of the composition is held to the opacity the layer has there. The
// editor's preview pane is another part's: the frame is the one it will show.

import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/edit_turn.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/editor_app.dart';
import 'package:effects_dart_example/editor/inspector/inspector_pane.dart';
import 'package:effects_dart_example/editor/inspector/number_cell.dart';
import 'package:effects_dart_example/editor/inspector/property_row.dart';
import 'package:effects_dart_example/editor/inspector/value_words.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';
import 'package:material_ui/material_ui.dart';

import '../test/inspector_finding.dart';
import 'editor_steps.dart';
import 'support.dart' show Pixel, pixelOf;

/// The path of the layer's opacity.
const String opacityPath = 'transform/opacity';

/// The pixels across the longest side of the frames read: a small frame tells an opacity as well as a
/// large one.
const int frameSide = 160;

/// A project that is open in the editor, with one composition whose one layer is selected, and what
/// a person does in its inspector.
final class Inspected {
  Inspected._(this.tester, this.document, this.comp, this.layer);

  /// Makes the project called [name] in an editor over [projects], and in it a composition with the
  /// layer that [make] makes, which is selected.
  static Future<Inspected> begin(
    WidgetTester tester,
    Directory projects,
    String name,
    Future<Object?> Function(EffectsEngine engine) make,
  ) async {
    await mountFrame(
      tester,
      const SizedBox(),
      'the frame that clears what an earlier test drew',
    );
    await mountFrame(
      tester,
      EditorApp(
        environment: Future<EditorEnvironment>.value(
          EditorEnvironment(store: ProjectStore(projects)),
        ),
      ),
      'the editor laid out on the screen, its first frame drawn',
    );
    await makeProject(tester, name);
    final EffectsDocument document = (await answered(
      EffectsDocument.running(),
      'the running documents',
    )).single;
    final EffectsEngine engine = document.engine;
    final Object? comp = await answered(
      engine.comp.new_(
        name: 'Main',
        width: 640,
        height: 360,
        frameRate: 30,
        duration: 4,
      ),
      'the made composition',
    );
    final Object? layer = await make(engine);
    final Inspected inspected = Inspected._(
      tester,
      document,
      ((comp! as Map<String, Object?>)['comp']! as num).toInt(),
      ((layer! as Map<String, Object?>)['layer']! as num).toInt(),
    );
    await answered(
      engine.layer.select(
        layers: <ItemReference>[ItemReference.number(inspected.layer)],
      ),
      'the layer selected',
    );
    // The history is read while it is listened to.
    document.history.addListener(() {});
    await inspected.tapIt(find.widgetWithText(Tab, 'Inspector'));
    await until(tester, inspected.view(opacityPath));
    return inspected;
  }

  final WidgetTester tester;
  final EffectsDocument document;
  final int comp;
  final int layer;

  EffectsEngine get engine => document.engine;

  EditTurn get edits =>
      tester.widget<InspectorPane>(find.byType(InspectorPane)).session.edits;

  ItemReference get _comp => ItemReference.number(comp);
  ItemReference get _layer => ItemReference.number(layer);

  /// The view of the property at [path], counted in the inspector's pane alone.
  Finder view(String path) => inInspector(
    find.byWidgetPredicate(
      (Widget widget) => widget is PropertyView && widget.node.path == path,
    ),
  );

  /// What [finder] finds in the view of the property at [path].
  Finder inView(String path, Finder finder) =>
      find.descendant(of: view(path), matching: finder);

  /// Taps [target], which a phone's pane scrolls to.
  Future<void> tapIt(Finder target) async {
    await tester.ensureVisible(target);
    await settleFrames(tester, 'the pane, scrolled to $target');
    await tester.tap(target);
  }

  /// Puts a finger on [target] and moves it by [by] in [steps] steps.
  Future<TestGesture> press(Finder target, Offset by, {int steps = 12}) async {
    await tester.ensureVisible(target);
    await settleFrames(tester, 'the pane, scrolled for the drag on $target');
    final TestGesture finger = await tester.startGesture(
      tester.getCenter(target),
    );
    for (var step = 0; step < steps; step++) {
      await finger.moveBy(by / steps.toDouble());
      await pumpFrame(
        tester,
        'the frame of the drag\'s step $step',
        after: const Duration(milliseconds: 30),
      );
    }
    return finger;
  }

  /// Types [text] into the sheet that a tap on [target] opens, and gives it.
  Future<void> typeInto(Finder target, String text) async {
    await until(tester, target);
    await tapIt(target);
    await until(tester, find.text('Set'));
    write(tester, text);
    await tester.tap(find.text('Set'));
    await waitFor(
      tester,
      () => find.byType(BottomSheet).evaluate().isEmpty,
      'the sheet that closes',
    );
  }

  /// Waits until the property at [path] shows [text].
  Future<void> shows(String path, String text) => waitFor(
    tester,
    () => inView(path, find.text(text)).evaluate().isNotEmpty,
    '$path as $text',
  );

  /// Waits until the edit that was asked for has ended, which is when it gives its turn back: the
  /// engine has answered it, the document has read what came of it and the pane shows that.
  Future<void> settled() =>
      waitFor(tester, () => edits.value, 'the end of the edit');

  /// Holds the engine's own frame at [seconds] to the solid in its middle, which is red, or the
  /// opposite of it, at [opacity] over the black behind it.
  Future<void> draws(
    double seconds,
    double opacity, {
    bool inverted = false,
  }) async {
    final FrameData frame = await answered(
      engine.frameBytes(comp: _comp, time: seconds, maxSide: frameSide),
      'the rendered frame',
    );
    final Pixel pixel = pixelOf(frame, frame.width ~/ 2, frame.height ~/ 2);
    final Matcher none = lessThanOrEqualTo(2);
    final Matcher full = closeTo(255 * opacity / 100, 2);
    expect(
      <int>[pixel.r, pixel.g, pixel.b],
      inverted ? <Matcher>[none, full, full] : <Matcher>[full, none, none],
      reason: 'the frame at $seconds s, at an opacity of $opacity',
    );
  }

  /// Draws on until [known] holds, asking the engine each time.
  Future<void> untilEngine(Future<bool> Function() known, String what) =>
      pumpUntil(tester, known, what);

  Future<Map<String, Object?>> property(String path) => answered(
    engine.get(path: path, layer: _layer, comp: _comp),
    'the property at $path, as the engine reads it',
  );

  Future<Object?> valueOf(String path) async => (await property(path))['value'];

  Future<double> numberOf(String path) async =>
      ((await valueOf(path))! as num).toDouble();

  Future<List<double>> keyTimes(String path) async => <double>[
    for (final Map<String, Object?> key in await keys(path))
      (key['compTime']! as num).toDouble(),
  ];

  /// The keyframes of the property at [path], as the engine answers them.
  Future<List<Map<String, Object?>>> keys(String path) async =>
      ((await property(path))['keys']! as List<Object?>)
          .cast<Map<String, Object?>>();

  /// The names of the layer's effects, in their order.
  Future<List<String>> effectNames() async {
    final Map<String, Object?> layerTree = await answered(
      engine.props(layer: _layer, comp: _comp, depth: 2),
      'the layer tree',
    );
    final Map<String, Object?> root =
        layerTree['properties']! as Map<String, Object?>;
    for (final Object? group in root['children']! as List<Object?>) {
      if (group case {
        'match': 'effects',
        'children': final List<Object?> instances,
      }) {
        return <String>[
          for (final Object? instance in instances)
            (instance! as Map<String, Object?>)['name']! as String,
        ];
      }
    }
    throw StateError('the layer has no group of effects');
  }

  /// How many steps an undo can take back, one after the other.
  Future<int> steps() async {
    await answered(document.refresh(), 'the refreshed document');
    return document.history.value!.current;
  }

  /// Does [change], which asks for one edit, and once that has ended holds the pane to [shown], and
  /// the edit to be one step of the history: one undo gives back what [state] answered before it,
  /// and one redo what it answered after. [after], if any, is asked with the edit standing as it
  /// was made, before it is taken back.
  Future<void> oneStep(
    Future<Object?> Function() state, {
    required Future<void> Function() change,
    required Future<void> Function() shown,
    Future<void> Function()? after,
  }) async {
    final Object? before = await state();
    final int stepsBefore = await steps();
    await change();
    await settled();
    await shown();
    if (after != null) await after();
    final Object? made = await state();
    expect(made, isNot(before));
    expect(await steps(), stepsBefore + 1);
    await answered(engine.edit.undo(), 'the undo');
    expect(await state(), before);
    await answered(engine.edit.redo(), 'the redo');
    expect(await state(), made);
    await answered(document.refresh(), 'the refreshed document');
    await settleFrames(tester, 'the rest before the pane is held again');
    await shown();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  setUp(() => scratch = Directory.systemTemp.createTempSync('inspector-'));
  tearDown(() => scratch.deleteSync(recursive: true));

  boundedTestWidgets('a value, a keyframe and an effect are changed in the inspector, '
      'and the pane and the engine agree: by its state after each, and by its '
      'history and its frame after selected ones', (WidgetTester tester) async {
    // A composition of one red solid in the middle of it.
    final Inspected inspected = await Inspected.begin(
      tester,
      Directory('${scratch.path}/projects'),
      'Inspected',
      (EffectsEngine engine) => answered(
        engine.layer.newSolid(
          name: 'Fill',
          color: const RgbColor(1, 0, 0),
          width: 320,
          height: 180,
        ),
        'the red solid in the middle',
      ),
    );
    final EffectsEngine engine = inspected.engine;
    // The layer's own time is not the composition's, so a keyframe is at one time on each.
    const double layerStart = 0.5;
    await answered(
      engine.layer.timing(
        layers: <ItemReference>[ItemReference.number(inspected.layer)],
        start: layerStart,
      ),
      'the timing set',
    );
    final Finder cell = inspected.inView(opacityPath, find.byType(NumberCell));
    // The layer's name is counted in the inspector's pane alone: the wide layout shows the
    // same layer in the timeline beside it, which is that pane's own business.
    expect(inInspector(find.text('Fill')), findsOneWidget);
    await inspected.shows(opacityPath, '100');
    await inspected.draws(0.5, 100);

    // A value dragged.
    await inspected.oneStep(
      () => inspected.valueOf(opacityPath),
      change: () async =>
          (await inspected.press(cell, const Offset(-96, 0))).up(),
      shown: () async => inspected.shows(
        opacityPath,
        shortNumber(await inspected.numberOf(opacityPath)),
      ),
      after: () async =>
          inspected.draws(0.5, await inspected.numberOf(opacityPath)),
    );
    final double scrubbed = await inspected.numberOf(opacityPath);
    expect(scrubbed, inExclusiveRange(0, 100));

    // A drag that is taken from the finger leaves nothing of it. It is taken once the engine holds
    // something of it, which the engine's own read of the property says.
    final int before = await inspected.steps();
    final TestGesture taken = await inspected.press(cell, const Offset(-30, 0));
    await inspected.untilEngine(
      () async => (await inspected.numberOf(opacityPath)) != scrubbed,
      'something of the drag at the engine',
    );
    await taken.cancel();
    await inspected.settled();
    await inspected.shows(opacityPath, shortNumber(scrubbed));
    expect(await inspected.numberOf(opacityPath), scrubbed);
    expect(await inspected.steps(), before);
    await inspected.draws(0.5, scrubbed);

    // A value typed.
    await inspected.oneStep(
      () => inspected.valueOf(opacityPath),
      change: () => inspected.typeInto(cell, '6e1'),
      shown: () => inspected.shows(opacityPath, '60'),
      after: () => inspected.draws(0.5, 60),
    );
    expect(await inspected.valueOf(opacityPath), 60);

    // A value the engine refuses is told in its own words and put back, and nothing of it is left
    // on the history.
    final int refusedFrom = await inspected.steps();
    for (final String text in <String>['abc', '50,5', 'Infinity']) {
      String? words;
      try {
        await answered(
          engine.prop.set_(
            layer: ItemReference.number(inspected.layer),
            path: opacityPath,
            value: text,
            extra: <String, Object?>{
              EffectsEngine.compositionKey: inspected.comp,
            },
          ),
          'the value set',
        );
      } on CraftException catch (refused) {
        words = refused.message;
      }
      expect(words, isNotNull);
      await inspected.typeInto(cell, text);
      await inspected.settled();
      await inspected.shows(opacityPath, words!);
      await inspected.shows(opacityPath, '60');
      expect(await inspected.valueOf(opacityPath), 60);
    }
    expect(await inspected.steps(), refusedFrom);

    // A keyframe at one second, and another at two with a value of its own. The first holds what
    // the property had, so the frame there is the same with it and without it: that the engine
    // draws the keyframes is seen between the two.
    Future<void> playheadAt(double seconds) async {
      await answered(engine.time.set_(time: seconds), 'the time set');
      await answered(inspected.document.refresh(), 'the refreshed document');
      await settleFrames(tester, 'the pane at the playhead');
    }

    await playheadAt(1);
    await inspected.draws(1, 60);
    await inspected.oneStep(
      () => inspected.keyTimes(opacityPath),
      change: () => inspected.tapIt(
        inspected.inView(
          opacityPath,
          find.byTooltip('Add keyframe at the playhead'),
        ),
      ),
      shown: () => inspected.shows(opacityPath, '1 s: 60'),
      after: () => inspected.draws(1, 60),
    );
    expect(await inspected.keyTimes(opacityPath), <double>[1]);
    await playheadAt(2);
    await inspected.oneStep(
      () => inspected.keyTimes(opacityPath),
      change: () => inspected.typeInto(cell, '20'),
      shown: () => inspected.shows(opacityPath, '2 s: 20'),
      after: () async {
        await inspected.draws(1, 60);
        await inspected.draws(1.5, 40);
        await inspected.draws(2, 20);
      },
    );
    expect(await inspected.keyTimes(opacityPath), <double>[1, 2]);

    // The first keyframe is dragged to the right: less than half of the second between the two,
    // whatever the platform takes of it for its slop, so that the middle of it is still between.
    await inspected.oneStep(
      () => inspected.keyTimes(opacityPath),
      change: () async => (await inspected.press(
        inInspector(find.text('1 s: 60')),
        const Offset(29, 0),
        steps: 3,
      )).up(),
      shown: () async {
        final double at = (await inspected.keyTimes(opacityPath)).first;
        await inspected.shows(opacityPath, '${shortNumber(at)} s: 60');
      },
      after: () async {
        final double at = (await inspected.keyTimes(opacityPath)).first;
        await inspected.draws(1.5, 60 - 40 * (1.5 - at) / (2 - at));
      },
    );
    final List<double> moved = await inspected.keyTimes(opacityPath);
    expect(moved.first, inExclusiveRange(1, 1.5));
    expect(moved.last, 2);

    // Dragged before the layer's start, the keyframe is kept there and the engine says, in its
    // own words, what it makes of it: the pane shows the words the drag's end answered with.
    await (await inspected.press(
      inInspector(find.text('${shortNumber(moved.first)} s: 60')),
      const Offset(-300, 0),
      steps: 3,
    )).up();
    await inspected.settled();
    final String outside =
        (await inspected.keys(opacityPath)).first['warning']! as String;
    expect(outside, contains('is outside the layer'));
    await inspected.shows(opacityPath, outside);
    await answered(engine.edit.undo(), 'the undo');
    // The undo came from outside the app's own edits, so the document is asked to read it, as
    // when a history step is taken back beside an edit: the pane then shows the keyframe in
    // the time its layer shows again, and says no more of what it had warned of.
    await answered(inspected.document.refresh(), 'the refreshed document');
    await inspected.settled();
    expect(
      await inspected.keyTimes(opacityPath),
      <double>[moved.first, 2],
      reason: 'the undo takes the keyframe back into the time its layer shows',
    );
    await inspected.shows(opacityPath, '${shortNumber(moved.first)} s: 60');

    // Dragged over the other, it stays before it and goes on as it did, at an ease of its own.
    await answered(
      engine.keys.setEase(
        layer: ItemReference.number(inspected.layer),
        path: opacityPath,
        time: moved.first - layerStart,
        side: KeysSetEaseSide.out,
        speed: 0,
        influence: 50,
        extra: <String, Object?>{EffectsEngine.compositionKey: inspected.comp},
      ),
      'the ease set',
    );
    await (await inspected.press(
      inInspector(find.text('${shortNumber(moved.first)} s: 60')),
      const Offset(150, 0),
    )).up();
    await inspected.settled();
    final List<Map<String, Object?>> keys = await inspected.keys(opacityPath);
    expect(keys, hasLength(2));
    expect(keys.first['compTime'], inExclusiveRange(moved.first, 2));
    expect(keys.first['value'], 60);
    expect(keys.first['out'], 'Bezier');
    expect(keys.last['compTime'], 2);
    await inspected.draws(1.5, 60);

    // A keyframe removed leaves the other.
    await inspected.oneStep(
      () => inspected.keyTimes(opacityPath),
      change: () =>
          inspected.tapIt(inInspector(find.byTooltip('Remove keyframe')).first),
      shown: () async => expect(
        inInspector(find.byTooltip('Remove keyframe')),
        findsOneWidget,
      ),
      after: () => inspected.draws(1.5, 20),
    );
    expect(await inspected.keyTimes(opacityPath), <double>[2]);

    // An effect applied from the engine's own list turns the red solid to its opposite.
    Future<void> addEffect(String name, {Future<void> Function()? after}) =>
        inspected.oneStep(
          inspected.effectNames,
          change: () async {
            await inspected.tapIt(inInspector(find.byTooltip('Add effect')));
            await until(tester, find.byType(TextField));
            type(tester, name);
            await until(tester, find.widgetWithText(ListTile, name));
            await inspected.tapIt(find.widgetWithText(ListTile, name));
            await waitFor(
              tester,
              () => find.byType(BottomSheet).evaluate().isEmpty,
              'the sheet that closes',
            );
          },
          shown: () async => expect(
            inInspector(find.widgetWithText(ExpansionTile, name)),
            findsOneWidget,
          ),
          after: after,
        );

    await playheadAt(0);
    await inspected.draws(0.5, 20);
    await addEffect(
      'Invert',
      after: () => inspected.draws(0.5, 20, inverted: true),
    );
    expect(await inspected.effectNames(), <String>['Invert']);
    await addEffect('Gaussian Blur');
    expect(await inspected.effectNames(), <String>['Invert', 'Gaussian Blur']);

    // Ordered, as the engine's own list says: the frame would be the same either way.
    await inspected.oneStep(
      inspected.effectNames,
      change: () =>
          inspected.tapIt(inInspector(find.byTooltip('Move Gaussian Blur up'))),
      shown: () async => expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: inInspector(find.byTooltip('Move Gaussian Blur up')),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNull,
        reason: 'the blur is at the top',
      ),
    );
    expect(await inspected.effectNames(), <String>['Gaussian Blur', 'Invert']);

    // The blur's own property is changed in the inspector, by the path it has now.
    const String blurriness = 'effects/#1/blurriness';
    await inspected.tapIt(
      inInspector(find.widgetWithText(ExpansionTile, 'Gaussian Blur')),
    );
    await until(tester, inspected.inView(blurriness, find.byType(NumberCell)));
    await inspected.typeInto(
      inspected.inView(blurriness, find.byType(NumberCell)),
      '5',
    );
    await inspected.settled();
    await inspected.shows(blurriness, '5');
    expect(await inspected.valueOf(blurriness), 5);

    // Removed, one by one.
    await inspected.oneStep(
      inspected.effectNames,
      change: () =>
          inspected.tapIt(inInspector(find.byTooltip('Remove Invert'))),
      shown: () async => expect(
        inInspector(find.widgetWithText(ExpansionTile, 'Invert')),
        findsNothing,
      ),
      after: () => inspected.draws(0.5, 20),
    );
    expect(await inspected.effectNames(), <String>['Gaussian Blur']);
    await inspected.tapIt(inInspector(find.byTooltip('Remove Gaussian Blur')));
    await inspected.settled();
    expect(inInspector(find.text('No effects')), findsOneWidget);
    expect(await inspected.effectNames(), isEmpty);

    // A purge of the history closes every slice that holds an id. The pane reads on, and what is
    // done in it is made.
    await answered(engine.edit.purgeUndo(), 'the history purged');
    await answered(inspected.document.refresh(), 'the refreshed document');
    await until(tester, cell);
    await inspected.typeInto(cell, '35');
    await inspected.settled();
    await inspected.shows(opacityPath, '35');
    expect(await inspected.valueOf(opacityPath), 35);
    expect(tester.takeException(), isNull);
  });

  boundedTestWidgets(
    'a text, a layer, a choice and a colour of a group deep in an '
    'effect are changed, each as one step, an expression\'s value is shown, '
    'and the engine holds each',
    (WidgetTester tester) async {
      final Inspected inspected = await Inspected.begin(
        tester,
        Directory('${scratch.path}/projects'),
        'Kinds',
        (EffectsEngine engine) async {
          await answered(
            engine.layer.newSolid(
              name: 'Behind',
              color: const RgbColor(0, 0, 1),
              width: 320,
              height: 180,
            ),
            'the added solid layer',
          );
          return answered(
            engine.layer.newText(text: 'One'),
            'the text layer, made',
          );
        },
      );
      final EffectsEngine engine = inspected.engine;
      for (final String effect in <String>['3D Layer Instance', 'Basic Text']) {
        await answered(
          engine.effect.apply(
            effect: ItemReference.name(effect),
            layers: <int>[inspected.layer],
          ),
          'the effect applied',
        );
      }

      /// Opens the tile called [title].
      Future<void> openTile(String title) async {
        await until(
          tester,
          inInspector(find.widgetWithText(ExpansionTile, title)),
        );
        await inspected.tapIt(
          inInspector(
            find
                .descendant(
                  of: find.widgetWithText(ExpansionTile, title).last,
                  matching: find.text(title),
                )
                .first,
          ),
        );
        await settleFrames(tester, 'the $title tile, opened');
      }

      // The layer's own text, with a line of its own.
      const String source = 'text/sourceText';
      await openTile('Text');
      await until(tester, inspected.view(source));
      await inspected.shows(source, 'One');
      await inspected.oneStep(
        () => inspected.valueOf(source),
        change: () => inspected.typeInto(
          inspected.inView(source, find.text('One')),
          'One\nand two',
        ),
        shown: () => inspected.shows(source, 'One\nand two'),
      );
      expect(await inspected.valueOf(source), 'One\nand two');
      await openTile('Text');

      // A layer, by its name.
      const String named = 'effects/#1/layer';

      /// Opens the menu of the dropdown of the property at [path] and taps [choice] of
      /// its options. The options are a route opened above the workspace, not rows of
      /// the inspector's, so [choice] is counted across the whole screen; `.last` is
      /// the menu's own option, since the button and, on the wide layout, the
      /// timeline beside the pane can show the same word.
      Future<void> pick(String path, String choice) async {
        await inspected.tapIt(
          inspected.inView(path, find.byType(DropdownButton<PropertyOption>)),
        );
        await until(tester, find.text(choice));
        await tester.tap(find.text(choice).last);
        await settleFrames(tester, 'the choice $choice, taken');
      }

      final int behind =
          (await answered(
                inspected.document.engine.get(
                  path: opacityPath,
                  layer: const ItemReference.name('Behind'),
                  comp: ItemReference.number(inspected.comp),
                ),
                'the property read',
              ))['layer']!
              as int;
      await openTile('3D Layer Instance');
      await until(tester, inspected.view(named));
      expect(await inspected.valueOf(named), isNull);
      await inspected.oneStep(
        () => inspected.valueOf(named),
        change: () => pick(named, 'Behind'),
        shown: () => inspected.shows(named, 'Behind'),
      );
      expect(await inspected.valueOf(named), behind);
      await pick(named, 'None');
      await inspected.settled();
      await inspected.shows(named, 'None');
      expect(await inspected.valueOf(named), isNull);
      await openTile('3D Layer Instance');

      // A choice, and a colour of a group the tree is read no deeper than when it is opened.
      const String alignment = 'effects/#2/alignment';
      const String fill = 'effects/#2/fillAndStroke/fillColor';
      await openTile('Basic Text');
      await until(tester, inspected.view(alignment));
      await inspected.oneStep(
        () => inspected.valueOf(alignment),
        change: () => pick(alignment, 'Right'),
        shown: () => inspected.shows(alignment, 'Right'),
      );
      expect(await inspected.valueOf(alignment), 2);
      await openTile('Fill and Stroke');
      await until(tester, inspected.view(fill));
      await inspected.oneStep(
        () => inspected.valueOf(fill),
        change: () => inspected.typeInto(
          inspected.inView(fill, find.widgetWithText(NumberCell, 'g 0')),
          '0.5',
        ),
        shown: () => inspected.shows(fill, 'g 0.5'),
      );
      expect(await inspected.valueOf(fill), <Object?>[1, 0.5, 0, 1]);

      // What an expression gives is shown beside the value the property holds, which is what is
      // changed.
      const String rotation = 'transform/rotation';
      await answered(
        engine.prop.setExpression(
          layer: ItemReference.number(inspected.layer),
          path: rotation,
          expression: 'value + 45',
        ),
        'the expression value + 45, applied',
      );
      await answered(inspected.document.refresh(), 'the refreshed document');
      await inspected.shows(rotation, 'Its expression gives 45');
      await inspected.typeInto(
        inspected.inView(rotation, find.byType(NumberCell)),
        '5',
      );
      await inspected.settled();
      await inspected.shows(rotation, 'Its expression gives 50');
      expect(await inspected.valueOf(rotation), 5);
      await answered(
        engine.prop.setExpression(
          layer: ItemReference.number(inspected.layer),
          path: rotation,
          expression: 'nothing(',
        ),
        'the expression that does not parse, applied',
      );
      final Object? why = (await inspected.property(
        rotation,
      ))['expressionError'];
      expect(why, isA<String>());
      await answered(inspected.document.refresh(), 'the refreshed document');
      await inspected.shows(rotation, why! as String);
      expect(tester.takeException(), isNull);
    },
  );
}
