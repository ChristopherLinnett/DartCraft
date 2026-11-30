import 'package:effects_dart/effects_dart.dart';

/// What the engine calls the steps an undo and a redo would take, read from the history it lists.
extension HistoryWords on HistoryState {
  /// What an undo takes back: the step the document is in, as the engine names it, or `null` in the
  /// first state, where there is nothing to take back.
  String? get undoName => canUndo ? currentStep.label : null;

  /// What a redo takes forward: the step that lies next ahead on the working line, as the engine
  /// names it, or `null` when none does.
  String? get redoName {
    for (final HistoryStep step in steps) {
      if (step.isFuture) return step.label;
    }
    return null;
  }
}
