// The calls and the gestures a timeline is built from: moving, trimming, splitting and
// reordering layers.

import 'dart:math';

import '../generated/engine_command_ids.dart';
import '../generated/engine_commands.dart';
import '../generated/layer_commands.dart';
import '../own_words.dart';
import '../run_step.dart';
import '../state/composition_values.dart';
import '../state/effects_document.dart';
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
  /// one frame short of it. A point moved by an amount also stops at the composition's start or
  /// end, unless it lay beyond it already.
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
  }) {
    // The layers the drag moves are the ones it was named with at the begin: whoever changes
    // the list afterwards is not changing them.
    final List<int> moved = List<int>.of(layers);
    return _beginRetiming(
      frameRate,
      (double seconds, String undoStep) => engine.layer.timing(
        layers: moved,
        delta: seconds,
        merge: undoStep,
        extra: inComposition(composition),
      ),
    );
  }

  /// Begins a drag of where [layers] of [composition] start to show, each from its own point by
  /// the same amount: see [beginMove] for the gesture's value and [frameRate], and [trim] for the
  /// places a point stops. `pending` is what the engine holds: a drag that would go past a stop
  /// stays at the stop, and with several layers one amount moves all of them and stops where the
  /// first of them meets a stop, so `pending` is then true of every layer and one call goes a
  /// frame.
  ///
  /// The places the points may go are weighed from the composition's `layers` and `settings`
  /// slices as they stand when the drag begins: the engine takes a point set past the
  /// composition's start or end, and answers an amount it stopped with nothing, so the drag says
  /// its stops itself and sends only what the engine will hold.
  ///
  /// A drag of one layer sends its point itself, weighed from where that layer stood when the
  /// drag began. A change made to that same point through this document meanwhile is not written
  /// over: a gesture sends nothing more once a change is made beside it, the rule said once in
  /// [DocumentGesture]'s class doc. The example editor also makes every change of its project
  /// hold one turn, which its gestures take before they begin and give back once the document
  /// has read what they did, so every other of its own edits is refused or waits while a drag
  /// holds it; what no app can order is a change made by another holder of the same engine.
  /// A change made through this document before a drag begins, which its document had not read
  /// when the drag weighed its point, is not ordered either: the drag sends what it weighed,
  /// and one who writes a point and then drags it through the same document waits until the
  /// document has read that write first — which the turn the example holds gives its own edits.
  ///
  /// Throws an [InvalidParamsException] that names [frameRate] when it is no number above 0, and
  /// one that names the composition when either slice holds nothing or [layers] names a layer its
  /// `layers` slice does not hold: a drag that cannot say its stops does not begin.
  DocumentGesture<double> beginTrimIn({
    required int composition,
    required List<int> layers,
    required double frameRate,
  }) => _beginTrim(composition, layers, frameRate, trimmingIn: true);

  /// Begins a drag of where [layers] of [composition] stop showing, each from its own point by
  /// the same amount: see [beginTrimIn] for how a trim drag goes, and [beginMove] for the
  /// gesture's value and [frameRate].
  ///
  /// Throws an [InvalidParamsException] as [beginTrimIn] does.
  DocumentGesture<double> beginTrimOut({
    required int composition,
    required List<int> layers,
    required double frameRate,
  }) => _beginTrim(composition, layers, frameRate, trimmingIn: false);

  /// A trim drag, as [beginTrimIn] and [beginTrimOut] begin one.
  ///
  /// Where the point of a layer may go is weighed as whole frames of [frameRate] from where that
  /// layer has it, and the drag is given the frames every layer may go with, so it stops where the
  /// first of them meets a stop. A drag of one layer sends its point itself, which is the place
  /// the engine reads and holds; a drag of several sends one amount from where the drag began,
  /// which is what every layer goes by.
  DocumentGesture<double> _beginTrim(
    int composition,
    List<int> layers,
    double frameRate, {
    required bool trimmingIn,
  }) {
    if (!(frameRate > 0 && frameRate.isFinite)) {
      throw argumentRefusal(
        'frameRate is $frameRate: a frame rate is a number above 0',
      );
    }
    final CompositionSlices slices = document.composition(composition);
    // The layers the drag trims are the ones it was named with at the begin: whoever changes
    // the list afterwards is not changing them.
    final List<int> trimmed = List<int>.of(layers);
    final CompositionLayers? held = slices.layers.value;
    if (held == null) {
      throw argumentRefusal(
        'a trim drag of composition $composition cannot begin: its `layers` slice holds nothing',
      );
    }
    final Map<int, LayerState> each = <int, LayerState>{
      for (final LayerState layer in held.layers) layer.id: layer,
    };
    final List<LayerState> dragged = <LayerState>[];
    for (final int id in trimmed) {
      final LayerState? layer = each[id];
      if (layer == null) {
        throw argumentRefusal(
          'a trim drag of composition $composition cannot begin: its `layers` slice '
          'holds no layer $id',
        );
      }
      dragged.add(layer);
    }
    final CompositionState? figures = slices.settings.value;
    if (figures == null) {
      throw argumentRefusal(
        'a trim drag of composition $composition cannot begin: its `settings` slice '
        'holds nothing',
      );
    }
    // The frames the point can go from where it has it, for [trim]'s stops as the engine takes
    // them: the other point one frame short of it always, and the composition's start or end —
    // a point that stands past one already takes no amount further past it at all, which is how
    // the engine has it, and none crosses back over the other point either. Every layer keeps to
    // the frames they all have, so the drag stops where the first of them meets a stop and the
    // engine never swallows a call. Seconds become frames the one way the engine keeps times,
    // the duration's among them: a point already standing at the end has no room outward, and an
    // outward drag sends it nothing rather than a frame inward, wherever the seconds round to.
    int framesOf(double seconds) => _wholeFrames(seconds, frameRate);
    int low = -1 << 62;
    int high = 1 << 62;
    for (final LayerState layer in dragged) {
      final int inFrames = framesOf(layer.inPoint);
      final int outFrames = framesOf(layer.outPoint);
      if (trimmingIn) {
        low = max(low, layer.inPoint >= 0 ? -inFrames : 0);
        high = min(high, outFrames - 1 - inFrames);
      } else {
        low = max(low, inFrames + 1 - outFrames);
        high = min(
          high,
          layer.outPoint > figures.duration
              ? 0
              : framesOf(figures.duration) - outFrames,
        );
      }
    }
    final String undoStep = DocumentGesture.undoStepKey();
    if (dragged.length == 1) {
      // The point is put together in frames so that what is sent is exactly what the engine
      // keeps: its times are whole frames of its own rate, counted from the composition's start.
      final double from = trimmingIn
          ? dragged.single.inPoint
          : dragged.single.outPoint;
      final int fromFrames = framesOf(from);
      return beginGesture<double>(
        from: 0,
        fit: (double seconds) =>
            min(max(framesOf(seconds), low), high) / frameRate,
        send: (double seconds) async {
          await engine.layer.timing(
            layers: trimmed,
            in_: trimmingIn
                ? (fromFrames + framesOf(seconds)) / frameRate
                : null,
            out: trimmingIn
                ? null
                : (fromFrames + framesOf(seconds)) / frameRate,
            merge: undoStep,
            extra: inComposition(composition),
          );
          // Trimming the ends answers nothing of itself, even of keyframes it
          // leaves outside the time the layer shows: the engine's words of a
          // warning are of a keyframe's own move.
          return null;
        },
      );
    }
    // The frames the engine has taken so far, which only a call it answered adds to. No call
    // crosses a stop, so every frame between the last answer and this one is taken, and none is
    // asked a second time.
    int taken = 0;
    return beginGesture<double>(
      from: 0,
      fit: (double seconds) =>
          min(max(framesOf(seconds), low), high) / frameRate,
      send: (double seconds) async {
        final int frames = framesOf(seconds);
        final double amount = (frames - taken) / frameRate;
        await engine.layer.timing(
          layers: trimmed,
          inDelta: trimmingIn ? amount : null,
          outDelta: trimmingIn ? null : amount,
          merge: undoStep,
          extra: inComposition(composition),
        );
        taken = frames;
        // A trim answers nothing of itself, keyframes left outside the layer's
        // time among them: those words belong to a keyframe's own move.
        return null;
      },
    );
  }

  /// A drag whose value is seconds since it began, sent as the whole frames it has gone further
  /// than the engine has taken: [shift] moves the layers' times by that many seconds more, as
  /// part of the undo step it is given.
  ///
  /// The engine takes an amount, not a place, and rounds each to a frame of its own, so amounts
  /// that were not whole frames would each lose their remainder.
  DocumentGesture<double> _beginRetiming(
    double frameRate,
    Future<Object?> Function(double seconds, String undoStep) shift,
  ) {
    if (!(frameRate > 0 && frameRate.isFinite)) {
      throw argumentRefusal(
        'frameRate is $frameRate: a frame rate is a number above 0',
      );
    }
    final String undoStep = DocumentGesture.undoStepKey();
    // The frames the engine has taken so far, which only a call it answered adds to.
    int taken = 0;
    int framesOf(double seconds) => _wholeFrames(seconds, frameRate);
    return beginGesture<double>(
      from: 0,
      fit: (double seconds) => framesOf(seconds) / frameRate,
      send: (double seconds) async {
        final int frames = framesOf(seconds);
        await shift((frames - taken) / frameRate, undoStep);
        taken = frames;
        // Moving a layer or its work area says nothing of itself: it is the keyframes' moves
        // that can land outside the time the layer shows.
        return null;
      },
    );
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
