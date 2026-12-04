import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

/// What is said of an edit that was not made since another has the turn.
const String anotherEdit = 'Not changed: another change is still being made.';

/// The turn to change a project: an editor makes one edit at a time, whichever pane it is asked in.
///
/// The engine makes one undo step of a drag's calls only while no other change comes between them,
/// so an edit that began before the one before it had settled would cut that one's step in two, and
/// be asked over an order or a value that one is about to change. So a pane takes the turn as an
/// edit begins, a finger that comes down on what it can drag among them, and holds it until the
/// edit has settled: the engine has answered its last call and the document has read what came of
/// it, which is when a [DocumentGesture]'s `end` and `cancel` complete; or nothing came of it, as of
/// a finger that is lifted where it came down, or a widget that went away.
///
/// An edit that is asked for while the turn is taken is not made, and is not kept for later: what it
/// was asked over may not be what the project holds by then. [value] is what a pane shows that by.
///
/// The undo, the redo and the jump of the history part are edits of the project like these, and
/// they take the turn the same way: none of them is made beside an edit that has it, so no jump
/// runs between a reading and the change that was read for. Saving the project is such an edit
/// too: it takes the turn, so that what stands written is what the last edit made, once the
/// document has read it.
final class EditTurn extends ChangeNotifier implements ValueListenable<bool> {
  EditHold? _hold;
  bool _toTell = false;

  /// Whether the turn is free, so that an edit may begin. Its listeners are told of a change once
  /// the code that made it has run: a hold is given back as a widget goes away too, when nothing of
  /// the tree may be built again.
  @override
  bool get value => _hold == null;

  /// Takes the turn, or answers `null` while another edit has it.
  EditHold? take() {
    if (_hold != null) return null;
    _tell();
    return _hold = EditHold._(this);
  }

  /// Makes [edit], which holds the turn until it has completed, and answers whether it was made:
  /// `false` while another edit has the turn. Throws what [edit] does.
  Future<bool> run(Future<void> Function() edit) async {
    final EditHold? hold = take();
    if (hold == null) return false;
    try {
      await edit();
    } finally {
      hold.giveBack();
    }
    return true;
  }

  /// Completes once the turn is free: now, if it is, or when the edit holding it gives it back.
  /// Whoever waits on it waits for that edit's last write to have been answered and read too,
  /// since that is what an edit holds the turn for.
  Future<void> get free {
    if (value) return Future<void>.value();
    final Completer<void> freed = Completer<void>();
    late void Function() told;
    told = () {
      if (!value) return;
      removeListener(told);
      freed.complete();
    };
    addListener(told);
    return freed.future;
  }

  void _tell() {
    if (_toTell) return;
    _toTell = true;
    scheduleMicrotask(() {
      _toTell = false;
      notifyListeners();
    });
  }
}

/// The turn as one edit has it, until that edit gives it back.
final class EditHold {
  EditHold._(this._turn);

  final EditTurn _turn;

  /// Whether the edit still has the turn.
  bool get isHeld => identical(_turn._hold, this);

  /// Gives the turn back. An edit that has given it back already gives back no other's, so each of
  /// the ways an edit can end may ask for it.
  void giveBack() {
    if (!isHeld) return;
    _turn._hold = null;
    _turn._tell();
  }
}
