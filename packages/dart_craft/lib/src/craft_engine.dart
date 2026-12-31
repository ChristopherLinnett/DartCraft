// The engine an app starts and calls: the Dart face of the bridge, and nothing of a widget.

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show internal, visibleForTesting;
import 'package:flutter/services.dart';

import 'block_session.dart';
import 'craft_exception.dart';
import 'folders.dart';
import 'frames.dart';
import 'generated/bridge.g.dart';
import 'gpu_choice.dart';
import 'jobs.dart';
import 'json_decoding.dart';
import 'json_values.dart';
import 'own_words.dart';
import 'preview.dart';
import 'recovery.dart';
import 'replies.dart';
import 'tasks.dart';

/// One engine of a Craft app, running natively, and the calls an app makes on it.
///
/// An app starts one with [start], naming the Craft app by its noun, as its plugin registers it, and gets back an
/// object that stands for the engine the native side holds. Every call is a future of JSON values, and every
/// failure is a [CraftException]: nothing else is ever thrown by a call of the engine, unless the caller's own
/// second parse of an [mcpJson] reply throws it.
///
/// The native side holds the engine under a [handle], not this object, so an app that restarts its Dart code (a
/// hot restart) finds its engines again with [running] and keeps calling them. A Flutter engine's detach ends the
/// engines it started.
///
/// **What ends an engine, and what a call after the end is told.** [shutDown], and the detach of the Flutter engine
/// that started it, end an engine; a hot restart does not, and no object being collected does. After the end every
/// call on the engine is an [InternalErrorException] whose message begins `not-started`, the same refusal a handle
/// that never started gets, except the two the parent's own engine answers after its end: a second [shutDown]
/// succeeds once the engine has stopped and does nothing, and [recovery] answers what it answered before the end. The
/// native side remembers that much of its sixty-four most recently ended engines, and of none once the Flutter engine
/// has detached; a handle it has forgotten is refused as one that never started, by [shutDown] and [recovery] too. The
/// reports it keeps for [recovery] are at most [maxReplyBytes] together: where a newer engine's report leaves an older
/// one no room, the older engine's [recovery] is refused as `not-started`, and its [shutDown] still succeeds.
///
/// What the engine was doing ends with it. A job running at the end fails its [CraftJob.result] with a
/// [CancelledException], or with what the engine had failed it with by then, and a job started after the end with the
/// `not-started` refusal. A preview's status becomes [PreviewState.unavailable] and its play ends: its `show` and
/// `play` are refused as `not-started`, while its last frame, its size and its `dispose` still answer, and it holds
/// its texture until it is disposed.
///
/// The calls are made on the engine's own thread and encoded off the platform thread, so a slow call never holds
/// the UI up or another engine's call back. A reply larger than [replyInlineLimit] bytes is decoded on another
/// isolate.
///
/// A call that runs for a while, such as an export, is started as a job with [startJob], which reports its
/// progress and can be stopped. One rendered frame is asked for in the form the app will use it in: [frameBytes]
/// for its premultiplied pixels as data, [frameRgba] for them straight, [frameImage] for an image Flutter draws,
/// [framePng] for a PNG file's bytes, and [frame] for any of the layouts but the image by the one call. The pixels
/// never cross the channel in any of them.
final class CraftEngine {
  CraftEngine._(this._bridge, this.noun, this.handle);

  /// Starts an engine of the Craft app called [noun], which that app's plugin registered natively, and answers it.
  ///
  /// The engine starts in [folders], or in the platform's own default folders when there are none, and asks for a
  /// GPU as [gpu] says.
  ///
  /// Starting the same noun again starts another engine: an app may run one engine for each document.
  ///
  /// Throws a [CraftException] for whatever refuses the start, among them an [InternalErrorException] whose
  /// message begins `unknown-noun` when no plugin registered [noun].
  static Future<CraftEngine> start(
    String noun, {
    Folders? folders,
    GpuChoice gpu = GpuChoice.preferred,
  }) => _shared.startEngine(noun, folders: folders, gpu: gpu);

  /// The engines this Flutter engine started that are still running, in the order they started, optionally only
  /// those of the Craft app called [noun].
  ///
  /// This is how Dart code that restarted gets its engines back.
  static Future<List<CraftEngine>> running({String? noun}) =>
      _shared.runningEngines(noun: noun);

  static CraftBridge _shared = CraftBridge();

  /// The noun of the Craft app this engine belongs to.
  final String noun;

  /// The number the native side holds this engine under. It names the engine for as long as it runs, even across
  /// a restart of the Dart code, and is not used again afterwards.
  final int handle;

  final CraftBridge _bridge;

  /// Asks the engine for [method] with [params], which must be JSON, and answers its reply as a JSON value.
  ///
  /// Any method the engine has can be asked for: nothing here lists them. [params] are written by [encodeJson],
  /// the one writer of what crosses, so a whole number reaches the engine whole whether an `int` or a `double`
  /// holds it.
  ///
  /// Throws an [InvalidParamsException] naming where [params] holds something that is not JSON, and a
  /// [CraftException] for whatever the engine answers the call with. An engine that has been shut down answers an
  /// [InternalErrorException] whose message begins `not-started`. A reply longer than [maxReplyBytes] is a
  /// [ReplyTooLargeException]: the engine has done the work, a change to the document included, and only the answer
  /// did not cross.
  Future<Object?> request(String method, Map<String, Object?> params) async {
    // Checked and written before anything is sent: a refusal of the parameters never reaches the engine.
    final written = encodeJson(params);
    _bridge.replies.ready();
    final reply = await _bridge._crossing(
      () => _bridge._api.request(_bridge.blockSession, handle, method, written),
    );
    return _bridge.replies.decoded(reply);
  }

  /// Hands the engine one [line] of an MCP transport and answers the one line it replies with, or `null` for a
  /// line that needs no reply. The line crosses as the caller wrote it, and the reply is text, made on the UI
  /// isolate whatever its length: a caller that holds JSON asks [mcpJson], which writes the line as [encodeJson]
  /// does and holds a long reply to the decode rule.
  ///
  /// Throws a [CraftException] when the engine refuses the line, and a [ReplyTooLargeException] for a reply longer
  /// than [maxReplyBytes], as [request] does.
  Future<String?> mcp(String line) async {
    _bridge.replies.ready();
    final reply = await _bridge._crossing(
      () => _bridge._api.mcp(
        _bridge.blockSession,
        handle,
        Uint8List.fromList(utf8.encode(line)),
      ),
    );
    if (reply == null) {
      return null;
    }
    return _bridge.replies.reading(reply, (bytes, _) async {
      try {
        return utf8.decode(bytes.view);
      } on FormatException catch (error) {
        final words =
            'the engine answered with text that is not UTF-8: '
            '${error.message}';
        throw InternalErrorException(words, message: words);
      }
    });
  }

  /// Hands the engine one message of an MCP transport as JSON, and answers its reply decoded, or `null` for a
  /// message that needs no reply. It is [mcp] for a caller that holds JSON rather than text: [message] is the
  /// line, written by [encodeJson] under the name `message`, and the reply is the line the engine answers,
  /// read by [decodeJson] as a [JsonKind.mcpLine].
  ///
  /// [thenParse], when given, is the second parse of the reply: an MCP reply carries a tool's JSON as text
  /// inside its envelope, and whoever knows the envelope parses that text here, in the same place as the first
  /// parse. A reply of up to [mcpLineInlineLimit] bytes has both parses on the UI isolate, and a longer one has
  /// both in one `Isolate.run`, so [thenParse] captures only what an isolate may be sent. What it answers is what
  /// this answers.
  ///
  /// Throws an [InvalidParamsException] naming where [message] holds something that is not JSON, and a
  /// [CraftException] when the engine refuses the line, answers a reply longer than [maxReplyBytes] (a
  /// [ReplyTooLargeException], as [request]'s) or answers text that is not JSON: an [InternalErrorException] whose
  /// words say which parse it was, the line itself or, when [thenParse] throws a `FormatException`, the text inside
  /// it. Anything else [thenParse] throws is its own and is thrown as it is,
  /// so it answers an envelope of a shape it cannot read with a [CraftException] of its own.
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) async {
    final written = encodeJson(message, path: 'message');
    _bridge.replies.ready();
    final reply = await _bridge._crossing(
      () => _bridge._api.mcp(_bridge.blockSession, handle, written),
    );
    if (reply == null) {
      return null;
    }
    return _bridge.replies.decoded(
      reply,
      kind: JsonKind.mcpLine,
      thenParse: thenParse,
    );
  }

  /// What the engine's start did about the files an export left behind when the system killed the app. A report
  /// longer than [maxReplyBytes] is refused as any reply is, with a [ReplyTooLargeException], each time it is asked
  /// for, after [shutDown] too: no start and no shut down fails by it.
  ///
  /// It answers the same at any time, after [shutDown] too, as the parent's own engine does, for as long as the native
  /// side keeps the report. Throws a [CraftException] when the engine cannot answer, and an [InternalErrorException]
  /// whose message begins `not-started` for an engine whose report the native side keeps no longer (see the class's
  /// note on the end).
  Future<Recovery> recovery() async {
    _bridge.replies.ready();
    return _bridge._crossing(
      () => readReply(
        'the bridge answered a recovery report this version cannot read',
        () async {
          final report = await _bridge._api.recovery(
            _bridge.blockSession,
            handle,
          );
          final carried = report.carried;
          if (carried != null) {
            return carriedRecovery(
              report,
              await _bridge.replies.decoded(carried),
            );
          }
          // The message's five lists are views checked element by element as they are read, and the
          // report beside it is handed on to be read later: read them to their elements here, where
          // a wrong element is this reply's wrong shape.
          RecoveryNote note(RecoveryNoteMessage message) =>
              RecoveryNote(path: message.path, reason: message.reason);
          return Recovery(
            removed: report.removed.toList(growable: false),
            untouched: report.untouched.toList(growable: false),
            refused: report.refused.map(note).toList(growable: false),
            failed: report.failed.map(note).toList(growable: false),
            journal: report.journal.toList(growable: false),
          );
        },
      ),
    );
  }

  /// Ends the engine: its thread finishes, and every later call on it is an [InternalErrorException] whose
  /// message begins `not-started`, but for [recovery], which answers as before.
  ///
  /// A second shut down of an engine this Flutter engine has ended succeeds and does nothing, so an app that shuts
  /// an engine down in two places (a widget's dispose and an app-level teardown) meets no error. Two at once end
  /// the engine once, and each answers only when the engine has stopped, so another can be started over the same
  /// folders after either; only the call that ended it is told if the end failed.
  ///
  /// The wait is as long as the engine takes to stop: it finishes the calls it had already accepted, and an export
  /// among them stops at its next progress report. An engine whose call never returns never answers this, as the
  /// parent's own shut down does not. No time limit is set here, since an answer before the stop would say the
  /// engine's folders are free while it still runs. An app that must go on meanwhile puts a `timeout` on this future:
  /// the engine goes on ending, takes no more calls, and a later shut down answers once it has stopped.
  ///
  /// Throws a [CraftException] when the engine did not end cleanly: it has ended all the same, nothing is left to
  /// retry, and a later shut down succeeds. Throws an [InternalErrorException] whose message begins `not-started`
  /// for a handle that never started or that the native side no longer remembers.
  Future<void> shutDown() =>
      _bridge._crossing(() => _bridge._api.shutDown(handle));

  /// Starts [method] with [params], which must be JSON, as a job, and answers it once it is under way: a call
  /// that runs for a while and reports how far it has got, as an export does.
  ///
  /// The job's [CraftJob.progress] reports while it runs, its [CraftJob.result] is the engine's reply, and its
  /// [CraftJob.cancel] stops it. Any method the engine reports progress for can be asked for: nothing here lists
  /// them.
  ///
  /// [systemHeld] says that a task of the system, such as iOS's continued processing task, holds the app for the job
  /// from its first moment, so that it goes on once the app has left the foreground: the docs of
  /// [CraftJob.systemHeld], which says the same of a job that runs already, tell the whole.
  ///
  /// Throws an [InvalidParamsException] naming where [params] holds something that is not JSON, before anything
  /// is started. Whatever the engine refuses the job with, a handle that is not running included, is the failure
  /// of the job's result, not of this call, and so is a result longer than [maxReplyBytes], which is a reply like
  /// any other: a [ReplyTooLargeException], for a job that has run to its end.
  Future<CraftJob> startJob(
    String method,
    Map<String, Object?> params, {
    bool systemHeld = false,
  }) async => _bridge._jobs.start(
    handle,
    method,
    encodeJson(params),
    systemHeld: systemHeld,
  );

  /// The jobs of this engine whose result this code has not been given, in the order they started: those still
  /// running, and those that ended while no Dart code was there to hear them.
  ///
  /// This is how Dart code that restarted gets its jobs back. A job still running goes on reporting its progress
  /// from where it is, and its result arrives as it would have. A job that ended while the code restarted has its
  /// result ready: the native side keeps a job's answer until the Dart code has heard it, so the outcome of an export
  /// is not lost with the code that started it. A job this code started itself is answered as the object it already
  /// holds, and one whose result it has is not listed again.
  ///
  /// A job found here is answered as the same object by every later listing, until its [CraftJob.result] has reached
  /// something that listens. So an app that lists several engines, and whose listing of a later one fails, finds the
  /// end of every export on its next try.
  ///
  /// The native side keeps the answers of the sixteen newest jobs that ended unheard, and none for an engine that
  /// has been shut down: a job it holds no longer is not listed again. A job listed here whose answer was pushed out
  /// before it could be asked for has a result that is an [InternalErrorException] whose message begins
  /// `unknown-job`.
  ///
  /// Throws a [CraftException] when the native side cannot answer.
  Future<List<CraftJob>> jobs() => _bridge._jobs.running(handle);

  /// Each word this engine says of its background tasks from the moment it is listened to: a [TaskLanded] for each
  /// task that lands, with the engine's record of it, and [TasksMissed] where tasks may have landed untold.
  ///
  /// A background task lands by itself: the engine applies it to its document with no call of the app's, and then
  /// says so, so this is how an app that keeps anything of the document hears that it changed. The native side
  /// listens to the engine from its start and sends its words to this Dart on the main thread, in the order the engine
  /// said them.
  ///
  /// **One rule holds wherever words wait for a listener,** natively for the main thread and in Dart for each listener
  /// of this stream: the listener's first word is [TasksMissed], and at most [maxTaskBacklogWords] words, a waiting
  /// [TasksMissed] among them, and [maxTaskBacklogBytes] bytes of records wait for it; a word past either lets go of
  /// what waits, and one [TasksMissed] stands for it all, the words said after it following it. In the order of time:
  ///
  /// - **A listener of this stream** hears [TasksMissed] first, since it heard nothing of what landed before it
  ///   listened.
  /// - **The first listener of any engine's words, and the first after every one had left,** opens this Dart's one
  ///   subscription to the native side, having given it the bound; the native side hears of it only some time later, so
  ///   its own first word for every engine is [TasksMissed] too, which covers a landing between the two. A word said
  ///   while no Dart listened is not kept, and a word sent to the Dart that listened before never reaches the next.
  ///   So a listener that opens the subscription hears [TasksMissed] twice, once from each side.
  /// - **Then each word as the engine says it.** A listener that is paused, or still reading a long record, holds what
  ///   comes meanwhile within the bound, and the native side holds within it what waits for its main thread; past it,
  ///   one [TasksMissed]. So a landing can be told only within a [TasksMissed], with no record.
  ///
  /// So an app that reads what it keeps again on each [TasksMissed] misses no landing. Any number of listeners may
  /// listen, at any time. An engine that has ended says nothing more, and neither does one whose Craft plugin tells of
  /// no task.
  ///
  /// A landing whose record is not JSON is told as an [InternalErrorException] in its place: the task landed all the
  /// same. What the native side refuses the subscription with, as its typed error, and a message of a shape this
  /// version cannot read, as an [InternalErrorException], are told to every listener.
  Stream<TaskEvent> get tasks => _bridge._tasks.of(handle);

  /// Renders one frame as [layout] and answers its bytes with their size: the one call that [frameBytes], [frameRgba]
  /// and [framePng] each make for a layout of theirs.
  ///
  /// [params] is the frame's request as the engine's plugin words it, and must be JSON: which composition, which
  /// moment, how large. Nothing here names a field of it. Which layout holds what is [FrameLayout]'s to say.
  ///
  /// The bytes are a view of the memory the native side rendered into, not a copy, and are freed when the
  /// collector takes them: there is nothing to release, and no way to. [FrameData] says what that costs and how an
  /// app bounds it.
  ///
  /// Throws an [InvalidParamsException] naming where [params] holds something that is not JSON, and a
  /// [CraftException] for whatever the engine refuses the frame with.
  Future<FrameData> frame(
    Map<String, Object?> params,
    FrameLayout layout,
  ) async =>
      _bridge.frames.data(await _frame(params, bridgeFormatOf(layout)), layout);

  /// Renders one frame and answers its pixels as data: rows of four-byte pixels, blue, green, red and alpha,
  /// premultiplied, with their size. It is [frame] as [FrameLayout.bgra8Premultiplied].
  ///
  /// [params] is the frame's request as the engine's plugin words it, and must be JSON: which composition, which
  /// moment, how large. Nothing here names a field of it.
  ///
  /// The bytes are a view of the memory the native side rendered into, not a copy, and are freed when the
  /// collector takes them: there is nothing to release, and no way to. [FrameData] says what that costs and how an
  /// app bounds it. This is the form for a frame an app needs as data; for one it only draws, [frameImage] holds
  /// less and lets go at once.
  ///
  /// Throws an [InvalidParamsException] naming where [params] holds something that is not JSON, and a
  /// [CraftException] for whatever the engine refuses the frame with.
  Future<FrameData> frameBytes(Map<String, Object?> params) =>
      frame(params, FrameLayout.bgra8Premultiplied);

  /// Renders one frame and answers its pixels as the engine's core makes them straight: rows of four-byte pixels,
  /// red, green, blue and alpha, the colours not multiplied by the alpha. It is [frame] as
  /// [FrameLayout.rgba8Straight], for an app that reads a pixel's own colour, or writes the frame where
  /// premultiplied pixels are not wanted. [params] is the frame's request, as in [frameBytes].
  ///
  /// The bytes are a view of native memory that is freed when the collector takes them, as [frameBytes]' are.
  ///
  /// Throws an [InvalidParamsException] naming where [params] holds something that is not JSON, and a
  /// [CraftException] for whatever the engine refuses the frame with.
  Future<FrameData> frameRgba(Map<String, Object?> params) =>
      frame(params, FrameLayout.rgba8Straight);

  /// Renders one frame and answers it as an image Flutter draws: on a canvas, in a `RawImage`, or wherever an
  /// app's own widgets want one. [params] is the frame's request, as in [frameBytes].
  ///
  /// The pixels are decoded once into memory the image owns, which took 0.5 ms for 1080 by 1920 pixels and 1.5 to
  /// 2.2 ms for 2160 by 3840 on the phones it was measured on, and the memory the native side rendered into is
  /// freed before this answers. The app disposes the image when it is done with it, which gives its memory back
  /// at once; an image never disposed keeps its pixels until the collector takes it.
  ///
  /// An image is read back (`toByteData`) only after it has been drawn once: its pixels reach the GPU when it is
  /// first drawn, and a read before that fails. An app that wants the pixels asks for [frameBytes].
  ///
  /// Throws an [InvalidParamsException] naming where [params] holds something that is not JSON, and a
  /// [CraftException] for whatever the engine refuses the frame with, or for a frame that cannot be decoded.
  Future<ui.Image> frameImage(Map<String, Object?> params) async => _bridge
      .frames
      .image(await _frame(params, FrameFormatMessage.bgra8Premultiplied));

  /// Renders one frame and answers it as the bytes of a PNG file, to write to a file or send somewhere. [params]
  /// is the frame's request, as in [frameBytes]. It is the bytes of [frame] as [FrameLayout.png], which also say the
  /// picture's size.
  ///
  /// The bytes are a view of native memory that is freed when the collector takes them, as [frameBytes]' are.
  ///
  /// Throws an [InvalidParamsException] naming where [params] holds something that is not JSON, and a
  /// [CraftException] for whatever the engine refuses the frame with.
  Future<Uint8List> framePng(Map<String, Object?> params) async =>
      (await frame(params, FrameLayout.png)).bytes;

  /// Asks the engine for the frame [params] names, as [format], and answers where the native side put it. The
  /// memory it names is this isolate's from here on, so whoever calls this hands it to one of the frame's forms at
  /// once, with nothing awaited in between.
  Future<FrameMessage> _frame(
    Map<String, Object?> params,
    FrameFormatMessage format,
  ) {
    final written = encodeJson(params);
    _bridge.frames.ready();
    return _bridge._crossing(
      () => _bridge._api.frame(_bridge.blockSession, handle, written, format),
    );
  }

  @override
  String toString() => 'CraftEngine($noun, handle: $handle)';
}

/// Puts a new bridge in the place of the one the engines of an app cross, as a Dart that has just started has one: for
/// a stand-in host, as it takes the native side's place in a test and as it gives it back. Without it a test would meet
/// the jobs an earlier one left running, under ids its own host gives again, and would not hear how far its own have
/// got: the bridge listens to the native side once, in the zone of the test that started the first job, and a zone of
/// fake time hears nothing once its test has ended. And its calls would name the session another native side began.
@internal
void startBridgeAnew() => CraftEngine._shared = CraftBridge();

/// The folders the shared bridge's host answers as the ones a start takes when it names none.
/// [Folders.appDefault] is the one door an app asks through.
@internal
Future<Folders> sharedDefaultFolders() =>
    CraftEngine._shared.appDefaultFolders();

/// The previews of the bridge [engine] was started through: how a preview controller, which is no member of
/// the engine, reaches the bridge its engine's calls cross.
Previews previewsOf(CraftEngine engine) => engine._bridge._previews;

/// The host side of the bridge: the one place the generated API is reached, and the one place a failure that
/// crossed it becomes a [CraftException].
///
/// An app never makes one: [CraftEngine]'s own calls go through the shared one. A test makes one over a binary
/// messenger of its own.
@visibleForTesting
final class CraftBridge {
  /// A bridge over [binaryMessenger], or the app's own when there is none, whose large replies go to
  /// [runOffIsolate], whose jobs hear the native side's reports from [events], whose engines hear the words of their
  /// background tasks from [taskEvents], whose frames take their forms from [frames], and whose previews hear the
  /// native side's own reports as the Dart isolate [session] names: a number no earlier isolate of the app gave, which
  /// is how the native side tells a Dart that restarted from the one before.
  CraftBridge({
    BinaryMessenger? binaryMessenger,
    this.runOffIsolate = _defaultRunner,
    Stream<JobEventMessage> Function() events = _platformEvents,
    Stream<TaskEventMessage> Function() taskEvents = _platformTaskEvents,
    FrameForms? frames,
    int? session,
  }) : _api = CraftBridgeApi(binaryMessenger: binaryMessenger),
       frames = frames ?? FrameForms() {
    _tasks = Tasks(
      taskEvents,
      (words, bytes) => _crossing(() => _api.boundTaskWords(words, bytes)),
    );
    replies = Replies(this.frames.blocks, runOffIsolate);
    _jobs = Jobs(
      api: _api,
      replies: replies,
      crossing: _crossing,
      events: events,
      session: () => blockSession,
    );
    _previews = Previews(_api, _crossing, session ?? _isolateSession);
  }

  static Future<R> _defaultRunner<R>(R Function() computation) =>
      Isolate.run(computation);

  static Stream<JobEventMessage> _platformEvents() => jobEvents();

  static Stream<TaskEventMessage> _platformTaskEvents() => taskEvents();

  /// Read once for each isolate: no two isolates of an app start in the same microsecond.
  static final int _isolateSession = DateTime.now().microsecondsSinceEpoch;

  final CraftBridgeApi _api;
  late final Jobs _jobs;
  late final Tasks _tasks;
  late final Previews _previews;

  /// The number of this isolate's [BlockSession], which every call that can be answered with a block names.
  int get blockSession => _session.number;

  late BlockSession _session;
  Future<void>? _beginning;

  /// Begins this isolate's session, once, which is done before an app is answered its first engine: so every call of
  /// an engine has a session to name, and none waits for one.
  Future<void> _begun() => _beginning ??= _begin();

  Future<void> _begin() async {
    try {
      frames.blocks.session = _session = BlockSession.begin(
        await readReply(
          'the bridge began a session this version cannot read',
          _api.beginSession,
        ),
      );
    } on Object {
      // The next start, or finding, of an engine asks again: a native side that does not answer now may then.
      _beginning = null;
      rethrow;
    }
  }

  /// Where a reply too large to decode in place goes.
  final OffIsolateRunner runOffIsolate;

  /// How a frame's native memory becomes bytes or an image, and is given back.
  final FrameForms frames;

  /// How a reply becomes bytes to decode, over the same `free` as [frames].
  late final Replies replies;

  /// The folders a start takes when it names none; see [Folders.appDefault].
  Future<Folders> appDefaultFolders() async => await _crossing(
    () => readReply(
      'the bridge answered the default folders in a way this version cannot '
      'read',
      () async => foldersFromMessage(await _api.appDefaultFolders()),
    ),
  );

  /// Starts an engine of [noun]; see [CraftEngine.start].
  Future<CraftEngine> startEngine(
    String noun, {
    Folders? folders,
    GpuChoice gpu = GpuChoice.preferred,
  }) async {
    await _crossing(_begun);
    final handle = await _crossing(
      () => _api.startEngine(
        noun,
        StartMessage(
          folders: folders == null ? null : foldersMessage(folders),
          gpu: switch (gpu) {
            GpuChoice.preferred => GpuChoiceMessage.preferred,
            GpuChoice.cpuOnly => GpuChoiceMessage.cpuOnly,
          },
        ),
      ),
    );
    return CraftEngine._(this, noun, handle);
  }

  /// The engines still running; see [CraftEngine.running].
  Future<List<CraftEngine>> runningEngines({String? noun}) async {
    await _crossing(_begun);
    final engines = await _crossing(
      () => readReply(
        'the bridge answered which engines run in a way this version cannot '
        'read',
        // The list crosses as a view checked element by element as it is read, after the read is
        // over: read it to its elements here, where a wrong element is this reply's wrong shape.
        () async => (await _api.runningEngines()).toList(growable: false),
      ),
    );
    return [
      for (final engine in engines)
        if (noun == null || engine.noun == noun)
          CraftEngine._(this, engine.noun, engine.handle),
    ];
  }

  /// Makes [call], and turns whatever it fails with into a [CraftException].
  ///
  /// A native failure reaches Dart as a platform exception of three parts, which [CraftException.fromReport]
  /// reads. A channel nobody answers, which is an app without the plugin or a Flutter engine that has detached,
  /// reaches it the same way: Pigeon's generated Dart reports it under the kind `channel-error`, naming the
  /// channel, and it is an [InternalErrorException] in those words.
  Future<T> _crossing<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (error) {
      throw refusalOf(error);
    }
  }
}

/// [folders] as the message that crosses a start or answers the default.
@internal
FoldersMessage foldersMessage(Folders folders) => FoldersMessage(
  container: folders.container,
  bundle: folders.bundle,
  config: folders.config,
  cache: folders.cache,
  models: folders.models,
  staged: folders.staged,
  plugins: folders.plugins,
  fonts: folders.fonts,
);

/// The folders [message] carries, read to its font folders' elements: a list crosses as a view
/// checked element by element as it is read, so a wrong element is only found by reading it.
@internal
Folders foldersFromMessage(FoldersMessage message) => Folders(
  container: message.container,
  bundle: message.bundle,
  config: message.config,
  cache: message.cache,
  models: message.models,
  staged: message.staged,
  plugins: message.plugins,
  fonts: List<String>.from(message.fonts),
);
