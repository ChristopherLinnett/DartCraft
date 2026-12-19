import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'packed_tree.dart';
import 'test_tree.dart';

void main() {
  test('Packing leaves no copy of its own when a failure takes the making '
      'of it down part way', () async {
    final tree = TestTree();
    addTearDown(() {
      if (tree.root.existsSync()) tree.root.deleteSync(recursive: true);
    });
    // A package folder with a .pubignore, and so a mirrored .gitignore to
    // write beside it once the files are across: that read is where the
    // blind below takes the making down, files of the copy already in
    // place. Its path sorts after everything else of the tree.
    tree.write('pkg/lib/pkg.dart', 'void main() {}\n');
    tree.write('zzz/.pubignore', 'build/\n');
    tree.commit();
    final at = Directory.systemTemp.createTempSync('craft-gate-packing-');
    await expectLater(
      Packing.of(tree.root, BlindsTheLastFile(SystemShell()), at: at),
      throwsA(isA<FileSystemException>()),
    );
    expect(
      at.existsSync(),
      isFalse,
      reason: 'the half-made copy stands where the failed Packing.of left it',
    );
  });

  test(
    'Packing restores the rules of a folder outside the package as pub '
    'reads them, its .pubignore and never the .gitignore it replaced',
    () async {
      final tree = TestTree();
      addTearDown(() {
        if (tree.root.existsSync()) tree.root.deleteSync(recursive: true);
      });
      tree.write('pkg/lib/pkg.dart', 'void main() {}\n');
      tree.write('other/.gitignore', 'unrelated.txt\n');
      tree.write('other/.pubignore', 'withheld.txt\n');
      tree.write('other/withheld.txt', 'x\n');
      tree.commit();
      final packing = await Packing.of(tree.root, SystemShell());
      addTearDown(packing.delete);
      expect(await packing.listed(), isNot(contains('other/withheld.txt')));
      expect(
        await packing.listedWithoutRepoRules('pkg'),
        contains('other/withheld.txt'),
        reason: 'a rule outside the package holds while pub reads it alone',
      );
      expect(
        await packing.listed(),
        isNot(contains('other/withheld.txt')),
        reason: 'the listing without repository rules left the copy changed',
      );
    },
  );

  test('Packing gives its own writes no way out of the copy through a '
      'tracked link', () async {
    final tree = TestTree();
    addTearDown(() {
      if (tree.root.existsSync()) tree.root.deleteSync(recursive: true);
    });
    final outside = Directory.systemTemp.createTempSync('craft-gate-outside-');
    addTearDown(() => outside.deleteSync(recursive: true));
    final victim = File(p.join(outside.path, 'written-through-a-link.txt'))
      ..writeAsStringSync('untouched\n');
    // A package folder with a .pubignore: the making of the copy writes the
    // mirrored .gitignore beside it. A tracked link stands at exactly that
    // destination, its words pointing at the file outside the copy; a
    // listing of the copy weighs the link alone, so the write must be the
    // one to refuse it.
    tree.write('pkg/.pubignore', 'build/\n');
    tree.write('pkg/lib/pkg.dart', 'void main() {}\n');
    tree.link('pkg/.gitignore', victim.path);
    tree.commit();
    await expectLater(Packing.of(tree.root, SystemShell()), throwsStateError);
    expect(
      victim.readAsStringSync(),
      'untouched\n',
      reason: 'a write of the making of the copy went out through the link',
    );
  });
}

/// The machine's tools, except that the last file a listing has just
/// answered turns into a link to itself where it stood: a commit holds
/// the link and the listing still names it, so the copy is made around
/// it and only its read fails part way through the making — a loop is a
/// shape of paths, no permission a run may be privileged over.
final class BlindsTheLastFile implements Shell {
  /// Wrapping the real tools: only [read] differs, and only for a listing.
  BlindsTheLastFile(this._inner);

  final SystemShell _inner;

  @override
  Future<String?> read(
    String executable,
    List<String> arguments, {
    required Directory directory,
  }) async {
    final listing = await _inner.read(
      executable,
      arguments,
      directory: directory,
    );
    if (listing != null && arguments.contains('ls-files')) {
      final blind = p.join(
        directory.path,
        listing.split('\x00').where((file) => file.isNotEmpty).last,
      );
      File(blind).deleteSync();
      Link(blind).createSync(p.basename(blind));
    }
    return listing;
  }

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
    Duration? timeout,
  }) => _inner.run(
    executable,
    arguments,
    directory: directory,
    environment: environment,
    timeout: timeout,
  );

  @override
  Future<RunResult> capture(
    String executable,
    List<String> arguments, {
    required Directory directory,
    Map<String, String>? environment,
  }) => _inner.capture(
    executable,
    arguments,
    directory: directory,
    environment: environment,
  );

  @override
  Future<T> converse<T>(
    String executable,
    List<String> arguments, {
    required Directory directory,
    required Duration timeout,
    required Future<T> Function(
      Stream<List<int>> printed,
      void Function(List<int> words) say,
    )
    talk,
  }) => _inner.converse(
    executable,
    arguments,
    directory: directory,
    timeout: timeout,
    talk: talk,
  );

  @override
  Future<RunResult> giveBack(
    String executable,
    List<String> arguments, {
    required Directory directory,
    required Duration timeout,
  }) => _inner.giveBack(
    executable,
    arguments,
    directory: directory,
    timeout: timeout,
  );

  @override
  Future<ToolEnding> endRunning() => _inner.endRunning();

  @override
  bool get awaitingStart => _inner.awaitingStart;
}
