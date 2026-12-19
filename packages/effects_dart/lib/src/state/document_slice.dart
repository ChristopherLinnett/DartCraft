// One slice of the document's state, as an app listens to it, and as the document keeps it.

import 'dart:async';

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart';

/// One slice of a document's state: a value an app listens to, which the document keeps as the
/// engine last answered it.
///
/// ```dart
/// final DocumentSlice<ProjectState> project = document.project;
/// project.addListener(() => print(project.value?.dirty));
/// ```
///
/// **It is read while it is listened to.** The first listener starts the slice's read, every round
/// the document runs reads it again, and when the last listener has left no round reads it any
/// more. [value] is `null` until the first read has been answered, but for the jobs, which hold
/// an export as soon as the document knows of it, and a slice no round reads any more holds
/// nothing, rather than what it last read.
///
/// **Its listeners are called only when its value changed.** A value is immutable and has value
/// equality: after a round, [value] is another object only when it holds something else.
///
/// **A slice that holds an id can close.** The slices a document hands out for one composition,
/// one layer or one property hold its id, and an id names an object only as the last round read
/// it: the engine gives an id out again after an undo, in a new project and in an opened one,
/// though not after a deletion, and tells a replaced project by the identity it answers with every
/// read of the state. So such a slice is closed, for good, as soon as a round does not
/// find what it holds, or does not read it because nobody listens to it any more: [isClosed]
/// turns `true`, [value] turns `null`, and its listeners are called once more, which is how they
/// are told. A closed slice is never read again, also when a later round lists its id again.
/// Take what replaces it from the slice that lists it — a composition's id from `compositions`,
/// a layer's from its composition's `layers`, a property's path from its layer's `properties` —
/// and ask the document for the slice of that id.
///
/// **A read that fails keeps the last value.** [error] holds what the slice's last read failed
/// with, and the next round reads again.
abstract interface class DocumentSlice<T extends Object>
    implements ValueListenable<T?> {
  /// What the slice's last read failed with, or `null` when it was answered: the transport's own
  /// failure, the engine's when its read answered that it failed, or an `InternalErrorException`
  /// naming the read and the field of a reply that is not as expected. [value] stays what the last
  /// good read answered.
  ///
  /// Listening to it starts no read: the slice is read while its value is listened to.
  ValueListenable<CraftException?> get error;

  /// Whether the slice is closed: whether a round did not find what it holds any more, or did not
  /// read it. A slice that holds no id never closes.
  bool get isClosed;
}

/// A slice as the document keeps it: a value it sets and listeners it tells, when it chooses to.
final class StateSlice<T extends Object> extends ChangeNotifier
    implements DocumentSlice<T> {
  /// A slice that calls [_onUnreadListened] when it gains a listener while it had none and holds
  /// no value yet: when its read has to start.
  StateSlice(this._onUnreadListened);

  final void Function() _onUnreadListened;

  final ValueNotifier<CraftException?> _error = ValueNotifier<CraftException?>(
    null,
  );

  T? _value;

  bool _closed = false;

  @override
  T? get value => _value;

  @override
  ValueListenable<CraftException?> get error => _error;

  @override
  bool get isClosed => _closed;

  /// Whether anyone listens to the slice's value.
  bool get isListened => hasListeners;

  @override
  void addListener(VoidCallback listener) {
    final bool first = !hasListeners;
    super.addListener(listener);
    // A slice that already holds a value holds what the last round read, and every later round
    // reads it for this listener too: only a slice with nothing to show needs a round of its own.
    if (first && !_closed && _value == null) {
      _onUnreadListened();
    }
  }

  /// Takes [value] as the slice's value, and answers whether that changed it. The listeners are
  /// not told: [announce] does that, once everything a round read is in place.
  bool take(T? value) {
    if (_closed || value == _value) {
      return false;
    }
    _value = value;
    return true;
  }

  /// Closes the slice, and answers whether it was open.
  bool close() {
    if (_closed) {
      return false;
    }
    _closed = true;
    _value = null;
    return true;
  }

  /// Takes [failure] as what the slice's last read failed with, `null` for a read that was
  /// answered, and tells whoever listens to that.
  void fail(CraftException? failure) =>
      tellListeners(() => _error.value = failure);

  /// Tells the listeners that the value changed, or that the slice closed.
  void announce() => tellListeners(notifyListeners);
}

/// Runs [tell], which calls listeners of the document's state. What a listener throws is the app's
/// own failure, and where no binding reports it the notifier throws it on: it is handed to the zone
/// as the uncaught error it is, so that the round that tells goes on to tell everyone else and to
/// end as it would have.
void tellListeners(void Function() tell) {
  try {
    tell();
  } on Object catch (error, stack) {
    Zone.current.handleUncaughtError(error, stack);
  }
}
