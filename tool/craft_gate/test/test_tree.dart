import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The repository these tests are in, as the gate's one finder of the root
/// finds it: the folder above them that holds `parent.yaml`, which is the
/// root of the one workspace.
Directory coreRepository() =>
    pinRepositoryFrom(Directory.current.absolute) ??
    (throw StateError('no repository holds these tests'));

/// The core package of the repository these tests are in.
Directory corePackageDirectory() =>
    Directory(p.join(coreRepository().path, 'packages', 'dart_craft'));

/// The package configuration pub wrote for the workspace these tests run in,
/// which is the one thing that resolves `package:craft_gate` for a program a
/// test starts. A member of a workspace holds no configuration of its own.
String packageConfigFile() {
  for (
    var folder = Directory.current.absolute;
    folder.parent.path != folder.path;
    folder = folder.parent
  ) {
    final config = File(
      p.join(folder.path, '.dart_tool', 'package_config.json'),
    );
    if (config.existsSync()) return config.path;
  }
  throw StateError(
    'no package configuration resolves these tests: resolve the workspace '
    'first (flutter pub get in its root)',
  );
}

/// The commit the tests' pins name.
const pinnedCommit = 'add9ae4f3aa6f569c0fa9a7ecc12803db16a850f';

/// The first twelve characters of [pinnedCommit], which name the folder of
/// its built parent.
const pinnedShort = 'add9ae4f3aa6';

/// The refusal of a run that names no folder of built parents, word for
/// word.
const parentsNotSetWords =
    'CRAFTBRIDGE_PARENTS is not set: set it to the folder of built CraftBridge '
    'parents (dart run craft_gate:parent build makes one there); an IDE sees '
    'it only when started from a shell that has it';

Directory _newRoot() => Directory(
  Directory.systemTemp
      .createTempSync('craft-gate-test-')
      .absolute
      .resolveSymbolicLinksSync(),
);

/// A repository in the shape a gate expects, for the stages to be judged
/// against.
///
/// It is a git repository with the root package `top`, published and built on
/// flutter; `helper` under `tool/`, unpublished, with a test of its own; and
/// a third package under `ignored/`, which no listing of files names.
class TestTree {
  /// A fresh repository holding its default files, every one of them
  /// committed. A test adds what it needs with [write]: the gate lists the
  /// files a commit would hold, untracked ones among them, and a test that
  /// made a second tree would leave its first one behind.
  TestTree() : root = _newRoot() {
    git(['init', '--quiet']);
    for (final entry in {
      '.gitignore': 'ignored/\n',
      'pubspec.yaml':
          'name: top\ndependencies:\n  flutter:\n    sdk: flutter\n',
      'tool/helper/pubspec.yaml': 'name: helper\npublish_to: none\n',
      'tool/helper/test/helper_test.dart': '',
      'ignored/pubspec.yaml': 'name: never\n',
    }.entries) {
      write(entry.key, entry.value);
    }
    commit();
  }

  /// A fresh, empty git repository, for a test whose tree is its own, in the
  /// empty folder [at] where a test needs it to have a name.
  TestTree.bare({Directory? at}) : root = at ?? _newRoot() {
    git(['init', '--quiet']);
  }

  /// The repository's top folder.
  final Directory root;

  /// Writes [text] into [file], making folders as needed, under the one rule
  /// of [writeBytes].
  void write(String file, String text) => writeBytes(file, utf8.encode(text));

  /// Writes [bytes] at [file] inside the tree, making folders as needed. This
  /// is the one writer of the tree: it refuses a path that climbs out of the
  /// tree and a path that stands on or runs through a link, since following
  /// a link would send the write wherever its words point, outside the tree,
  /// while a listing of the tree weighs only the link. A link is made by
  /// [link], never by a write.
  void writeBytes(String file, List<int> bytes) {
    final parts = p.posix.split(p.posix.normalize(file));
    if (p.posix.isAbsolute(file) || parts.contains('..')) {
      throw StateError('a write would go outside the tree: $file');
    }
    var stands = '';
    for (final part in parts) {
      stands = stands.isEmpty ? part : '$stands/$part';
      if (FileSystemEntity.isLinkSync(p.join(root.path, stands))) {
        throw StateError('a write would go through a link: $file');
      }
    }
    File(p.join(root.path, file))
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes);
  }

  /// Makes [file] a symbolic link whose target is [target], word for word:
  /// a path from the link's own folder, or from anywhere, to a file, to a
  /// folder or to nothing.
  void link(String file, String target) {
    Link(p.join(root.path, file))
      ..parent.createSync(recursive: true)
      ..createSync(target);
  }

  /// Copies the repository at [root] into the tree as a commit holds it, and
  /// answers its files: a link as the same link, with its own words, and no
  /// ignore rule of the machine's holding any file back from the tree's git.
  Future<List<String>> copyFrom(Directory root, Shell shell) async {
    git(['config', 'core.excludesFile', '/dev/null']);
    final files = await filesOf(root, shell);
    for (final file in files) {
      if (isLink(root, file)) {
        link(file, Link(p.join(root.path, file)).targetSync());
        continue;
      }
      writeBytes(file, File(p.join(root.path, file)).readAsBytesSync());
    }
    return files;
  }

  /// Runs git in the tree, and expects it to have worked.
  void git(List<String> arguments) {
    final result = Process.runSync(
      'git',
      arguments,
      workingDirectory: root.path,
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  /// Runs git in the tree for a command that makes a commit, which has to name
  /// who made it.
  void gitAsGate(List<String> arguments) => git([
    for (final setting in ['name=gate', 'email=gate@example.com']) ...[
      '-c',
      'user.$setting',
    ],
    ...arguments,
  ]);

  /// What git answers to [arguments] in the tree, and expects it to have
  /// answered.
  String _answerOf(List<String> arguments) {
    final result = Process.runSync(
      'git',
      arguments,
      workingDirectory: root.path,
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return '${result.stdout}'.trim();
  }

  /// The id [name] stands for in the tree's git.
  String idOf(String name) => _answerOf(['rev-parse', '--verify', name]);

  /// The file git keeps the branch HEAD is on in, by its path in the tree: what
  /// a machine that goes down while git writes it leaves empty, or holding what
  /// names no commit.
  String get branchFile => '.git/${_answerOf(['symbolic-ref', 'HEAD'])}';

  /// Takes the object [name] names out of the tree's git, which then holds what
  /// names it and cannot read it, and answers its id.
  String lose(String name) {
    final id = idOf(name);
    remove(p.join('.git', 'objects', id.substring(0, 2), id.substring(2)));
    return id;
  }

  /// Deletes [file] from the tree.
  void remove(String file) => File(p.join(root.path, file)).deleteSync();

  /// What [file] holds.
  String textOf(String file) =>
      File(p.join(root.path, file)).readAsStringSync();

  /// Whether the tree holds [file].
  bool holds(String file) => File(p.join(root.path, file)).existsSync();

  /// Commits everything the tree holds, so the gate sees a clean tree.
  void commit() {
    git(['add', '--all']);
    gitAsGate(['commit', '--quiet', '--message', 'tree']);
  }
}

/// A tree that pins a parent, beside a folder of built parents that is no
/// part of it and holds none until a test builds one.
mixin PinnedParent on TestTree {
  /// The folder of built parents.
  final Directory parents = Directory(
    Directory.systemTemp
        .createTempSync('craft-gate-parents-')
        .resolveSymbolicLinksSync(),
  );

  /// Writes the pin of [pinnedCommit].
  void pin() => write(
    parentFile,
    'craftbridge:\n'
    '  repository: https://github.com/ChristopherLinnett/craftbridge\n'
    '  commit: $pinnedCommit\n'
    '  version: 0.1.0\n',
  );

  /// The folder the built parent of the pin is in, there or not.
  String get built => p.join(parents.path, pinnedShort);

  /// The environment of a run on a machine that names the folder of built
  /// parents.
  Map<String, String> get withParents => {parentsVariable: parents.path};

  /// Removes the tree and the folder of built parents.
  void delete() {
    root.deleteSync(recursive: true);
    parents.deleteSync(recursive: true);
  }
}
