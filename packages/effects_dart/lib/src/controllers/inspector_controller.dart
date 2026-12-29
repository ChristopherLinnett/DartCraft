// The calls and the gestures an inspector is built from: a layer's property values, its
// keyframes, its effects and its expressions.

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart';

import '../generated/effect_commands.dart';
import '../generated/engine_command_ids.dart';
import '../generated/engine_commands.dart';
import '../generated/keys_commands.dart';
import '../generated/prop_commands.dart';
import '../generated/item_reference.dart';
import '../json_null.dart';
import '../reply_shape.dart';
import '../run_step.dart';
import '../state/document_slice.dart';
import '../state/editor_values.dart';
import '../state/effects_document.dart';
import '../state/reply_parsers.dart';
import '../state/reply_value.dart';
import 'controller_replies.dart';
import 'document_controller.dart';
import 'document_gesture.dart';
import 'inspector_values.dart';

/// What an inspector does to a layer: set its properties' values, add, move and remove their
/// keyframes, add, reorder and remove its effects, and write its expressions.
///
/// ```dart
/// final InspectorController inspector = InspectorController(document);
/// await inspector.setValue(
///   composition: 1,
///   layer: 4,
///   path: 'transform/opacity',
///   value: 50,
/// );
/// ```
///
/// It holds no UI and is no widget: it is the calls an inspector's view makes. What the view
/// shows comes from the document. [selected] says which layers to show, a layer's `properties`
/// slice is its property tree, and a `property` slice holds one property: its value at the
/// playhead, its keyframes, the text of its expression, what the expression gives (`evaluated`)
/// and why it gives nothing of its own (`expressionError`). After every call the document reads
/// again, and the slices then hold what the engine holds.
///
/// **A layer is named by its composition's id and its own,** and a property by its path, as the
/// layer's property tree gives it (`transform/opacity`, `effects/#1/blurriness`). The engine reads
/// a layer's id as that id alone ([ItemReference.id]), so a call that names an id no layer of the
/// composition has is refused, and changes nothing.
///
/// **Every call is one undo step,** a whole drag too ([beginValue], [beginKeyframeMove]): one undo
/// takes it back. A call that leaves the document as it was, such as a value set to the one the
/// property holds, makes no step, as the engine has it, and an undo then takes back the step
/// before.
///
/// **What the engine refuses is thrown as its typed error,** from the call's future, with the
/// engine's own words, and the slices then still hold what the engine holds.
final class InspectorController extends DocumentController {
  /// An inspector's controller over [document], whose drags are paced by [frames].
  InspectorController(super.document, {super.frames});

  /// The name of the undo step [removeKeyframe] makes, which is the one the engine gives its own
  /// removal of keyframes.
  ///
  /// A removal is a batch, and the engine names a batch's step as the batch says.
  static const String removeKeyframeStepName = 'Delete Keyframes';

  late final _SelectedLayers _selected = _SelectedLayers(document);

  /// The layers an inspector shows: those selected in the active composition, or `null` when no
  /// composition is active, and until the document has read.
  ///
  /// It is read while it is listened to, as a slice is: it follows the document's
  /// `activeComposition` and `selection` slices, listens to them only while it has a listener of
  /// its own, and tells its listeners only when its value changed.
  ValueListenable<InspectedLayers?> get selected => _selected;

  /// Sets the property at [path] of [layer] in [composition] to [value], and answers the value as
  /// the engine holds it now: a number it kept within the property's range, a vector it filled
  /// up, as the property's type has it. A [value] of `null` or `jsonNull` sets none, as a
  /// property's slice reads none back as `null`.
  ///
  /// The value is set at the composition's own playhead. A property with no keyframes takes it as
  /// its value. A property that is animated takes it into the keyframe at the playhead, and is
  /// given a keyframe there when it has none: setting a value never changes another keyframe.
  ///
  /// [value] is JSON as the property's type takes it. None is what a property that names a layer
  /// takes as no layer (a Set Matte's `takeMatteFromLayer`), and one undo gives the layer back;
  /// the answer is `null` then. It is sent as JSON `null`, because a call with no value at all is
  /// one the engine refuses.
  ///
  /// Throws whatever the engine refuses the call with: a path that names no property or names a
  /// group, a layer the composition does not hold, a value the property cannot take, and none for
  /// a property that cannot hold none, such as a scalar, which is a `CommandFailedException`.
  Future<Object?> setValue({
    required int composition,
    required int layer,
    required String path,
    required Object? value,
  }) async => _valueSet(
    await engine.prop.set_(
      layer: ItemReference.id(layer),
      path: path,
      value: value ?? jsonNull,
      comp: ItemReference.number(composition),
    ),
  );

  /// Begins a drag of the value of the property at [path] of [layer] in [composition], such as a
  /// scrub of its number. In a drag none is `jsonNull` alone, because a gesture's `null` means no
  /// value: `update(jsonNull)` sets the property to none, and `pending` shows `jsonNull`.
  ///
  /// The gesture's value is the value to set, as [setValue] takes one, and each is set as
  /// [setValue] sets it, at the composition's playhead. `pending` holds the value asked for, which
  /// the engine may keep within a range: the property's slice says what it took, once `pending` is
  /// `null` again. The whole drag is one undo step.
  ///
  /// The engine refuses none, with the typed error, for a property that cannot hold none.
  ///
  /// [from], when given, is the value the property holds as the drag begins, `jsonNull` for a
  /// property that holds none; a first value equal to it is not sent. `null` is no value given.
  DocumentGesture<Object> beginValue({
    required int composition,
    required int layer,
    required String path,
    Object? from,
  }) {
    final String undoStep = DocumentGesture.undoStepKey();
    return beginGesture<Object>(
      from: from,
      send: (Object value) async {
        await engine.prop.set_(
          layer: ItemReference.id(layer),
          path: path,
          value: value,
          merge: undoStep,
          comp: ItemReference.number(composition),
        );
        // The engine has nothing to say of setting a value: it answers the words it warns a
        // move of a keyframe with, and a property that takes a value plainly says nothing.
        return null;
      },
    );
  }

  /// Adds a keyframe to the property at [path] of [layer] in [composition], at [time] seconds on
  /// [clock], and answers where the engine put it.
  ///
  /// The keyframe holds [value], or the value the property has at that time when [value] is
  /// `null`. A keyframe of none is `jsonNull`, which a property that names a layer holds as no
  /// layer. A property with no keyframes becomes animated. The engine keeps a keyframe to the
  /// composition's frames, so a time between two lands on the nearer, and a keyframe added where
  /// one is replaces its value.
  ///
  /// Throws whatever the engine refuses the call with.
  Future<AddedKeyframe> addKeyframe({
    required int composition,
    required int layer,
    required String path,
    required double time,
    KeyClock clock = KeyClock.layer,
    Object? value,
  }) async {
    final ReplyValue reply = ReplyValue(
      EngineCommandIds.propAddKey,
      await engine.prop.addKey(
        layer: ItemReference.id(layer),
        path: path,
        time: time,
        // Always said: the engine answers where the keyframe is only to a call that names the
        // clock, and a bare count to one that does not.
        timeBase: clock._toAdd,
        value: value,
        comp: ItemReference.number(composition),
      ),
    );
    // The words are the ones the engine said of this keyframe, which is where the answer's time
    // is too: both are read from the one reply, and the time itself is given whole and bare, as
    // a keyframe found in a slice is, while what the engine said of it stands beside it.
    final KeyframeTime where = _keyframeTime(reply);
    return AddedKeyframe(
      time: KeyframeTime(layer: where.layer, composition: where.composition),
      count: reply['count'].integer,
      warning: where.warning,
    );
  }

  /// Moves the keyframe at [from] seconds of the property at [path] of [layer] in [composition] to
  /// [to] seconds, both on [clock], and answers where the engine put it.
  ///
  /// The engine keeps a keyframe to the composition's frames, and between its neighbours: one
  /// moved past another stops just short of it. It takes the keyframe nearest to [from], so
  /// [from] is passed as the property's slice gives the keyframe's time.
  ///
  /// Throws whatever the engine refuses the call with: a property with no keyframes, a layer that
  /// is locked.
  Future<KeyframeTime> moveKeyframe({
    required int composition,
    required int layer,
    required String path,
    required double from,
    required double to,
    KeyClock clock = KeyClock.layer,
  }) => _moveKeyframe(composition, layer, path, from, to, clock);

  /// Begins a drag of the keyframe at [from] seconds of the property at [path] of [layer] in
  /// [composition], on [clock].
  ///
  /// The gesture's value is the time to move the keyframe to, in seconds on [clock], and each is
  /// moved to as [moveKeyframe] moves one: the gesture follows the keyframe by where the engine
  /// answers it is. `pending` holds the time asked for, which the engine keeps to a frame and
  /// between the keyframe's neighbours: the property's slice says where it is, once `pending` is
  /// `null` again. The whole drag is one undo step.
  DocumentGesture<double> beginKeyframeMove({
    required int composition,
    required int layer,
    required String path,
    required double from,
    KeyClock clock = KeyClock.layer,
  }) {
    final String undoStep = DocumentGesture.undoStepKey();
    // Where the engine last said the keyframe is, which is where the next call finds it.
    double at = from;
    return beginGesture<double>(
      from: from,
      send: (double to) async {
        final KeyframeTime moved = await _moveKeyframe(
          composition,
          layer,
          path,
          at,
          to,
          clock,
          undoStep: undoStep,
        );
        at = moved.on(clock);
        // What the engine said of the move, in its own words, rides to the gesture's end:
        // a drag whose keyframe ends where the engine warns of it comes home with that
        // sentence.
        return moved.warning;
      },
    );
  }

  /// Removes the keyframe at [time] seconds, on [clock], of the property at [path] of [layer] in
  /// [composition], in one undo step, and answers where the keyframe it removed was.
  ///
  /// The engine takes the keyframe nearest to [time], so [time] is passed as the property's slice
  /// gives it, and the answer says which it was.
  ///
  /// The active composition, the playheads and what is selected stay as they are, whichever
  /// composition is active, and an undo leaves them so too. The one exception is the removed
  /// keyframe itself: one that was selected is selected no longer, and an undo that brings it back
  /// does not select it again.
  ///
  /// Throws whatever the engine refuses the call with, such as a property with no keyframes, and a
  /// [CommandFailedException] when the engine passes over the keyframe, as it does on a layer that
  /// is locked. Nothing is changed then.
  Future<KeyframeTime> removeKeyframe({
    required int composition,
    required int layer,
    required String path,
    required double time,
    KeyClock clock = KeyClock.layer,
  }) async {
    // The engine answers a removal with a count alone, and which keyframe is the nearest is its
    // own to say. So the batch reads the property on both sides of the removal: the keyframe the
    // second reading lacks is the one that went.
    final RunStep read = PropCommands.getStep(
      layer: ItemReference.id(layer),
      path: path,
      comp: ItemReference.number(composition),
    );
    final Object? reply = await engine.engine.batch(
      steps: <RunStep>[
        read,
        KeysCommands.deleteStep(
          // The model types the keyframes a removal names as JSON, so the fields of the one named
          // here are written by hand, as the engine's description of the key spells them.
          keys: <Object?>[
            <String, Object?>{
              'layer': ItemReference.id(layer),
              'path': path,
              'time': time,
            },
          ],
          timeBase: clock._toDelete,
          comp: ItemReference.number(composition),
        ),
        read,
      ],
      label: removeKeyframeStepName,
    );
    if (batchResult(reply, 1).integer == 0) {
      const String words =
          'the engine removed no keyframe: it leaves those of a locked layer as they are';
      throw const CommandFailedException(
        EngineCommandIds.keysDelete,
        words,
        message: '${EngineCommandIds.keysDelete}: $words',
      );
    }
    final ReplyValue before = batchResult(reply, 0)['keys'];
    final ReplyValue after = batchResult(reply, 2)['keys'];
    final Set<KeyframeTime> left = after.each(_keyframeTime).toSet();
    final List<KeyframeTime> removed = <KeyframeTime>[
      for (final KeyframeTime key in before.each(_keyframeTime))
        if (!left.contains(key)) key,
    ];
    return removed.length == 1
        ? removed.single
        : throw answeredBadly(
            before.read,
            before.value,
            'one keyframe gone from `${after.path}`',
            field: before.path,
          );
  }

  /// Adds [effect] to [layer] of [composition], after the effects it has, and answers the
  /// instance the engine made.
  ///
  /// [effect] is the effect's id, as the engine's registry lists it (`ec.blur.gaussian`), or its
  /// name (`Gaussian Blur`). The engine also selects the instance it made.
  ///
  /// Throws whatever the engine refuses the call with, such as an effect it does not know.
  Future<AddedEffect> addEffect({
    required int composition,
    required int layer,
    required String effect,
  }) async {
    final ReplyValue reply = ReplyValue(
      EngineCommandIds.effectApply,
      await engine.effect.apply(
        effect: ItemReference.name(effect),
        layers: <ItemReference>[ItemReference.id(layer)],
        extra: inComposition(composition),
      ),
    );
    return AddedEffect(
      effect: reply['effect'].text,
      uid: _only(reply['effects'], (ReplyValue uid) => uid.integer),
      path: _only(reply['paths'], (ReplyValue path) => path.text),
    );
  }

  /// Moves the effect [effect] of [layer] in [composition] to the place [index] among the
  /// layer's effects, counted from one at the top. A place beyond the last is the last.
  ///
  /// [effect] is the instance's uid, as [addEffect] answers it and as the layer's property tree
  /// gives its group. The engine reads it as that uid alone ([ItemReference.id]), so a uid that no
  /// effect of the layer has is refused, and changes nothing. The paths of the layer's effects,
  /// and of their properties, are their places, and change with the order.
  ///
  /// Throws whatever the engine refuses the call with, such as an effect the layer does not hold.
  Future<void> reorderEffect({
    required int composition,
    required int layer,
    required int effect,
    required int index,
  }) async {
    await engine.effect.reorder(
      layer: ItemReference.id(layer),
      effect: ItemReference.id(effect),
      index: index,
      comp: ItemReference.number(composition),
    );
  }

  /// Removes the effect [effect] of [layer] in [composition], an instance's uid as
  /// [reorderEffect] takes one.
  ///
  /// Throws whatever the engine refuses the call with, such as an effect the layer does not hold.
  Future<void> removeEffect({
    required int composition,
    required int layer,
    required int effect,
  }) async {
    await engine.effect.remove(
      layer: ItemReference.id(layer),
      effect: ItemReference.id(effect),
      comp: ItemReference.number(composition),
    );
  }

  /// Gives the property at [path] of [layer] in [composition] the expression [expression], and
  /// answers what the engine made of it. An empty text takes the property's expression away.
  ///
  /// An expression the engine cannot read is kept, switched off, and the answer says why. One it
  /// reads and that fails as it is evaluated is no failure of the call: the property's slice
  /// holds what the expression gives and why it gives nothing of its own.
  ///
  /// Throws whatever the engine refuses the call with, such as a path that names no property.
  Future<ExpressionAnswer> setExpression({
    required int composition,
    required int layer,
    required String path,
    required String expression,
  }) async => _expressionAnswer(
    await engine.prop.setExpression(
      layer: ItemReference.id(layer),
      path: path,
      expression: expression,
      comp: ItemReference.number(composition),
    ),
  );

  /// Switches the expression of the property at [path] of [layer] in [composition] on or off, and
  /// answers the expression the property holds. An expression that is switched off keeps its
  /// text, and the property shows its own value.
  ///
  /// A property that holds no expression stays without one when it is switched off, and is given
  /// one when it is switched on: the expression the engine starts every property's from, which
  /// names the property itself and so gives its own value.
  ///
  /// Throws whatever the engine refuses the call with.
  Future<ExpressionAnswer> setExpressionEnabled({
    required int composition,
    required int layer,
    required String path,
    required bool enabled,
  }) async => _expressionAnswer(
    await engine.prop.setExpression(
      layer: ItemReference.id(layer),
      path: path,
      enabled: enabled,
      comp: ItemReference.number(composition),
    ),
  );

  @override
  void dispose() {
    _selected.dispose();
    super.dispose();
  }

  Future<KeyframeTime> _moveKeyframe(
    int composition,
    int layer,
    String path,
    double from,
    double to,
    KeyClock clock, {
    String? undoStep,
  }) async => _keyframeTime(
    ReplyValue(
      EngineCommandIds.keysSet,
      await engine.keys.set_(
        layer: ItemReference.id(layer),
        path: path,
        time: from,
        newTime: to,
        timeBase: clock._toSet,
        merge: undoStep,
        comp: ItemReference.number(composition),
      ),
    ),
  );
}

/// The value the engine answered a property was set to, which it cannot change.
Object? _valueSet(Object? reply) =>
    ReplyValue(EngineCommandIds.propSet, reply).json;

/// Where [reply], the engine's account of one keyframe, says the keyframe is, and what the
/// engine, or the reading of its advice, says of it: the times are held to their shape, while
/// the warning is read by the one reader of a keyframe reply's advice, so that every answer of
/// a call that added, moved or removed a keyframe holds them alike.
KeyframeTime _keyframeTime(ReplyValue reply) => KeyframeTime(
  layer: reply['layerTime'].number,
  composition: reply['compTime'].number,
  warning: readKeyframeWarning(reply.optional('warning')),
);

/// The one item of [list], which the engine answers one of for a call that names one layer.
T _only<T>(ReplyValue list, T Function(ReplyValue item) item) {
  final List<T> items = list.each(item);
  return items.length == 1
      ? items.single
      : throw answeredBadly(
          list.read,
          list.value,
          'one item',
          field: list.path,
        );
}

/// What [reply], the engine's answer to an expression set or switched, says: no expression, the
/// text of the one the property holds, or that text with why the engine could not read it.
ExpressionAnswer _expressionAnswer(Object? reply) {
  final ReplyValue answer = ReplyValue(
    EngineCommandIds.propSetExpression,
    reply,
  );
  return switch (reply) {
    null => const ExpressionAnswer(),
    String() => ExpressionAnswer(expression: answer.text),
    _ => ExpressionAnswer(
      expression: answer['expression'].text,
      error: answer['error'].text,
    ),
  };
}

extension on KeyClock {
  PropAddKeyTimeBase get _toAdd => switch (this) {
    KeyClock.layer => PropAddKeyTimeBase.layer,
    KeyClock.composition => PropAddKeyTimeBase.comp,
  };

  KeysSetTimeBase get _toSet => switch (this) {
    KeyClock.layer => KeysSetTimeBase.layer,
    KeyClock.composition => KeysSetTimeBase.comp,
  };

  KeysDeleteTimeBase get _toDelete => switch (this) {
    KeyClock.layer => KeysDeleteTimeBase.layer,
    KeyClock.composition => KeysDeleteTimeBase.comp,
  };
}

/// The layers selected in the active composition, joined from the two slices that say so and read
/// only while it is listened to.
final class _SelectedLayers extends ChangeNotifier
    implements ValueListenable<InspectedLayers?> {
  _SelectedLayers(EffectsDocument document)
    : _active = document.activeComposition,
      _selection = document.selection;

  final DocumentSlice<ActiveCompositionState> _active;
  final DocumentSlice<SelectionState> _selection;

  /// What the listeners were last told, which is what a change is measured against.
  InspectedLayers? _told;

  bool _disposed = false;

  @override
  InspectedLayers? get value {
    final int? composition = _active.value?.active;
    final SelectionState? selection = _selection.value;
    return composition == null || selection == null
        ? null
        : InspectedLayers(
            composition: composition,
            layers: selection.active.layers,
          );
  }

  @override
  void addListener(VoidCallback listener) {
    if (_disposed) {
      return;
    }
    if (!hasListeners) {
      _told = value;
      _active.addListener(_changed);
      _selection.addListener(_changed);
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    if (_disposed) {
      return;
    }
    super.removeListener(listener);
    if (!hasListeners) {
      _stopFollowing();
    }
  }

  // Both slices are of one read, and each holds its new value before either tells anyone, so the
  // two are never joined from different rounds; the second to tell finds nothing changed.
  void _changed() {
    final InspectedLayers? now = value;
    if (now != _told) {
      _told = now;
      notifyListeners();
    }
  }

  void _stopFollowing() {
    _active.removeListener(_changed);
    _selection.removeListener(_changed);
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _stopFollowing();
    _disposed = true;
    super.dispose();
  }
}
