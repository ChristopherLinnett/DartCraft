// What puts the parent's conformance corpus where the integration tests read it: it takes the
// corpus the built parent of the pin holds, and nothing else of that parent.

import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../example/integration_test/conformance/corpus_files.dart';
import '../../tool/conformance_corpus.dart';
import '../support/pin_scratch.dart';

/// The path of [part], one of the corpus's files, in [folder]: split as the parts of a built
/// parent always are, so no second spelling of their folders exists.
String at(String folder, String part) =>
    p.joinAll([folder, ...part.split('/')]);

/// Each file of the corpus that is a part of a built parent, with the words a refusal calls it and the
/// name it is put by.
const List<(String, String, String)> parts = <(String, String, String)>[
  (builtParentCorpus, 'conformance corpus', corpusFile),
  (builtParentCorpusRules, 'file of the corpus\'s rules', rulesFile),
  (builtParentCorpusFigures, 'file of the corpus\'s figures', figuresFile),
];

/// A repository holding a pin, a folder of built parents with a built parent of the pin in it —
/// [parts], fixtures, and a file beside them that is none of the corpus — and a package with the
/// example's corpus folder. Nothing of it is a clone of the parent: reading the corpus runs no git.
final class Scratch extends PinScratch {
  Scratch() : super('0' * 40, 'corpus-tool-') {
    for (final (String part, String words, _) in parts) {
      write(part, '$words v1');
    }
    write('$builtParentCorpusFixtures/a.png', 'a');
    write('$builtParentCorpusFixtures/b.json', 'b');
    write('README.md', 'not the corpus');
    Directory(p.join(package.path, 'example', corpusFolder, fixturesFolder))
        .createSync(recursive: true);
    File(
      at(
        p.join(package.path, 'example', corpusFolder),
        '$fixturesFolder/.gitignore',
      ),
    ).writeAsStringSync('');
  }

  /// The built parent of the pin, as the command leaves it: corpus and fixtures among what it holds.
  Directory get built => builtParentIn(parents.path, commit);

  void write(String part, String text) => File(at(built.path, part))
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);

  void writeBytes(String part, List<int> bytes) => File(at(built.path, part))
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  void removeFile(String part) => File(at(built.path, part)).deleteSync();

  void removeFolder(String part) =>
      Directory(at(built.path, part)).deleteSync(recursive: true);

  String asset(String path) =>
      p.join(package.path, 'example', corpusFolder, path);

  void put() =>
      putCorpus(repository: root, package: package, environment: environment);

  String refusal() => pinRefusalOf(put);

  /// Holds what is put to be each of [parts] as this built parent first held it, with a stamp.
  void expectFirstPut() {
    for (final (_, String words, String file) in parts) {
      expect(File(asset(file)).readAsStringSync(), '$words v1');
    }
    expect(File(asset(corpusStamp)).existsSync(), isTrue);
  }
}

void main() {
  test('copies the corpus and each fixture of the built parent, with the stamp '
      'of the parent they were made for, and nothing else of that parent', () {
    final Scratch scratch = Scratch()
      ..put()
      ..expectFirstPut();
    expect(File(scratch.asset('fixtures/a.png')).readAsStringSync(), 'a');
    expect(File(scratch.asset('fixtures/b.json')).readAsStringSync(), 'b');
    expect(
      File(scratch.asset(corpusStamp)).readAsStringSync(),
      '${scratch.commit.substring(0, 12)}\n',
      reason:
          'the stamp names the parent, so another parent\'s corpus is refused',
    );
    expect(
      Directory(scratch.asset(''))
          .listSync(recursive: true)
          .whereType<File>()
          .map((File file) => p.relative(file.path, from: scratch.asset(''))),
      unorderedEquals(<String>[
        for (final (_, _, String file) in parts) file,
        corpusStamp,
        'fixtures/.gitignore',
        'fixtures/a.png',
        'fixtures/b.json',
      ]),
    );
  });

  test('puts again what an earlier put left, removing a fixture the parent no '
      'longer has and keeping the file that keeps the folder', () {
    final Scratch scratch = Scratch()..put();
    File(scratch.asset('fixtures/stale.png')).writeAsStringSync('stale');
    scratch.write(builtParentCorpus, 'corpus v2');
    scratch.removeFile('$builtParentCorpusFixtures/b.json');
    scratch.put();
    expect(File(scratch.asset(corpusFile)).readAsStringSync(), 'corpus v2');
    expect(File(scratch.asset('fixtures/stale.png')).existsSync(), isFalse);
    expect(File(scratch.asset('fixtures/b.json')).existsSync(), isFalse);
    expect(File(scratch.asset('fixtures/.gitignore')).existsSync(), isTrue);
  });

  test('reads the bytes of a file as they are', () {
    final Scratch scratch = Scratch();
    final List<int> bytes = <int>[
      for (int byte = 0; byte < 256; byte++) byte,
      13,
      10,
    ];
    scratch.writeBytes('$builtParentCorpusFixtures/b.json', bytes);
    scratch.put();
    expect(File(scratch.asset('fixtures/b.json')).readAsBytesSync(), bytes);
  });

  for (final (String part, String words, _) in parts) {
    test('refuses a built parent that holds no $words, in the words of the '
        'part and with the command that adds it, and leaves what stands '
        'there', () {
      final Scratch scratch = Scratch()..put();
      scratch.removeFile(part);
      expect(
        scratch.refusal(),
        'the built parent in ${scratch.built.path} holds no $words '
        '($part): it was built before the command made one, and '
        'the command adds it to a parent built before: '
        '$parentBuildCommand ${scratch.commit}',
      );
      scratch.expectFirstPut();
    });
  }

  test('refuses a folder of built parents that holds no built parent of the '
      'pin, with the command that builds it, and an environment that names '
      'none', () {
    final Scratch scratch = Scratch();
    scratch.writePin('f' * 40);
    expect(
      scratch.refusal(),
      'no built CraftBridge parent for the pinned commit ${scratch.commit} '
      'in ${scratch.built.path}; build that commit with $parentBuildCommand',
    );
    expect(
      pinRefusalOf(
        () => putCorpus(
          repository: scratch.root,
          package: scratch.package,
          environment: <String, String>{},
        ),
      ),
      parentsNotSet,
    );
  });

  for (final (String what, void Function(Scratch scratch, String odd) make)
      in <(String, void Function(Scratch scratch, String odd))>[
        (
          'a folder',
          (Scratch scratch, String odd) => Directory(odd).createSync(),
        ),
        (
          'a link',
          (Scratch scratch, String odd) => Link(odd).createSync('a.png'),
        ),
      ]) {
    test('refuses $what among the fixtures of the built parent, which is no '
        'file to put, and leaves what stands there', () {
      final Scratch scratch = Scratch()..put();
      final String odd = at(
        at(scratch.built.path, builtParentCorpusFixtures),
        'odd',
      );
      make(scratch, odd);
      expect(
        scratch.refusal(),
        '$odd is no file in the built parent ${scratch.built.path}: the '
        'fixtures of the corpus are the files of one folder',
      );
      scratch.expectFirstPut();
    });
  }

  for (final (String part, String words, _) in parts) {
    test('refuses a link standing where the $words belongs, which is no file '
        'of its own to put either, and leaves what stands there', () {
      final Scratch scratch = Scratch()..put();
      final String odd = at(scratch.built.path, part);
      scratch.removeFile(part);
      Link(odd).createSync(at(scratch.built.path, 'README.md'));
      expect(
        scratch.refusal(),
        '$odd is no file in the built parent ${scratch.built.path}: a part of '
        'the corpus is the one file it is named by, as it stands there',
      );
      scratch.expectFirstPut();
    });
  }

  test('refuses a link standing where the fixtures folder belongs, which is '
      'no folder of its own to read either, and leaves what stands there', () {
    final Scratch scratch = Scratch()..put();
    final String fixtures = at(scratch.built.path, builtParentCorpusFixtures);
    scratch.removeFolder(builtParentCorpusFixtures);
    Link(fixtures).createSync('elsewhere');
    expect(
      scratch.refusal(),
      '$fixtures is no folder in the built parent ${scratch.built.path}: the '
      'fixtures of the corpus are the files of one folder',
    );
    scratch.expectFirstPut();
  });

  test('a corpus with no fixtures is put with none', () {
    final Scratch scratch = Scratch()..put();
    scratch.removeFolder(builtParentCorpusFixtures);
    scratch.put();
    expect(
      Directory(scratch.asset(fixturesFolder))
          .listSync()
          .map((FileSystemEntity entry) => p.basename(entry.path)),
      <String>['.gitignore'],
    );
  });

  // The built parent is read-only and never changes: a put asks it for files and writes nothing.
  test('changes nothing of the built parent', () {
    final Scratch scratch = Scratch();
    Map<String, String> held() => <String, String>{
      for (final FileSystemEntity entry in scratch.built.listSync(
        recursive: true,
      ))
        if (entry is File)
          entry.path: '${entry.lastModifiedSync()} ${entry.lengthSync()}',
    };
    final Map<String, String> before = held();
    scratch.put();
    expect(held(), before);
  });
}
