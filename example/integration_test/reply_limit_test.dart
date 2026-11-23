import 'dart:convert';
import 'dart:io';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// The largest reply the bridge carries, on a device, against the stand-in engine: the reply is made in the app's own
/// native memory, one call at a time, and the refusal is the native side's, before it copies anything.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<CraftEngine> start() => CraftEngine.start(standInNoun);

  /// An engine for a test that carries a reply of the limit, or `null`, with the test marked skipped, on an Android
  /// whose app heap cannot hold one: a reply is held about four times over on its way to Dart, so the engine's own
  /// allocation or the channel's encoding runs out there, and a heap of 48 MB (an API 29 emulator's) is such a device.
  Future<CraftEngine?> startForTheLimit() async {
    final engine = await start();
    final memory = await engine.request('memory', {}) as Map?;
    final heap = memory?['heapMax'];
    if (heap is int && heap < 4 * maxReplyBytes) {
      markTestSkipped(
        'the app heap is $heap bytes, under the ${4 * maxReplyBytes} a reply '
        'of the limit needs',
      );
      await engine.shutDown();
      return null;
    }
    return engine;
  }

  /// The stand-in answers the letters of `bytes` between two quotes: this many bytes in all.
  Map<String, Object?> replyOf(int size) => {'bytes': size - 2};

  Matcher refusedAsTooLarge(int size) => throwsA(
    isA<ReplyTooLargeException>()
        .having(
          (error) => error.message,
          'message',
          'the reply is $size bytes, over the $maxReplyBytes bytes the bridge '
              'carries',
        )
        .having((error) => error.size, 'size', size)
        .having((error) => error.limit, 'limit', maxReplyBytes),
  );

  test('a reply of exactly the limit comes back', () async {
    final engine = await startForTheLimit();
    if (engine == null) return;
    final reply = await engine.request('big', replyOf(maxReplyBytes));
    expect((reply! as String).length, maxReplyBytes - 2);
    await engine.shutDown();
  });

  test(
    'a reply over the limit is a typed error, and the next call answers',
    () async {
      final engine = await startForTheLimit();
      if (engine == null) return;
      await expectLater(
        engine.request('big', replyOf(maxReplyBytes + 1)),
        refusedAsTooLarge(maxReplyBytes + 1),
      );
      await expectLater(
        engine.request('big', replyOf(maxReplyBytes * 4)),
        refusedAsTooLarge(maxReplyBytes * 4),
      );
      expect(await engine.request('echo', {'next': true}), {'next': true});
      await engine.shutDown();
    },
  );

  test('an mcp reply over the limit is refused as a request is', () async {
    final engine = await startForTheLimit();
    if (engine == null) return;
    // The stand-in answers `re:` and the line.
    final line = 'x' * (maxReplyBytes - 2);
    await expectLater(engine.mcp(line), refusedAsTooLarge(maxReplyBytes + 1));
    expect(await engine.mcp('é'), 're:é');
    await engine.shutDown();
  });

  test(
    'a command whose reply is refused has still changed the document',
    () async {
      final engine = await startForTheLimit();
      if (engine == null) return;
      await expectLater(
        engine.request('edit', replyOf(maxReplyBytes + 1)),
        refusedAsTooLarge(maxReplyBytes + 1),
      );
      expect(await engine.request('edits', {}), {'edits': 1});
      await engine.shutDown();
    },
  );

  test('a job\'s result over the limit fails the job, and the next job '
      'answers', () async {
    final engine = await startForTheLimit();
    if (engine == null) return;
    final job = await engine.startJob('big', replyOf(maxReplyBytes + 1));
    await expectLater(job.result, refusedAsTooLarge(maxReplyBytes + 1));
    final next = await engine.startJob('echo', {'next': true});
    expect(await next.result, {'next': true});
    await engine.shutDown();
  });

  test('a failure far longer than its limit crosses cut, with its '
      'kind', () async {
    final engine = await start();
    await expectLater(
      engine.request('fail', {
        'kind': 'notFound',
        'detail': 'é' * maxFailureTextBytes,
      }),
      throwsA(
        isA<NotFoundException>().having(
          (error) => utf8.encode(error.detail).length,
          'the detail\'s bytes',
          lessThanOrEqualTo(maxFailureTextBytes),
        ),
      ),
    );
    expect(await engine.request('echo', {'next': true}), {'next': true});
    await engine.shutDown();
  });

  test(
    'the count of a text\'s bytes is what this device\'s encoder makes',
    () async {
      final engine = await start();
      final check = await engine.request('utf8Check', {}) as Map?;
      expect(check?['samples'], greaterThan(2000));
      expect(check?['below'], isEmpty);
      expect(check?['inexact'], isEmpty);
      await engine.shutDown();
    },
    skip: Platform.isAndroid
        ? false
        : 'Swift reads the count from the view its encoder writes',
  );

  test('a frame larger than a reply may be comes back, as only its address '
      'crosses', () async {
    final engine = await start();
    const width = 2200;
    const height = 2000;
    final frame = await engine.frameBytes({'width': width, 'height': height});
    expect(frame.bytes.length, width * height * 4);
    expect(frame.bytes.length, greaterThan(maxReplyBytes));
    await engine.shutDown();
  });
}
