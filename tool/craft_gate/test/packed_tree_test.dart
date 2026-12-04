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
}

/// The machine's tools, except that the last file a listing has just
/// answered turns unreadable where it stands: it stays listed, so the copy
/// being made from that listing fails reading it part way through, files of
/// it already in place.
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
      Process.runSync('chmod', [
        '000',
        p.join(
          directory.path,
          listing.split('\x00').where((file) => file.isNotEmpty).last,
        ),
      ]);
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
  Future<ToolEnding> endRunning() => _inner.endRunning();
}
