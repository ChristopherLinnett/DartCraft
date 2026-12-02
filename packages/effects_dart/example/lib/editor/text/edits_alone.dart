// Whether edits alone can have made one reading of the document's history of another, which is what
// the card of an opened template stands on.
//
// The engine names a template's instance by ids, and gives those ids out again once the project is
// taken back past the open or another takes its place (the docs of `TemplateInstance`). Along the
// edits made after an open it gives none of them twice. So a card is good while nothing but edits
// lies between its open and now, and the history is the one answer of the engine that says so.
//
// What no read can tell, and nothing here claims: one history from another that reads the same. A
// jump to a branch whose steps are called what this line's are, another project at the same path
// with the same steps, and whatever lies between two readings that edits could have made of one
// another, are each taken for edits. So is what another part asks of the engine after the reading a
// call was weighed by and before the call. An instance has no identity to be told by there.

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

/// Whether [now] is what edits alone, or nothing, can have made of [before].
///
/// An edit adds a step after the one the document is in. What lay ahead of it becomes a branch, and
/// every other branch stays as it is. Where the engine holds as many steps as it keeps, the oldest
/// goes for it, and the step after that one takes its name. An undo, a jump and another project each
/// leave something else: a step ahead, a branch more or another, or a line that does not begin as
/// this one did. A branch that goes with the step it grew from is taken for one of these, since the
/// reading does not say why it went.
bool editsAloneMade(HistoryState now, {required HistoryState before}) {
  if (now == before) return true;
  if (now.canRedo) return false;
  // Which of the branches is the one that lay ahead, the reading does not say, nor an edit from the
  // redo of all that did.
  if (!before.canRedo && !listEquals(_branchesOf(now), _branchesOf(before))) {
    return false;
  }
  final List<String> was = _lineOf(before);
  final List<String> line = _lineOf(now);
  if (line.length < was.length) return false;
  for (int dropped = 0; dropped == 0 || dropped < was.length; dropped++) {
    final List<String> kept = was.sublist(dropped);
    if (listEquals(line.sublist(0, kept.length), kept)) return true;
  }
  return false;
}

/// What the steps of [history] are called, from the one that made its second state to the one that
/// made the state the document is in: the first state has no step, whatever made it.
List<String> _lineOf(HistoryState history) => <String>[
  for (final HistoryStep step
      in history.steps.take(history.current + 1).skip(1))
    step.label,
];

/// The states of [history] after the one the document is in, which with none ahead are those of its
/// branches.
List<HistoryStep> _branchesOf(HistoryState history) =>
    history.steps.sublist(history.current + 1);
