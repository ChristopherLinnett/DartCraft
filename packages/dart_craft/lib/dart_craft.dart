/// The universal core of the Craft apps' Flutter plugins.
///
/// One Craft app's plugin, such as `effects_dart`, depends on this package for
/// everything that is the same whichever app's engine it drives.
library;

export 'src/craft_engine.dart' show CraftEngine;
export 'src/craft_exception.dart' hide refusalOf, reportOf;
export 'src/folders.dart';
export 'src/frames.dart' show FrameData, FrameLayout;
export 'src/gpu_choice.dart';
export 'src/gpu_refusal.dart';
export 'src/jobs.dart' show CraftJob;
export 'src/json_decoding.dart' hide decodeReply;
export 'src/json_values.dart';
export 'src/preview.dart' hide Previews;
export 'src/progress.dart';
export 'src/recovery.dart' hide carriedRecovery;
export 'src/tasks.dart'
    show
        TaskEvent,
        TaskLanded,
        TasksMissed,
        maxTaskBacklogBytes,
        maxTaskBacklogWords;
