import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

/// A slice of one layer, as what shows it holds it: read from the making until [dispose], and
/// asked for again when it closes.
///
/// A slice that holds an id closes for good once a round does not find what it holds, and every
/// such slice does when the document may be another one, which a purge of the history looks like
/// too: the layer is there then, and only a slice asked for anew reads it.
final class HeldSlice<T extends Object> extends ChangeNotifier
    implements ValueListenable<T?> {
  /// The slice that [_ask] asks the document for.
  HeldSlice(this._ask) {
    _follow();
  }

  final DocumentSlice<T> Function() _ask;
  late DocumentSlice<T> _slice;

  /// What the slice before this one held, until this one is read.
  T? _kept;

  bool _wasRead = false;

  @override
  T? get value => _slice.value ?? _kept;

  /// Why the slice could not be read, or `null`.
  CraftException? get failure => _slice.error.value;

  /// Whether what the slice holds is not there any more.
  bool get isGone => _slice.isClosed;

  /// Asks for the slice anew, and holds what the one before held until the new one is read.
  void askAgain() {
    _kept = value;
    _leave();
    _follow();
    // One that something else listens to has been read already, and tells nobody of it again.
    if (_wasRead) {
      _kept = null;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _leave();
    super.dispose();
  }

  void _follow() {
    _slice = _ask()..addListener(_changed);
    _slice.error.addListener(notifyListeners);
    _wasRead = _slice.value != null;
  }

  void _leave() {
    _slice.removeListener(_changed);
    _slice.error.removeListener(notifyListeners);
  }

  void _changed() {
    if (_slice.value != null) {
      _wasRead = true;
      _kept = null;
    } else if (_slice.isClosed) {
      _kept = null;
      // One that closes before it was read names nothing. Asked for again it would close at each
      // read, and as each ask is a round, the rounds would never rest.
      if (_wasRead) {
        _leave();
        _follow();
      }
    }
    notifyListeners();
  }
}
