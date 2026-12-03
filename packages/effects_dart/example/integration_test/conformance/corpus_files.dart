// Where the parent's conformance corpus lies among the example's assets, named once for the tests
// that read it and for `tool/conformance_corpus.dart`, which puts it there. It imports nothing, so
// the tool runs on the plain Dart VM.

/// The folder of the corpus among the example's assets, from the example's root.
const String corpusFolder = 'assets/conformance';

/// The corpus's own file, in [corpusFolder] and in the parent.
const String corpusFile = 'corpus.toml';

/// The folder the corpus names its fixtures from, in [corpusFolder] and in the parent, beside
/// [corpusFile].
const String fixturesFolder = 'fixtures';

/// The file beside the corpus that names the parent it was put there for.
const String corpusStamp = 'corpus.parent';

/// What puts the corpus where the app reads it, which a failure names.
const String corpusCommand =
    'run `dart run tool/conformance_corpus.dart` in packages/effects_dart, which reads the corpus '
    'from the built parent of the pin, the part `dart run craft_gate:parent build` copies in and '
    'adds to a parent built before, and build the example again';
