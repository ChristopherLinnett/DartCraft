import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'packed_tree.dart';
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

    // The tree as a commit holds it, in a repository of its own: Packing
    // holds that copy, and what it lists is what pub packs of it.
    final packing = await Packing.of(root, shell);
    addTearDown(packing.delete);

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
      packing.copy.write(place, '{}\n');
    }

    final packed = await packing.listed();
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
