// The example editor's inspector on a device, over a running EffectCraft engine: a value is dragged
// and typed, a keyframe is added, moved and removed, an effect is applied, ordered and removed, and
// a property of each kind is changed. The engine's own state is read after every change; its own
// frame is read at the seconds each case names. The edits taken one at a time through one undo and
// one redo — the drag, the typed value, a keyframe added, moved and removed, an effect applied,
// ordered and removed, a text changed — are each held to be one step of the history; a drag taken
// from the finger and a refusal are held to add no step at all. Nothing here asks which platform it
// runs on.
//
// The editor's preview pane is ED-3's and is not built yet, so what it will show is read here as it
// will read it: the typed frame call (`EffectsEngine.frameBytes`) of the composition, at the seconds
// each case names. A frame that changes as the property does, with the state the engine answers
// saying the same, is the preview and the engine agreeing; ED-3 shows that frame in a
// widget, and its own test holds that the widget shows it.

import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/editor_app.dart';
import 'package:effects_dart_example/editor/inspector/number_cell.dart';
import 'package:effects_dart_example/editor/inspector/property_row.dart';
import 'package:effects_dart_example/editor/inspector/value_words.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_steps.dart';
import 'support.dart' show patience, Pixel, pixelOf;

/// The path of the layer's opacity.
const String opacityPath = 'transform/opacity';

/// The pixels across the longest side of the frames compared: a small frame tells a change as well
/// as a large one.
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
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      EditorApp(
        environment: Future<EditorEnvironment>.value(
          EditorEnvironment(store: ProjectStore(projects)),
        ),
      ),
    );
    await makeProject(tester, name);
    final EffectsDocument document = (await EffectsDocument.running()).single;
    final EffectsEngine engine = document.engine;
    final Object? comp = await engine.comp.new_(
      name: 'Main',
      width: 640,
      height: 360,
      frameRate: 30,
      duration: 4,
    );
    final Object? layer = await make(engine);
    final Inspected inspected = Inspected._(
      tester,
      document,
      ((comp! as Map<String, Object?>)['comp']! as num).toInt(),
      ((layer! as Map<String, Object?>)['layer']! as num).toInt(),
    );
    await engine.layer.select(layers: <int>[inspected.layer]);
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

  ItemReference get _comp => ItemReference.id(comp);
  ItemReference get _layer => ItemReference.id(layer);

  /// The view of the property at [path].
  Finder view(String path) => find.byWidgetPredicate(
    (Widget widget) => widget is PropertyView && widget.node.path == path,
  );

  /// What [finder] finds in the view of the property at [path].
  Finder inView(String path, Finder finder) =>
      find.descendant(of: view(path), matching: finder);

  /// Taps [target], which a phone's pane scrolls to.
  Future<void> tapIt(Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
  }

  /// Puts a finger on [target] and moves it by [by] in [steps] steps.
  Future<TestGesture> press(Finder target, Offset by, {int steps = 12}) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    final TestGesture finger = await tester.startGesture(
      tester.getCenter(target),
    );
    for (var step = 0; step < steps; step++) {
      await finger.moveBy(by / steps.toDouble());
      await tester.pump(const Duration(milliseconds: 30));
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

  Future<Pixel> middleAt(double seconds) async {
    final FrameData frame = await engine.frameBytes(
      comp: _comp,
      time: seconds,
      maxSide: frameSide,
    );
    return pixelOf(frame, frame.width ~/ 2, frame.height ~/ 2);
  }

  /// Draws on until [known] holds, asking the engine each time: a call reaches the engine when it
  /// reaches it, and no fixed number of draws says when an accepted answer has come.
  Future<void> untilEngine(Future<bool> Function() known, String what) async {
    final Stopwatch waited = Stopwatch()..start();
    while (!await known()) {
      if (waited.elapsed > patience) {
        throw TestFailure('$what never came');
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<Map<String, Object?>> property(String path) =>
      engine.get(path: path, layer: _layer, comp: _comp);

  Future<Object?> valueOf(String path) async => (await property(path))['value'];

  Future<double> numberOf(String path) async =>
      ((await valueOf(path))! as num).toDouble();

  Future<List<double>> keyTimes(String path) async => <double>[
    for (final Object? key in (await property(path))['keys']! as List<Object?>)
      ((key! as Map<String, Object?>)['compTime']! as num).toDouble(),
  ];

  /// The names of the layer's effects, in their order.
  Future<List<String>> effectNames() async {
    final Map<String, Object?> layerTree = await engine.props(
      layer: _layer,
      comp: _comp,
      depth: 2,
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
    await document.refresh();
    return document.history.value!.current;
  }

  /// Does [change] and waits for [shown], and holds it to be one step: one undo gives back what
  /// [state] answered before it, and one redo what it answered after.
  Future<void> oneStep(
    Future<Object?> Function() state, {
    required Future<void> Function() change,
    required Future<void> Function() shown,
  }) async {
    final Object? before = await state();
    final int stepsBefore = await steps();
    await change();
    await shown();
    // A drag's last call may be answered after what it asks for shows.
    await tester.pumpAndSettle();
    final Object? after = await state();
    expect(after, isNot(before));
    expect(await steps(), stepsBefore + 1);
    await engine.edit.undo();
    expect(await state(), before);
    await engine.edit.redo();
    expect(await state(), after);
    await document.refresh();
    await tester.pumpAndSettle();
    await shown();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  setUp(() => scratch = Directory.systemTemp.createTempSync('inspector-'));
  tearDown(() => scratch.deleteSync(recursive: true));

  testWidgets('a value is dragged and typed, a keyframe is added, moved and '
      'removed, and an effect is applied, ordered and removed, with the '
      'engine\'s state after every change, its frame at the seconds named, '
      'and the edits each one undo and one redo', (WidgetTester tester) async {
    // A composition of one red solid in the middle of it.
    final Inspected inspected = await Inspected.begin(
      tester,
      Directory('${scratch.path}/projects'),
      'Inspected',
      (EffectsEngine engine) => engine.layer.newSolid(
        name: 'Fill',
        color: const RgbColor(1, 0, 0),
        width: 320,
        height: 180,
      ),
    );
    final EffectsEngine engine = inspected.engine;
    // The layer's own time is not the composition's, so a keyframe is at one time on each.
    await engine.layer.timing(layers: <int>[inspected.layer], start: 0.5);
    final Finder cell = inspected.inView(opacityPath, find.byType(NumberCell));
    expect(find.text('Fill'), findsOneWidget);
    await inspected.shows(opacityPath, '100');

    // A value dragged: the engine's frame gets darker, its property says what the cell says, and
    // the whole drag is one step of the history.
    final Pixel untouched = await inspected.middleAt(0.5);
    expect(untouched.r, greaterThan(200));
    await inspected.oneStep(
      () => inspected.valueOf(opacityPath),
      change: () async =>
          (await inspected.press(cell, const Offset(-96, 0))).up(),
      shown: () => inspected.untilEngine(() async {
        // The pane and the engine are read again and again until they say one value: the last
        // call of the drag is in the engine's answer, not in a fixed number of draws.
        final double held = await inspected.numberOf(opacityPath);
        return inspected
            .inView(opacityPath, find.text(shortNumber(held)))
            .evaluate()
            .isNotEmpty;
      }, 'the pane at the value the engine holds'),
    );
    final double scrubbed = await inspected.numberOf(opacityPath);
    expect(scrubbed, lessThan(100));
    final Pixel scrubbedFrame = await inspected.middleAt(0.5);
    expect(scrubbedFrame.r, lessThan(untouched.r));

    // A drag that is taken from the finger leaves nothing of it, on the document or in its
    // history. The cancel comes only once the engine has taken what the drag sent: a cancel
    // before that would be nothing to take back, and would prove the gesture nothing.
    // What is cancelled is a change the engine has taken: the pane can show a value the engine has
    // not answered to yet, and a cancel before that acceptance would undo nothing and prove
    // nothing. The engine holding a different opacity is the acceptance: the engine gives every
    // change it takes one step of its own, and one undo plus one more value than before the
    // cancel — both held just after it — is that one step and no other. The history cannot be
    // asked between the finger and the cancel: nothing tells the document's door that a history
    // read reads, so asking it there is a call beside the gesture, and the gesture answers such a
    // one by leaving the document as it is — seen on the device: the pane's own words then say
    // the document may not be as it was, and the dragged value stands.
    final int before = await inspected.steps();
    final TestGesture taken = await inspected.press(cell, const Offset(-30, 0));
    await inspected.untilEngine(
      () async => (await inspected.numberOf(opacityPath)) != scrubbed,
      'the drag taken by the engine',
    );
    await taken.cancel();
    await inspected.shows(opacityPath, shortNumber(scrubbed));
    await inspected.untilEngine(
      () async =>
          (await inspected.numberOf(opacityPath)) == scrubbed &&
          (await inspected.steps()) == before,
      'the engine and its history back where the drag began',
    );

    // A value typed. The picture the dragged value gives is its own, taken while the engine
    // still holds it: a value typed must be seen to change it, not only to be typed.
    expect(
      scrubbed,
      isNot(60),
      reason:
          'the value typed is none the drag left, so one can tell the other',
    );
    await inspected.typeInto(cell, '60');
    await inspected.shows(opacityPath, '60');
    await inspected.untilEngine(
      () async => (await inspected.valueOf(opacityPath)) == 60,
      'the typed value at the engine',
    );
    final Pixel typed = await inspected.middleAt(0.5);
    expect(typed.r, inInclusiveRange(1, untouched.r - 1));
    expect(
      typed.r,
      isNot(scrubbedFrame.r),
      reason:
          'the frame answers the value typed, not the one the drag left behind: '
          'a frame that could not tell them apart would say nothing of the typing',
    );
    await inspected.oneStep(
      () => inspected.valueOf(opacityPath),
      change: () => inspected.typeInto(cell, '5e1'),
      shown: () => inspected.shows(opacityPath, '50'),
    );
    await inspected.typeInto(cell, '60');
    await inspected.shows(opacityPath, '60');

    // A value the engine refuses is told in its own words and put back, and nothing of it is left
    // on the history.
    final int refusedFrom = await inspected.steps();
    for (final String text in <String>['abc', '50,5', 'Infinity']) {
      String? words;
      try {
        await engine.prop.set_(
          layer: inspected.layer,
          path: opacityPath,
          value: text,
          extra: <String, Object?>{'comp': inspected.comp},
        );
      } on CraftException catch (refused) {
        words = refused.message;
      }
      expect(words, isNotNull);
      await inspected.typeInto(cell, text);
      await inspected.shows(opacityPath, words!);
      await inspected.shows(opacityPath, '60');
      expect(await inspected.valueOf(opacityPath), 60);
    }
    expect(await inspected.steps(), refusedFrom);

    // A keyframe at one second, and another at two with a value of its own.
    Future<void> playheadAt(double seconds) async {
      await engine.time.set_(time: seconds);
      await inspected.document.refresh();
      // Drawn, so that what is tapped next holds the playhead the slices now say.
      await tester.pump(const Duration(milliseconds: 100));
    }

    await playheadAt(1);
    final Pixel beforeFirstKey = await inspected.middleAt(1);
    await inspected.oneStep(
      () => inspected.keyTimes(opacityPath),
      change: () => inspected.tapIt(
        inspected.inView(
          opacityPath,
          find.byTooltip('Add keyframe at the playhead'),
        ),
      ),
      shown: () => inspected.shows(opacityPath, '1 s: 60'),
    );
    expect(await inspected.keyTimes(opacityPath), <double>[1]);
    expect(
      (await inspected.middleAt(1)).r,
      beforeFirstKey.r,
      reason:
          'the keyframe took the value the property held where the playhead '
          'stood: the picture there stands as it did before the keyframe, '
          'neither darker nor brighter',
    );
    await playheadAt(2);
    await inspected.typeInto(cell, '20');
    await inspected.shows(opacityPath, '2 s: 20');
    expect(await inspected.keyTimes(opacityPath), <double>[1, 2]);
    final Pixel atOne = await inspected.middleAt(1);
    final Pixel atTwo = await inspected.middleAt(2);
    final Pixel between = await inspected.middleAt(1.5);
    expect(atTwo.r, lessThan(atOne.r));
    expect(between.r, inExclusiveRange(atTwo.r, atOne.r));

    // The first keyframe is dragged to the right: the engine moves it, and the frame between the
    // two is no longer the one it was.
    await inspected.oneStep(
      () => inspected.keyTimes(opacityPath),
      change: () async => (await inspected.press(
        find.text('1 s: 60'),
        // Less than the second between the two, whatever the platform takes of it for its slop.
        const Offset(45, 0),
      )).up(),
      shown: () async {
        for (var frame = 0; frame < 10; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final double at = (await inspected.keyTimes(opacityPath)).first;
        await inspected.shows(opacityPath, '${shortNumber(at)} s: 60');
      },
    );
    final List<double> moved = await inspected.keyTimes(opacityPath);
    expect(moved.first, inExclusiveRange(1, 2));
    expect(moved.last, 2);
    expect((await inspected.middleAt(1.5)).r, isNot(between.r));

    // Dragged over the other, it stays before it, and its interpolation stays its own.
    await engine.keys.select(
      keys: InspectorController.keySelection(
        layer: inspected.layer,
        path: opacityPath,
        time: moved.first,
      ),
      timeBase: KeysSelectTimeBase.comp,
    );
    await engine.keys.toggleHold();
    await (await inspected.press(
      find.text('${shortNumber(moved.first)} s: 60'),
      const Offset(150, 0),
    )).up();
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final List<Object?> keys =
        (await inspected.property(opacityPath))['keys']! as List<Object?>;
    expect(keys, hasLength(2));
    expect(
      keys.first,
      isA<Map<String, Object?>>()
          .having(
            (Map<String, Object?> key) => key['compTime'],
            'its time',
            allOf(greaterThan(moved.first), lessThan(2)),
          )
          .having((Map<String, Object?> key) => key['out'], 'out', 'Hold')
          .having((Map<String, Object?> key) => key['value'], 'value', 60),
    );

    // A keyframe removed leaves the other.
    await inspected.oneStep(
      () => inspected.keyTimes(opacityPath),
      change: () => inspected.tapIt(find.byTooltip('Remove keyframe').first),
      shown: () => waitFor(
        tester,
        () => find.byTooltip('Remove keyframe').evaluate().length == 1,
        'the keyframe removed',
      ),
    );
    expect(await inspected.keyTimes(opacityPath), <double>[2]);

    // An effect applied from the engine's own list turns the red solid to its opposite.
    Future<void> addEffect(String name) => inspected.oneStep(
      inspected.effectNames,
      change: () async {
        await inspected.tapIt(find.byTooltip('Add effect'));
        await until(tester, find.byType(TextField));
        await tester.enterText(find.byType(TextField), name);
        await until(tester, find.widgetWithText(ListTile, name));
        await inspected.tapIt(find.widgetWithText(ListTile, name));
        await waitFor(
          tester,
          () => find.byType(BottomSheet).evaluate().isEmpty,
          'the sheet that closes',
        );
      },
      shown: () => waitFor(
        tester,
        () => find.widgetWithText(ExpansionTile, name).evaluate().isNotEmpty,
        '$name in the inspector',
      ),
    );

    await playheadAt(0);
    final Pixel plain = await inspected.middleAt(0.5);
    await addEffect('Invert');
    expect(await inspected.effectNames(), <String>['Invert']);
    final Pixel inverted = await inspected.middleAt(0.5);
    expect(inverted.r, lessThan(plain.r));
    expect(inverted.g, greaterThan(plain.g));
    await addEffect('Gaussian Blur');
    expect(await inspected.effectNames(), <String>['Invert', 'Gaussian Blur']);

    // Ordered: the blur goes to the top, as the engine's own list says.
    await inspected.oneStep(
      inspected.effectNames,
      change: () => inspected.tapIt(find.byTooltip('Move Gaussian Blur up')),
      shown: () => waitFor(
        tester,
        () => find
            .byWidgetPredicate(
              (Widget widget) =>
                  widget is IconButton &&
                  widget.tooltip == 'Move Gaussian Blur up' &&
                  widget.onPressed == null,
            )
            .evaluate()
            .isNotEmpty,
        'the blur at the top',
      ),
    );
    expect(await inspected.effectNames(), <String>['Gaussian Blur', 'Invert']);

    // The blur's own property is changed in the inspector, by the path it has now.
    const String blurriness = 'effects/#1/blurriness';
    await inspected.tapIt(find.widgetWithText(ExpansionTile, 'Gaussian Blur'));
    await until(tester, inspected.inView(blurriness, find.byType(NumberCell)));
    await inspected.typeInto(
      inspected.inView(blurriness, find.byType(NumberCell)),
      '5',
    );
    await inspected.shows(blurriness, '5');
    expect(await inspected.valueOf(blurriness), 5);

    // Removed, one by one, until the frame is the plain one again.
    await inspected.oneStep(
      inspected.effectNames,
      change: () => inspected.tapIt(find.byTooltip('Remove Invert')),
      shown: () => waitFor(
        tester,
        () => find.widgetWithText(ExpansionTile, 'Invert').evaluate().isEmpty,
        'the effect removed',
      ),
    );
    expect(await inspected.effectNames(), <String>['Gaussian Blur']);
    expect((await inspected.middleAt(0.5)).r, plain.r);
    await inspected.tapIt(find.byTooltip('Remove Gaussian Blur'));
    await until(tester, find.text('No effects'));
    expect(await inspected.effectNames(), isEmpty);

    // A purge of the history closes every slice that holds an id, and the inspector reads on.
    await engine.edit.purgeUndo();
    await inspected.document.refresh();
    await until(tester, inspected.inView(opacityPath, find.byType(NumberCell)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a text, a layer, a choice and a colour of a group deep in an '
      'effect are changed, an expression\'s value is shown, and the engine '
      'holds each', (WidgetTester tester) async {
    final Inspected inspected = await Inspected.begin(
      tester,
      Directory('${scratch.path}/projects'),
      'Kinds',
      (EffectsEngine engine) async {
        await engine.layer.newSolid(
          name: 'Behind',
          color: const RgbColor(0, 0, 1),
          width: 320,
          height: 180,
        );
        return engine.layer.newText(text: 'One');
      },
    );
    final EffectsEngine engine = inspected.engine;
    for (final String effect in <String>['3D Layer Instance', 'Basic Text']) {
      await engine.effect.apply(
        effect: ItemReference.name(effect),
        layers: <int>[inspected.layer],
      );
    }

    /// Opens the tile called [title].
    Future<void> openTile(String title) async {
      await until(tester, find.widgetWithText(ExpansionTile, title));
      await inspected.tapIt(
        find
            .descendant(
              of: find.widgetWithText(ExpansionTile, title).last,
              matching: find.text(title),
            )
            .first,
      );
      await tester.pumpAndSettle();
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
    Future<void> pick(String path, String choice) async {
      await inspected.tapIt(
        inspected.inView(path, find.byType(DropdownButton<PropertyOption>)),
      );
      await until(tester, find.text(choice));
      await tester.tap(find.text(choice).last);
      await tester.pumpAndSettle();
    }

    final int behind =
        (await inspected.document.engine.get(
              path: opacityPath,
              layer: const ItemReference.name('Behind'),
              comp: ItemReference.id(inspected.comp),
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
    await waitFor(
      tester,
      () => inspected
          .inView(named, find.byType(DropdownButton<PropertyOption>))
          .evaluate()
          .isNotEmpty,
      'the menu',
    );
    await inspected.document.refresh();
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
    await engine.prop.setExpression(
      layer: inspected.layer,
      path: rotation,
      expression: 'value + 45',
    );
    await inspected.document.refresh();
    await inspected.shows(rotation, 'Its expression gives 45');
    await inspected.typeInto(
      inspected.inView(rotation, find.byType(NumberCell)),
      '5',
    );
    await inspected.shows(rotation, 'Its expression gives 50');
    expect(await inspected.valueOf(rotation), 5);
    await engine.prop.setExpression(
      layer: inspected.layer,
      path: rotation,
      expression: 'nothing(',
    );
    final Object? why = (await inspected.property(rotation))['expressionError'];
    expect(why, isA<String>());
    await inspected.document.refresh();
    await inspected.shows(rotation, why! as String);
    expect(tester.takeException(), isNull);
  });
}
