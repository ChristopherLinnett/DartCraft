// What the app of a background export proof (`background_export.dart`) and the programs that
// drive it (`run_background_export.dart`, `run_background_export_ios.dart`) say to each other. It
// imports nothing, since the drivers run on the plain Dart VM, where Flutter does not.

/// The word every line of the proof starts with.
const String proofWord = 'BG-EXPORT';

/// The line the app of [finishFlavor] prints first, once it has asked for the service and for its end
/// in one breath: it waits [beforeExport] then, in which the driver reads that the service has ended.
const String endedEarly = '$proofWord ENDED-EARLY';

/// The line the app of [finishFlavor] prints when its service has started and its export has not: it
/// waits [beforeExport] then, in which the driver reads what holds before the first report does.
const String serviceUp = '$proofWord SERVICE-UP';

/// The line the app prints when its export is under way and writing frames: the driver then sends
/// the app to the background.
const String underWay = '$proofWord UNDER-WAY';

/// How the end of the line [underWay] starts: [systemTaskHeld] follows it, or why the system holds no task
/// for the export.
const String systemTask = 'system task: ';

/// What follows [systemTask] where the system holds a task for the export.
const String systemTaskHeld = 'held';

/// The line the app of [recoverFlavor] prints once it shows the offer to export again.
const String offered = '$proofWord OFFERED';

/// The line the app prints just before its process is ended, as the system ends one that low
/// memory takes: the frames the export had rendered are named in the marker the app left.
const String ending = '$proofWord ENDING';

/// The line the Dart that a hot restart starts prints when it finds the engine of the one before, and
/// its export running.
const String restarted = '$proofWord RESTARTED with the export running';

/// How the last line of a run starts: `ok` or `FAIL` follows the flavor.
const String proofDone = '$proofWord DONE';

/// The line of a proof that failed, with what it failed of.
const String proofFailed = '$proofWord FAIL';

/// The name of the `--dart-define` that says which flavor of the app a run is.
const String flavorDefine = 'background_export_flavor';

/// The name of the optional `--dart-define` that says how many seconds the exported composition lasts.
const String secondsDefine = 'background_export_seconds';

/// The flavor whose export runs to its end while the app is in the background.
const String finishFlavor = 'finish';

/// The flavor whose export is cancelled from the notification while the app is in the background.
const String cancelFlavor = 'cancel';

/// The first run of the proof of a killed export: it starts the export and ends its own process.
const String killFlavor = 'kill';

/// The second run of the proof of a killed export: it starts the engine again and finds the
/// folder the export rendered in gone.
const String recoverFlavor = 'recover';

/// The flavor whose activity goes away for good while the app is in the background, and its Flutter
/// engine and the export with it.
const String closedFlavor = 'closed';

/// The flavor whose Dart is hot restarted while the export runs, which leaves the engine and the
/// export running.
const String restartFlavor = 'restart';

/// The flavor whose export tells the system nothing of its progress, so that the system takes its task back
/// and the export ends as the example ends it then. No driver runs it: only a phone's system gives such a task.
const String takenBackFlavor = 'taken-back';

/// What a run of the driver can be asked to prove beside a flavor: a killed export, which is two runs
/// of the app, [killFlavor] then [recoverFlavor].
const String killedProof = 'killed';

/// Every proof, in the order a run with none named makes them.
const List<String> proofs = <String>[
  finishFlavor,
  cancelFlavor,
  closedFlavor,
  restartFlavor,
  killedProof,
];

/// How long the app waits after [endedEarly], and between its service and its export after [serviceUp].
const Duration beforeExport = Duration(seconds: 10);

/// How long the app of [closedFlavor] or of [killFlavor] waits in the background before it goes: the
/// driver reads meanwhile that the service and the lock are held.
const Duration beforeGoing = Duration(seconds: 15);

/// What the export's files are called.
const String outputBase = 'background';

/// What the files of the export that the offer leads to are called, which no file of the killed one starts with.
const String againBase = 'again';

/// The folder of the export's files, in the app's files folder.
const String outputPath = 'background_export/container/out';

/// The last line of a run of [flavor] that held.
String proofHeld(String flavor) => '$proofDone $flavor ok';
