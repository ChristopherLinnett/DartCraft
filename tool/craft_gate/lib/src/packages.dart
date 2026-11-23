import 'dart:io';

import 'package:package_config/package_config.dart'
    show PackageConfig, PackageConfigError, findPackageConfigAndFile;
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'shell.dart';

/// One Dart package of the repository under the gate.
final class Package {
  /// The package whose manifest is the `pubspec.yaml` in [directory].
  Package({
    required this.directory,
    required this.name,
    required this.usesFlutter,
    required this.published,
    required this.directDependencies,
    required this.overrides,
  });

  /// Reads the package in [directory] from its manifest.
  factory Package.read(Directory directory) {
    final file = File(p.join(directory.path, manifest));
    final Object? pubspec = loadYaml(
      file.readAsStringSync(),
      sourceUrl: file.uri,
    );
    if (pubspec is! YamlMap) {
      throw FormatException('${file.path} is no package manifest');
    }
    final Object? dependencies = pubspec['dependencies'];
    return Package(
      directory: directory,
      name: '${pubspec['name']}',
      usesFlutter:
          dependencies is YamlMap && dependencies.containsKey('flutter'),
      published: pubspec['publish_to'] != 'none',
      directDependencies: {
        for (final section in ['dependencies', 'dev_dependencies'])
          ..._named(pubspec[section]),
      },
      overrides: _named(pubspec['dependency_overrides']),
    );
  }

  /// What one section of a manifest names: each package, with its
  /// specification as `package:yaml` reads it.
  static Map<String, Object?> _named(Object? section) => {
    if (section case final YamlMap map)
      for (final MapEntry(:key, :value) in map.entries) '$key': value,
  };

  /// The file that makes a folder a package.
  static const manifest = 'pubspec.yaml';

  /// Where the package is.
  final Directory directory;

  /// The name its manifest gives it.
  final String name;

  /// Whether it depends on the Flutter SDK, so that `flutter` runs its tools.
  final bool usesFlutter;

  /// Whether pub.dev may hold it: a package that says `publish_to: none` is
  /// never published.
  final bool published;

  /// What its manifest depends on directly, in its dependencies and its dev
  /// dependencies alike: each name, with its specification as `package:yaml`
  /// reads it (a version constraint, or the mapping of its source).
  final Map<String, Object?> directDependencies;

  /// What its manifest overrides, in its own `dependency_overrides`: each
  /// name, with its specification as `package:yaml` reads it. An override
  /// makes no dependency, so these are apart from [directDependencies]; the
  /// overrides of a `pubspec_overrides.yaml` beside the manifest are that
  /// file's, and are not among them.
  final Map<String, Object?> overrides;

  /// The tool that resolves, tests and publishes this package.
  String get tool => usesFlutter ? 'flutter' : 'dart';

  /// Whether it has tests to run.
  bool get hasTests => Directory(p.join(directory.path, 'test')).existsSync();
}

/// The files of the repository at [root] that a commit of its tree as it
/// stands would hold: tracked and untracked alike, ignored ones left out. Git
/// answers, so the ignore rules are read by the tool that owns them.
Future<List<String>> filesOf(Directory root, Shell shell) async {
  final listing = await shell.read('git', [
    'ls-files',
    '--cached',
    '--others',
    '--exclude-standard',
    '-z',
  ], directory: root);
  if (listing == null) {
    throw StateError('${root.path} is no git repository');
  }
  return [
    for (final file in listing.split('\x00'))
      // Git still lists a tracked file that was deleted and not yet committed.
      if (file.isNotEmpty && File(p.join(root.path, file)).existsSync()) file,
  ]..sort();
}

/// Whether git ignores [path] in the repository at [root]: `git check-ignore`
/// answers, so the ignore rules are read by the tool that owns them. A git that
/// cannot answer answers "not ignored", which no caller may read as a pass: a
/// file not in [filesOf] fails on its own anyway, so the question only decides
/// which line names the file, never whether the file is named.
Future<bool> isIgnored(Directory root, Shell shell, String path) async =>
    await shell.read('git', [
      'check-ignore',
      '--quiet',
      '--',
      path,
    ], directory: root) !=
    null;

/// Every package of the repository at [root], the root's own first.
Future<List<Package>> packagesOf(Directory root, Shell shell) async {
  final folders = [
    for (final file in await filesOf(root, shell))
      if (p.basename(file) == Package.manifest) p.dirname(file),
  ]..sort((a, b) => p.split(a).length.compareTo(p.split(b).length));
  return [
    for (final folder in folders)
      Package.read(Directory(p.normalize(p.join(root.path, folder)))),
  ];
}

/// The gate's own package, as pub names it. It lives in DartCraft's repository,
/// two folders below its root, beside what every Craft Dart repository shares
/// with it: the core package and the workflow of the hosted run.
const gatePackage = 'craft_gate';

/// The folder pub resolved the package called [name] to for the package at
/// [directory], or the words that say why there is none to read: the one way
/// a resolved package's own files are found.
///
/// `package:package_config`, the Dart tools' own reader of pub's package
/// configuration, reads it: that file is at the package's own root, a pub
/// workspace's root included, and names every resolved package's root folder
/// for a path, a git and a hosted dependency alike.
Future<({Directory? folder, String? problem})> resolvedFolderOf(
  Directory directory,
  String name,
) async {
  ({PackageConfig config, File file})? found;
  String? unreadable;
  try {
    found = await findPackageConfigAndFile(directory, recurse: false);
  } on FormatException catch (error) {
    unreadable = error.message;
  } on PackageConfigError catch (error) {
    unreadable = '$error';
  }
  if (unreadable != null) {
    return (
      folder: null,
      problem:
          '${directory.path}: pub wrote no package configuration the Dart '
          'tools can read: $unreadable',
    );
  }
  if (found == null) {
    return (
      folder: null,
      problem:
          '${directory.path}: pub has made no package configuration here: '
          'run pub get',
    );
  }
  final root = found.config[name]?.root;
  if (root == null) {
    return (folder: null, problem: '${found.file.path}: pub resolved no $name');
  }
  if (!root.isScheme('file')) {
    return (
      folder: null,
      problem: '${found.file.path}: the resolved $name names no folder: $root',
    );
  }
  return (folder: Directory.fromUri(root), problem: null);
}
