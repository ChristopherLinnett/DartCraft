import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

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

  /// A fresh, empty git repository, for a test whose tree is its own.
  TestTree.bare() : root = _newRoot() {
    git(['init', '--quiet']);
  }

  /// The repository's top folder.
  final Directory root;

  /// Writes [text] into [file], making folders as needed.
  void write(String file, String text) {
    File(p.join(root.path, file))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);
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
    git([
      '-c',
      'user.name=gate',
      '-c',
      'user.email=gate@example.com',
      'commit',
      '--quiet',
      '--message',
      'tree',
    ]);
  }
}
