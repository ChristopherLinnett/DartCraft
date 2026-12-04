import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

/// A slice, as what shows it holds it: read from the making until [dispose], and asked for again
/// when it closes.
///
/// A slice that holds an id closes for good once a round does not find what it holds, and every
/// such slice does when the document may be another one, which a purge of the history and a save
/// at another path look like too: what it holds is there then, and only a slice asked for anew
/// reads it.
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

  /// Whether the slice held now was asked for in place of one that closed before it was read.
  bool _isReplacement = false;

  final ValueNotifier<CraftException?> _failure =
      ValueNotifier<CraftException?>(null);

  @override
  T? get value => _slice.value ?? _kept;

  /// Why the slice could not be read, or `null`. While it could not, [value] is what the engine
  /// answered before, and not what it holds now.
  ValueListenable<CraftException?> get failure => _failure;

  /// Whether what the slice holds is not there any more.
  bool get isGone => _slice.isClosed;

  /// Asks for the slice anew, and holds what the one before held until the new one is read.
  void askAgain() {
    _kept = value;
    _isReplacement = false;
    _leave();
    _follow();
    // One that something else listens to has been read already, and tells nobody of it again.
    if (_wasRead) {
      _kept = null;
      _tell();
    }
  }

  @override
  void dispose() {
    _leave();
    _failure.dispose();
    super.dispose();
  }

  void _follow() {
    _slice = _ask()..addListener(_changed);
    _slice.error.addListener(_tell);
    _wasRead = _slice.value != null;
    _failure.value = _slice.error.value;
  }

  void _leave() {
    _slice.removeListener(_changed);
    _slice.error.removeListener(_tell);
  }

  void _changed() {
    if (_slice.value != null) {
      _wasRead = true;
      _kept = null;
    } else if (_slice.isClosed) {
      _kept = null;
      // One asked for between a save or an open and the round after it closes before it was read,
      // since that round takes the document for another one: it is asked for once more, and the
      // next round reads that one. One that closes unread again names nothing. Asked for again it
      // would close at each read, and as each ask is a round, the rounds would never rest.
      if (_wasRead || !_isReplacement) {
        _isReplacement = !_wasRead;
        _leave();
        _follow();
      }
    }
    _tell();
  }

  void _tell() {
    _failure.value = _slice.error.value;
    notifyListeners();
  }
}
