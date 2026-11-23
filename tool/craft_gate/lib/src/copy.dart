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
/// The caller deletes the copy when it is done with it; a copy that fails
/// halfway is deleted here, since no caller ever holds it.
Future<Directory> cleanCopy(Gate gate) async {
  final copy = await Directory.systemTemp.createTemp('craft-gate-');
  try {
    for (final file in await filesOf(gate.root, gate.shell)) {
      final target = File(p.join(copy.path, file));
      await target.parent.create(recursive: true);
      await File(p.join(gate.root.path, file)).copy(target.path);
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
