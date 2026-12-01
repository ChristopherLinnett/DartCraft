// Playing, pausing, seeking and scrubbing a composition through a preview: one playhead the app
// can paint, drawn only from the play's own clock, and the rules for when a play ends.

import 'dart:async';
import 'dart:developer' show Timeline;

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart';

import '../composition_preview.dart';
import '../item_reference.dart';
import '../own_words.dart';
import '../state/composition_values.dart';
import '../state/document_slice.dart' show DocumentSlice, tellListeners;
import '../state/effects_document.dart';
import 'document_controller.dart';
import 'frame_pacer.dart';

/// Plays a composition into a [PreviewController]'s texture and gives a playhead an app can paint:
/// [playhead] is the composition time, in seconds, a play is at or a seek left it at.
///
/// The playhead moves only three ways: on this controller's own frames, from the play's clock
/// ([PreviewPlayback.timeAt]) read on the same clock that clock counts on; from [pause]'s answer,
/// the last frame the preview drew; and at the moment a [seek] or a [scrub] is asked, at the time
/// it asks for. It is never drawn from the preview's shown reports, so a frame reported late moves
/// nothing, and no shown message is taken at all while a play runs: one frame pacer paces the
/// playhead, the [frames] this controller was made with, and never a second one beside it. The
/// playhead is this controller's own; nothing here moves the engine's playhead.
///
/// A play ends, the playhead freezing where it stands, when the preview's status leaves ready or
/// carries any error (a refused frame ends the play just as a lost surface does, and the status
/// says which); when [pause], [seek] or [scrub] takes the preview elsewhere; when the composition
/// closes, is replaced, or changes its frame rate or duration under the play; when a newer play
/// replaces it; and when the controller is [dispose]d. A play that ends is stopped on the preview,
/// however it ended; and an ended play is never resumed by itself: a play that failed for one
/// refused frame needs a fresh [play].
final class PlaybackController extends DocumentController {
  /// A playback controller over [document], drawing into [preview]'s texture.
  ///
  /// [comp] names the composition to play, by its id, its name or its place; left out, the
  /// controller plays the active composition and follows it wherever it moves. [frames] paces the
  /// playhead — Flutter's own scheduler, unless a test or an app that paces its own gives another.
  /// [micros] is the clock the play's times are read at, Dart's `Timeline.now` unless another is
  /// given: it is the one clock a [PreviewPlayback] counts on, and the clock a [PreviewController]
  /// is given is not asked again here.
  PlaybackController(
    super.document,
    this.preview, {
    this.comp,
    FramePacer? frames,
    int Function()? micros,
  }) : _micros = micros ?? (() => Timeline.now),
       _pacer = frames ?? FramePacer.scheduler,
       super(frames: frames ?? FramePacer.scheduler) {
    preview.handle.status.addListener(_onStatus);
  }

  /// The preview the composition is played into.
  final PreviewController preview;

  /// The composition every call plays, or `null` for the active one.
  final ItemReference? comp;

  final int Function() _micros;
  final FramePacer _pacer;

  final ValueNotifier<double> _playhead = ValueNotifier<double>(0);

  /// The composition time the preview stands at, in seconds: [PreviewPlayback.timeAt] of the play
  /// in flight, read on this controller's frames; held while paused; and the time a seek or a scrub
  /// asked for the moment it was asked.
  ValueListenable<double> get playhead => _playhead;

  /// Whether a play is in flight: pacing, and ending on any of the rules the class tells.
  bool get isPlaying => _play != null;

  /// The play being followed, and what follows its composition for it, if one runs.
  PreviewPlayback? _play;
  _Watching? _watching;

  /// The newest state-setting call's number. What a call is told after it, of an older call, ends
  /// nothing and moves nothing, since a newer call already set the state afresh.
  int _generation = 0;

  void Function()? _cancelPace;

  /// Starts a play of the composition on the preview's own clock, as [PreviewController.play]
  /// does: from [from] seconds, at [rate] speed (a negative rate plays it backwards), up to
  /// [until] — wrapping there when [loop], holding there when it does not loop. A play that
  /// neither loops nor names [until] runs past the composition's end, where the preview draws
  /// nothing, until it is stopped. [reportShown] false asks the preview to report no frame while
  /// it plays; the playhead reads the clock, not the frames, and never mind this.
  ///
  /// The composition is read afresh for each play, and a composition no one is holding open costs
  /// the document one round of reading first: the answer then is the engine's `not found` when
  /// there is no such composition, open or not, and nothing is started. A play replaces any play
  /// in flight, as [PreviewController.play] does.
  ///
  /// A play called off by a later call before it could be started never starts and throws a
  /// [CancelledException]: the later call is what the preview stands at now. Any other refusal is
  /// the engine's own typed error, thrown from this future. A frame refused once the play runs does
  /// not throw here; it ends the play through the status, as the class tells.
  Future<PreviewPlayback> play({
    double from = 0,
    double rate = 1,
    double? until,
    bool loop = false,
    bool reportShown = true,
  }) async {
    _refuseDisposed('play');
    final generation = ++_generation;
    final watching = _Watching(
      document,
      comp,
      onEnded: () => _endPlay(stop: true, quietly: true),
    );
    final CompositionState figures;
    try {
      figures = await watching.read();
    } catch (_) {
      watching.close();
      rethrow;
    }
    if (generation != _generation) {
      watching.close();
      throw CancelledException(
        message: 'PlaybackController.play was called off before its play could start',
      );
    }
    final PreviewPlayback playback;
    try {
      playback = await preview.playComp(
        figures,
        comp: comp,
        from: from,
        rate: rate,
        until: until,
        loop: loop,
        reportShown: reportShown,
      );
    } catch (_) {
      watching.close();
      rethrow;
    }
    if (generation != _generation) {
      // The engine started this play and something newer already moved the preview on: that newer
      // call crossed after it and took it out again, and it owns the state now.
      watching.close();
      return playback;
    }
    _beginPlay(playback, watching, figures);
    return playback;
  }

  /// Stops the play and answers the last frame the preview drew: the frame [playhead] holds after
  /// this, and where it stays until the next play, seek or scrub. Asked while nothing plays, this
  /// still asks the preview what it last drew and answers that, moving nothing. The engine's typed
  /// error, when it cannot be told, is thrown from this future and the playhead holds.
  Future<PreviewShown?> pause() async {
    _refuseDisposed('pause');
    final generation = ++_generation;
    _endPlay();
    final shown = await preview.stop();
    if (generation == _generation && shown != null) {
      tellListeners(() => _playhead.value = shown.seconds);
    }
    return shown;
  }

  /// Draws the composition at [seconds] and leaves the playhead there: the play, if one runs, ends,
  /// and this time is asked of the preview at once, so a drag that seeks a hundred times a second
  /// always ends as the time it last asked for. Answers what the preview drew, or `null` when a
  /// newer call replaced the frame before it was drawn, as [PreviewController.show] answers it.
  Future<PreviewShown?> seek(double seconds) async {
    _refuseDisposed('seek');
    if (!seconds.isFinite) {
      throw argumentRefusal(
        'PlaybackController.seek takes a real number of seconds, not $seconds',
      );
    }
    ++_generation;
    _endPlay(stop: true, quietly: true);
    tellListeners(() => _playhead.value = seconds);
    return preview.showComp(comp: comp, seconds: seconds);
  }

  /// Asks a frame as [seek] does, for a drag that seeks while the finger moves: the same call,
  /// named apart for what a view means by it, since a scrub is asked many times over and only its
  /// newest ever draws.
  Future<PreviewShown?> scrub(double seconds) => seek(seconds);

  /// Whether the preview's status says a play is over: its state has left ready, or it carries any
  /// error. A frame the engine refused ends a play with the status standing ready and the refusal
  /// as its error, which is why an error counts even at ready.
  bool get statusIsOver {
    final status = preview.handle.status.value;
    return status.state != PreviewState.ready || status.error != null;
  }

  /// Ends the controller: it paces no more, listens to nothing, and calls nothing of its own
  /// again; a later call throws. A play in flight is stopped at the moment of disposal, and a stop
  /// that fails is no one's fault then: the preview is what it is, and [playhead] keeps the last
  /// time it held.
  @override
  void dispose() {
    ++_generation;
    _endPlay(stop: true, quietly: true);
    preview.handle.status.removeListener(_onStatus);
    super.dispose();
  }

  void _refuseDisposed(String call) {
    if (isDisposed) {
      throw argumentRefusal(
        'PlaybackController.$call was called after dispose',
      );
    }
  }

  /// Puts a fresh play in flight: it takes over from any earlier play — one pacer, never a second,
  /// and one following of the composition, never two — and starts the playhead at the play's own
  /// time now.
  void _beginPlay(
    PreviewPlayback playback,
    _Watching watching,
    CompositionState figures,
  ) {
    _endPlay();
    _play = playback;
    _watching = watching;
    watching.arm(figures);
    _place(_micros());
    _pace();
  }

  /// Ends the play in flight: no more frames are paced and nothing more is followed by this
  /// controller. With [stop] the preview is asked to stop too; when [quietly], that stop's answer
  /// and any failure of it are for no one and are dropped, since the call that ends the play is
  /// not one whose answer a caller waits on.
  void _endPlay({bool stop = false, bool quietly = false}) {
    _cancelPace?.call();
    _cancelPace = null;
    _watching?.close();
    _watching = null;
    final wasPlaying = _play != null;
    _play = null;
    if (stop && wasPlaying) {
      final stopping = preview.stop();
      if (quietly) {
        unawaited(stopping.catchError((_) => null));
      }
    }
  }

  /// The status listener, held for the controller's whole life: a status that says a play is over
  /// ends it, answering nobody and stopping quietly.
  void _onStatus() {
    if (_play != null && statusIsOver) {
      _endPlay(stop: true, quietly: true);
    }
  }

  /// Places the playhead at the play's own time at [micros], on the clock it counts on.
  void _place(int micros) {
    final playback = _play;
    if (playback != null) {
      final at = playback.timeAt(micros);
      if (at != _playhead.value) {
        tellListeners(() => _playhead.value = at);
      }
    }
  }

  /// Schedules the next of this controller's frames — the only pacer the playhead ever reads. Each
  /// frame reads [PreviewPlayback.timeAt] at the controller's clock and schedules the next after
  /// it; an ended play schedules none.
  void _pace() {
    _cancelPace = _pacer.nextFrame(() {
      _cancelPace = null;
      if (_play == null) {
        return;
      }
      _place(_micros());
      _pace();
    });
  }
}

/// One play's following of the composition it plays: what it holds so the document reads the
/// slices it must, and what it listens to once the play runs.
///
/// A slice is read only while someone listens to it, so this keeps a silent listener on every
/// slice the reading of the figures needs, and asks the document for one round only when the
/// figures are not there yet. Once armed, the played composition's own closing, a change of the
/// two figures that draw its frames, and — under no reference of a composition — its no longer
/// being the active one, each call [onEnded]. A change of size, background or name is left be: the
/// preview re-fits itself, and no frame of the play was computed from those.
final class _Watching {
  _Watching(this._document, this._comp, {required this.onEnded});

  final EffectsDocument _document;
  final ItemReference? _comp;
  final void Function() onEnded;

  /// What to put back on the document when this ends: every silent hold, and the watching once
  /// armed, each as its own way of being let go.
  final List<void Function()> _releases = [];

  int? _id;

  /// The settings slice of the composition resolved so far, or nothing yet.
  DocumentSlice<CompositionState>? get _settings =>
      _id == null ? null : _document.composition(_id!).settings;

  /// The figures to play by: the composition's settings, read now if the document already holds
  /// them and after one round when it does not — a composition no one has open pays for one round
  /// and no more, save a name or a place, which costs a second round for the list to answer which
  /// composition it is. Throws the engine's `not found` when what the reference names is not
  /// there.
  Future<CompositionState> read() async {
    _hold();
    for (var round = 0; round < 2 && _figures == null; round++) {
      await _document.refresh();
      _hold();
    }
    final figures = _figures;
    if (figures == null) {
      throw NotFoundException(
        _names(),
        message:
            'no composition ${_names()} to play: it is closed or was never there',
      );
    }
    return figures;
  }

  /// Starts watching the played composition, held to its [figures]: this arms what the class tells
  /// ends a play. The silent holds stay on — one more listener reads the same slice and costs no
  /// second round.
  void arm(CompositionState figures) {
    final settings = _settings;
    if (settings == null) {
      return;
    }
    void onChange() {
      final now = settings.value;
      if (now == null ||
          now.frameRate != figures.frameRate ||
          now.duration != figures.duration) {
        onEnded();
      }
    }

    settings.addListener(onChange);
    _releases.add(() => settings.removeListener(onChange));
    if (_comp == null) {
      final active = _document.activeComposition;
      void onActive() {
        if (active.value?.active != _id) {
          onEnded();
        }
      }

      active.addListener(onActive);
      _releases.add(() => active.removeListener(onActive));
    }
  }

  /// Lets go of everything this follows or holds, in the order they were taken, newest first.
  void close() {
    for (final release in _releases.reversed) {
      release();
    }
    _releases.clear();
  }

  /// The figures held now: the settings of the composition resolved so far, if it has any.
  CompositionState? get _figures => _settings?.value;

  /// Holds a silent listener on every slice the reading of the figures needs, so a round reads
  /// them: the active composition for no reference, the list of compositions for a name or a
  /// place, and the settings of the id they name. What is held once stays held; an id that moves
  /// — the active composition's, under no reference — takes its slice held beside it, and both
  /// stay held together until this closes.
  void _hold() {
    final reference = _comp;
    if (reference == null) {
      _holdSlice(_document.activeComposition);
    } else if (reference.toJson() is! int) {
      _holdSlice(_document.compositions);
    }
    _resolve();
    final settings = _settings;
    if (settings != null) {
      _holdSlice(settings);
    }
  }

  /// Puts the id this stands for at what the reference names now.
  void _resolve() {
    final reference = _comp;
    if (reference == null) {
      _id = _document.activeComposition.value?.active;
      return;
    }
    final value = reference.toJson();
    if (value is int) {
      _id = value;
      return;
    }
    final list = _document.compositions.value?.compositions;
    _id = null;
    if (list == null || value is! String) {
      return;
    }
    if (value.startsWith('#')) {
      final place = int.tryParse(value.substring(1));
      if (place != null && place >= 1 && place <= list.length) {
        _id = list[place - 1].id;
      }
      return;
    }
    for (final summary in list) {
      if (summary.name == value) {
        _id = summary.id;
        return;
      }
    }
  }

  void _holdSlice<X extends Object>(DocumentSlice<X> slice) {
    void silent() {}
    slice.addListener(silent);
    _releases.add(() => slice.removeListener(silent));
  }

  String _names() =>
      _comp == null ? 'the active composition' : '${_comp.toJson()}';
}
