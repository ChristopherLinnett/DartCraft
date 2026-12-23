// The preview of a composition, typed over `dart_craft`'s preview controller: the source a preview of a
// composition is made from, and the two calls that draw it. The library makes no widget: the texture a
// controller answers is Flutter's own to show, and the app paints whatever goes behind it.

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'effects_engine.dart';
import 'generated/engine_methods.dart';
import 'generated/item_reference.dart';
import 'own_words.dart';
import 'request_fields.dart';
import 'state/composition_values.dart';

/// What a preview of the composition [comp] shows, named by its id or its name, or of the active composition when none
/// is named: the fields of the engine's `previewRequest`, without the time and the box the preview adds to each frame.
/// The source is the same for every time, so one source serves a `show` at any time and a `play`.
///
/// The engine reads the reference anew for each frame, so a source made with none follows the active composition, and
/// one whose reference names no composition (an item that is none, a composition that has gone) is the engine's own
/// [NotFoundException] of the `show`, or the error of the status a play under way ends with. The engine can give an id
/// out again once the project is replaced, and the frame is then of whichever composition holds it.
PreviewSource compositionSource([ItemReference? comp]) => PreviewSource(
  encodeJson(
    requestFields(<String, Object?>{PreviewRequestMethodKeys.comp: comp}),
  ),
);

/// The frame rate and the end a play of [composition] has, as [compositionPlay] answers them.
typedef CompositionPlay = ({double framesPerSecond, double? until});

/// What a play of [composition] asks of the preview: its frame rate, and, for a [loop] that names no [until],
/// the end its direction moves towards — the composition's duration when [rate] goes forwards, and 0 when it
/// goes backwards, where a backwards play that begins at 0 or below has nothing to wrap back from and [refusePlay]
/// refuses the pair outright.
@visibleForTesting
CompositionPlay compositionPlay(
  CompositionState composition, {
  required double? until,
  required double rate,
  required bool loop,
}) => (
  framesPerSecond: composition.frameRate,
  until: until ?? (loop ? (rate < 0 ? 0 : composition.duration) : null),
);

/// Refuses a play the caller's own numbers refuse, before anything of it is handed to a preview: what
/// [refusePlayNumbers] refuses of the times and the rate, and a [loop] that plays backwards and names no [until]
/// at a [from] of 0 or below, where the filled 0 leaves the play nothing to wrap back from. A route to a play
/// that reads or changes something before handing over asks this first, as `PlaybackController.seek` weighs its
/// seconds first, so that a play refused for its numbers leaves the play before it running.
void refusePlay({
  required double from,
  required double rate,
  required double? until,
  required bool loop,
}) {
  refusePlayNumbers(from: from, rate: rate, until: until);
  if (loop && rate < 0 && until == null && from <= 0) {
    throw argumentRefusal(
      'from is $from: a backwards loop that names no until wraps at 0, '
      'which a start at or below 0 leaves nothing to wrap back from',
    );
  }
}

/// The two calls that draw a composition into a preview's texture, for a controller an [EffectsEngine] answered: the
/// source they name is this engine's own, and another app's engine refuses it or reads it in a way of its own.
///
/// Every composition time is a `double` in seconds, never a `Duration`: a whole microsecond reads as the frame before
/// at the start of one frame in three at 24, 23.976, 29.97 and 60 frames a second. The composition holds no picture
/// before 0 and from its duration on, so a frame there is drawn, and is transparent.
extension CompositionPreviews on PreviewController {
  /// Draws the composition [comp], or the active one when none is named, at [seconds]: the frame is the engine's own
  /// request for it, fitted into the texture. Completes with what was drawn, or `null` when a newer request replaced
  /// it, as [PreviewController.show] does.
  Future<PreviewShown?> showComp({
    ItemReference? comp,
    required double seconds,
  }) => show(compositionSource(comp), seconds: seconds);

  /// Plays the composition [comp], or the active one when none is named, from [from] seconds, on the native side's own
  /// clock, as [PreviewController.play] does. [composition] is that composition's own figures, as the document's
  /// `settings` slice answers them: [PreviewPlayback.framesPerSecond] is its frame rate, so each time the pacer
  /// chooses is the start of a frame.
  ///
  /// This is where the end of a play is settled, and every route to a composition's play says so rather than saying
  /// it again. A [loop] wraps back to [from] at [until], or, when it names none, at the end its direction moves
  /// towards: the composition's duration when [rate] goes forwards, and 0 when it goes backwards — a backwards loop
  /// therefore begins after 0, or names its [until]. A play that is no loop fills no end: it goes on past the
  /// composition's until it is stopped, or stays at [until]. A play that is to stay on the composition's last frame
  /// names the time of that frame, one frame before the duration: at the duration itself the composition holds no
  /// picture.
  ///
  /// Throws an [InvalidParamsException], with nothing handed to the preview, for the numbers and the loop
  /// [refusePlay] refuses — which a route that reads the composition first asks before it reads, so that a refused
  /// play leaves the play before it running — and the [CraftException] the preview refuses the play with.
  Future<PreviewPlayback> playComp(
    CompositionState composition, {
    ItemReference? comp,
    double from = 0,
    double rate = 1,
    double? until,
    bool loop = false,
    bool reportShown = true,
  }) {
    refusePlay(from: from, rate: rate, until: until, loop: loop);
    final CompositionPlay filled = compositionPlay(
      composition,
      until: until,
      rate: rate,
      loop: loop,
    );
    return play(
      compositionSource(comp),
      from: from,
      framesPerSecond: filled.framesPerSecond,
      rate: rate,
      until: filled.until,
      loop: loop,
      reportShown: reportShown,
    );
  }
}
