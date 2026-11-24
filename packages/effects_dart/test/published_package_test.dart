// What keeps the generator and the tests out of the published package: pub leaves out of the archive
// whatever a `.pubignore` in a folder names. The gate's `publish` stage prints what the archive holds.
// And what pub.dev shows of the package as its example.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pana/pana.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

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

  test('tool/, test/, and the example\'s integration tests and tools each '
      'name everything in them as left out of the published package', () {
    for (final String folder in <String>[
      'tool',
      'test',
      'example/integration_test',
      'example/tool',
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
