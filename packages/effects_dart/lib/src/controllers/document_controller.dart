// What every controller of a document is: the document it calls, the frames its gestures are
// paced by, the gestures it has made that are not over, and how it names a composition.

import 'package:flutter/foundation.dart';

import '../effects_engine.dart';
import '../state/effects_document.dart';
import 'document_gesture.dart';
import 'frame_pacer.dart';

/// A controller of a document: the calls an editor's view makes, and the gestures it runs, over
/// one [EffectsDocument].
///
/// A controller holds no UI and is no widget. It turns what a view is told (a drop, a drag, a
/// value typed) into calls of the document's engine, and the document's slices then say what the
/// engine holds. What a call answers is what the engine answered, and what it is refused with is
/// the engine's typed error, thrown from the call's future. An export alone answers its end as a
/// value that holds the error it failed with.
///
/// `TimelineController`, `InspectorController`, `ExportController` and `PlaybackController` are the
/// four this package gives. A controller of an app's own extends this class and makes its gestures
/// with [beginGesture], so that they end with it.
abstract base class DocumentController {
  /// A controller of [document], whose gestures are paced by [frames]: Flutter's scheduler
  /// unless a test, or an app that paces its own, gives another.
  DocumentController(this.document, {this._frames = FramePacer.scheduler});

  /// The document the controller calls.
  final EffectsDocument document;

  final FramePacer _frames;

  /// What paces whatever the controller does frame by frame, its gestures among it.
  @protected
  FramePacer get frames => _frames;

  /// The gestures made that have not ended.
  final Set<DocumentGesture<Object>> _open = <DocumentGesture<Object>>{};

  bool _disposed = false;

  /// The engine every call of the controller goes through: the document's own, so the document
  /// reads again after each.
  @protected
  EffectsEngine get engine => document.engine;

  /// The key that names the composition a command acts in ([EffectsEngine.compositionKey]), and its
  /// value: what a call, or a typed step of the engine's batch, passes as its `extra` where its
  /// typed parameters take no `comp`.
  ///
  /// A call whose typed parameters take `comp` is given the composition there, as an
  /// `ItemReference`, and never through this. A command the parent's model marks as acting in the
  /// active composition whatever `comp` names is given it neither way.
  ///
  /// What a command does with the key is the command's own: most act in that composition, and a
  /// few read the active composition's playhead or its selected keyframes whatever the key says,
  /// which is why a controller opens the composition first for those.
  @protected
  Map<String, Object?> inComposition(int composition) => <String, Object?>{
    EffectsEngine.compositionKey: composition,
  };

  /// Begins a gesture of this controller over its document, paced by its frames: see
  /// [DocumentGesture.new] for [send], [from] and [fit]. The gesture ends with the controller: a
  /// controller that is disposed of disposes of it, and one begun after that is born ended.
  @protected
  DocumentGesture<T> beginGesture<T extends Object>({
    required Future<String?> Function(T value) send,
    T? from,
    T Function(T value)? fit,
  }) => beginGestureOf<T>(this, send: send, from: from, fit: fit);

  /// Whether [dispose] has ended the controller.
  @protected
  bool get isDisposed => _disposed;

  /// Ends the controller: every gesture of it that has not ended is disposed of, which ends its
  /// burst, and a gesture begun afterwards is born ended. The calls that are no gesture still
  /// reach the engine: this class holds nothing else open, and a controller that does, as an
  /// `ExportController` holds the export it follows, lets go of it in a `dispose` of its own.
  @mustCallSuper
  void dispose() {
    _disposed = true;
    for (final DocumentGesture<Object> gesture in _open.toList()) {
      gesture.dispose();
    }
    _open.clear();
  }
}

/// Begins a gesture of [controller] as [DocumentController.beginGesture] says, given [held] too:
/// see [DocumentGesture.new] for it and the rest. It is the one place that method and the
/// package's own drags begin a gesture, and the package does not export it, so a drag that reads
/// what the engine holds adds no parameter to the method a controller of an app's own overrides.
DocumentGesture<T> beginGestureOf<T extends Object>(
  DocumentController controller, {
  required Future<String?> Function(T value) send,
  T? from,
  T Function(T value)? fit,
  Future<T> Function()? held,
}) {
  controller._open.removeWhere(
    (DocumentGesture<Object> gesture) => gesture.hasEnded,
  );
  final DocumentGesture<T> gesture = DocumentGesture<T>(
    controller.document,
    send: send,
    frames: controller._frames,
    from: from,
    fit: fit,
    held: held,
  );
  if (controller._disposed) {
    gesture.dispose();
  } else {
    controller._open.add(gesture);
  }
  return gesture;
}
