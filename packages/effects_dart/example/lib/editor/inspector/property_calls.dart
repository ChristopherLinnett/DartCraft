import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

import '../common/edit_turn.dart';
import '../common/held_slice.dart';
import 'layer_scope.dart';
import 'refusal.dart';

/// What a person does to one property of one layer, as calls of the document's engine, and what
/// was said of the last.
///
/// A value is changed in two ways: by a drag ([beginDrag]), which is one undo step, and at once
/// ([set]), as what is typed or picked is. A keyframe is added at a time ([addKeyframe]), moved by a
/// drag ([beginKeyframeMove]) or at once ([moveKeyframe]), and removed ([removeKeyframe]). Each is
/// made in the project's one turn ([EditTurn]), and none is made of what could not be read: while
/// the property's read has failed, what the pane shows of it is not what the engine holds.
final class PropertyCalls extends ChangeNotifier {
  /// The calls on the property at [path] of [scope]'s layer, which is as [read] holds it.
  PropertyCalls({required this.scope, required this.path, required this.read});

  /// The layer, and what every call is made through.
  final LayerScope scope;

  /// The property's path from its layer.
  final String path;

  /// The property's slice.
  final HeldSlice<PropertyState> read;

  PropertyDrag<Object>? _valueDrag;
  String? _words;
  bool _disposed = false;

  /// What was said of the last edit, or `null`: what the engine refused it with or warned of, in its
  /// own words, or that a drag taken from the finger was not taken back.
  String? get words => _words;

  /// The value a drag asks for, or `null` while none is under way: what to show in place of the
  /// property's value, which lags the drag by a round.
  Object? get draggedValue => _valueDrag?.value;

  /// Begins a drag of the property's value, which holds [from] now, in the turn [hold], or answers
  /// `null` while the property's read has failed.
  PropertyDrag<Object>? beginDrag(Object from, EditHold hold) =>
      _valueDrag = _begin(
        hold,
        () => scope.inspector.beginValue(
          composition: scope.composition,
          layer: scope.layer,
          path: path,
          from: from,
        ),
      );

  /// Begins a drag of the keyframe at [from] seconds of the composition, as [beginDrag] begins one
  /// of the value.
  PropertyDrag<double>? beginKeyframeMove(double from, EditHold hold) => _begin(
    hold,
    () => scope.inspector.beginKeyframeMove(
      composition: scope.composition,
      layer: scope.layer,
      path: path,
      from: from,
      clock: KeyClock.composition,
    ),
  );

  /// Sets the property to [value], which is `null` for none. Like every call here that is no drag it
  /// answers why the call was not made, or `null` when it was.
  Future<String?> set(Object? value) => _edit(() async {
    await scope.inspector.setValue(
      composition: scope.composition,
      layer: scope.layer,
      path: path,
      value: value,
    );
    return null;
  });

  /// Adds a keyframe at [time] seconds of the composition, holding the value the property has
  /// there.
  Future<String?> addKeyframe(double time) => _edit(
    () async => (await scope.inspector.addKeyframe(
      composition: scope.composition,
      layer: scope.layer,
      path: path,
      time: time,
      clock: KeyClock.composition,
    )).warning,
  );

  /// Removes the keyframe at [time] seconds of the composition.
  Future<String?> removeKeyframe(double time) => _edit(() async {
    await scope.inspector.removeKeyframe(
      composition: scope.composition,
      layer: scope.layer,
      path: path,
      time: time,
      clock: KeyClock.composition,
    );
    return null;
  });

  /// Moves the keyframe at [from] seconds of the composition to [to] seconds.
  Future<String?> moveKeyframe(double from, double to) => _edit(
    () async => (await scope.inspector.moveKeyframe(
      composition: scope.composition,
      layer: scope.layer,
      path: path,
      from: from,
      to: to,
      clock: KeyClock.composition,
    )).warning,
  );

  Future<String?> _edit(Future<String?> Function() call) async {
    if (read.failure.value case final CraftException unread) {
      return unread.message;
    }
    final bool made = await scope.edit(() async => _say(await wordsOf(call)));
    return made ? null : anotherEdit;
  }

  PropertyDrag<T>? _begin<T extends Object>(
    EditHold hold,
    DocumentGesture<T> Function() begin,
  ) {
    if (read.failure.value != null) return null;
    final DocumentGesture<T> gesture = begin();
    gesture.pending.addListener(_tell);
    return PropertyDrag<T>._(this, gesture, hold);
  }

  void _say(String? words) {
    _words = words;
    _tell();
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// One drag of a property's value or of one of its keyframes, which has the project's turn until it
/// has ended. What the finger is on ends, cancels or drops it, once: one that is never let go of
/// keeps the document from reading a big composition, and the project from being edited.
final class PropertyDrag<T extends Object> {
  PropertyDrag._(this._calls, this._gesture, this._hold);

  final PropertyCalls _calls;
  final DocumentGesture<T> _gesture;
  final EditHold _hold;

  /// What the drag asks for, until the property's slice holds what came of it, and `null` then.
  T? get value => _gesture.pending.value;

  /// Asks the drag for [value].
  void update(T value) => _gesture.update(value);

  /// Ends the drag with the last value it was asked for. What the engine's last answer said of
  /// the drag — what it warned of, as a keyframe dragged outside the time its layer shows — is
  /// told like any other edit's words.
  Future<void> end() => _settle(_gesture.end);

  /// Takes back what the drag changed, as it was taken from the finger: by another app that came
  /// in front, or by the system. A call that was made beside the drag, as an export's own step is,
  /// is one the gesture cannot tell its own step from, and it then takes nothing back.
  Future<void> cancel() => _settle(
    () async => await _gesture.cancel()
        ? null
        : 'The drag was cancelled, but the document may not be as it was.',
  );

  /// Ends the drag as it stands, for what the finger is on and is going away: no event of the
  /// finger would end it. It ends it as a lift would — `end` sends the last value the person
  /// saw and completes only when the engine has answered every call and the document has read
  /// what came of them — so the turn is kept until all of that has settled, and nothing starts
  /// beside a write that has not been answered.
  ///
  /// Nothing is told before the next microtask: what goes away does so while the tree is built,
  /// when nothing else of it may be built again.
  void drop() => unawaited(
    _settle(() async {
      await Future<void>.value();
      return _gesture.end();
    }),
  );

  Future<void> _settle(Future<String?> Function() how) async {
    try {
      _calls._say(await wordsOf(how));
      await LayerScope.shown;
    } finally {
      _gesture.pending.removeListener(_calls._tell);
      _hold.giveBack();
    }
  }
}
