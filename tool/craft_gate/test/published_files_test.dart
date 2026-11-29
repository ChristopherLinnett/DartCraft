import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'test_tree.dart';

void main() {
  test('no published package of this repository packs a Package.resolved '
      'the build of a released tree leaves behind', () async {
    final shell = SystemShell();
    final root = coreRepository();
    final packages = await packagesOf(root, shell);
    final published = [
      for (final package in packages)
        if (package.published) package,
    ];
    expect(published.map((package) => package.name), [
      'dart_craft',
      'effects_dart',
    ]);

    // The tree as a commit holds it, in a repository of its own that is
    // never the real one, and whose ignore rules are its own files' alone, as
    // pub reads them: from the repository's root down to each file, none of
    // the machine's, and a folder's `.pubignore` in place of the `.gitignore`
    // beside it. So what git lists of the copy is what pub packs of it.
    final copy = TestTree.bare()
      ..git(['config', 'core.excludesFile', '/dev/null']);
    addTearDown(() => copy.root.deleteSync(recursive: true));
    for (final file in await filesOf(root, shell)) {
      if (!isLink(root, file)) {
        final held = File(p.join(root.path, file));
        File(p.join(copy.root.path, file))
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(held.readAsBytesSync());
      }
    }
    for (final file in await filesOf(copy.root, shell)) {
      if (p.basename(file) != '.pubignore') continue;
      copy.write(p.join(p.dirname(file), '.gitignore'), copy.textOf(file));
    }

    // What a build of a released tree leaves behind, where it leaves it:
    // beside each plugin's manifest, and in each workspace of each package's
    // apps.
    final places = <String>[
      for (final package in published) ...[
        p.join(
          p.relative(package.directory.path, from: root.path),
          'ios',
          package.name,
          'Package.resolved',
        ),
        for (final app in packages)
          if (p.isWithin(package.directory.path, app.directory.path))
            for (final file in xcodeResolutions(app))
              p.relative(file.path, from: root.path),
      ],
    ];
    expect(places, hasLength(6));
    for (final place in places) {
      copy.write(place, '{}\n');
    }

    final packed = await filesOf(copy.root, shell);
    expect(
      [
        for (final place in places)
          if (packed.contains(place)) place,
      ],
      isEmpty,
      reason: 'pub packs each of these',
    );
  });
}
