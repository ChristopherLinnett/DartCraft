// The timeline's controller over the engine's recorded replies: each operation leaves the layers
// slice equal to the engine's answer and is taken back whole by one undo, a refusal surfaces
// typed and leaves the slice true, and a drag is paced, one burst and one undo step.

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

/// The recording's composition and its layers, from the top one down: C, B, A.
const int main_ = 1;
const int a = 4;
const int b = 28;
const int c = 52;

/// When a layer shows and where its time starts: its id, in point, out point and start.
typedef Span = (int id, double inPoint, double outPoint, double start);

/// The spans of [layers], in their order.
List<Span> spans(CompositionLayers? layers) => <Span>[
  for (final LayerState layer in layers!.layers)
    (layer.id, layer.inPoint, layer.outPoint, layer.start),
];

/// The ids of [layers], in their order.
List<int> order(CompositionLayers? layers) => <int>[
  for (final LayerState layer in layers!.layers) layer.id,
];

/// A drag of [rig]'s timeline of where [layers] of the recording's composition start to show when
/// [inPoints], and of where they stop showing otherwise.
DocumentGesture<double> trim(Rig rig, List<int> layers, bool inPoints) =>
    (inPoints ? rig.timeline.beginTrimIn : rig.timeline.beginTrimOut)(
      composition: main_,
      layers: layers,
      frameRate: 30,
    );

/// A timeline's controller over one case of the recorded session.
final class Rig {
  /// A rig placed at the start of the case [name].
  Rig(String name) : session = RecordedSession('ct.timeline')..open(name) {
    document = EffectsDocument(session.transport);
    timeline = TimelineController(document, frames: frames);
    layers = document.composition(main_).layers;
    told = Calls(layers);
  }

  /// The recorded session.
  final RecordedSession session;

  /// The frames of the controller's gestures.
  final ManualFrames frames = ManualFrames();

  /// The document over the session.
  late final EffectsDocument document;

  /// The controller under test.
  late final TimelineController timeline;

  /// The slice a timeline shows its rows from.
  late final DocumentSlice<CompositionLayers> layers;

  /// How often the slice told its listener.
  late final Calls told;

  /// What the engine answers for the composition's layers at the point the session has reached.
  CompositionLayers get engine =>
      session.engineSays(const ReadComposition(main_)).layers;

  /// Lets the first round read, and answers what the layers are before the case's operation.
  Future<CompositionLayers> before() async {
    await settle();
    expect(layers.value, engine);
    return layers.value!;
  }

  /// Lets the round after a call end, and fails unless the slice holds the engine's answer.
  Future<void> read() async {
    await settle();
    expect(layers.value, engine);
    expect(layers.error.value, isNull);
    expect(document.error.value, isNull);
  }

  /// Undoes one step, and fails unless the slice then holds [before] and the engine's answer.
  Future<void> undoRestores(CompositionLayers before) async {
    await document.engine.edit.undo();
    await read();
    expect(layers.value, before);
    session.expectDone();
  }

  /// Begins one frame and lets what it started run.
  Future<void> frame() async {
    frames.frame();
    await settle();
  }

  /// The parameters of the commands the session answered, in order.
  List<Map<String, Object?>> get sent => <Map<String, Object?>>[
    for (final Answered one in session.answered)
      one.params! as Map<String, Object?>,
  ];
}

/// What a drag of layers changes, and so which amount each of its calls carries.
enum Dragged {
  /// The layers move in time, both points and their start together.
  layers,

  /// Where the layers start to show.
  inPoint,

  /// Where the layers stop showing.
  outPoint,
}

/// Fails unless [sent] is, whole and in order, one request for each of [amounts], each moving
/// what [dragged] names of [layers] by that amount, made through the generated call itself with
/// the undo step the first of [sent] carries and the recordings' composition named as a
/// controller names it: what one drag sends, with no key of the engine's written here.
Future<void> expectDragSent(
  List<Map<String, Object?>> sent,
  Dragged dragged, {
  required List<int> layers,
  required List<double> amounts,
}) async {
  final String undoStep = await undoStepOf(sent.first);
  await expectMadeBy(sent, (
    EffectsEngine engine,
    Map<String, Object?> Function(int composition) inComposition,
  ) async {
    for (final double amount in amounts) {
      await engine.layer.timing(
        layers: layers,
        delta: dragged == Dragged.layers ? amount : null,
        inDelta: dragged == Dragged.inPoint ? amount : null,
        outDelta: dragged == Dragged.outPoint ? amount : null,
        merge: undoStep,
        extra: inComposition(main_),
      );
    }
  });
}

void main() {
  group('each operation leaves the layers slice equal to the engine\'s answer, '
      'and one undo takes it back whole', () {
    test('move by an amount: each layer moves whole', () async {
      final Rig rig = Rig('move by');
      final CompositionLayers before = await rig.before();
      await rig.timeline.move(composition: main_, layers: <int>[a, b], by: 1.5);
      await rig.read();
      expect(spans(rig.layers.value), <Span>[
        (c, 0, 10, 0),
        (b, 1.5, 11.5, 1.5),
        (a, 1.5, 11.5, 1.5),
      ]);
      await expectMadeBy(rig.sent, (
        EffectsEngine engine,
        Map<String, Object?> Function(int composition) inComposition,
      ) async {
        await engine.layer.timing(
          layers: <int>[a, b],
          delta: 1.5,
          extra: inComposition(main_),
        );
      });
      await rig.undoRestores(before);
    });

    test('move to a start', () async {
      final Rig rig = Rig('move to');
      final CompositionLayers before = await rig.before();
      await rig.timeline.move(composition: main_, layers: <int>[a], to: 2);
      await rig.read();
      expect(spans(rig.layers.value).last, (a, 2.0, 12.0, 2.0));
      await rig.undoRestores(before);
    });

    test('trim to an in point and an out point: the start stays', () async {
      final Rig rig = Rig('trim to');
      final CompositionLayers before = await rig.before();
      await rig.timeline.trim(
        composition: main_,
        layers: <int>[a],
        inPoint: 1,
        outPoint: 6,
      );
      await rig.read();
      expect(spans(rig.layers.value).last, (a, 1.0, 6.0, 0.0));
      await rig.undoRestores(before);
    });

    test('trim by amounts: each layer from its own points', () async {
      final Rig rig = Rig('trim by');
      final CompositionLayers before = await rig.before();
      await rig.timeline.trim(
        composition: main_,
        layers: <int>[a, b],
        inBy: 0.5,
        outBy: -0.5,
      );
      await rig.read();
      expect(spans(rig.layers.value), <Span>[
        (c, 0, 10, 0),
        (b, 0.5, 9.5, 0),
        (a, 0.5, 9.5, 0),
      ]);
      await rig.undoRestores(before);
    });

    test('split at the playhead: the ids of the layers made are the engine\'s '
        'answer', () async {
      final Rig rig = Rig('split');
      final CompositionLayers before = await rig.before();
      final List<int> made = await rig.timeline.split(
        composition: main_,
        layers: <int>[a, b],
      );
      await rig.read();
      expect(made, <int>[100, 124]);
      expect(spans(rig.layers.value), <Span>[
        (c, 0, 10, 0),
        (124, 4, 10, 0),
        (b, 0, 4, 0),
        (100, 4, 10, 0),
        (a, 0, 4, 0),
      ]);
      await rig.undoRestores(before);
    });

    test('reorder to a place', () async {
      final Rig rig = Rig('reorder to a place');
      final CompositionLayers before = await rig.before();
      expect(order(before), <int>[c, b, a]);
      await rig.timeline.reorder(
        composition: main_,
        layers: <int>[a],
        index: 1,
      );
      await rig.read();
      expect(order(rig.layers.value), <int>[a, c, b]);
      await rig.undoRestores(before);
    });

    test('reorder above a layer', () async {
      final Rig rig = Rig('reorder above a layer');
      final CompositionLayers before = await rig.before();
      await rig.timeline.reorder(
        composition: main_,
        layers: <int>[c],
        above: a,
      );
      await rig.read();
      expect(order(rig.layers.value), <int>[b, c, a]);
      await rig.undoRestores(before);
    });

    test('reorder to the back', () async {
      final Rig rig = Rig('reorder to the back');
      final CompositionLayers before = await rig.before();
      await rig.timeline.reorder(
        composition: main_,
        layers: <int>[c],
        to: LayerArrangeTo.back,
      );
      await rig.read();
      expect(order(rig.layers.value), <int>[b, a, c]);
      await expectMadeBy(rig.sent, (
        EffectsEngine engine,
        Map<String, Object?> Function(int composition) inComposition,
      ) async {
        await engine.layer.arrange(
          layers: <int>[c],
          to: LayerArrangeTo.back,
          extra: inComposition(main_),
        );
      });
      await rig.undoRestores(before);
    });

    test('split in a composition that is not the active one: at that '
        'composition\'s own playhead, and it is the active one from then on, '
        'an undo too', () async {
      final Rig rig = Rig('split in a composition that is not active');
      final DocumentSlice<ActiveCompositionState> active =
          rig.document.activeComposition..addListener(() {});
      final DocumentSlice<PlayheadState> playhead = rig.document.playhead
        ..addListener(() {});
      final CompositionLayers before = await rig.before();
      expect(active.value!.active, 75);
      expect(playhead.value!.secondsOf(75), 1.0);
      expect(playhead.value!.secondsOf(main_), 4.0);
      final List<int> made = await rig.timeline.split(
        composition: main_,
        layers: <int>[a],
      );
      await rig.read();
      expect(made, <int>[100]);
      expect(spans(rig.layers.value).sublist(2), <Span>[
        (100, 4, 10, 0),
        (a, 0, 4, 0),
      ]);
      expect(active.value!.active, main_);
      await rig.undoRestores(before);
      expect(
        active.value!.active,
        main_,
        reason:
            'an undo takes back the split, and leaves the composition active',
      );
    });
  });

  group('a drag is one undo step', () {
    test('a move of two layers: its calls are whole frames further each, carry '
        'one key, and one undo takes them all back', () async {
      final Rig rig = Rig('drag a move');
      final CompositionLayers before = await rig.before();
      final DocumentGesture<double> drag = rig.timeline.beginMove(
        composition: main_,
        layers: <int>[a, b],
        frameRate: 30,
      );
      drag
        ..update(0.1)
        ..update(0.2);
      await rig.frame();
      drag.update(0.5);
      await rig.frame();
      drag.update(0.74);
      expect(drag.pending.value, 22 / 30, reason: 'kept to whole frames');
      await drag.end();
      expect(drag.pending.value, isNull);
      await rig.read();
      expect(drag.answered, 3);
      expect(spans(rig.layers.value), <Span>[
        (c, 0, 10, 0),
        (b, 22 / 30, 10 + 22 / 30, 22 / 30),
        (a, 22 / 30, 10 + 22 / 30, 22 / 30),
      ]);
      await expectDragSent(
        rig.sent,
        Dragged.layers,
        layers: <int>[a, b],
        amounts: <double>[6 / 30, 9 / 30, 7 / 30],
      );
      expect(await undoStepOf(rig.sent.first), startsWith('effects_dart.'));
      await rig.undoRestores(before);
      expect(jsonDecode(rig.session.answered.last.line.text), <String, Object?>{
        'steps': 1,
        'undone': 'Layer Timing',
      });
    });

    test('a drag of an in point', () async {
      final Rig rig = Rig('drag an in point');
      final CompositionLayers before = await rig.before();
      final DocumentGesture<double> drag = rig.timeline.beginTrimIn(
        composition: main_,
        layers: <int>[a],
        frameRate: 30,
      )..update(1);
      await rig.frame();
      drag.update(2);
      await drag.end();
      await rig.read();
      expect(spans(rig.layers.value).last, (a, 2.0, 10.0, 0.0));
      await expectDragSent(
        rig.sent,
        Dragged.inPoint,
        layers: <int>[a],
        amounts: <double>[1, 1],
      );
      await rig.undoRestores(before);
    });

    test('a drag of an out point', () async {
      final Rig rig = Rig('drag an out point');
      final CompositionLayers before = await rig.before();
      final DocumentGesture<double> drag = rig.timeline.beginTrimOut(
        composition: main_,
        layers: <int>[a],
        frameRate: 30,
      )..update(-1);
      await rig.frame();
      drag.update(-3);
      await drag.end();
      await rig.read();
      expect(spans(rig.layers.value).last, (a, 0.0, 7.0, 0.0));
      await expectDragSent(
        rig.sent,
        Dragged.outPoint,
        layers: <int>[a],
        amounts: <double>[-1, -2],
      );
      await rig.undoRestores(before);
    });

    test('no two drags share a key: one after another, two at once, of two '
        'controllers, and over two documents', () async {
      final Harness h = Harness();
      final Harness another = Harness();
      final ManualFrames frames = ManualFrames();
      final TimelineController timeline = TimelineController(
        h.document,
        frames: frames,
      );
      DocumentGesture<double> move(TimelineController over) =>
          over.beginMove(composition: main_, layers: <int>[a], frameRate: 30)
            ..update(1);
      for (int drag = 0; drag < 2; drag++) {
        await move(timeline).end();
      }
      final List<DocumentGesture<Object>> atOnce = <DocumentGesture<Object>>[
        move(timeline),
        InspectorController(h.document, frames: frames).beginValue(
          composition: main_,
          layer: a,
          path: 'transform/opacity',
        )..update(50),
        move(TimelineController(another.document, frames: frames)),
      ];
      frames.frame();
      await settle();
      for (final DocumentGesture<Object> gesture in atOnce) {
        await gesture.end();
      }
      final List<Object?> keys = <Object?>[
        for (final RecordingTransport transport in <RecordingTransport>[
          h.transport,
          another.transport,
        ])
          for (final Map<String, Object?> params in commandParams(transport))
            await undoStepOf(params),
      ];
      expect(keys, hasLength(5));
      expect(keys.toSet(), hasLength(5));
      expect(keys.whereType<String>(), hasLength(5), reason: 'text, each');
    });
  });

  group('a drag that is cancelled leaves the layers as they were when it '
      'began', () {
    test('taking back what the engine took with one undo of its own', () async {
      final Rig rig = Rig('cancel a drag');
      final CompositionLayers before = await rig.before();
      final DocumentGesture<double> drag = rig.timeline.beginMove(
        composition: main_,
        layers: <int>[a],
        frameRate: 30,
      )..update(1);
      await rig.frame();
      drag.update(2);
      expect(await drag.cancel(), isTrue);
      await rig.read();
      expect(drag.answered, 1);
      expect(rig.layers.value, before);
      rig.session.expectDone();
      expect(rig.session.answered.map((Answered one) => one.command), <String>[
        EngineCommandIds.layerTiming,
        EngineCommandIds.editUndo,
      ]);
      expect(jsonDecode(rig.session.answered.last.line.text), <String, Object?>{
        'steps': 1,
        'undone': 'Layer Timing',
      });
    });

    test('once its call in flight is answered', () async {
      final Rig rig = Rig('cancel a drag');
      final CompositionLayers before = await rig.before();
      final DocumentGesture<double> drag = rig.timeline.beginMove(
        composition: main_,
        layers: <int>[a],
        frameRate: 30,
      )..update(1);
      rig.session.transport.holdRequests = true;
      await rig.frame();
      drag.update(2);
      final Future<bool> cancelled = drag.cancel();
      await settle();
      expect(rig.session.answered, isEmpty, reason: 'the call is unanswered');
      rig.session.transport.holdRequests = false;
      rig.session.transport.answerHeldRequest();
      expect(await cancelled, isTrue);
      await rig.read();
      expect(rig.layers.value, before);
      rig.session.expectDone();
    });

    test('undoing nothing when its calls changed nothing', () async {
      final Rig rig = Rig('cancel a drag that changed nothing');
      final CompositionLayers before = await rig.before();
      expect(spans(before).last, (a, 0.0, 10.0, 0.0));
      final DocumentGesture<double> drag = rig.timeline.beginTrimIn(
        composition: main_,
        layers: <int>[a],
        frameRate: 30,
      )..update(-1);
      await rig.frame();
      expect(drag.answered, 1);
      expect(await drag.cancel(), isTrue);
      await rig.read();
      expect(rig.layers.value, before);
      rig.session.expectDone();
      expect(rig.session.answered.map((Answered one) => one.command), <String>[
        EngineCommandIds.layerTiming,
      ], reason: 'an undo would take back the step before the drag');
    });

    test('unless another change was made beside it, which it keeps with its '
        'own', () async {
      final Rig rig = Rig('cancel a drag beside another change');
      await rig.before();
      final DocumentGesture<double> drag = rig.timeline.beginMove(
        composition: main_,
        layers: <int>[a],
        frameRate: 30,
      )..update(1);
      await rig.frame();
      await rig.timeline.reorder(
        composition: main_,
        layers: <int>[c],
        to: LayerArrangeTo.back,
      );
      expect(await drag.cancel(), isFalse);
      await rig.read();
      expect(spans(rig.layers.value), <Span>[
        (b, 0, 10, 0),
        (a, 1, 11, 1),
        (c, 0, 10, 0),
      ]);
      rig.session.expectDone();
    });

    test('taking back, where the drag changed nothing, the step another '
        'change made on the state the drag began from: the history says where '
        'a step stands, and not whose it is', () async {
      final Rig rig = Rig(
        'cancel a drag that changed nothing beside another change',
      );
      final CompositionLayers before = await rig.before();
      expect(order(before), <int>[c, b, a]);
      final DocumentGesture<double> drag = rig.timeline.beginTrimIn(
        composition: main_,
        layers: <int>[a],
        frameRate: 30,
      )..update(-1);
      await rig.frame();
      await rig.timeline.reorder(
        composition: main_,
        layers: <int>[c],
        to: LayerArrangeTo.back,
      );
      expect(await drag.cancel(), isTrue);
      await rig.read();
      expect(rig.layers.value, before);
      rig.session.expectDone();
      expect(rig.session.answered.map((Answered one) => one.command), <String>[
        EngineCommandIds.layerTiming,
        EngineCommandIds.layerArrange,
        EngineCommandIds.editUndo,
      ], reason: 'the session holds the undo to the state its recipe names');
    });
  });

  group('a trim drag that passes a stop leaves each point where the finger '
      'is when it comes back, as the engine holds it', () {
    /// Where [layer] starts to show in [layers] when [inPoints], and where it stops otherwise.
    double point(CompositionLayers? layers, int layer, bool inPoints) {
      final Span span = spans(layers).firstWhere((Span one) => one.$1 == layer);
      return inPoints ? span.$2 : span.$3;
    }

    for (final (String name, bool inPoints, double past, double back)
        in <(String, bool, double, double)>[
          ('drag in past the other point and back', true, 20, 5),
          ('drag in past the start and back', true, -3, 2),
          ('drag out past the other point and back', false, -20, -3),
          ('drag out past the end and back', false, 3, -2),
        ]) {
      test('$name: one undo step, and pending is what the engine holds after '
          'each call', () async {
        final Rig rig = Rig(name);
        final CompositionLayers before = await rig.before();
        final DocumentGesture<double> drag = trim(rig, <int>[a], inPoints)
          ..update(past);
        await rig.frame();
        expect(
          drag.pending.value,
          moreOrLessEquals(
            point(rig.engine, a, inPoints) - point(before, a, inPoints),
          ),
          reason: 'the engine stopped the point short of the finger',
        );
        drag.update(back);
        await drag.end();
        await rig.read();
        expect(drag.answered, 2);
        expect(
          point(rig.layers.value, a, inPoints),
          moreOrLessEquals(point(before, a, inPoints) + back),
        );
        await rig.undoRestores(before);
      });
    }

    test('a cancel after a drag past a stop restores the layer', () async {
      final Rig rig = Rig('cancel a trim past a stop');
      final CompositionLayers before = await rig.before();
      final DocumentGesture<double> drag = trim(rig, <int>[a], true)
        ..update(20);
      await rig.frame();
      drag.update(5);
      await rig.frame();
      expect(drag.pending.value, 5.0);
      expect(await drag.cancel(), isTrue);
      await rig.read();
      expect(drag.answered, 2);
      expect(rig.layers.value, before);
      rig.session.expectDone();
    });

    /// Begins the case [name] with a drag of the in points of B and A to 1.5 s before where they
    /// began, which the composition's start stops B at first, and then on to 1 s after; answers
    /// the rig, the layers before the drag and the drag.
    Future<(Rig, CompositionLayers, DocumentGesture<double>)> dragTwo(
      String name,
    ) async {
      final Rig rig = Rig(name);
      final CompositionLayers before = await rig.before();
      final DocumentGesture<double> drag = trim(rig, <int>[b, a], true)
        ..update(-1.5);
      await rig.frame();
      expect(
        drag.pending.value,
        moreOrLessEquals(point(rig.engine, b, true) - point(before, b, true)),
        reason: 'the first of the layers stopped at the composition\'s start',
      );
      drag.update(1);
      return (rig, before, drag);
    }

    test('two layers where one meets its stop first are each sent what it has '
        'left to go, in one undo step', () async {
      final (Rig rig, CompositionLayers before, DocumentGesture<double> drag) =
          await dragTwo('drag two layers where one meets its stop first');
      await drag.end();
      await rig.read();
      expect(drag.answered, 2);
      for (final int layer in <int>[a, b]) {
        expect(
          point(rig.layers.value, layer, true),
          moreOrLessEquals(point(before, layer, true) + 1),
        );
      }
      await rig.undoRestores(before);
    });

    test('a cancel of two layers where one met its stop first restores '
        'both', () async {
      final (
        Rig rig,
        CompositionLayers before,
        DocumentGesture<double> drag,
      ) = await dragTwo(
        'cancel a drag of two layers where one meets its stop first',
      );
      await rig.frame();
      expect(await drag.cancel(), isTrue);
      await rig.read();
      expect(drag.answered, 2);
      expect(rig.layers.value, before);
      rig.session.expectDone();
    });

    test('of a layer the composition does not hold ends with an error that '
        'names it, and sends nothing', () async {
      final Rig rig = Rig('drag an in point');
      await rig.before();
      final DocumentGesture<double> drag = trim(rig, <int>[999], true)
        ..update(1);
      await rig.frame();
      expect(
        drag.error.value,
        refusedArgument('composition $main_ holds no layer 999 to trim'),
      );
      expect(rig.session.answered, isEmpty);
    });
  });

  group('a trim drag, whose reads of where the engine holds its points are '
      'its gesture\'s own,', () {
    const NotFoundException refusal = NotFoundException(
      'no composition 1',
      message: 'no composition 1',
    );

    /// Whether [line] is the read of the recording's composition alone, outside any round.
    bool readsTheCompositionAlone(String line) =>
        callsOf(line).singleOrNull == readComposition;

    /// Makes the [nth] read of the composition alone from now on, counted from 1, fail with
    /// [refusal], and leaves every other line to the session.
    void failCompositionRead(Rig rig, int nth) {
      final String? Function(String line) answer =
          rig.session.transport.answerLine!;
      int reads = 0;
      rig.session.transport.answerLine = (String line) {
        if (readsTheCompositionAlone(line) && ++reads == nth) {
          throw refusal;
        }
        return answer(line);
      };
    }

    /// Answers the lines [transport] holds, the oldest first, until the one that waits first is the
    /// read of the composition alone.
    Future<void> answerUntilTheCompositionReadWaits(
      RecordingTransport transport,
    ) async {
      while (!readsTheCompositionAlone(transport.held.first.line)) {
        transport.answerHeld();
        await settle();
      }
    }

    /// Begins the case [name] with a drag of A's in point to [first] and on to [second], each sent
    /// in a frame of its own, and leaves the read after the second call waiting once that call is
    /// answered; answers the rig, the layers before the drag and the drag.
    Future<(Rig, CompositionLayers, DocumentGesture<double>)>
    readAfterACallWaits(String name, double first, double second) async {
      final Rig rig = Rig(name);
      final CompositionLayers before = await rig.before();
      final RecordingTransport transport = rig.session.transport;
      final DocumentGesture<double> drag = trim(rig, <int>[a], true)
        ..update(first);
      await rig.frame();
      drag.update(second);
      transport.holdLines = true;
      await rig.frame();
      await answerUntilTheCompositionReadWaits(transport);
      expect(drag.answered, 2, reason: 'the call landed before its read');
      return (rig, before, drag);
    }

    /// Fails the read of the composition that waits first in [rig]'s transport with [refusal], and
    /// answers every other line, as the session does.
    Future<void> failTheReadThatWaits(Rig rig) async {
      final RecordingTransport transport = rig.session.transport;
      failCompositionRead(rig, 1);
      transport.holdLines = false;
      while (transport.held.isNotEmpty) {
        transport.answerHeld();
      }
      await settle();
    }

    test('disposed of while the read of where its points begin waits, hands '
        'the engine no call', () async {
      final Rig rig = Rig('drag an in point');
      await rig.before();
      final RecordingTransport transport = rig.session.transport
        ..holdLines = true;
      final DocumentGesture<double> drag = trim(rig, <int>[a], true)..update(1);
      await rig.frame();
      await answerUntilTheCompositionReadWaits(transport);
      drag.dispose();
      transport.holdLines = false;
      transport.answerHeld();
      await settle();
      await drag.callsAnswered;
      expect(transport.requests, isEmpty);
    });

    test('that fails to read after a call that landed keeps that call '
        'answered, and ends with what the read failed with', () async {
      final Rig rig = Rig('drag an in point');
      await rig.before();
      failCompositionRead(rig, 2);
      final DocumentGesture<double> drag = trim(rig, <int>[a], true)..update(1);
      await rig.frame();
      expect(rig.session.answered, hasLength(1), reason: 'the call landed');
      expect(drag.answered, 1);
      expect(drag.error.value, same(refusal));
      await expectLater(drag.end(), throwsA(same(refusal)));
      await rig.read();
    });

    test('cancelled while its call is out takes its step back once the call '
        'is answered, and reads nothing after it', () async {
      final Rig rig = Rig('cancel a trim past a stop');
      final CompositionLayers before = await rig.before();
      final RecordingTransport transport = rig.session.transport;
      final DocumentGesture<double> drag = trim(rig, <int>[a], true)
        ..update(20);
      await rig.frame();
      drag.update(5);
      transport.holdRequests = true;
      await rig.frame();
      final Future<bool> cancelled = drag.cancel();
      await settle();
      final int reads = transport.lines.where(readsTheCompositionAlone).length;
      transport.holdRequests = false;
      transport.answerHeldRequest();
      expect(await cancelled, isTrue);
      expect(transport.lines.where(readsTheCompositionAlone), hasLength(reads));
      await rig.read();
      expect(drag.answered, 2);
      expect(rig.layers.value, before);
      rig.session.expectDone();
    });

    test('cancelled while its read after a call that landed waits, which then '
        'fails, takes its step back, and its cancel completes', () async {
      final (Rig rig, CompositionLayers before, DocumentGesture<double> drag) =
          await readAfterACallWaits('cancel a trim past a stop', 20, 5);
      final Future<bool> cancelled = drag.cancel();
      await settle();
      await failTheReadThatWaits(rig);
      expect(await cancelled, isTrue);
      expect(drag.error.value, isNull);
      await rig.read();
      expect(rig.layers.value, before);
      rig.session.expectDone();
    });

    test('disposed of while its read after a call that landed waits, which '
        'then fails, holds no error, and its end answers nothing', () async {
      final (Rig rig, _, DocumentGesture<double> drag) =
          await readAfterACallWaits('drag an in point', 1, 2);
      drag.dispose();
      await failTheReadThatWaits(rig);
      expect(drag.error.value, isNull);
      expect(await drag.end(), isNull);
      await rig.read();
    });
  });

  group('a drag takes its layers as they are when it begins', () {
    for (final (
          String name,
          DocumentGesture<double> Function(Rig rig, List<int> layers) begin,
          List<int> layers,
          List<double> values,
        )
        in <
          (
            String,
            DocumentGesture<double> Function(Rig, List<int>),
            List<int>,
            List<double>,
          )
        >[
          (
            'drag a move',
            (Rig rig, List<int> layers) => rig.timeline.beginMove(
              composition: main_,
              layers: layers,
              frameRate: 30,
            ),
            <int>[a, b],
            <double>[0.2, 0.5, 0.74],
          ),
          (
            'drag an in point',
            (Rig rig, List<int> layers) => trim(rig, layers, true),
            <int>[a],
            <double>[1, 2],
          ),
          (
            'drag an out point',
            (Rig rig, List<int> layers) => trim(rig, layers, false),
            <int>[a],
            <double>[-1, -3],
          ),
        ]) {
      test('$name: an id added to the caller\'s list once it is under way '
          'changes nothing of it', () async {
        final Rig rig = Rig(name);
        final CompositionLayers before = await rig.before();
        final List<int> given = <int>[...layers];
        final DocumentGesture<double> drag = begin(rig, given)
          ..update(values.first);
        await rig.frame();
        given.add(c);
        for (final double value in values.skip(1)) {
          drag.update(value);
          await rig.frame();
        }
        await drag.end();
        await rig.read();
        expect(drag.answered, values.length);
        await rig.undoRestores(before);
      });
    }
  });

  group('an operation the engine refuses surfaces its typed error and leaves '
      'the slice true', () {
    test('a move of a layer that is none', () async {
      final Rig rig = Rig('refused: a layer that is none');
      final CompositionLayers before = await rig.before();
      await expectLater(
        rig.timeline.move(composition: main_, layers: <int>[999], by: 1),
        throwsA(
          refusedCommand(
            EngineCommandIds.layerTiming,
            'no layer 999 (use a layer id, "@id", "#n" or a name from comp.info)',
          ),
        ),
      );
      await rig.read();
      expect(rig.layers.value, before);
      rig.session.expectDone();
    });

    test('a reorder above one of the layers moved', () async {
      final Rig rig = Rig('refused: above itself');
      final CompositionLayers before = await rig.before();
      await expectLater(
        rig.timeline.reorder(composition: main_, layers: <int>[a], above: a),
        throwsA(
          refusedCommand(
            EngineCommandIds.layerArrange,
            'invalid parameters for `layer.arrange`: `above` must be a layer '
            'that isn\'t being moved',
          ),
        ),
      );
      await rig.read();
      expect(rig.layers.value, before);
      rig.session.expectDone();
    });

    test('a reorder of layers that are all locked', () async {
      final Rig rig = Rig('refused: every layer locked');
      final CompositionLayers before = await rig.before();
      await expectLater(
        rig.timeline.reorder(composition: main_, layers: <int>[a], index: 1),
        throwsA(
          refusedCommand(
            EngineCommandIds.layerArrange,
            'invalid parameters for `layer.arrange`: “A” is locked (Layer ▸ '
            'Switches ▸ Unlock All Layers)',
          ),
        ),
      );
      await rig.read();
      expect(rig.layers.value, before);
      rig.session.expectDone();
    });

    test('a split of a layer that is none: nothing is changed', () async {
      final Rig rig = Rig('refused: a split of a layer that is none');
      final CompositionLayers before = await rig.before();
      await expectLater(
        rig.timeline.split(composition: main_, layers: <int>[999]),
        throwsA(
          refusedCommand(
            EngineCommandIds.engineBatch,
            'step 2 (edit.splitLayer): no layer 999 (use a layer id, "@id", "#n" or '
            'a name from comp.info); the batch was rolled back (nothing '
            'changed)',
          ),
        ),
      );
      await rig.read();
      expect(rig.layers.value, before);
      rig.session.expectDone();
    });

    test('the error is the transport\'s own, whatever its type, and is thrown '
        'from the call\'s future', () async {
      final Harness h = Harness();
      final TimelineController timeline = TimelineController(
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
            () => timeline.move(composition: 1, layers: <int>[9], by: 1),
            () => timeline.trim(composition: 1, layers: <int>[9], inBy: 1),
            () => timeline.split(composition: 1, layers: <int>[9]),
            () => timeline.reorder(composition: 1, layers: <int>[9], index: 1),
          ]) {
        final Future<Object?> made = call();
        await expectLater(made, throwsA(same(failure)));
      }
    });

    test('a drag whose call is refused ends, and its end throws the '
        'error', () async {
      final Harness h = Harness();
      final ManualFrames frames = ManualFrames();
      final TimelineController timeline = TimelineController(
        h.document,
        frames: frames,
      );
      const NotFoundException failure = NotFoundException(
        'no layer 9',
        message: 'no layer 9',
      );
      final DocumentGesture<double> drag = timeline.beginMove(
        composition: 1,
        layers: <int>[9],
        frameRate: 30,
      )..update(1);
      h.transport.failure = failure;
      frames.frame();
      await settle();
      h.transport.failure = null;
      expect(drag.error.value, same(failure));
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      await expectLater(drag.end(), throwsA(same(failure)));
    });
  });

  group('a reply that is not what a split answers is a typed error that names '
      'the command and the field: the engine\'s recorded answer', () {
    final String answer = recordedAnswer('ct.timeline', 'split');

    Future<Object?> splitAnswered(String line) {
      final Harness h = Harness();
      h.transport.reply = asExecReply(line);
      return TimelineController(
        h.document,
        frames: ManualFrames(),
      ).split(composition: 1, layers: <int>[a, b]);
    }

    test('as it was recorded is read', () async {
      expect(await splitAnswered(answer), <int>[100, 124]);
    });

    test('with no results', () async {
      await expectLater(
        splitAnswered(renamed(answer, <Object>['results'])),
        throwsA(
          internalError(
            '`engine.batch`: the engine replied with nothing for `results` '
            'where a list was expected',
          ),
        ),
      );
    });

    test('with the result of its first step alone', () async {
      await expectLater(
        splitAnswered(
          withField(
            answer,
            <Object>['results'],
            <Object?>[
              at(jsonOf(answer), <Object>['results', 0]),
            ],
          ),
        ),
        throwsA(
          internalError(
            '`engine.batch`: the engine replied with nothing for '
            '`results[1]` where a result of each step was expected',
          ),
        ),
      );
    });

    test('with an id that is no whole number', () async {
      await expectLater(
        splitAnswered(withField(answer, <Object>['results', 1, 1], '124')),
        throwsA(
          internalError(
            '`engine.batch`: the engine replied with text for '
            '`results[1][1]` where a whole number was expected',
          ),
        ),
      );
    });
  });

  group('an argument the controller refuses itself is refused by name, and '
      'nothing is sent', () {
    late Harness h;
    late TimelineController timeline;

    setUp(() {
      h = Harness();
      timeline = TimelineController(h.document, frames: ManualFrames());
    });

    tearDown(() => expect(h.transport.requests, isEmpty));

    test('a move with neither an amount nor a start, and with both', () async {
      await expectLater(
        timeline.move(composition: 1, layers: <int>[a]),
        throwsA(
          refusedArgument(
            'move takes exactly one of by and to, and was given none',
          ),
        ),
      );
      await expectLater(
        timeline.move(composition: 1, layers: <int>[a], by: 1, to: 2),
        throwsA(
          refusedArgument(
            'move takes exactly one of by and to, and was given by and to',
          ),
        ),
      );
    });

    test('a trim of nothing', () async {
      await expectLater(
        timeline.trim(composition: 1, layers: <int>[a]),
        throwsA(
          refusedArgument(
            'trim takes at least one of inPoint, outPoint, inBy and outBy, '
            'and was given none',
          ),
        ),
      );
    });

    test('a reorder to nowhere, which the engine would take to the front, and '
        'to two places', () async {
      await expectLater(
        timeline.reorder(composition: 1, layers: <int>[a]),
        throwsA(
          refusedArgument(
            'reorder takes exactly one of index, above and to, and was given '
            'none',
          ),
        ),
      );
      await expectLater(
        timeline.reorder(
          composition: 1,
          layers: <int>[a],
          index: 2,
          to: LayerArrangeTo.back,
        ),
        throwsA(
          refusedArgument(
            'reorder takes exactly one of index, above and to, and was given '
            'index and to',
          ),
        ),
      );
    });

    test('a drag at a frame rate that is no number above 0', () {
      for (final double rate in <double>[0, -30, double.nan, double.infinity]) {
        for (final DocumentGesture<double> Function() begin
            in <DocumentGesture<double> Function()>[
              () => timeline.beginMove(
                composition: 1,
                layers: <int>[a],
                frameRate: rate,
              ),
              () => timeline.beginTrimIn(
                composition: 1,
                layers: <int>[a],
                frameRate: rate,
              ),
              () => timeline.beginTrimOut(
                composition: 1,
                layers: <int>[a],
                frameRate: rate,
              ),
            ]) {
          expect(
            begin,
            throwsA(
              refusedArgument(
                'frameRate is $rate: a frame rate is a number above 0',
              ),
            ),
          );
        }
      }
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
    });
  });

  group('a drag over a stand-in engine', () {
    late Harness h;
    late ManualFrames frames;
    late TimelineController timeline;

    setUp(() {
      h = Harness();
      frames = ManualFrames();
      timeline = TimelineController(h.document, frames: frames);
    });

    DocumentGesture<double> begin() =>
        timeline.beginMove(composition: 1, layers: <int>[a], frameRate: 30);

    test('sends one call for the many events of one frame', () async {
      final DocumentGesture<double> drag = begin();
      for (int event = 1; event <= 20; event++) {
        drag.update(event / 30);
      }
      expect(h.transport.requests, isEmpty);
      frames.frame();
      await settle();
      expect(h.transport.requests, hasLength(1));
      await expectDragSent(
        commandParams(h.transport),
        Dragged.layers,
        layers: <int>[a],
        amounts: <double>[20 / 30],
      );
      expect(DocumentDoor.of(h.document).isBurstOpen, isTrue);
      await drag.end();
      expect(h.transport.requests, hasLength(1));
    });

    test('that goes no further than a frame sends nothing', () async {
      final DocumentGesture<double> drag = begin()..update(0.01);
      expect(frames.isAsked, isFalse);
      expect(drag.pending.value, 0.0);
      await drag.end();
      expect(h.transport.requests, isEmpty);
    });

    test('that is cancelled ends its burst, and sends nothing more', () async {
      final DocumentGesture<double> drag = begin()..update(1);
      frames.frame();
      await settle();
      drag.update(2);
      expect(DocumentDoor.of(h.document).isBurstOpen, isTrue);
      await drag.cancel();
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      expect(frames.isAsked, isFalse);
      expect(h.transport.requests, hasLength(1));
    });

    test('whose controller is disposed of ends its burst, and a drag begun '
        'after that is born ended', () async {
      final DocumentGesture<double> first = begin()..update(1);
      final DocumentGesture<double> second = timeline.beginTrimIn(
        composition: 1,
        layers: <int>[a],
        frameRate: 30,
      )..update(1);
      expect(DocumentDoor.of(h.document).isBurstOpen, isTrue);
      expect(frames.asked, hasLength(2));
      timeline.dispose();
      await settle();
      h.expectRunning();
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      expect(frames.isAsked, isFalse);
      expect((first.hasEnded, second.hasEnded), (true, true));
      expect(h.transport.requests, isEmpty);
      final DocumentGesture<double> late_ = begin()..update(1);
      expect(late_.hasEnded, isTrue);
      expect(frames.isAsked, isFalse);
      await settle();
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      expect(h.transport.requests, isEmpty);
    });

    test('whose document is disposed of ends its burst', () async {
      final DocumentGesture<double> drag = begin()..update(1);
      await h.document.dispose();
      await settle();
      expect(drag.hasEnded, isTrue);
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      expect(frames.isAsked, isFalse);
    });
  });

  group('the name of the step a split makes', () {
    test('is the one the engine gives its own split', () async {
      final RecordedSession session = RecordedSession('ct.timeline')
        ..open('the engine\'s own split');
      final List<SessionLine> commands = <SessionLine>[
        for (final SessionLine line in session.lines)
          if (line.command != null) line,
      ];
      expect(commands.map((SessionLine line) => line.command), <String>[
        EngineCommandIds.editSplitLayer,
        EngineCommandIds.editUndo,
      ]);
      expect(jsonDecode(commands.last.text), <String, Object?>{
        'steps': 1,
        'undone': TimelineController.splitStepName,
      });
    });

    test('is what the engine answers an undo of the controller\'s split '
        'with', () async {
      final Rig rig = Rig('split');
      final CompositionLayers before = await rig.before();
      await rig.timeline.split(composition: main_, layers: <int>[a, b]);
      await rig.undoRestores(before);
      expect(jsonDecode(rig.session.answered.last.line.text), <String, Object?>{
        'steps': 1,
        'undone': TimelineController.splitStepName,
      });
    });
  });
}
