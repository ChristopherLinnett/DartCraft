// The preview as data: a texture id, sizes and listenables an app builds its own widget from, and the controller
// that draws into the texture. Nothing here is a widget, and nothing here knows what an engine's request holds.

import 'dart:async';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'craft_engine.dart';
import 'craft_exception.dart';
import 'generated/bridge.g.dart';
import 'heard_future.dart';
import 'own_words.dart';

/// The largest side, in pixels, a preview's texture takes: a larger one is refused with an [InvalidParamsException] that
/// names the size and this limit, by the native side and before any buffer is asked for.
///
/// A texture is written whole, and a platform's pool grants far more than a device can hold (2^30 pixels wide,
/// 4 GiB, with nothing committed until the write), so the library states what it will write. The number is the
/// largest side a composition has: EffectCraft holds its compositions to 30,000 pixels a side, as After Effects
/// does, so a longer side is cleared memory that no picture fills. The native sides hold their own constant of this
/// number, Kotlin's `MAX_PREVIEW_SIDE` and Swift's `maxPreviewSide`, and a test holds the three to one.
const int maxPreviewSide = 30000;

/// The most pixels, in all, a preview's texture takes: a larger one is refused with an [InvalidParamsException] that
/// names the size and this limit, by the native side and before any buffer is asked for.
///
/// It is 2^29, the least power of two over the pixels the native boundary carries of a frame: the parent's boundary
/// refuses a frame of more than 2,147,483,631 bytes, which is 536,870,907 pixels of four bytes and about 23,170 by
/// 23,170, so a texture of more holds a picture no frame can fill. The sides alone do not bound it, since two sides of
/// [maxPreviewSide] hold 900 million pixels, 3.6 GB. The native sides hold their own constant of this number, Kotlin's
/// `MAX_PREVIEW_PIXELS` and Swift's `maxPreviewPixels`, and a test holds the three to one.
const int maxPreviewPixels = 512 * 1024 * 1024;

/// What a preview shows, without its time: a Craft app's own request, which that app's plugin builds and its native
/// side or its engine reads. `dart_craft` carries it there and names no field of it.
final class PreviewSource {
  /// [params] is the plugin's request as UTF-8 JSON, without any time.
  const PreviewSource(this.params);

  /// The plugin's request as UTF-8 JSON, without any time, as `encodeJson` writes one. Where the engine answers its
  /// own frame request (the core's `asPreviewingBridgeEngine`) it is a JSON object, which the engine reads and refuses
  /// as it does the parameters of any call, with an [InvalidParamsException].
  final Uint8List params;
}

/// Where a preview stands.
enum PreviewState {
  /// Made; no frame is in the texture yet.
  starting,

  /// The texture has shown a frame, and more can be drawn. Only a frame shown makes a preview ready: one a `gpu`
  /// present showed nothing of, and one whose request the engine refused, leave it in the state it had. An error
  /// beside it ([PreviewStatus.error]) is a refusal told since, and the preview can draw again.
  ready,

  /// The platform took the app off the screen, which has no error, or the feed lost its surface or device, which
  /// carries the typed error it lost them with. The engine's own refusal of them, on the GPU feed, is a [GpuException]
  /// whose [GpuException.reason] says why and what to do next, or, of an Android surface that is no longer live, an
  /// [InvalidParamsException], after which the next frame drawn attaches the surface the texture has by then. A surface
  /// the platform would not let the frame feed write, or a buffer iOS could not make for either feed, is no refusal of
  /// the engine's but an [InternalErrorException]. The last request is drawn again by itself when the platform hands
  /// the surface back, with no call from Dart; a new request draws when it can. A play ends where the platform took the
  /// app off the screen, or where the frame that could not be drawn was its own, and is the app's to start again; it
  /// goes on where the frame was another request's ([PreviewHandle.playback]). Nothing is told while the app is
  /// suspended, so an app may hear `lost` and `ready` together on its return.
  lost,

  /// The engine this preview draws from has ended.
  unavailable,

  /// Disposed; every call answers a typed error.
  disposed,
}

/// A state, the typed error that caused it, when one did, and the feed that drew the last frame shown.
final class PreviewStatus {
  /// The status [state], caused by [error] when something failed, after a frame [feed] drew.
  const PreviewStatus(this.state, {this.error, this.feed});

  /// Where the preview stands.
  final PreviewState state;

  /// What caused the state, or `null` when nothing failed, as when the platform took the app off the screen; or the
  /// refusal that ended a play that was under way, or of the texture's picture as it was drawn again at a new size or
  /// on the surface's return, told with the state the preview had. The next frame shown clears it.
  final CraftException? error;

  /// The feed that drew the last frame the texture showed, or `null` before one is shown: the proof of how a frame
  /// was drawn, where [PreviewHandle.feed] is the feed the preview started on.
  final PreviewFeed? feed;

  @override
  bool operator ==(Object other) =>
      other is PreviewStatus &&
      other.state == state &&
      identical(other.error, error) &&
      other.feed == feed;

  @override
  int get hashCode => Object.hash(state, error, feed);

  @override
  String toString() => 'PreviewStatus(${[state, ?error, ?feed].join(', ')})';
}

/// What fills a preview's texture, which decides what its size costs.
enum PreviewFeed {
  /// The engine renders every frame at the texture's size in use and the pixels are written into the texture:
  /// the render's cost follows the texture's pixels, so a smaller texture is faster.
  frame,

  /// The engine renders at the composition's own size on the GPU and scales it into the texture: the texture's
  /// size changes its memory, not the render's cost.
  gpu,
}

/// What was put into the texture, and when: a report, never a clock.
final class PreviewShown {
  /// The report that [source] was drawn at [seconds] and put into the texture at [presentedMicros].
  const PreviewShown({
    required this.source,
    required this.seconds,
    required this.presentedMicros,
  });

  /// The source given to `show` or `play`, the same object (mapped back from a token; the native side holds no
  /// Dart object).
  final PreviewSource source;

  /// The composition time drawn, in seconds.
  final double seconds;

  /// When it was put into the texture, in microseconds on the clock of Dart's `Timeline.now`.
  final int presentedMicros;

  @override
  bool operator ==(Object other) =>
      other is PreviewShown &&
      identical(other.source, source) &&
      other.seconds == seconds &&
      other.presentedMicros == presentedMicros;

  @override
  int get hashCode => Object.hash(source, seconds, presentedMicros);

  @override
  String toString() =>
      'PreviewShown(seconds: $seconds, presentedMicros: $presentedMicros)';
}

/// A play asked of a preview, from the moment [PreviewController.play] is asked for it: a future of the play's
/// [PreviewPlayback], which completes once it has started, and what stops this play and no other, started or not.
final class PreviewPlay extends StandingFuture<PreviewPlayback> {
  PreviewPlay._(super._answer, this.source, this._stop);

  /// The source given to [PreviewController.play], the same object, which a [PreviewShown] of the play names too.
  final PreviewSource source;

  final Future<PreviewShown?> Function() _stop;

  /// Stops this play, and completes with the last frame the preview drew, as [PreviewController.stop] does. It ends no
  /// other: where this one is over already, or another has taken its place, nothing is stopped. A play that has not
  /// started fails with an [InternalErrorException], unless its first frame is being drawn as the stop comes, which
  /// starts it where it lands.
  ///
  /// Throws a [CraftException] when the preview has been disposed of or cannot be asked.
  Future<PreviewShown?> stop() => _stop();
}

/// A native playback's clock: what an app draws its own playhead from, with no message per frame.
final class PreviewPlayback {
  /// The clock of a play of [source] that started at [startMicros], which [stop] stops by the function given: one that
  /// is given none is no preview's play, as a test makes one for its clock.
  const PreviewPlayback({
    required this.source,
    required this.startMicros,
    required this.from,
    required this.framesPerSecond,
    this.until,
    this.rate = 1,
    this.loop = false,
    this._stop,
  });

  final Future<PreviewShown?> Function()? _stop;

  /// The source given to `play`, the same object.
  final PreviewSource source;

  /// The timestamp of the vsync at which the native pacer chose [from], in microseconds on the clock of
  /// `Timeline.now`. [from] is due then, and every later frame is counted from it. The frame for [from] reaches
  /// the texture one draw later and the screen at the end of a later Flutter frame.
  final int startMicros;

  /// The composition time the play starts at, in seconds.
  final double from;

  /// The composition time the play ends or wraps at, in seconds, or `null` when it has none.
  final double? until;

  /// How fast the composition's time passes against the clock's.
  final double rate;

  /// How many frames the composition has in a second.
  final double framesPerSecond;

  /// Whether the play wraps back to [from] at [until].
  final bool loop;

  /// The composition time, in seconds, of the frame the native pacer chooses for the vsync at [micros]: frame
  /// `f0 + n` over [framesPerSecond], where `f0 = (from x framesPerSecond).round()` and `n` is the whole
  /// composition frames elapsed at [rate] since [startMicros], rounded toward zero; wrapped back to `f0` at
  /// [until] when [loop], held at [until] otherwise. Each time lands on its frame. A moment before [startMicros]
  /// answers [from]'s frame, and no time is below zero.
  ///
  /// The picture on the screen at [micros] is older by the feed's delay: on the iPhone a frame is in the texture
  /// 16 to 17 ms (p50) after its vsync with the UI isolate idle and 26 ms at 25 to 60 ms of UI work a frame, and
  /// a Dart-paced ask reached the end of a Flutter frame 34 ms after it at 30 fps; on the Xiaomi 37 to 49 ms
  /// (p50) with the GPU feed and 39 to 61 ms with the frame feed (read from ask-to-frame rows, not measured
  /// against the pacer).
  double timeAt(int micros) {
    final first = (from * framesPerSecond).round();
    final elapsed = micros > startMicros ? micros - startMicros : 0;
    final passed = (elapsed.toDouble() * rate * framesPerSecond / 1000000)
        .truncate();
    var frame = first + passed;
    final until = this.until;
    if (until != null) {
      final span = (until * framesPerSecond).round() - first;
      if (span == 0) {
        frame = first;
      } else if (passed.sign == span.sign) {
        // The play moves towards its end: it wraps there, or stays there.
        if (loop) {
          frame = first + passed.remainder(span);
        } else if (passed.abs() >= span.abs()) {
          frame = first + span;
        }
      }
    }
    return (frame < 0 ? 0 : frame) / framesPerSecond;
  }

  /// Stops this play and no other, as [PreviewPlay.stop] does. A clock that is no preview's play has nothing to stop,
  /// and answers `null`.
  Future<PreviewShown?> stop() async => _stop?.call();

  @override
  String toString() =>
      'PreviewPlayback(startMicros: $startMicros, from: $from, until: $until, '
      'rate: $rate, framesPerSecond: $framesPerSecond, loop: $loop)';
}

/// What the feed managed. Counts are cumulative since the handle was made.
final class PreviewStats {
  /// The counts [drawn], [replaced] and [late], and the render time [renderMillis].
  const PreviewStats({
    this.drawn = 0,
    this.replaced = 0,
    this.late = 0,
    this.renderMillis = 0,
  });

  /// Frames put into the texture. On a `gpu` feed, only frames the engine's `present` answered it showed: a frame a
  /// `show` or a play asked for that the present rendered onto a surface that showed nothing, or drew none of, counts
  /// in [replaced].
  final int drawn;

  /// Requests replaced before they were drawn, each a frame a `show` or a play asked for: a `show` overtaken by a
  /// newer one, a frame a play chose while another was drawing or that a long job kept the engine from drawing, a frame
  /// dropped because Flutter still held every buffer, or a frame a `gpu` present rendered onto a surface that showed
  /// nothing, or drew none of. The picture drawn again unasked, at a new size or on the surface's return, is never
  /// counted here.
  final int replaced;

  /// Frames of a play put into the texture more than one play-frame period after the vsync they were chosen at:
  /// `1 / (framesPerSecond x |rate|)` seconds, or one display period if that is longer. Frames of a `show` are
  /// never late.
  final int late;

  /// Median over the last second of the native time from starting a frame to handing it to the texture: the
  /// whole cost on a `frame` feed; on a `gpu` feed up to the answer of the engine's `present`, which on Android
  /// submits the frame before the GPU has drawn it, so the GPU's work shows later in Flutter's raster, and on iOS
  /// answers once the GPU has written the frame (see [PreviewHandle.feed]). A present first waits for the GPU while
  /// that has more than a frame or so of the engine's previews left to draw, and the wait counts here.
  final double renderMillis;

  @override
  bool operator ==(Object other) =>
      other is PreviewStats &&
      other.drawn == drawn &&
      other.replaced == replaced &&
      other.late == late &&
      other.renderMillis == renderMillis;

  @override
  int get hashCode => Object.hash(drawn, replaced, late, renderMillis);

  @override
  String toString() =>
      'PreviewStats(drawn: $drawn, replaced: $replaced, late: $late, '
      'renderMillis: $renderMillis)';
}

/// The preview as data: an app builds its own widget from it.
final class PreviewHandle {
  PreviewHandle._(this.textureId, this.feed, Size pixelSize)
    : _pixelSize = ValueNotifier(pixelSize);

  /// For Flutter's own `Texture(textureId: ...)`; stable for the handle's life, through every resize.
  final int textureId;

  /// The feed the preview started on: `gpu` for an engine started with a GPU that draws into the texture with the
  /// composition's alpha, `frame` otherwise. On iOS `gpu` is the feed the first frame tries: where that present fails
  /// for anything but the frame itself, the preview draws it, and every frame after, by `frame`, which this does not
  /// change. So it is on Android where the engine could not say as the preview was made: while it ran a long job, such
  /// as an export, or as the app left the screen. [PreviewStatus.feed] names the feed that drew the last frame shown.
  final PreviewFeed feed;

  final ValueNotifier<Size> _pixelSize;
  final ValueNotifier<PreviewStatus> _status = ValueNotifier(
    const PreviewStatus(PreviewState.starting),
  );
  final ValueNotifier<PreviewShown?> _shown = ValueNotifier(null);
  final ValueNotifier<PreviewStats> _stats = ValueNotifier(
    const PreviewStats(),
  );
  final ValueNotifier<PreviewPlayback?> _playback = ValueNotifier(null);

  /// The texture's size in use, in physical pixels: the size last asked for, scaled down (aspect kept) to the
  /// largest size at which the fitted composition is at its own pixels when the asked size is larger, since more
  /// pixels carry no detail. Changes when the app asks a new size or the composition's size changes.
  ValueListenable<Size> get pixelSize => _pixelSize;

  /// Where the preview stands, and the typed error that put it there when one did. It is told as it changes, so a
  /// refusal the same as the one it holds is not told again: whether a play goes on, [playback] says.
  ValueListenable<PreviewStatus> get status => _status;

  /// The play under way, whoever asked it: the same object its [PreviewController.play] answered, or `null` when none
  /// is. So an app's own play is over once this is not the object it holds, be it `null` or another play. It is held here
  /// from the answer of its start until one of these: it was stopped, a newer play was asked, a frame of it could not be
  /// drawn, the app left the screen, the engine ended, or the preview was disposed of. A long job of the engine's, such
  /// as an export, is none of them ([PreviewController.play]). Where one changed [status], the status has been told
  /// first; but the status is the preview's and no play's, so an error it holds can be of a request that ended none. A
  /// play that stands at its `until` holds its last frame and is under way still.
  ValueListenable<PreviewPlayback?> get playback => _playback;

  /// The newest report, delivered latest-wins: at most one in flight, a newer one replacing one not yet
  /// delivered.
  ValueListenable<PreviewShown?> get shown => _shown;

  /// Delivered latest-wins, at most once a second while frames are drawn and once when drawing stops.
  ValueListenable<PreviewStats> get stats => _stats;
}

/// Draws into one preview's texture: single frames an app asks for, and plays the native side paces itself.
///
/// The image form is not here: it is the engine's own frame call, whose request the same plugin builds. The
/// texture's own pixels are that call with the composition's alpha, at the texture's size in use.
///
/// **During a long job** of the engine's, such as an export, the texture keeps its picture, and a frame asked for is
/// drawn once the job has ended: the newest alone, each before it answered null as the next is asked. So a scrub bar
/// dragged meanwhile needs nothing of its own, and whoever awaits a [show] waits for the job. A picture the preview
/// draws again by itself, at a new size or on the app's return, is drawn then too, unless a newer frame takes its
/// place. A play goes on, as [play] says, and every other call is answered within a moment. Jobs that wait one behind
/// another are one to a preview: it draws once the last has ended.
///
/// One frame can wait behind the job itself, and is then drawn before the newest. Where it is a play's, a stop of that
/// play waits with it, and on iOS the [dispose] of a preview waits with any while the preview is on the GPU
/// feed; the dispose of a preview that moved to frames does not wait for it. It is:
///
/// - on the `frame` feed, one asked for just before the job began, or during it where the plugin's own requests for a
///   frame ask its engine nothing;
/// - on either feed, one whose request the plugin asks its engine in order, as a plugin does whose iOS side hands the
///   core no `requestWithTurn`.
final class PreviewController {
  PreviewController._(this._previews, this._id, this.handle);

  /// A preview of [engine], asking [pixelSize] physical pixels. The texture holds the composition with its own
  /// alpha, premultiplied, without its background colour, fitted inside the texture and centred, the rest
  /// transparent.
  ///
  /// Throws a [CraftException] when the preview cannot be made: an [UnsupportedException] for an engine whose
  /// plugin offers no preview, an [InvalidParamsException] for a size over [maxPreviewSide] a side or
  /// [maxPreviewPixels] in all, and an [InternalErrorException] whose message begins `not-started` for an engine
  /// that has ended. An engine that runs a long job, such as an export, makes the preview all the same.
  static Future<PreviewController> create(
    CraftEngine engine, {
    required Size pixelSize,
  }) => previewsOf(engine)._create(engine, pixelSize);

  final Previews _previews;
  final int _id;

  /// The preview as data: the texture, its size, its status and its reports.
  final PreviewHandle handle;

  /// The sources the native side may still name, each by the token its call was given. Each is kept until the native
  /// side lets go of its request (see `PreviewAnswerMessage`): one an answer names is kept while a call that may still
  /// name it waits, its own, or a stop or a question for the newest frame, whose answers name whatever frame the native
  /// side still shows; one whose call is refused goes with the refusal.
  final Map<int, PreviewSource> _sources = {};
  final Set<int> _asking = {};
  final Set<int> _letGo = {};
  int _answeringAny = 0;
  int _nextToken = 0;

  /// The least token a play under way can have: every play asked before the newest that started is over, and so is every
  /// play a stop that has answered was for. Two answers can reach Dart the other way round, and an older one changes
  /// nothing.
  int _playsFrom = 0;

  /// The token of the play `handle.playback` holds or held last, and what completes once it has let go of it.
  (int token, Future<void> gone)? _held;

  /// How many frames the preview had shown by the frame `handle.shown` holds: an older frame never replaces it.
  int _drawn = 0;
  Future<void>? _sizing;
  Future<void>? _disposal;

  /// Draws [source] at [seconds]; latest wins natively. Completes with what was drawn, or null when a newer
  /// request replaced it, when the frame reached no visible surface, when, on Android, the GPU was still at the frames
  /// before it after the engine's five seconds, or when the preview was disposed before it was drawn.
  ///
  /// While the engine runs a long job, such as an export, the frame waits for the job's end, as the class says.
  ///
  /// Throws a [CraftException] when the engine refuses the request, which leaves the status as it was, or when the
  /// feed could not draw: a [GpuException] where the GPU refused the frame, whose [GpuException.reason] says what to
  /// do next, except an iOS preview's first, which the `frame` feed then draws ([PreviewHandle.feed]).
  Future<PreviewShown?> show(
    PreviewSource source, {
    required double seconds,
  }) async {
    _refuseDisposed();
    final token = _nextToken++;
    _asked(token, source);
    try {
      return await _answer(
        () => _previews._api.showPreview(_id, token, source.params, seconds),
        token: token,
      );
    } finally {
      _answered(token);
    }
  }

  /// Plays on the native side's own clock. The play answered is a future that completes, with the clock a playhead
  /// follows, when the frame at [from] is taken, shown or not: a `gpu` present may show none of it, and a surface that
  /// never shows would otherwise leave this waiting for ever. Such a frame is told to nobody, and `handle.shown` keeps
  /// the picture before it: what the texture shows, `handle.status` and [PreviewStats.drawn] say. That clock is
  /// `handle.playback` until the play ends, as [PreviewHandle.playback] says when that is, and never resumes by itself.
  /// A long job the engine runs, such as an export, ends no play: the frames chosen meanwhile are skipped, each counted
  /// in [PreviewStats.replaced], while the texture keeps its picture and the clock runs on, and the next one drawn is
  /// the one the clock has come to, but for one that waited behind the job, as the class says. A play asked meanwhile
  /// completes with its first frame drawn after the job.
  /// Where the engine refused a frame of it for anything else, that refusal ends it and is told as the status's error
  /// ([PreviewStatus.error]), which a listener of the status hears however soon a newer frame clears it.
  /// [reportShown] false stops pushing `handle.shown` during the play. Rates of 0.5 and 2, [until] and [loop] have been
  /// measured on the iPhone only, and a negative rate on neither phone.
  ///
  /// Its future fails with an [InvalidParamsException] for a [framesPerSecond] that is not above zero, a number that is
  /// not finite, and a [from], [until] or [rate] that reaches a frame, or a speed, beyond what the native clocks hold,
  /// and with a [CraftException] when the first frame cannot be drawn.
  PreviewPlay play(
    PreviewSource source, {
    required double from,
    required double framesPerSecond,
    double rate = 1,
    double? until,
    bool loop = false,
    bool reportShown = true,
  }) {
    try {
      _refuseDisposed();
      _refusePlay(
        from: from,
        framesPerSecond: framesPerSecond,
        rate: rate,
        until: until,
      );
    } on CraftException catch (refusal, trace) {
      // The preview is not asked for it, so it takes no play's place and there is nothing of it to stop.
      return PreviewPlay._(Future.error(refusal, trace), source, currentShown);
    }
    final token = _nextToken++;
    Future<PreviewShown?> stop() =>
        _stop(() => _previews._api.stopPlay(_id, token), over: token + 1);
    return PreviewPlay._(
      _start(
        token,
        source,
        PreviewPlayMessage(
          from: from,
          framesPerSecond: framesPerSecond,
          rate: rate,
          until: until,
          loop: loop,
          reportShown: reportShown,
        ),
        stop,
      ),
      source,
      stop,
    );
  }

  /// Refuses a play the native clocks cannot hold: see [play].
  void _refusePlay({
    required double from,
    required double framesPerSecond,
    required double rate,
    required double? until,
  }) {
    if (!(framesPerSecond.isFinite && framesPerSecond > 0)) {
      throw _refused('framesPerSecond is $framesPerSecond: it must be above 0');
    }
    refusePlayNumbers(from: from, rate: rate, until: until);
    // The native clocks hold a frame number as a 64-bit whole number, and a number past it ends an app on iOS: so a
    // play's frames, and the frames its rate passes in a second, stay far inside it.
    for (final (name, value) in [('from', from), ('until', until)]) {
      if (value != null && (value * framesPerSecond).abs() > _mostFrames) {
        throw _refused(
          '$name is $value: at $framesPerSecond frames a second that is '
          'beyond $_mostFrames frames',
        );
      }
    }
    // The clocks multiply the time a play has run by its rate before they multiply by its frames a second, so a rate
    // alone must stay finite in that product however small the frames a second are.
    if ((rate * framesPerSecond).abs() > _mostFramesPerSecond) {
      throw _refused(
        'rate is $rate: at $framesPerSecond frames a second that passes '
        'more than $_mostFramesPerSecond frames a second',
      );
    }
  }

  /// Asks the preview for the play of [token] as [play] says, and answers its clock, whose own stop is [stop].
  Future<PreviewPlayback> _start(
    int token,
    PreviewSource source,
    PreviewPlayMessage play,
    Future<PreviewShown?> Function() stop,
  ) async {
    _asked(token, source);
    try {
      final started = await _previews._crossing(
        () => _read(
          () => _previews._api.playPreview(_id, token, source.params, play),
          (started) => started.released,
          token: token,
        ),
      );
      final playback = PreviewPlayback(
        source: source,
        startMicros: started.startMicros,
        from: play.from,
        framesPerSecond: play.framesPerSecond,
        until: play.until,
        rate: play.rate,
        loop: play.loop,
        stop: stop,
      );
      _follow(token, playback);
      return playback;
    } finally {
      _answered(token);
    }
  }

  /// Holds [playback], the play of [token] whose start was just answered, as the one under way until the native side
  /// answers that it has ended, which is all that takes it from there but for a newer play and the dispose. Its end is
  /// asked for only now, so nothing that ended it can be heard before its start was, and a play that is over by now is
  /// answered at once.
  void _follow(int token, PreviewPlayback playback) {
    if (_disposal != null || token < _playsFrom) {
      return;
    }
    _playsFrom = token;
    handle._playback.value = playback;
    _held = (token, _letGoAtItsEnd(token, playback));
  }

  Future<void> _letGoAtItsEnd(int token, PreviewPlayback playback) async {
    try {
      await _previews._crossing(
        () => _whole(() => _previews._api.awaitPlayEnd(_id, token)),
      );
    } on CraftException {
      // A preview the native side does not hold any more plays nothing, and one that answers what this version cannot
      // read says no more of the play: an app that took it for one under way would wait for ever.
    }
    if (identical(handle._playback.value, playback)) {
      handle._playback.value = null;
    }
  }

  /// Stops whatever plays, whoever asked it; completes with the last frame drawn, once `handle.playback` has let go of
  /// what was stopped. Later reports of that play are dropped. A play asked before the stop does not start, unless its
  /// first frame is being drawn as the stop comes, which starts it where it lands; a play asked after the stop is not
  /// stopped. Whoever means one play stops that one: [PreviewPlay.stop], or [PreviewPlayback.stop] once it has started.
  ///
  /// A long job the engine runs, such as an export, holds up none of these stops, but where a frame of the play waits
  /// behind the job, as the class says.
  Future<PreviewShown?> stop() {
    // A token of its own: every request made before the stop has a lower one, and every one made after a higher.
    final token = _nextToken++;
    return _stop(() => _previews._api.stopPreview(_id, token), over: token);
  }

  /// What [call], a stop, answers: every play with a token below [over] is over once it has. The end of the one
  /// `handle.playback` holds is still its own to say, since a stop that found it over is answered before what ended it
  /// is told.
  Future<PreviewShown?> _stop(
    Future<PreviewAnswerMessage> Function() call, {
    required int over,
  }) async {
    _refuseDisposed();
    final last = await _answer(call, anyFrame: true);
    if (over > _playsFrom) {
      _playsFrom = over;
    }
    if (_held case (final token, final gone) when token < _playsFrom) {
      await gone;
    }
    return last;
  }

  /// The newest report, on the app's own schedule.
  Future<PreviewShown?> currentShown() async {
    _refuseDisposed();
    return _answer(() => _previews._api.shownPreview(_id), anyFrame: true);
  }

  /// Asks a texture size in physical pixels, at most [maxPreviewSide] a side and [maxPreviewPixels] in all: a larger
  /// size fails with an [InvalidParamsException] naming it and the limit, and the size in use is left as it was. The
  /// size in use is `handle.pixelSize`. The next frame is drawn at it into the same texture. Completes when the size
  /// in use is set.
  Future<void> setPixelSize(Size pixelSize) async {
    _refuseDisposed();
    // One at a time, in the order they were asked: the native side answers a channel's calls on many threads,
    // and of two sizes that crossed together the older could otherwise be the one in use.
    final earlier = _sizing;
    final asked = Completer<void>();
    _sizing = asked.future;
    try {
      await earlier;
      if (_disposal != null) {
        return;
      }
      final inUse = await _unlessOvertaken<PreviewSizeMessage?>(
        () => _read(
          () => _previews._api.sizePreview(_id, _sizeMessage(pixelSize)),
          (_) => const <int>[],
        ),
        null,
      );
      if (inUse != null && _disposal == null) {
        handle._pixelSize.value = _size(inUse);
      }
    } finally {
      asked.complete();
    }
  }

  /// Ends every play and lets the texture go; later calls answer a typed error. Completes once the native side has
  /// ended the preview. On iOS a preview that started on the GPU feed answers whether its target, the engine's preview
  /// into a buffer, was let go, by the one operation that let it go: the parent's end asked for it, where it was the
  /// engine's last preview on the GPU (at its dispose, or as it moved to frames); otherwise the engine's end, where the
  /// engine was being shut down; otherwise none, and it completes at once, as another preview still holds the target.
  /// It fails with that operation's refusal, once; a shut down's own result is the shut down's. An engine that runs a
  /// long job, such as an export, lets the target go once the job has ended, which this does not wait for, but where a
  /// frame waits behind the job, as the class says. The preview is disposed either way, and disposing again does
  /// nothing more, even from a listener told of the disposal, which joins it.
  ///
  /// A call asked before the dispose and not answered by then answers as if it had not been done: `show`, `stop`
  /// and `currentShown` with null, `setPixelSize` with the size left as it was; a `play` that had not started
  /// fails.
  Future<void> dispose() {
    if (_disposal case final Future<void> running) return running;
    // Held before the dispose tells anyone, so a listener that disposes as it hears the disposed status joins this
    // dispose, and finds the preview disposed.
    final Completer<void> done = Completer<void>();
    _disposal = done.future;
    done.complete(_dispose());
    return done.future;
  }

  Future<void> _dispose() async {
    // A disposed preview keeps the feed that drew the last frame it showed.
    handle._status.value = PreviewStatus(
      PreviewState.disposed,
      feed: handle._status.value.feed,
    );
    handle._playback.value = null;
    // From here on nothing the native side tells or answers names this preview or a source of its.
    _previews._controllers.remove(_id);
    _sources.clear();
    try {
      await _previews._crossing(
        () => _whole(() => _previews._api.endPreview(_id)),
      );
    } on Object {
      // The refusal is told by this dispose alone: the native side holds nothing of the preview any more, so a later
      // dispose finds it disposed.
      _disposal = Future<void>.value();
      rethrow;
    }
  }

  void _refuseDisposed() {
    if (_disposal != null) {
      throw ownWords('disposed: the preview has been disposed');
    }
  }

  /// What [call] answers, or [overtaken] when it fails after the dispose: the dispose overtook a call asked before
  /// it, which then found no preview natively to answer for and was not done.
  Future<T> _unlessOvertaken<T>(Future<T> Function() call, T overtaken) async {
    try {
      return await _previews._crossing(call);
    } on CraftException {
      if (_disposal != null) {
        return overtaken;
      }
      rethrow;
    }
  }

  void _asked(int token, PreviewSource source) {
    _sources[token] = source;
    _asking.add(token);
  }

  void _answered(int token) {
    _asking.remove(token);
    _forget();
  }

  /// The frame [call], asked under [token] where it has one, answers, as [_taken] makes it, or null where it has none or
  /// the dispose overtook it. [anyFrame] marks a stop or a question for the newest frame, whose answer may name any
  /// frame the native side still shows: while one waits, no source is let go of.
  Future<PreviewShown?> _answer(
    Future<PreviewAnswerMessage> Function() call, {
    int? token,
    bool anyFrame = false,
  }) async {
    if (anyFrame) _answeringAny++;
    try {
      final answer = await _unlessOvertaken(
        () => _read(call, (answer) => answer.released, token: token),
        null,
      );
      return _taken(answer?.shown);
    } finally {
      if (anyFrame) _answeringAny--;
      _forget();
    }
  }

  /// What [call], asked under [token] where it has one, comes to: where Dart takes the outcome of every call whose
  /// answer names requests let go of. Those are let go of as [_forget] allows, and a refusal lets the source of [token]
  /// go at once, since a request the native side refuses never becomes its (see `PreviewAnswerMessage`).
  Future<T> _read<T>(
    Future<T> Function() call,
    List<int> Function(T answer) released, {
    int? token,
  }) => _whole(() async {
    final T answer;
    try {
      answer = await call();
    } on PlatformException {
      _sources.remove(token);
      rethrow;
    }
    _letGo.addAll(released(answer).toList(growable: false));
    return answer;
  });

  /// What [call] answers, read whole where it is read, so that a wrong shape is its own (see [readReply]): the one way
  /// a call of this preview is read, whether its answer carries anything or not.
  Future<T> _whole<T>(Future<T> Function() call) => readReply(
    'the bridge answered a preview call in a way this version cannot read',
    call,
  );

  /// Lets go of the sources of the requests the native side let go of, but for one whose own call still waits, and of
  /// none while a stop or a question for the newest frame waits.
  void _forget() => _letGo.removeWhere((token) {
    final free = _answeringAny == 0 && !_asking.contains(token);
    if (free) {
      _sources.remove(token);
    }
    return free;
  });

  /// [frame] as an app is handed it, which becomes `handle.shown` when it is newer than what that holds; null where
  /// there is none or its source is let go of.
  PreviewShown? _taken(PreviewShownMessage? frame) {
    final source = _sources[frame?.token];
    if (frame == null || source == null) {
      return null;
    }
    final shown = PreviewShown(
      source: source,
      seconds: frame.seconds,
      presentedMicros: frame.presentedMicros,
    );
    if (frame.drawn > _drawn) {
      _drawn = frame.drawn;
      handle._shown.value = shown;
    }
    return shown;
  }

  /// Takes what the native side tells of this preview. A preview that is disposed is told nothing: its bridge
  /// no longer knows it.
  void _told(PreviewEventMessage event) {
    if (event.size case final size?) {
      handle._pixelSize.value = _size(size);
    }
    if (event.status case final status?) {
      handle._status.value = _status(status);
    }
    _taken(event.shown);
    if (event.stats case final stats?) {
      handle._stats.value = PreviewStats(
        drawn: stats.drawn,
        replaced: stats.replaced,
        late: stats.late,
        renderMillis: stats.renderMillis,
      );
    }
  }
}

/// The previews of one bridge: the one place the bridge's preview calls are made, and where what the native side
/// tells unasked finds the controller it is for.
///
/// An app never makes one: [PreviewController.create] reaches the one its engine's bridge holds.
final class Previews {
  /// The previews made through the bridge's own API, whose calls fail as its crossing says, hearing the native
  /// side's own reports, for the Dart isolate its session names.
  Previews(this._api, this._crossing, this._session);

  final CraftBridgeApi _api;
  final Future<T> Function<T>(Future<T> Function() call) _crossing;
  final int _session;
  final Map<int, PreviewController> _controllers = {};
  StreamSubscription<PreviewEventMessage>? _listening;

  Future<PreviewController> _create(CraftEngine engine, Size pixelSize) async {
    // Listening comes first, so that nothing a new preview tells is sent before anybody hears it.
    _listening ??= previewEvents().listen(
      (event) => _controllers[event.preview]?._told(event),
      // A stream that fails has nothing to tell: every call still answers for itself.
      onError: (Object _) {},
    );
    final made = await _crossing(
      () => readReply(
        'the bridge answered a preview in a way this version cannot read',
        () => _api.createPreview(
          _session,
          engine.handle,
          _sizeMessage(pixelSize),
        ),
      ),
    );
    final controller = PreviewController._(
      this,
      made.preview,
      PreviewHandle._(made.textureId, _feed(made.feed), _size(made.size)),
    );
    _controllers[made.preview] = controller;
    return controller;
  }
}

/// The most pixels a side is asked: more than any texture has, so that a size past it, an endless one included,
/// is still a number the native side counts with.
const int _mostPixels = 1 << 24;

/// The furthest frame a play may start or end at, and the most frames its rate may pass in a second.
const int _mostFrames = 1000000000000;
const int _mostFramesPerSecond = 1000000;

/// The fastest a play may run, either way, as a multiple of its own speed. A play's route may weigh its own
/// numbers against it before handing anything to the preview, as [refusePlayNumbers] does.
const int maxPlayRate = 1000000;

int _pixels(double length) =>
    length.isNaN ? 1 : length.clamp(1, _mostPixels.toDouble()).round();

PreviewSizeMessage _sizeMessage(Size size) => PreviewSizeMessage(
  width: _pixels(size.width),
  height: _pixels(size.height),
);

Size _size(PreviewSizeMessage size) =>
    Size(size.width.toDouble(), size.height.toDouble());

PreviewFeed _feed(PreviewFeedMessage feed) => switch (feed) {
  PreviewFeedMessage.frame => PreviewFeed.frame,
  PreviewFeedMessage.gpu => PreviewFeed.gpu,
};

PreviewStatus _status(PreviewStatusMessage status) {
  final failure = status.failure;
  final feed = status.feed;
  return PreviewStatus(
    switch (status.state) {
      PreviewStateMessage.starting => PreviewState.starting,
      PreviewStateMessage.ready => PreviewState.ready,
      PreviewStateMessage.lost => PreviewState.lost,
      PreviewStateMessage.unavailable => PreviewState.unavailable,
    },
    error: failure == null
        ? null
        : CraftException.fromReport(
            kind: failure.kind,
            message: failure.message,
            details: {
              'detail': ?failure.detail,
              'command': ?failure.command,
              'step': ?failure.step,
              'reason': ?failure.reason,
            },
          ),
    feed: feed == null ? null : _feed(feed),
  );
}

InvalidParamsException _refused(String words) =>
    InvalidParamsException(words, message: words);

/// Refuses a play's numbers that stand wrong by themselves, on whatever clock the play will run: a [from], [rate]
/// or named [until] that is no finite number, and a [rate] past [maxPlayRate] either way. These are all a play
/// can be refused for before its composition is known, so a route to a play that reads or changes something before
/// handing the play over asks this itself, first: a play refused for its own numbers then leaves whatever was
/// playing before it playing. [PreviewController.play] asks it too, whatever asked it has asked before.
void refusePlayNumbers({
  required double from,
  required double rate,
  double? until,
}) {
  for (final (name, value) in [
    ('from', from),
    ('rate', rate),
    ('until', until),
  ]) {
    if (value != null && !value.isFinite) {
      throw _refused('$name is $value: it must be a finite number');
    }
  }
  if (rate.abs() > maxPlayRate) {
    throw _refused(
      'rate is $rate: it must be no more than $maxPlayRate either way',
    );
  }
}
