// The inspector's controller over the engine's recorded replies: each operation leaves the
// property slices equal to the engine's answer and is taken back whole by one undo, a value set
// at a keyframe changes that keyframe, a refusal surfaces typed and leaves the slices true, and a
// drag is paced, one burst and one undo step.

import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_door.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/expected_requests.dart';
import '../support/expectations.dart';
import '../support/manual_frames.dart';
import '../support/recorded_engine.dart';
import '../support/recorded_session.dart';
import '../support/recording_transport.dart';
import '../support/reply_changes.dart';
import '../support/sent_params.dart';

/// The recording's composition, its one layer and the second composition, which holds none of
/// what is edited.
const int main_ = 1;
const int a = 4;
const int other = 27;

/// The session that holds a Set Matte effect on the layer [b], and the property of it that names
/// a layer.
const String noneSession = 'gen3.inspector';
const int b = 28;
const String matteLayerPath = 'effects/#1/takeMatteFromLayer';

const String opacityPath = 'transform/opacity';
const String rotationPath = 'transform/rotation';
const String scalePath = 'transform/scale';

/// The keyframes of [property] as the composition's time and the value of each.
List<(double, Object?)> keys(PropertyState? property) => <(double, Object?)>[
  for (final PropertyKeyframe key in property!.keys) (key.compTime, key.value),
];

/// The effects of [tree]'s layer, in order: each one's path, effect and uid.
List<(String, String?, int)> effects(LayerPropertiesState? tree) =>
    <(String, String?, int)>[
      for (final PropertyNode group in tree!.root.children!)
        if (group.path == 'effects')
          for (final PropertyNode effect in group.children!)
            (effect.path, effect.effect, effect.uid),
    ];

/// What the controller says of a keyframe the engine passed over.
const String lockedWords =
    'the engine removed no keyframe: it leaves those of a locked layer as '
    'they are';

/// What an editor shows of [Editing]'s document that is no step of its history: the active
/// composition, what is selected, and where the playheads are.
typedef EditorState = ({
  ActiveCompositionState active,
  SelectionState selection,
  PlayheadState playhead,
});

/// The slices of [EditorState] of a document, listened to from its first round on.
final class Editing {
  Editing(EffectsDocument document)
    : _active = document.activeComposition..addListener(() {}),
      _selection = document.selection..addListener(() {}),
      _playhead = document.playhead..addListener(() {});

  final DocumentSlice<ActiveCompositionState> _active;
  final DocumentSlice<SelectionState> _selection;
  final DocumentSlice<PlayheadState> _playhead;

  /// What the slices hold now.
  EditorState get now => (
    active: _active.value!,
    selection: _selection.value!,
    playhead: _playhead.value!,
  );
}

/// An inspector's controller over one case of the recorded session, which listens to one slice.
final class Rig<V extends Object> {
  Rig._(
    String name,
    this._slice,
    this._read, {
    String session = 'ct.inspector',
    int layer = a,
  }) : session = RecordedSession(session)..open(name) {
    document = EffectsDocument(this.session.transport);
    inspector = InspectorController(document, frames: frames);
    slice = _slice(document.composition(main_).layer(layer));
    told = Calls(slice);
  }

  /// A rig at the start of the case [name] that listens to the property at [path], of the layer
  /// [layer] in the session [session].
  static Rig<PropertyState> property(
    String name,
    String path, {
    String session = 'ct.inspector',
    int layer = a,
  }) => Rig<PropertyState>._(
    name,
    (LayerSlices layer) => layer.property(path),
    ReadProperty(main_, layer, path),
    session: session,
    layer: layer,
  );

  /// A rig at the start of the case [name] that listens to the layer's property tree.
  static Rig<LayerPropertiesState> tree(String name) =>
      Rig<LayerPropertiesState>._(
        name,
        (LayerSlices layer) => layer.properties(depth: 2),
        const ReadLayerProperties(main_, a, 2),
      );

  final DocumentSlice<V> Function(LayerSlices layer) _slice;
  final DocumentRead<V> _read;

  /// The recorded session.
  final RecordedSession session;

  /// The frames of the controller's gestures.
  final ManualFrames frames = ManualFrames();

  /// The document over the session.
  late final EffectsDocument document;

  /// The controller under test.
  late final InspectorController inspector;

  /// The slice an inspector shows.
  late final DocumentSlice<V> slice;

  /// How often the slice told its listener.
  late final Calls told;

  /// What the engine answers the slice's read with at the point the session has reached.
  V get engine => session.engineSays(_read);

  /// Lets the first round read, and answers what the slice holds before the case's operation.
  Future<V> before() async {
    await settle();
    expect(slice.value, engine);
    return slice.value!;
  }

  /// Lets the round after a call end, and fails unless the slice holds the engine's answer.
  Future<void> read() async {
    await settle();
    expect(slice.value, engine);
    expect(slice.error.value, isNull);
    expect(document.error.value, isNull);
  }

  /// Undoes one step, and fails unless the slice then holds [before] and the engine's answer.
  Future<void> undoRestores(V before) async {
    await document.engine.edit.undo();
    await read();
    expect(slice.value, before);
    session.expectDone();
  }

  /// Fails unless the slice holds [before] still, with the case's commands all sent.
  Future<void> unchanged(V before) async {
    await read();
    expect(slice.value, before);
    session.expectDone();
  }

  /// Begins one frame and lets what it started run.
  Future<void> frame() async {
    frames.frame();
    await settle();
  }

  /// The parameters of the commands the session answered, in order.
  List<SentParams> get sent => <SentParams>[
    for (final Answered one in session.answered)
      SentParams(one.params! as Map<String, Object?>),
  ];

  /// What the engine answered the last command with, decoded.
  Object? get lastAnswer => jsonDecode(session.answered.last.line.text);
}

void main() {
  group('a value', () {
    test('set on a property with no keyframes is its value, and the call '
        'answers what the engine holds', () async {
      final Rig<PropertyState> rig = Rig.property('set a value', opacityPath);
      final PropertyState before = await rig.before();
      expect((before.value, before.animated), (100.0, false));
      final Object? held = await rig.inspector.setValue(
        composition: main_,
        layer: a,
        path: opacityPath,
        value: 50,
      );
      await rig.read();
      expect(held, 50.0);
      expect(rig.slice.value!.value, 50.0);
      await expectMadeBy(rig.sent, (EffectsEngine engine, _) async {
        await engine.prop.set_(
          layer: ItemReference.id(a),
          path: opacityPath,
          value: 50,
          comp: ItemReference.number(main_),
        );
      });
      await rig.undoRestores(before);
    });

    test(
      'the engine keeps within a range is answered as it was kept',
      () async {
        final Rig<PropertyState> rig = Rig.property(
          'set a value the engine keeps in range',
          opacityPath,
        );
        final PropertyState before = await rig.before();
        expect(
          await rig.inspector.setValue(
            composition: main_,
            layer: a,
            path: opacityPath,
            value: -5,
          ),
          0.0,
        );
        await rig.read();
        expect(rig.slice.value!.value, 0.0);
        await rig.undoRestores(before);
      },
    );

    test('the engine fills up is answered as it was filled, and the answer '
        'cannot be changed', () async {
      final Rig<PropertyState> rig = Rig.property(
        'set a value the engine fills up',
        scalePath,
      );
      final PropertyState before = await rig.before();
      final Object? held = await rig.inspector.setValue(
        composition: main_,
        layer: a,
        path: scalePath,
        value: 50,
      );
      await rig.read();
      expect(held, <double>[50, 50, 50]);
      expect(() => (held! as List<Object?>).add(4), throwsUnsupportedError);
      expect(rig.slice.value!.value, <double>[50, 50, 50]);
      await rig.undoRestores(before);
    });

    test('the property holds already changes nothing', () async {
      final Rig<PropertyState> rig = Rig.property(
        'set the value the property holds',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      expect(
        await rig.inspector.setValue(
          composition: main_,
          layer: a,
          path: opacityPath,
          value: 150,
        ),
        100.0,
      );
      await rig.unchanged(before);
      expect(rig.told.count, 1, reason: 'the first read alone');
    });

    test('set while a keyframe exists at the playhead changes that keyframe, '
        'and no other', () async {
      final Rig<PropertyState> rig = Rig.property(
        'set a value at a keyframe',
        opacityPath,
      );
      final DocumentSlice<PlayheadState> playhead = rig.document.playhead
        ..addListener(() {});
      final PropertyState before = await rig.before();
      expect(playhead.value!.secondsOf(main_), 3.0);
      expect(keys(before), <(double, Object?)>[(1.0, 10.0), (3.0, 90.0)]);
      expect(
        await rig.inspector.setValue(
          composition: main_,
          layer: a,
          path: opacityPath,
          value: 45,
        ),
        45.0,
      );
      await rig.read();
      expect(keys(rig.slice.value), <(double, Object?)>[
        (1.0, 10.0),
        (3.0, 45.0),
      ]);
      expect(rig.slice.value!.value, 45.0);
      await rig.undoRestores(before);
    });

    test('set where the playhead has no keyframe of an animated property is a '
        'new keyframe there', () async {
      final Rig<PropertyState> rig = Rig.property(
        'set a value between keyframes',
        opacityPath,
      );
      final DocumentSlice<PlayheadState> playhead = rig.document.playhead
        ..addListener(() {});
      final PropertyState before = await rig.before();
      expect(playhead.value!.secondsOf(main_), 2.0);
      await rig.inspector.setValue(
        composition: main_,
        layer: a,
        path: opacityPath,
        value: 77,
      );
      await rig.read();
      expect(keys(rig.slice.value), <(double, Object?)>[
        (1.0, 10.0),
        (2.0, 77.0),
        (3.0, 90.0),
      ]);
      await rig.undoRestores(before);
    });
  });

  group('a drag of a value is one undo step', () {
    test('its calls carry one key, and one undo takes them all back', () async {
      final Rig<PropertyState> rig = Rig.property('drag a value', opacityPath);
      final PropertyState before = await rig.before();
      final DocumentGesture<Object> scrub = rig.inspector.beginValue(
        composition: main_,
        layer: a,
        path: opacityPath,
        from: 100,
      );
      scrub
        ..update(90)
        ..update(80);
      expect(scrub.pending.value, 80);
      await rig.frame();
      scrub.update(70);
      await rig.frame();
      scrub.update(60);
      await scrub.end();
      expect(scrub.pending.value, isNull);
      await rig.read();
      expect(rig.slice.value!.value, 60.0);
      final String undoStep = undoStepOf(
        EngineCommandIds.propSet,
        rig.sent.first,
      );
      await expectMadeBy(rig.sent, (EffectsEngine engine, _) async {
        for (final int value in <int>[80, 70, 60]) {
          await engine.prop.set_(
            layer: ItemReference.id(a),
            path: opacityPath,
            value: value,
            merge: undoStep,
            comp: ItemReference.number(main_),
          );
        }
      });
      expect(undoStep, startsWith('effects_dart.'));
      await rig.undoRestores(before);
      expect(rig.lastAnswer, <String, Object?>{
        'steps': 1,
        'undone': 'Change Property',
      });
    });

    test('a drag that is cancelled is taken back by one undo of its '
        'own', () async {
      final Rig<PropertyState> rig = Rig.property(
        'cancel a drag of a value',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      final DocumentGesture<Object> scrub = rig.inspector.beginValue(
        composition: main_,
        layer: a,
        path: opacityPath,
        from: 100,
      )..update(80);
      await rig.frame();
      scrub.update(70);
      expect(await scrub.cancel(), isTrue);
      await rig.unchanged(before);
      expect(scrub.answered, 1);
      expect(rig.lastAnswer, <String, Object?>{
        'steps': 1,
        'undone': 'Change Property',
      });
    });

    test('a drag that is cancelled, whose calls changed nothing, undoes '
        'nothing', () async {
      final Rig<PropertyState> rig = Rig.property(
        'cancel a drag of a value that changed nothing',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      expect(before.value, 90.0);
      final DocumentGesture<Object> scrub = rig.inspector.beginValue(
        composition: main_,
        layer: a,
        path: opacityPath,
      )..update(90);
      await rig.frame();
      expect(await scrub.cancel(), isTrue);
      await rig.unchanged(before);
      expect(rig.session.answered, hasLength(1), reason: 'no undo');
    });

    test('a drag that is cancelled beside another change keeps its '
        'step', () async {
      final Rig<PropertyState> rig = Rig.property(
        'cancel a drag of a value beside another change',
        opacityPath,
      );
      await rig.before();
      final DocumentGesture<Object> scrub = rig.inspector.beginValue(
        composition: main_,
        layer: a,
        path: opacityPath,
      )..update(80);
      await rig.frame();
      await rig.inspector.setValue(
        composition: main_,
        layer: a,
        path: scalePath,
        value: 50,
      );
      expect(await scrub.cancel(), isFalse);
      await rig.read();
      expect(rig.slice.value!.value, 80.0);
      rig.session.expectDone();
    });

    test('the value a drag starts from is not sent', () async {
      final Harness h = Harness();
      final ManualFrames frames = ManualFrames();
      final DocumentGesture<Object> scrub =
          InspectorController(h.document, frames: frames).beginValue(
            composition: 1,
            layer: 2,
            path: opacityPath,
            from: <double>[1, 2],
          )..update(<double>[1, 2]);
      expect(frames.isAsked, isFalse);
      await scrub.end();
      expect(h.transport.requests, isEmpty);
    });
  });

  group('a keyframe', () {
    test('added in the layer\'s time makes the property animated, and the call '
        'answers where the engine put it', () async {
      final Rig<PropertyState> rig = Rig.property(
        'add a keyframe',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      expect(before.animated, isFalse);
      final AddedKeyframe added = await rig.inspector.addKeyframe(
        composition: main_,
        layer: a,
        path: opacityPath,
        time: 1,
        value: 10,
      );
      await rig.read();
      expect(
        added,
        const AddedKeyframe(
          time: KeyframeTime(layer: 1, composition: 1),
          count: 1,
        ),
      );
      expect(rig.slice.value!.animated, isTrue);
      expect(keys(rig.slice.value), <(double, Object?)>[(1.0, 10.0)]);
      await expectMadeBy(rig.sent, (EffectsEngine engine, _) async {
        await engine.prop.addKey(
          layer: ItemReference.id(a),
          path: opacityPath,
          time: 1,
          timeBase: PropAddKeyTimeBase.layer,
          value: 10,
          comp: ItemReference.number(main_),
        );
      });
      rig.session.expectDone();
    });

    test('added in the composition\'s time', () async {
      final Rig<PropertyState> rig = Rig.property(
        'add a keyframe on the composition\'s clock',
        opacityPath,
      );
      await rig.before();
      final AddedKeyframe added = await rig.inspector.addKeyframe(
        composition: main_,
        layer: a,
        path: opacityPath,
        time: 3,
        clock: KeyClock.composition,
        value: 90,
      );
      await rig.read();
      expect(added.time, const KeyframeTime(layer: 3, composition: 3));
      expect(added.count, 2);
      await expectMadeBy(rig.sent, (EffectsEngine engine, _) async {
        await engine.prop.addKey(
          layer: ItemReference.id(a),
          path: opacityPath,
          time: 3,
          timeBase: PropAddKeyTimeBase.comp,
          value: 90,
          comp: ItemReference.number(main_),
        );
      });
      expect(keys(rig.slice.value), <(double, Object?)>[
        (1.0, 10.0),
        (3.0, 90.0),
      ]);
      rig.session.expectDone();
    });

    test('added between two frames lands on the nearer, as the call '
        'answers', () async {
      final Rig<PropertyState> rig = Rig.property(
        'add a keyframe between two frames',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      final AddedKeyframe added = await rig.inspector.addKeyframe(
        composition: main_,
        layer: a,
        path: opacityPath,
        time: 5.01,
        value: 20,
      );
      await rig.read();
      expect(added.time, const KeyframeTime(layer: 5, composition: 5));
      expect(added.count, 3);
      expect(keys(rig.slice.value).last, (5.0, 20.0));
      await rig.undoRestores(before);
    });

    test(
      'added with no value holds the value the property has there',
      () async {
        final Rig<PropertyState> rig = Rig.property(
          'add a keyframe with the value the property has',
          opacityPath,
        );
        final PropertyState before = await rig.before();
        await rig.inspector.addKeyframe(
          composition: main_,
          layer: a,
          path: opacityPath,
          time: 2,
        );
        await rig.read();
        await expectMadeBy(rig.sent, (EffectsEngine engine, _) async {
          await engine.prop.addKey(
            layer: ItemReference.id(a),
            path: opacityPath,
            time: 2,
            timeBase: PropAddKeyTimeBase.layer,
            comp: ItemReference.number(main_),
          );
        });
        expect(keys(rig.slice.value), <(double, Object?)>[
          (1.0, 10.0),
          (2.0, 50.0),
          (3.0, 90.0),
        ]);
        await rig.undoRestores(before);
      },
    );

    test('added outside the time its layer shows is kept, and the call '
        'answers the engine\'s warning', () async {
      final Rig<PropertyState> rig = Rig.property(
        'add a keyframe outside the time its layer shows',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      expect(
        await rig.inspector.addKeyframe(
          composition: main_,
          layer: a,
          path: opacityPath,
          time: -1,
          value: 5,
        ),
        const AddedKeyframe(
          time: KeyframeTime(layer: -1, composition: -1),
          count: 3,
          warning:
              'Keyframe at comp time -1 s is outside the layer\'s active '
              'range [0 s, 10 s).',
        ),
      );
      await rig.read();
      expect(keys(rig.slice.value).first, (-1.0, 5.0));
      await rig.undoRestores(before);
    });

    test('moved is where the engine answers', () async {
      final Rig<PropertyState> rig = Rig.property(
        'move a keyframe',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      final KeyframeTime moved = await rig.inspector.moveKeyframe(
        composition: main_,
        layer: a,
        path: opacityPath,
        from: 3,
        to: 6,
      );
      await rig.read();
      expect(moved, const KeyframeTime(layer: 6, composition: 6));
      expect(keys(rig.slice.value), <(double, Object?)>[
        (1.0, 10.0),
        (6.0, 90.0),
      ]);
      await rig.undoRestores(before);
    });

    test('moved past its neighbour stops just short of it, as the call '
        'answers', () async {
      final Rig<PropertyState> rig = Rig.property(
        'move a keyframe past its neighbour',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      final KeyframeTime moved = await rig.inspector.moveKeyframe(
        composition: main_,
        layer: a,
        path: opacityPath,
        from: 3,
        to: 0.5,
      );
      await rig.read();
      expect(moved.layer, 1.0000000000039369);
      expect(keys(rig.slice.value), <(double, Object?)>[
        (1.0, 10.0),
        (1.0000000000039369, 90.0),
      ]);
      await rig.undoRestores(before);
    });

    test('moved outside the time its layer shows is kept, and both the move '
        'and the reading after it hold the engine\'s warning', () async {
      final Rig<PropertyState> rig = Rig.property(
        'move a keyframe outside the time its layer shows',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      final KeyframeTime moved = await rig.inspector.moveKeyframe(
        composition: main_,
        layer: a,
        path: opacityPath,
        from: 1,
        to: -1,
      );
      await rig.read();
      expect(
        moved,
        const KeyframeTime(
          layer: -1,
          composition: -1,
          warning:
              'Keyframe at comp time -1 s is outside the layer\'s active '
              'range [0 s, 10 s).',
        ),
      );
      final List<PropertyKeyframe> held = rig.slice.value!.keys;
      expect(held.first.compTime, -1.0, reason: 'the keyframe is kept');
      expect(
        held.first.warning,
        'Keyframe at comp time -1 s is outside the layer\'s active '
        'range [0 s, 10 s).',
        reason: 'the reading of the keyframe holds the engine\'s words too',
      );
      expect(
        held.last.warning,
        isNull,
        reason: 'the keyframe in the shown time is said nothing of',
      );
      await rig.undoRestores(before);
    });

    test('dragged is followed by where the engine answers it is, and the drag '
        'is one undo step', () async {
      final Rig<PropertyState> rig = Rig.property(
        'drag a keyframe',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      final DocumentGesture<double> drag = rig.inspector.beginKeyframeMove(
        composition: main_,
        layer: a,
        path: opacityPath,
        from: 3,
      )..update(3.5);
      await rig.frame();
      drag.update(4.02);
      expect(drag.pending.value, 4.02, reason: 'the time asked for');
      await rig.frame();
      drag.update(4.5);
      await drag.end();
      await rig.read();
      final String undoStep = undoStepOf(
        EngineCommandIds.keysSet,
        rig.sent.first,
      );
      await expectMadeBy(rig.sent, (EffectsEngine engine, _) async {
        for (final (double from, double to) in <(double, double)>[
          (3, 3.5),
          (3.5, 4.02),
          (4.033333333333333, 4.5),
        ]) {
          await engine.keys.set_(
            layer: ItemReference.id(a),
            path: opacityPath,
            time: from,
            newTime: to,
            timeBase: KeysSetTimeBase.layer,
            merge: undoStep,
            comp: ItemReference.number(main_),
          );
        }
      }, reason: 'the second call landed on a frame, where the third finds it');
      expect(keys(rig.slice.value), <(double, Object?)>[
        (1.0, 10.0),
        (4.5, 90.0),
      ]);
      await rig.undoRestores(before);
      expect(rig.lastAnswer, <String, Object?>{
        'steps': 1,
        'undone': 'Edit Keyframe',
      });
    });

    test('dragged out of the time its layer shows: the drag\'s end answers '
        'the engine\'s warning, and the reading after it holds it', () async {
      final Rig<PropertyState> rig = Rig.property(
        'drag a keyframe out of the time its layer shows',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      final DocumentGesture<double> drag = rig.inspector.beginKeyframeMove(
        composition: main_,
        layer: a,
        path: opacityPath,
        from: 1,
      )..update(-2);
      await rig.frame();
      expect(
        await drag.end(),
        'Keyframe at comp time -2 s is outside the layer\'s active '
        'range [0 s, 10 s).',
        reason: 'the end says the last thing a call was answered with',
      );
      await rig.read();
      expect(keys(rig.slice.value), <(double, Object?)>[
        (-2.0, 10.0),
        (3.0, 90.0),
      ]);
      expect(
        rig.slice.value!.keys.first.warning,
        'Keyframe at comp time -2 s is outside the layer\'s active '
        'range [0 s, 10 s).',
        reason: 'the reading of the keyframe holds the words on',
      );
      await rig.undoRestores(before);
    });

    test('dragged out of the shown time and back into it ends saying '
        'nothing: the last call answered nothing to say', () async {
      final Rig<PropertyState> rig = Rig.property(
        'drag a keyframe out of the shown time and back into it',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      final DocumentGesture<double> drag = rig.inspector.beginKeyframeMove(
        composition: main_,
        layer: a,
        path: opacityPath,
        from: 1,
      )..update(-2);
      await rig.frame();
      drag.update(2);
      await rig.frame();
      expect(
        await drag.end(),
        isNull,
        reason: 'a call that said nothing outranks the one that warned',
      );
      await rig.read();
      expect(keys(rig.slice.value), <(double, Object?)>[
        (2.0, 10.0),
        (3.0, 90.0),
      ]);
      expect(
        rig.slice.value!.keys.every(
          (PropertyKeyframe key) => key.warning == null,
        ),
        isTrue,
        reason: 'no keyframe stands outside, so none is said anything of',
      );
      await rig.undoRestores(before);
    });

    test('removed is the one the engine no longer holds, by one batch that '
        'names it and its composition', () async {
      final Rig<PropertyState> rig = Rig.property(
        'remove a keyframe',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      final KeyframeTime removed = await rig.inspector.removeKeyframe(
        composition: main_,
        layer: a,
        path: opacityPath,
        time: 3,
      );
      await rig.read();
      await expectMadeBy(rig.sent, (EffectsEngine engine, _) async {
        await engine.engine.batch(
          steps: keyframeRemoval(
            composition: main_,
            layer: a,
            path: opacityPath,
            time: 3,
            timeBase: KeysDeleteTimeBase.layer,
          ),
          label: InspectorController.removeKeyframeStepName,
        );
      });
      expect(removed, const KeyframeTime(layer: 3, composition: 3));
      expect(keys(rig.slice.value), <(double, Object?)>[(1.0, 10.0)]);
      await rig.undoRestores(before);
      expect(rig.lastAnswer, <String, Object?>{
        'steps': 1,
        'undone': InspectorController.removeKeyframeStepName,
      });
    });

    test(
      'removed in a composition that is not active leaves the active one, '
      'what is selected and the playheads as they were, an undo too',
      () async {
        final Rig<PropertyState> rig = Rig.property(
          'remove a keyframe in a composition that is not active',
          opacityPath,
        );
        final Editing editing = Editing(rig.document);
        final PropertyState before = await rig.before();
        final EditorState stood = editing.now;
        expect(stood.active.active, other);
        expect(stood.playhead.secondsOf(other), 1.0);
        expect(stood.selection.active.keys, hasLength(1));
        final KeyframeTime removed = await rig.inspector.removeKeyframe(
          composition: main_,
          layer: a,
          path: opacityPath,
          time: 1,
        );
        await rig.read();
        expect(removed, const KeyframeTime(layer: 1, composition: 1));
        expect(keys(rig.slice.value), <(double, Object?)>[(3.0, 90.0)]);
        expect(editing.now, stood, reason: 'the removal');
        await rig.undoRestores(before);
        expect(editing.now, stood, reason: 'its undo');
      },
    );

    test(
      'removed while it is selected leaves the rest of the selection, and an '
      'undo does not select it again',
      () async {
        final Rig<PropertyState> rig = Rig.property(
          'remove one of two selected keyframes',
          opacityPath,
        );
        final Editing editing = Editing(rig.document);
        final PropertyState before = await rig.before();
        List<double> selected() => <double>[
          for (final KeyReference key in editing.now.selection.active.keys)
            EngineTicks.toSeconds(key.ticks),
        ];
        expect(selected(), <double>[1, 3]);
        await rig.inspector.removeKeyframe(
          composition: main_,
          layer: a,
          path: opacityPath,
          time: 3,
        );
        await rig.read();
        expect(selected(), <double>[1], reason: 'the other is selected still');
        await rig.undoRestores(before);
        expect(selected(), <double>[1], reason: 'an undo selects nothing');
      },
    );

    test('removed is the one nearest to the time on the clock that was named, '
        'answered on both', () async {
      final Rig<PropertyState> rig = Rig.property(
        'remove the keyframe nearest to a time on the composition\'s clock',
        opacityPath,
      );
      final PropertyState before = await rig.before();
      expect(keys(before), <(double, Object?)>[(2.0, 10.0), (4.0, 80.0)]);
      final KeyframeTime removed = await rig.inspector.removeKeyframe(
        composition: main_,
        layer: a,
        path: opacityPath,
        time: 2.75,
        clock: KeyClock.composition,
      );
      await rig.read();
      expect(removed, const KeyframeTime(layer: 1, composition: 2));
      expect(keys(rig.slice.value), <(double, Object?)>[(4.0, 80.0)]);
      await rig.undoRestores(before);
    });

    test('the name of the step a removal makes is the one the engine gives its '
        'own', () {
      final RecordedSession session = RecordedSession('ct.inspector')
        ..open('the engine\'s own removal');
      final List<SessionLine> commands = <SessionLine>[
        for (final SessionLine line in session.lines)
          if (line.command != null) line,
      ];
      expect(commands.map((SessionLine line) => line.command), <String>[
        EngineCommandIds.keysSelect,
        EngineCommandIds.keysDelete,
        EngineCommandIds.editUndo,
      ]);
      expect(jsonDecode(commands.last.text), <String, Object?>{
        'steps': 1,
        'undone': InspectorController.removeKeyframeStepName,
      });
    });
  });

  group('an effect', () {
    test('added by its name is answered with its id, its uid and its '
        'path', () async {
      final Rig<LayerPropertiesState> rig = Rig.tree(
        'add an effect by its name',
      );
      final LayerPropertiesState before = await rig.before();
      expect(effects(before), isEmpty);
      final AddedEffect added = await rig.inspector.addEffect(
        composition: main_,
        layer: a,
        effect: 'Gaussian Blur',
      );
      await rig.read();
      expect(
        added,
        const AddedEffect(
          effect: 'ec.blur.gaussian',
          uid: 52,
          path: 'effects/#1',
        ),
      );
      expect(effects(rig.slice.value), <(String, String?, int)>[
        ('effects/#1', 'ec.blur.gaussian', 52),
      ]);
      await expectMadeBy(rig.sent, (
        EffectsEngine engine,
        Map<String, Object?> Function(int composition) inComposition,
      ) async {
        await engine.effect.apply(
          effect: ItemReference.name('Gaussian Blur'),
          layers: <ItemReference>[ItemReference.id(a)],
          extra: inComposition(main_),
        );
      });
      rig.session.expectDone();
    });

    test('added by its id goes after the effects the layer has', () async {
      final Rig<LayerPropertiesState> rig = Rig.tree('add an effect by its id');
      await rig.before();
      final AddedEffect added = await rig.inspector.addEffect(
        composition: main_,
        layer: a,
        effect: 'ec.color.tint',
      );
      await rig.read();
      expect(added.path, 'effects/#2');
      expect(effects(rig.slice.value), <(String, String?, int)>[
        ('effects/#1', 'ec.blur.gaussian', 52),
        ('effects/#2', 'ec.color.tint', 56),
      ]);
      rig.session.expectDone();
    });

    test('added is taken back by one undo', () async {
      final Rig<LayerPropertiesState> rig = Rig.tree('add a third effect');
      final LayerPropertiesState before = await rig.before();
      await rig.inspector.addEffect(
        composition: main_,
        layer: a,
        effect: 'Invert',
      );
      await rig.read();
      expect(effects(rig.slice.value), hasLength(3));
      await rig.undoRestores(before);
    });

    test('reordered by its uid takes its place, and the paths follow the '
        'order', () async {
      final Rig<LayerPropertiesState> rig = Rig.tree('reorder an effect');
      final LayerPropertiesState before = await rig.before();
      await rig.inspector.reorderEffect(
        composition: main_,
        layer: a,
        effect: 56,
        index: 1,
      );
      await rig.read();
      expect(effects(rig.slice.value), <(String, String?, int)>[
        ('effects/#1', 'ec.color.tint', 56),
        ('effects/#2', 'ec.blur.gaussian', 52),
      ]);
      await rig.undoRestores(before);
    });

    test('removed by its uid', () async {
      final Rig<LayerPropertiesState> rig = Rig.tree('remove an effect');
      final LayerPropertiesState before = await rig.before();
      await rig.inspector.removeEffect(
        composition: main_,
        layer: a,
        effect: 52,
      );
      await rig.read();
      expect(effects(rig.slice.value), <(String, String?, int)>[
        ('effects/#1', 'ec.color.tint', 56),
      ]);
      await rig.undoRestores(before);
    });
  });

  group('an expression', () {
    test('set is answered with its text, and the slice holds what it '
        'gives', () async {
      final Rig<PropertyState> rig = Rig.property(
        'set an expression',
        rotationPath,
      );
      final PropertyState before = await rig.before();
      expect(before.expression, isNull);
      final ExpressionAnswer answer = await rig.inspector.setExpression(
        composition: main_,
        layer: a,
        path: rotationPath,
        expression: 'time * 10 + 5',
      );
      await rig.read();
      expect(answer, const ExpressionAnswer(expression: 'time * 10 + 5'));
      final PropertyState now = rig.slice.value!;
      expect(
        (now.expression, now.value, now.evaluated, now.expressionError),
        ('time * 10 + 5', 0.0, 35.0, null),
      );
      rig.session.expectDone();
    });

    test('switched off keeps its text and gives the property\'s own '
        'value', () async {
      final Rig<PropertyState> rig = Rig.property(
        'switch an expression off',
        rotationPath,
      );
      final PropertyState before = await rig.before();
      expect(before.evaluated, 35.0);
      final ExpressionAnswer answer = await rig.inspector.setExpressionEnabled(
        composition: main_,
        layer: a,
        path: rotationPath,
        enabled: false,
      );
      await rig.read();
      expect(answer, const ExpressionAnswer(expression: 'time * 10 + 5'));
      expect(
        (rig.slice.value!.expression, rig.slice.value!.evaluated),
        ('time * 10 + 5', 0.0),
      );
      await expectMadeBy(rig.sent, (EffectsEngine engine, _) async {
        await engine.prop.setExpression(
          layer: ItemReference.id(a),
          path: rotationPath,
          enabled: false,
          comp: ItemReference.number(main_),
        );
      });
      await rig.undoRestores(before);
    });

    test('set to an empty text is taken away', () async {
      final Rig<PropertyState> rig = Rig.property(
        'take an expression away',
        rotationPath,
      );
      final PropertyState before = await rig.before();
      expect(
        await rig.inspector.setExpression(
          composition: main_,
          layer: a,
          path: rotationPath,
          expression: '',
        ),
        const ExpressionAnswer(),
      );
      await rig.read();
      expect(
        (rig.slice.value!.expression, rig.slice.value!.evaluated),
        (null, null),
      );
      await rig.undoRestores(before);
    });

    test('that fails as it is evaluated is no failure of the call: the slice '
        'says why', () async {
      final Rig<PropertyState> rig = Rig.property(
        'an expression that fails as it is evaluated',
        rotationPath,
      );
      final PropertyState before = await rig.before();
      expect(
        await rig.inspector.setExpression(
          composition: main_,
          layer: a,
          path: rotationPath,
          expression: 'nothingCalledThis + 1',
        ),
        const ExpressionAnswer(expression: 'nothingCalledThis + 1'),
      );
      await rig.read();
      expect(
        rig.slice.value!.expressionError,
        'Error at line 1: ReferenceError: nothingCalledThis is not defined',
      );
      await rig.undoRestores(before);
    });

    test('the engine cannot read is kept, and the call answers why, as the '
        'slice does', () async {
      final Rig<PropertyState> rig = Rig.property(
        'an expression the engine cannot read',
        scalePath,
      );
      final PropertyState before = await rig.before();
      const String why =
          'Error at line 1: SyntaxError: expected token \';\', got \'is\' in '
          'expression statement';
      expect(
        await rig.inspector.setExpression(
          composition: main_,
          layer: a,
          path: scalePath,
          expression: 'this is ( not javascript',
        ),
        const ExpressionAnswer(
          expression: 'this is ( not javascript',
          error: why,
        ),
      );
      await rig.read();
      expect(
        (rig.slice.value!.expression, rig.slice.value!.expressionError),
        ('this is ( not javascript', why),
      );
      await rig.undoRestores(before);
    });

    test('switched on for a property that holds none is the one the engine '
        'starts from', () async {
      final Rig<PropertyState> rig = Rig.property(
        'switch on a property with no expression',
        scalePath,
      );
      final PropertyState before = await rig.before();
      expect(before.expression, isNull);
      expect(
        await rig.inspector.setExpressionEnabled(
          composition: main_,
          layer: a,
          path: scalePath,
          enabled: true,
        ),
        const ExpressionAnswer(expression: 'transform.scale'),
      );
      await rig.read();
      expect(rig.slice.value!.expression, 'transform.scale');
      expect(rig.slice.value!.evaluated, rig.slice.value!.value);
      await rig.undoRestores(before);
    });

    test(
      'switched off for a property that holds none changes nothing',
      () async {
        final Rig<PropertyState> rig = Rig.property(
          'switch off a property with no expression',
          scalePath,
        );
        final PropertyState before = await rig.before();
        expect(
          await rig.inspector.setExpressionEnabled(
            composition: main_,
            layer: a,
            path: scalePath,
            enabled: false,
          ),
          const ExpressionAnswer(),
        );
        await rig.unchanged(before);
      },
    );
  });

  group('none for a property that names a layer', () {
    Rig<PropertyState> rig(String name, {String path = matteLayerPath}) =>
        Rig.property(name, path, session: noneSession, layer: b);

    // Both spellings of none set it: `null`, as a slice reads none back, and `jsonNull`, as a
    // drag and every typed call spell it.
    for (final (String spelling, Object? none) in <(String, Object?)>[
      ('null', null),
      ('jsonNull', jsonNull),
    ]) {
      test('is set as JSON null from $spelling, which takes the layer away, '
          'and one undo gives it back', () async {
        final Rig<PropertyState> held = rig('set a layer property to none');
        final PropertyState before = await held.before();
        expect(before.value, a);
        final Object? answer = await held.inspector.setValue(
          composition: main_,
          layer: b,
          path: matteLayerPath,
          value: none,
        );
        await held.read();
        expect(answer, isNull);
        expect(held.slice.value!.value, isNull);
        await expectMadeBy(held.sent, (EffectsEngine engine, _) async {
          await engine.prop.set_(
            layer: ItemReference.id(b),
            path: matteLayerPath,
            value: jsonNull,
            comp: ItemReference.number(main_),
          );
        });
        await held.undoRestores(before);
        expect(held.slice.value!.value, a);
      });
    }

    test('is keyframed with jsonNull, and one undo takes the keyframe '
        'back', () async {
      final Rig<PropertyState> held = rig('keyframe a layer property to none');
      final PropertyState before = await held.before();
      expect(before.value, a);
      expect(before.animated, isFalse);
      final AddedKeyframe added = await held.inspector.addKeyframe(
        composition: main_,
        layer: b,
        path: matteLayerPath,
        time: 0,
        value: jsonNull,
      );
      await held.read();
      expect(
        added,
        const AddedKeyframe(
          time: KeyframeTime(layer: 0, composition: 0),
          count: 1,
        ),
      );
      expect(held.slice.value!.animated, isTrue);
      expect(keys(held.slice.value), <(double, Object?)>[(0.0, null)]);
      expect(held.slice.value!.value, isNull);
      await expectMadeBy(held.sent, (EffectsEngine engine, _) async {
        await engine.prop.addKey(
          layer: ItemReference.id(b),
          path: matteLayerPath,
          time: 0,
          timeBase: PropAddKeyTimeBase.layer,
          value: jsonNull,
          comp: ItemReference.number(main_),
        );
      });
      await held.undoRestores(before);
    });

    test('is a drag too: jsonNull is its value, sent as JSON null in one undo '
        'step', () async {
      final Rig<PropertyState> held = rig('drag a layer property to none');
      final PropertyState before = await held.before();
      final DocumentGesture<Object> drag = held.inspector.beginValue(
        composition: main_,
        layer: b,
        path: matteLayerPath,
        from: a,
      );
      drag.update(jsonNull);
      expect(drag.pending.value, same(jsonNull));
      await held.frame();
      await drag.end();
      await held.read();
      expect(held.slice.value!.value, isNull);
      final String undoStep = undoStepOf(
        EngineCommandIds.propSet,
        held.sent.single,
      );
      expect(undoStep, startsWith('effects_dart.'));
      await expectMadeBy(held.sent, (EffectsEngine engine, _) async {
        await engine.prop.set_(
          layer: ItemReference.id(b),
          path: matteLayerPath,
          value: jsonNull,
          merge: undoStep,
          comp: ItemReference.number(main_),
        );
      });
      await held.undoRestores(before);
    });

    test(
      'is not sent by a drag whose first value is the one it starts from',
      () async {
        final Rig<PropertyState> held = rig('drag a layer property to none');
        await held.before();
        final DocumentGesture<Object> drag = held.inspector.beginValue(
          composition: main_,
          layer: b,
          path: matteLayerPath,
          from: jsonNull,
        );
        drag.update(jsonNull);
        await held.frame();
        await drag.end();
        expect(held.sent, isEmpty);
      },
    );
  });

  group('an operation the engine refuses surfaces its typed error and leaves '
      'the slice true', () {
    Future<void> refused<V extends Object>(
      Rig<V> rig,
      Future<Object?> Function() call,
    ) async {
      final V before = await rig.before();
      await expectLater(call(), throwsA(refusedAsRecorded(rig.session)));
      await rig.unchanged(before);
    }

    test('a value for a path that names no property', () async {
      final Rig<PropertyState> rig = Rig.property(
        'refused: a path that names no property',
        opacityPath,
      );
      await refused(
        rig,
        () => rig.inspector.setValue(
          composition: main_,
          layer: a,
          path: 'transform/nope',
          value: 1,
        ),
      );
    });

    test('none for a property that cannot hold none', () async {
      final Rig<PropertyState> rig = Rig.property(
        'refused: none for a property that cannot hold none',
        opacityPath,
        session: noneSession,
        layer: b,
      );
      await refused(
        rig,
        () => rig.inspector.setValue(
          composition: main_,
          layer: b,
          path: opacityPath,
          value: null,
        ),
      );
    });

    test('a value the property cannot take', () async {
      final Rig<PropertyState> rig = Rig.property(
        'refused: a value the property cannot take',
        opacityPath,
      );
      await refused(
        rig,
        () => rig.inspector.setValue(
          composition: main_,
          layer: a,
          path: opacityPath,
          value: 'abc',
        ),
      );
    });

    test('a keyframe on a path that names no property', () async {
      final Rig<PropertyState> rig = Rig.property(
        'refused: a keyframe on a path that names no property',
        opacityPath,
      );
      await refused(
        rig,
        () => rig.inspector.addKeyframe(
          composition: main_,
          layer: a,
          path: 'transform/nope',
          time: 1,
        ),
      );
    });

    test('a move of a keyframe of a property that has none', () async {
      final Rig<PropertyState> rig = Rig.property(
        'refused: a move on a property with no keyframes',
        rotationPath,
      );
      await refused(
        rig,
        () => rig.inspector.moveKeyframe(
          composition: main_,
          layer: a,
          path: rotationPath,
          from: 1,
          to: 2,
        ),
      );
    });

    test('a removal of a keyframe of a property that has none: nothing is '
        'changed', () async {
      final Rig<PropertyState> rig = Rig.property(
        'refused: a removal on a property with no keyframes',
        rotationPath,
      );
      await refused(
        rig,
        () => rig.inspector.removeKeyframe(
          composition: main_,
          layer: a,
          path: rotationPath,
          time: 1,
        ),
      );
    });

    test('a removal of a keyframe of a layer that is locked, which the engine '
        'passes over: nothing is changed', () async {
      final Rig<PropertyState> rig = Rig.property(
        'remove a keyframe of a locked layer',
        opacityPath,
      );
      final Editing editing = Editing(rig.document);
      final PropertyState before = await rig.before();
      final EditorState stood = editing.now;
      await expectLater(
        rig.inspector.removeKeyframe(
          composition: main_,
          layer: a,
          path: opacityPath,
          time: 1,
        ),
        throwsA(
          isA<CommandFailedException>()
              .having(
                (CommandFailedException e) => e.command,
                'command',
                EngineCommandIds.keysDelete,
              )
              .having(
                (CommandFailedException e) => e.detail,
                'detail',
                lockedWords,
              )
              .having(
                (CommandFailedException e) => e.message,
                'message',
                '${EngineCommandIds.keysDelete}: $lockedWords',
              ),
        ),
      );
      await rig.unchanged(before);
      expect(editing.now, stood);
    });

    test('an effect the engine does not know', () async {
      final Rig<LayerPropertiesState> rig = Rig.tree(
        'refused: an effect the engine does not know',
      );
      await refused(
        rig,
        () => rig.inspector.addEffect(
          composition: main_,
          layer: a,
          effect: 'No Such Effect',
        ),
      );
    });

    test('the removal of an effect the layer does not hold', () async {
      final Rig<LayerPropertiesState> rig = Rig.tree(
        'refused: an effect the layer does not hold',
      );
      await refused(
        rig,
        () => rig.inspector.removeEffect(
          composition: main_,
          layer: a,
          effect: 999,
        ),
      );
    });

    test('the reorder of an effect the layer does not hold', () async {
      final Rig<LayerPropertiesState> rig = Rig.tree(
        'refused: a reorder of an effect the layer does not hold',
      );
      await refused(
        rig,
        () => rig.inspector.reorderEffect(
          composition: main_,
          layer: a,
          effect: 999,
          index: 1,
        ),
      );
    });

    test('an expression on a path that names no property', () async {
      final Rig<PropertyState> rig = Rig.property(
        'refused: an expression on a path that names no property',
        rotationPath,
      );
      await refused(
        rig,
        () => rig.inspector.setExpression(
          composition: main_,
          layer: a,
          path: 'transform/nope',
          expression: '1',
        ),
      );
    });

    test('the error is the transport\'s own, whatever its type, and is thrown '
        'from the call\'s future', () async {
      final Harness h = Harness();
      final InspectorController inspector = InspectorController(
        h.document,
        frames: ManualFrames(),
      );
      const NotFoundException failure = NotFoundException(
        'no layer 9',
        message: 'no layer 9',
      );
      h.transport.failure = failure;
      for (final Future<Object?> Function() call
          in <Future<Object?> Function()>[
            () => inspector.setValue(
              composition: 1,
              layer: 9,
              path: opacityPath,
              value: 1,
            ),
            () => inspector.addKeyframe(
              composition: 1,
              layer: 9,
              path: opacityPath,
              time: 1,
            ),
            () => inspector.moveKeyframe(
              composition: 1,
              layer: 9,
              path: opacityPath,
              from: 1,
              to: 2,
            ),
            () => inspector.removeKeyframe(
              composition: 1,
              layer: 9,
              path: opacityPath,
              time: 1,
            ),
            () => inspector.addEffect(composition: 1, layer: 9, effect: 'e'),
            () => inspector.reorderEffect(
              composition: 1,
              layer: 9,
              effect: 1,
              index: 1,
            ),
            () => inspector.removeEffect(composition: 1, layer: 9, effect: 1),
            () => inspector.setExpression(
              composition: 1,
              layer: 9,
              path: opacityPath,
              expression: '1',
            ),
            () => inspector.setExpressionEnabled(
              composition: 1,
              layer: 9,
              path: opacityPath,
              enabled: true,
            ),
          ]) {
        final Future<Object?> made = call();
        await expectLater(made, throwsA(same(failure)));
      }
    });

    test('a value that is no JSON is refused by name before anything is '
        'sent', () async {
      final Harness h = Harness();
      await expectLater(
        InspectorController(h.document, frames: ManualFrames()).setValue(
          composition: 1,
          layer: 2,
          path: opacityPath,
          value: Object(),
        ),
        throwsA(isA<InvalidParamsException>()),
      );
      expect(h.transport.requests, isEmpty);
    });
  });

  group('a reply that is not what a call answers is a typed error that names '
      'the command and the field: the engine\'s recorded answer', () {
    const String session = 'ct.inspector';
    late Harness h;
    late InspectorController inspector;

    setUp(() {
      h = Harness();
      inspector = InspectorController(h.document, frames: ManualFrames());
    });

    /// Fails unless [call], answered with [line], is refused with exactly [words].
    Future<void> misread(
      Future<Object?> Function() call,
      String line,
      String words,
    ) async {
      h.transport.reply = asExecReply(line);
      await expectLater(call(), throwsA(internalError(words)));
    }

    Future<Object?> add() => inspector.addKeyframe(
      composition: main_,
      layer: a,
      path: opacityPath,
      time: 1,
    );

    test('to a keyframe added with no clock named is a count alone, which is '
        'why the controller names the clock always', () async {
      await misread(
        add,
        recordedAnswer(
          session,
          'the engine\'s answer to a keyframe added with no clock named',
        ),
        '`prop.addKey`: the engine replied with a number where an object was '
        'expected',
      );
    });

    test('to a keyframe added, with each field it is read by named '
        'otherwise', () async {
      final String answer = recordedAnswer(session, 'add a keyframe');
      for (final (String field, String expected) in <(String, String)>[
        ('layerTime', 'a number'),
        ('compTime', 'a number'),
        ('count', 'a whole number'),
      ]) {
        await misread(
          add,
          renamed(answer, <Object>[field]),
          '`prop.addKey`: the engine replied with nothing for `$field` where '
          '$expected was expected',
        );
      }
    });

    test('to a keyframe moved, with each field it is read by named '
        'otherwise', () async {
      final String answer = recordedAnswer(session, 'move a keyframe');
      for (final String field in <String>['layerTime', 'compTime']) {
        await misread(
          () => inspector.moveKeyframe(
            composition: main_,
            layer: a,
            path: opacityPath,
            from: 3,
            to: 6,
          ),
          renamed(answer, <Object>[field]),
          '`keys.set`: the engine replied with nothing for `$field` where a '
          'number was expected',
        );
      }
    });

    test('to a keyframe removed, with none gone, with two, with no count, and '
        'with no results', () async {
      final String answer = recordedAnswer(session, 'remove a keyframe');
      const List<Object> held = <Object>['results', 0, 'keys'];
      const List<Object> left = <Object>['results', 2, 'keys'];
      Future<Object?> remove() => inspector.removeKeyframe(
        composition: main_,
        layer: a,
        path: opacityPath,
        time: 3,
      );
      for (final Object? keys in <Object?>[
        at(jsonOf(answer), held),
        <Object?>[],
      ]) {
        await misread(
          remove,
          withField(answer, left, keys),
          '`engine.batch`: the engine replied with a list for '
          '`results[0].keys` where one keyframe gone from '
          '`results[2].keys` was expected',
        );
      }
      await misread(
        remove,
        withField(answer, <Object>['results', 1], null),
        '`engine.batch`: the engine replied with null for `results[1]` where '
        'a whole number was expected',
      );
      await misread(
        remove,
        renamed(answer, <Object>['results']),
        '`engine.batch`: the engine replied with nothing for `results` where '
        'a list was expected',
      );
      await misread(
        remove,
        renamed(answer, <Object>[...held, 1, 'layerTime']),
        '`engine.batch`: the engine replied with nothing for '
        '`results[0].keys[1].layerTime` where a number was expected',
      );
    });

    test('to an effect added, with two instances, and with each field it is '
        'read by named otherwise', () async {
      final String answer = recordedAnswer(
        session,
        'add an effect by its name',
      );
      Future<Object?> effect() => inspector.addEffect(
        composition: main_,
        layer: a,
        effect: 'Gaussian Blur',
      );
      await misread(
        effect,
        withField(answer, <Object>['effects'], <int>[52, 53]),
        '`effect.apply`: the engine replied with a list for `effects` where '
        'one item was expected',
      );
      await misread(
        effect,
        withField(answer, <Object>['paths'], <String>[]),
        '`effect.apply`: the engine replied with a list for `paths` where one '
        'item was expected',
      );
      for (final (String field, String expected) in <(String, String)>[
        ('effect', 'text'),
        ('effects', 'a list'),
        ('paths', 'a list'),
      ]) {
        await misread(
          effect,
          renamed(answer, <Object>[field]),
          '`effect.apply`: the engine replied with nothing for `$field` where '
          '$expected was expected',
        );
      }
    });

    test('to an expression it could not read, with each field named '
        'otherwise, and an answer that is none of the three it gives', () async {
      final String answer = recordedAnswer(
        session,
        'an expression the engine cannot read',
      );
      Future<Object?> expression() => inspector.setExpression(
        composition: main_,
        layer: a,
        path: scalePath,
        expression: 'this is ( not javascript',
      );
      for (final String field in <String>['expression', 'error']) {
        await misread(
          expression,
          renamed(answer, <Object>[field]),
          '`prop.setExpression`: the engine replied with nothing for `$field` '
          'where text was expected',
        );
      }
      // The engine answers text, an object or nothing. A number is none of them: the line is the
      // engine's own, around a text it never wrote.
      await misread(
        expression,
        asToolResult('5'),
        '`prop.setExpression`: the engine replied with a number where an '
        'object was expected',
      );
    });
  });

  group('a drag over a stand-in engine', () {
    late Harness h;
    late ManualFrames frames;
    late InspectorController inspector;

    setUp(() {
      h = Harness();
      frames = ManualFrames();
      inspector = InspectorController(h.document, frames: frames);
    });

    DocumentGesture<Object> begin() =>
        inspector.beginValue(composition: 1, layer: 2, path: opacityPath);

    test('sends one call for the many events of one frame', () async {
      final DocumentGesture<Object> scrub = begin();
      for (int event = 1; event <= 20; event++) {
        scrub.update(event);
      }
      expect(h.transport.requests, isEmpty);
      frames.frame();
      await settle();
      expect(h.transport.requests, hasLength(1));
      final String undoStep = undoStepOf(
        EngineCommandIds.propSet,
        commandParams(h.transport).single,
      );
      await expectMadeBy(commandParams(h.transport), (
        EffectsEngine engine,
        _,
      ) async {
        await engine.prop.set_(
          layer: ItemReference.id(2),
          path: opacityPath,
          value: 20,
          merge: undoStep,
          comp: ItemReference.number(1),
        );
      });
      expect(DocumentDoor.of(h.document).isBurstOpen, isTrue);
      await scrub.end();
      expect(h.transport.requests, hasLength(1));
    });

    test('that is cancelled ends its burst, and sends nothing more', () async {
      final DocumentGesture<Object> scrub = begin()..update(1);
      frames.frame();
      await settle();
      scrub.update(2);
      expect(DocumentDoor.of(h.document).isBurstOpen, isTrue);
      await scrub.cancel();
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      expect(frames.isAsked, isFalse);
      expect(h.transport.requests, hasLength(1));
    });

    test('whose controller is disposed of ends its burst', () async {
      final DocumentGesture<Object> scrub = begin()..update(1);
      final DocumentGesture<double> drag = inspector.beginKeyframeMove(
        composition: 1,
        layer: 2,
        path: opacityPath,
        from: 1,
      )..update(2);
      expect(DocumentDoor.of(h.document).isBurstOpen, isTrue);
      expect(frames.asked, hasLength(2));
      inspector.dispose();
      await settle();
      h.expectRunning();
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      expect(frames.isAsked, isFalse);
      expect((scrub.hasEnded, drag.hasEnded), (true, true));
      expect(h.transport.requests, isEmpty);
    });

    test('whose document is disposed of ends its burst', () async {
      final DocumentGesture<Object> scrub = begin()..update(1);
      await h.document.dispose();
      await settle();
      expect(scrub.hasEnded, isTrue);
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      expect(frames.isAsked, isFalse);
    });
  });

  group('the layers an inspector shows', () {
    late Harness h;
    late InspectorController inspector;

    setUp(() {
      h = Harness();
      inspector = InspectorController(h.document, frames: ManualFrames());
    });

    test('are those selected in the active composition, read once it is '
        'listened to', () async {
      expect(inspector.selected.value, isNull);
      await settle();
      expect(h.transport.lines, isEmpty, reason: 'nobody listens');
      final Calls told = Calls(inspector.selected);
      await settle();
      expect(
        inspector.selected.value,
        const InspectedLayers(composition: 1, layers: <int>[345]),
      );
      expect(told.count, 1);
    });

    test('tell their listeners once when the selection changes, once when the '
        'active composition does, and not when neither did', () async {
      final Calls told = Calls(inspector.selected);
      await settle();
      h.engine.state(recorded('facts.layer.select.5.get_state'));
      await h.edit();
      expect(
        inspector.selected.value,
        const InspectedLayers(composition: 1, layers: <int>[138]),
      );
      expect(told.count, 2);
      await h.edit();
      expect(told.count, 2, reason: 'a round that changed nothing');
      h.engine.state(recorded('facts.comp.activateRecent.5.get_state'));
      await h.edit();
      expect(
        inspector.selected.value,
        const InspectedLayers(composition: 177, layers: <int>[314]),
      );
      expect(told.count, 3, reason: 'both slices changed, in one round');
      h.engine.state(recorded('facts.edit.deselectAll.5.get_state'));
      await h.edit();
      expect(
        inspector.selected.value,
        const InspectedLayers(composition: 1, layers: <int>[]),
      );
      expect(told.count, 4);
    });

    test('tell nobody once their listener has left, or the controller was '
        'disposed of', () async {
      final Calls told = Calls(inspector.selected);
      await settle();
      told.stop();
      h.engine.state(recorded('facts.layer.select.5.get_state'));
      await h.edit();
      expect(told.count, 1);
      final Calls again = Calls(inspector.selected);
      inspector.dispose();
      h.engine.state(recorded('facts.edit.deselectAll.5.get_state'));
      await h.edit();
      expect(again.count, 0);
      Calls(inspector.selected);
    });
  });
}
