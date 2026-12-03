// The calls and the gestures a timeline is built from: moving, trimming, splitting and
// reordering layers.

import '../generated/engine_command_ids.dart';
import '../generated/engine_commands.dart';
import '../generated/layer_commands.dart';
import '../own_words.dart';
import '../run_step.dart';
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
  }) => _beginRetiming(
    frameRate,
    (double seconds, String undoStep) => engine.layer.timing(
      layers: layers,
      delta: seconds,
      merge: undoStep,
      extra: inComposition(composition),
    ),
  );

  /// Begins a drag of where [layers] of [composition] start to show, each from its own point by
  /// the same amount: see [beginMove] for the gesture's value and [frameRate], and [trim] for
  /// where the engine stops a point, which `pending` does not say: it is the amount asked for.
  ///
  /// Throws an [InvalidParamsException] that names [frameRate] when it is no number above 0.
  DocumentGesture<double> beginTrimIn({
    required int composition,
    required List<int> layers,
    required double frameRate,
  }) => _beginRetiming(
    frameRate,
    (double seconds, String undoStep) => engine.layer.timing(
      layers: layers,
      inDelta: seconds,
      merge: undoStep,
      extra: inComposition(composition),
    ),
  );

  /// Begins a drag of where [layers] of [composition] stop showing, each from its own point by
  /// the same amount: see [beginMove] for the gesture's value and [frameRate], and [trim] for
  /// where the engine stops a point, which `pending` does not say: it is the amount asked for.
  ///
  /// Throws an [InvalidParamsException] that names [frameRate] when it is no number above 0.
  DocumentGesture<double> beginTrimOut({
    required int composition,
    required List<int> layers,
    required double frameRate,
  }) => _beginRetiming(
    frameRate,
    (double seconds, String undoStep) => engine.layer.timing(
      layers: layers,
      outDelta: seconds,
      merge: undoStep,
      extra: inComposition(composition),
    ),
  );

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
    int framesOf(double seconds) => (seconds * frameRate).round();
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
}
