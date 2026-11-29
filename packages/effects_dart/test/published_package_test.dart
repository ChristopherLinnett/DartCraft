// What keeps the generator and the tests out of the published package: pub leaves out of the archive
// whatever a `.pubignore` in a folder names. The gate's `publish` stage prints what the archive holds.
// And what pub.dev shows of the package as its example.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pana/pana.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../example/integration_test/card_files.dart';
import '../example/integration_test/conformance/corpus_files.dart';
import 'support/workbench.dart';

void main() {
  // pub.dev shows one file of `example/` under the package's Example tab: the first, in pana's
  // own order, that the package holds. The example's own code is what a developer copies, so that
  // file is the app's main and not a page that only speaks of it.
  test('pub.dev shows the example app\'s own main as the package\'s '
      'example', () {
    final Object? pubspec = loadYaml(
      File(p.join(repositoryRoot.path, 'pubspec.yaml')).readAsStringSync(),
    );
    final String name = switch (pubspec) {
      {'name': final String name} => name,
      _ => fail('the manifest names no package'),
    };
    final String shown = exampleFileCandidates(name).firstWhere(
      (String path) => File(p.join(repositoryRoot.path, path)).existsSync(),
      orElse: () => fail('the package holds no example pub.dev shows'),
    );
    expect(shown, 'example/lib/main.dart');
  });

  // What the tools put of the parent's in the example's assets for the integration tests is the
  // parent's: the repository never holds a copy of it, and so the package never ships one, since pub
  // leaves out what git ignores. The folder itself is kept, so the app builds with nothing put in it.
  for (final (
        String folder,
        List<String> rules,
        List<String> ignored,
        List<String> kept,
      )
      in <(String, List<String>, List<String>, List<String>)>[
        (
          cardFolder,
          <String>['*', '!.gitignore'],
          <String>[cardTemplate, 'another.ectemplate', cardStamp],
          <String>['.gitignore'],
        ),
        (
          corpusFolder,
          <String>[
            '*',
            '!.gitignore',
            '!$fixturesFolder',
            '$fixturesFolder/*',
            '!$fixturesFolder/.gitignore',
          ],
          <String>[
            corpusFile,
            corpusStamp,
            'another.toml',
            '$fixturesFolder/photo.png',
            '$fixturesFolder/deeper/photo.png',
            'another/photo.png',
          ],
          <String>['.gitignore', '$fixturesFolder/.gitignore'],
        ),
      ]) {
    test('$folder of the example ignores everything put in it, and keeps the '
        'folder itself, so nothing of the parent\'s is committed or published', () {
      final String inPackage = 'example/$folder';
      expect(<String>[
        for (final String line in File(
          p.join(repositoryRoot.path, inPackage, '.gitignore'),
        ).readAsLinesSync())
          if (line.trim().isNotEmpty && !line.startsWith('#')) line.trim(),
      ], rules);
      for (final (String path, bool isIgnored) in <(String, bool)>[
        for (final String path in ignored) (path, true),
        for (final String path in kept) (path, false),
      ]) {
        final ProcessResult result = Process.runSync('git', <String>[
          'check-ignore',
          '--quiet',
          '$inPackage/$path',
        ], workingDirectory: repositoryRoot.path);
        expect(
          result.exitCode,
          isIgnored ? 0 : 1,
          reason: '$path: git should ${isIgnored ? 'ignore' : 'track'} it',
        );
      }
      for (final String path in kept) {
        expect(
          File(p.join(repositoryRoot.path, inPackage, path)).existsSync(),
          isTrue,
          reason:
              '$path keeps its folder in a checkout, where the app declares it as assets',
        );
      }
    });
  }

  test(
    'the example declares each folder the tools put a part of the parent in as '
    'assets, which the integration tests read',
    () {
      final Object? example = loadYaml(
        File(p.join(repositoryRoot.path, 'example', 'pubspec.yaml'))
            .readAsStringSync(),
      );
      expect(
        switch (example) {
          {'flutter': {'assets': final YamlList assets}} => assets.toList(),
          _ => fail('the example declares no assets'),
        },
        containsAll(<String>[
          '$cardFolder/',
          '$corpusFolder/',
          '$corpusFolder/$fixturesFolder/',
        ]),
      );
    },
  );

  test('tool/, test/, and the example\'s integration tests, its tools and the '
      'tests of them each name everything in them as left out of the '
      'published package', () {
    for (final String folder in <String>[
      'tool',
      'test',
      'example/integration_test',
      'example/tool',
      'example/test/tool',
    ]) {
      final File ignore = File(
        p.join(repositoryRoot.path, folder, '.pubignore'),
      );
      expect(ignore.existsSync(), isTrue, reason: ignore.path);
      expect(
        <String>[
          for (final String line in ignore.readAsLinesSync())
            if (line.trim().isNotEmpty && !line.startsWith('#')) line.trim(),
        ],
        <String>['*'],
        reason: ignore.path,
      );
    }
  });
}
