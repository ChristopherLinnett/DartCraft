// What the editor under a real restart (`editor_restart.dart`) and the program that drives it
// (`run_editor_restart.dart`) say to each other. It imports nothing, since the driver runs on the
// plain Dart VM, where Flutter does not.

/// The word every line the driver prints starts with.
const String proofWord = 'EDITOR-RESTART';

/// The file the app tells the driver in, in the folder the system keeps for the app: one line of
/// JSON for each start, written once that start has done its part.
const String reportName = 'editor_restart.jsonl';

/// The name of the project the first start makes and the later ones reopen.
const String projectName = 'Holiday';

/// The key of the number of the process that wrote the line.
const String pidKey = 'pid';

/// The key of what the start did: [madeStep] or [reopenedStep].
const String stepKey = 'step';

/// The key of the folder the project is in.
const String folderKey = 'folder';

/// The key of what the media pane says of each file, by its name.
const String mediaKey = 'media';

/// The key of the files of the project the engine does not find.
const String missingKey = 'missing';

/// The key of what the start failed with, when it did.
const String failureKey = 'failure';

/// The step of a start that found no project, made one, put the samples in it and saved it.
const String madeStep = 'made';

/// The step of a start that found the project and opened it.
const String reopenedStep = 'reopened';
