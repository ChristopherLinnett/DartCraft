// The calls and the gestures a timeline is built from: moving, trimming, splitting and
// reordering layers.

import '../generated/comp_commands.dart';
import '../generated/edit_commands.dart';
import '../generated/engine_commands.dart';
import '../generated/layer_commands.dart';
import '../generated/item_reference.dart';
import '../own_words.dart';
import '../run_step.dart';
import '../state/composition_values.dart';
import '../state/document_life.dart';
import '../state/reply_parsers.dart';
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
/// composition by its own. The engine reads a layer's id as that id alone ([ItemReference.id]), so
/// a call that names an id no layer of the composition has is refused, and changes nothing.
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
      layers: _byId(layers),
      delta: by,
      start: to,
      comp: ItemReference.number(composition),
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
      layers: _byId(layers),
      in_: inPoint,
      out: outPoint,
      inDelta: inBy,
      outDelta: outBy,
      comp: ItemReference.number(composition),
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
        CompCommands.openStep(comp: ItemReference.number(composition)),
        EditCommands.splitLayerStep(layers: _byId(layers)),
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
      layers: _byId(layers),
      // The generated call takes a direction always, and the engine reads it only when it is
      // given neither a place nor a layer to go above.
      to: to ?? LayerArrangeTo.front,
      index: index,
      above: above == null ? null : ItemReference.id(above),
      comp: ItemReference.number(composition),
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
  /// **A drag's layers are changed through the drag alone while it lasts,** as this and
  /// [beginTrimIn] and [beginTrimOut] take them. They are the ones [layers] holds as the drag
  /// begins: the drag keeps a copy, so a change to the list afterwards changes nothing of it. A
  /// change made to the layers some other way meanwhile is the engine's to order with the drag's
  /// calls, and the document then shows whatever the engine holds: nothing here guards against it.
  ///
  /// Throws an [InvalidParamsException] that names [frameRate] when it is no number above 0.
  DocumentGesture<double> beginMove({
    required int composition,
    required List<int> layers,
    required double frameRate,
  }) {
    // The frames the engine has taken so far, which only a call it answered adds to. The engine
    // stops no move (`delta`, `crates/engine/src/cmd/layer/timing.rs:51-53` at the pinned
    // EffectCraft), so they are the frames last sent.
    int taken = 0;
    return _beginRetiming(frameRate, layers, (
      List<int> layers,
      int frames,
      String undoStep,
    ) async {
      await engine.layer.timing(
        layers: _byId(layers),
        delta: (frames - taken) / frameRate,
        merge: undoStep,
        comp: ItemReference.number(composition),
      );
      taken = frames;
    });
  }

  /// Begins a drag of where [layers] of [composition] start to show: see [beginMove] for the
  /// gesture's value, [frameRate] and the drag's layers.
  ///
  /// Each layer's point goes where the value puts it from where that layer had it as the drag
  /// began, as far as the engine lets it ([trim] says where it stops one). The drag reads where
  /// the engine holds every point whenever its gesture reads what the engine holds, as
  /// [DocumentGesture.new] says of `held`, and sends each layer what is left between that and the
  /// value, so a point the engine stopped follows the value back. The read is the composition's,
  /// as its `layers` slice reads it, made alone with no round, however many layers the drag holds,
  /// where a burst reads a composition over the document's `heavyReadLength` only once it has
  /// ended.
  /// Once a call is answered `pending` is how far the engine holds the point of the first of
  /// [layers] from where it was. Layers left with different amounts to go, as when one met a stop
  /// first, take them in one call of the engine's batch, inside the drag's one undo step.
  ///
  /// Throws an [InvalidParamsException] that names [frameRate] when it is no number above 0. The
  /// drag ends with one that names the layer when the composition it reads holds no layer of
  /// [layers].
  DocumentGesture<double> beginTrimIn({
    required int composition,
    required List<int> layers,
    required double frameRate,
  }) => _beginTrim(composition, layers, frameRate, inPoints: true);

  /// Begins a drag of where [layers] of [composition] stop showing, as [beginTrimIn] drags where
  /// they start.
  ///
  /// Throws an [InvalidParamsException] that names [frameRate] when it is no number above 0.
  DocumentGesture<double> beginTrimOut({
    required int composition,
    required List<int> layers,
    required double frameRate,
  }) => _beginTrim(composition, layers, frameRate, inPoints: false);

  /// A drag of [layers] whose value is seconds since it began, kept to whole frames of
  /// [frameRate]: [send] is handed the drag's layers, the whole frames of each value it sends and
  /// the drag's one undo step, and [held], when given, reads how many frames from where it began
  /// the engine holds the drag's layers, when `held` of [DocumentGesture.new] is read.
  ///
  /// The drag's layers are a copy of [layers] made as it begins, the one list its calls and its
  /// reads are handed: the caller keeps [layers], and may change it while the drag lasts.
  ///
  /// The engine rounds each amount it is sent to a frame of its own, so amounts that were not
  /// whole frames would each lose their remainder.
  DocumentGesture<double> _beginRetiming(
    double frameRate,
    List<int> layers,
    Future<void> Function(List<int> layers, int frames, String undoStep) send, {
    Future<int> Function(List<int> layers)? held,
  }) {
    if (!(frameRate > 0 && frameRate.isFinite)) {
      throw argumentRefusal(
        'frameRate is $frameRate: a frame rate is a number above 0',
      );
    }
    final List<int> dragged = List<int>.unmodifiable(layers);
    final String undoStep = DocumentGesture.undoStepKey();
    return beginGestureOf<double>(
      this,
      from: 0,
      fit: (double seconds) => _frames(seconds, frameRate) / frameRate,
      held: held == null ? null : () async => await held(dragged) / frameRate,
      send: (double seconds) async {
        await send(dragged, _frames(seconds, frameRate), undoStep);
        // Moving a layer or its work area says nothing of itself: it is the keyframes' moves
        // that can land outside the time the layer shows.
        return null;
      },
    );
  }

  /// A drag of where [layers] of [composition] start to show when [inPoints], and of where they
  /// stop showing otherwise, as [beginTrimIn] says.
  DocumentGesture<double> _beginTrim(
    int composition,
    List<int> layers,
    double frameRate, {
    required bool inPoints,
  }) {
    // The engine stops an amount at the composition's start or end, and a place only at the
    // other point (`inDelta` and `outDelta` at `crates/engine/src/cmd/layer/timing.rs:64-71`, `in`
    // and `out` at :58-63, at the pinned EffectCraft), so the drag sends amounts, and works each
    // out from where the engine holds the point, never from what it sent before.
    Future<List<int>> read(List<int> layers) async {
      final CompositionAnswer found = await DocumentLife.composition(
        document,
        composition,
      );
      return <int>[
        for (final int id in layers)
          switch (found.layers.layers.where(
            (LayerState layer) => layer.id == id,
          )) {
            Iterable<LayerState>(isEmpty: false, :final LayerState first) =>
              _frames(inPoints ? first.inPoint : first.outPoint, frameRate),
            _ => throw argumentRefusal(
              'composition $composition holds no layer $id to trim',
            ),
          },
      ];
    }

    // Each layer's point in whole frames, in the order of the drag's layers, as the engine held it
    // when the drag began, which its gesture reads before its first call, and as it holds it after
    // the call last answered. A drag of no layers reads none.
    List<int>? began;
    List<int> held = const <int>[];
    return _beginRetiming(
      frameRate,
      layers,
      held: layers.isEmpty
          ? null
          : (List<int> layers) async {
              held = await read(layers);
              return held.first - (began ??= held).first;
            },
      (List<int> layers, int frames, String undoStep) async {
        final List<int> from = began ?? held;
        // The drag's change of [ids] by [seconds], made by [command], which is the command's call
        // or its step: the two take the same keys, so both are given them here, once.
        R moved<R>(
          R Function({
            List<ItemReference>? layers,
            Object? inDelta,
            Object? outDelta,
            Object? merge,
            ItemReference? comp,
          })
          command,
          List<int> ids,
          double seconds,
        ) => command(
          layers: _byId(ids),
          inDelta: inPoints ? seconds : null,
          outDelta: inPoints ? null : seconds,
          merge: undoStep,
          comp: ItemReference.number(composition),
        );
        // The layers with as far still to go are sent it together.
        final Map<int, List<int>> toGo = <int, List<int>>{};
        for (int at = 0; at < layers.length; at++) {
          toGo
              .putIfAbsent(from[at] + frames - held[at], () => <int>[])
              .add(layers[at]);
        }
        if (toGo.length > 1) {
          // Layers take different amounts only once a call of the drag has moved one, which
          // opened its undo step, and the engine folds steps that join that step into it: a batch
          // folds only the steps it opened itself into one of its own, and closes the key only
          // then (`fold`, `crates/engine/src/cmd/batch.rs:122-130` at the pinned EffectCraft).
          // It is one call, as a gesture's `send` makes one for each value it sends.
          await engine.engine.batch(
            steps: <RunStep>[
              for (final MapEntry<int, List<int>> each in toGo.entries)
                moved(
                  LayerCommands.timingStep,
                  each.value,
                  each.key / frameRate,
                ),
            ],
          );
        } else {
          // A drag of no layers sends the value as it is, for the engine to answer.
          await moved(
            engine.layer.timing,
            layers,
            (toGo.keys.singleOrNull ?? frames) / frameRate,
          );
        }
      },
    );
  }

  /// The whole frames of [frameRate] nearest [seconds], which is how the engine keeps a layer's
  /// times.
  static int _frames(double seconds, double frameRate) =>
      (seconds * frameRate).round();

  /// The layers of [ids], each named by its id alone, as the engine's keys of layers take them.
  static List<ItemReference> _byId(List<int> ids) =>
      ids.map(ItemReference.id).toList();
}
