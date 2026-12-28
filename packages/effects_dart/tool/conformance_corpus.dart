// Puts the parent's conformance corpus where the example's integration tests read it,
// `example/assets/conformance/`, which git ignores, so the corpus is never committed and the
// package never publishes it.
//
//   dart run tool/conformance_corpus.dart
//
// The corpus is the parent's own, and no copy of it is kept here. The corpus is a part of the built
// parent, and so are the two files its runners read with it, the rules they hold alike and the figures
// of the pinned engine it names: `dart run craft_gate:parent build` copies them from the parent's
// checkout when it builds a parent, and adds them to a parent built before it held them. The read
// asks that built parent, so a folder of built parents is all it needs: no git, and no clone of the
// parent. The pinned parent's commit is written beside the corpus, and the integration tests refuse a
// corpus that names another.

import 'dart:io';
import 'dart:typed_data';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;

import '../example/integration_test/conformance/corpus_files.dart';
import 'put_tool.dart';

/// The parent's conformance corpus as its built parent holds it.
final class PinnedCorpus {
  const PinnedCorpus._(this.corpus, this.rules, this.figures, this.fixtures);

  /// Reads the corpus of the built parent of [pin], in the folder of built parents [environment]
  /// names ([Parent.built]): the corpus file and the two its runners read with it, each as the made
  /// part it is ([Parent.madePart]), and the files of its fixtures folder beside it.
  ///
  /// Throws a [PinRefusal] when [environment] names no folder of built parents, when that folder
  /// holds no built parent of the pin, when that parent holds one of the three not — a parent built
  /// before the command made it, named with the command that adds it — and when one of them is no file
  /// of its own, the fixtures folder is no folder of its own, or an entry of that folder is anything
  /// but a file.
  factory PinnedCorpus.read({
    required Parent pin,
    required Map<String, String> environment,
  }) {
    final Directory built = pin.built(environment);
    // A part is weighed by what stands at its name, and a link stands there
    // only as a link: bytes read through one are the corpus holding what
    // lies outside the built parent, which is what the part's byte-for-byte
    // promise cannot cover. So nothing here reads through a link: each of
    // the three shapes the corpus is made of — a file of its own, its fixtures
    // folder, and each fixture — must stand as its own.
    Uint8List held(String part) {
      final File file = pin.madePart(built, part);
      if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw PinRefusal(
          '${file.path} is no file in the built parent ${built.path}: a part '
          'of the corpus is the one file it is named by, as it stands there',
        );
      }
      return file.readAsBytesSync();
    }

    final Uint8List corpus = held(builtParentCorpus);
    final Uint8List rules = held(builtParentCorpusRules);
    final Uint8List figures = held(builtParentCorpusFigures);
    final Directory fixtures = Directory(
      p.joinAll([built.path, ...builtParentCorpusFixtures.split('/')]),
    );
    final FileSystemEntityType fixturesType = FileSystemEntity.typeSync(
      fixtures.path,
      followLinks: false,
    );
    if (fixturesType != FileSystemEntityType.notFound &&
        fixturesType != FileSystemEntityType.directory) {
      throw PinRefusal(
        '${fixtures.path} is no folder in the built parent ${built.path}: '
        'the fixtures of the corpus are the files of one folder',
      );
    }
    return PinnedCorpus._(corpus, rules, figures, <String, Uint8List>{
      for (final FileSystemEntity entry
          in fixturesType == FileSystemEntityType.directory
              ? fixtures.listSync(followLinks: false)
              : <FileSystemEntity>[])
        p.basename(entry.path): entry is File
            ? entry.readAsBytesSync()
            : throw PinRefusal(
                '${entry.path} is no file in the built parent ${built.path}: '
                'the fixtures of the corpus are the files of one folder',
              ),
    });
  }

  /// The corpus's own file.
  final Uint8List corpus;

  /// What every runner of the corpus holds alike.
  final Uint8List rules;

  /// The figures of the pinned engine the corpus names.
  final Uint8List figures;

  /// The files of the corpus's fixtures folder, by name.
  final Map<String, Uint8List> fixtures;
}

/// Writes the corpus of the parent at the pin of [repository], as [environment] names the folder of
/// built parents, into the example of [package]: its file, the two its runners read with it, the files
/// of its fixtures folder, and the file beside them that names the parent they were put there for, the
/// last written and the first removed, so a put that did not end leaves a corpus the tests refuse. What
/// an earlier put left of a fixture the parent no longer has is removed. Throws a [PinRefusal] where
/// [PinnedCorpus.read] does, and where the pin cannot be read, with what stands there as it was.
void putCorpus({
  required Directory repository,
  required Directory package,
  required Map<String, String> environment,
}) {
  final Parent pin = Parent.read(repository);
  final PinnedCorpus held = PinnedCorpus.read(
    pin: pin,
    environment: environment,
  );
  final String target = p.join(package.path, 'example', corpusFolder);
  final Directory fixtures = Directory(p.join(target, fixturesFolder))
    ..createSync(recursive: true);
  final File stamp = File(p.join(target, corpusStamp));
  for (final File old in <File>[
    stamp,
    for (final FileSystemEntity entry in fixtures.listSync())
      if (entry is File && p.basename(entry.path) != '.gitignore') entry,
  ]) {
    if (old.existsSync()) old.deleteSync();
  }
  for (final (String name, Uint8List bytes) in <(String, Uint8List)>[
    (corpusFile, held.corpus),
    (rulesFile, held.rules),
    (figuresFile, held.figures),
  ]) {
    File(p.join(target, name)).writeAsBytesSync(bytes);
  }
  for (final MapEntry<String, Uint8List> fixture in held.fixtures.entries) {
    File(p.join(fixtures.path, fixture.key)).writeAsBytesSync(fixture.value);
  }
  writeStamp(pin, stamp.path);
}

void main(List<String> arguments) =>
    runPutTool('conformance_corpus', arguments, putCorpus);
