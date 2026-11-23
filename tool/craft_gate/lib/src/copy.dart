import 'dart:io';

import 'package:path/path.dart' as p;

import 'gate.dart';
import 'packages.dart';

/// A copy of the repository at [gate]'s root as a commit of it would hold it.
///
/// The tools that judge a package also write where they judge it: pub reads
/// git, pana resolves and builds in place. So neither is shown the tree under
/// review; both are shown this copy. The publish stage and the pana stage
/// judge by the same cleanliness, so one definition of it serves both.
///
/// A symbolic link of the tree is a link in the copy, with the target the
/// tree's own has, word for word: that is what a commit holds of it. What it
/// points to is never copied in its place, so a link to a folder, to another
/// link or to nothing is copied like any other, and the tools read through
/// it what the copy itself holds there, as they would in a fresh checkout.
///
/// A link whose words lead out of the repository ([leadsOut]) has no such
/// reading: pub publishes what a link leads to, so through one it would
/// publish a file of the machine that publishes, which no commit holds, and
/// the same words lead somewhere else again from the copy. So no copy is
/// made of a tree that holds one: each is said under the name of [stage],
/// the stage that asked for the copy, and the answer is null.
///
/// The caller deletes the copy when it is done with it; a copy that fails
/// halfway is deleted here, since no caller ever holds it.
Future<Directory?> cleanCopy(Gate gate, String stage) async {
  final files = await filesOf(gate.root, gate.shell);
  var leavesTheTree = false;
  for (final file in files) {
    if (!isLink(gate.root, file)) continue;
    final target = leadsOut(gate.root, file);
    if (target == null) continue;
    gate.say(
      'gate: $stage: $file: a symbolic link to $target, which leads out of '
      'the repository: a commit holds the link and nothing beyond it, and '
      'pub would publish whatever lies there on the machine that publishes',
    );
    leavesTheTree = true;
  }
  if (leavesTheTree) return null;
  final copy = await Directory.systemTemp.createTemp('craft-gate-');
  try {
    for (final file in files) {
      final from = p.join(gate.root.path, file);
      final to = p.join(copy.path, file);
      await Directory(p.dirname(to)).create(recursive: true);
      if (isLink(gate.root, file)) {
        await Link(to).create(await Link(from).target());
      } else {
        await File(from).copy(to);
      }
    }
  } catch (_) {
    await copy.delete(recursive: true);
    rethrow;
  }
  return copy;
}

/// Where [package], a package of the repository [copy] was copied from, is
/// within that copy.
Directory packageFolder(Gate gate, Directory copy, Package package) =>
    Directory(
      p.normalize(
        p.join(
          copy.path,
          p.relative(package.directory.path, from: gate.root.path),
        ),
      ),
    );
