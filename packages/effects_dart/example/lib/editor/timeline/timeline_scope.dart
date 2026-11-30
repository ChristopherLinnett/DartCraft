import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/widgets.dart';

import 'layer_listenables.dart';
import 'playhead.dart';

/// How long a composition is and how many frames a second it has, which its rows are laid out by.
typedef Timebase = ({double duration, double frameRate});

/// What the pane of one composition's timeline, its ruler and its rows share, and the pane ends.
final class TimelineScope {
  /// The scope of [composition] in [document]. What the timeline has to say about itself is told
  /// to [report].
  TimelineScope({
    required this.document,
    required this.composition,
    required this.report,
  });

  /// The document the composition is in.
  final EffectsDocument document;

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
  late final Playhead playhead = Playhead(
    document,
    composition,
    (CraftException failure) => report(failure.message),
  );

  /// What the ruler and the rows are scrolled along time by.
  final ScrollController across = ScrollController();

  DocumentGesture<double>? _drag;

  /// Takes [drag] for the drag of a layer that goes on, when [isFree] says that none does.
  void begin(DocumentGesture<double> drag) => _drag = drag;

  /// Whether a finger drags a layer, so that another drags none: the engine makes one undo step of
  /// the calls of a drag that follow each other, and each call of two drags at once would be a
  /// step of its own.
  bool get isDragging => _drag?.isLive ?? false;

  /// Whether the last drag of a layer has ended, so that the layers are what the slices say.
  bool get isFree => _drag?.hasEnded ?? true;

  /// Makes [call], and tells what the engine refuses it with.
  Future<void> run(Future<Object?> Function() call) async {
    try {
      await call();
    } on CraftException catch (failure) {
      report(failure.message);
    }
  }

  /// Ends what the timeline does and listens to.
  void dispose() {
    final DocumentGesture<double>? drag = _drag;
    if (drag == null || drag.isLive || drag.hasEnded) {
      timeline.dispose();
    } else {
      // The finger has been lifted, and what it did is the layer's: the drag sends its last value,
      // and the controller, whose end would end it before it has, ends after it.
      unawaited(run(drag.end).whenComplete(timeline.dispose));
    }
    timebase.dispose();
    order.dispose();
    playhead.dispose();
    across.dispose();
  }
}
