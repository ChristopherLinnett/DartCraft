import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'waits.dart';

/// A reply above `nativeReplyBytes` crosses as native memory, on a device, against the stand-in engine: whichever
/// platform makes it, Dart decodes the same bytes, from the block, and the next call answers.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<CraftEngine> start() => answered(
    CraftEngine.start(standInNoun),
    'a stand-in engine start for replies that cross as memory',
  );

  /// Text of two, three and four bytes a character, in pairs that no piece boundary of the native side may split, as
  /// long as [bytes] and a little more.
  String mixed(int bytes) => 'é日🎞x' * (bytes ~/ 10 + 1);

  test(
    'a reply just over the size, and one many times it, come back',
    () async {
      final engine = await start();
      for (final size in [
        nativeReplyBytes + 1,
        3 * nativeReplyBytes,
        9000000,
      ]) {
        final reply = await engine.request('big', {'bytes': size - 2});
        expect((reply! as String).length, size - 2, reason: '$size');
      }
      expect(await engine.request('echo', {'next': true}), {'next': true});
      await engine.shutDown();
    },
    timeout: testLimit,
  );

  test('text of every width comes back as it went, from the block', () async {
    final engine = await start();
    final text = mixed(2 * nativeReplyBytes);
    expect(await engine.request('echo', {'text': text}), {'text': text});
    await engine.shutDown();
  }, timeout: testLimit);

  test(
    'an mcp line, and a job result, above the size come back whole',
    () async {
      final engine = await start();
      final line = mixed(nativeReplyBytes + 1000);
      expect(await engine.mcp(line), 're:$line');
      final job = await engine.startJob('big', {'bytes': 2 * nativeReplyBytes});
      expect(((await job.result)! as String).length, 2 * nativeReplyBytes);
      await engine.shutDown();
    },
    timeout: testLimit,
  );

  test(
    'replies that cross as memory, one after another, all come back',
    () async {
      final engine = await start();
      for (var round = 0; round < 12; round++) {
        final reply = await engine.request('big', {'bytes': 4000000});
        expect((reply! as String).length, 4000000);
      }
      await engine.shutDown();
    },
    timeout: testLimit,
  );
}
