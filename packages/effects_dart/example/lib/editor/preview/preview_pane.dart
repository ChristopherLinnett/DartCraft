// The pane of the part: the composition's picture at the playhead, and what moves the playhead.
//
// The library answers a preview of the engine as data — a texture to show, a play's clock — and
// this pane is where that data becomes the picture: Flutter's `Texture` over the preview's own
// texture, sized to the composition, over the pane's own background because the composition shows
// through with its alpha.
//
// The frame shown is the one at the document's playhead, and it is asked again whenever the
// document says the picture may be of a moment before: whenever the playhead moved, wherever it
// was moved from, and whenever the project changed. An ask that is answered after a newer one was
// made is dropped by the preview itself, so an ask for a place the finger has left cannot be the
// frame last shown, and nothing queues behind it.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
import '../common/failure_words.dart';
import '../common/project_session.dart';
import 'preview_bar.dart';

/// The pane this part puts in the workspace: the composition that is active at the playhead, and
/// the bar that plays it, pauses it, and moves the playhead.
class PreviewPane extends StatefulWidget {
  /// The pane of the project [session] holds open.
  const PreviewPane({super.key, required this.session});

  /// The project whose composition this pane shows.
  final ProjectSession session;

  @override
  State<PreviewPane> createState() => _PreviewPaneState();
}

class _PreviewPaneState extends State<PreviewPane> {
  /// The preview of the engine the project is open on, once it was made.
  PreviewController? _preview;

  /// The play of the composition through [the preview](_preview), over the same document.
  PlaybackController? _playback;

  /// The composition the picture is of, as the document says is active.
  int? _comp;

  /// The slice of that composition's figures, listened to while it is the active one: its size is
  /// the texture's, its frame rate and whole are the bar's and a play's.
  DocumentSlice<CompositionState>? _settings;

  /// The texture's size as it was last asked: a new one is asked only when this differs, which is
  /// what a composition being resized or replaced amounts to.
  Size? _asked;

  /// A preview on its way, which nothing else makes beside it.
  bool _making = false;

  /// This pane's own drag of the playhead, and the turn it holds while it lasts.
  DocumentGesture<double>? _put;
  EditHold? _scrubHold;
  bool get _scrubbing => _put != null;

  /// The play's clock put onto the document as the play runs, and the turn the play holds. A play
  /// changes the playhead as a drag of it does, so it takes the project's turn the same way and
  /// gives it back when the play stands at its end.
  DocumentGesture<double>? _mirror;
  EditHold? _playHold;

  /// What the last call answered against, in the engine's words, or `null` while the last one held
  /// no complaint.
  String? _fault;

  // The preview's own news, each a function of its own so it can be given back with the preview:
  // the texture's size moves the picture, and the status tells whether there is a picture to see.
  void _onPixels() => setState(() {});

  /// The project's turn changed hands: what may start an edit of its own, this pane's play
  /// among it, changes with it.
  void _onTurn() => setState(() {});
  void _onStatus() => setState(() {});

  /// Says against the picture what [failure] said, in the engine's words, until the next call
  /// that went well.
  void _failed(Object failure) {
    if (mounted) setState(() => _fault = wordsOf(failure));
  }

  EffectsDocument get _document => widget.session.document;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(PreviewPane before) {
    super.didUpdateWidget(before);
    if (before.session.document == _document) return;
    // Another project's document is another document's news: everything followed is let go and
    // taken up again, and what the old one left behind ends with it.
    _letGo();
    _fault = null;
    _follow();
  }

  @override
  void dispose() {
    _letGo();
    super.dispose();
  }

  /// Takes up every slice the pane needs of the document it now stands on.
  void _follow() {
    _document.activeComposition.addListener(_onCompositions);
    _document.playhead.addListener(_onPlayhead);
    _document.history.addListener(_onHistory);
    widget.session.edits.addListener(_onTurn);
    _onCompositions();
  }

  /// Ends the preview and its play, lets go of every slice and every gesture, and gives back every
  /// turn: whatever the pane held of the document it held it no more.
  void _letGo() {
    _document.activeComposition.removeListener(_onCompositions);
    _document.playhead.removeListener(_onPlayhead);
    _document.history.removeListener(_onHistory);
    widget.session.edits.removeListener(_onTurn);
    _detachSettings();
    final PlaybackController? playback = _playback;
    _playback = null;
    if (playback != null) {
      playback.playhead.removeListener(_onPlayTick);
      playback.isPlaying.removeListener(_onPlaying);
      playback.dispose();
    }
    _mirror?.dispose();
    _mirror = null;
    _put?.dispose();
    _put = null;
    _playHold?.giveBack();
    _playHold = null;
    _scrubHold?.giveBack();
    _scrubHold = null;
    final PreviewController? preview = _preview;
    _preview = null;
    if (preview != null) {
      preview.handle.pixelSize.removeListener(_onPixels);
      preview.handle.status.removeListener(_onStatus);
      unawaited(preview.dispose());
    }
  }

  // ---- What the document tells.

  void _onCompositions() {
    final int? active = _document.activeComposition.value?.active;
    if (active == _comp) return;
    _detachSettings();
    _comp = active;
    if (active != null) {
      final DocumentSlice<CompositionState> settings = _document
          .composition(active)
          .settings;
      _settings = settings;
      settings.addListener(_onSettings);
      // The slice is read from now; until it has an answer of its own there is no size to ask a
      // preview for, and none was before, so one look is all it takes to get going.
      if (settings.value case final CompositionState figures) {
        _startPreview(figures);
      }
    }
    _showWhereThePlayheadStands();
    if (mounted) setState(() {});
  }

  void _onSettings() {
    final CompositionState? figures = _settings?.value;
    if (figures == null || !mounted) return;
    if (_preview == null) {
      _startPreview(figures);
    } else {
      final Size size = Size(
        figures.width.toDouble(),
        figures.height.toDouble(),
      );
      if (size != _asked) _askSize(size);
    }
    // A play keeps its own figures for its own length; whatever else changed, the frame asked for
    // is asked again through the playhead, which every such read comes with.
    _showWhereThePlayheadStands();
    setState(() {});
  }

  void _onPlayhead() {
    _showWhereThePlayheadStands();
    if (mounted) setState(() {});
  }

  void _onHistory() => _showWhereThePlayheadStands();

  void _detachSettings() {
    if (_settings case final DocumentSlice<CompositionState> settings?) {
      settings.removeListener(_onSettings);
    }
    _settings = null;
    _asked = null;
  }

  // ---- The preview: its making, its size, its frames.

  /// Makes the one preview this pane holds, at the size of the composition that is active now.
  Future<void> _startPreview(CompositionState figures) async {
    if (_making || _preview != null || _comp == null) return;
    _making = true;
    final Size size = Size(figures.width.toDouble(), figures.height.toDouble());
    try {
      final PreviewController preview = await _document.engine.startPreview(
        pixelSize: size,
      );
      if (!mounted) {
        // The pane went away while the preview was on its way: it ends with it, unseen.
        await preview.dispose();
        return;
      }
      _preview = preview;
      _asked = size;
      _making = false;
      preview.handle.pixelSize.addListener(_onPixels);
      preview.handle.status.addListener(_onStatus);
      final PlaybackController playback = PlaybackController(
        _document,
        preview,
      );
      _playback = playback;
      playback.isPlaying.addListener(_onPlaying);
      setState(() {});
      _showWhereThePlayheadStands();
    } on Object catch (failure) {
      _making = false;
      _failed(failure);
    }
  }

  /// Asks the texture a new size: the same texture, the same play, at the composition's new pixels.
  void _askSize(Size size) {
    _asked = size;
    unawaited(
      _preview!.setPixelSize(size).catchError((Object failure) {
        _failed(failure);
      }),
    );
  }

  /// Asks for the frame at the playhead, unless something is already drawing newer frames than
  /// that: a play draws its own, and a drag of this pane's own playhead asks for every place it
  /// passes itself, and a slice read a step behind the finger must not ask over it.
  void _showWhereThePlayheadStands() {
    if (_preview == null || _comp == null) return;
    if (_scrubbing || _playback?.isPlaying.value == true) return;
    unawaited(_showAt(_document.playhead.value?.secondsOf(_comp) ?? 0));
  }

  Future<void> _showAt(double seconds) async {
    final PreviewController? preview = _preview;
    if (preview == null) return;
    try {
      await preview.showComp(seconds: seconds);
      if (mounted && _fault != null) setState(() => _fault = null);
    } on Object catch (failure) {
      _failed(failure);
    }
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
    final double from = at >= last ? 0 : at;
    _playHold = hold;
    try {
      await playback.play(from: from, until: last);
      if (!mounted || !playback.isPlaying.value) {
        // The play stood at its end before the clock could be wired to the document, or the pane
        // is gone; either way the turn is given back and nothing is mirrored.
        hold.giveBack();
        _playHold = null;
        return;
      }
      _mirror = DocumentGesture<double>(
        _document,
        send: (double seconds) => _document.engine.time.set_(time: seconds),
        from: from,
      );
      playback.playhead.addListener(_onPlayTick);
      _mirror!.update(playback.playhead.value);
      setState(() {});
    } on Object catch (failure) {
      hold.giveBack();
      _playHold = null;
      _failed(failure);
      if (mounted) setState(() {});
    }
  }

  /// Stops the play and leaves the playhead at the frame the preview last drew.
  Future<void> _pause() async {
    final PlaybackController? playback = _playback;
    if (playback == null) return;
    try {
      final PreviewShown? drawn = await playback.pause();
      if (drawn != null) _mirror?.update(drawn.seconds);
    } on Object catch (failure) {
      _failed(failure);
    }
    // Whatever was drawn last is where the document's playhead stands from now; the play ending
    // closes the mirror and gives the turn back, as it does when the play ends on its own.
  }

  void _onPlayTick() {
    _mirror?.update(_playback!.playhead.value);
    if (mounted) setState(() {});
  }

  void _onPlaying() {
    if (_playback?.isPlaying.value ?? false) return;
    final DocumentGesture<double>? mirror = _mirror;
    _mirror = null;
    _playback?.playhead.removeListener(_onPlayTick);
    _playHold?.giveBack();
    _playHold = null;
    unawaited(_endMirror(mirror));
    if (mounted) setState(() {});
  }

  Future<void> _endMirror(DocumentGesture<double>? mirror) async {
    if (mirror == null) return;
    try {
      await mirror.end();
    } on Object catch (failure) {
      _failed(failure);
    }
  }

  // ---- This pane's own drag of the playhead.

  bool _dragStart() {
    final EditHold? hold = widget.session.edits.take();
    if (hold == null) return false;
    _scrubHold = hold;
    _put = DocumentGesture<double>(
      _document,
      send: (double seconds) => _document.engine.time.set_(time: seconds),
      from: _positionAt(),
    );
    return true;
  }

  void _dragMove(double seconds) {
    final DocumentGesture<double>? put = _put;
    if (put == null) return;
    put.update(seconds);
    // The frame is asked at once, with no waiting for the document's round of the place: the
    // newest ask outranks every one before it at the preview, so the picture runs to where the
    // finger is, and an ask for a place it left is no frame the preview will end on.
    unawaited(_askNewest(seconds));
  }

  Future<void> _askNewest(double seconds) async {
    try {
      if (_playback case final PlaybackController playback?) {
        await playback.scrub(seconds);
      } else {
        await _preview?.showComp(seconds: seconds);
      }
    } on Object catch (failure) {
      _failed(failure);
    }
  }

  Future<void> _dragEnd() => _letTheDragGo(cancel: false);

  void _dragCancel() => unawaited(_letTheDragGo(cancel: true));

  Future<void> _letTheDragGo({required bool cancel}) async {
    final DocumentGesture<double>? put = _put;
    if (put == null) return;
    _put = null;
    try {
      if (cancel) {
        await put.cancel();
      } else {
        await put.end();
      }
    } on Object catch (failure) {
      _failed(failure);
    }
    _scrubHold?.giveBack();
    _scrubHold = null;
    // The frame the playhead came to stand at, from the document now that its round has read the
    // last place: the newest ask, whatever the finger passed over on its way here.
    _showWhereThePlayheadStands();
    if (mounted) setState(() {});
  }

  // ---- What is painted.

  /// Where the playhead stands as the bar and a play's `from` should know it: the play's own clock
  /// while it runs, this pane's drag while it holds a place, the document otherwise.
  double _positionAt() {
    final PlaybackController? playback = _playback;
    if (playback != null && playback.isPlaying.value) {
      return playback.playhead.value;
    }
    if (_put?.pending.value case final double held) return held;
    return _document.playhead.value?.secondsOf(_comp) ?? 0;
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
                  child: _making
                      ? const CircularProgressIndicator()
                      : Text(
                          _fault ?? 'The preview is starting',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                )
              : _Picture(preview: preview),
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
                  onDragCancel: _dragCancel,
                ),
              ),
            ],
          ),
        ),
        if (_wordsOfThePreview(scheme) case final String words)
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
  String? _wordsOfThePreview(ColorScheme scheme) {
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

/// The picture: Flutter's texture over the preview's own, at the composition's shape, over the
/// background the composition shows through.
class _Picture extends StatelessWidget {
  const _Picture({required this.preview});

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
                  child: Texture(textureId: preview.handle.textureId),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
