import 'dart:convert';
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
/// `.pubignore` ones written beside each. What only the machine writes into
/// a package while one works on the repository — a build folder, a
/// `local.properties` — is no file of the tree and in no listing until a
/// test writes one into the copy; the archive check writes the
/// representatives its data names, so the lines that hold such files back
/// are weighed rather than assumed.
///
/// A link of the tree stands in the copy as the same link, with its own
/// words, since a commit holds the link and never what lies beyond it, and
/// a listing of the copy weighs it as git lists it. Pub weighs a link by
/// what it leads to: a link to a file as the file's bytes, a link to a
/// folder as every file of that folder, and a link to nothing as a
/// refusal of its own. The last two are more than this listing can show,
/// because git names a link and never walks into one, so a test that
/// weighs a package's archive fails by name on any link in that package's
/// folder.
///
/// Pub holds its own rules above every ignore file: no path with a segment
/// starting in `.` reaches an archive, and no `pubspec.lock` does, whether
/// git lists the path or not — a dry run shows no dot-file of a package,
/// tracked or written beside itself, in a checkout or in a copy without
/// git. The listings here apply the dot-file rule in one place, so the
/// README check and the exclusion check weigh exactly what pub would
/// pack; the other rule names no path under a published package of this
/// repository, so nothing else stands kept that pub drops.
///
/// Every write the making of the copy does goes through one method, which
/// refuses a path that climbs out of the copy or that stands on or runs
/// through a link: a link would carry such a write to wherever its words
/// point, outside the copy, while the listing still weighs only the link.
final class Packing {
  /// The tree at [root], copied whole into a repository of its own. The
  /// copy stands in the empty folder [at] when a test needs to know where
  /// it stood: whatever throws after the copy's making takes the copy down
  /// with it, so a caller may register its removal only once the making has
  /// answered.
  static Future<Packing> of(
    Directory root,
    Shell shell, {
    Directory? at,
  }) async {
    final packing = Packing._(shell, at);
    try {
      final files = await filesOf(root, shell);
      for (final file in files) {
        if (isLink(root, file)) {
          packing.copy.link(file, Link(p.join(root.path, file)).targetSync());
          continue;
        }
        final held = File(p.join(root.path, file));
        packing.writeBytes(file, held.readAsBytesSync());
      }
      for (final file in files) {
        if (p.basename(file) != '.pubignore') continue;
        packing.write(
          p.posix.join(p.posix.dirname(file), '.gitignore'),
          packing.copy.textOf(file),
        );
      }
      // Taken once the `.pubignore` files stand as `.gitignore` ones, so a
      // folder that holds both is restored as pub reads it, by its
      // `.pubignore` alone, and never by the `.gitignore` it replaced.
      for (final file in files) {
        if (p.basename(file) == '.gitignore' ||
            p.basename(file) == '.pubignore') {
          final rules = p.posix.join(p.posix.dirname(file), '.gitignore');
          packing._treeGitignores[rules] = packing.copy.textOf(rules);
        }
      }
    } catch (_) {
      packing.delete();
      rethrow;
    }
    return packing;
  }

  Packing._(this.shell, Directory? at) : copy = TestTree.bare(at: at) {
    copy.git(['config', 'core.excludesFile', '/dev/null']);
  }

  /// The tools, as the caller has them.
  final Shell shell;

  /// The copy itself, for a test that writes what it then weighs packed.
  final TestTree copy;

  final Map<String, String> _treeGitignores = {};

  /// Writes [bytes] at [file] inside the copy. Every write the making of
  /// the copy does goes through this one method, which refuses a path that
  /// climbs out of the copy and a path that stands on or runs through a
  /// link: following a link would send the write wherever its words point,
  /// outside the copy, while the listing weighs only the link.
  void writeBytes(String file, List<int> bytes) {
    final parts = p.posix.split(p.posix.normalize(file));
    if (p.posix.isAbsolute(file) || parts.contains('..')) {
      throw StateError('a making of the copy would write outside it: $file');
    }
    var stands = '';
    for (final part in parts) {
      stands = stands.isEmpty ? part : '$stands/$part';
      if (isLink(copy.root, stands)) {
        throw StateError(
          'a making of the copy would write through a link: $file',
        );
      }
    }
    File(p.join(copy.root.path, file))
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes);
  }

  /// Writes [text] at [file] inside the copy, under the one rule of
  /// [writeBytes].
  void write(String file, String text) => writeBytes(file, utf8.encode(text));

  /// What pub packs from a checkout: every file the copy lists under its
  /// own rules, the `.gitignore` files and the `.pubignore` ones both
  /// held, read from the copy's root down as pub reads them from a
  /// repository's root down, and the dot-paths among them left out, as
  /// pub leaves them out of every archive.
  Future<List<String>> listed() async =>
      _asPubPacks(await filesOf(copy.root, shell));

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
      write(file, '');
    }
    final listedNow = await listed();
    for (final entry in held.entries) {
      write(entry.key, entry.value);
    }
    return listedNow;
  }

  /// Pub packs no dot-path: a path with a segment beginning in `.` reaches
  /// no archive, git having listed it or not — a dry run shows none of
  /// either context, tracked files among them — so the listings here give
  /// it no more place than pub does.
  static List<String> _asPubPacks(List<String> files) => [
    for (final file in files)
      if (!file.split('/').any((segment) => segment.startsWith('.'))) file,
  ];

  /// Takes the copy away.
  void delete() => copy.root.deleteSync(recursive: true);
}
