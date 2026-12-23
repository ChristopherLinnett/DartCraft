/// The hand-written sources of the package that the generated files import,
/// named once: for the writer that imports them, and for the scope that reads
/// what they declare.
library;

/// The folder the hand-written sources lie in, from the package's root. The
/// generated folder lies one below it.
const String sourcesFolder = 'lib/src';

/// How a file of the generated folder reaches [sourcesFolder].
const String fromGenerated = '..';

/// The source that declares the engine.
const String engineSource = 'effects_engine.dart';

/// The source that declares the entry every generated method calls.
const String entrySource = 'command_entry.dart';

/// The source that declares the step a typed step answers.
const String stepSource = 'run_step.dart';

/// The source that declares a value of a reply, which every view of one reads.
const String replyValueSource = 'state/reply_value.dart';

/// The source that declares what a described value is read through.
const String replyViewsSource = 'state/reply_views.dart';

/// Every source above: what a generated file may import of the package.
const List<String> importedSourceNames = <String>[
  engineSource,
  entrySource,
  stepSource,
  replyValueSource,
  replyViewsSource,
];
