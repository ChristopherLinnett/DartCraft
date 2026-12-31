// The one definition of the bridge between Dart and the native side of a Craft plugin. Pigeon's three generators
// write its Dart, Kotlin and Swift (`tool/gate.yaml`); nothing else defines a channel.
//
// The rules the gate holds it to are in `test/pigeon_definition_test.dart`:
//  - every method is `@async` on the one serial background task queue, so a call never runs on the platform thread
//    and a slow engine call never holds another call up;
//  - JSON an engine reads or writes crosses as UTF-8 bytes (`Uint8List`), never as a `String`, a `Map` or a `List`,
//    which cost three to ten times as much to carry;
//  - a frame crosses as the address of native memory, never as its pixels, and nothing here gives that memory
//    back: it is Dart's from the moment Dart takes it, which it does by a call into native code and by no message;
//  - a call whose answer can carry such an address names the session of the Dart isolate it answers, first;
//  - a reply crosses as a `ReplyMessage`, never as a bare `Uint8List`: small, as UTF-8 bytes, and above the size
//    `nativeReplyBytes` names, as the address of native memory, as a frame does, because bytes the channel carries
//    are held several times over on the way, on Android in a Java heap that may have little room.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'dart_craft',
    kotlinOptions: KotlinOptions(
      package: 'io.github.christopherlinnett.dartcraft',
    ),
  ),
)
/// Whether an engine is asked to find a GPU when it starts.
enum GpuChoiceMessage {
  /// Ask the platform's backend for a device.
  preferred,

  /// Render on the CPU without asking.
  cpuOnly,
}

/// The folders an engine starts in, as [Folders](package:dart_craft) holds them.
class FoldersMessage {
  FoldersMessage({
    required this.container,
    required this.bundle,
    required this.config,
    required this.cache,
    required this.models,
    required this.staged,
    required this.plugins,
    required this.fonts,
  });

  String container;
  String? bundle;
  String config;
  String cache;
  String models;
  String staged;
  String? plugins;
  List<String> fonts;
}

/// What a start is given: the folders, or `null` for the platform's own default, and the GPU choice.
class StartMessage {
  StartMessage({required this.folders, required this.gpu});

  FoldersMessage? folders;
  GpuChoiceMessage gpu;
}

/// An engine the native side holds: the handle Dart addresses it by, and the noun it was started under.
class RunningEngineMessage {
  RunningEngineMessage({required this.handle, required this.noun});

  int handle;
  String noun;
}

/// One path an engine's start did not delete, and why.
class RecoveryNoteMessage {
  RecoveryNoteMessage({required this.path, required this.reason});

  String path;
  String reason;
}

/// What an engine's start did about the files a killed export left behind. A report of more than `nativeReplyBytes`
/// of text has its lists empty here and crosses whole as [carried], one object of UTF-8 JSON with the same five names,
/// each note an object of `path` and `reason`, because a list crosses by the channel, whose copies a large reply must
/// not make.
class RecoveryMessage {
  RecoveryMessage({
    required this.removed,
    required this.untouched,
    required this.refused,
    required this.failed,
    required this.journal,
    this.carried,
  });

  List<String> removed;
  List<String> untouched;
  List<RecoveryNoteMessage> refused;
  List<RecoveryNoteMessage> failed;
  List<String> journal;
  ReplyMessage? carried;
}

/// One report of how far a job has got: the job, `done` of `total` in the units the job counts in, and the seconds
/// left when the engine can say.
class JobEventMessage {
  JobEventMessage({
    required this.job,
    required this.done,
    required this.total,
    required this.secondsLeft,
  });

  int job;
  int done;
  int total;
  double? secondsLeft;
}

/// A job the native side holds: one still running, or one that ended and whose answer Dart has not said it heard.
/// Its id, the handle of the engine that runs it, and the method it is.
class HeldJobMessage {
  HeldJobMessage({
    required this.job,
    required this.handle,
    required this.method,
  });

  int job;
  int handle;
  String method;
}

/// What a frame is asked for as.
enum FrameFormatMessage {
  /// Rows of pixels, four bytes each in the order blue, green, red, alpha, the colours multiplied by the alpha.
  bgra8Premultiplied,

  /// Rows of pixels, four bytes each in the order red, green, blue, alpha, the colours not multiplied by the alpha.
  rgba8Straight,

  /// One PNG file.
  png,
}

/// A frame in native memory: where its bytes are, how many there are, and its size in pixels. The memory came
/// from the C library's `malloc` and is Dart's once Dart takes it.
class FrameMessage {
  FrameMessage({
    required this.address,
    required this.byteLength,
    required this.width,
    required this.height,
  });

  int address;
  int byteLength;
  int width;
  int height;
}

/// An engine's reply, as UTF-8 JSON, in one of two forms: [bytes], which the channel carries, for a reply of at most
/// `nativeReplyBytes`, and otherwise [address], [byteLength] bytes of native memory from the C library's `malloc`
/// that are Dart's once Dart takes them, as a frame's are. Exactly one is there: a reply in [bytes] has the address 0 and
/// its length in [byteLength].
class ReplyMessage {
  ReplyMessage({
    required this.bytes,
    required this.address,
    required this.byteLength,
  });

  Uint8List? bytes;
  int address;
  int byteLength;
}

/// What fills a preview's texture, as [PreviewFeed](package:dart_craft) names it.
enum PreviewFeedMessage {
  /// The engine's frame, written into the texture.
  frame,

  /// The engine's GPU preview, attached to the texture.
  gpu,
}

/// Where a preview stands, of the states the native side knows: a disposed preview is Dart's own to say.
enum PreviewStateMessage {
  /// Made; no frame is in the texture yet.
  starting,

  /// Frames can be drawn.
  ready,

  /// The platform took the surface, or the feed lost it without notice.
  lost,

  /// The engine the preview draws from has ended.
  unavailable,
}

/// A size in physical pixels.
class PreviewSizeMessage {
  PreviewSizeMessage({required this.width, required this.height});

  int width;
  int height;
}

/// A preview the native side made: the id Dart addresses it by, its texture, what fills it, and the size it has in
/// use.
class PreviewMessage {
  PreviewMessage({
    required this.preview,
    required this.textureId,
    required this.feed,
    required this.size,
  });

  int preview;
  int textureId;
  PreviewFeedMessage feed;
  PreviewSizeMessage size;
}

/// One frame put into a preview's texture: the token of the source Dart gave, the composition time in seconds, the
/// moment in microseconds on the clock of Dart's `Timeline.now`, and how many frames the preview had shown by then,
/// which puts every frame one preview tells or answers in order.
class PreviewShownMessage {
  PreviewShownMessage({
    required this.token,
    required this.seconds,
    required this.presentedMicros,
    required this.drawn,
  });

  int token;
  double seconds;
  int presentedMicros;
  int drawn;
}

/// What a preview answers a `show`, a `stop` or the question for its newest frame with: the frame answered, or
/// `null` where there is none, and the tokens of the requests the preview has let go of. A request becomes the
/// preview's with the answer to its own call, a show's or a play's, and is let go of once nothing of the preview can
/// name it any more: it is not the frame shown, the picture drawn again, the play under way, or a request that waits
/// or is being drawn. Each is named once, in the first answer after it is let go of, its own or a later one, and until
/// then Dart keeps its source, so every frame the preview tells or answers names a source Dart holds. A request the
/// preview refuses never becomes its, and nothing of the preview names it: Dart lets its source go with the refusal.
class PreviewAnswerMessage {
  PreviewAnswerMessage({required this.shown, required this.released});

  PreviewShownMessage? shown;
  List<int> released;
}

/// What a preview answers a play with: the moment of the vsync the pacer chose its first frame at, in microseconds on
/// the clock of `Timeline.now`, and the tokens of the requests the preview has let go of, as [PreviewAnswerMessage]
/// defines them.
class PreviewStartMessage {
  PreviewStartMessage({required this.startMicros, required this.released});

  int startMicros;
  List<int> released;
}

/// How a preview plays: composition times in seconds, and whether each frame drawn is reported.
class PreviewPlayMessage {
  PreviewPlayMessage({
    required this.from,
    required this.framesPerSecond,
    required this.rate,
    required this.until,
    required this.loop,
    required this.reportShown,
  });

  double from;
  double framesPerSecond;
  double rate;
  double? until;
  bool loop;
  bool reportShown;
}

/// A failure as a preview's status carries it: the parts of the report a refused call crosses with.
class PreviewFailureMessage {
  PreviewFailureMessage({
    required this.kind,
    required this.message,
    required this.detail,
    required this.command,
    required this.step,
    required this.reason,
  });

  String kind;
  String message;
  String? detail;
  String? command;
  int? step;
  String? reason;
}

/// A preview's state, the failure that caused it when one did, and the feed that drew its last frame shown, null
/// until one is.
class PreviewStatusMessage {
  PreviewStatusMessage({
    required this.state,
    required this.failure,
    required this.feed,
  });

  PreviewStateMessage state;
  PreviewFailureMessage? failure;
  PreviewFeedMessage? feed;
}

/// What a preview's feed managed, counted since the preview was made.
class PreviewStatsMessage {
  PreviewStatsMessage({
    required this.drawn,
    required this.replaced,
    required this.late,
    required this.renderMillis,
  });

  int drawn;
  int replaced;
  int late;
  double renderMillis;
}

/// The newest of what one preview has to tell: each part is there only when it changed, and a newer event
/// replaces one not yet sent, part by part.
class PreviewEventMessage {
  PreviewEventMessage({
    required this.preview,
    required this.status,
    required this.shown,
    required this.stats,
    required this.size,
  });

  int preview;
  PreviewStatusMessage? status;
  PreviewShownMessage? shown;
  PreviewStatsMessage? stats;
  PreviewSizeMessage? size;
}

/// One word an engine said of its background tasks, naming the engine by its handle: a task that landed, with the
/// record the engine keeps of it as UTF-8 JSON, or, with no record, that tasks may have landed untold.
class TaskEventMessage {
  TaskEventMessage({required this.handle, required this.landed});

  int handle;
  Uint8List? landed;
}

/// What the native side tells Dart unasked. It is sent on the platform thread only.
@EventChannelApi()
abstract class CraftBridgeEvents {
  /// The progress of every running job, each report naming its job.
  JobEventMessage jobEvents();

  /// The newest state, frame, statistics and size of every preview, each event naming its preview.
  PreviewEventMessage previewEvents();

  /// Every word of every engine's background tasks, in the order each engine said them, each naming its engine.
  TaskEventMessage taskEvents();
}

/// A Dart isolate as the native side knows it: the number every call of it that can be answered with native memory
/// names, and where the two C functions are that say what became of that memory.
///
/// They are functions and no methods because a message can be lost, late or overtaken by another, and whichever
/// side then frees a block has to know that the other does not.
class BlockSessionMessage {
  BlockSessionMessage({
    required this.session,
    required this.take,
    required this.end,
  });

  /// The session's number, which no other Dart isolate of the process has or has had.
  int session;

  /// Where `int32_t take(int64_t session, int64_t block)` is: it makes the block that a call of the session was
  /// answered with Dart's, and answers 1, or 0 for a block that is not the session's to take.
  int take;

  /// Where `void end(void *session)` is, which a native finalizer calls when the session's isolate has ended: it
  /// gives back every block the isolate was sent and did not take.
  int end;
}

@HostApi()
abstract class CraftBridgeApi {
  /// Begins the session of the Dart isolate that asks, which its other calls name.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  BlockSessionMessage beginSession();

  /// The folders this host resolves for itself as the ones a start takes when it names none, answered as a
  /// start takes them.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  FoldersMessage appDefaultFolders();

  /// Starts the engine of the Craft app registered under [noun] and answers the handle it is held under.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  int startEngine(String noun, StartMessage options);

  /// Gives the most words, and the most bytes of records, of one engine's background tasks that wait natively to be
  /// sent; past either, what waits is told as one word that tasks may have landed untold. Dart gives it before it
  /// listens to the task words, which refuse a listener until it is given: Dart holds the one definition of the bound.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  void boundTaskWords(int words, int bytes);

  /// The engines this Flutter engine started that are still running, so a Dart that restarted finds them again.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  List<RunningEngineMessage> runningEngines();

  /// Runs [method] on the engine under [handle] for the Dart isolate of [session]; [params] and the answer are UTF-8
  /// JSON, the answer as a [ReplyMessage].
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  ReplyMessage request(
    int session,
    int handle,
    String method,
    Uint8List params,
  );

  /// Hands the engine one line of an MCP transport, as UTF-8; the answer is the one line it replies with, or `null`
  /// for a line that needs no reply.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  ReplyMessage? mcp(int session, int handle, Uint8List line);

  /// What the engine's start did about the files a killed export left behind.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  RecoveryMessage recovery(int session, int handle);

  /// Ends the engine under [handle]; the handle is not running afterwards.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  void shutDown(int handle);

  /// Answers an id no other job has, for a job Dart is about to run with [runJob].
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  int reserveJob();

  /// Runs [method] on the engine under [handle] as the job [job], an id [reserveJob] answered, and answers what
  /// the engine answers it with when it ends; [params] and the answer are UTF-8 JSON. Its progress is told through
  /// the job events meanwhile. [systemHeld] says that a task of the system holds the app for the job already, as
  /// [sayJobSystemHeld] says it of one that runs.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  ReplyMessage runJob(
    int session,
    int handle,
    int job,
    String method,
    Uint8List params,
    bool systemHeld,
  );

  /// Asks the engine to stop the job [job]. A job the cancel reaches while it runs ends without an answer: as
  /// cancelled, or with what its engine failed it with. A job that has ended is left alone.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  void cancelJob(int job);

  /// Tells the engine of the job [job] that a task of the system holds the app for it from here on, or, where [held]
  /// is `false`, that none does any longer. A word that overtakes the job's own [runJob] is told once the job runs,
  /// and one for a job that has ended is told to nobody.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  void sayJobSystemHeld(int job, bool held);

  /// The jobs this Flutter engine started that are held: those still running, and those that ended and whose
  /// answer Dart has not said it heard with [forgetJob]. So a Dart that restarted finds them again.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  List<HeldJobMessage> listJobs();

  /// Answers what the held job [job] ends with, as [runJob] does for the Dart that started it: when it ends, or at
  /// once when it has ended.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  ReplyMessage awaitJob(int session, int job);

  /// Tells the native side that Dart has heard the answer of the job [job], which it keeps until then, so that a
  /// Dart that restarts as a job ends does not lose the answer. A job still running is left alone.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  void forgetJob(int job);

  /// Renders one frame on the engine under [handle] as [format] and answers where it is; [params] is the frame's
  /// request as UTF-8 JSON, which only the engine reads.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  FrameMessage frame(
    int session,
    int handle,
    Uint8List params,
    FrameFormatMessage format,
  );

  /// Makes a preview of the engine under [handle], asking a texture of [size], and answers it. [session] names
  /// the Dart isolate that asks: a session the native side has not seen ends every preview of the one before.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  PreviewMessage createPreview(
    int session,
    int handle,
    PreviewSizeMessage size,
  );

  /// Draws [source] at [seconds] into the preview's texture and answers with what was drawn, or with no frame when
  /// a newer request replaced this one or its frame reached no visible surface. [source] is the request of the
  /// engine's plugin as UTF-8 JSON, which only that plugin reads, and [token] is what the reports name it by. Dart
  /// gives every request of one preview a higher token than the one before, which is how the native side tells the
  /// newer of two that reached it out of order: the calls of one channel are answered on many threads.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  PreviewAnswerMessage showPreview(
    int preview,
    int token,
    Uint8List source,
    double seconds,
  );

  /// Plays [source] as [play] says on the native side's own clock, and answers once the native side has taken the
  /// first frame, shown or not. A play that ends before then is refused, but for one whose first frame is being drawn
  /// as it ends: that frame starts it where it lands.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  PreviewStartMessage playPreview(
    int preview,
    int token,
    Uint8List source,
    PreviewPlayMessage play,
  );

  /// Answers once the play of [token] has ended, whatever ended it, and at once where it has by then. Dart asks it of
  /// each play whose start was answered. A play's end is an answer of its own and no part of a [PreviewStatusMessage]:
  /// a status says where the preview stands, is told only as it changes, and can overtake the answer of a start, so
  /// it can say neither that a play has ended nor which.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  void awaitPlayEnd(int preview, int token);

  /// Stops the play of [token], and answers as [stopPreview] does: nothing is stopped where that play is over, or another
  /// has taken its place. A play that reaches the native side after its own stop takes the place of the play before it,
  /// as it would have done had it come first, and does not start.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  PreviewAnswerMessage stopPlay(int preview, int token);

  /// Stops whatever play the preview has and answers with the last frame drawn, or with no frame when none was. [token] is
  /// higher than that of every request made before the stop and lower than that of every request made after it, so
  /// a play that reaches the native side after the stop that followed it does not start, and one asked after the
  /// stop that reaches the native side before it is not stopped.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  PreviewAnswerMessage stopPreview(int preview, int token);

  /// Answers with the last frame the preview drew, or with no frame when it has drawn none.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  PreviewAnswerMessage shownPreview(int preview);

  /// Asks the preview a texture of [size] and answers the size it has in use from then on.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  PreviewSizeMessage sizePreview(int preview, PreviewSizeMessage size);

  /// Ends the preview: its play stops and its texture is let go.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  void endPreview(int preview);
}
