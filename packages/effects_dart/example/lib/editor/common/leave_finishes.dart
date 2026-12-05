// The finishes a leave asks, in the one place they are kept. The session of the open project keeps
// one such list, and a pane whose fields can hold a draft of the person's keeps one of its own and
// hands its asking up to the session's place. One class both stand on: what one finish answers,
// how an asking runs the asking, and what it answers when they are done, is said here once.

import 'package:flutter/foundation.dart';

/// What one finish answers to the asking of a leave.
enum FinishAnswer {
  /// The part stands finished, and this asking of it had nothing to write.
  finished,

  /// The part stands finished now: its finish wrote what the part held.
  written,

  /// What the part holds is not finished. The leave stops where it stands, and the person with it,
  /// in the project where they can finish it.
  unfinished,
}

/// What an asking of the finishes answers when it is done: how the leave stands (`how`), and the
/// identity the asking that ended it stood under (`heldBy`), where it stood under one. The shell of
/// the workspace takes that identity for the part whose pane kept the person in the project, and
/// brings that pane to the front, where the person can see and finish what held the leave.
final class LeaveAnswer {
  /// That the leave stands as [how] says, kept — where it was kept — under the identity [heldBy].
  const LeaveAnswer(this.how, {this.heldBy});

  /// How the leave stands now that the asking is done.
  final FinishAnswer how;

  /// The identity the asking that ended the asking stood under, where an unfinished asking stood
  /// under one.
  final Object? heldBy;
}

/// The finishes a leave asks, gathered in one list.
///
/// A part that can hold something of the person's that is not finished yet — a field typed and not
/// written — adds its finish while it stands and takes it off as it goes, so nothing is ever asked
/// of a part that has gone. An asking and what it answers are [finishAll]'s.
final class LeaveFinishes {
  final List<_Asking> _asks = <_Asking>[];

  /// Keeps [finish] — a part finishing what it holds, answering how it stands when it is done —
  /// among the asking until the call it gives back is made and takes it off. Where the asking
  /// belongs to a whole part, it stands under the identity [part], and [finishAll] answers that
  /// identity when this asking is the one that ends the asking unfinished. Each ask knows whether
  /// it still stands, and is weighed for that just before it would be asked: one taken off while
  /// an earlier ask is being answered is answered nothing of, so a part that goes away in the
  /// middle of a run is never asked of a place it no longer stands in.
  VoidCallback add(Future<FinishAnswer> Function() finish, {Object? part}) {
    final _Asking ask = _Asking(finish, part);
    _asks.add(ask);
    return () {
      ask._stands = false;
      _asks.remove(ask);
    };
  }

  /// Asks every finish that stands, one after another, in the order they stand, and answers how
  /// the leave stands when they are all done.
  ///
  /// The first that answers `unfinished`, or ends in a failure, answers `unfinished` for the
  /// whole asking and names the identity that asking stood under: what could not be finished
  /// keeps the person in the project, where they can finish it. The asking ends with the pass it
  /// began on, and it can, because while it is on its way the workspace takes no typing and no
  /// tap at all: the shell holds the whole workspace out of the person's hands until the leave
  /// has ended or been refused, so nothing is typed beside an answer the asking has weighed and
  /// nothing arrives after its last one. An asking that wrote answers `written`, one that wrote
  /// nowhere answers `finished`.
  Future<LeaveAnswer> finishAll() async {
    var wrote = false;
    for (final _Asking ask in List<_Asking>.of(_asks)) {
      if (!ask._stands) {
        // its part went away while an earlier one was being asked
        continue;
      }
      final FinishAnswer answer;
      try {
        answer = await ask._finish();
      } on Object {
        // A finish that ends in a failure is one that could not finish: what it holds stays
        // where it is and the person stays where they can finish it.
        return LeaveAnswer(FinishAnswer.unfinished, heldBy: ask._held);
      }
      if (answer == FinishAnswer.unfinished) {
        return LeaveAnswer(FinishAnswer.unfinished, heldBy: ask._held);
      }
      wrote = wrote || answer == FinishAnswer.written;
    }
    return LeaveAnswer(wrote ? FinishAnswer.written : FinishAnswer.finished);
  }
}

/// One ask [LeaveFinishes] keeps, knowing all along whether it still stands there to be asked.
final class _Asking {
  _Asking(this._finish, this._held);

  final Future<FinishAnswer> Function() _finish;

  /// The identity this asking was added under, where it was added under one. See
  /// [LeaveFinishes.add] and [LeaveAnswer.heldBy].
  final Object? _held;

  /// Whether this ask still stands. The call [LeaveFinishes.add] gave back lifts it, and the
  /// asking skips whatever no longer stands wherever it would else have reached it.
  bool _stands = true;
}
