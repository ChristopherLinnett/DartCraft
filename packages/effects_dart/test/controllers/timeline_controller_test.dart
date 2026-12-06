// The timeline's controller over the engine's recorded replies: each operation leaves the layers
// slice equal to the engine's answer and is taken back whole by one undo, a refusal surfaces
// typed and leaves the slice true, and a drag is paced, one burst and one undo step.

import 'dart:convert';
import 'dart:math' show max, min;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/engine_methods.dart';
import 'package:effects_dart/src/state/document_door.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/expectations.dart';
import '../support/expected_requests.dart';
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

/// A timeline's controller over one case of the recorded session.
final class Rig {
  /// A rig placed at the start of the case [name].
  Rig(String name) : session = RecordedSession('ct.timeline')..open(name) {
    document = EffectsDocument(session.transport);
    timeline = TimelineController(document, frames: frames);
    layers = document.composition(main_).layers;
    told = Calls(layers);
    settings = document.composition(main_).settings;
    toldSettings = Calls(settings);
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

  /// The slice a trim drag weighs its stops from.
  late final DocumentSlice<CompositionState> settings;

  /// How often the settings slice told its listener.
  late final Calls toldSettings;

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
  String? reason,
}) async {
  final String undoStep = await undoStepOf(sent.first);
  expect(
    sent,
    await requestsMadeBy((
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
    }),
    reason: reason,
  );
}

/// The first layer of the recordings' composition, which the drags of a stand-in below stand
/// at its end.
const int atEnd = 345;

/// A stand-in answering the recordings' first composition as one of [duration] seconds with
/// the layer [atEnd] standing at it: its in at the start, its out at the duration. The
/// recordings' compositions all end on a whole number of frames; these end wherever [duration]
/// rounds to, which is what an outward trim drag has to weigh its end by.
Harness standInEndingAt(double duration) => Harness()
  ..engine.composition(
    withField(
      withField(recorded('facts.fields.2.get_comp'), <Object>[
        'duration',
      ], duration),
      <Object>['layers', 0, 'out'],
      duration,
    ),
  );

/// A timeline's controller over [h]'s document, with frames a test begins by hand, once a round
/// has read the two slices a trim drag weighs its stops from as it begins.
Future<(TimelineController, ManualFrames)> readyToTrim(Harness h) async {
  final ManualFrames frames = ManualFrames();
  final TimelineController timeline = TimelineController(
    h.document,
    frames: frames,
  );
  h.document.composition(main_).layers.addListener(() {});
  h.document.composition(main_).settings.addListener(() {});
  await settle();
  return (timeline, frames);
}

/// Whether [line] reads the recordings' first composition alone, as a trim drag's own read does.
/// A round reads it alone too, but only for a composition over the document's `heavyReadLength`
/// and only while no burst is open, which no drag below lets happen before its read answers.
bool isDragsRead(String line) =>
    listEquals(callsOf(line), const <String>[readComposition]);

/// Answers, oldest first, every line [h]'s transport holds but a trim drag's own read of the
/// composition, and lets what each answer starts run, until it holds no other.
Future<void> answerAllButTheDragsRead(Harness h) async {
  while (h.transport.held.any((HeldLine held) => !isDragsRead(held.line))) {
    h.transport.answerHeld(where: (String line) => !isDragsRead(line));
    await settle();
  }
}

/// Lets [h]'s transport answer every line from now on, the ones it holds first, oldest first.
Future<void> answerEveryLine(Harness h) async {
  h.transport.holdLines = false;
  await h.transport.answerAllHeld();
}

/// The drag of the out point of the layer [atEnd] of the recordings' first composition, at
/// thirty frames a second, begun of [timeline].
DocumentGesture<double> trimOutOfAtEnd(TimelineController timeline) => timeline
    .beginTrimOut(composition: main_, layers: <int>[atEnd], frameRate: 30);

/// A drag of what [dragged] names of the layer [atEnd] over [engine], at thirty frames a second,
/// given [first] and framed, whose first call has reached the engine and waits there for its
/// answer: every request waits from then on, until [answerTheCall].
Future<(DocumentGesture<double>, ManualFrames)> firstCallHeld(
  TimingStandIn engine,
  Dragged dragged,
  double first,
) async {
  final Harness h = engine.harness;
  final (TimelineController timeline, ManualFrames frames) = await readyToTrim(
    h,
  );
  final DocumentGesture<double> drag = dragged == Dragged.inPoint
      ? timeline.beginTrimIn(
          composition: main_,
          layers: <int>[atEnd],
          frameRate: 30,
        )
      : trimOutOfAtEnd(timeline);
  drag.update(first);
  h.transport.holdRequests = true;
  frames.frame();
  await settle();
  expect(
    h.transport.heldRequests,
    hasLength(1),
    reason: 'the first call has reached the engine, and waits for its answer',
  );
  return (drag, frames);
}

/// Answers the call [h]'s transport holds, lets it answer every request from now on, and lets
/// what the answer starts run.
Future<void> answerTheCall(Harness h) async {
  h.transport.holdRequests = false;
  h.transport.answerHeldRequest();
  await settle();
}

/// An out-point drag of the layer [atEnd] over [engine], begun once the engine has answered a
/// change of that point by [outDelta] that the document has not read: every line waits from
/// before that change, until the test answers it.
Future<(DocumentGesture<double>, ManualFrames)> beganBehindAChange(
  TimingStandIn engine, {
  required double outDelta,
}) async {
  final Harness h = engine.harness;
  final (TimelineController timeline, ManualFrames frames) = await readyToTrim(
    h,
  );
  h.transport.holdLines = true;
  await h.document.engine.layer.timing(
    layers: <int>[atEnd],
    outDelta: outDelta,
  );
  return (trimOutOfAtEnd(timeline), frames);
}

/// A stand-in of the recordings' first composition — ten seconds at thirty frames a second —
/// with the layer [atEnd] standing at the given points, that answers every `layer.timing` call
/// as the engine holds a layer's time. The engine clamps each point to where it can go and
/// keeps it there: crates/engine/src/cmd/layer/timing.rs at the pinned engine gives an in point
/// `(in + d).max(0.min(in))`, never past its out less one frame, and an out point
/// `(out + d).min(duration.max(out))`, never past its in plus one frame — so a point already
/// standing past the composition's start, or past its end, takes nothing of a further amount
/// past that limit and takes every amount back, and the whole of each call is measured from
/// where the point stands now, not from where it began.
final class TimingStandIn {
  TimingStandIn({
    required double inPoint,
    required double outPoint,
    int? heavyReadLength,
  }) : harness = Harness(heavyReadLength: heavyReadLength),
       _in = _frames(inPoint),
       _out = _frames(outPoint) {
    harness.engine.composition(_points());
    harness.transport.answerRequest = answer;
  }

  static const double frameRate = 30;
  static const double duration = 10;
  static const int _durationFrames = 300; // duration * frameRate, whole

  /// The document over the stand-in, made with the `heavyReadLength` it was given.
  final Harness harness;

  int _in;
  int _out;

  /// Where the stand-in, as the engine, holds the layer's in point, in seconds.
  double get inPoint => _in / frameRate;

  /// Where the stand-in, as the engine, holds the layer's out point, in seconds.
  double get outPoint => _out / frameRate;

  /// Answers requests as the stand-in always does, and a `layer.timing` call with the points
  /// the engine's rule above leaves them at, re-reading as the engine does to whole frames.
  Object? answer(String method, Map<String, Object?> request) {
    if (method == EngineMethods.exec &&
        request['command'] == EngineCommandIds.layerTiming) {
      final Map<String, Object?> params =
          request['params']! as Map<String, Object?>;
      final List<int> layers = (params['layers']! as List<Object?>).cast<int>();
      if (layers.length != 1 || layers.first != atEnd) {
        throw StateError(
          'this stand-in holds the one layer $atEnd, not $layers',
        );
      }
      if (params['delta'] case final num seconds) {
        final int frames = _frames(seconds.toDouble());
        _in += frames;
        _out += frames;
      }
      if (params['inDelta'] case final num seconds) {
        final int frames = _frames(seconds.toDouble());
        _in = min(max(_in + frames, min(0, _in)), _out - 1);
      }
      if (params['outDelta'] case final num seconds) {
        final int frames = _frames(seconds.toDouble());
        _out = max(min(_out + frames, max(_durationFrames, _out)), _in + 1);
      }
      harness.engine.composition(_points());
    }
    return <String, Object?>{};
  }

  /// The composition as it stands in the stand-in's reply: the layer at the points held.
  String _points() => withField(
    withField(recorded('facts.fields.2.get_comp'), <Object>[
      'layers',
      0,
      'in',
    ], inPoint),
    <Object>['layers', 0, 'out'],
    outPoint,
  );

  static int _frames(double seconds) => (seconds * frameRate).round();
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
      expect(rig.sent.single, <String, Object?>{
        'layers': <int>[a, b],
        'delta': 1.5,
        'comp': main_,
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
      expect(rig.sent.single, <String, Object?>{
        'layers': <int>[c],
        'to': 'back',
        'comp': main_,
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
      expect(
        rig.sent.map((Map<String, Object?> params) => params['delta']),
        <double>[6 / 30, 9 / 30, 7 / 30],
      );
      final Set<Object?> keys = <Object?>{
        for (final Map<String, Object?> params in rig.sent) params['merge'],
      };
      expect(keys, hasLength(1));
      expect(keys.single, startsWith('effects_dart.'));
      await rig.undoRestores(before);
      expect(jsonDecode(rig.session.answered.last.line.text), <String, Object?>{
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
        amounts: <double>[1.0, 1.0],
        reason:
            'each call carries the change from where the engine has got to, '
            'not the place the finger was weighed, and nothing else: no call '
            'names the point itself',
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
        amounts: <double>[-1.0, -2.0],
        reason:
            'each call carries the change from where the engine has got to, '
            'not the place the finger was weighed',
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
      // From its making to its end the document is the gesture's: a second live gesture of
      // the same document sends nothing beside the first. Two at once, then, is two documents.
      final List<DocumentGesture<Object>> atOnce = <DocumentGesture<Object>>[
        move(timeline),
        InspectorController(another.document, frames: frames).beginValue(
          composition: main_,
          layer: a,
          path: 'transform/opacity',
        )..update(50),
      ];
      frames.frame();
      await settle();
      for (final DocumentGesture<Object> gesture in atOnce) {
        await gesture.end();
      }
      await move(TimelineController(another.document, frames: frames)).end();
      final List<Object?> keys = <Object?>[
        for (final RecordingTransport transport in <RecordingTransport>[
          h.transport,
          another.transport,
        ])
          for (final Map<String, Object?> params in commandParams(transport))
            params['merge'],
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
      expect(
        drag.pending.value,
        0.0,
        reason: 'the start stops it, and it shows stopped',
      );
      expect(
        rig.frames.isAsked,
        isFalse,
        reason: 'a stopped drag sends nothing',
      );
      expect(await drag.cancel(), isTrue);
      expect(drag.answered, 0);
      expect(rig.layers.value, before);
      rig.session.expectDone();
      expect(
        rig.session.answered,
        isEmpty,
        reason: 'an undo would take back the step before the drag',
      );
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

    test('unless another change was made beside it, which a drag that changed '
        'nothing does not take back in its place', () async {
      final Rig rig = Rig(
        'cancel a drag that changed nothing beside another change',
      );
      await rig.before();
      final DocumentGesture<double> drag = rig.timeline.beginTrimIn(
        composition: main_,
        layers: <int>[a],
        frameRate: 30,
      )..update(-1);
      await rig.timeline.reorder(
        composition: main_,
        layers: <int>[c],
        to: LayerArrangeTo.back,
      );
      expect(await drag.cancel(), isFalse);
      await rig.read();
      expect(order(rig.layers.value), <int>[b, a, c]);
      rig.session.expectDone();
    });
  });

  group('a trim drag stops where the engine stops, and pending is then what '
      'the engine holds', () {
    test(
      'a trim in dragged past the other point stops short and comes back',
      () async {
        final Rig rig = Rig('drag in past the other point and back');
        final CompositionLayers before = await rig.before();
        final DocumentGesture<double> drag = rig.timeline.beginTrimIn(
          composition: main_,
          layers: <int>[a],
          frameRate: 30,
        )..update(20);
        await rig.frame();
        expect(drag.pending.value, 299 / 30, reason: 'one frame short of out');
        expect(spans(rig.layers.value).last, (
          a,
          299 / 30,
          10.0,
          0.0,
        ), reason: 'the engine holds what pending says');
        drag.update(5);
        await rig.frame();
        await drag.end();
        await rig.read();
        expect(spans(rig.layers.value).last, (a, 5.0, 10.0, 0.0));
        await rig.undoRestores(before);
      },
    );

    test(
      'a trim in dragged past the start stays at it and comes back whole',
      () async {
        final Rig rig = Rig('drag in past the start and back');
        final CompositionLayers before = await rig.before();
        final DocumentGesture<double> drag = rig.timeline.beginTrimIn(
          composition: main_,
          layers: <int>[a],
          frameRate: 30,
        )..update(-3);
        expect(drag.pending.value, 0.0, reason: 'the start stops it');
        expect(
          rig.frames.isAsked,
          isFalse,
          reason: 'a stopped drag sends none',
        );
        drag.update(2);
        await rig.frame();
        await drag.end();
        await rig.read();
        expect(spans(rig.layers.value).last, (a, 2.0, 10.0, 0.0));
        await rig.undoRestores(before);
      },
    );

    test(
      'a trim out dragged past the in point stops one frame short of it',
      () async {
        final Rig rig = Rig('drag out past the other point and back');
        final CompositionLayers before = await rig.before();
        final DocumentGesture<double> drag = rig.timeline.beginTrimOut(
          composition: main_,
          layers: <int>[a],
          frameRate: 30,
        )..update(-20);
        await rig.frame();
        expect(drag.pending.value, -299 / 30, reason: 'one frame after in');
        expect(spans(rig.layers.value).last, (
          a,
          0.0,
          1 / 30,
          0.0,
        ), reason: 'the engine holds what pending says');
        drag.update(-3);
        await rig.frame();
        await drag.end();
        await rig.read();
        expect(spans(rig.layers.value).last, (a, 0.0, 7.0, 0.0));
        await rig.undoRestores(before);
      },
    );

    test(
      'a trim out dragged past the end stays at it and comes back whole',
      () async {
        final Rig rig = Rig('drag out past the end and back');
        final CompositionLayers before = await rig.before();
        final DocumentGesture<double> drag = rig.timeline.beginTrimOut(
          composition: main_,
          layers: <int>[a],
          frameRate: 30,
        )..update(3);
        expect(drag.pending.value, 0.0, reason: 'the end stops it');
        expect(
          rig.frames.isAsked,
          isFalse,
          reason: 'a stopped drag sends none',
        );
        drag.update(-2);
        await rig.frame();
        await drag.end();
        await rig.read();
        expect(spans(rig.layers.value).last, (a, 0.0, 8.0, 0.0));
        await rig.undoRestores(before);
      },
    );

    test('a cancel takes the engine back from where it stopped', () async {
      final Rig rig = Rig('cancel a trim past a stop');
      final CompositionLayers before = await rig.before();
      final DocumentGesture<double> drag = rig.timeline.beginTrimIn(
        composition: main_,
        layers: <int>[a],
        frameRate: 30,
      )..update(20);
      await rig.frame();
      expect(drag.pending.value, 299 / 30);
      expect(spans(rig.layers.value).last, (a, 299 / 30, 10.0, 0.0));
      expect(await drag.cancel(), isTrue);
      await rig.read();
      expect(rig.layers.value, before);
      rig.session.expectDone();
      expect(rig.session.answered.map((Answered one) => one.command), <String>[
        EngineCommandIds.layerTiming,
        EngineCommandIds.editUndo,
      ]);
    });

    test(
      'several layers stop where the first of them meets its stop',
      () async {
        final Rig rig = Rig('drag two layers where one meets its stop first');
        final CompositionLayers before = await rig.before();
        expect(spans(before).sublist(1), <Span>[
          (b, 1.0, 10.0, 0.0),
          (a, 2.0, 10.0, 0.0),
        ]);
        final DocumentGesture<double> drag = rig.timeline.beginTrimIn(
          composition: main_,
          layers: <int>[a, b],
          frameRate: 30,
        )..update(-3);
        await rig.frame();
        expect(
          drag.pending.value,
          -1.0,
          reason: 'B reaches the start after one second, and A stops with it',
        );
        expect(spans(rig.layers.value).sublist(1), <Span>[
          (b, 0.0, 10.0, 0.0),
          (a, 1.0, 10.0, 0.0),
        ], reason: 'every layer holds to what pending says');
        drag.update(4);
        await rig.frame();
        await drag.end();
        await rig.read();
        expect(spans(rig.layers.value).sublist(1), <Span>[
          (b, 5.0, 10.0, 0.0),
          (a, 6.0, 10.0, 0.0),
        ], reason: 'the drag carries them on from the stop, whole');
        await expectDragSent(
          rig.sent,
          Dragged.inPoint,
          layers: <int>[a, b],
          amounts: <double>[-1.0, 5.0],
          reason: 'one call a frame, each layer from its own point',
        );
        await rig.undoRestores(before);
      },
    );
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
            'no layer 999 (use a layer id, "#n" or a name from comp.info)',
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
            'step 2 (edit.splitLayer): no layer 999 (use a layer id, "#n" or '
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

    test(
      'a trim drag the slices cannot say yet is refused before it begins',
      () async {
        for (final DocumentGesture<double> Function() begin
            in <DocumentGesture<double> Function()>[
              () => timeline.beginTrimIn(
                composition: 1,
                layers: <int>[a],
                frameRate: 30,
              ),
              () => timeline.beginTrimOut(
                composition: 1,
                layers: <int>[a],
                frameRate: 30,
              ),
            ]) {
          expect(
            begin,
            throwsA(
              refusedArgument(
                'a trim drag of composition 1 cannot begin: its `layers` '
                'slice holds nothing',
              ),
            ),
          );
        }
        Calls(h.document.composition(1).layers);
        Calls(h.document.composition(1).settings);
        await settle();
        expect(
          () => timeline.beginTrimOut(
            composition: 1,
            layers: <int>[a],
            frameRate: 30,
          ),
          throwsA(
            refusedArgument(
              'a trim drag of composition 1 cannot begin: its `layers` '
              'slice holds no layer $a',
            ),
          ),
        );
      },
    );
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
      expect(commandParams(h.transport).single, containsPair('delta', 20 / 30));
      expect(
        commandParams(h.transport).single,
        containsPair('layers', <int>[a]),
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
      final DocumentGesture<double> second = timeline.beginMove(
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

  group('a trim drag weighs a composition that ends between whole frames by '
      'the one rule that turns its seconds into frames', () {
    test(
      'a layer standing at that end is left alone by a drag outward',
      () async {
        final Harness h = standInEndingAt(4.1);
        final (TimelineController timeline, ManualFrames frames) =
            await readyToTrim(h);
        // 4.1 s at 30 fps is not a whole number of frames: the engine rounds the composition's
        // duration and the layer's point one way, and what it keeps of the duration is where the
        // point already stands. Weighing the one by rounding and the other by cutting off would
        // leave the drag a frame to take inward, and an outward drag would move the layer in.
        final DocumentGesture<double> outward = trimOutOfAtEnd(timeline)
          ..update(1);
        expect(
          outward.pending.value,
          0.0,
          reason: 'the end stops the drag at the point itself',
        );
        await settle();
        expect(
          outward.pending.value,
          0.0,
          reason: 'the drag\'s own read of the composition finds it there too',
        );
        expect(
          frames.isAsked,
          isFalse,
          reason: 'a drag the end stops asks nothing of a frame',
        );
        expect(h.transport.requests, isEmpty, reason: 'and sends nothing');
        expect(
          await outward.cancel(),
          isTrue,
          reason: 'the layer was never moved',
        );
      },
    );

    test('the same layer can still be trimmed in from that end, to whole '
        'frames', () async {
      final Harness h = standInEndingAt(4.1);
      final (TimelineController timeline, ManualFrames frames) =
          await readyToTrim(h);
      final DocumentGesture<double> inward = trimOutOfAtEnd(timeline)
        ..update(-1);
      frames.frame();
      await settle();
      await expectDragSent(
        commandParams(h.transport),
        Dragged.outPoint,
        layers: <int>[atEnd],
        amounts: <double>[-1.0],
        reason:
            'one second off the frame the duration rounds to: an amount of '
            '30 frames, none of the drag taken yet',
      );
      await inward.end();
    });

    test('a composition whose seconds end on half a frame stops an outward '
        'drag at both its points, and neither moves the layer', () async {
      final Harness h = standInEndingAt(
        3.875,
      ); // 15 and a half frames of 4 a second
      final (TimelineController timeline, ManualFrames frames) =
          await readyToTrim(h);
      final DocumentGesture<double> out = timeline.beginTrimOut(
        composition: main_,
        layers: <int>[atEnd],
        frameRate: 4,
      )..update(1);
      expect(
        out.pending.value,
        0.0,
        reason: 'the end is the frame the half rounds up to',
      );
      expect(frames.isAsked, isFalse);
      expect(await out.cancel(), isTrue);
      final DocumentGesture<double> in_ = timeline.beginTrimIn(
        composition: main_,
        layers: <int>[atEnd],
        frameRate: 4,
      )..update(-1);
      expect(
        in_.pending.value,
        0.0,
        reason: 'the start stops the in where it stands',
      );
      expect(frames.isAsked, isFalse);
      expect(await in_.cancel(), isTrue);
      expect(
        h.transport.requests,
        isEmpty,
        reason: 'neither drag moves the layer',
      );
    });
  });

  group('a trim drag of a point standing past its limit stops where the engine '
      'holds it', () {
    test(
      'one begun before the start, turned back past it, ends at the finger',
      () async {
        final TimingStandIn engine = TimingStandIn(inPoint: -2, outPoint: 2);
        final Harness h = engine.harness;
        final (TimelineController timeline, ManualFrames frames) =
            await readyToTrim(h);
        final DocumentGesture<double> drag = timeline.beginTrimIn(
          composition: main_,
          layers: <int>[atEnd],
          frameRate: 30,
        )..update(1);
        frames.frame();
        await settle();
        expect(drag.pending.value, 1.0);
        expect(engine.inPoint, -1.0, reason: 'the first second is taken whole');
        // The finger turns back toward the start. The point now stands inside it, and the engine
        // holds it against a point standing outside taking any further amount outside: the drag
        // must see the same hold, at the place its last answer left the point.
        drag.update(0.5);
        frames.frame();
        await settle();
        expect(
          engine.inPoint,
          -1.0,
          reason: 'the engine holds the point against the outward amount',
        );
        expect(
          drag.pending.value,
          1.0,
          reason:
              'pending shows the point as the engine holds it after its answer',
        );
        drag.update(1);
        frames.frame();
        await settle();
        await drag.end();
        expect(
          engine.inPoint,
          -1.0,
          reason: 'the drag ends with the point where the finger left it',
        );
        expect(
          h.document
              .composition(main_)
              .layers
              .value!
              .layers
              .firstWhere((LayerState layer) => layer.id == atEnd)
              .inPoint,
          -1.0,
          reason: 'and the layers slice says the same',
        );
        await expectDragSent(
          commandParams(h.transport),
          Dragged.inPoint,
          layers: <int>[atEnd],
          amounts: <double>[1.0],
          reason:
              'one call of the second the engine took, and none of the outward '
              'amount it held the point against',
        );
      },
    );

    test(
      'one begun past the end, turned further past it, ends at the finger',
      () async {
        final TimingStandIn engine = TimingStandIn(inPoint: 0, outPoint: 12);
        final Harness h = engine.harness;
        final (TimelineController timeline, ManualFrames frames) =
            await readyToTrim(h);
        final DocumentGesture<double> drag = trimOutOfAtEnd(timeline)
          ..update(-1);
        frames.frame();
        await settle();
        expect(drag.pending.value, -1.0);
        expect(
          engine.outPoint,
          11.0,
          reason: 'the first second is taken whole',
        );
        // The finger turns back toward the end: the engine holds the point, which still stands
        // past the end, against the further outward amount, and the drag must see that hold.
        drag.update(-0.5);
        frames.frame();
        await settle();
        expect(
          engine.outPoint,
          11.0,
          reason: 'the engine holds the point against the outward amount',
        );
        expect(
          drag.pending.value,
          -1.0,
          reason:
              'pending shows the point as the engine holds it after its answer',
        );
        drag.update(-1);
        frames.frame();
        await settle();
        await drag.end();
        expect(
          engine.outPoint,
          11.0,
          reason: 'the drag ends with the point where the finger left it',
        );
        expect(
          h.document
              .composition(main_)
              .layers
              .value!
              .layers
              .firstWhere((LayerState layer) => layer.id == atEnd)
              .outPoint,
          11.0,
          reason: 'and the layers slice says the same',
        );
        await expectDragSent(
          commandParams(h.transport),
          Dragged.outPoint,
          layers: <int>[atEnd],
          amounts: <double>[-1.0],
          reason:
              'one call of the second the engine took, and none of the outward '
              'amount it held the point against',
        );
      },
    );
  });

  group('a trim drag shows what its last answer left the point at, not the '
      'offer that rode ahead of it', () {
    test('an in point offered again while a call is on its way shows where '
        'that answer left it', () async {
      final TimingStandIn engine = TimingStandIn(inPoint: -2, outPoint: 2);
      final (DocumentGesture<double> drag, ManualFrames frames) =
          await firstCallHeld(engine, Dragged.inPoint, 1);
      drag.update(0.5);
      expect(
        drag.pending.value,
        0.5,
        reason: 'the stops have not moved yet: no answer has come',
      );
      await answerTheCall(engine.harness);
      expect(
        engine.inPoint,
        -1.0,
        reason:
            'the engine took the whole second the drag sent, from the '
            'point two seconds before the start',
      );
      expect(
        drag.pending.value,
        1.0,
        reason:
            'the half-second offered while the call was on its way is weighed '
            'again against the stop that answer moved: what the gesture shows '
            'is the place the engine holds',
      );
      expect(
        frames.isAsked,
        isFalse,
        reason: 'nothing waits to be sent: the offer comes to what was sent',
      );
      await drag.end();
      await expectDragSent(
        commandParams(engine.harness.transport),
        Dragged.inPoint,
        layers: <int>[atEnd],
        amounts: <double>[1.0],
        reason: 'one call of the second the engine took, and no other',
      );
    });

    test('an out point offered further past the end while a call is on its '
        'way shows where that answer left it', () async {
      final TimingStandIn engine = TimingStandIn(inPoint: 0, outPoint: 12);
      final (DocumentGesture<double> drag, ManualFrames frames) =
          await firstCallHeld(engine, Dragged.outPoint, -1);
      drag.update(-0.5);
      expect(drag.pending.value, -0.5);
      await answerTheCall(engine.harness);
      expect(
        engine.outPoint,
        11.0,
        reason:
            'the engine took the whole second, and holds the point no '
            'further past the end than the first call left it',
      );
      expect(
        drag.pending.value,
        -1.0,
        reason:
            'the half offered while the call was on its way is weighed back '
            'to the stop the answer moved: a point standing past the end takes '
            'no further amount past it',
      );
      expect(frames.isAsked, isFalse);
      await drag.end();
      await expectDragSent(
        commandParams(engine.harness.transport),
        Dragged.outPoint,
        layers: <int>[atEnd],
        amounts: <double>[-1.0],
        reason: 'one call of the second the engine took, and none of the half',
      );
    });

    test('an out point offered back toward the end while a call is on its way, '
        'and ended before that answer, sends nothing the answer left no room '
        'for', () async {
      final TimingStandIn engine = TimingStandIn(inPoint: 0, outPoint: 12);
      final (DocumentGesture<double> drag, ManualFrames _) =
          await firstCallHeld(engine, Dragged.outPoint, -1);
      drag.update(-0.5);
      final Future<String?> ended = drag.end();
      await answerTheCall(engine.harness);
      await ended;
      expect(engine.outPoint, 11.0);
      await expectDragSent(
        commandParams(engine.harness.transport),
        Dragged.outPoint,
        layers: <int>[atEnd],
        amounts: <double>[-1.0],
        reason:
            'the half offered last is weighed against where the answer left '
            'the point, which still stands past the end: it comes to what was '
            'sent, and the end sends nothing more',
      );
    });
  });

  group('a trim drag weighs its stops from its own read of the composition, '
      'not from slices a change has left behind', () {
    for (final (String how, int? heavyReadLength) in <(String, int?)>[
      ('a round the drag\'s own burst held back', 1),
      ('a round that read them after the offer was weighed', null),
    ]) {
      test('a drag begun while the slices are behind a change the engine '
          'answered, by $how, sends nothing before that read answers, and '
          'then the finger\'s offer as the read makes room for it', () async {
        final TimingStandIn engine = TimingStandIn(
          inPoint: 0,
          outPoint: 9.8,
          heavyReadLength: heavyReadLength,
        );
        final Harness h = engine.harness;
        final (DocumentGesture<double> drag, ManualFrames frames) =
            await beganBehindAChange(engine, outDelta: -1.8);
        expect(engine.outPoint, 8.0);
        drag.update(1);
        expect(
          drag.pending.value,
          0.2,
          reason:
              'the slices still hold the point a fifth of a second short of '
              'the end',
        );
        frames.frame();
        await answerAllButTheDragsRead(h);
        expect(
          commandParams(h.transport),
          hasLength(1),
          reason:
              'the change alone: no call of the drag leaves while its read '
              'of the composition is on its way',
        );
        await answerEveryLine(h);
        expect(
          drag.pending.value,
          1.0,
          reason:
              'the whole second the finger offered, which the point the read '
              'holds, two seconds short of the end, makes room for',
        );
        expect(engine.outPoint, 9.0);
        await drag.end();
        await expectDragSent(
          // The call that made the change is the first: it is none of the drag's.
          commandParams(h.transport).sublist(1),
          Dragged.outPoint,
          layers: <int>[atEnd],
          amounts: <double>[1.0],
          reason: 'one call of the second, and none of the fifth',
        );
      });
    }

    test('a drag the slices say stands at the end, ended before its read '
        'answers, sends the offer that read makes room for', () async {
      final TimingStandIn engine = TimingStandIn(inPoint: 0, outPoint: 10);
      final Harness h = engine.harness;
      final (DocumentGesture<double> drag, ManualFrames frames) =
          await beganBehindAChange(engine, outDelta: -0.5);
      drag.update(0.4);
      expect(
        drag.pending.value,
        0.0,
        reason: 'the slices still hold the point at the end',
      );
      expect(frames.isAsked, isFalse);
      final Future<String?> ended = drag.end();
      await answerAllButTheDragsRead(h);
      expect(commandParams(h.transport), hasLength(1), reason: 'the change');
      await answerEveryLine(h);
      await ended;
      expect(
        engine.outPoint,
        9.9,
        reason: 'the whole offer, from half a second short of the end',
      );
      await expectDragSent(
        commandParams(h.transport).sublist(1),
        Dragged.outPoint,
        layers: <int>[atEnd],
        amounts: <double>[0.4],
      );
    });

    test('a drag reads the composition once, as it begins, and one begun '
        'after its controller is disposed of reads nothing', () async {
      final TimingStandIn engine = TimingStandIn(inPoint: 0, outPoint: 8);
      final Harness h = engine.harness;
      final (TimelineController timeline, ManualFrames frames) =
          await readyToTrim(h);
      final DocumentGesture<double> drag = trimOutOfAtEnd(timeline);
      expect(h.transport.lines.where(isDragsRead), hasLength(1));
      drag.update(1);
      frames.frame();
      await settle();
      drag.update(1.5);
      frames.frame();
      await settle();
      await drag.end();
      expect(engine.outPoint, 9.5);
      expect(
        h.transport.lines.where(isDragsRead),
        hasLength(1),
        reason: 'and never again',
      );
      timeline.dispose();
      expect(trimOutOfAtEnd(timeline).hasEnded, isTrue);
      await settle();
      expect(h.transport.lines.where(isDragsRead), hasLength(1));
    });

    test('a drag whose own read answers another frame rate than the slices '
        'hold counts its stops and its amounts on the rate it reads', () async {
      // The recordings' first composition at twelve frames a second, its first
      // layer standing a thirtieth of a second short of its end: on the grid
      // of twelve that end leaves the point no whole frame of room outward,
      // while a grid of thirty leaves it one.
      final String atTwelve = withField(
        withField(recorded('facts.fields.2.get_comp'), <Object>[
          'frameRate',
        ], 12.0),
        <Object>['layers', 0, 'out'],
        299 / 30,
      );
      final Harness h = Harness()..engine.composition(atTwelve);
      final (TimelineController timeline, ManualFrames _) = await readyToTrim(
        h,
      );
      // The composition's frame rate has been changed to thirty and the change
      // answered, while every read that would bring it to the slices waits: the
      // slices still say twelve, which is where the begin weighs from.
      h.transport.holdLines = true;
      h.engine.composition(withField(atTwelve, <Object>['frameRate'], 30.0));
      await h.document.engine.exec(
        'a.command',
        params: <String, Object?>{'frameRate': 30},
      );
      final DocumentGesture<double> drag = timeline.beginTrimOut(
        composition: main_,
        layers: <int>[atEnd],
        frameRate: 12,
      )..update(1);
      expect(
        drag.pending.value,
        0.0,
        reason: 'the rate the slices still hold leaves no frame of room',
      );
      await answerEveryLine(h);
      expect(
        drag.pending.value,
        1 / 30,
        reason:
            'the rate the drag reads, thirty a second, leaves a frame of '
            'room, and it is that grid the drag counts on from here',
      );
      await drag.end();
      await expectDragSent(
        // The call that made the change is the first: it is none of the drag's.
        commandParams(h.transport).sublist(1),
        Dragged.outPoint,
        layers: <int>[atEnd],
        amounts: <double>[1 / 30],
        reason: 'one call of the whole frame, weighed and counted on that grid',
      );
    });

    test('a drag whose own read answers no frame rate above 0 ends as that '
        'refusal before it sends', () async {
      final Harness h = Harness();
      final (TimelineController timeline, ManualFrames _) = await readyToTrim(
        h,
      );
      h.transport.holdLines = true;
      h.engine.composition(
        withField(recorded('facts.fields.2.get_comp'), <Object>[
          'frameRate',
        ], 0.0),
      );
      final DocumentGesture<double> drag = timeline.beginTrimOut(
        composition: main_,
        layers: <int>[atEnd],
        frameRate: 30,
      )..update(1);
      await answerEveryLine(h);
      expect(
        commandParams(h.transport),
        isEmpty,
        reason:
            'a drag that cannot say the grid its stops stand on sends nothing',
      );
      await expectLater(
        drag.end(),
        throwsA(
          refusedArgument(
            'a trim drag of composition $main_ cannot begin: its own read of '
            'the composition answered a frame rate of 0.0',
          ),
        ),
      );
    });

    test('a drag whose own read of the composition holds no layer it was '
        'named with ends as that refusal, and its end throws it', () async {
      final Harness h = Harness();
      final (TimelineController timeline, ManualFrames _) = await readyToTrim(
        h,
      );
      // The engine has answered the layer's removal from the composition, and
      // the reads that would tell the document wait: the slices still hold it.
      h.transport.holdLines = true;
      h.engine.composition(
        withoutLayers(recorded('facts.fields.2.get_comp'), <int>[atEnd]),
      );
      await h.document.engine.exec(
        'a.command',
        params: <String, Object?>{
          'layers': <int>[atEnd],
        },
      );
      final DocumentGesture<double> drag = timeline.beginTrimOut(
        composition: main_,
        layers: <int>[atEnd],
        frameRate: 30,
      )..update(1);
      expect(
        drag.pending.value,
        0.0,
        reason: 'the slices hold the point at the end, which no offer outward moves',
      );
      await answerEveryLine(h);
      expect(
        commandParams(h.transport),
        hasLength(1),
        reason:
            'the change alone: nothing of this drag is sent, and its end '
            'reports no ordinary finish either',
      );
      await expectLater(
        drag.end(),
        throwsA(
          refusedArgument(
            'a trim drag of composition $main_ cannot begin: its own read of '
            'the composition holds no layer $atEnd',
          ),
        ),
      );
    });
  });

  group('a drag trims and moves the layers it was begun with, whoever changes '
      'the list it was given', () {
    test('a trim whose caller list changed after the begin trims the layer '
        'it began with', () async {
      final Rig rig = Rig('drag an in point');
      final CompositionLayers before = await rig.before();
      final List<int> chosen = <int>[a];
      final DocumentGesture<double> drag = rig.timeline.beginTrimIn(
        composition: main_,
        layers: chosen,
        frameRate: 30,
      );
      chosen[0] = b; // the caller hands its own list on to a new selection
      drag.update(1);
      await rig.frame();
      drag.update(2);
      await drag.end();
      await rig.read();
      expect(
        spans(rig.layers.value).last,
        (a, 2.0, 10.0, 0.0),
        reason:
            'the layer the drag was begun with, not the one the list holds now',
      );
      await expectDragSent(
        rig.sent,
        Dragged.inPoint,
        layers: <int>[a],
        amounts: <double>[1.0, 1.0],
      );
      await rig.undoRestores(before);
    });

    test('a move whose caller list shortened after the begin moves the layers '
        'it began with', () async {
      final Rig rig = Rig('drag a move');
      final CompositionLayers before = await rig.before();
      final List<int> chosen = <int>[a, b];
      final DocumentGesture<double> drag = rig.timeline.beginMove(
        composition: main_,
        layers: chosen,
        frameRate: 30,
      );
      chosen.removeAt(1); // the caller reuses its own list for fewer layers
      drag
        ..update(0.1)
        ..update(0.2);
      await rig.frame();
      drag.update(0.5);
      await rig.frame();
      drag.update(0.74);
      await drag.end();
      await rig.read();
      await expectDragSent(
        rig.sent,
        Dragged.layers,
        layers: <int>[a, b],
        amounts: <double>[6 / 30, 9 / 30, 7 / 30],
      );
      await rig.undoRestores(before);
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
        'undone': TimelineController.splitStepName,
      });
    });
  });
}
