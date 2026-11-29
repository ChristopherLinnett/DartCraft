// What keeps the generator and the tests out of the published package: pub leaves out of the archive
// whatever a `.pubignore` in a folder names. The gate's `publish` stage prints what the archive holds.
// And what pub.dev shows of the package as its example.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pana/pana.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../example/integration_test/card_files.dart';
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

  // The parent's Birthday Card is made by the parent's own recipe and put in the example's assets
  // for the integration tests: the repository never holds a copy of it, and so the package never
  // ships one, since pub leaves out what git ignores.
  test('the example\'s template folder ignores every template, and keeps the '
      'folder itself, so the Birthday Card is neither committed nor '
      'published', () {
    const String folder = 'example/$cardFolder';
    expect(
      <String>[
        for (final String line in File(
          p.join(repositoryRoot.path, folder, '.gitignore'),
        ).readAsLinesSync())
          if (line.trim().isNotEmpty && !line.startsWith('#')) line.trim(),
      ],
      <String>['*', '!.gitignore'],
    );
    for (final (String path, bool ignored) in <(String, bool)>[
      ('$folder/$cardTemplate', true),
      ('$folder/another.ectemplate', true),
      ('$folder/$cardStamp', true),
      ('$folder/.gitignore', false),
    ]) {
      final ProcessResult result = Process.runSync('git', <String>[
        'check-ignore',
        '--quiet',
        path,
      ], workingDirectory: repositoryRoot.path);
      expect(
        result.exitCode,
        ignored ? 0 : 1,
        reason: '$path: git should ${ignored ? 'ignore' : 'track'} it',
      );
    }
    final Object? example = loadYaml(
      File(p.join(repositoryRoot.path, 'example', 'pubspec.yaml'))
          .readAsStringSync(),
    );
    expect(
      switch (example) {
        {'flutter': {'assets': final YamlList assets}} => assets.toList(),
        _ => fail('the example declares no assets'),
      },
      contains('$cardFolder/'),
      reason: 'the integration tests read the template from the app\'s assets',
    );
  });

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
