// A long edit session on a device, over a real engine, through the document and every controller
// of the package: compositions and layers made, moved, trimmed, split and reordered, each of these
// timeline steps but a cancelled drag taken back by one undo and given again by its redo; values,
// keyframes, effects and expressions; text; undo and redo, jumps in the history and a branch; an id
// the engine gives out again after an undone creation; a background import; saves, a reopen and
// another project opened; an export with a read of the jobs sent while it renders; a play, a pause
// and a seek. After each step every slice of the document equals what the engine answers when it is
// asked another way, as `every_slice.dart` compares them: the document's own slices, and a slice of
// each composition, each layer's row and property tree, and each property of a tree the session
// edits or an effect holds, of everything the engine lists. A slice of what the engine no longer
// holds is closed. Nothing here asks the document to refresh, so a slice is current only if a round
// that followed its step read it, and a slice left stale fails the step that staled it, by the
// step's name. After the undo of a timeline step the engine answers what it answered before the
// step, and after its redo what it answered after it, as `expectSameDocument` holds the two: one
// undo took the whole step back. A keyframe removed in a composition that is not active leaves the
// active one, what is selected and the playheads as they were. Nothing in this file asks which
// platform it runs on.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/engine_platforms.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'every_slice.dart';
import 'support.dart';

const String sourceText = 'text/sourceText';

/// What the session holds of everything the engine lists: each layer's tree three groups deep,
/// which reaches the properties of an effect, and each property of it that the session edits or
/// that an effect holds.
final Listing everything = (
  depth: 3,
  holds: (String path) =>
      path.startsWith('effects/') ||
      const <String>{
        opacity,
        position,
        rotation,
        scale,
        sourceText,
      }.contains(path),
);

/// Frames that come as the event loop turns: a drag sends its next value as soon as the engine has
/// answered its last, as on a screen whose frames come faster than the engine answers.
final class EveryTurn implements FramePacer {
  const EveryTurn();

  @override
  void Function() nextFrame(void Function() onFrame) =>
      Timer(Duration.zero, onFrame).cancel;
}

/// Drags [gesture] through [values], each sent once the engine has answered the one before, and
/// ends it: one undo step, whatever the number of its calls.
Future<String?> drag<T extends Object>(
  DocumentGesture<T> gesture,
  List<T> values,
) async {
  for (final (int sent, T value) in values.indexed) {
    gesture.update(value);
    await waitUntil(
      () => gesture.answered > sent,
      'call ${sent + 1} of the drag, answered',
    );
  }
  return answered(gesture.end(), 'the drag\'s end');
}

/// One long edit session over [document]: after each step every slice it holds is held to what the
/// engine, [core], answers, and everything the engine lists that no slice holds yet is held from
/// then on.
final class Session {
  Session(this.document, this.core) : slices = Slices(document);

  final EffectsDocument document;
  final CraftEngine core;
  final Slices slices;

  /// How many steps the session has taken.
  int steps = 0;

  /// What the engine answered when every slice was last found to agree with it: after the last
  /// step, with the slices held after it.
  late EngineAnswers agreed;

  /// Takes the step [name] by [action], and then holds every slice to the engine, as [settle] does.
  /// A failure of [action]'s own is named by the step, as one of the comparison's is.
  Future<T> step<T>(
    String name,
    Future<T> Function() action, {
    bool anotherDocument = false,
  }) async {
    final String moment = 'step ${++steps}, $name';
    final T done;
    try {
      done = await action();
    } on TestFailure catch (failure, stack) {
      Error.throwWithStackTrace(
        TestFailure('$moment: ${failure.message}'),
        stack,
      );
    }
    await settle(moment, anotherDocument: anotherDocument);
    return done;
  }

  /// The step [name] that makes something by [making], which answers the id the engine gave it
  /// under [key].
  Future<int> make(
    String name,
    String key,
    Future<Object?> Function() making,
  ) => step(name, () async => asInt(asMap(await making())[key]));

  /// Waits until every slice equals what the engine answers and each slice of what the engine no
  /// longer holds has closed, each slice that holds an id where [anotherDocument] says the step
  /// replaced the project, as an open and a new project do and a save under any name does not, and
  /// fails naming [moment] and the last difference. Then holds a slice of everything the engine
  /// lists that none holds, and waits for those in turn.
  Future<void> settle(String moment, {bool anotherDocument = false}) async {
    agreed = await agreeing(
      slices,
      core,
      moment,
      everything: everything,
      anotherDocument: anotherDocument,
    );
    if (slices.holdEverything(agreed)) {
      agreed = await agreeing(
        slices,
        core,
        '$moment, with the slices held after it',
        everything: everything,
      );
    }
  }

  /// Takes the step [name] by [action], as [step] does, then one undo of it and its redo, each a
  /// step of its own: after the undo the engine answers what it answered before [action], and
  /// after the redo what it answered after it, as [expectSameDocument] holds them. So one undo
  /// took the whole of the step back, and the session goes on from the step.
  Future<T> takenBackWhole<T>(String name, Future<T> Function() action) async {
    final EngineAnswers before = agreed;
    final T done = await step(name, action);
    final EngineAnswers made = agreed;
    await step(
      'one undo of $name',
      () => answered(document.undo(), 'the undo'),
    );
    expectSameDocument(before, agreed, 'step $steps, one undo of $name');
    await step(
      'the redo of $name',
      () => answered(document.redo(), 'the redo'),
    );
    expectSameDocument(made, agreed, 'step $steps, the redo of $name');
    return done;
  }

  /// Steps back through every step the history holds, and forward again through each.
  Future<void> undoAndRedoAll() async {
    while (document.history.value!.canUndo) {
      await step(
        'undo of ${document.history.value!.currentStep.label}',
        () => answered(document.undo(), 'the undo'),
      );
    }
    while (document.history.value!.canRedo) {
      await step('a redo', () => answered(document.redo(), 'the redo'));
    }
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  boundedTest('after each step of a long edit session through every controller, every '
      'slice equals what the engine answers when it is asked another way, and '
      'every slice of what the engine no longer holds is closed', () async {
    final Directory scratch = Directory.systemTemp.createTempSync('session-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final String container = '${scratch.path}/container';
    final EffectsDocument document = await made(
      EffectsDocument.start(folders: foldersIn(container)),
      'the started document',
      end: (held) => held.dispose(),
    );
    final EffectsEngine engine = document.engine;
    final Session session = Session(
      document,
      (await answered(
        CraftEngine.running(noun: effectsNoun),
        'the running engines',
      )).single,
    );
    final TimelineController timeline = TimelineController(
      document,
      frames: const EveryTurn(),
    );
    addTearDown(timeline.dispose);
    final InspectorController inspector = InspectorController(
      document,
      frames: const EveryTurn(),
    );
    addTearDown(inspector.dispose);
    // The engine puts the active composition's playhead whatever composition a call names.
    Future<void> playheadAt(double seconds, String name) => session.step(
      name,
      () => answered(engine.time.set_(time: seconds), 'the playhead set'),
    );
    await session.settle('the document as it starts');

    // Two compositions, the second nested in the first, and a layer of each kind.
    final int main = await session.make(
      'Main made',
      'comp',
      () => answered(
        engine.comp.new_(
          name: 'Main',
          width: 640,
          height: 360,
          frameRate: 30,
          duration: 10,
        ),
        'the made composition',
      ),
    );
    final int back = await session.make(
      'a solid made',
      'layer',
      () => answered(
        engine.layer.newSolid(
          name: 'Back',
          color: const RgbColor(0.1, 0.2, 0.3),
        ),
        'the made layer',
      ),
    );
    final int front = await session.make(
      'a smaller solid made',
      'layer',
      () => answered(
        engine.layer.newSolid(
          name: 'Front',
          color: const RgbColor(0.8, 0.3, 0.2),
          width: 200,
          height: 120,
        ),
        'the made layer',
      ),
    );
    final int title = await session.make(
      'a text layer made',
      'layer',
      () => answered(engine.layer.newText(text: 'Title'), 'the made layer'),
    );
    final int handle = await session.make(
      'a null made',
      'layer',
      () => answered(engine.layer.newNull(name: 'Handle'), 'the made layer'),
    );
    final int inner = await session.make(
      'Inner made, the active composition as it is made',
      'comp',
      () => answered(
        engine.comp.new_(
          name: 'Inner',
          width: 320,
          height: 180,
          frameRate: 24,
          duration: 4,
        ),
        'the made composition',
      ),
    );
    final int fill = await session.make(
      'a solid made in Inner',
      'layer',
      () => answered(
        engine.layer.newSolid(
          name: 'Inner fill',
          color: const RgbColor(0.5, 0.25, 0.1),
        ),
        'the made layer',
      ),
    );
    await playheadAt(1, 'Inner\'s playhead put at 1 s');
    await session.step(
      'Main opened',
      () => answered(
        engine.comp.open(comp: ItemReference.number(main)),
        'the opened composition',
      ),
    );
    final int nested = await session.make(
      'Inner nested in Main',
      'layer',
      () => answered(
        engine.layer.addItem(item: ItemReference.number(inner)),
        'the made layer',
      ),
    );
    await playheadAt(2, 'Main\'s playhead put at 2 s');
    await session.step(
      'Main\'s work area set',
      () =>
          answered(engine.comp.workArea(start: 1, end: 8), 'the work area set'),
    );
    await session.step(
      'Front parented to the null',
      () => answered(
        engine.layer.setParent(
          layers: <ItemReference>[ItemReference.number(front)],
          parent: handle,
        ),
        'the parent set',
      ),
    );
    await session.step(
      'Back renamed',
      () => answered(
        engine.layer.rename(
          layer: ItemReference.number(back),
          name: 'Backdrop',
        ),
        'the renamed layer',
      ),
    );
    await session.step(
      'two layers selected',
      () => answered(
        engine.layer.select(
          layers: <ItemReference>[
            ItemReference.number(back),
            ItemReference.number(front),
          ],
        ),
        'the selection',
      ),
    );

    // The timeline's calls and drags.
    await session.takenBackWhole(
      'Front moved half a second later',
      () => answered(
        timeline.move(composition: main, layers: <int>[front], by: 0.5),
        'the move',
      ),
    );
    await session.takenBackWhole(
      'the backdrop moved to start at 1 s',
      () => answered(
        timeline.move(composition: main, layers: <int>[back], to: 1),
        'the move',
      ),
    );
    await session.takenBackWhole(
      'Front trimmed at both ends',
      () => answered(
        timeline.trim(
          composition: main,
          layers: <int>[front],
          inPoint: 1,
          outPoint: 8,
        ),
        'the trim',
      ),
    );
    await session.takenBackWhole(
      'the backdrop trimmed by amounts',
      () => answered(
        timeline.trim(
          composition: main,
          layers: <int>[back],
          inBy: 0.5,
          outBy: -1,
        ),
        'the trim',
      ),
    );
    await session.takenBackWhole(
      'the title reordered to the top',
      () => answered(
        timeline.reorder(composition: main, layers: <int>[title], index: 1),
        'the reorder',
      ),
    );
    await session.takenBackWhole(
      'the null reordered above the backdrop',
      () => answered(
        timeline.reorder(composition: main, layers: <int>[handle], above: back),
        'the reorder',
      ),
    );
    await session.takenBackWhole(
      'the nested composition sent to the back',
      () => answered(
        timeline.reorder(
          composition: main,
          layers: <int>[nested],
          to: LayerArrangeTo.back,
        ),
        'the reorder',
      ),
    );
    final int half = (await session.takenBackWhole(
      'the backdrop split at the playhead',
      () => answered(
        timeline.split(composition: main, layers: <int>[back]),
        'the split',
      ),
    )).single;
    await session.takenBackWhole(
      'Front dragged later',
      () => drag(
        timeline.beginMove(
          composition: main,
          layers: <int>[front],
          frameRate: 30,
        ),
        <double>[0.1, 0.2, 0.5],
      ),
    );
    await session.takenBackWhole(
      'the title\'s start dragged',
      () => drag(
        timeline.beginTrimIn(
          composition: main,
          layers: <int>[title],
          frameRate: 30,
        ),
        <double>[0.5, 1],
      ),
    );
    await session.takenBackWhole(
      'the starts of the title and the null dragged earlier, the null held at '
      'the composition\'s start and the title going on, then back a little',
      () => drag(
        timeline.beginTrimIn(
          composition: main,
          layers: <int>[title, handle],
          frameRate: 30,
        ),
        <double>[-0.5, -0.25],
      ),
    );
    await session.takenBackWhole(
      'the end of Front dragged earlier',
      () => drag(
        timeline.beginTrimOut(
          composition: main,
          layers: <int>[front],
          frameRate: 30,
        ),
        <double>[-0.5, -1],
      ),
    );
    await session.step(
      'the end of the split\'s half dragged and cancelled',
      () async {
        final DocumentGesture<double> gesture = timeline.beginTrimOut(
          composition: main,
          layers: <int>[half],
          frameRate: 30,
        )..update(-1);
        await waitUntil(
          () => gesture.answered > 0,
          'the drag\'s call, answered',
        );
        expect(
          await answered(gesture.cancel(), 'the cancelled drag'),
          isTrue,
          reason: 'the cancel took the drag\'s own step back',
        );
      },
    );

    // A value of a layer of Main set through the inspector, as one step.
    Future<void> setValue(String name, int layer, String path, Object value) =>
        session.step(
          name,
          () => answered(
            inspector.setValue(
              composition: main,
              layer: layer,
              path: path,
              value: value,
            ),
            'the value set',
          ),
        );

    // Values, keyframes on both clocks and one moved, on a layer of each kind.
    for (final (int at, int layer) in <int>[
      front,
      title,
      handle,
      nested,
    ].indexed) {
      await setValue('the opacity of $layer set', layer, opacity, 40 + at);
      await setValue('the position of $layer set', layer, position, <num>[
        100 + 10 * at,
        80,
        0,
      ]);
      await setValue(
        'the rotation of $layer set',
        layer,
        rotation,
        15 * (at + 1),
      );
      await session.step(
        'a keyframe of the scale of $layer, on its own clock',
        () => answered(
          inspector.addKeyframe(
            composition: main,
            layer: layer,
            path: scale,
            time: 0.5,
            value: <num>[50, 50, 100],
          ),
          'the keyframe added',
        ),
      );
      await session.step(
        'a keyframe of the scale of $layer, on the composition\'s clock',
        () => answered(
          inspector.addKeyframe(
            composition: main,
            layer: layer,
            path: scale,
            time: 3,
            clock: KeyClock.composition,
            value: <num>[120, 120, 100],
          ),
          'the keyframe added',
        ),
      );
      await session.step(
        'the second keyframe of the scale of $layer moved',
        () => answered(
          inspector.moveKeyframe(
            composition: main,
            layer: layer,
            path: scale,
            from: 3,
            to: 4,
            clock: KeyClock.composition,
          ),
          'the keyframe moved',
        ),
      );
    }

    // Effects, whose paths are their places, and expressions.
    Future<AddedEffect> blurFront(String name) => session.step(
      name,
      () => answered(
        inspector.addEffect(
          composition: main,
          layer: front,
          effect: 'Gaussian Blur',
        ),
        'the effect added',
      ),
    );
    final AddedEffect blur = await blurFront('a blur added to Front');
    await setValue(
      'the blur\'s blurriness set',
      front,
      '${blur.path}/blurriness',
      12,
    );
    final AddedEffect second = await blurFront('a second blur added');
    await session.step(
      'the second blur moved first, so each path names the other blur',
      () => answered(
        inspector.reorderEffect(
          composition: main,
          layer: front,
          effect: second.uid,
          index: 1,
        ),
        'the reorder',
      ),
    );
    await session.step(
      'the first blur removed',
      () => answered(
        inspector.removeEffect(
          composition: main,
          layer: front,
          effect: blur.uid,
        ),
        'the removal',
      ),
    );
    for (final (String name, String expression) in <(String, String)>[
      ('an expression of the rotation', 'time * 30'),
      ('an expression that fails as it is evaluated', 'thisLayer.nothing'),
    ]) {
      await session.step(
        name,
        () => answered(
          inspector.setExpression(
            composition: main,
            layer: front,
            path: rotation,
            expression: expression,
          ),
          'the expression set',
        ),
      );
    }
    for (final bool enabled in <bool>[false, true]) {
      await session.step(
        'the expression switched ${enabled ? 'on' : 'off'}',
        () => answered(
          inspector.setExpressionEnabled(
            composition: main,
            layer: front,
            path: rotation,
            enabled: enabled,
          ),
          'the expression switched',
        ),
      );
    }
    await session.step(
      'the opacity of Front dragged',
      () => drag(
        inspector.beginValue(
          composition: main,
          layer: front,
          path: opacity,
          from: 40,
        ),
        <Object>[45, 60, 75],
      ),
    );
    await session.step(
      'a keyframe of the scale of Front dragged',
      () => drag(
        inspector.beginKeyframeMove(
          composition: main,
          layer: front,
          path: scale,
          from: 4,
          clock: KeyClock.composition,
        ),
        <double>[5, 6],
      ),
    );
    await session.step(
      'the first keyframe of the scale of Front removed',
      () => answered(
        inspector.removeKeyframe(
          composition: main,
          layer: front,
          path: scale,
          time: 0.5,
        ),
        'the removal',
      ),
    );
    await session.step(
      'a keyframe of the opacity of Front at the playhead',
      () => answered(
        inspector.addKeyframe(
          composition: main,
          layer: front,
          path: opacity,
          time: 2,
          clock: KeyClock.composition,
        ),
        'the keyframe added',
      ),
    );

    // A keyframe of Main removed while Inner is active, with a keyframe of its own selected: an
    // editor that shows Inner goes on showing it as it was.
    await session.step(
      'Inner opened',
      () => answered(
        engine.comp.open(comp: ItemReference.number(inner)),
        'the opened composition',
      ),
    );
    await session.step(
      'a keyframe of the opacity of Inner\'s solid',
      () => answered(
        inspector.addKeyframe(
          composition: inner,
          layer: fill,
          path: opacity,
          time: 2,
        ),
        'the keyframe added',
      ),
    );
    await session.step(
      'that keyframe selected',
      () => answered(
        engine.keys.select(
          keys: <Object?>[
            <String, Object?>{
              'layer': ItemReference.id(fill),
              'path': opacity,
              'time': 2,
            },
          ],
          timeBase: KeysSelectTimeBase.layer,
        ),
        'the selection',
      ),
    );
    List<double> titleKeys() => <double>[
      for (final PropertyKeyframe key
          in session
              .slices
              .properties[(comp: main, layer: title, path: scale)]!
              .value!
              .keys)
        key.layerTime,
    ];
    (ActiveCompositionState?, SelectionState?, PlayheadState?) shownNow() => (
      document.activeComposition.value,
      document.selection.value,
      document.playhead.value,
    );
    final (
      ActiveCompositionState? active,
      SelectionState? selection,
      PlayheadState? playhead,
    ) = shownNow();
    expect(active!.active, inner);
    expect(selection!.active.keys, hasLength(1));
    expect(
      playhead!.secondsOf(inner),
      2,
      reason:
          'the engine moved it with the playhead of Main, which holds Inner',
    );
    final List<double> titleKeysBefore = titleKeys();
    expect(titleKeysBefore, hasLength(2));
    expect(titleKeysBefore.first, 0.5);
    void expectInnerStillShown(String moment, {required List<double> keys}) {
      expect(titleKeys(), keys, reason: moment);
      expect(shownNow(), (active, selection, playhead), reason: moment);
    }

    final KeyframeTime removed = await session.step(
      'the first keyframe of the scale of the title removed while Inner is '
      'active',
      () => answered(
        inspector.removeKeyframe(
          composition: main,
          layer: title,
          path: scale,
          time: 0.5,
        ),
        'the removal',
      ),
    );
    expect(removed.layer, 0.5);
    final List<double> titleKeysLeft = titleKeysBefore.sublist(1);
    expectInnerStillShown('the removal', keys: titleKeysLeft);
    await session.step(
      'one undo of the removal while Inner is active',
      () => answered(document.undo(), 'the undo'),
    );
    expectInnerStillShown('its undo', keys: titleKeysBefore);
    await session.step(
      'the redo of the removal while Inner is active',
      () => answered(document.redo(), 'the redo'),
    );
    expectInnerStillShown('its redo', keys: titleKeysLeft);
    await session.step(
      'Main opened again',
      () => answered(
        engine.comp.open(comp: ItemReference.number(main)),
        'the opened composition',
      ),
    );

    // Text.
    for (final String words in <String>['Hello', 'A long session', 'Done']) {
      await session.step(
        'the title made to say "$words"',
        () => answered(
          engine.layer.setText(layer: ItemReference.number(title), text: words),
          'the text set',
        ),
      );
    }
    final int caption = await session.make(
      'a second text layer made',
      'layer',
      () => answered(engine.layer.newText(text: 'Caption'), 'the made layer'),
    );
    await session.step(
      'the caption made to say something else',
      () => answered(
        engine.layer.setText(
          layer: ItemReference.number(caption),
          text: 'Every slice',
        ),
        'the text set',
      ),
    );

    // Rounds of values on every layer of Main.
    for (int round = 1; round <= 5; round++) {
      for (final int layer in <int>[
        back,
        half,
        front,
        title,
        handle,
        nested,
        caption,
      ]) {
        await setValue(
          'round $round, the opacity of $layer set',
          layer,
          opacity,
          15 * round + layer % 13,
        );
      }
    }

    // Back through every step the engine keeps and forward again, a jump to the middle and back
    // to the end, and an edit after three undos, which branches the history.
    await session.undoAndRedoAll();
    final List<HistoryStep> walked = document.history.value!.steps;
    await session.step(
      'a jump to the middle of the history',
      () => answered(document.goTo(walked[walked.length ~/ 2]), 'the jump'),
    );
    await session.step(
      'a jump to the last step',
      () => answered(
        document.goTo(document.history.value!.steps.last),
        'the jump',
      ),
    );
    for (int undo = 1; undo <= 3; undo++) {
      await session.step(
        'undo $undo of 3',
        () => answered(document.undo(), 'the undo'),
      );
    }
    await setValue('an edit that branches the history', back, rotation, 45);

    // An id the engine gives out again: a layer made and its making undone, and another made in
    // its place, under its id.
    final int undone = await session.make(
      'a layer made to be undone',
      'layer',
      () => answered(engine.layer.newText(text: 'Undone'), 'the made layer'),
    );
    final DocumentSlice<LayerState> undoneRow =
        session.slices.rows[(comp: main, layer: undone)]!;
    await session.step(
      'its making undone',
      () => answered(document.undo(), 'the undo'),
    );
    final int again = await session.make(
      'another layer made under the same id',
      'layer',
      () => answered(engine.layer.newText(text: 'Again'), 'the made layer'),
    );
    expect(again, undone, reason: 'the engine gave the undone layer\'s id out');
    expect(
      undoneRow.isClosed && undoneRow.value == null,
      isTrue,
      reason: 'the row of the undone layer stays closed under its id given out',
    );

    // A background import, to its end.
    final File picture = File('$container/picture.png')
      ..writeAsBytesSync(await pngOf(const ui.Color(0xFF3366CC)));
    await session.step('a picture imported in the background', () async {
      await answered(
        engine.file.import_(paths: <String>[picture.path], background: true),
        'the import started',
      );
      await waitUntil(
        () async => asList(
          asMap(
            await answered(
              pastTheDoor(session.core).jobs.list(),
              'the jobs, asked of the engine',
            ),
          )['finished'],
        ).isNotEmpty,
        'the import, finished as the engine lists it',
      );
    });

    // Saves, which keep the project under any name, so every slice stays open; then the first file
    // opened and the second after it, each of which replaces the project; and edits between them.
    final String first = '$container/First.ecproj';
    final String later = '$container/Later.ecproj';
    await session.step(
      'saved as a file',
      () => answered(engine.file.saveAs(path: first), 'the save'),
    );
    await setValue(
      'the rotation of Front set after the save',
      front,
      rotation,
      33,
    );
    await session.step(
      'saved to its own file',
      () => answered(engine.file.save(), 'the save'),
    );
    await session.make(
      'a solid made after the save',
      'layer',
      () => answered(engine.layer.newSolid(name: 'Late'), 'the made layer'),
    );
    await session.step(
      'saved as another file',
      () => answered(engine.file.saveAs(path: later), 'the save'),
    );
    await session.step(
      'the first file opened',
      () => answered(engine.file.open(path: first), 'the opened project'),
      anotherDocument: true,
    );
    for (int edit = 1; edit <= 10; edit++) {
      await setValue(
        'edit $edit of the first file',
        edit.isEven ? front : title,
        position,
        <num>[20 * edit, 30 + edit, 0],
      );
    }
    await session.undoAndRedoAll();
    await session.step(
      'the other file opened',
      () => answered(engine.file.open(path: later), 'the opened project'),
      anotherDocument: true,
    );

    // An export through the controller, and a read of the jobs sent while it renders.
    final ItemReference rendered = await session.step(
      'a composition to export made',
      () => makeSolidComposition(engine, 20, name: 'Render'),
    );
    final ExportController exporter = ExportController(document);
    addTearDown(exporter.dispose);
    final Directory out = Directory('$container/out')
      ..createSync(recursive: true);
    final ExportStatus exported = await session.step(
      'the composition exported, with a read of the jobs sent while it '
      'renders',
      () async {
        // Handled from its making, and waited for beside the read below.
        final Future<ExportStatus> ending = exporter.start(
          comp: rendered,
          output: '${out.path}/shot.png',
          format: RenderQueueAddFormat.png,
        )..ignore();
        // A frame counted, or the export over: the engine is rendering it, or it ended too soon.
        while ((exporter.status.value.progress?.done ?? 0) == 0 &&
            exporter.status.value.isActive) {
          await nextChangeOf(
            exporter.status,
            what: 'the export controller\'s status, told next',
          );
        }
        // The read is sent in the same turn as this check, with nothing awaited between them, so it
        // leaves while the export is under way. An export that is over has a final status that
        // keeps its last progress, and a read sent after it proves nothing.
        expect(
          exporter.status.value.isActive,
          isTrue,
          reason: 'the export ended before a read could be sent during it',
        );
        final Future<Object?> read = engine.jobs.list();
        final List<Object?> answers = await Future.wait(<Future<Object?>>[
          answered(read, 'the read of the jobs sent while the export renders'),
          answered(ending, 'the export, at its end'),
        ]);
        return answers.last! as ExportStatus;
      },
    );
    expect(exported.stage, ExportStage.done);
    final ExportState shown = document.jobs.value!.exports.single;
    expect(shown.id, exported.jobId);
    expect(shown.phase, ExportPhase.succeeded);

    // A play, a pause and a seek through the playback controller.
    final PreviewController preview = await made(
      engine.startPreview(pixelSize: const ui.Size(64, 36)),
      'the started preview',
      end: (held) => held.dispose(),
    );
    final PlaybackController playback = PlaybackController(
      document,
      preview,
      composition: main,
    );
    addTearDown(playback.dispose);
    await session.step(
      'Main played from 1 s',
      () => answered(playback.play(from: 1, loop: true), 'the play'),
    );
    await session.step(
      'the play paused',
      () => answered(playback.pause(), 'the pause'),
    );
    await session.step(
      'Main sought to 2.5 s',
      () => answered(playback.seek(2.5), 'the seek'),
    );

    await session.step(
      'a new project',
      () => answered(engine.file.newProject(), 'the new project'),
      anotherDocument: true,
    );
    expect(
      session.steps,
      greaterThan(200),
      reason: 'the session is some hundreds of steps long',
    );
  }, timeout: testLimit);
}
