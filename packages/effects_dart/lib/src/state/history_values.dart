// What the undo history holds, as the document's `history` slice gives it: the states the engine
// lists, which one the document is in, and what an undo and a redo can do.

import 'package:flutter/foundation.dart';

/// One state of the undo history: what the step that made it is called, and where it stands.
@immutable
final class HistoryStep {
  /// The state called [label].
  const HistoryStep({
    required this.label,
    required this.depth,
    required this.isCurrent,
    required this.isFuture,
  });

  /// What the step that made the state is called, in the engine's words: `Original` for the first
  /// state.
  final String label;

  /// 0 for a state on the working line, and more for a state on a branch that an edit after an undo
  /// left behind.
  final int depth;

  /// Whether the document is in this state.
  final bool isCurrent;

  /// Whether a redo reaches this state: it lies ahead of the current one on the working line.
  final bool isFuture;

  @override
  bool operator ==(Object other) =>
      other is HistoryStep &&
      other.label == label &&
      other.depth == depth &&
      other.isCurrent == isCurrent &&
      other.isFuture == isFuture;

  @override
  int get hashCode => Object.hash(label, depth, isCurrent, isFuture);

  @override
  String toString() =>
      'HistoryStep($label${isCurrent ? ', current' : ''}'
      '${isFuture ? ', future' : ''}${depth == 0 ? '' : ', depth: $depth'})';
}

/// The undo history as the engine last listed it.
///
/// The value is whole and new each round: nothing in it is an address to hold on to. The engine's
/// list is capped, and a state's index and id are given again once the state that held them is gone,
/// so a [HistoryStep] is a place in this value and in no other: ask a later value where the
/// document stands.
@immutable
final class HistoryState {
  /// The history of [steps], in which the document is in the step at [current].
  const HistoryState({
    required this.steps,
    required this.current,
    required this.branches,
  });

  /// Every state the engine lists, the first one first: those on the working line in order, and
  /// the branches' states after them.
  final List<HistoryStep> steps;

  /// The index, in [steps], of the state the document is in.
  final int current;

  /// How many branches the history keeps: edits made after an undo keep the undone states as one.
  final int branches;

  /// The state the document is in.
  HistoryStep get currentStep => steps[current];

  /// Whether an undo can take a step back: the document is not in the first state.
  bool get canUndo => current > 0;

  /// Whether a redo can take a step forward: a state lies ahead of the current one.
  bool get canRedo => steps.any((HistoryStep step) => step.isFuture);

  @override
  bool operator ==(Object other) =>
      other is HistoryState &&
      other.current == current &&
      other.branches == branches &&
      listEquals(other.steps, steps);

  @override
  int get hashCode => Object.hash(current, branches, Object.hashAll(steps));

  @override
  String toString() =>
      'HistoryState(${steps.length} states, current: $current, '
      'canUndo: $canUndo, canRedo: $canRedo)';
}
