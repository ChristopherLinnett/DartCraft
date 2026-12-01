import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/widgets.dart';

import '../common/edit_turn.dart';
import 'finger_drag.dart';
import 'layer_listenables.dart';
import 'playhead.dart';

/// How long a composition is and how many frames a second it has, which its rows are laid out by.
typedef Timebase = ({double duration, double frameRate});

/// What the pane of one composition's timeline, its ruler and its rows share, and the pane ends.
final class TimelineScope {
  /// The scope of [composition] in [document], which is changed as [edits] says. What the timeline
  /// has to say about itself is told to [report].
  TimelineScope({
    required this.document,
    required this.edits,
    required this.composition,
    required this.report,
  });

  /// The document the composition is in.
  final EffectsDocument document;

  /// The turn to change the project.
  final EditTurn edits;

  /// The composition's id.
  final int composition;

  /// Told a line about the timeline to show the person: what the engine refused one of its calls
  /// with, in the engine's words, or what the timeline could not do.
  final void Function(String line) report;

  /// What the layers are moved, trimmed, split and reordered through.
  late final TimelineController timeline = TimelineController(document);

  late final CompositionSlices _slices = document.composition(composition);

  /// The composition's own figures. Every slice of the composition closes with it.
  late final DocumentSlice<CompositionState> settings = _slices.settings;

  /// The slice of [layer] that its row is made of.
  DocumentSlice<LayerState> row(int layer) => _slices.layer(layer).row;

  /// What the rows are laid out by, or `null` until the composition has been read.
  late final Derived<CompositionState, Timebase?> timebase =
      Derived<CompositionState, Timebase?>(
        settings,
        (CompositionState? held) => held == null
            ? null
            : (duration: held.duration, frameRate: held.frameRate),
      );

  /// The order of the rows.
  late final LayerOrder order = LayerOrder(_slices.layers);

  /// The composition's playhead.
  late final Playhead playhead = Playhead(document, composition);

  /// What the ruler and the rows are scrolled along time by.
  final ScrollController across = ScrollController();

  /// Whether a finger is down that has the turn, on the ruler or on a bar.
  bool isFingerDown = false;

  /// The turn as the row that is lifted has it, or the one that was lifted last had it.
  EditHold? lift;

  /// The last drag of a layer there was.
  FingerDrag? drag;

  /// Tells that nothing was done, because what it was asked of is not what it was: what is pressed
  /// is shown until the next frame, and the document may have read another project before that.
  void reportStale() =>
      report('The project has changed meanwhile: nothing was done.');

  /// Makes [edit], a change of what [of] holds, which has the turn until it completes, and tells
  /// what the engine refuses it with, or why it was not made.
  Future<void> inTurn(
    DocumentSlice<Object> of,
    Future<void> Function() edit,
  ) async {
    if (of.isClosed) return reportStale();
    try {
      if (!await edits.run(edit)) {
        report('Another change is still being made.');
      }
    } on CraftException catch (failure) {
      report(failure.message);
    }
  }

  /// Makes [call], an edit [of] what that holds by one call, which has the turn until the document
  /// has read what came of it, and calls [onRead] as it has.
  Future<void> edit(
    DocumentSlice<Object> of,
    Future<Object?> Function() call, {
    VoidCallback? onRead,
  }) => inTurn(of, () async {
    try {
      await call();
    } finally {
      await document.refresh();
      onRead?.call();
    }
  });

  /// Ends what the timeline does and listens to.
  void dispose() {
    // The controller's end ends its gestures, and one whose finger has been lifted has its last
    // value to send yet. One whose finger is down ended with its row.
    unawaited(
      (drag?.lift() ?? Future<void>.value()).whenComplete(timeline.dispose),
    );
    timebase.dispose();
    order.dispose();
    playhead.dispose();
    across.dispose();
  }
}
