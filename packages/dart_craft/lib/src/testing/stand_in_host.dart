// The stand-in host of the bridge: what a test says the native side answers, and what it was called with.
//
// It is the one definition of such a host. The core's own tests script it in the bridge's words, through its `handlers`
// and `calls`, which nothing outside this package may name; a package built on `dart_craft` scripts it in the words of
// `CraftEngine`, so a change of what a call carries across the bridge changes no test of that package's.
//
// It imports no test framework. A library of the package that imported one would make it a dependency of the package,
// and every app that depends on the package would then resolve it and the exact versions it pins, whether the app
// imports this library or not. So a test hands over the one thing of its framework a host needs.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:meta/meta.dart';

import '../craft_engine.dart';
import '../craft_exception.dart';
import '../folders.dart';
import '../frames.dart';
import '../generated/bridge.g.dart';
import '../gpu_choice.dart';
import '../jobs.dart';
import '../json_decoding.dart';
import '../json_values.dart';
import '../native_blocks.dart';
import '../preview.dart';
import '../progress.dart';
import '../recovery.dart';
import '../tasks.dart';

const _codec = CraftBridgeApi.pigeonChannelCodec;

/// What every host method's channel name begins with.
const channelPrefix = 'dev.flutter.pigeon.dart_craft.CraftBridgeApi.';

/// The channel the native side reports every job's progress on.
const _jobEvents = 'dev.flutter.pigeon.dart_craft.CraftBridgeEvents.jobEvents';

/// The channel the native side reports every preview's stand, drawn frames, counts and size on.
const _previewEvents =
    'dev.flutter.pigeon.dart_craft.CraftBridgeEvents.previewEvents';

/// The channel the native side tells every engine's background tasks on.
const _taskEvents =
    'dev.flutter.pigeon.dart_craft.CraftBridgeEvents.taskEvents';

/// Every host method of the bridge, in the order its definition writes them.
const hostMethods = [
  'beginSession',
  'appDefaultFolders',
  'startEngine',
  'boundTaskWords',
  'runningEngines',
  'request',
  'mcp',
  'recovery',
  'shutDown',
  'reserveJob',
  'runJob',
  'cancelJob',
  'sayJobSystemHeld',
  'listJobs',
  'awaitJob',
  'forgetJob',
  'frame',
  'createPreview',
  'showPreview',
  'playPreview',
  'awaitPlayEnd',
  'stopPlay',
  'stopPreview',
  'shownPreview',
  'sizePreview',
  'endPreview',
];

/// The host methods whose answer is a reply: a test says it as the bytes, and the stand-in sends them as the
/// [ReplyMessage] the real host sends below its size, so a test that holds a block says [ReplyMessage] itself.
const replyMethods = {'request', 'mcp', 'runJob', 'awaitJob'};

/// How a test binding's messenger is told what answers a channel: `setMockMessageHandler` of `flutter_test`'s
/// `TestDefaultBinaryMessenger`, handed over as it is.
typedef SetMockMessageHandler =
    void Function(String channel, MessageHandler? handler);

/// A start: the `noun` it names, the `folders` the engine is to start in, or `null` for the platform's own, and the
/// `gpu` it asks for.
typedef StartCall = ({String noun, Folders? folders, GpuChoice gpu});

/// A request made of the engine `handle`: its `method`, and its `params` as the JSON text that crossed.
typedef RequestCall = ({int handle, String method, String params});

/// A `line` of the MCP transport handed to the engine `handle`, as the text that crossed: the one
/// [CraftEngine.mcp] was given, or the message [CraftEngine.mcpJson] wrote.
typedef McpCall = ({int handle, String line});

/// A job started on the engine `handle`: the `id` the stand-in gave it, its `method`, its `params` as the JSON text
/// that crossed, and whether it was started held by a task of the system (`systemHeld`).
typedef JobCall = ({
  int handle,
  int id,
  String method,
  String params,
  bool systemHeld,
});

/// A word said of the job `id` while it runs: that a task of the system holds the app for it from there on, or, where
/// `held` is `false`, that none does any longer.
typedef SystemHeldCall = ({int id, bool held});

/// A frame asked of the engine `handle`: its `params` as the JSON text that crossed, and the `layout` it was asked for
/// in ([CraftEngine.frameBytes] asks for premultiplied pixels, [CraftEngine.frameRgba] for straight ones,
/// [CraftEngine.framePng] for a PNG file).
typedef FrameCall = ({int handle, String params, FrameLayout layout});

/// An engine the native side holds, as [CraftEngine.running] lists it: its `handle` and its `noun`.
typedef HeldEngine = ({int handle, String noun});

/// A job the native side holds, as [CraftEngine.jobs] lists it: its `id`, the engine `handle` it runs on and its
/// `method`.
typedef HeldJob = ({int id, int handle, String method});

/// A preview asked of the engine `handle`, at `width` by `height` pixels.
typedef PreviewCreateCall = ({int handle, int width, int height});

/// A frame asked of the preview `preview` at the composition time `seconds`, its `source` the JSON text that crossed.
typedef PreviewShowCall = ({int preview, String source, double seconds});

/// A play asked of the preview `preview`, its `source` the JSON text that crossed and the rest as
/// [PreviewController.play] was given it.
typedef PreviewPlayCall = ({
  int preview,
  String source,
  double from,
  double framesPerSecond,
  double rate,
  double? until,
  bool loop,
  bool reportShown,
});

/// A size asked of the preview `preview`, in pixels.
typedef PreviewSizeCall = ({int preview, int width, int height});

/// What making a preview answers: the `textureId` of its texture, the `feed` that fills it, and the size in use, which
/// need not be the one asked for.
typedef PreviewMade = ({
  int textureId,
  PreviewFeed feed,
  int width,
  int height,
});

/// A frame put into a preview's texture: the composition time `seconds` it is of, and when it was put there, on the
/// clock of [PreviewShown.presentedMicros].
typedef PreviewDrawn = ({double seconds, int presentedMicros});

/// How a play started: when the pacer chose its first frame, on the clock of [PreviewPlayback.startMicros].
typedef PreviewStarted = ({int startMicros});

/// What the native side tells of a preview unasked: any of where it stands, a frame it drew, its counts and its size in
/// use.
final class PreviewReport {
  /// A report of the preview [preview], telling what is given and nothing else.
  const PreviewReport({
    required this.preview,
    this.status,
    this.endsPlay = true,
    this.shown,
    this.stats,
    this.size,
  });

  /// The preview the report is of, by the number its calls name it by.
  final int preview;

  /// Where the preview stands, and why, as [PreviewHandle.status] comes to hold it.
  final PreviewStatus? status;

  /// Whether the refusal [status] carries is of a frame of the play under way, which ends it.
  ///
  /// `false` is for the refusal of another request, after which a real preview plays on: the picture drawn again at a
  /// new size, which the engine refused, or a show whose frame lost the preview its surface or device. A
  /// [BusyException] ends no play whatever this says, as a real preview skips a frame the engine is too busy for.
  final bool endsPlay;

  /// A frame the preview draws, as [PreviewHandle.shown] comes to hold it.
  final PreviewDrawn? shown;

  /// The preview's counts, as [PreviewHandle.stats] comes to hold them, but for [PreviewStats.drawn]: the host counts
  /// the frames it drew.
  final PreviewStats? stats;

  /// The texture's size in use, as [PreviewHandle.pixelSize] comes to hold it.
  final Size? size;
}

/// A refusal in the native side's own words, which no [CraftException] a script throws is the report of.
final class _NativeRefusal implements Exception {
  const _NativeRefusal(this.code, this.message);

  final String code;
  final String message;
}

/// A play a preview was asked for, until it is over.
final class _HeldPlay {
  _HeldPlay(this.token, {required this.reportShown, required this.firstShown});

  final int token;
  final bool reportShown;

  /// Whether the surface shows the frame the play starts from.
  final bool firstShown;

  /// Completed with what it is answered with once its first frame is drawn, or with what it failed with before that.
  final started = Completer<PreviewStartMessage>();

  /// Completed as it is over, whatever ended it.
  final ended = Completer<void>();
}

/// One preview as the host holds it: the part of a real one that decides what a call answers. The tokens, by which Dart
/// numbers what it asks of a preview, are the bridge's own, and no script is shown one.
final class _HeldPreview {
  int _drawn = 0;

  /// The token of the last request the host took, shown or not: the picture it draws again unasked. A show whose
  /// script draws nothing, and a play's first frame the surface showed nothing of, are taken all the same.
  int? _redraw;

  /// The tokens of the calls the host has answered that no answer has said it let go of.
  final Set<int> _handed = {};
  bool _isDrawing = false;

  /// Told whether it is drawn, the show that waits for the one that is being drawn; a newer one takes its place.
  Completer<bool>? _waiting;

  _HeldPlay? _play;

  /// The newest play asked for, over or not: Dart asks for its end once its start is answered, by when it may be over.
  _HeldPlay? _newest;

  /// Where the preview was last told to stand: a real one tells its status only as it changes.
  PreviewStatusMessage _stands = PreviewStatusMessage(
    state: PreviewStateMessage.starting,
  );

  /// The frame last drawn, as it was told then: what asks for it draws nothing, so it keeps its own token and count.
  PreviewShownMessage? get last => _last;
  PreviewShownMessage? _last;

  /// How many frames were drawn.
  int get drawn => _drawn;

  /// Puts [frame], which was asked for under [token], into the texture.
  PreviewShownMessage _draw(int token, PreviewDrawn frame) {
    _redraw = token;
    return _last = PreviewShownMessage(
      token: token,
      seconds: frame.seconds,
      presentedMicros: frame.presentedMicros,
      drawn: ++_drawn,
    );
  }

  /// What a call is answered with, as a real preview answers: [frame], where it has one, and what [_released] lets go
  /// of, with [asked], the token of the call answered where it has one.
  PreviewAnswerMessage reply(PreviewShownMessage? frame, {int? asked}) =>
      PreviewAnswerMessage(shown: frame, released: _released(asked));

  /// The requests let go of, as the bridge's `PreviewAnswerMessage` defines them: [asked] is handed over first, so a
  /// refused call's never is; then every token handed over that is no longer the frame shown, the picture drawn again
  /// or the play is let go of.
  List<int> _released(int? asked) {
    if (asked != null) {
      _handed.add(asked);
    }
    final held = {_last?.token, _redraw, _play?.token};
    final released = [..._handed.where((token) => !held.contains(token))];
    _handed.removeAll(released);
    return released;
  }

  /// Draws the frame [script] answers, asked for under [token], once no other is being drawn, and answers with it:
  /// with no frame when a newer show took its turn, or when the script drew none, which takes the request all the
  /// same.
  Future<PreviewAnswerMessage> show(
    int token,
    FutureOr<PreviewDrawn?> Function() script,
  ) async {
    return reply(await _shown(token, script), asked: token);
  }

  Future<PreviewShownMessage?> _shown(
    int token,
    FutureOr<PreviewDrawn?> Function() script,
  ) async {
    if (_isDrawing) {
      _waiting?.complete(false);
      final turn = _waiting = Completer<bool>();
      if (!await turn.future) {
        return null;
      }
    }
    _isDrawing = true;
    try {
      final frame = await script();
      if (frame == null) {
        _redraw = token;
        return null;
      }
      return _draw(token, frame);
    } finally {
      final next = _waiting;
      _waiting = null;
      // Kept for the next, so that nothing asked before it begins is drawn first.
      _isDrawing = next != null;
      next?.complete(true);
    }
  }

  /// Plays as [play] asks, under [token], in the place of the play before it, and answers the moment [script] says it
  /// started at, with its first frame taken, shown where [firstShown] says so.
  Future<PreviewStartMessage> play(
    int token,
    PreviewPlayCall play,
    FutureOr<PreviewStarted> Function() script, {
    required bool firstShown,
  }) {
    endPlay('a newer play replaced it');
    final starting = _newest = _play = _HeldPlay(
      token,
      reportShown: play.reportShown,
      firstShown: firstShown,
    );
    unawaited(_start(starting, play, script));
    return starting.started.future;
  }

  Future<void> _start(
    _HeldPlay starting,
    PreviewPlayCall play,
    FutureOr<PreviewStarted> Function() script,
  ) async {
    try {
      final (:startMicros) = await script();
      if (!identical(_play, starting)) {
        return;
      }
      final clock = PreviewPlayback(
        source: PreviewSource(utf8.encode(play.source)),
        startMicros: startMicros,
        from: play.from,
        framesPerSecond: play.framesPerSecond,
        until: play.until,
        rate: play.rate,
        loop: play.loop,
      );
      if (starting.firstShown) {
        _draw(starting.token, (
          seconds: clock.timeAt(startMicros),
          presentedMicros: startMicros,
        ));
      } else {
        _redraw = starting.token;
      }
      starting.started.complete(
        PreviewStartMessage(
          startMicros: startMicros,
          released: _released(starting.token),
        ),
      );
    } on Object catch (failure, trace) {
      if (identical(_play, starting)) {
        starting.started.completeError(failure, trace);
        endPlay('it was refused');
      }
    }
  }

  /// Completes once the play of [token] is over: one that is not the newest is, since a newer took its place.
  Future<void> playEnd(int token) async {
    final asked = _newest;
    if (asked != null && asked.token == token) {
      await asked.ended.future;
    }
  }

  /// Ends the play under way, for [why]: one that has not started never does. A [token] names the one play that is to
  /// end, and leaves any other under way.
  void endPlay(String why, {int? token}) {
    if (token == null || _play?.token == token) {
      _takePlay(why)?.ended.complete();
    }
  }

  /// Takes the play under way away, for [why], and answers it: its end is told by whoever took it.
  _HeldPlay? _takePlay(String why) {
    final ending = _play;
    _play = null;
    if (ending != null && !ending.started.isCompleted) {
      ending.started.completeError(
        _NativeRefusal(
          'preview-play-ended',
          'the play ended before its first frame was drawn: $why',
        ),
      );
    }
    return ending;
  }

  /// Draws [frame], which no call asked for: the play's under way, or else the texture's own picture drawn again.
  /// Answers it when it is told, which a play that reports no frame tells none of.
  PreviewShownMessage? drawUnasked(PreviewDrawn frame) {
    final playing = _play;
    if (playing != null && playing.started.isCompleted) {
      final drawn = _draw(playing.token, frame);
      return playing.reportShown ? drawn : null;
    }
    return switch (_redraw) {
      final again? => _draw(again, frame),
      null => throw StateError(
        'the preview draws no frame unasked: nothing plays, and nothing was drawn that it would draw again',
      ),
    };
  }

  /// Takes in that the preview comes to stand where [status] says, which ends a play under way unless it can go on: a
  /// refusal ends it where [endsPlay] says that it is of the play's own frame, unless the engine was busy. Answers the
  /// play it ended, whose end is told once the status has been, as a real one tells the two.
  _HeldPlay? stands(
    PreviewStatus status, {
    required bool endsPlay,
  }) => switch (status) {
    PreviewStatus(state: PreviewState.unavailable) => _takePlay(
      'the engine has ended',
    ),
    PreviewStatus(state: PreviewState.lost, error: null) => _takePlay(
      'the platform took the surface',
    ),
    // A refusal, whatever state it is told with: a play that has shown no frame yet leaves its preview starting, or
    // lost. A play that has not started is refused by its own call, so a refusal told is not its.
    PreviewStatus(:final error?)
        when endsPlay &&
            error is! BusyException &&
            (_play?.started.isCompleted ?? false) =>
      _takePlay('a frame of it was refused'),
    _ => null,
  };

  /// [status] as it is told, or `null` where the preview stands there already.
  PreviewStatusMessage? tells(PreviewStatusMessage status) {
    if (status == _stands) {
      return null;
    }
    return _stands = status;
  }

  /// Ends the preview: nothing is drawn from here on.
  void end() {
    endPlay('the preview has ended');
    _waiting?.complete(false);
    _waiting = null;
  }
}

/// A stand-in for the native side of the bridge, so that a test starts an engine, calls it and reads what crossed with
/// no device and no engine.
///
/// ```dart
/// final host = StandInHost()
///   ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
///   ..onStart((start) => 7)
///   ..onRequest((request) => '{"id":3}');
/// final engine = await CraftEngine.start('myapp');
/// ```
///
/// **Scripting a call.** Each member named `on…` says what one kind of call answers. Its closure is handed each call
/// as it crossed, and what it answers is the answer, at once or when its future completes. Scripting a kind again
/// replaces what it answered before. A [CraftException] the closure throws is a refusal: it crosses as the native
/// side's refusals do, and the call fails with that type, message and fields. Anything else it throws is the test's own
/// mistake and no answer of an engine: the call throws it as it is, and a job's result fails with it in its words. A
/// kind that was never scripted answers nothing, as an app with no native side does: the call fails with an
/// [InternalErrorException] whose message begins `channel-error`.
///
/// **Reading what was called.** [starts], [requests], [mcpLines], [jobs], [frames], [cancels], [systemHeldWords],
/// [recoveries] and [shutDowns] hold every call of their kind in the order it was made, scripted or not, and so, for
/// the calls of a preview, do [previewCreates], [previewShows], [previewPlays], [previewStops], [previewPlayStops],
/// [previewShownCalls], [previewSizes] and [previewEnds].
///
/// **What a real host does that this does not.** Of an engine it refuses nothing of its own: the script is all there is.
///
/// - *Refusals.* A real host refuses a noun no plugin registered and a call of an engine that is not running, each with
///   an [InternalErrorException] whose message begins `unknown-noun` or `not-started`, and a reply longer than
///   [maxReplyBytes] with a [ReplyTooLargeException]. Here such a call is answered what its script answers, so a test
///   of one of these throws it from the closure.
/// - *Order and threads.* A real host answers calls on other threads, so two under way can be answered in either order.
///   Here each closure runs on the test's own isolate, in the order the calls were made, a preview's show once the one
///   before it is drawn, and the answers come in the order the closures finish.
/// - *Memory.* A real host sends a reply longer than [nativeReplyBytes] as native memory; here every reply crosses as
///   bytes, and a frame alone as native memory, as a real one does.
/// - *Previews.* A real preview draws, and tells what it draws. Here a frame is drawn where a script or a test says one
///   is: by the answer of [onPreviewShow]; as a play starts, the frame it starts from; and by a [reportPreview] that
///   tells one, as each later frame of a play is told. Where a preview stands, its counts and its size are told by
///   [reportPreview] alone, so one stays [PreviewState.starting] until a test reports otherwise. What a preview answers
///   is a real one's: shows are drawn one at a time, a newer one takes the place of the one that waits, and a stop draws
///   nothing. But the frames of a play here wait for no show that is being drawn, and take the place of none that waits;
///   and a preview that was reported lost or unavailable goes on answering its scripts, where a real one whose surface
///   the platform took holds a show until it is back and refuses a play, and one whose engine has ended refuses both.
final class StandInHost {
  /// The host that answers now, with what it was given the channels through: at most one has them.
  static ({StandInHost host, SetMockMessageHandler setHandler})? _installed;

  /// How many turns of the microtask queue a report is waited for. One that is heard is heard in three.
  static const _turnsToHear = 100;

  /// The hosts that began a session, by its number, each held weakly: a block is the host's that answered it, and the
  /// host that answers now is not always that one. A host a test has done with is let go of by the collector, though a
  /// session it began lives as long as the isolate does.
  static final Map<int, WeakReference<StandInHost>> _beganBy = {};

  /// What takes a block for a session, which is a C function: the native side tells Dart where it is, and Dart calls
  /// it before it reads a byte of a block. The one function serves every host, which it finds by the session, so no
  /// host is kept by it: a function that is made for a host holds the host, and its calls, for as long as the isolate
  /// lives. A host that is gone has nobody to ask and refuses nothing: an answer of it can still be on its way, and
  /// its block is whoever's it reaches.
  static final NativeCallable<Int32 Function(Int64, Int64)> _take =
      NativeCallable.isolateLocal((int session, int block) {
        final host = _beganBy[session]?.target;
        host?.taken.add((session, block));
        return host?.has(block) ?? true ? 1 : 0;
      }, exceptionalReturn: 0)..keepIsolateAlive = false;

  /// A host that answers nothing until it is scripted, and stands in for nothing until it is installed.
  StandInHost() {
    // What Dart asks of its own accord is no call of a test's, and no test scripts it.
    _on('beginSession', (_) => begun);
    _on(
      'awaitPlayEnd',
      (arguments) =>
          _preview(arguments[0]! as int).playEnd(arguments[1]! as int),
    );
    _on('boundTaskWords', (arguments) {
      _taskBound = (words: arguments[0]! as int, bytes: arguments[1]! as int);
      return null;
    });
  }

  /// The bound of the task words Dart gave last, or `null` before it gave one.
  ({int words, int bytes})? _taskBound;

  /// The bound of the task words that stood each time Dart began to listen to them, `null` where it had given none: a
  /// real host refuses a listener then.
  ///
  /// @nodoc
  @internal
  final List<({int words, int bytes})?> taskListens = [];

  int _lastJob = 0;
  bool _isListenedTo = false;
  bool _tasksHeard = false;
  bool _previewsHeard = false;
  int _previewListens = 0;
  int _previewsMade = 0;
  final Map<int, _HeldPreview> _previews = {};

  /// What each host method answers, by its name in the bridge: the arguments the call carried, and the list Pigeon's
  /// reply carries, one value for a result and the three of [failure] for a refusal. A method with no handler
  /// answers nothing, as a channel nobody listens on does.
  ///
  /// @nodoc
  @internal
  final Map<String, FutureOr<Object?> Function(List<Object?> arguments)>
  handlers = {};

  /// The number of the session this host last began, which every call that can be answered with a block names first.
  ///
  /// @nodoc
  @internal
  int session = 0;

  /// The blocks Dart took so far, each with the session it took it for.
  ///
  /// @nodoc
  @internal
  final List<(int session, int block)> taken = [];

  /// What a take answers: whether this host still had the block. It does unless a test says otherwise.
  ///
  /// @nodoc
  @internal
  bool Function(int block) has = (block) => true;

  /// A session this host begins: a number of its own, which is the one byte the session's end gives back as its
  /// isolate ends, since the C library's `free` is the function that ends it and nothing else of a platform is asked
  /// for. The number of each is its own so that no byte is freed twice.
  ///
  /// @nodoc
  @internal
  BlockSessionMessage get begun {
    session = cLibraryMalloc()(1).address;
    _beganBy.removeWhere((_, began) => began.target == null);
    _beganBy[session] = WeakReference(this);
    return BlockSessionMessage(
      session: session,
      take: _take.nativeFunction.address,
      end: cLibraryFree().address,
    );
  }

  /// Every call made so far: the method's name in the bridge, and the arguments it carried.
  ///
  /// @nodoc
  @internal
  final List<(String, List<Object?>)> calls = [];

  /// The calls made of [method] so far, by their arguments.
  ///
  /// @nodoc
  @internal
  List<List<Object?>> callsOf(String method) => [
    for (final (name, arguments) in calls)
      if (name == method) arguments,
  ];

  /// Puts this host in the native side's place: from here on every call that crosses is answered by its script.
  /// [setMockMessageHandler] is the one of the test binding's messenger:
  ///
  /// ```dart
  /// final binding = TestWidgetsFlutterBinding.ensureInitialized();
  /// host.install(binding.defaultBinaryMessenger.setMockMessageHandler);
  /// ```
  ///
  /// The host installed last is the one that answers: installing one takes away the one before, which is how a host a
  /// failed test left is taken away too. A test installs its host before it starts an engine, in `setUp` and not in
  /// `setUpAll`: what a job reports is heard in the zone of the test that started the host's first job, and that of a
  /// test of a widget ends with it.
  void install(SetMockMessageHandler setMockMessageHandler) {
    _installed?.host.uninstall();
    _installed = (host: this, setHandler: setMockMessageHandler);
    startBridgeAnew();
    for (final method in hostMethods) {
      setMockMessageHandler('$channelPrefix$method', (message) async {
        final arguments =
            (_codec.decodeMessage(message) as List<Object?>?) ?? const [];
        calls.add((method, arguments));
        final handler = handlers[method];
        if (handler == null) {
          return null;
        }
        final answer = await handler(arguments);
        return _codec.encodeMessage(
          replyMethods.contains(method) ? _asReplies(answer) : answer,
        );
      });
    }
    setMockMessageHandler(_jobEvents, (message) async {
      // Dart asks to hear the reports when it starts its first job, and to hear no more when nothing listens.
      _isListenedTo =
          pigeonMethodCodec.decodeMethodCall(message).method == 'listen';
      return pigeonMethodCodec.encodeSuccessEnvelope(null);
    });
    setMockMessageHandler(_taskEvents, (message) async {
      // Dart asks to hear the words of the engines' tasks when an engine's are first listened to, and to hear no more
      // when nothing listens.
      _tasksHeard =
          pigeonMethodCodec.decodeMethodCall(message).method == 'listen';
      if (_tasksHeard) {
        taskListens.add(_taskBound);
      }
      return pigeonMethodCodec.encodeSuccessEnvelope(null);
    });
    setMockMessageHandler(_previewEvents, (message) async {
      // Dart asks to hear a preview's reports when it makes its first preview, and to hear no more when nothing
      // listens.
      if (pigeonMethodCodec.decodeMethodCall(message).method == 'listen') {
        _previewsHeard = true;
        _previewListens++;
      } else {
        _previewsHeard = false;
      }
      return pigeonMethodCodec.encodeSuccessEnvelope(null);
    });
  }

  /// Takes this host away again: every call answers nothing, as in an app with no native side, until a host is
  /// installed. A host that is not the one that answers, because it never was installed or another has been since, has
  /// nothing to take away.
  void uninstall() {
    final installed = _installed;
    if (installed == null || !identical(installed.host, this)) {
      return;
    }
    _installed = null;
    _isListenedTo = false;
    _tasksHeard = false;
    _previewsHeard = false;
    // A session begun here is no other native side's, as a device's own, which would refuse each block made for it.
    startBridgeAnew();
    for (final method in hostMethods) {
      installed.setHandler('$channelPrefix$method', null);
    }
    installed.setHandler(_jobEvents, null);
    installed.setHandler(_taskEvents, null);
    installed.setHandler(_previewEvents, null);
  }

  /// Says what the host resolves as the folders a start takes when it names none, which
  /// `Folders.appDefault` answers.
  ///
  /// A real host answers what the platform gives it, and never calls anything else to do it: a test
  /// that says these folders says all the host does for the call.
  void onDefaultFolders(FutureOr<Folders> Function() answer) =>
      _on('appDefaultFolders', (_) async => foldersMessage(await answer()));

  /// Says what a start answers: the handle the engine is held under.
  ///
  /// A real host gives each engine a handle no other engine of the process has had, so a test that starts two answers
  /// two.
  void onStart(FutureOr<int> Function(StartCall start) answer) =>
      _on('startEngine', (arguments) => answer(_start(arguments)));

  /// Says which engines the native side holds, of every noun: [CraftEngine.running] leaves out those of another than
  /// the one it is asked for.
  ///
  /// A real host lists the engines that were started and have not ended, in the order they started; here the script
  /// says which they are, and an engine started here is not listed by itself.
  void onRunning(FutureOr<List<HeldEngine>> Function() answer) => _on(
    'runningEngines',
    (_) async => [
      for (final engine in await answer())
        RunningEngineMessage(handle: engine.handle, noun: engine.noun),
    ],
  );

  /// Says what a request answers, as the engine's own JSON text.
  ///
  /// The text crosses as it is, and is read as a real engine's is: text that is not JSON fails the call.
  void onRequest(FutureOr<String> Function(RequestCall request) answer) => _on(
    'request',
    (arguments) async => utf8.encode(await answer(_request(arguments))),
  );

  /// Says what a line of the MCP transport answers, which is the line the engine replies with, or `null` for a line
  /// that needs no reply. It answers [CraftEngine.mcp] and [CraftEngine.mcpJson] alike: they cross as one call.
  void onMcp(FutureOr<String?> Function(McpCall line) answer) =>
      _on('mcp', (arguments) async {
        final line = await answer(_mcp(arguments));
        return line == null ? null : utf8.encode(line);
      });

  /// Says what [CraftEngine.recovery] answers of the engine it is asked of.
  ///
  /// A real host answers the same report at any time, after the engine's end too.
  void onRecovery(FutureOr<Recovery> Function(int handle) answer) =>
      _on('recovery', (arguments) async {
        RecoveryNoteMessage note(RecoveryNote said) =>
            RecoveryNoteMessage(path: said.path, reason: said.reason);
        final report = await answer(_recovery(arguments));
        return RecoveryMessage(
          removed: report.removed,
          untouched: report.untouched,
          refused: [...report.refused.map(note)],
          failed: [...report.failed.map(note)],
          journal: report.journal,
        );
      });

  /// Says how a shut down ends: when the closure's future completes, and with the refusal it throws.
  ///
  /// A real host ends the engine: its jobs are cancelled, and every later call on it is refused but another shut down
  /// and [CraftEngine.recovery]. Here the engine's calls go on answering what their scripts answer.
  void onShutDown(FutureOr<void> Function(int handle) answer) =>
      _on('shutDown', (arguments) => answer(_shutDown(arguments)));

  /// Says what a job ends with, as the engine's own JSON text: its [CraftJob.result] completes when the closure's
  /// future does, or fails with the refusal it throws, so a job whose future has not completed is one still running.
  ///
  /// The stand-in gives the jobs of a test the ids 1, 2 and so on, where a real host gives each an id no other job of
  /// the process has had.
  void onJob(FutureOr<String> Function(JobCall job) answer) {
    _on('reserveJob', (_) => ++_lastJob);
    _on(
      'runJob',
      (arguments) async => utf8.encode(await answer(_job(arguments))),
    );
  }

  /// Says how [CraftJob.cancel] answers the job it names: when the closure's future completes, or with the refusal it
  /// throws.
  ///
  /// A real host hands the cancel to the job's call, which ends the job as [CraftJob.cancel] says; here the script of
  /// the job does, by throwing a [CancelledException] for a job it stops.
  void onCancel(FutureOr<void> Function(int id) answer) =>
      _on('cancelJob', (arguments) => answer(_cancelled(arguments)));

  /// Says how [CraftJob.systemHeld] and [CraftJob.systemHeldNoLonger] answer: when the closure's future completes, or
  /// with the refusal it throws.
  ///
  /// A real host tells the word to the job's engine where that takes one, and answers either way; here the word changes
  /// nothing of how the job ends.
  void onSystemHeld(FutureOr<void> Function(SystemHeldCall word) answer) =>
      _on('sayJobSystemHeld', (arguments) => answer(_systemHeld(arguments)));

  /// Says which jobs the native side holds, of every engine: [CraftEngine.jobs] answers those of its own engine, and
  /// asks for the answer of each this Dart does not hold already, which [onHeldJob] gives.
  ///
  /// A real host lists a job until this Dart has heard its answer; here the script says when it is listed no more.
  void onJobs(FutureOr<List<HeldJob>> Function() answer) => _on(
    'listJobs',
    (_) async => [
      for (final job in await answer())
        HeldJobMessage(job: job.id, handle: job.handle, method: job.method),
    ],
  );

  /// Says what a job that [onJobs] listed ends with, by its id, as [onJob] does for a job started here.
  void onHeldJob(FutureOr<String> Function(int id) answer) {
    _on(
      'awaitJob',
      (arguments) async => utf8.encode(await answer(_held(arguments))),
    );
  }

  /// Says what a frame answers. [CraftEngine.frameBytes], [CraftEngine.frameRgba] and [CraftEngine.frameImage] take
  /// its pixels, and [CraftEngine.framePng] its bytes as they are, with whatever size the frame says.
  ///
  /// The bytes cross as a real frame's do, as native memory the engine's side of Dart gives back. Pixels are four bytes
  /// each, and a frame whose size does not agree with its bytes fails the call. A real host renders the frame it was
  /// asked for; here the size and the pixels are the script's, and they cross as the layout that was asked for, whatever
  /// [FrameData.layout] the script's frame says.
  void onFrame(FutureOr<FrameData> Function(FrameCall frame) answer) =>
      _on('frame', (arguments) async {
        final frame = await answer(_frame(arguments));
        final block = cLibraryMalloc()(frame.bytes.length);
        block
            .cast<Uint8>()
            .asTypedList(frame.bytes.length)
            .setAll(0, frame.bytes);
        return FrameMessage(
          address: block.address,
          byteLength: frame.bytes.length,
          width: frame.width,
          height: frame.height,
        );
      });

  /// Says what making a preview answers. The host numbers the previews of a test 1, 2 and so on, where a real host
  /// gives each a number no other preview of the process has had.
  void onPreviewCreate(
    FutureOr<PreviewMade> Function(PreviewCreateCall create) answer,
  ) => _on('createPreview', (arguments) async {
    final made = await answer(_previewCreate(arguments));
    final preview = ++_previewsMade;
    _previews[preview] = _HeldPreview();
    return PreviewMessage(
      preview: preview,
      textureId: made.textureId,
      feed: _feedMessage(made.feed),
      size: PreviewSizeMessage(width: made.width, height: made.height),
    );
  });

  /// Says what [PreviewController.show] draws: the frame put into the texture, or `null` for one whose frame reached
  /// no visible surface, which the show answers `null` for and which is the picture drawn again unasked from then on.
  ///
  /// It is asked of one show at a time, as a real preview draws: while its future has not completed the show is being
  /// drawn, and one asked meanwhile waits. A newer one takes the place of the one that waits, which is answered `null`
  /// and never drawn, so the closure is not asked of it.
  void onPreviewShow(
    FutureOr<PreviewDrawn?> Function(PreviewShowCall show) answer,
  ) => _on('showPreview', (arguments) {
    final show = _previewShow(arguments);
    return _preview(show.preview).show(_token(arguments), () => answer(show));
  });

  /// Says how a play starts: when the closure's future completes its first frame is drawn, the one it plays from, and
  /// [PreviewController.play] is answered. Its later frames are drawn by [reportPreview]. With [firstShown] false the
  /// surface shows nothing of that first frame: the play starts all the same, the frame is no answer's and nobody's
  /// report, and it is the picture drawn again unasked, as a show's whose script draws nothing is.
  ///
  /// A play that is over before that never starts, and its call fails with an [InternalErrorException] whose message
  /// begins `preview-play-ended`, as a real one's does when its first frame has not begun to be drawn: a newer play or
  /// a stop was asked, the preview was ended, or it was reported as lost or unavailable.
  void onPreviewPlay(
    FutureOr<PreviewStarted> Function(PreviewPlayCall play) answer, {
    bool firstShown = true,
  }) => _on('playPreview', (arguments) {
    final play = _previewPlay(arguments);
    return _preview(
      play.preview,
    ).play(_token(arguments), play, () => answer(play), firstShown: firstShown);
  });

  /// Says when a stop on the preview it is handed is answered, or what it is refused with, whether it is of whatever
  /// plays ([PreviewController.stop]) or of one play ([PreviewPlay.stop], [PreviewPlayback.stop]). What it stops is over
  /// as it is asked, and the answer is the frame last drawn by then, which is no new one, or `null` when none was.
  void onPreviewStop(FutureOr<void> Function(int preview) answer) {
    void on(String method, int? Function(List<Object?> arguments) token) =>
        _on(method, (arguments) async {
          final stopped = _previewStop(arguments);
          final preview = _preview(stopped)
            ..endPlay('it was stopped', token: token(arguments));
          final last = preview.last;
          await answer(stopped);
          return preview.reply(last);
        });
    // Every play asked before a stop of whatever plays has reached the host by then, so it names none here.
    on('stopPreview', (_) => null);
    on('stopPlay', _token);
  }

  /// Says when [PreviewController.currentShown] is answered, or what it is refused with. The answer is the frame last
  /// drawn as it is asked, as a stop's is.
  void onPreviewShown(FutureOr<void> Function(int preview) answer) =>
      _on('shownPreview', (arguments) async {
        final asked = _previewShownCall(arguments);
        final preview = _preview(asked);
        final last = preview.last;
        await answer(asked);
        return preview.reply(last);
      });

  /// Says what [PreviewController.setPixelSize] comes to: the size in use from then on.
  void onPreviewSize(FutureOr<Size> Function(PreviewSizeCall size) answer) =>
      _on('sizePreview', (arguments) async {
        final size = _previewSize(arguments);
        _preview(size.preview);
        return _sizeMessage(await answer(size));
      });

  /// Says when the end of the preview it is handed is answered, or what it is refused with. The preview is over as it
  /// is asked: a show that waits is answered `null`, and a call that reaches the host later is refused, as a real host
  /// refuses one of a preview it does not hold.
  void onPreviewEnd(FutureOr<void> Function(int preview) answer) =>
      _on('endPreview', (arguments) async {
        final ended = _previewEnd(arguments);
        _preview(ended).end();
        _previews.remove(ended);
        await answer(ended);
        return null;
      });

  /// Puts a preview report on the host's own events channel as it stands: the [event] as a native side would tell
  /// it, or, in its place, a [failure] that falls the stream. It reads none of the host's own rules and holds no
  /// preview: what no real preview would tell crosses only through here, and [reportPreview] is this crossing of a
  /// report the host has read its rules over. Completes once a preview hears it, and throws a [StateError] when
  /// nothing that runs now can.
  ///
  /// @nodoc
  @internal
  Future<void> rawPreviewReport({PreviewEventMessage? event, String? failure}) {
    final message = switch ((event, failure)) {
      (final PreviewEventMessage told, null) =>
        pigeonMethodCodec.encodeSuccessEnvelope(told),
      (null, final String words) => pigeonMethodCodec.encodeErrorEnvelope(
        code: 'internal',
        message: words,
        details: null,
      ),
      _ => throw ArgumentError(
        'a preview report is an event, or a failure that falls the stream: '
        'give one of event and failure, not both',
      ),
    };
    return _heard(
      _previewEvents,
      message,
      'no preview heard the report: reports are heard in the zone the first '
      'preview over this host was made in. Install a host in setUp and not in '
      'setUpAll, so each test has its own, and report where that preview was made.',
    );
  }

  /// Reports [report], as the native side tells it unasked. Every way a report ends is written here once, in the
  /// order the host reads them:
  ///
  /// - A status reporting [PreviewState.disposed] throws an [ArgumentError] before anything else is read, whether or
  ///   not the preview is held or heard: a preview is disposed by its Dart side alone, [PreviewController.dispose],
  ///   and never reported one. So does [PreviewReport.endsPlay] `false` beside a status no play goes on after: one that
  ///   is [PreviewState.lost] with no error, or [PreviewState.unavailable].
  /// - Dropped, completing as if it had told, drawing nothing and throwing nothing: when the host holds no preview
  ///   under its number, because none was made under it or it has ended, and when it holds one while nothing hears
  ///   the preview events, which is so before anything has listened and again after [uninstall], which stops the
  ///   hearing and leaves the previews it holds.
  /// - A frame throws a [StateError] when the preview has no play under way to draw it and has taken no show whose
  ///   picture it would draw again: there is none to report.
  /// - A report nothing that runs now can hear throws a [StateError]: the host's first preview was made in an
  ///   earlier test ([install]), or in a `runAsync` this call is outside of.
  /// - Told: the preview's listenables hear its status, its frame, its counts and its size, and the call completes
  ///   once they have heard. A status that is [PreviewState.lost] with no error or [PreviewState.unavailable] ends the
  ///   play under way, and so does one that carries an error, unless [PreviewReport.endsPlay] says that it is another
  ///   request's or the engine was only busy: [PreviewHandle.playback] hears that a moment after the status. One the
  ///   preview stands at already ends it all the same and is not told again, as a real one tells its status only as it
  ///   changes. A frame is drawn as it is reported, and counted: it is the play's under way, and else the texture's own
  ///   picture drawn again; one of a play that asked for no reports is drawn and told to nobody.
  Future<void> reportPreview(PreviewReport report) async {
    final status = report.status;
    final message = status == null ? null : _statusMessage(status);
    if (!report.endsPlay &&
        (status?.state == PreviewState.unavailable ||
            status?.state == PreviewState.lost && status?.error == null)) {
      throw ArgumentError(
        'a play goes on after the refusal of another request alone, and never '
        'once the platform has taken the surface or the engine has ended',
      );
    }
    final preview = _previews[report.preview];
    if (preview == null || !_previewsHeard) {
      return;
    }
    final told = message == null ? null : preview.tells(message);
    final ended = status == null
        ? null
        : preview.stands(status, endsPlay: report.endsPlay);
    final frame = report.shown;
    final shown = frame == null ? null : preview.drawUnasked(frame);
    final stats = report.stats;
    final size = report.size;
    try {
      await rawPreviewReport(
        event: PreviewEventMessage(
          preview: report.preview,
          status: told,
          shown: shown,
          stats: stats == null
              ? null
              : PreviewStatsMessage(
                  drawn: preview.drawn,
                  replaced: stats.replaced,
                  late: stats.late,
                  renderMillis: stats.renderMillis,
                ),
          size: size == null ? null : _sizeMessage(size),
        ),
      );
    } finally {
      ended?.ended.complete();
    }
  }

  /// The preview the host holds under [id], or a real host's refusal of a call of one it does not.
  _HeldPreview _preview(int id) =>
      _previews[id] ??
      (throw _NativeRefusal(
        'unknown-preview',
        'no preview is held under id $id',
      ));

  PreviewSizeMessage _sizeMessage(Size size) => PreviewSizeMessage(
    width: size.width.round(),
    height: size.height.round(),
  );

  PreviewFeedMessage _feedMessage(PreviewFeed feed) => switch (feed) {
    PreviewFeed.frame => PreviewFeedMessage.frame,
    PreviewFeed.gpu => PreviewFeedMessage.gpu,
  };

  PreviewStatusMessage _statusMessage(PreviewStatus status) {
    final error = status.error;
    final feed = status.feed;
    final report = error == null ? null : reportOf(error);
    return PreviewStatusMessage(
      state: switch (status.state) {
        PreviewState.starting => PreviewStateMessage.starting,
        PreviewState.ready => PreviewStateMessage.ready,
        PreviewState.lost => PreviewStateMessage.lost,
        PreviewState.unavailable => PreviewStateMessage.unavailable,
        PreviewState.disposed => throw ArgumentError(
          'a preview is never reported disposed: its Dart side alone disposes of it',
        ),
      },
      failure: report == null
          ? null
          : PreviewFailureMessage(
              kind: report.kind,
              message: report.message,
              detail: report.details['detail'] as String?,
              command: report.details['command'] as String?,
              step: report.details['step'] as int?,
              reason: report.details['reason'] as String?,
            ),
      feed: feed == null ? null : _feedMessage(feed),
    );
  }

  /// Sends the encoded [message] on [channel], and completes once whoever listens there has heard it. Throws a
  /// [StateError] of [unheard] when nothing that runs now can.
  Future<void> _heard(String channel, ByteData message, String unheard) async {
    var isHeard = false;
    ui.channelBuffers.push(channel, message, (_) => isHeard = true);
    // Whoever hears it answers in a zone of its own, and one whose test has ended answers never: the turns are counted
    // here, since a timer would not run in the fake time of a widget test.
    for (var turn = 0; turn < _turnsToHear && !isHeard; turn++) {
      await Future<void>.value();
    }
    if (!isHeard) {
      throw StateError(unheard);
    }
  }

  /// Reports how far the job [id] has got, as the native side does while a job runs, and completes once its
  /// [CraftJob.progress] has heard it. A report of a job that is not running is dropped.
  ///
  /// A real host sends a job's reports at least 16 ms apart, the newest replacing one that waits, and the job's answer
  /// overtakes those sent just before it. Here each is sent, and an answer overtakes none that was awaited.
  ///
  /// Throws a [StateError] when nothing that runs now can hear it: the host's first job was started in an earlier test
  /// ([install]), or in a `runAsync` this call is outside of.
  Future<void> reportProgress(int id, Progress progress) async {
    if (!_isListenedTo) {
      // No job has been started, and a message to nobody is kept until there is somebody.
      return;
    }
    await _heard(
      _jobEvents,
      pigeonMethodCodec.encodeSuccessEnvelope(
        JobEventMessage(
          job: id,
          done: progress.done,
          total: progress.total,
          secondsLeft: progress.secondsLeft,
        ),
      ),
      'no job heard the report: reports are heard in the zone the first job over this host was started in. Install '
      'a host in setUp and not in setUpAll, so each test has its own, and report where that job was started.',
    );
  }

  /// Tells the engine under [handle] [event], as the native side tells a word of an engine's background tasks unasked,
  /// and completes once Dart has heard it. A landing's record crosses as the JSON [encodeJson] writes of it.
  ///
  /// A real host tells only what its engine said, in the order it said it, and tells every engine it holds
  /// [TasksMissed] first when Dart begins to listen, and in place of a backlog past [maxTaskBacklogWords] or
  /// [maxTaskBacklogBytes] (`CraftEngine.tasks`); and it refuses a listener before Dart gave that bound. Here the test
  /// says every word, those among them, a word told while nothing listens to the engines' words is dropped, as a real
  /// host drops one, and the bound is taken and kept, never held to.
  ///
  /// Throws a [StateError] when nothing that runs now can hear it: an engine's words were first listened to in an
  /// earlier test ([install]), or in a `runAsync` this call is outside of.
  Future<void> reportTask(int handle, TaskEvent event) async {
    if (!_tasksHeard) {
      return;
    }
    await _heard(
      _taskEvents,
      pigeonMethodCodec.encodeSuccessEnvelope(
        TaskEventMessage(
          handle: handle,
          landed: switch (event) {
            TaskLanded(:final record) => encodeJson(record),
            TasksMissed() => null,
          },
        ),
      ),
      'no engine heard the word: words are heard in the zone an engine\'s were first listened to in over this host. '
      'Install a host in setUp and not in setUpAll, so each test has its own, and report where they were listened to.',
    );
  }

  /// The starts made so far.
  List<StartCall> get starts => [...callsOf('startEngine').map(_start)];

  /// The requests made so far.
  List<RequestCall> get requests => [...callsOf('request').map(_request)];

  /// The lines of the MCP transport handed over so far, those of [CraftEngine.mcpJson] among them.
  List<McpCall> get mcpLines => [...callsOf('mcp').map(_mcp)];

  /// The jobs started so far.
  List<JobCall> get jobs => [...callsOf('runJob').map(_job)];

  /// The frames asked for so far.
  List<FrameCall> get frames => [...callsOf('frame').map(_frame)];

  /// The jobs cancelled so far, by their ids, once for each cancel.
  List<int> get cancels => [...callsOf('cancelJob').map(_cancelled)];

  /// The words said of the jobs' holds so far. What a job was started with is in [jobs].
  List<SystemHeldCall> get systemHeldWords => [
    ...callsOf('sayJobSystemHeld').map(_systemHeld),
  ];

  /// The engines whose recovery was asked for so far, by their handles, once for each time.
  List<int> get recoveries => [...callsOf('recovery').map(_recovery)];

  /// The engines shut down so far, by their handles, once for each shut down.
  List<int> get shutDowns => [...callsOf('shutDown').map(_shutDown)];

  /// The previews made so far.
  List<PreviewCreateCall> get previewCreates => [
    ...callsOf('createPreview').map(_previewCreate),
  ];

  /// The frames previews were asked to show so far, those a newer one took the place of among them.
  List<PreviewShowCall> get previewShows => [
    ...callsOf('showPreview').map(_previewShow),
  ];

  /// The plays asked of previews so far.
  List<PreviewPlayCall> get previewPlays => [
    ...callsOf('playPreview').map(_previewPlay),
  ];

  /// The previews whose play was stopped so far, whichever it was ([PreviewController.stop]), by their numbers, once for
  /// each stop. Those of one play are [previewPlayStops].
  List<int> get previewStops => [...callsOf('stopPreview').map(_previewStop)];

  /// The plays that were stopped by their own stop so far ([PreviewPlay.stop], [PreviewPlayback.stop]), each as it was
  /// asked, once for each stop, under way or not by then.
  List<PreviewPlayCall> get previewPlayStops => [
    for (final [preview, token, ...] in callsOf('stopPlay'))
      _previewPlay(
        callsOf(
          'playPreview',
        ).firstWhere((play) => play[0] == preview && play[1] == token),
      ),
  ];

  /// The previews that were asked for the frame last drawn so far, by their numbers, once for each time.
  List<int> get previewShownCalls => [
    ...callsOf('shownPreview').map(_previewShownCall),
  ];

  /// The sizes asked of previews so far.
  List<PreviewSizeCall> get previewSizes => [
    ...callsOf('sizePreview').map(_previewSize),
  ];

  /// The previews ended so far, by their numbers, once for each end.
  List<int> get previewEnds => [...callsOf('endPreview').map(_previewEnd)];

  /// The times this Dart asked to hear the preview reports, which its first preview does and no later one does
  /// again.
  ///
  /// @nodoc
  @internal
  int get previewListens => _previewListens;

  /// Scripts [method] with the value [answer] gives, or with the refusal it throws.
  void _on(
    String method,
    FutureOr<Object?> Function(List<Object?> arguments) answer,
  ) => handlers[method] = (arguments) async {
    try {
      return [await answer(arguments)];
    } on CraftException catch (refusal) {
      final report = reportOf(refusal);
      return failure(report.kind, report.message, report.details);
    } on _NativeRefusal catch (refusal) {
      return failure(refusal.code, refusal.message);
    }
  };
}

// What each call carried, read in one place for the script that answers it and for the list that holds it.

StartCall _start(List<Object?> arguments) {
  final options = arguments[1]! as StartMessage;
  final folders = options.folders;
  return (
    noun: arguments[0]! as String,
    folders: folders == null ? null : foldersFromMessage(folders),
    gpu: switch (options.gpu) {
      GpuChoiceMessage.preferred => GpuChoice.preferred,
      GpuChoiceMessage.cpuOnly => GpuChoice.cpuOnly,
    },
  );
}

// A call of the six that can be answered with a block names its session first, which a reader skips.

RequestCall _request(List<Object?> arguments) => (
  handle: arguments[1]! as int,
  method: arguments[2]! as String,
  params: _text(arguments[3]),
);

McpCall _mcp(List<Object?> arguments) =>
    (handle: arguments[1]! as int, line: _text(arguments[2]));

int _recovery(List<Object?> arguments) => arguments[1]! as int;

int _shutDown(List<Object?> arguments) => arguments[0]! as int;

JobCall _job(List<Object?> arguments) => (
  handle: arguments[1]! as int,
  id: arguments[2]! as int,
  method: arguments[3]! as String,
  params: _text(arguments[4]),
  systemHeld: arguments[5]! as bool,
);

int _cancelled(List<Object?> arguments) => arguments[0]! as int;

SystemHeldCall _systemHeld(List<Object?> arguments) =>
    (id: arguments[0]! as int, held: arguments[1]! as bool);

int _held(List<Object?> arguments) => arguments[1]! as int;

FrameCall _frame(List<Object?> arguments) => (
  handle: arguments[1]! as int,
  params: _text(arguments[2]),
  layout: layoutOfBridgeFormat(arguments[3]! as FrameFormatMessage),
);

PreviewCreateCall _previewCreate(List<Object?> arguments) {
  final size = arguments[2]! as PreviewSizeMessage;
  return (handle: arguments[1]! as int, width: size.width, height: size.height);
}

PreviewShowCall _previewShow(List<Object?> arguments) => (
  preview: arguments[0]! as int,
  source: _text(arguments[2]),
  seconds: arguments[3]! as double,
);

PreviewPlayCall _previewPlay(List<Object?> arguments) {
  final play = arguments[3]! as PreviewPlayMessage;
  return (
    preview: arguments[0]! as int,
    source: _text(arguments[2]),
    from: play.from,
    framesPerSecond: play.framesPerSecond,
    rate: play.rate,
    until: play.until,
    loop: play.loop,
    reportShown: play.reportShown,
  );
}

/// The number Dart gave a show or a play of a preview, by which a frame of it is told and a play is stopped.
int _token(List<Object?> arguments) => arguments[1]! as int;

int _previewStop(List<Object?> arguments) => arguments[0]! as int;

int _previewShownCall(List<Object?> arguments) => arguments[0]! as int;

PreviewSizeCall _previewSize(List<Object?> arguments) {
  final size = arguments[1]! as PreviewSizeMessage;
  return (
    preview: arguments[0]! as int,
    width: size.width,
    height: size.height,
  );
}

int _previewEnd(List<Object?> arguments) => arguments[0]! as int;

String _text(Object? carried) => utf8.decode(carried! as Uint8List);

/// The reply of a call the native side refuses with [code], [message] and [details].
List<Object?> failure(String code, String message, [Object? details]) => [
  code,
  message,
  details,
];

/// [answer], a host method's reply, with bytes where it carries a reply as a `Uint8List`.
Object? _asReplies(Object? answer) {
  if (answer case [final Uint8List bytes]) {
    return [ReplyMessage(bytes: bytes, address: 0, byteLength: bytes.length)];
  }
  return answer;
}
