// The seam whatever holds something open for a document is told of it through. It lives in a
// library the package does not export.

import 'package:flutter/foundation.dart';

import 'document_core.dart';
import 'document_reads.dart';
import 'effects_document.dart';
import 'reply_parsers.dart';

/// What the libraries of this package that hold something open for a document are told of it.
///
/// A gesture holds a burst open and asks for frames while it lives, shows its own value until the
/// slices are the truth again, and takes its own step back when it is cancelled; a play is made of a
/// composition as the engine holds it when it is asked. Nothing of the document's public face says
/// that the document has ended under a gesture, when every slice has been read, where the history
/// stands, which calls were made beside its own, or what the engine holds of a composition now.
abstract final class DocumentLife {
  /// Whether [document] has ended, by its dispose or by a shut down asked of its engine, whether
  /// or not the engine has answered yet: `false` until it has, and `true` for good from then on,
  /// with its listeners told once.
  static ValueListenable<bool> hasEnded(EffectsDocument document) =>
      DocumentCore.of(document).hasEnded;

  /// Completes when a round of [document] that ends from now on has read every slice that is
  /// listened to, or when [document] ends.
  static Future<void> everythingRead(EffectsDocument document) =>
      DocumentCore.of(document).everythingRead();

  /// Where [document]'s history stands, read alone: a read that asks for no round.
  ///
  /// Throws a `CraftException` when the read fails.
  static Future<HistoryAnswer> history(EffectsDocument document) =>
      DocumentCore.of(document).readAlone(const ReadHistory());

  /// What the engine behind [document] holds of the composition [composition], or of the active one
  /// when it is `null`, read alone: a read that asks for no round.
  ///
  /// Throws a `CraftException` when the read fails, the engine's own when there is none.
  static Future<CompositionAnswer> composition(
    EffectsDocument document,
    int? composition,
  ) => DocumentCore.of(document).readAlone(ReadComposition(composition));

  /// How many calls that can change [document] were handed on through its engine so far, counted
  /// as each is handed on: two readings tell how many were made in between.
  static int changesMade(EffectsDocument document) =>
      DocumentCore.of(document).door.changesMade;

  /// Whether [document] owes a round of reads: one is reading now, or waits to start behind
  /// it. A change that was answered has asked for its round before its answer was told, so
  /// what is owed here is all that answered changes have not reached the slices with yet; a
  /// change made and not answered has asked for no round, and owes none here until it is.
  static bool roundsMade(EffectsDocument document) =>
      DocumentCore.of(document).roundsMade;
}
