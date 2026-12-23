import 'dart:convert';
import 'dart:io';

import 'package:package_config/package_config.dart'
    show PackageConfig, PackageConfigError, findPackageConfigAndFile;
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'parent.dart';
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
    this.pluginPlatforms = const {},
    this.version,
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
    final Object? flutter = pubspec['flutter'];
    final Object? plugin = flutter is YamlMap ? flutter['plugin'] : null;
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
      pluginPlatforms: {
        if (plugin is YamlMap) ..._named(plugin['platforms']).keys,
      },
      version: _versionOf(pubspec),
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

  /// The name of the lock file pub keeps beside a manifest, or a workspace's.
  static const lockFile = 'pubspec.lock';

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

  /// The platforms its manifest declares it a Flutter plugin for, under
  /// `flutter`, `plugin`, `platforms`: `android` and `ios` for a Craft plugin,
  /// and none for a package that is no plugin, an app among them. Flutter
  /// reads the same keys to build a plugin's native side into an app.
  final Set<String> pluginPlatforms;

  /// The version its manifest gives it, or null when it gives none.
  final String? version;

  /// The tool that resolves, tests and publishes this package.
  String get tool => usesFlutter ? 'flutter' : 'dart';

  /// Whether it has tests to run.
  bool get hasTests => Directory(p.join(directory.path, 'test')).existsSync();
}

/// The `version` the package manifest [text] gives, read as [Package.read]
/// reads the tree's own: for a manifest a commit holds. Null when it gives
/// none, or is no manifest.
String? versionIn(String text) {
  try {
    return _versionOf(loadYaml(text));
  } on YamlException {
    return null;
  }
}

/// The version [pubspec], a manifest as `package:yaml` reads it, gives, or
/// null. One YAML reads as a number (`1.0`) is no version of pub's.
String? _versionOf(Object? pubspec) {
  final Object? version = pubspec is YamlMap ? pubspec['version'] : null;
  return version is String ? version : null;
}

/// [path] as the gate's lines and git name it: from the folder [root], its
/// parts joined by `/` on every system.
String pathFrom(Directory root, String path) =>
    p.posix.joinAll(p.split(p.relative(path, from: root.path)));

/// The files of the repository at [root] that a commit of its tree as it
/// stands would hold: tracked and untracked alike, ignored ones left out. Git
/// answers, so the ignore rules are read by the tool that owns them.
///
/// A symbolic link is listed as the link it is, whatever it points to: a
/// commit holds the link and never what lies beyond it, so one that points to
/// a folder or to nothing is as much a path of the tree as one that points to
/// a file. Whoever reads what a listed path holds asks [isLink] first, since
/// reading through a link reads a file the listing does not name, or none.
Future<List<String>> filesOf(Directory root, Shell shell) async {
  final listing = await shell.read('git', [
    'ls-files',
    '--cached',
    '--others',
    '--exclude-standard',
    '-z',
  ], directory: root);
  if (listing == null) {
    throw StateError(
      'git lists no file of ${root.path}: it is no git repository, or one git '
      'cannot read',
    );
  }
  return [
    for (final file in listing.split('\x00'))
      if (file.isNotEmpty && isHeld(root, file)) file,
  ]..sort();
}

/// Whether the disk holds a file or a symbolic link at [path], a path from the
/// repository's [root], which is what a commit can hold there. Git still lists
/// a tracked file that was deleted and not yet committed, and lists a
/// repository nested in the tree as its folder: neither is a file of this
/// tree. The path itself is asked, never what a link at it leads to.
bool isHeld(Directory root, String path) => switch (FileSystemEntity.typeSync(
  p.join(root.path, path),
  followLinks: false,
)) {
  FileSystemEntityType.file || FileSystemEntityType.link => true,
  _ => false,
};

/// Whether [path], a path from the repository's [root], is a symbolic link:
/// the one question every reader of a listed path asks before it reads, and
/// every rule about a place asks of the way to it.
bool isLink(Directory root, String path) =>
    FileSystemEntity.isLinkSync(p.join(root.path, path));

/// The first symbolic link on the way to [path], a path from the repository's
/// [root] in its normal spelling: a folder it lies in or [path] itself, or
/// null where there is none. Git holds nothing beyond a link, so what is read
/// or written at a path that has one is no file of the repository by that name.
String? linkOnTheWay(Directory root, String path) {
  final words = p.posix.split(path);
  for (var depth = 1; depth <= words.length; depth++) {
    final way = p.posix.joinAll(words.take(depth));
    if (isLink(root, way)) return way;
  }
  return null;
}

/// The files of [listing], paths from the repository's [root] as [filesOf]
/// answers them, that a tool of one language is handed: those that end in
/// [extension] and are no symbolic link.
///
/// A stage hands a tool the files it judges by name, never a folder to walk:
/// a folder of the tree also holds what git ignores, such as the copy of the
/// plugin Flutter leaves in a build folder, with older files in it, and a
/// tool walking it would judge those. A link is never handed over: the
/// file it leads to in the tree is listed itself, and one that leads anywhere
/// else, or nowhere, is no file of the tree to judge.
List<String> filesOfKind(
  Directory root,
  List<String> listing,
  String extension,
) => [
  for (final file in listing)
    if (p.posix.extension(file) == extension && !isLink(root, file)) file,
];

/// The most bytes of file names one command line of the gate carries. An
/// operating system refuses a command line past its limit (macOS: 1 MiB for
/// the names and the environment together), so a tree with more files than
/// fit is handed to its tool in several commands.
const commandLineBudget = 100000;

/// [files] split, in order, into runs of whole names that each fit
/// [commandLineBudget]; a single name over the budget is a run of its own.
List<List<String>> inBatches(List<String> files) {
  final batches = <List<String>>[];
  var size = 0;
  for (final file in files) {
    final bytes = utf8.encode(file).length + 1;
    if (batches.isEmpty || size + bytes > commandLineBudget) {
      batches.add([]);
      size = 0;
    }
    batches.last.add(file);
    size += bytes;
  }
  return batches;
}

/// Whether [path], a path from the repository's root in any spelling, climbs
/// out of the root once it is resolved. A path that leaves the root and comes
/// back in is one too: in another checkout the same words lead elsewhere.
bool climbsOut(String path) =>
    p.posix.split(p.posix.normalize(path)).first == '..';

/// The target of the symbolic link at [link], a path from the repository's
/// [root], when its words lead out of the repository, and null when they
/// stay within it. They lead out when they are an absolute path, which leads
/// to this machine's own files from any checkout and to nothing on another
/// machine, or a path that climbs out of the root from the folder the link
/// is in.
///
/// The words are weighed, never what the disk holds along them: a commit
/// holds the words alone, so where they lead in another checkout is all that
/// can be said of them.
String? leadsOut(Directory root, String link) {
  final target = Link(p.join(root.path, link)).targetSync();
  if (p.isAbsolute(target)) return target;
  final from = p.posix.joinAll([p.posix.dirname(link), ...p.split(target)]);
  return climbsOut(from) ? target : null;
}

/// Whether git ignores [path] in the repository at [root]: `git check-ignore`
/// answers, so the ignore rules are read by the tool that owns them. A git that
/// cannot answer answers "not ignored", which no caller may read as a pass:
/// the `generated` stage fails a file not in [filesOf] on its own anyway, so
/// there the question only decides which line names the file, never whether
/// the file is named; and the gate takes out only a copy of Flutter's that git
/// answers is ignored, so a git that cannot answer leaves it where it is.
Future<bool> isIgnored(Directory root, Shell shell, String path) async =>
    await shell.read('git', [
      'check-ignore',
      '--quiet',
      '--',
      path,
    ], directory: root) !=
    null;

/// Every package of the repository at [root], the root's own first.
///
/// A manifest is one the disk answers a file for. A link of a manifest's name
/// that leads to a folder or to nothing makes no package: there is no
/// manifest to read through it, and the stages that take the tree as it is
/// listed still see the link.
Future<List<Package>> packagesOf(Directory root, Shell shell) async {
  final folders = [
    for (final file in await filesOf(root, shell))
      if (p.basename(file) == Package.manifest &&
          File(p.join(root.path, file)).existsSync())
        p.dirname(file),
  ]..sort((a, b) => _depth(a).compareTo(_depth(b)));
  return [
    for (final folder in folders)
      Package.read(Directory(p.normalize(p.join(root.path, folder)))),
  ];
}

/// The gate's own package, as pub names it. It lives in DartCraft's repository,
/// two folders below its root, beside the packages it gates and the workflow
/// of the hosted run.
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

/// How many folders below the root [folder] lies, a path from the root as
/// `p.dirname` writes it: none for the root itself, which it writes `.`, so
/// the root's own package comes before one a single folder down.
int _depth(String folder) => folder == '.' ? 0 : p.split(folder).length;

/// What git prints for [arguments] in the repository at [root], a question it
/// answers in every repository it can read. Where it gives no answer this fails
/// as [GitUntold], naming the question.
///
/// Nothing printed is an answer. So whether something is there is asked of what
/// would name it, a commit for its parent or a listing for a file ([gitHolds]),
/// and a git that cannot read a thing is never taken for one that has none.
Future<String> gitRead(
  Directory root,
  Shell shell,
  List<String> arguments,
) async {
  final answer = await shell.read('git', arguments, directory: root);
  if (answer == null) {
    throw GitUntold('git ${arguments.join(' ')} did not answer');
  }
  return answer;
}

/// The id [ref], HEAD or a ref by its full name, stands for in the repository at
/// [root], whether or not git can read what it names. Null where git holds no
/// such ref, which for HEAD is a branch with no commit yet. Fails as
/// [GitUntold] where it holds one it cannot read.
///
/// Git resolves a ref that is damaged no more than one that is not there, as a
/// machine that goes down while git writes a branch leaves it, and exits with
/// the same code. So the null is given only once the ref itself was asked
/// after: for HEAD that is the branch it names, and the one answer of git's
/// that a ref is missing, and nothing worse, is `show-ref --exists` ending
/// with [_refIsMissing].
Future<String?> gitId(Directory root, Shell shell, String ref) async {
  final id = await shell.read('git', [
    'rev-parse',
    '--verify',
    '--quiet',
    ref,
  ], directory: root);
  if (id != null) return id.trim();
  final asked = ref == 'HEAD'
      ? (await gitRead(root, shell, ['symbolic-ref', ref])).trim()
      : ref;
  final looked = await shell.capture('git', [
    'show-ref',
    '--exists',
    asked,
  ], directory: root);
  if (looked.exitCode == _refIsMissing) return null;
  throw GitUntold(
    'git cannot read $asked, and does not say that there is none',
  );
}

/// What `git show-ref --exists` ends with for a ref that is not there: a ref it
/// could not look up ends it with another code, and so does an option an older
/// git does not know.
const _refIsMissing = 2;

/// Whether [commit] of the repository at [root] holds a file at [path], as its
/// own folders list it. Fails as [GitUntold] where a folder on the way cannot be
/// read, and where they list something else there, as a link, since git cannot
/// answer for the file then.
Future<bool> gitHolds(
  Directory root,
  Shell shell,
  String commit,
  String path,
) async {
  final entry = await gitRead(root, shell, ['ls-tree', commit, '--', path]);
  if (entry.isEmpty) return false;
  // The mode git lists first, which for a file begins so whether or not it is
  // executable.
  if (entry.startsWith('100')) return true;
  throw GitUntold(
    '${shortCommitOf(commit)} holds something else than a file at $path',
  );
}

/// Git gave no answer that tells what a repository holds.
final class GitUntold implements Exception {
  /// Git gave none for the reason [why].
  GitUntold(this.why);

  /// Why, with what mends it where something does.
  final String why;
}
