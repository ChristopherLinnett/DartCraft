// What keeps the generator and the tests out of the published package: pub leaves out of the archive
// whatever a `.pubignore` in a folder names. The gate's `publish` stage prints what the archive holds.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/workbench.dart';

void main() {
  test('tool/ and test/ each name everything in them as left out of the '
      'published package', () {
    for (final String folder in <String>['tool', 'test']) {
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
