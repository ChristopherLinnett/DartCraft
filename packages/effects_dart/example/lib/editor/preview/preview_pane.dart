// The pane of the part: the composition's picture at the playhead, and what moves the playhead.
// What it shows when, and how a scrub, a play and a pause leave the playhead, is said once, in the
// header of `preview_part.dart`.
//
// The library answers a preview of the engine as data — a texture to show, a play's clock — and
// this pane is where that data becomes the picture: Flutter's `Texture` over the preview's own
// texture, sized to the composition, over the pane's own background because the composition shows
// through with its alpha.
//
// Everything the pane holds is one project's: a pane given another project is another state, and
// the first one's preview, listeners and turn end with the state that held them, so whatever is
// answered to a state that has gone finds nothing of the project after it to change. Within one
// project, the preview is made and sized one step at a time, each step asked of the figures that
// stand as it begins and the figures looked at again once it is answered; and an edit of the
// playhead is ended by whichever of its ends comes first, and sends nothing more once its pane has
// gone, even while it ends.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
import '../common/failure_words.dart';
import '../common/held_slice.dart';
import '../common/playhead_gesture.dart';
import '../common/project_session.dart';
import 'preview_bar.dart';

/// The pane this part puts in the workspace: the composition that is active at the playhead, and
/// the bar that plays it, pauses it, and moves the playhead.
class PreviewPane extends StatelessWidget {
  /// The pane of the project [session] holds open.
  const PreviewPane({super.key, required this.session});

  /// The project whose composition this pane shows.
  final ProjectSession session;

  @override
  Widget build(BuildContext context) => _Stage(
    // What the stage holds is the project's: its preview, the slices it listens to, its turn.
    key: ObjectKey(session),
    session: session,
  );
}

class _Stage extends StatefulWidget {
  const _Stage({super.key, required this.session});

  final ProjectSession session;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> {
  /// The preview of the engine the project is open on, once it was made.
  PreviewController? _preview;

  /// The play of the composition through [the preview](_preview), over the same document.
  PlaybackController? _playback;

  /// The composition the picture is of, as the document says is active.
  int? _comp;

  /// That composition's figures, held while it is the active one: its size is the texture's, its
  /// frame rate and whole are the bar's and a play's.
  HeldSlice<CompositionState>? _settings;

  /// The size the preview was last made or resized to, as its answer said.
  Size? _sized;

  /// Whether a step of the preview's making or sizing is on its way.
  bool _keeping = false;

  /// What the preview was last asked for: by [_showAt], or by a play, whose clock a pause leaves at
  /// the frame last drawn. `null` until it is asked for something, and once it has refused the last,
  /// as it does one shown while the engine renders an export: what it shows is then no place that was
  /// asked for.
  _Ask? _asked;

  /// Whether an edit of this pane's own is ending: the frame of the place its playhead comes to
  /// stand at is asked when the end lets it go, if it is to be asked at all, so the telling that
  /// the turn has been given back finds this pane nothing to ask for its own edit.
  bool _ownEditEnding = false;

  /// This pane's own drag of the playhead, and a play, each from its beginning until it has
  /// settled.
  _PlayheadEdit? _scrub;
  _PlayheadEdit? _played;

  /// What the last call answered against, in the engine's words, or `null` while the last one held
  /// no complaint.
  String? _fault;

  EffectsDocument get _document => widget.session.document;

  /// The project's turn changed hands, the preview's size or its status changed: what is shown,
  /// and what may start an edit of its own, this pane's play among it, changes with it.
  void _redraw() {
    if (mounted) setState(() {});
  }

  /// Says against the picture what [failure] said, in the engine's words, until the next call
  /// that went well.
  void _failed(Object failure) {
    if (mounted) setState(() => _fault = wordsOf(failure));
  }

  @override
  void initState() {
    super.initState();
    _document.activeComposition.addListener(_onCompositions);
    _document.playhead.addListener(_onPlayhead);
    _document.history.addListener(_showWhereThePlayheadStands);
    widget.session.edits.addListener(_onTurn);
    _onCompositions();
  }

  /// Ends the preview and its play, and lets go of every slice and every edit: an edit sends
  /// nothing more, one that is ending among them, and gives its turn back once what it sent has
  /// been answered and the document has read what came of it.
  @override
  void dispose() {
    _document.activeComposition.removeListener(_onCompositions);
    _document.playhead.removeListener(_onPlayhead);
    _document.history.removeListener(_showWhereThePlayheadStands);
    widget.session.edits.removeListener(_onTurn);
    _settings?.dispose();
    _scrub?.drop();
    _played?.drop();
    if (_playback case final PlaybackController playback?) {
      playback.isPlaying.removeListener(_onPlaying);
      playback.playhead.removeListener(_onPlayTick);
      playback.dispose();
    }
    if (_preview case final PreviewController preview?) {
      preview.handle.pixelSize.removeListener(_redraw);
      preview.handle.status.removeListener(_redraw);
      preview.handle.playback.removeListener(_onPlayback);
      // A pane going away has nobody left to tell a refusal to: an end refused as its engine
      // was ending has left that engine's own end, which this screen's leave already asked,
      // to let go of what this end did not.
      preview.dispose().ignore();
    }
    super.dispose();
  }

  // ---- What the document tells.

  void _onCompositions() {
    final int? active = _document.activeComposition.value?.active;
    if (active == _comp) return;
    _settings?.dispose();
    _comp = active;
    _settings = active == null
        ? null
        : (HeldSlice<CompositionState>(
            () => _document.composition(active).settings,
          )..addListener(_onSettings));
    _onSettings();
  }

  void _onSettings() {
    unawaited(_keepUp());
    // A play keeps its own figures for its own length; whatever else changed, the frame asked for
    // is asked again through the playhead, which every such read comes with.
    _showWhereThePlayheadStands();
    _redraw();
  }

  void _onPlayhead() {
    _showWhereThePlayheadStands();
    _redraw();
  }

  /// The project's turn changed hands. An edit of another pane that gives it back has settled,
  /// and the frame where it left the playhead is asked for: the writes of a drag after its first
  /// fold into its first step, so the history, which changed with that first write, shows nothing
  /// of the last. An edit of this pane's own gives its end to `_settle` to ask after, if its
  /// settled frame is to be asked at all; the telling is held off asking it a second time.
  void _onTurn() {
    final bool ownEnds = _ownEditEnding;
    _ownEditEnding = false;
    if (widget.session.edits.value && !ownEnds) _showWhereThePlayheadStands();
    _redraw();
  }

  // ---- The preview: its making, its size, its frames.

  /// Makes the one preview this pane holds and keeps it at the active composition's size, one step
  /// at a time: each step is asked of the figures that stand as it begins, and once it is answered
  /// the figures are looked at again, so a resize or another composition that came while a step
  /// was on its way is the next step's. Figures a step was refused for are told, and asked again
  /// only once the slice reads others, which it does only when they differ.
  Future<void> _keepUp() async {
    if (_keeping) return;
    _keeping = true;
    CompositionState? refused;
    try {
      while (mounted) {
        final CompositionState? figures = _settings?.value;
        if (figures == null || identical(figures, refused)) return;
        final Size wanted = Size(
          figures.width.toDouble(),
          figures.height.toDouble(),
        );
        if (_preview != null && wanted == _sized) return;
        try {
          if (_preview case final PreviewController preview?) {
            await preview.setPixelSize(wanted);
          } else {
            final PreviewController made = await _document.engine.startPreview(
              pixelSize: wanted,
            );
            if (!mounted) {
              // The pane went away while the preview was on its way: it ends with it, unseen.
              await made.dispose();
              return;
            }
            _hold(made);
          }
          _sized = wanted;
        } on Object catch (failure) {
          refused = figures;
          _failed(failure);
        }
      }
    } finally {
      _keeping = false;
      _redraw();
    }
  }

  /// Takes [made] up as the pane's preview, with the play over it, and shows the frame at the
  /// playhead.
  void _hold(PreviewController made) {
    _preview = made;
    made.handle.pixelSize.addListener(_redraw);
    made.handle.status.addListener(_redraw);
    made.handle.playback.addListener(_onPlayback);
    _playback = PlaybackController(_document, made)
      ..isPlaying.addListener(_onPlaying)
      ..playhead.addListener(_onPlayTick);
    _showWhereThePlayheadStands();
    _redraw();
  }

  /// Asks for the frame at the playhead, unless an edit of the playhead is drawing newer frames
  /// than that: a play draws its own, a scrub asks for every place it passes itself, and a slice
  /// read a step behind either must not ask over them.
  void _showWhereThePlayheadStands() {
    if (_comp == null || _scrub != null || _played != null) return;
    _showAt(_document.playhead.value?.secondsOf(_comp) ?? 0);
  }

  /// What the preview was last asked for, where that is the place the playhead stands at. The two
  /// are compared in ticks, the whole numbers the engine holds a time in: a place worked out of where
  /// a finger is may miss the playhead's own double by its last bit.
  _Ask? get _askWhereThePlayheadStands => switch (_asked) {
    final _Ask ask
        when (ask.seconds * EngineTicks.perSecond).round() ==
            (_document.playhead.value?.ticksOf(_comp) ?? 0) =>
      ask,
    _ => null,
  };

  /// Asks for the frame at [seconds]. The newest ask outranks every one before it at the preview,
  /// so an ask for a place the playhead has left is no frame the preview will end on, and nothing
  /// queues behind it.
  void _showAt(double seconds) {
    final PlaybackController? playback = _playback;
    if (playback == null) return;
    final _Ask ask = _asked = _Ask(seconds);
    unawaited(
      playback
          .seek(seconds)
          .then<void>(
            (_) {
              if (_fault != null && mounted) setState(() => _fault = null);
            },
            onError: (Object failure) {
              _failed(failure);
              _refused(ask);
            },
          ),
    );
  }

  /// Takes in that the preview refused [ask]. One that a newer ask has outranked is that one's to
  /// make good. The last one leaves an older picture standing: an edit that ends from here on asks
  /// again as it settles ([_settle]), and for one that has settled on [ask] already nothing else
  /// will, so it is asked again here. That is once: what is asked here is no edit's end, so its own
  /// refusal asks for nothing.
  void _refused(_Ask ask) {
    if (!mounted || !identical(_asked, ask)) return;
    _asked = null;
    if (ask.endsAnEdit) _showWhereThePlayheadStands();
  }

  // ---- Playing and pausing.

  /// Plays from where the playhead stands, or from the start when it stands at the composition's
  /// last frame already, to that last frame: the play ends on the picture, not past it.
  Future<void> _play() async {
    final PlaybackController? playback = _playback;
    final CompositionState? figures = _settings?.value;
    if (playback == null || figures == null) return;
    final EditHold? hold = widget.session.edits.take();
    if (hold == null) return;
    final double last = figures.duration - 1 / figures.frameRate;
    final double at = _positionAt();
    final _PlayheadEdit play = _played = _PlayheadEdit(
      _document,
      hold,
      from: at,
    );
    try {
      await playback.play(from: at >= last ? 0 : at, until: last);
    } on Object catch (failure) {
      _failed(failure);
    }
    // A play that was refused, or that stood at its end as it was answered, never ran, so no end
    // of it is told: it ends here.
    if (!mounted || !playback.isPlaying.value) await _settle(play);
    _redraw();
  }

  /// Stops the play. The playhead comes to stand at the frame the preview last drew, which the
  /// play's playhead says once the stop is answered, and the play's end waits for that.
  Future<void> _pause() async {
    final PlaybackController? playback = _playback;
    final _PlayheadEdit? play = _played;
    // A play that is ending is the last press's, or its clock's: a press of the button as it was
    // built before has nothing left to stop.
    if (playback == null || play == null || play.isOver) return;
    final Completer<PreviewShown?> stopped = Completer<PreviewShown?>();
    // The end is begun before the pause is asked, since the pause tells that the play has stopped
    // before its stop is answered, and that news must find the end already under way.
    final Future<void> settled = _settle(play, after: stopped.future);
    stopped.complete(playback.pause());
    await settled;
  }

  /// The playback's playhead moved. A seek moves it too, to the place [_showAt] has asked for itself.
  void _onPlayTick() {
    final PlaybackController? playback = _playback;
    final _PlayheadEdit? play = _played;
    if (playback == null || play == null) return;
    _asked = _Ask(playback.playhead.value, ofPlay: true);
    play.gesture.update(playback.playhead.value);
    _redraw();
  }

  void _onPlaying() {
    if (!(_playback?.isPlaying.value ?? false)) unawaited(_settle(_played));
    _redraw();
  }

  /// The preview plays another play or none. One that a refused frame ended had its clock go on past
  /// the last frame it drew, and may have come to stand at its end by then, which is why the refusal
  /// is heard here and not where the play stops running.
  void _onPlayback() {
    final PreviewHandle? handle = _preview?.handle;
    final _Ask? ask = _asked;
    if (handle == null || ask == null || !ask.ofPlay) return;
    if (handle.playback.value == null && handle.status.value.error != null) {
      _refused(ask);
    }
  }

  // ---- This pane's own drag of the playhead.

  bool _dragStart() {
    final EditHold? hold = widget.session.edits.take();
    if (hold == null) return false;
    _scrub = _PlayheadEdit(_document, hold, from: _positionAt());
    return true;
  }

  void _dragMove(double seconds) {
    final _PlayheadEdit? scrub = _scrub;
    // A scrub that is ending is the last drag's: a finger that came down on the bar before it
    // turned the bar off began no drag of its own, and moves nothing.
    if (scrub == null || scrub.isOver) return;
    scrub.gesture.update(seconds);
    // The frame is asked at once, with no waiting for the document's round of the place: the
    // picture runs to where the finger is.
    _showAt(seconds);
    _redraw();
  }

  Future<void> _dragEnd() => _settle(_scrub);

  // ---- How an edit of the playhead ends.

  /// Ends [edit], a scrub or a play, once [after] has completed: the one place such an edit ends,
  /// and the one place that asks what its end leaves the picture showing. Once the slot is clear it
  /// asks for the frame where the playhead has come to stand, since nothing else will: the edit
  /// stood in the slot across every telling, and its own giving back tells nothing.
  ///
  /// An edit that was refused something always asks: a last write of the playhead that was never
  /// taken leaves the playhead where the one before put it, and a play whose stop was refused may
  /// be drawing still. One that was refused nothing asks when the playhead stands elsewhere than
  /// the preview was last asked for, or the preview refused that frame: a finger's last place may lie
  /// between two frames, and the engine puts the playhead on one. Where that is is the document's to
  /// say, so it is looked at only once the end has completed, which waits for the document to have
  /// read it. The preview may not have answered by then, and [_refused] asks again where it comes to
  /// refuse the frame the edit was left on.
  ///
  /// An edit that is ending already, or has ended, is left to the end that has it. One dropped with
  /// its pane has no preview left to ask: a pane put in its place asks for itself, as its own
  /// preview is made and as the document reads where the edit left the playhead.
  Future<void> _settle(_PlayheadEdit? edit, {Future<Object?>? after}) async {
    bool refused = false;
    final Future<void>? ending = edit?.end(
      after: after,
      failed: (Object failure) {
        refused = true;
        _failed(failure);
      },
    );
    if (ending == null) return;
    _ownEditEnding = true;
    await ending;
    if (!mounted) return;
    if (identical(_scrub, edit)) _scrub = null;
    if (identical(_played, edit)) _played = null;
    final _Ask? leftOn = refused ? null : _askWhereThePlayheadStands;
    if (leftOn == null) {
      _showWhereThePlayheadStands();
    } else {
      leftOn.endsAnEdit = true;
    }
    _redraw();
  }

  // ---- What is painted.

  /// Where the playhead stands as the bar and a play's `from` should know it: the play's own clock
  /// while it runs, the place an edit put it while the document has not read that yet, the
  /// document's otherwise.
  double _positionAt() {
    final PlaybackController? playback = _playback;
    if (playback != null && playback.isPlaying.value) {
      return playback.playhead.value;
    }
    return _scrub?.gesture.pending.value ??
        _played?.gesture.pending.value ??
        _document.playhead.value?.secondsOf(_comp) ??
        0;
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final PreviewController? preview = _preview;
    final CompositionState? figures = _settings?.value;
    final bool playing = _playback?.isPlaying.value ?? false;
    return Column(
      children: <Widget>[
        Expanded(
          child: _comp == null
              ? Center(
                  child: Text(
                    'No composition is open',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                )
              : preview == null
              ? Center(
                  child: _keeping
                      ? const CircularProgressIndicator()
                      : Text(
                          _fault ?? 'The preview is starting',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                )
              : PreviewPicture(preview: preview),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 12, 4),
          child: Row(
            children: <Widget>[
              IconButton(
                key: const Key('preview-play'),
                tooltip: playing ? 'Pause' : 'Play',
                onPressed: playing
                    ? _pause
                    : (_preview != null &&
                          figures != null &&
                          widget.session.edits.value)
                    ? _play
                    : null,
                icon: Icon(playing ? Icons.pause : Icons.play_arrow),
              ),
              Expanded(
                child: PreviewBar(
                  position: _positionAt(),
                  duration: figures?.duration ?? 0,
                  enabled:
                      !playing && widget.session.edits.value && figures != null,
                  onDragStart: _dragStart,
                  onDrag: _dragMove,
                  onDragEnd: _dragEnd,
                ),
              ),
            ],
          ),
        ),
        if (_wordsOfThePreview() case final String words)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Text(
              words,
              key: const Key('preview-fault'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.error),
            ),
          ),
      ],
    );
  }

  /// What is said against the picture: the last call's refusal, or the preview's own state when it
  /// is not the picture, and nothing while all is well.
  String? _wordsOfThePreview() {
    if (_fault case final String fault?) return fault;
    if (_preview case final PreviewController preview?) {
      final PreviewStatus status = preview.handle.status.value;
      if (status.error case final CraftException refusal?) {
        return wordsOf(refusal);
      }
      return switch (status.state) {
        PreviewState.lost => 'The preview was lost',
        PreviewState.unavailable => 'The preview is unavailable',
        _ => null,
      };
    }
    return null;
  }
}

/// One place the preview was asked to show. Two asks of one place are two: the refusal of the older
/// says nothing of the newer.
final class _Ask {
  _Ask(this.seconds, {this.ofPlay = false});

  /// The place, in seconds.
  final double seconds;

  /// Whether a play's clock came to the place, and no call of [_StageState._showAt].
  final bool ofPlay;

  /// Whether an edit has ended with the picture left to this ask.
  bool endsAnEdit = false;
}

/// An edit of the playhead that holds the project's turn: a scrub, which the finger moves, or a
/// play, which its clock moves. It ends once, by whichever end comes first, and gives the turn
/// back only once every call it sent has been answered and the document has read what came of
/// them.
final class _PlayheadEdit {
  _PlayheadEdit(EffectsDocument document, this._hold, {required double from})
    : gesture = playheadGesture(document, from: from);

  final EditHold _hold;

  /// What puts the playhead where the edit takes it.
  final DocumentGesture<double> gesture;

  /// Whether the edit has ended, or is ending.
  bool get isOver => _over;
  bool _over = false;

  /// Ends the edit once [after] has completed: the gesture sends the place it was last given, the
  /// engine answers it, the document reads it, and then the turn is given back, however each of
  /// those went; what failed is told to [failed]. Answers `null`, and does nothing, for an edit
  /// that has ended or is ending already.
  Future<void>? end({
    Future<Object?>? after,
    required void Function(Object failure) failed,
  }) {
    if (_over) return null;
    _over = true;
    return _end(after, failed);
  }

  Future<void> _end(
    Future<Object?>? after,
    void Function(Object failure) failed,
  ) async {
    try {
      await after;
    } on Object catch (failure) {
      failed(failure);
    }
    try {
      await gesture.end();
    } on Object catch (failure) {
      failed(failure);
    }
    await _giveBackWhenRead();
  }

  /// The one place this edit gives the turn back, however it ended: once every call it sent has
  /// been answered and the document has read what came of them. An end that ran to its own close
  /// has had them answered and read already; a drop of a stage going away lets the end it was
  /// holding go with a write still with the engine, and waits out its answer and the read after it
  /// here. Both roads come here, and the turn is given by the first and kept by the other, which
  /// finds it gone.
  Future<void> _giveBackWhenRead() async {
    await gesture.callsRead;
    _hold.giveBack();
  }

  /// Lets the edit go with the pane: it sends nothing more, though it was ending, and gives the turn
  /// back once what it sent has been answered and the document has read what came of it.
  void drop() {
    _over = true;
    gesture.dispose();
    unawaited(_giveBackWhenRead());
  }
}

/// The picture: Flutter's texture over the preview's own, at the composition's shape, over the
/// background the composition shows through. It is the pane's one hold of its preview's handle,
/// so what the preview reports of its texture — the frame standing there, and when it was put —
/// is read from here.
class PreviewPicture extends StatelessWidget {
  /// A picture of what [preview]'s texture holds.
  const PreviewPicture({super.key, required this.preview});

  /// The preview whose texture this is.
  final PreviewController preview;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: preview.handle.pixelSize,
      builder: (BuildContext context, Widget? _) {
        final Size pixels = preview.handle.pixelSize.value;
        return LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) {
            final double aspect = pixels.aspectRatio;
            double width = box.maxWidth;
            double height = width / aspect;
            if (height > box.maxHeight) {
              height = box.maxHeight;
              width = height * aspect;
            }
            return Center(
              child: SizedBox(
                width: width,
                height: height,
                child: ColoredBox(
                  // The composition comes with its own alpha: whatever is behind it shows through
                  // its holes, and the stage's own surface is the pane's to lay.
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  // In a repaint boundary that holds the texture alone, whose own `toImage` reads
                  // what the picture shows, without the surface behind it, in a profile build as in
                  // a debug one: how the integration test of this pane reads it on a phone.
                  child: RepaintBoundary(
                    child: Texture(textureId: preview.handle.textureId),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
