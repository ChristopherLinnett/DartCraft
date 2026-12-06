// The calls and the gestures a timeline is built from: moving, trimming, splitting and
// reordering layers.

import 'dart:math';

import '../generated/engine_command_ids.dart';
import '../generated/engine_commands.dart';
import '../generated/layer_commands.dart';
import '../own_words.dart';
import '../run_step.dart';
import '../state/composition_values.dart';
import '../state/document_life.dart';
import '../state/effects_document.dart';
import '../state/reply_parsers.dart' show CompositionAnswer;
import '../state/reply_value.dart';
import 'controller_replies.dart';
import 'document_controller.dart';
import 'document_gesture.dart';

/// What a timeline does to the layers of a composition: move them in time, trim them, split them
/// and reorder them.
///
/// ```dart
/// final TimelineController timeline = TimelineController(document);
/// await timeline.move(composition: 1, layers: <int>[4], by: 0.5);
/// await timeline.reorder(composition: 1, layers: <int>[4], index: 1);
/// ```
///
/// It holds no UI and is no widget: it is the calls a timeline's view makes. What the view shows
/// comes from the document: a composition's `layers` slice, and each layer's `row`. After every
/// call the document reads again, and the slice then holds what the engine holds.
///
/// **Every call is one undo step,** a whole drag too ([beginMove]): one undo takes it back. A
/// call that leaves the layers as they were makes no step, as the engine has it, and an undo then
/// takes back the step before.
///
/// **A layer is named by its id,** as the composition's `layers` slice lists it, and a
/// composition by its own. The engine takes a number that is no layer's id for a layer's place in
/// the composition, from one at the top, so an id is passed as the last round read it.
///
/// **Times are seconds,** and the engine keeps a layer's times to the composition's frames: a
/// time between two frames lands on the nearer.
///
/// **What the engine refuses is thrown as its typed error,** from the call's future, with the
/// engine's own words, and the slices then still hold what the engine holds. A layer that is
/// locked is moved, trimmed and split all the same, and is left out of a [reorder].
final class TimelineController extends DocumentController {
  /// A timeline's controller over [document], whose drags are paced by [frames].
  TimelineController(super.document, {super.frames});

  /// The name of the undo step a [split] makes, which is the one the engine gives its own.
  ///
  /// A split is a batch of two commands, and the engine names a batch's step as the batch says.
  static const String splitStepName = 'Split Layer';

  /// Moves [layers] of [composition] in time: each [by] that many seconds, later for a positive
  /// number, or each so that its own time starts at [to], which brings layers that started apart
  /// to one start. A layer moves whole: where it starts to show and where it stops move with it.
  ///
  /// Throws an [InvalidParamsException] that names the two when not exactly one of them is given,
  /// and whatever the engine refuses the call with, such as a layer the composition does not
  /// hold.
  Future<void> move({
    required int composition,
    required List<int> layers,
    double? by,
    double? to,
  }) async {
    requireExactlyOne('move', <String, Object?>{'by': by, 'to': to});
    await engine.layer.timing(
      layers: layers,
      delta: by,
      start: to,
      extra: inComposition(composition),
    );
  }

  /// Trims [layers] of [composition]: where each starts to show is set to [inPoint] or moved
  /// [inBy] seconds, and where it stops showing is set to [outPoint] or moved [outBy] seconds.
  /// What is left out stays.
  ///
  /// The engine keeps a layer at least one frame long: a point that would cross the other stops
  /// one frame short of it. An in point moved by an amount also stops at the composition's start,
  /// and an out point at its end; one that lay past it already moves no further past it.
  ///
  /// Throws an [InvalidParamsException] that names the four when none of them is given, and
  /// whatever the engine refuses the call with.
  Future<void> trim({
    required int composition,
    required List<int> layers,
    double? inPoint,
    double? outPoint,
    double? inBy,
    double? outBy,
  }) async {
    requireAtLeastOne('trim', <String, Object?>{
      'inPoint': inPoint,
      'outPoint': outPoint,
      'inBy': inBy,
      'outBy': outBy,
    });
    await engine.layer.timing(
      layers: layers,
      in_: inPoint,
      out: outPoint,
      inDelta: inBy,
      outDelta: outBy,
      extra: inComposition(composition),
    );
  }

  /// Makes [composition] the active composition and splits [layers] of it at its playhead, in one
  /// undo step, and answers the ids of the layers made: the later half of each layer the playhead
  /// cut, in the order of [layers]. A layer the playhead does not cut is left as it is, and adds
  /// no id.
  ///
  /// The engine splits at the active composition's time, whichever composition a call names, so
  /// the call opens [composition] first. A composition that was not the active one is from then
  /// on, and stays so after an undo, which takes back the split alone: which composition is active
  /// is no part of the engine's history. The same call cannot make the one before active again:
  /// the engine answers which composition is active only to a command that refuses when none is,
  /// and a refusal would take the whole call back. The engine also selects the layers it made.
  ///
  /// Throws whatever the engine refuses the call with: nothing is changed then, and the active
  /// composition is the one it was.
  Future<List<int>> split({
    required int composition,
    required List<int> layers,
  }) async {
    final Object? reply = await engine.engine.batch(
      steps: <RunStep>[
        RunStep(EngineCommandIds.compOpen, params: inComposition(composition)),
        RunStep(
          EngineCommandIds.editSplitLayer,
          // A step of a batch is data, which no typed call writes: the one key the command takes
          // is written here.
          params: <String, Object?>{'layers': layers},
        ),
      ],
      label: splitStepName,
    );
    return batchResult(reply, 1).each((ReplyValue layer) => layer.integer);
  }

  /// Reorders [layers] of [composition] as one block, which keeps the order its layers have among
  /// themselves: to the place [index], counted from one at the top, right above the layer
  /// [above], or [to] the front, the back, or one place forward or backward.
  ///
  /// A place beyond the last is the last. A layer that is locked stays where it is while the
  /// others move, and the engine refuses the call when every one of them is locked.
  ///
  /// Throws an [InvalidParamsException] that names the three when not exactly one of them is
  /// given: the engine would take the block to the front. Throws whatever the engine refuses the
  /// call with, such as an [above] that is one of [layers].
  Future<void> reorder({
    required int composition,
    required List<int> layers,
    int? index,
    int? above,
    LayerArrangeTo? to,
  }) async {
    requireExactlyOne('reorder', <String, Object?>{
      'index': index,
      'above': above,
      'to': to,
    });
    await engine.layer.arrange(
      layers: layers,
      // The generated call takes a direction always, and the engine reads it only when it is
      // given neither a place nor a layer to go above.
      to: to ?? LayerArrangeTo.front,
      index: index,
      above: above,
      extra: inComposition(composition),
    );
  }

  /// Begins a drag that moves [layers] of [composition] in time, each by the same amount.
  ///
  /// The gesture's value is how far the drag has gone since it began, in seconds: `update(0.5)`
  /// says half a second later than where the layers were. It is kept to whole frames of
  /// [frameRate], the composition's own as its `settings` slice gives it, which is all the engine
  /// keeps of a layer's times; `pending` holds that whole number of frames in seconds, to add to
  /// the rows as they were when the drag began. The whole drag is one undo step.
  ///
  /// Throws an [InvalidParamsException] that names [frameRate] when it is no number above 0.
  DocumentGesture<double> beginMove({
    required int composition,
    required List<int> layers,
    required double frameRate,
  }) => _beginRetiming(composition, layers, frameRate, _Retiming.move);

  /// Begins a drag of where [layers] of [composition] start to show, each from its own point by
  /// the same amount: see [beginMove] for the gesture's value and [frameRate], and [trim] for the
  /// places a point stops. `pending` is the latest offer as these stops weigh it: while an
  /// amount is still to be sent it is where the drag would bring the point were all of that
  /// taken, and whenever nothing is left to send and no call of the drag's is still on its way
  /// to the engine — a call not answered yet may not have taken its amount into the point yet
  /// — it is what the engine holds, which, once the drag's own read of the composition has
  /// answered and another holder of the engine has not moved the point meanwhile, is where
  /// the point stands: a drag that would go past a stop stays at the stop, and with several
  /// layers one amount moves all of them and stops where the first of them meets a stop, so
  /// `pending` is then true of every layer and one call goes a frame.
  ///
  /// The places the points may go are weighed from where the engine holds the points, the
  /// composition's end and the composition's own frame rate, which the drag reads of the
  /// composition itself as it begins — a read no burst of the document holds back, and which
  /// the drag's sends wait for, as [DocumentGesture]'s constructor doc tells of a gesture's
  /// `ready` — and, until that read answers, from the composition's
  /// `layers` and `settings` slices, [frameRate] among them. From the moment it answers the
  /// whole drag counts on the rate it reads, stops and amounts alike: it is the grid the engine
  /// weighs every amount on, so a rate the engine changed while the `settings` slice lagged
  /// weighs nothing on a grid the engine no longer stands on. The stop at the composition's own
  /// start or end then follows the point as the engine holds it: a point that stands past it
  /// already takes no amount further past it, and comes back with every amount that does, so
  /// the drag says its stops from that read and from where its own answered calls leave the
  /// points, and sends only what the engine will hold while nothing else moves the points.
  ///
  /// A drag of one layer and a drag of several both send amounts, the next from where its own
  /// answered calls left the points. This is what a writer outside the document can expect of
  /// such a gesture, and it is the one place this is said: a drag never writes over their
  /// change — a point it moves by an amount moves it from wherever it stands when the call
  /// arrives, whatever moved it there — and no other expectation holds: the drag does not wait
  /// for a change the document's own door cannot see, `pending` keeps telling where the drag
  /// has reached from where it began rather than what the engine now holds, and the gesture's
  /// undo takes back its own step alone, as [DocumentGesture]'s class doc tells. A change made
  /// to that same point through this document meanwhile is a different matter: a gesture sends
  /// nothing more once a change is made beside it, the rule said once in [DocumentGesture]'s
  /// class doc. The example editor makes every change of its project hold one turn, which its
  /// gestures take before they begin and give back once the document has read what they did, so
  /// every other of its own edits is refused or waits while a drag holds it. A change made
  /// through this document and answered before a drag begins is ordered without a turn: the
  /// drag's own read finds it, whether the document's slices have read it yet or not, so one
  /// who writes a point and then drags it through the same document never sends from a stop
  /// weighed before that write.
  ///
  /// Throws an [InvalidParamsException] that names [frameRate] when it is no number above 0, and
  /// one that names the composition when either slice holds nothing or [layers] names a layer its
  /// `layers` slice does not hold: a drag that cannot say its stops does not begin. Its own read
  /// must be able to say them too once the drag has begun: a read that answers no frame rate
  /// above 0, or holds no layer of [layers], ends the drag with that refusal naming the
  /// composition and the rate or the layer, which its `end` throws and no call ever carried.
  DocumentGesture<double> beginTrimIn({
    required int composition,
    required List<int> layers,
    required double frameRate,
  }) => _beginRetiming(composition, layers, frameRate, _Retiming.trimIn);

  /// Begins a drag of where [layers] of [composition] stop showing, each from its own point by
  /// the same amount: see [beginTrimIn] for how a trim drag goes, and [beginMove] for the
  /// gesture's value and [frameRate].
  ///
  /// Throws an [InvalidParamsException] as [beginTrimIn] does.
  DocumentGesture<double> beginTrimOut({
    required int composition,
    required List<int> layers,
    required double frameRate,
  }) => _beginRetiming(composition, layers, frameRate, _Retiming.trimOut);

  /// A drag of [layers] of [composition] whose value is seconds since it began, sent as the whole
  /// frames it has gone further than the engine has taken, as the amount [what] says: a move, or
  /// a trim of one point kept between the stops [_trimStops] weighs for the frames it has taken.
  ///
  /// The engine takes an amount, not a place, and rounds each to a frame of its own, so amounts
  /// that were not whole frames would each lose their remainder. A move counts its frames, stops
  /// and amounts alike, on [frameRate] throughout; a trim takes the composition's own rate from
  /// its own read as soon as it answers, which is the grid the engine weighs every amount on.
  DocumentGesture<double> _beginRetiming(
    int composition,
    List<int> layers,
    double frameRate,
    _Retiming what,
  ) {
    if (!(frameRate > 0 && frameRate.isFinite)) {
      throw argumentRefusal(
        'frameRate is $frameRate: a frame rate is a number above 0',
      );
    }
    // The layers the drag changes are the ones it was named with at the begin: whoever changes
    // the list afterwards is not changing them.
    final List<int> named = List<int>.of(layers);
    final (
      int Function(int taken) low,
      int Function(int taken) high,
      Future<double> Function()? readStops,
    ) = what == _Retiming.move
        ? ((int taken) => _anyFrames.$1, (int taken) => _anyFrames.$2, null)
        : _trimStops(
            composition,
            named,
            frameRate,
            trimmingIn: what == _Retiming.trimIn,
          );
    // The one frame rate of the whole drag: [frameRate] until a trim drag's own read answers,
    // and then the rate that read answers — stops and amounts are counted on it alike, since
    // it is the grid the engine weighs every amount on meanwhile. The gesture moves the drag
    // onto the read's rate before it weighs the latest offer by it, which it is given to do.
    var rate = frameRate;
    int framesOf(double seconds) => _wholeFrames(seconds, rate);
    final String undoStep = DocumentGesture.undoStepKey();
    // The frames the engine has taken so far, which only a call it answered adds to. While
    // nothing else moves the points no call crosses a stop, so every frame between the last
    // answer and this one is taken, and none is asked a second time.
    int taken = 0;
    return beginGesture<double>(
      from: 0,
      // Where the drag may stand now: the stops weighed against the frames taken, so an offer
      // past one is fitted to the stop itself — the place the engine's last answer left the
      // point — and never past it.
      fit: (double seconds) =>
          min(max(framesOf(seconds), low(taken)), high(taken)) / rate,
      ready: readStops == null
          ? null
          : () async {
              rate = await readStops();
            },
      send: (double seconds) async {
        // The gesture hands on its latest offer as the fit weighs it now, never the value it
        // sent last: whole frames within the stops, and frames the engine has not taken yet.
        final int frames = framesOf(seconds);
        final double amount = (frames - taken) / rate;
        await engine.layer.timing(
          layers: named,
          delta: what == _Retiming.move ? amount : null,
          inDelta: what == _Retiming.trimIn ? amount : null,
          outDelta: what == _Retiming.trimOut ? amount : null,
          merge: undoStep,
          extra: inComposition(composition),
        );
        taken = frames;
        // A move or a trim of a layer answers nothing of itself, keyframes left outside the
        // time it shows among them: those words belong to a keyframe's own move.
        return null;
      },
    );
  }

  /// The frames a drag with no stops may go between: further either way than any drag reaches.
  static const (int, int) _anyFrames = (-1 << 62, 1 << 62);

  /// The frames a trim drag of [layers] of [composition] may go between, of [frameRate] until
  /// its own read answers and then of the rate that read answers, from where each layer has its
  /// point: the in point's when [trimmingIn], the out point's otherwise. Each stop is a function
  /// of the frames the drag has taken by then. With them, the drag's own read of the composition,
  /// which its gesture is given as its `ready` and which answers that rate.
  ///
  /// Where the point of a layer may go is weighed as whole frames from where that layer has it
  /// and from where the composition ends: as the composition's `layers` and `settings` slices
  /// say when the drag begins, and from the moment that read answers, as the engine held them
  /// when it answered — a read alone, which no burst of the document holds back. The gesture's
  /// first call waits for it, so the points it answers hold none of the frames the drag takes,
  /// and from then on the stops are weighed with those points as the frames taken move them,
  /// which is all that may move one while the drag stands. What that read answers is the ground
  /// the drag stands on, its frame rate among the points: a rate the engine changed while a read
  /// that would bring it to the slices waited would else weigh the stops, and count the amounts
  /// sent, on a grid the engine no longer stands on. The outward stop follows the point as the
  /// engine holds it, and one record serves: the frames taken. The point the last answered call
  /// left is that layer's beginning plus those frames, and the engine, which measures every
  /// amount from where the point stands and holds a point standing past its limit against every
  /// further amount past it — the clamp it puts on each point delta — lets an outward drag no
  /// further than the point's own place while it stands past the limit, and no further than the
  /// limit while it stands within it.
  ///
  /// Throws an [InvalidParamsException] that names [composition] when, as the drag begins,
  /// either slice holds nothing or [layers] names a layer its `layers` slice does not hold;
  /// its read answers the refusal, from the moment the drag has begun, when it answers no frame
  /// rate above 0 or holds no layer of [layers], so a drag stands on nothing it has not heard
  /// from the engine and sends nothing it cannot say a stop for.
  (int Function(int taken), int Function(int taken), Future<double> Function())
  _trimStops(
    int composition,
    List<int> layers,
    double frameRate, {
    required bool trimmingIn,
  }) {
    final CompositionSlices slices = document.composition(composition);
    // Where each dragged layer has its point, and where the composition ends, as [held] and
    // [figures] say them in whole frames of [rate]: with the first layer of [layers] that
    // [held] holds none of beside them, and no points either.
    (List<(int inFrames, int outFrames)>, int endFrames, int? missing) reading(
      CompositionLayers held,
      CompositionState figures,
      double rate,
    ) {
      final Map<int, LayerState> each = <int, LayerState>{
        for (final LayerState layer in held.layers) layer.id: layer,
      };
      final List<(int inFrames, int outFrames)> points =
          <(int inFrames, int outFrames)>[];
      for (final int id in layers) {
        final LayerState? layer = each[id];
        if (layer == null) {
          return (points, 0, id);
        }
        points.add((
          _wholeFrames(layer.inPoint, rate),
          _wholeFrames(layer.outPoint, rate),
        ));
      }
      return (points, _wholeFrames(figures.duration, rate), null);
    }

    final CompositionLayers? held = slices.layers.value;
    final CompositionState? figures = slices.settings.value;
    if (held == null || figures == null) {
      throw argumentRefusal(_trimRefusal(slices, composition));
    }
    var (points, endFrames, int? missing) = reading(held, figures, frameRate);
    if (missing case final int id) {
      throw argumentRefusal(
        'a trim drag of composition $composition cannot begin: its `layers` slice '
        'holds no layer $id',
      );
    }
    Future<double> readStops() async {
      final CompositionAnswer found = await DocumentLife.composition(
        document,
        composition,
      );
      final double rate = found.settings.frameRate;
      if (!(rate > 0 && rate.isFinite)) {
        throw argumentRefusal(
          'a trim drag of composition $composition cannot begin: its own read of '
          'the composition answered a frame rate of $rate',
        );
      }
      switch (reading(found.layers, found.settings, rate)) {
        case (final List<(int, int)> fresh, final int end, null):
          (points, endFrames) = (fresh, end);
        case (final List<(int, int)> _, final int _, final int id):
          throw argumentRefusal(
            'a trim drag of composition $composition cannot begin: its own read '
            'of the composition holds no layer $id',
          );
      }
      return rate;
    }

    // The frames the point can go from where it has it, for [trim]'s stops as the engine takes
    // them: the other point one frame short of it always, and the composition's start for an in
    // point and its end for an out point — past the limit already, as said above, the stop is the
    // point's own place, and none crosses back over the other point either. Every layer keeps to
    // the frames they all have, so the drag stops where the first of them meets a stop and, while
    // nothing else moves the points, the engine never swallows part of a call. Seconds become
    // frames the one way the engine keeps times, the duration's among them: a point already
    // standing at the end has no room outward, and an outward drag sends it nothing rather than
    // a frame inward, wherever the seconds round to.
    if (trimmingIn) {
      // A point standing before the start cannot be taken before where its last answer left
      // it: taken is the least that drag can go again once the start has held it there.
      return (
        (int taken) {
          var low = _anyFrames.$1;
          for (final (int inFrames, int _) in points) {
            low = max(low, min(taken, -inFrames));
          }
          return low;
        },
        (int taken) {
          var high = _anyFrames.$2;
          for (final (int inFrames, int outFrames) in points) {
            high = min(high, outFrames - 1 - inFrames);
          }
          return high;
        },
        readStops,
      );
    }
    return (
      (int taken) {
        var low = _anyFrames.$1;
        for (final (int inFrames, int outFrames) in points) {
          low = max(low, inFrames + 1 - outFrames);
        }
        return low;
      },
      (int taken) {
        // And past the end the same way held: taken is the greatest that drag can go again.
        var high = _anyFrames.$2;
        for (final (int _, int outFrames) in points) {
          high = min(high, max(taken, endFrames - outFrames));
        }
        return high;
      },
      readStops,
    );
  }

  /// The words with which a trim drag of [composition] is refused when its stops cannot be
  /// weighed from what its slices say at the begin, because a slice itself says nothing: which
  /// one, told in the order of the slices. A layer its `layers` slice holds no name is told
  /// where it is found missing, from the reading that finds it.
  String _trimRefusal(CompositionSlices slices, int composition) {
    if (slices.layers.value == null) {
      return 'a trim drag of composition $composition cannot begin: its `layers` slice holds nothing';
    }
    return 'a trim drag of composition $composition cannot begin: its `settings` slice '
        'holds nothing';
  }

  /// The frames of [frameRate] that [seconds] makes: the nearer whole frame, which is what the
  /// engine keeps of every time it is told, a layer's point and a composition's duration alike.
  /// A bound weighed from the duration and a point taken from a layer only agree when both are
  /// weighed this one way, so every conversion of seconds into frames in a drag goes through
  /// here: a layer standing at the end of a composition whose duration ends between frames has
  /// no room outward, and an outward drag sends it nothing rather than a frame inward.
  static int _wholeFrames(double seconds, double frameRate) =>
      (seconds * frameRate).round();
}

/// What a drag of layers in time sends its amounts as.
enum _Retiming {
  /// The layers move, both points and their start together.
  move,

  /// Where the layers start to show moves.
  trimIn,

  /// Where the layers stop showing moves.
  trimOut,
}
