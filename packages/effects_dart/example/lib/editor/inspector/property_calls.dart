import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

import 'refusal.dart';

/// What a person does to one property of one layer, as calls of the document's engine, and what
/// the engine said of the last.
///
/// A value is changed in two ways: by a drag ([beginDrag]), which is one undo step, and at once
/// ([set]), as what is typed or picked is. A keyframe is added at a time ([addKeyframe]), moved by a
/// drag ([beginKeyframeMove]) or at once ([moveKeyframe]), and removed ([removeKeyframe]). Each
/// refusal is kept in the engine's words as [refusal], with nothing of the property changed, until
/// the next call, and so is what the engine warned of in a call it took, as [warning].
final class PropertyCalls extends ChangeNotifier {
  /// The calls on the property at [path] of [layer] in [composition], made through [inspector],
  /// whose one drag is [drag].
  PropertyCalls({
    required this.inspector,
    required this.drag,
    required this.composition,
    required this.layer,
    required this.path,
  });

  /// The controller every call is made through.
  final InspectorController inspector;

  /// The one drag of every property of [inspector].
  final OneDrag drag;

  /// The id of the property's composition.
  final int composition;

  /// The id of the property's layer.
  final int layer;

  /// The property's path from its layer.
  final String path;

  PropertyDrag<Object>? _valueDrag;
  String? _refusal;
  String? _warning;
  String? _unrestored;
  int _made = 0;
  bool _disposed = false;

  /// What the engine said of the last call it refused, in its words, or `null` when the last call
  /// was not refused.
  String? get refusal => _refusal;

  /// What the engine warned of in the last call, which it took, in its words, or `null`.
  String? get warning => _warning;

  /// What a cancelled drag answered of the document when it could not take its own step back —
  /// another call had been made beside it, so taking a step back would take the wrong one — in
  /// the pane's own words, or `null` when the last drag went back or ended normally.
  String? get unrestored => _unrestored;

  /// The value a drag asks for, or `null` while none is under way: what to show in place of the
  /// property's value, which lags the drag by a round.
  Object? get draggedValue => _valueDrag?.value;

  /// Begins a drag of the property's value, which holds [from] now, or answers `null` while a
  /// finger holds one already.
  PropertyDrag<Object>? beginDrag(Object from) {
    if (!drag.isFree) return null;
    return _valueDrag = _begun(
      inspector.beginValue(
        composition: composition,
        layer: layer,
        path: path,
        from: from,
      ),
    );
  }

  /// Sets the property to [value], which is `null` for none, and keeps what the engine refuses it
  /// with.
  Future<void> set(Object? value) => _call(() async {
    await inspector.setValue(
      composition: composition,
      layer: layer,
      path: path,
      value: value,
    );
    return null;
  });

  /// Adds a keyframe at [time] seconds of the composition, holding the value the property has
  /// there.
  Future<void> addKeyframe(double time) => _call(
    () async => (await inspector.addKeyframe(
      composition: composition,
      layer: layer,
      path: path,
      time: time,
      clock: KeyClock.composition,
    )).warning,
  );

  /// Removes the keyframe at [time] seconds of the composition.
  Future<void> removeKeyframe(double time) => _call(() async {
    await inspector.removeKeyframe(
      composition: composition,
      layer: layer,
      path: path,
      time: time,
      clock: KeyClock.composition,
    );
    return null;
  });

  /// Moves the keyframe at [from] seconds of the composition to [to] seconds.
  Future<void> moveKeyframe(double from, double to) => _call(() async {
    await inspector.moveKeyframe(
      composition: composition,
      layer: layer,
      path: path,
      from: from,
      to: to,
      clock: KeyClock.composition,
    );
    return null;
  });

  /// Begins a drag of the keyframe at [from] seconds of the composition, or answers `null` while a
  /// finger holds one already.
  PropertyDrag<double>? beginKeyframeMove(double from) {
    if (!drag.isFree) return null;
    return _begun(
      inspector.beginKeyframeMove(
        composition: composition,
        layer: layer,
        path: path,
        from: from,
        clock: KeyClock.composition,
      ),
    );
  }

  PropertyDrag<T> _begun<T extends Object>(DocumentGesture<T> gesture) {
    _made++;
    _refusal = null;
    _warning = null;
    _unrestored = null;
    gesture.pending.addListener(_tell);
    _tell();
    final PropertyDrag<T> begun = PropertyDrag<T>._(this, gesture);
    drag._last = begun;
    return begun;
  }

  Future<void> _call(Future<String?> Function() call) async {
    final int mine = ++_made;
    _unrestored = null;
    String? warned;
    final String? refused = await refusalOf(() async => warned = await call());
    _said(mine, refused, warned);
  }

  /// Ends [ended] by [how], and lets go of it: another may have begun meanwhile, which stays.
  Future<void> _end(
    PropertyDrag<Object> ended,
    Future<void> Function() how,
  ) async {
    final int mine = _made;
    final String? refused = await refusalOf(how);
    ended._gesture.pending.removeListener(_tell);
    if (identical(_valueDrag, ended)) _valueDrag = null;
    _said(mine, refused, null);
  }

  /// Keeps what the engine said of the call that was the [mine]th, unless another was made since.
  void _said(int mine, String? refused, String? warned) {
    if (mine == _made) {
      _refusal = refused;
      _warning = warned;
    }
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

/// The one drag an inspector has at a time. The engine makes one step of a drag's calls only while
/// they follow each other, so two drags at once, of two fingers, would leave a step for each call.
final class OneDrag {
  PropertyDrag<Object>? _last;

  /// Whether no finger holds a drag.
  bool get isFree => !(_last?._isHeld ?? false);
}

/// One drag of a property's value or of one of its keyframes, which what the finger is on holds
/// until it ends, cancels or drops it. One that is never let go of keeps the document from reading
/// a big composition, and every property from being dragged.
final class PropertyDrag<T extends Object> {
  PropertyDrag._(this._calls, this._gesture);

  final PropertyCalls _calls;
  final DocumentGesture<T> _gesture;

  /// Whether a finger still makes the drag.
  bool _isHeld = true;

  /// What the drag asks for, until the property's slice holds what came of it, and `null` then.
  T? get value => _gesture.pending.value;

  /// Asks the drag for [value].
  void update(T value) => _gesture.update(value);

  /// Ends the drag with the last value it was asked for, and keeps what the engine refused it with.
  Future<void> end() => _letGo(_gesture.end);

  /// Takes back what the drag changed, as it was taken from the finger: by another app that came
  /// in front, or by the system. The gesture answers whether the document went back to what it
  /// was; when a call beside the drag had been made through the document its undo would take the
  /// wrong step, so the gesture takes nothing back, and the pane says the document may not be as
  /// it was.
  Future<void> cancel() => _letGo(() async {
    _calls._unrestored = await _gesture.cancel()
        ? null
        : 'The drag was cancelled, but the document may not be as it was.';
  });

  /// Ends the drag as it stands, for what the finger is on and is going away: no event of the
  /// finger would end it. What the engine took stays.
  ///
  /// Nothing is told before the next microtask: what goes away does so while the tree is built,
  /// when nothing else of it may be built again.
  void drop() => unawaited(
    _letGo(() async {
      await Future<void>.value();
      _gesture.dispose();
      await _gesture.end();
    }),
  );

  // A drag is let go of once: one whose finger was lifted ends by itself, whatever goes away after,
  // and a touch that is taken away is told of again as one that ended.
  Future<void> _letGo(Future<void> Function() how) async {
    if (!_isHeld) return;
    _isHeld = false;
    await _calls._end(this, how);
  }
}
