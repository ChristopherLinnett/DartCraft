// What the tests of the tools that put a part of the parent in the example share: a repository of
// their own, pinning a commit, with a folder of built parents beside it and a package folder.

import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A repository of its own in the temporary folder, removed when the test ends, whose
/// `parent.yaml` pins [commit], with the folder of built parents and the package beside it.
class PinScratch {
  /// A repository named after [name], pinning [commit].
  PinScratch(this.commit, String name) {
    root = Directory.systemTemp.createTempSync(name);
    addTearDown(() => root.deleteSync(recursive: true));
    writePin(commit);
  }

  /// The commit the pin names.
  String commit;

  /// The repository's folder.
  late final Directory root;

  /// The package a tool runs in.
  Directory get package => Directory(p.join(root.path, 'package'));

  /// The folder of built parents.
  Directory get parents => Directory(p.join(root.path, 'parents'));

  /// The environment of a run that names [parents].
  Map<String, String> get environment => <String, String>{
    parentsVariable: parents.path,
  };

  /// Writes the pin of [pinned], which becomes the commit the repository pins.
  void writePin(String pinned) {
    commit = pinned;
    File(p.join(root.path, parentFile)).writeAsStringSync(
      'craftbridge:\n  repository: https://example.invalid/craftbridge\n'
      '  commit: $pinned\n  version: 0.1.0\n',
    );
  }
}

/// The words of the [PinRefusal] [work] ends with, or fails when it is not refused.
String pinRefusalOf(void Function() work) {
  try {
    work();
  } on PinRefusal catch (refusal) {
    return refusal.message;
  }
  fail('the work was not refused');
}
