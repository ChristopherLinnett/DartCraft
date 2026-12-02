import 'package:dart_craft/dart_craft.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';

import 'stand_in_engine.dart';

/// A reply above `nativeReplyBytes` crosses as native memory, on a device, against the stand-in engine: whichever
/// platform makes it, Dart decodes the same bytes, from the block, and the next call answers.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<(CraftEngine, Future<void> Function(CraftEngine))> start() =>
      startStandIn('a stand-in engine start for replies that cross as memory');

  /// Text of two, three and four bytes a character, in pairs that no piece boundary of the native side may split, as
  /// long as [bytes] and a little more.
  String mixed(int bytes) => 'é日🎞x' * (bytes ~/ 10 + 1);

  boundedTest(
    'a reply just over the size, and one many times it, come back',
    () async {
      final (engine, shutDown) = await start();
      for (final size in [
        nativeReplyBytes + 1,
        3 * nativeReplyBytes,
        9000000,
      ]) {
        final reply = await answered(
          engine.request('big', {'bytes': size - 2}),
          'the big reply',
        );
        expect((reply! as String).length, size - 2, reason: '$size');
      }
      expect(
        await answered(
          engine.request('echo', {'next': true}),
          'the echo after the big replies',
        ),
        {'next': true},
      );
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'text of every width comes back as it went, from the block',
    () async {
      final (engine, shutDown) = await start();
      final text = mixed(2 * nativeReplyBytes);
      expect(
        await answered(engine.request('echo', {'text': text}), 'the echo'),
        {'text': text},
      );
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'an mcp line, and a job result, above the size come back whole',
    () async {
      final (engine, shutDown) = await start();
      final line = mixed(nativeReplyBytes + 1000);
      expect(await answered(engine.mcp(line), 'the long mcp line'), 're:$line');
      final job = await answered(
        engine.startJob('big', {'bytes': 2 * nativeReplyBytes}),
        'the big job',
      );
      expect(
        ((await answered(job.result, 'the big job at its end'))! as String)
            .length,
        2 * nativeReplyBytes,
      );
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'replies that cross as memory, one after another, all come back',
    () async {
      final (engine, shutDown) = await start();
      for (var round = 0; round < 12; round++) {
        final reply = await answered(
          engine.request('big', {'bytes': 4000000}),
          'the big reply',
        );
        expect((reply! as String).length, 4000000);
      }
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );
}
