// What puts the parent's conformance corpus where the integration tests read it: it takes the corpus
// the pinned commit holds out of the clone of the parent, whatever stands checked out there.

import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../example/integration_test/conformance/corpus_files.dart';
import '../../tool/conformance_corpus.dart';
import '../support/pin_scratch.dart';

/// Runs git in [folder], which must be a scratch repository under the temporary folder: a test never
/// changes a repository it did not make.
String git(Directory folder, List<String> arguments) {
  final ProcessResult common = Process.runSync('git', <String>[
    '-C',
    folder.path,
    'rev-parse',
    '--git-common-dir',
  ]);
  final String where = Directory(
    p.normalize(p.join(folder.path, (common.stdout as String).trim())),
  ).resolveSymbolicLinksSync();
  expect(
    p.isWithin(Directory.systemTemp.resolveSymbolicLinksSync(), where),
    isTrue,
    reason: '$where is no scratch repository',
  );
  final ProcessResult result = Process.runSync('git', <String>[
    '-C',
    folder.path,
    '-c',
    'user.name=scratch',
    '-c',
    'user.email=scratch@example.invalid',
    '-c',
    'commit.gpgsign=false',
    ...arguments,
  ]);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return (result.stdout as String).trim();
}

/// A repository holding a pin, a folder of built parents with the clone of the parent in it, and a
/// package with the example's corpus folder.
final class Scratch extends PinScratch {
  Scratch() : super('0' * 40, 'corpus-tool-') {
    checkout.createSync(recursive: true);
    Process.runSync('git', <String>['init', '--quiet', checkout.path]);
    write('conformance/effects/corpus.toml', 'corpus v1');
    write('conformance/effects/fixtures/a.png', 'a');
    write('conformance/effects/fixtures/b.json', 'b');
    write('README.md', 'not the corpus');
    git(checkout, <String>['add', '.']);
    git(checkout, <String>['commit', '--quiet', '-m', 'one']);
    writePin(git(checkout, <String>['rev-parse', 'HEAD']));
    Directory(p.join(package.path, 'example', corpusFolder, fixturesFolder))
        .createSync(recursive: true);
    File(
      p.join(
        package.path,
        'example',
        corpusFolder,
        fixturesFolder,
        '.gitignore',
      ),
    ).writeAsStringSync('');
  }

  Directory get checkout =>
      Directory(p.join(parents.path, '.checkouts', 'craftbridge'));
  void write(String path, String text) => File(p.join(checkout.path, path))
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);

  String asset(String path) =>
      p.join(package.path, 'example', corpusFolder, path);

  void put() =>
      putCorpus(repository: root, package: package, environment: environment);

  String refusal() => pinRefusalOf(put);
}

void main() {
  test(
    'copies the corpus and each fixture of the checkout at the pin, with the '
    'stamp of the parent they were made for, and nothing else of the parent',
    () {
      final Scratch scratch = Scratch()..put();
      expect(File(scratch.asset(corpusFile)).readAsStringSync(), 'corpus v1');
      expect(File(scratch.asset('fixtures/a.png')).readAsStringSync(), 'a');
      expect(File(scratch.asset('fixtures/b.json')).readAsStringSync(), 'b');
      expect(
        File(scratch.asset(corpusStamp)).readAsStringSync(),
        '${scratch.commit.substring(0, 12)}\n',
        reason: 'the stamp names the parent, so another parent\'s corpus is refused',
      );
      expect(
        Directory(scratch.asset(''))
            .listSync(recursive: true)
            .whereType<File>()
            .map((File file) => p.relative(file.path, from: scratch.asset(''))),
        unorderedEquals(<String>[
          corpusFile,
          corpusStamp,
          'fixtures/.gitignore',
          'fixtures/a.png',
          'fixtures/b.json',
        ]),
      );
    },
  );

  test('puts again what an earlier put left, removing a fixture the parent no '
      'longer has and keeping the file that keeps the folder', () {
    final Scratch scratch = Scratch()..put();
    File(scratch.asset('fixtures/stale.png')).writeAsStringSync('stale');
    scratch.write('conformance/effects/corpus.toml', 'corpus v2');
    git(scratch.checkout, <String>['commit', '--quiet', '-am', 'two']);
    scratch.writePin(git(scratch.checkout, <String>['rev-parse', 'HEAD']));
    scratch.put();
    expect(File(scratch.asset(corpusFile)).readAsStringSync(), 'corpus v2');
    expect(File(scratch.asset('fixtures/stale.png')).existsSync(), isFalse);
    expect(File(scratch.asset('fixtures/.gitignore')).existsSync(), isTrue);
  });

  test(
    'reads the corpus the pin names, whatever commit stands checked out, with '
    'a change to the corpus or with a file it gained',
    () {
      final Scratch scratch = Scratch();
      final String pinned = scratch.commit;
      scratch.write('conformance/effects/corpus.toml', 'corpus v2');
      scratch.write('conformance/effects/fixtures/a.png', 'a v2');
      git(scratch.checkout, <String>['commit', '--quiet', '-am', 'two']);
      expect(
        git(scratch.checkout, <String>['rev-parse', 'HEAD']),
        isNot(pinned),
        reason: 'another commit stands checked out',
      );
      scratch.write('conformance/effects/corpus.toml', 'edited');
      scratch.write('conformance/effects/fixtures/new.png', 'new');
      scratch.put();
      expect(File(scratch.asset(corpusFile)).readAsStringSync(), 'corpus v1');
      expect(File(scratch.asset('fixtures/a.png')).readAsStringSync(), 'a');
      expect(File(scratch.asset('fixtures/new.png')).existsSync(), isFalse);
      expect(
        File(scratch.asset(corpusStamp)).readAsStringSync(),
        '${pinned.substring(0, 12)}\n',
      );
    },
  );

  test('reads the bytes of a file as they are', () {
    final Scratch scratch = Scratch();
    final List<int> bytes = <int>[
      for (int byte = 0; byte < 256; byte++) byte,
      13,
      10,
    ];
    File(p.join(scratch.checkout.path, 'conformance/effects/fixtures/b.json'))
        .writeAsBytesSync(bytes);
    git(scratch.checkout, <String>['commit', '--quiet', '-am', 'bytes']);
    scratch.writePin(git(scratch.checkout, <String>['rev-parse', 'HEAD']));
    scratch.put();
    expect(File(scratch.asset('fixtures/b.json')).readAsBytesSync(), bytes);
  });

  test('refuses a clone that does not hold the pinned commit, with the command '
      'that fetches it, and leaves what stands there', () {
    final Scratch scratch = Scratch()..put();
    scratch.writePin('f' * 40);
    expect(
      scratch.refusal(),
      '${scratch.checkout.path} holds no commit ${'f' * 40}, which the repository pins; fetch it '
      'with: git -C "${scratch.checkout.path}" fetch origin',
    );
    expect(File(scratch.asset(corpusFile)).readAsStringSync(), 'corpus v1');
    expect(File(scratch.asset(corpusStamp)).existsSync(), isTrue);
  });

  test('refuses a folder of built parents with no clone of the parent, with the '
      'command that makes it, and an environment that names none', () {
    final Scratch scratch = Scratch();
    scratch.checkout.deleteSync(recursive: true);
    expect(
      scratch.refusal(),
      'the folder of built parents holds no clone of the parent in ${scratch.checkout.path}, which '
      '$parentBuildCommand makes as it builds one; make it with: '
      'git clone https://example.invalid/craftbridge "${scratch.checkout.path}"',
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

  test('refuses a pinned commit that holds no corpus', () {
    final Scratch scratch = Scratch();
    git(scratch.checkout, <String>[
      'rm',
      '--quiet',
      '-r',
      'conformance/effects/corpus.toml',
    ]);
    git(scratch.checkout, <String>['commit', '--quiet', '-m', 'none']);
    scratch.writePin(git(scratch.checkout, <String>['rev-parse', 'HEAD']));
    expect(
      scratch.refusal(),
      '${scratch.checkout.path} holds no $parentCorpusFolder/$corpusFile at the pinned commit '
      '${scratch.commit}',
    );
  });

  for (final (String what, void Function(Scratch scratch, String at) make)
      in <(String, void Function(Scratch scratch, String at))>[
        (
          'a folder',
          (Scratch scratch, String at) => scratch.write('$at/c.png', 'c'),
        ),
        (
          'a link',
          (Scratch scratch, String at) =>
              Link(p.join(scratch.checkout.path, at)).createSync('a.png'),
        ),
      ]) {
    test('refuses $what among the fixtures, which is no file to put, and leaves '
        'what stands there', () {
      final Scratch scratch = Scratch()..put();
      const String odd = 'conformance/effects/fixtures/odd';
      make(scratch, odd);
      git(scratch.checkout, <String>['add', '.']);
      git(scratch.checkout, <String>['commit', '--quiet', '-m', 'odd']);
      scratch.writePin(git(scratch.checkout, <String>['rev-parse', 'HEAD']));
      expect(
        scratch.refusal(),
        '$odd is no file at the pinned commit ${scratch.commit}: the fixtures of the corpus are the '
        'files of one folder',
      );
      expect(File(scratch.asset(corpusFile)).readAsStringSync(), 'corpus v1');
      expect(File(scratch.asset(corpusStamp)).existsSync(), isTrue);
    });
  }

  test('a corpus with no fixtures is put with none', () {
    final Scratch scratch = Scratch()..put();
    git(scratch.checkout, <String>[
      'rm',
      '--quiet',
      '-r',
      'conformance/effects/fixtures',
    ]);
    git(scratch.checkout, <String>['commit', '--quiet', '-m', 'none']);
    scratch.writePin(git(scratch.checkout, <String>['rev-parse', 'HEAD']));
    scratch.put();
    expect(
      Directory(scratch.asset(fixturesFolder))
          .listSync()
          .map((FileSystemEntity entry) => p.basename(entry.path)),
      <String>['.gitignore'],
    );
  });

  // Git is only asked: the clone is one a build of the parent may be working in.
  test('changes nothing of the clone', () {
    final Scratch scratch = Scratch();
    Map<String, String> held() => <String, String>{
      for (final FileSystemEntity entry in scratch.checkout.listSync(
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
