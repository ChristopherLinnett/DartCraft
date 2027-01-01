// Playing, pausing, seeking and scrubbing a composition through a preview: one playhead an app can
// paint, and what begins and ends a play.

import 'dart:async';
import 'dart:developer' show Timeline;

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart';

import '../composition_preview.dart';
import '../generated/item_reference.dart';
import '../own_words.dart';
import '../state/composition_values.dart';
import '../state/document_life.dart';
import '../state/document_slice.dart' show DocumentSlice, tellListeners;
import '../state/effects_document.dart';
import '../state/reply_parsers.dart';
import 'document_controller.dart';

/// Plays a composition into a [PreviewController]'s texture, and gives the playhead an app paints.
///
/// ```dart
/// final PlaybackController playback = PlaybackController(document, preview, composition: 4);
/// await playback.play(from: 1, until: 3, loop: true);
/// await playback.pause();
/// await playback.seek(2.5);
/// ```
///
/// It holds no UI and is no widget: [playhead] and [isPlaying] are what a view listens to, and the
/// calls are what it makes. It never moves the document's own playhead.
///
/// **It does one thing at a time, and the newest call says what.** Each [play], [seek], [scrub] and
/// [pause] takes the place of what the controller was doing, as it is called: a play that runs, or
/// whose start is still on its way, is stopped on the preview before anything else is asked of it.
/// That play alone: the controller never stops one it did not start. What an earlier call is answered
/// after that changes nothing. A [pause] where nothing plays takes no place: it changes nothing at all.
///
/// **The playhead is a composition time in seconds.** While a play runs it is the play's own clock,
/// [PreviewPlayback.timeAt], read on each of the controller's frames; a [pause] leaves it at the
/// frame the preview last drew; a [seek] puts it at the time it asks for, at once. It is never moved
/// by the frames the preview reports.
///
/// **A play ends,** once, and none begins again by itself:
///
/// - by a later call, or by [dispose];
/// - where its clock comes to stand, at its `until` when it does not loop: the playhead stands there,
///   and the preview shows the frame there. A play backwards that names none stands at 0, and one at
///   a rate of 0 where it begins;
/// - when the preview plays it no more, for any reason [PreviewHandle.playback] gives: a frame of it
///   that could not be drawn, a trip off the screen, the end of the engine or of the preview, or a
///   stop or another play asked of the preview itself;
/// - when the composition's frame rate or duration changes, or its `settings` slice closes, as it
///   does once the composition is gone or another project is open ([DocumentSlice] says when).
///
/// [isPlaying] is `false` from then on, and but for a [pause] and a [seek] the playhead stays where
/// the play had brought it.
///
/// **An export of the same engine ends no play.** The play and its playhead go on, and the preview
/// keeps its last picture until the export has ended, then draws the frame the play has come to. A
/// [seek] moves the playhead at once, and the preview draws the newest one's frame after the export
/// and answers it then; each before it is answered `null` as the next is asked. So a bar dragged
/// meanwhile needs nothing of its own, and the preview shows where it was left. A [play] reads the
/// composition first, and is answered after the export too. A [pause] is answered during the
/// export, but where a frame of the play waits the export out, as [PreviewController] says.
///
/// **The preview is the app's.** The controller plays and stops it and leaves its end to the app. A
/// play the app or another controller starts on the same preview ends the one here, and is not
/// followed here itself.
final class PlaybackController extends DocumentController {
  /// A playback controller over [document], drawing into [preview], a preview of that document's
  /// engine, whose playhead moves on [frames].
  ///
  /// [composition] is the id of the composition every call is of, as the document's `compositions`
  /// slice lists it; left out, it is the active one. [micros] is the clock a play's times are read
  /// at, which must be the one a [PreviewPlayback] counts on: left out, it is Dart's `Timeline.now`,
  /// and a test that answers the preview itself gives its own.
  PlaybackController(
    super.document,
    this.preview, {
    this.composition,
    super.frames,
    int Function()? micros,
  }) : _micros = micros ?? _timelineNow {
    preview.handle.playback.addListener(_onPlayback);
  }

  static int _timelineNow() => Timeline.now;

  /// The preview the composition is played into.
  final PreviewController preview;

  /// The id of the composition every call is of, or `null` for the active one: a [play] is of the
  /// one that is active as it is asked, to its end, and a [seek] of the one that is active as its
  /// frame is drawn.
  final int? composition;

  final int Function() _micros;

  final ValueNotifier<double> _playhead = ValueNotifier<double>(0);
  final ValueNotifier<bool> _isPlaying = ValueNotifier<bool>(false);

  /// The one thing the controller is doing. Whatever is answered, told or paced names the one it is
  /// for, and changes nothing when that is not this one any more.
  _Doing _doing = _Rest();

  /// The composition time the controller stands at, in seconds, as the class says: 0 until a call
  /// moves it.
  ValueListenable<double> get playhead => _playhead;

  /// Whether a play is running: `true` from the answer of its [play] until it ends, as the class
  /// says it does.
  ValueListenable<bool> get isPlaying => _isPlaying;

  /// Plays the composition on the preview's own clock, as [CompositionPreviews.playComp] does: from [from] seconds,
  /// [rate] times as fast as its own time, backwards when that is below 0, to [until] or its filled end, wrapping
  /// back to [from] when it [loop]s — [CompositionPreviews.playComp] is where the filling of an end, and every rule
  /// that goes with it, stands. An app that keeps to the work area gives the `start` and the `end` of the composition's `workArea`
  /// slice as [from] and [until]. [reportShown] `false` has the preview report no frame of the play, which the
  /// playhead does not need.
  ///
  /// Completes when [from] is in the texture, with the play's clock. The composition's figures are
  /// read from the engine as the play is asked, with no round of the document's. While the play runs
  /// the document reads the composition's `settings` in each round, as it does for any listener.
  ///
  /// Throws a [CancelledException] when the play was called off before it was answered, by a later call or by a change
  /// of the composition; an [InvalidParamsException] after [dispose], and a refusal of the caller's own
  /// numbers that [CompositionPreviews.playComp] shares — refused here, before the call takes anything up, so a
  /// play refused for them
  /// leaves the play before it running; and the [CraftException] the composition's read or the preview refuses it
  /// with, as [PreviewController.play] does: a [GpuException] with its reason where the GPU refused the first frame,
  /// except an iOS preview's own first, which the `frame` feed then draws ([PreviewHandle.feed]), and an
  /// [InternalErrorException] where the preview or the engine went before that frame was drawn. A refusal that
  /// comes after this one hands anything over leaves nothing of the controller's playing, the play before it included.
  Future<PreviewPlayback> play({
    double from = 0,
    double rate = 1,
    double? until,
    bool loop = false,
    bool reportShown = true,
  }) async {
    _refuseDisposed('play');
    // From the caller's numbers alone, before anything is handed over — as a seek weighs its seconds before it
    // changes anything — so that a play refused for its own numbers stops nothing that runs.
    refusePlay(from: from, rate: rate, until: until, loop: loop);
    final _Play play = _Play();
    _callOff(play);
    _tell();
    final PreviewPlayback playback;
    try {
      final CompositionAnswer found = await DocumentLife.composition(
        document,
        composition,
      );
      _requireCurrent(play);
      play.following = _Following(document, found, _end);
      // Named by its id, so that the clock and every picture are of the one composition, whichever
      // one is active by the time a picture is drawn.
      playback = await (play.asked = preview.playComp(
        found.settings,
        comp: ItemReference.number(found.id),
        from: from,
        rate: rate,
        until: until,
        loop: loop,
        reportShown: reportShown,
      ));
    } on Object {
      _requireCurrent(play);
      _isOver();
      rethrow;
    }
    _requireCurrent(play);
    play.playback = playback;
    // The preview can play another by the time this start is read, which is no change to hear of any more: a listener
    // is told of a play only while it is the preview's.
    _onPlayback();
    _advance(play, playback);
    return playback;
  }

  /// Stops the play and answers the frame the preview last drew, where the playhead then stands when
  /// it is one of the play's: a play whose start is on its way is called off, and may have drawn none.
  ///
  /// Where nothing plays this changes nothing, and answers what the preview last drew, or `null`
  /// when it has drawn nothing.
  ///
  /// Throws a [CraftException] when the preview cannot be asked, and an [InvalidParamsException]
  /// after [dispose]. The playhead stays where it was then.
  Future<PreviewShown?> pause() async {
    _refuseDisposed('pause');
    final _Doing before = _doing;
    if (before is! _Play) {
      return preview.currentShown();
    }
    final _Rest rest = _Rest();
    final PreviewPlay? asked = _turnTo(rest);
    final Future<PreviewShown?>? stopping = asked?.stop();
    _tell();
    final PreviewShown? shown = await (stopping ?? preview.currentShown());
    // Where nothing of the play was drawn the texture shows another's frame, such as that of a seek before it.
    if (identical(_doing, rest) &&
        shown != null &&
        identical(shown.source, asked?.source)) {
      _tell(at: shown.seconds);
    }
    return shown;
  }

  /// Draws the composition at [seconds], where the playhead stands from now on, and ends the play if
  /// there is one. Completes with what was drawn, or `null` when a newer request replaced it before
  /// it was, as [PreviewController.show] does.
  ///
  /// Throws an [InvalidParamsException] for [seconds] that is no finite number, with nothing
  /// changed, and after [dispose]; and the [CraftException] the engine refuses the frame with.
  Future<PreviewShown?> seek(double seconds) async {
    _refuseDisposed('seek');
    if (!seconds.isFinite) {
      throw argumentRefusal(
        'PlaybackController.seek takes a finite number of seconds, not $seconds',
      );
    }
    _callOff(_Rest());
    final int? composition = this.composition;
    // Asked before anyone is told of it: a listener's own seek is the newer one, and is to reach
    // the preview after it.
    final Future<PreviewShown?> shown = preview.showComp(
      comp: composition == null ? null : ItemReference.number(composition),
      seconds: seconds,
    );
    _tell(at: seconds);
    return shown;
  }

  /// [seek], as a drag makes it on each of its events: each is asked of the preview at once, and the
  /// preview draws the newest, so a frame that cannot be drawn in time is dropped there and none
  /// waits behind another.
  Future<PreviewShown?> scrub(double seconds) => seek(seconds);

  /// Ends the controller, and its play, which is stopped on the preview: the playhead stays where it
  /// is, and a later call is refused.
  @override
  void dispose() {
    preview.handle.playback.removeListener(_onPlayback);
    super.dispose();
    _end();
  }

  void _refuseDisposed(String call) {
    if (isDisposed) {
      throw argumentRefusal(
        'PlaybackController.$call was called after dispose',
      );
    }
  }

  void _requireCurrent(_Play play) {
    if (!identical(_doing, play)) {
      throw const CancelledException(
        message:
            'PlaybackController.play was called off before it was answered',
      );
    }
  }

  /// Puts [next] in the place of what the controller was doing, which lets go of everything it held. Answers the play
  /// the preview was asked for, when it was one: whoever ends it stops that one, by its own stop.
  PreviewPlay? _turnTo(_Doing next) {
    final _Doing before = _doing;
    _doing = next;
    if (before is! _Play) {
      return null;
    }
    before.letGo();
    return before.asked;
  }

  /// As [_turnTo], with that play stopped, for whoever waits for no answer of the stop.
  void _callOff(_Doing next) {
    // A preview that cannot be asked to stop has ended, and its plays with it.
    unawaited(
      _turnTo(next)?.stop().catchError(
        (Object _) => null,
        test: (Object failure) => failure is CraftException,
      ),
    );
  }

  /// Ends the play, which the preview may play still.
  void _end() {
    _callOff(_Rest());
    _tell();
  }

  /// Takes in that the preview plays the play no more, or never did: there is nothing of it to stop.
  void _isOver() {
    _turnTo(_Rest());
    _tell();
  }

  /// Ends the play once the preview plays it no more. The preview's status is not read for it: that says where the
  /// preview stands, which another request's refusal changes too. A play whose start is on its way is ended by its
  /// answer.
  void _onPlayback() {
    final _Doing doing = _doing;
    if (doing is _Play &&
        doing.playback != null &&
        !identical(preview.handle.playback.value, doing.playback)) {
      _isOver();
    }
  }

  /// Brings the playhead to where [play] is on its clock, and asks for the frame that does so next,
  /// unless the clock has come to stand.
  void _advance(_Play play, PreviewPlayback playback) {
    if (!identical(_doing, play)) {
      return;
    }
    final int micros = _micros();
    if (playback.standsFrom(micros)) {
      play.stand();
    } else {
      play.runTo(frames.nextFrame(() => _advance(play, playback)));
    }
    _tell(at: playback.timeAt(micros));
  }

  /// Tells whoever listens where the controller stands, with the playhead at [at] when it moved.
  /// Called last, once everything is as it is told: a listener may make the next call.
  void _tell({double? at}) {
    if (at != null) {
      tellListeners(() => _playhead.value = at);
    }
    tellListeners(
      () => _isPlaying.value = switch (_doing) {
        _Play(:final bool isRunning) => isRunning,
        _Rest() => false,
      },
    );
  }
}

/// What a [PlaybackController] is doing.
sealed class _Doing {}

/// No play: the playhead stands. Each call that brings the controller to rest makes one of its own,
/// by which a pause's answer knows whether another call was made since.
final class _Rest extends _Doing {}

/// A play, from its ask to its end. The preview is asked for it once its composition's figures are
/// read, it runs from the preview's answer on, and may come to stand at its end.
final class _Play extends _Doing {
  /// The play as the preview was asked for it, or `null` before.
  PreviewPlay? asked;

  /// What follows the composition, from that ask on.
  _Following? following;

  /// The clock the preview answered the play's start with, or `null` before, and the play as the preview holds it.
  PreviewPlayback? playback;

  void Function()? _takeBackFrame;

  /// Whether the clock runs: its start was answered, and it has not come to stand.
  bool get isRunning => _takeBackFrame != null;

  /// The clock runs, and moves on at the frame [takeBack] takes back.
  void runTo(void Function() takeBack) => _takeBackFrame = takeBack;

  /// The clock has come to stand: the play has ended, and is followed no more. The preview may be
  /// drawing its last frame still, so the play keeps its place, and is stopped by what takes it.
  void stand() {
    _takeBackFrame = null;
    following?.close();
  }

  /// Lets go of the frame that was asked for and of the composition.
  void letGo() {
    _takeBackFrame?.call();
    _takeBackFrame = null;
    following?.close();
  }
}

/// A moment later than any play lasts, in microseconds after its start: 142 years.
const int _longestPlayMicros = 1 << 52;

extension on PreviewPlayback {
  /// Whether the clock shows the same time from [micros] on, as it does at an end it stays at, or at
  /// a rate of 0. A clock that does not wrap goes one way, so the last moment tells.
  bool standsFrom(int micros) =>
      !loop && timeAt(micros) == timeAt(startMicros + _longestPlayMicros);
}

/// Follows the composition a play is of, as the document reads it, until the play lets go of it or
/// it is not what the play's clock was made of any more.
///
/// The figures were read beside the document's rounds, and a round that is under way meanwhile, or
/// was, may tell older ones. So what the document holds is looked at only from a round on that began
/// after them.
final class _Following {
  _Following(EffectsDocument document, CompositionAnswer found, this._onChanged)
    : _figures = found.settings,
      _settings = document.composition(found.id).settings {
    // A slice is read while it is listened to.
    _settings.addListener(_look);
    unawaited(document.refresh().then(_begin));
  }

  final CompositionState _figures;
  final DocumentSlice<CompositionState> _settings;
  final void Function() _onChanged;

  bool _isLooking = false;
  bool _isOpen = true;

  void _begin(RefreshOutcome outcome) {
    _isLooking = _isOpen;
    // What a burst left unread is told, and looked at, when the burst has ended.
    if (outcome == RefreshOutcome.readEverything) {
      _look();
    }
  }

  void _look() {
    final CompositionState? now = _settings.value;
    if (_isLooking &&
        (_settings.isClosed ||
            now != null &&
                (now.frameRate != _figures.frameRate ||
                    now.duration != _figures.duration))) {
      _onChanged();
    }
  }

  /// Lets go of the composition. Nothing is told after it.
  void close() {
    _isOpen = _isLooking = false;
    _settings.removeListener(_look);
  }
}
