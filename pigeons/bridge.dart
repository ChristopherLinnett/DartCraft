// The one definition of the bridge between Dart and the native side of a Craft plugin. Pigeon's three generators
// write its Dart, Kotlin and Swift (`tool/gate.yaml`); nothing else defines a channel.
//
// The rules the gate holds it to are in `test/pigeon_definition_test.dart`:
//  - every method is `@async` on the one serial background task queue, so a call never runs on the platform thread
//    and a slow engine call never holds another call up;
//  - JSON an engine reads or writes crosses as UTF-8 bytes (`Uint8List`), never as a `String`, a `Map` or a `List`,
//    which cost three to ten times as much to carry;
//  - a frame crosses as the address of native memory, never as its pixels, and nothing here gives that memory
//    back: it is Dart's from the moment the answer is sent.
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

/// What an engine's start did about the files a killed export left behind.
class RecoveryMessage {
  RecoveryMessage({
    required this.removed,
    required this.untouched,
    required this.refused,
    required this.failed,
    required this.journal,
  });

  List<String> removed;
  List<String> untouched;
  List<RecoveryNoteMessage> refused;
  List<RecoveryNoteMessage> failed;
  List<String> journal;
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

  /// One PNG file.
  png,
}

/// A frame in native memory: where its bytes are, how many there are, and its size in pixels. The memory came
/// from the C library's `malloc` and belongs to Dart once this is sent.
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

/// What the native side tells Dart unasked. It is sent on the platform thread only.
@EventChannelApi()
abstract class CraftBridgeEvents {
  /// The progress of every running job, each report naming its job.
  JobEventMessage jobEvents();
}

@HostApi()
abstract class CraftBridgeApi {
  /// Starts the engine of the Craft app registered under [noun] and answers the handle it is held under.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  int startEngine(String noun, StartMessage options);

  /// The engines this Flutter engine started that are still running, so a Dart that restarted finds them again.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  List<RunningEngineMessage> runningEngines();

  /// Runs [method] on the engine under [handle]; [params] and the answer are UTF-8 JSON.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  Uint8List request(int handle, String method, Uint8List params);

  /// Hands the engine one line of an MCP transport, as UTF-8; the answer is the one line it replies with, or `null`
  /// for a line that needs no reply.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  Uint8List? mcp(int handle, Uint8List line);

  /// What the engine's start did about the files a killed export left behind.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  RecoveryMessage recovery(int handle);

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
  /// the job events meanwhile.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  Uint8List runJob(int handle, int job, String method, Uint8List params);

  /// Asks the engine to stop the job [job]. A job the cancel reaches while it runs ends without an answer: as
  /// cancelled, or with what its engine failed it with. A job that has ended is left alone.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  void cancelJob(int job);

  /// The jobs this Flutter engine started that are held: those still running, and those that ended and whose
  /// answer Dart has not said it heard with [forgetJob]. So a Dart that restarted finds them again.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  List<HeldJobMessage> listJobs();

  /// Answers what the held job [job] ends with, as [runJob] does for the Dart that started it: when it ends, or at
  /// once when it has ended.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  Uint8List awaitJob(int job);

  /// Tells the native side that Dart has heard the answer of the job [job], which it keeps until then, so that a
  /// Dart that restarts as a job ends does not lose the answer. A job still running is left alone.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  void forgetJob(int job);

  /// Renders one frame on the engine under [handle] as [format] and answers where it is; [params] is the frame's
  /// request as UTF-8 JSON, which only the engine reads.
  @async
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  FrameMessage frame(int handle, Uint8List params, FrameFormatMessage format);
}
