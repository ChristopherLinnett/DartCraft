// The workbench's own rule: what it writes as generated files never reaches the repository's.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/workbench.dart';

void main() {
  test('a source that reaches the generated folder leaves the repository\'s '
      'generated file as it is, and the bench holds the one it was given', () {
    final File real = File(
      p.join(repositoryRoot.path, 'lib', 'src', 'generated', 'facade.dart'),
    );
    final String before = real.readAsStringSync();
    // `templates.dart` imports the generated facade.
    final Workbench bench = Workbench.create(
      <String, String>{'facade.dart': '// the bench\'s own\n'},
      from: <String>['lib/src/templates.dart'],
    );
    addTearDown(bench.dispose);
    expect(real.readAsStringSync(), before);
    expect(
      File(
        p.join(bench.directory.path, 'lib', 'src', 'generated', 'facade.dart'),
      ).readAsStringSync(),
      '// the bench\'s own\n',
    );
  });

  test('a generated file named out of the generated folder is refused, and '
      'the repository\'s source it would reach through its link is as it '
      'was', () {
    final File real = File(
      p.join(repositoryRoot.path, 'lib', 'src', 'effects_engine.dart'),
    );
    final String before = real.readAsStringSync();
    expect(
      () => Workbench.create(
        <String, String>{'../effects_engine.dart': '// the bench\'s own\n'},
        from: <String>['lib/src/effects_engine.dart'],
      ),
      throwsArgumentError,
    );
    expect(real.readAsStringSync(), before);
  });

  test('a generated file named by an absolute path is refused, and nothing is '
      'written where the name points', () {
    final File outside = File('/tmp/workbench-outside-evil.dart');
    if (outside.existsSync()) outside.deleteSync();
    expect(
      () => Workbench.create(<String, String>{
        outside.path: '// the bench\'s own\n',
      }, from: const <String>[]),
      throwsArgumentError,
    );
    expect(outside.existsSync(), isFalse);
  });

  test('a folder named as a source to link is refused before anything is '
      'linked or written', () {
    // A link put where a generated file goes would be written through: the guard stands before
    // every link and every write, and the source it cannot read stops the workbench first.
    expect(
      () => Workbench.create(
        <String, String>{'facade.dart': '// the bench\'s own\n'},
        from: <String>['lib/src/generated'],
      ),
      throwsA(isA<FileSystemException>()),
    );
  });
}
