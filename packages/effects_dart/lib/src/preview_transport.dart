// The one seam between this package and whatever makes a preview of an engine: the transport that runs
// natively can, and a stand-in of the tests that only carries requests cannot.

import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';

import 'effects_engine.dart';
import 'engine_transport.dart';

/// A transport whose engine can be previewed: the one that runs natively, and a document's way to it. A transport of an
/// app's own offers a preview by being this beside its [EngineTransport], and is otherwise refused by name
/// ([EffectsEngine.startPreview]).
abstract interface class PreviewingTransport {
  /// A preview of this transport's engine, asking [pixelSize] physical pixels, as [PreviewController.create] answers
  /// one. Fails with a [CraftException] alone, as every call of a transport does.
  Future<PreviewController> startPreview({required ui.Size pixelSize});
}

/// [transport] as the transport of an engine that can be previewed, or the typed refusal of one that cannot, written
/// once for everything that starts a preview.
PreviewingTransport previewingOf(EngineTransport transport) {
  if (transport case final PreviewingTransport previewing) {
    return previewing;
  }
  const String words =
      'the transport of this engine carries requests only and cannot be previewed';
  throw const UnsupportedException(words, message: words);
}
