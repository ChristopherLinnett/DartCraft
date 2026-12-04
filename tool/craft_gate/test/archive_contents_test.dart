import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'packed_tree.dart';
import 'test_tree.dart';

/// What one published package's archive withholds, and what it must ship.
/// Both are paths from the package's own root. A path ending in `/` names a
/// folder and every file under it; a path holding a `/` names that exact
/// file; a bare name names any file of that name, wherever it lies.
final class ArchiveContents {
  const ArchiveContents({required this.excluded, required this.required});

  /// The paths the archive may not hold: what exists only for working on the
  /// repository, held out by the package's own `.pubignore`.
  final List<String> excluded;

  /// The paths the archive must hold: what an app that depends on the
  /// package, and the example it ships, read or build.
  final List<String> required;
}

/// Every published package whose archive is held here, each with its own
/// lists. A package joins this data and nothing of the check changes: the
/// lists are the finding, the check stands the same for all.
const archiveContents = <String, ArchiveContents>{
  'dart_craft': ArchiveContents(
    excluded: [
      'pigeons/',
      'test/',
      'build/',
      'local.properties',
      'example/test/',
      'example/integration_test/',
      'example/tool/',
      'example/android/app/src/test/',
      'example/android/app/src/androidTest/',
      'example/ios/RunnerTests/',
    ],
    required: [
      'pubspec.yaml',
      'README.md',
      'CHANGELOG.md',
      'LICENSE',
      'NOTICE',
      'lib/',
      'android/',
      'ios/',
      'android/generated/craftbridge.properties',
      'android/parent.gradle.kts',
      'ios/dart_craft/Package.swift',
      'example/',
      'example/README.md',
      'example/lib/main.dart',
      'example/android/',
      'example/ios/Runner/',
      'example/android/app/src/main/kotlin/io/github/christopherlinnett/'
          'dartcraft/dart_craft_example/SurfaceProbe.kt',
      'example/ios/Runner/ExampleProbe.swift',
    ],
  ),
};

/// Each path beginning `example/` that a README names: a word starting at
/// `example/` and holding nothing a path of this repository holds nowhere,
/// whether a backquote, a space or punctuation ends it.
final RegExp examplePaths = RegExp(r'example/[A-Za-z0-9_./-]*');

/// The two contexts pub packs in: where it reads the repository it lies in,
/// and where it reads no repository at all, as the gate's clean copy is one.
const packingContexts = ['from a checkout', 'from a copy without git'];

void main() {
  final shell = SystemShell();
  late Packing packing;
  late Map<String, String> folders;

  setUpAll(() async {
    final root = coreRepository();
    packing = await Packing.of(root, shell);
    folders = {
      for (final package in await packagesOf(root, shell))
        package.name: p.posix.joinAll(
          p.split(p.relative(package.directory.path, from: root.path)),
        ),
    };
  });

  tearDownAll(() => packing.delete());

  for (final entry in archiveContents.entries) {
    final name = entry.key;
    final contents = entry.value;
    for (final context in packingContexts) {
      test(
        '$name ships, $context, only what its app and its example need',
        () async {
          final folder = folders[name]!;
          final listing = context == packingContexts.first
              ? await packing.listed()
              : await packing.listedWithoutRepoRules(folder);
          final packed = [
            for (final file in listing)
              if (file.startsWith('$folder/'))
                file.substring(folder.length + 1),
          ];
          expect(
            packed,
            isNotEmpty,
            reason: '$name: the listing holds nothing of it',
          );

          final withheld = [
            for (final path in contents.excluded)
              for (final file in packed)
                if (_namedBy(path, file)) '$path holds $file',
          ];
          expect(
            withheld,
            isEmpty,
            reason: 'the archive ships paths the package withholds',
          );

          final missing = [
            for (final path in contents.required)
              if (!packed.any((file) => _namedBy(path, file))) path,
          ];
          expect(
            missing,
            isEmpty,
            reason: 'the archive lacks paths the app and the example need',
          );

          final readme = packing.copy.textOf('$folder/README.md');
          final unshipped = [
            for (final cited
                in examplePaths.allMatches(readme).map((match) => match[0]!))
              if (!packed.any((file) => _namedBy(cited, file))) cited,
          ];
          expect(
            unshipped,
            isEmpty,
            reason: 'the README names paths the archive does not ship',
          );
        },
      );
    }
  }
}

/// Whether the packed path [file], from the package's own root, is one
/// [path] names: a folder and all under it when [path] ends in `/`, that
/// exact file when it holds a `/`, and any file of that name when it is a
/// bare name.
bool _namedBy(String path, String file) => path.endsWith('/')
    ? file.startsWith(path)
    : path.contains('/')
    ? file == path || file.startsWith('$path/')
    : p.posix.basename(file) == path;
