import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;

import 'test_tree.dart';

/// The tree as pub packs it, held once for every test that weighs what a
/// published package's archive holds.
///
/// The copy is the tree as a commit holds it, in a repository of its own
/// that is never the real one, and whose ignore rules are its own files'
/// alone: none of the machine's, the global ones ruled out with the copy's
/// own git config. Each `.pubignore` is written beside itself as the
/// `.gitignore` it stands in for, replacing any `.gitignore` of the folder
/// as pub takes a `.pubignore` to do. So what git lists of the copy, the
/// rules read from its root down, is what pub packs of it from a checkout.
///
/// [listedWithoutRepoRules] answers the other context pub is ever run in:
/// the copy without git, where pub reads one package's folder alone and no
/// rule above it. The `.gitignore` files of the tree outside that folder
/// hold no rule while that listing runs, and stand as they were after it;
/// the rules inside it stay, as they do in pub's own walk, and so do the
/// `.pubignore` ones written beside each. What only the machine holds and
/// no commit lists — a build folder, a `local.properties` — is no file of
/// the tree and in no listing of it; the `.pubignore` lines that hold
/// those out of a copy hold them out of an export alike, and the dry run
/// asked of such a copy shows each.
///
/// Pub holds a few rules of its own above every ignore file — no dot-file,
/// no `pubspec.lock` — so its listings drop some inert files of the copy
/// that these listings keep; no path a test of the archive names is one.
final class Packing {
  /// The tree at [root], copied whole into a repository of its own.
  static Future<Packing> of(Directory root, Shell shell) async {
    final packing = Packing._(shell);
    final files = await filesOf(root, shell);
    for (final file in files) {
      if (isLink(root, file)) continue;
      final held = File(p.join(root.path, file));
      File(p.join(packing.copy.root.path, file))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(held.readAsBytesSync());
    }
    for (final file in files) {
      if (p.basename(file) == '.gitignore') {
        packing._treeGitignores[file] = packing.copy.textOf(file);
      }
    }
    for (final file in files) {
      if (p.basename(file) != '.pubignore') continue;
      packing.copy.write(
        p.posix.join(p.posix.dirname(file), '.gitignore'),
        packing.copy.textOf(file),
      );
    }
    return packing;
  }

  Packing._(this.shell) : copy = TestTree.bare() {
    copy.git(['config', 'core.excludesFile', '/dev/null']);
  }

  /// The tools, as the caller has them.
  final Shell shell;

  /// The copy itself, for a test that writes what it then weighs packed.
  final TestTree copy;

  final Map<String, String> _treeGitignores = {};

  /// What pub packs from a checkout: every file the copy lists under its
  /// own rules, the `.gitignore` files and the `.pubignore` ones both
  /// held, read from the copy's root down as pub reads them from a
  /// repository's root down.
  Future<List<String>> listed() => filesOf(copy.root, shell);

  /// What pub packs of the package at [package] — a path from the copy's
  /// root — from a copy without git: pub reads that folder alone, so every
  /// `.gitignore` of the tree outside it holds no rule while the listing
  /// runs, and stands as it was after. The rules inside it hold, as pub
  /// reads them with git and without.
  Future<List<String>> listedWithoutRepoRules(String package) async {
    final held = {
      for (final entry in _treeGitignores.entries)
        if (!p.posix.isWithin(package, entry.key)) entry.key: entry.value,
    };
    for (final file in held.keys) {
      copy.write(file, '');
    }
    final listedNow = await listed();
    for (final entry in held.entries) {
      copy.write(entry.key, entry.value);
    }
    return listedNow;
  }

  /// Takes the copy away.
  void delete() => copy.root.deleteSync(recursive: true);
}
