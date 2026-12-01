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
import '../native_blocks.dart';
import '../preview.dart';
import '../progress.dart';
import '../recovery.dart';

const _codec = CraftBridgeApi.pigeonChannelCodec;

/// What every host method's channel name begins with.
const channelPrefix = 'dev.flutter.pigeon.dart_craft.CraftBridgeApi.';

/// The channel the native side reports every job's progress on.
const _jobEvents = 'dev.flutter.pigeon.dart_craft.CraftBridgeEvents.jobEvents';

/// The channel the native side reports every preview's stand, drawn frames, counts and size on.
const _previewEvents =
    'dev.flutter.pigeon.dart_craft.CraftBridgeEvents.previewEvents';

/// Every host method of the bridge, in the order its definition writes them.
const hostMethods = [
  'beginSession',
  'startEngine',
  'runningEngines',
  'request',
  'mcp',
  'recovery',
  'shutDown',
  'reserveJob',
  'runJob',
  'cancelJob',
  'listJobs',
  'awaitJob',
  'forgetJob',
  'frame',
  'createPreview',
  'showPreview',
  'playPreview',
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
typedef SetMockMessageHandler = void Function(
  String channel,
  MessageHandler? handler,
);

/// A start: the `noun` it names, the `folders` the engine is to start in, or `null` for the platform's own, and the
/// `gpu` it asks for.
typedef StartCall = ({String noun, Folders? folders, GpuChoice gpu});

/// A request made of the engine `handle`: its `method`, and its `params` as the JSON text that crossed.
typedef RequestCall = ({int handle, String method, String params});

/// A `line` of the MCP transport handed to the engine `handle`, as the text that crossed: the one
/// [CraftEngine.mcp] was given, or the message [CraftEngine.mcpJson] wrote.
typedef McpCall = ({int handle, String line});

/// A job started on the engine `handle`: the `id` the stand-in gave it, its `method`, and its `params` as the JSON
/// text that crossed.
typedef JobCall = ({int handle, int id, String method, String params});

/// A frame asked of the engine `handle`: its `params` as the JSON text that crossed, and the `layout` it was asked for
/// in ([CraftEngine.frameBytes] asks for premultiplied pixels, [CraftEngine.frameRgba] for straight ones,
/// [CraftEngine.framePng] for a PNG file).
typedef FrameCall = ({int handle, String params, FrameLayout layout});

/// An engine the native side holds, as [CraftEngine.running] lists it: its `handle` and its `noun`.
typedef HeldEngine = ({int handle, String noun});

/// A job the native side holds, as [CraftEngine.jobs] lists it: its `id`, the engine `handle` it runs on and its
/// `method`.
typedef HeldJob = ({int id, int handle, String method});

/// A preview asked for on the engine `handle`, at the `width` and `height` the call asked for.
typedef PreviewCreateCall = ({int handle, int width, int height});

/// A frame asked of the preview `preview`, at the composition time `seconds`: its `token`, and its `source` as the
/// JSON text that crossed.
typedef PreviewShowCall = ({
  int preview,
  int token,
  String source,
  double seconds,
});

/// A play asked of the preview `preview`: its `token`, its `source` as the JSON text that crossed, and the play as
/// asked, in seconds and frames a second, as `PreviewController.play` sent it.
typedef PreviewPlayCall = ({
  int preview,
  int token,
  String source,
  double from,
  double framesPerSecond,
  double rate,
  double? until,
  bool loop,
  bool reportShown,
});

/// A preview asked to stop, under the `token` of the play it is to stop.
typedef PreviewStopCall = ({int preview, int token});

/// A preview whose last drawn frame was asked for, with no call that changed anything.
typedef PreviewShownCall = ({int preview});

/// What creating a preview answers: the `textureId` of its texture, the `feed` that draws into it, and the `width`
/// and `height` it is held at, which need not be the ones asked for.
typedef PreviewMade = ({
  int textureId,
  PreviewFeed feed,
  int width,
  int height,
});

/// A frame drawn: the composition time `seconds` it drew, and `presentedMicros`, when it stood in the texture, on
/// the one clock a play's start is measured by.
typedef PreviewDrawn = ({double seconds, int presentedMicros});

/// What a play answers: `startMicros`, when its clock started, on the one clock the frames it draws are timed by.
typedef PreviewStarted = ({int startMicros});

/// A drawn frame as a report names it: as [PreviewDrawn], and the `token` of the ask it was drawn for, or `null` for
/// the newest ask the host has seen for that preview.
typedef PreviewFrameReport = ({
  double seconds,
  int presentedMicros,
  int? token,
});

/// What the native side tells of a preview unasked, as it does while a play draws: its new `status`, a frame it has
/// `shown`, its `stats` as they stand, or the `size` it now holds — one of them, at most.
final class PreviewReport {
  /// A report of the preview `preview`, carrying whichever of `status`, `shown`, `stats` and `size` is given.
  const PreviewReport({
    required this.preview,
    this.status,
    this.shown,
    this.stats,
    this.size,
  });

  /// The preview reported, as the one that made it answered it.
  final int preview;

  /// Where the preview now stands, as a listener of the handle's status is told: a state that is not ready ends a
  /// play under way, and a ready that carries an `error` is the refusal that ended one.
  final PreviewStatus? status;

  /// A frame drawn since the last report, with the token of the ask it answers.
  final PreviewFrameReport? shown;

  /// The preview's counts, as a listener of the handle's stats is told.
  final PreviewStats? stats;

  /// The size the preview now holds, as a listener of the handle's size is told.
  final Size? size;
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
/// **Reading what was called.** [starts], [requests], [mcpLines], [jobs], [frames], [cancels], [recoveries] and
/// [shutDowns] hold every call of their kind in the order it was made, scripted or not.
///
/// **What a real host does that this does not.** It refuses nothing of its own: the script is all there is.
///
/// - *Refusals.* A real host refuses a noun no plugin registered and a call of an engine that is not running, each with
///   an [InternalErrorException] whose message begins `unknown-noun` or `not-started`, and a reply longer than
///   [maxReplyBytes] with a [ReplyTooLargeException]. Here such a call is answered what its script answers, so a test
///   of one of these throws it from the closure.
/// - *Order and threads.* A real host answers calls on other threads, so two under way can be answered in either order.
///   Here each closure runs on the test's own isolate, in the order the calls were made, and the answers come in the
///   order the closures finish.
/// - *Memory.* A real host sends a reply longer than [nativeReplyBytes] as native memory; here every reply crosses as
///   bytes, and a frame alone as native memory, as a real one does.
/// - *Previews.* A preview is a texture of a device; here it is a scripted answer: [onPreviewCreate] makes one and
///   gives it its number, [onPreviewShow], [onPreviewPlay], [onPreviewStop] and [onPreviewShown] say what each call
///   answers, [onPreviewEnd] what the end answers, and [reportPreview] tells what a real preview would report
///   unasked. The host holds the preview numbers it handed out and, for each, the newest token it saw asked and how
///   many frames it has answered drawn: an answer or report that says a frame was drawn counts there, and its drawn
///   count and the newest token are stamped into what crosses, so reports are never older than the calls they follow.
///   A real preview draws frames on its own between calls and reports them as it draws; here nothing is drawn except
///   what the script or [reportPreview] says, and the pacer never runs: a play's frames are what the test draws for it.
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
  }

  int _lastJob = 0;
  bool _isListenedTo = false;
  bool _previewsHeard = false;
  int _previewsMade = 0;
  final Map<int, int> _previewTokens = {};
  final Map<int, int> _previewDrawn = {};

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
    setMockMessageHandler(_previewEvents, (message) async {
      // Dart asks to hear a preview's reports when it makes its first preview, and to hear no more when nothing
      // listens.
      _previewsHeard =
          pigeonMethodCodec.decodeMethodCall(message).method == 'listen';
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
    _previewsHeard = false;
    // A session begun here is no other native side's, as a device's own, which would refuse each block made for it.
    startBridgeAnew();
    for (final method in hostMethods) {
      installed.setHandler('$channelPrefix$method', null);
    }
    installed.setHandler(_jobEvents, null);
    installed.setHandler(_previewEvents, null);
  }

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
  /// A real host ends the job, whose result then fails with a [CancelledException]; here the script of the job does,
  /// by throwing one.
  void onCancel(FutureOr<void> Function(int id) answer) =>
      _on('cancelJob', (arguments) => answer(_cancelled(arguments)));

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

  /// Says what making a preview answers: its texture, the feed that draws into it, and the size it is held at. The
  /// host gives each preview a number of its own, from 1, and remembers what it handed out: the newest token asked
  /// for each, and how many frames it has answered drawn, which is what stamps every drawn answer and report.
  void onPreviewCreate(
    FutureOr<PreviewMade> Function(PreviewCreateCall create) answer,
  ) => _on('createPreview', (arguments) async {
    final made = await answer((
      handle: arguments[1]! as int,
      width: (arguments[2]! as PreviewSizeMessage).width,
      height: (arguments[2]! as PreviewSizeMessage).height,
    ));
    final preview = ++_previewsMade;
    _previewDrawn[preview] = 0;
    return PreviewMessage(
      preview: preview,
      textureId: made.textureId,
      feed: switch (made.feed) {
        PreviewFeed.frame => PreviewFeedMessage.frame,
        PreviewFeed.gpu => PreviewFeedMessage.gpu,
      },
      size: PreviewSizeMessage(width: made.width, height: made.height),
    );
  });

  /// Says what asking a preview to draw answers: the frame drawn at its time, or `null` when nothing was drawn. The
  /// token asked and a drawn count that only ever grows are stamped into what crosses, as the native side's are.
  void onPreviewShow(
    FutureOr<PreviewDrawn?> Function(PreviewShowCall show) answer,
  ) => _on('showPreview', (arguments) async {
    final shown = await answer((
      preview: arguments[0]! as int,
      token: arguments[1]! as int,
      source: utf8.decode(arguments[2]! as Uint8List),
      seconds: arguments[3]! as double,
    ));
    _previewTokens[arguments[0]! as int] = arguments[1]! as int;
    return shown == null
        ? null
        : _drew(
            arguments[0]! as int,
            seconds: shown.seconds,
            presentedMicros: shown.presentedMicros,
          );
  });

  /// Says what asking a preview to play answers: when its clock started, on the one clock [reportPreview]'s frames
  /// are timed by. A real host starts a pacer that draws the play's frames and reports each; here nothing is drawn
  /// until the test draws it, with [reportPreview].
  void onPreviewPlay(
    FutureOr<PreviewStarted> Function(PreviewPlayCall play) answer,
  ) => _on('playPreview', (arguments) async {
    final play = arguments[3]! as PreviewPlayMessage;
    final asked = (
      preview: arguments[0]! as int,
      token: arguments[1]! as int,
      source: utf8.decode(arguments[2]! as Uint8List),
      from: play.from,
      framesPerSecond: play.framesPerSecond,
      rate: play.rate,
      until: play.until,
      loop: play.loop,
      reportShown: play.reportShown,
    );
    _previewTokens[asked.preview] = asked.token;
    return (await answer(asked)).startMicros;
  });

  /// Says what stopping a preview answers: the last frame it had drawn, or `null` when none was. The answer carries
  /// the token it stopped, as a real stop's carries the frame's own token.
  void onPreviewStop(
    FutureOr<PreviewDrawn?> Function(PreviewStopCall stop) answer,
  ) => _on('stopPreview', (arguments) async {
    final stopped = await answer((
      preview: arguments[0]! as int,
      token: arguments[1]! as int,
    ));
    return stopped == null
        ? null
        : _drew(
            arguments[0]! as int,
            seconds: stopped.seconds,
            presentedMicros: stopped.presentedMicros,
          );
  });

  /// Says what asking a preview what it last drew answers: that frame, or `null` when none was. As with a stop, the
  /// answer carries the newest token asked for that preview.
  void onPreviewShown(
    FutureOr<PreviewDrawn?> Function(PreviewShownCall shown) answer,
  ) => _on('shownPreview', (arguments) async {
    final drawn = await answer((preview: arguments[0]! as int));
    return drawn == null
        ? null
        : _drew(
            arguments[0]! as int,
            seconds: drawn.seconds,
            presentedMicros: drawn.presentedMicros,
          );
  });

  /// Says what the end of a preview answers: nothing, or the refusal the script throws.
  void onPreviewEnd(FutureOr<void> Function(int preview) answer) => _on(
    'endPreview',
    (arguments) async => await answer(arguments[0]! as int),
  );

  /// Reports a preview, as the native side does while a play draws it: its new stand, a frame it has drawn, its
  /// counts, or the size it holds. Reports of a preview that the engine's Dart is not hearing are dropped, as a real
  /// host's would be had its Dart stopped listening.
  ///
  /// A status is heard by `handle.status`, and a ready that carries an error is a refused frame: how a play ends
  /// when the engine will not draw it, with its stand left ready. A frame names the token of the ask it answers, or
  /// `null` for the newest ask the host saw, and counts as drawn there and then: no report names a frame the host
  /// did not answer in the order it answers calls.
  ///
  /// Completes once the preview's controller has heard it. Throws a [StateError] when nothing that runs now can
  /// hear it, as [reportProgress] does: the host's first preview was made in an earlier test, or this call is
  /// outside the `runAsync` that would let the listeners run.
  Future<void> reportPreview(PreviewReport report) async {
    if (!_previewsHeard) {
      // No preview has been made, and a message to nobody is kept until there is somebody.
      return;
    }
    var isHeard = false;
    ui.channelBuffers.push(
      _previewEvents,
      pigeonMethodCodec.encodeSuccessEnvelope(
        PreviewEventMessage(
          preview: report.preview,
          status: switch (report.status) {
            final PreviewStatus? status when status != null => _statusMessage(
              status,
            ),
            _ => null,
          },
          shown: switch (report.shown) {
            final PreviewFrameReport? frame when frame != null => _drew(
              report.preview,
              seconds: frame.seconds,
              presentedMicros: frame.presentedMicros,
              token: frame.token,
            ),
            _ => null,
          },
          stats: switch (report.stats) {
            final PreviewStats? stats when stats != null => PreviewStatsMessage(
              drawn: _previewDrawn[report.preview] ?? 0,
              replaced: stats.replaced,
              late: stats.late,
              renderMillis: stats.renderMillis,
            ),
            _ => null,
          },
          size: switch (report.size) {
            final Size? size when size != null => PreviewSizeMessage(
              width: size.width.round(),
              height: size.height.round(),
            ),
            _ => null,
          },
        ),
      ),
      (_) => isHeard = true,
    );
    for (var turn = 0; turn < _turnsToHear && !isHeard; turn++) {
      await Future<void>.value();
    }
    if (!isHeard) {
      throw StateError(
        'no preview heard the report: reports are heard in the zone the first preview over this host was made in. '
        'Install a host in setUp and not in setUpAll, so each test has its own, and report where that preview was '
        'made.',
      );
    }
  }

  /// The message of a frame the host drew: the count of frames it has answered drawn moves on, and the token last
  /// asked answers the frame unless the report names another — asked or not, a frame belongs to some ask or to none.
  PreviewShownMessage _drew(
    int preview, {
    required double seconds,
    required int presentedMicros,
    int? token,
  }) {
    final drawnCount = (_previewDrawn[preview] ?? 0) + 1;
    _previewDrawn[preview] = drawnCount;
    return PreviewShownMessage(
      token: token ?? _previewTokens[preview] ?? 0,
      seconds: seconds,
      presentedMicros: presentedMicros,
      drawn: drawnCount,
    );
  }

  /// The message of a preview's stand, with the refusal it carries, if any, as the report's exception crosses.
  PreviewStatusMessage _statusMessage(PreviewStatus status) {
    final error = status.error;
    return PreviewStatusMessage(
      state: switch (status.state) {
        PreviewState.starting => PreviewStateMessage.starting,
        PreviewState.ready => PreviewStateMessage.ready,
        PreviewState.lost => PreviewStateMessage.lost,
        PreviewState.unavailable => PreviewStateMessage.unavailable,
        PreviewState.disposed => throw ArgumentError(
          'a disposed preview reports nothing: disposal belongs to the Dart side alone',
        ),
      },
      failure: error == null
          ? null
          : () {
              final report = reportOf(error);
              final details = report.details;
              return PreviewFailureMessage(
                kind: report.kind,
                message: report.message,
                detail: details['detail'] as String?,
                command: details['command'] as String?,
                step: details['step'] as int?,
              );
            }(),
    );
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
    var isHeard = false;
    ui.channelBuffers.push(
      _jobEvents,
      pigeonMethodCodec.encodeSuccessEnvelope(
        JobEventMessage(
          job: id,
          done: progress.done,
          total: progress.total,
          secondsLeft: progress.secondsLeft,
        ),
      ),
      (_) => isHeard = true,
    );
    // Whoever hears it answers in a zone of its own, and one whose test has ended answers never: the turns are counted
    // here, since a timer would not run in the fake time of a widget test.
    for (var turn = 0; turn < _turnsToHear && !isHeard; turn++) {
      await Future<void>.value();
    }
    if (!isHeard) {
      throw StateError(
        'no job heard the report: reports are heard in the zone the first job over this host was started in. Install '
        'a host in setUp and not in setUpAll, so each test has its own, and report where that job was started.',
      );
    }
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

  /// The engines whose recovery was asked for so far, by their handles, once for each time.
  List<int> get recoveries => [...callsOf('recovery').map(_recovery)];

  /// The engines shut down so far, by their handles, once for each shut down.
  List<int> get shutDowns => [...callsOf('shutDown').map(_shutDown)];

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
    }
  };
}

// What each call carried, read in one place for the script that answers it and for the list that holds it.

StartCall _start(List<Object?> arguments) {
  final options = arguments[1]! as StartMessage;
  final folders = options.folders;
  return (
    noun: arguments[0]! as String,
    folders: folders == null
        ? null
        : Folders(
            container: folders.container,
            bundle: folders.bundle,
            config: folders.config,
            cache: folders.cache,
            models: folders.models,
            staged: folders.staged,
            plugins: folders.plugins,
            fonts: folders.fonts,
          ),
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
);

int _cancelled(List<Object?> arguments) => arguments[0]! as int;

int _held(List<Object?> arguments) => arguments[1]! as int;

FrameCall _frame(List<Object?> arguments) => (
  handle: arguments[1]! as int,
  params: _text(arguments[2]),
  layout: layoutOfBridgeFormat(arguments[3]! as FrameFormatMessage),
);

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
