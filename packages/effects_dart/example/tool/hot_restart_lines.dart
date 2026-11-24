// What the app under a real hot restart (`hot_restart.dart`) and the program that drives it
// (`run_hot_restart.dart`) say to each other. It imports nothing, since the driver runs on the
// plain Dart VM, where Flutter does not.

/// The word every line of the proof starts with.
const String proofWord = 'HOT-RESTART';

/// The line the first Dart prints when its export is under way: the driver restarts on it.
const String restartNow = '$proofWord RESTART-NOW';

/// How the last line of a proof starts: `ok` or `FAIL` follows the flavor.
const String proofDone = '$proofWord DONE';

/// The line of a proof that failed, with what it failed of.
const String proofFailed = '$proofWord FAIL';

/// The name of the `--dart-define` that says which flavor a run proves.
const String flavorDefine = 'hot_restart_flavor';

/// The flavor whose export runs on to its end under the document found after the restart.
const String succeedFlavor = 'succeed';

/// The flavor whose found document is disposed of while the export runs.
const String cancelFlavor = 'cancel';

/// The flavor whose export ends during the restart itself, while no Dart exists to hear it.
const String endedFlavor = 'ended';

/// Every flavor, in the order a run with none named proves them.
const List<String> flavors = <String>[succeedFlavor, cancelFlavor, endedFlavor];

/// The last line of a proof of [flavor] that held.
String proofHeld(String flavor) => '$proofDone $flavor ok';
