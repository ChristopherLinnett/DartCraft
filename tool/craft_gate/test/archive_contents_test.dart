import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'packed_tree.dart';
import 'test_tree.dart';

/// What one published package's archive withholds and what it must ship.
/// Both are paths from the
/// package's own root: a path ending in `/` names a folder and every file
/// under it, and any other path names that exact file — except on
/// [excluded], where a bare name with no `/` before its last character
/// names whatever answers to that name wherever it lies, which is how
/// `local.properties` stands withheld from every `android/` folder at
/// once and `build/` from every `build` folder at once, as gitignore and
/// pub read a rule of no slash.
final class ArchiveContents {
  const ArchiveContents({required this.excluded, required this.required});

  /// The paths the archive may not hold: what exists only for working on the
  /// repository, held out by the package's own `.pubignore`.
  final List<String> excluded;

  /// The paths the archive must hold: what an app that depends on the
  /// package, and the example it ships, read or build.
  final List<String> required;
}

/// Files the machine writes into a package while one works on the repository
/// and no commit lists — build output, a `local.properties`, an editor's
/// `.iml`, the `Package.resolved` Swift Package Manager records — as paths from each package's own root, the same for every package
/// since the machine writes the same files into each. One stands in the copy
/// at each path before it is listed, so the lines that withhold such files
/// are weighed rather than assumed: withhold one less and the listing names
/// the file and the check fails. A package's `.pubignore` replaces its
/// `.gitignore` for pub, and a copy without git reads no rule above the
/// package, so a rule only a `.gitignore` held, the package's or the
/// repository's, is lost from the archive unless the `.pubignore` says it
/// again, which this list catches. The repository's rules that name a path
/// with a segment beginning in `.` need no line: pub packs no such path.
const machineLocalFiles = [
  'build/made-by-the-machine.txt',
  'android/build/made-by-the-machine.txt',
  'example/build/made-by-the-machine.txt',
  'example/android/local.properties',
  'made-by-the-machine.iml',
  'ios/Package.resolved',
  'example/ios/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved',
];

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
  'effects_dart': ArchiveContents(
    excluded: [
      'AGENTS.md',
      'test/',
      'tool/',
      'build/',
      'local.properties',
      'example/test/',
      'example/integration_test/',
      'example/tool/',
      'example/android/app/src/test/',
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
      'ios/effects_dart/Package.swift',
      'example/',
      'example/pubspec.yaml',
      'example/lib/main.dart',
      'example/lib/tour.dart',
      'example/android/',
      'example/ios/Runner/',
      'example/android/app/src/main/kotlin/io/github/christopherlinnett/'
          'effectsdart/effects_dart_example/MainActivity.kt',
      'example/ios/Runner/AppDelegate.swift',
    ],
  ),
};

/// Each path beginning `example/` that a README names: a word starting at
/// `example/` and holding nothing a path of this repository holds nowhere,
/// whether a backquote, a space or punctuation ends it.
final RegExp examplePaths = RegExp(r'example/[A-Za-z0-9_./-]*');

/// Each relative target of a README's Markdown link: a link with no scheme,
/// which pub.dev resolves inside the archive's own README and which
/// therefore leads nowhere when the file it names is withheld.
final RegExp relativeLinks = RegExp(r'\]\(([^)#:\s]*)(?:#[^)\s]*)?\)');

/// The files [readme]'s relative links name, a fragment taken off the end of
/// each: `AGENTS.md#the-native-side` names `AGENTS.md`. A link of a fragment
/// alone names a place in the README itself and no file.
List<String> linkedFiles(String readme) => [
  for (final match in relativeLinks.allMatches(readme))
    if (match[1]!.isNotEmpty) match[1]!,
];

/// The two contexts pub packs in: where it reads the repository it lies in,
/// and where it reads no repository at all, as the gate's clean copy is one.
const packingContexts = ['from a checkout', 'from a copy without git'];

void main() {
  test('a link names its file whether or not a fragment follows it', () {
    expect(
      linkedFiles(
        '[a](AGENTS.md#the-native-side) [b](#section) [c](example) '
        '[d](https://example.org/x#y) [e](docs/guide.md#top)',
      ),
      ['AGENTS.md', 'example', 'docs/guide.md'],
    );
  });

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
    // The machine writes these while one works, and no commit lists them;
    // they stand in the copy before either listing, as they stand in a real
    // checkout and a real export, so the lines that withhold them bite.
    for (final folder in folders.entries) {
      if (!archiveContents.containsKey(folder.key)) continue;
      for (final file in machineLocalFiles) {
        packing.copy.write(
          '${folder.value}/$file',
          'made by the machine, listed by no commit\n',
        );
      }
    }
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

          // A listing weighs a link as the link it is; pub weighs it by what
          // it leads to — a folder link as every file of that folder — and
          // that walk is more than any listing of a copy can show. A
          // published package therefore ships no link of its own.
          final links = [
            for (final file in packed)
              if (isLink(packing.copy.root, '$folder/$file')) file,
          ];
          expect(
            links,
            isEmpty,
            reason:
                '$name: the archive would ship a link, whose bytes '
                'and walk stand where its own words point',
          );

          final withheld = [
            for (final path in [...contents.excluded, ...machineLocalFiles])
              for (final file in packed)
                if (_names(path, file, bareNameAnywhere: true))
                  '$path holds $file',
          ];
          expect(
            withheld,
            isEmpty,
            reason: 'the archive ships paths the package withholds',
          );

          final missing = [
            for (final path in contents.required)
              if (!packed.any(
                (file) => _names(path, file, bareNameAnywhere: false),
              ))
                path,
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
              if (!packed.any(
                (file) => _names(cited, file, bareNameAnywhere: false),
              ))
                cited,
          ];
          expect(
            unshipped,
            isEmpty,
            reason: 'the README names paths the archive does not ship',
          );

          final deadLinks = [
            for (final target in linkedFiles(readme))
              if (!packed.any(
                (file) =>
                    file == target ||
                    file.startsWith(target.endsWith('/') ? target : '$target/'),
              ))
                target,
          ];
          expect(
            deadLinks,
            isEmpty,
            reason: 'the README links to paths the archive does not ship',
          );
        },
      );
    }
  }
}

/// Whether the packed path [file], from the package's own root, is one
/// [path] names. A [path] ending in `/` names that folder and every file
/// under it. Only an excluded [path] whose last `/` is its only one, a
/// folder named bare, may when [bareNameAnywhere] also name that folder
/// wherever it lies, which is how gitignore and pub read a rule of no
/// slash: withheld so, `build/` stands out of every `build` folder at
/// once, and narrowing the rule to the package root alone lets a nested
/// one through to the archive. Any other [path] names that exact file of
/// the archive — only a bare [path], one holding no `/`, may when
/// [bareNameAnywhere] also name any file of that name wherever it lies,
/// which is how one withheld entry covers `local.properties` in every
/// `android/` folder at once, while a required bare name must stand where
/// the archive root names it.
bool _names(String path, String file, {required bool bareNameAnywhere}) {
  if (path.endsWith('/')) {
    return bareNameAnywhere && !path.substring(0, path.length - 1).contains('/')
        ? file.startsWith(path) || file.contains('/$path')
        : file.startsWith(path);
  }
  return bareNameAnywhere && !path.contains('/')
      ? p.posix.basename(file) == path
      : file == path;
}
