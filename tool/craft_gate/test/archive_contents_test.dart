import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:html/parser.dart' as html;
import 'package:markdown/markdown.dart' as md;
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

/// The files [readme]'s relative links name, read as pub.dev shows the
/// README: rendered to HTML, whose every `href` and `src` is then read by the
/// HTML parser, so that a link of any Markdown form (inline, titled,
/// reference-style, an image's, an autolink) and a raw HTML anchor or image,
/// which the renderer passes through as written, are found alike. A
/// destination that names a scheme names nothing of the archive, and one that
/// is a fragment alone names a place in the README. The rest has its query
/// and fragment taken off the end (`AGENTS.md#the-native-side` names
/// `AGENTS.md`), is decoded (`my%20guide.md`) — an escape that is no text, as
/// `%C0` is none, stays as written — and normalised (`./LICENSE` names
/// `LICENSE`, `./` names the package root, `.`), which pub.dev resolves
/// inside the archive's own README, and which therefore leads nowhere when
/// the file it names is withheld.
List<String> linkedFiles(String readme) {
  final page = html.parseFragment(
    md.markdownToHtml(readme, extensionSet: md.ExtensionSet.gitHubFlavored),
  );
  return [
    for (final element in page.querySelectorAll('[href], [src]'))
      for (final attribute in ['href', 'src'])
        if (element.attributes[attribute] case final destination?)
          ?_fileOfRelativeLink(destination),
  ];
}

/// The file a link [destination] names inside the archive, or null for one
/// that names no file of it.
String? _fileOfRelativeLink(String destination) {
  final uri = Uri.tryParse(destination);
  if (uri != null && (uri.hasScheme || uri.hasAuthority)) return null;
  final cut = destination.indexOf(RegExp('[#?]'));
  final path = cut < 0 ? destination : destination.substring(0, cut);
  if (path.isEmpty) return null;
  try {
    return p.posix.normalize(Uri.decodeFull(path));
  } on FormatException {
    return p.posix.normalize(path);
  }
}

/// Whether the archive, whose files are [packed] from the package's own root,
/// holds what the normalised link [target] names: the package root, which
/// always ships, a file, or a folder some file stands under.
bool isShipped(String target, List<String> packed) =>
    target == '.' ||
    packed.any((file) => file == target || file.startsWith('$target/'));

/// Stands each of [machineLocalFiles] in the copy of every published package
/// of [folders], a map from a package's name to its folder in the copy. The
/// machine writes these while one works, and no commit lists them; they stand
/// in the copy before either listing, as they stand in a real checkout and a
/// real export, so the lines that withhold them bite.
void seedMachineLocalFiles(Packing packing, Map<String, String> folders) {
  for (final folder in folders.entries) {
    if (!archiveContents.containsKey(folder.key)) continue;
    for (final file in machineLocalFiles) {
      packing.copy.write(
        '${folder.value}/$file',
        'made by the machine, listed by no commit\n',
      );
    }
  }
}

/// The two contexts pub packs in: where it reads the repository it lies in,
/// and where it reads no repository at all, as the gate's clean copy is one.
const packingContexts = ['from a checkout', 'from a copy without git'];

void main() {
  test('a link names its file whatever form the link takes', () {
    expect(
      linkedFiles(
        '[a](AGENTS.md#the-native-side) [b](#section) [c](example) '
        '[d](https://example.org/x#y) [e](docs/guide.md#top)\n',
      ),
      ['AGENTS.md', 'example', 'docs/guide.md'],
    );
  });

  test('a titled link and a reference-style link name their files', () {
    expect(
      linkedFiles(
        '[rules](AGENTS.md "Rules") and [again][r] and ![i](pic.png \'T\')\n'
        '\n[r]: AGENTS.md#top "Rules"\n',
      ),
      ['AGENTS.md', 'AGENTS.md', 'pic.png'],
    );
  });

  test('raw HTML links name their files as Markdown ones do', () {
    expect(
      linkedFiles(
        'see <a href="AGENTS.md">rules</a> and <img src="./pic.png">\n'
        '\n<a href="https://example.org/x">out</a> <a href="#top">up</a>\n',
      ),
      ['AGENTS.md', 'pic.png'],
    );
  });

  test('a link to the package root is shipped, one to nothing is not', () {
    const packed = ['lib/a.dart', 'README.md'];
    expect(linkedFiles('[root](.) [root](./)\n'), ['.', '.']);
    expect(isShipped('.', packed), isTrue);
    expect(isShipped('lib', packed), isTrue);
    expect(isShipped('README.md', packed), isTrue);
    expect(isShipped('AGENTS.md', packed), isFalse);
    expect(isShipped('li', packed), isFalse);
  });

  test('an autolink to a scheme names no file', () {
    expect(
      linkedFiles('<https://example.org/AGENTS.md> and <AGENTS.md>\n'),
      isEmpty,
    );
  });

  test(
    'a link is read normalised and decoded, a bad escape kept as written',
    () {
      expect(
        linkedFiles(
          '[a](./LICENSE) [b](my%20guide.md) [c](docs/../NOTICE) [d](bad%zz.md) [e](bad%C0.md)\n',
        ),
        ['LICENSE', 'my guide.md', 'NOTICE', 'bad%zz.md', 'bad%C0.md'],
      );
    },
  );

  group('the machine-local files are seeded only inside the copy', () {
    late Directory outside;
    late File victim;
    late TestTree tree;

    setUp(() {
      tree = TestTree.bare();
      addTearDown(() {
        if (tree.root.existsSync()) tree.root.deleteSync(recursive: true);
      });
      outside = Directory.systemTemp.createTempSync('craft-gate-seed-');
      addTearDown(() => outside.deleteSync(recursive: true));
      victim = File(p.join(outside.path, 'untouched.txt'))
        ..writeAsStringSync('untouched\n');
      tree.write('pkg/pubspec.yaml', 'name: pkg\n');
    });

    test('through a link along the parent of a seeded path', () async {
      tree.link('pkg/example', outside.path);
      tree.commit();
      final seeded = await Packing.of(tree.root, SystemShell());
      addTearDown(seeded.delete);
      expect(
        () => seedMachineLocalFiles(seeded, {'effects_dart': 'pkg'}),
        throwsStateError,
      );
      expect(outside.listSync().map((e) => p.basename(e.path)), [
        'untouched.txt',
      ]);
    });

    test('through a link at a seeded path', () async {
      tree.link('pkg/ios/Package.resolved', victim.path);
      tree.commit();
      final seeded = await Packing.of(tree.root, SystemShell());
      addTearDown(seeded.delete);
      expect(
        () => seedMachineLocalFiles(seeded, {'effects_dart': 'pkg'}),
        throwsStateError,
      );
      expect(victim.readAsStringSync(), 'untouched\n');
    });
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
    seedMachineLocalFiles(packing, folders);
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
              if (!isShipped(target, packed)) target,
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
