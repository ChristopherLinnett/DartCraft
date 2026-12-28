// Where the parent's conformance corpus lies among the example's assets, and how its lines name
// the folder an engine runs in, named once for the tests that read it, for
// `tool/conformance_corpus.dart`, which puts it there, and for `tool/record_sessions.dart`, whose
// recipes name that folder as the corpus does. It imports nothing, so the tools run on the plain
// Dart VM.

/// The folder of the corpus among the example's assets, from the example's root.
const String corpusFolder = 'assets/conformance';

/// The corpus's own file, in [corpusFolder] and in the parent.
const String corpusFile = 'corpus.toml';

/// The folder the corpus names its fixtures from, in [corpusFolder] and in the parent, beside
/// [corpusFile].
const String fixturesFolder = 'fixtures';

/// What every runner of the corpus holds alike and the corpus cannot say, in [corpusFolder] and in the
/// parent, beside [corpusFile].
const String rulesFile = 'runner-rules.toml';

/// The figures of the pinned engine that the corpus names in place of their values, in [corpusFolder].
const String figuresFile = 'pin-figures.json';

/// The file beside the corpus that names the parent it was put there for.
const String corpusStamp = 'corpus.parent';

/// Where the folder an engine runs in goes in a line it is sent, as the corpus writes it and the
/// recordings' recipes (`tool/record_sessions.dart`) take it: an engine takes only absolute paths
/// of the files it reads and writes, and the folder is not known until the engine runs.
const String containerMarker = '<container>';

/// What puts the corpus where the app reads it, which a failure names.
const String corpusCommand =
    'run `dart run tool/conformance_corpus.dart` in packages/effects_dart, which reads the corpus '
    'from the built parent of the pin, the part `dart run craft_gate:parent build` copies in and '
    'adds to a parent built before, and build the example again';
