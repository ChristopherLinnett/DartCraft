// The finishes a leave asks, in the one place they are kept. The session of the open project keeps
// one such list, and a pane whose fields can hold a draft of the person's keeps one of its own and
// hands its asking up to the session's place. One class both stand on: what one finish answers,
// how an asking runs the asking, and what it answers when they are done, is said here once.

import 'package:flutter/foundation.dart';

/// What one finish answers to the asking of a leave.
enum FinishAnswer {
  /// The part stands finished, and this asking of it had nothing to write.
  finished,

  /// The part stands finished now: its finish wrote what the part held. It is a moment the person
  /// had, right then, to leave something waiting somewhere else, which is why an asking that took
  /// a write asks the whole list again.
  written,

  /// What the part holds is not finished. The leave stops where it stands, and the person with it,
  /// in the project where they can finish it.
  unfinished,
}

/// The finishes a leave asks, gathered in one list.
///
/// A part that can hold something of the person's that is not finished yet — a field typed and not
/// written — adds its finish while it stands and takes it off as it goes, so nothing is ever asked
/// of a part that has gone. An asking and what it answers are [finishAll]'s.
final class LeaveFinishes {
  final List<_Asking> _asks = <_Asking>[];

  /// Keeps [finish] — a part finishing what it holds, answering how it stands when it is done —
  /// among the asking until the call it gives back is made and takes it off. Each ask knows
  /// whether it still stands, and is weighed for that just before it would be asked: one taken
  /// off while an earlier ask is being answered is answered nothing of, so a part that goes away
  /// in the middle of a run is never asked of a place it no longer stands in.
  VoidCallback add(Future<FinishAnswer> Function() finish) {
    final _Asking ask = _Asking(finish);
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
  /// whole asking: what could not be finished keeps the person in the project, where they can
  /// finish it. Otherwise the asking does not end with the pass it began on. A pass that wrote
  /// something is a run of moments the person had to leave something else waiting — an earlier
  /// field already answered finished that has taken typing since its asking — so after any pass
  /// that wrote, every finish still standing is asked again. The asking ends on a pass that wrote
  /// nothing, and answers `written` when some pass before wrote and `finished` when none did.
  Future<FinishAnswer> finishAll() async {
    var wroteSomewhere = false;
    while (true) {
      var wroteThisPass = false;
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
          return FinishAnswer.unfinished;
        }
        switch (answer) {
          case FinishAnswer.unfinished:
            return FinishAnswer.unfinished;
          case FinishAnswer.written:
            wroteThisPass = true;
          case FinishAnswer.finished:
            break;
        }
      }
      if (!wroteThisPass) {
        return wroteSomewhere ? FinishAnswer.written : FinishAnswer.finished;
      }
      wroteSomewhere = true;
    }
  }
}

/// One ask [LeaveFinishes] keeps, knowing all along whether it still stands there to be asked.
final class _Asking {
  _Asking(this._finish);

  final Future<FinishAnswer> Function() _finish;

  /// Whether this ask still stands. The call [LeaveFinishes.add] gave back lifts it, and the
  /// asking skips whatever no longer stands wherever it would else have reached it.
  bool _stands = true;
}
