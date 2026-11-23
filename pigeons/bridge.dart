// The one definition of the bridge between Dart and the native side of a Craft plugin. Pigeon's three generators
// write its Dart, Kotlin and Swift (`tool/gate.yaml`); nothing else defines a channel.
//
// The rules the gate holds it to are in `test/pigeon_definition_test.dart`:
//  - every method is `@async` on the one serial background task queue, so a call never runs on the platform thread
//    and a slow engine call never holds another call up;
//  - JSON an engine reads or writes crosses as UTF-8 bytes (`Uint8List`), never as a `String`, a `Map` or a `List`,
//    which cost three to ten times as much to carry.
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
}
