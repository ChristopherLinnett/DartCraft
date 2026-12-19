import 'dart:convert';
import 'dart:io';

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';

import 'stand_in_engine.dart';

/// The largest reply the bridge carries, on a device, against the stand-in engine: the reply is made in the app's own
/// native memory, one call at a time, and the refusal is the native side's, before it copies anything.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<(CraftEngine, Future<void> Function(CraftEngine))> start() =>
      startStandIn('a stand-in engine start for replies at the size limit');

  /// The largest reply the tests ask the stand-in for, whose size is chosen here alone: four times the limit, far over
  /// it. On Android the stand-in makes a request's reply once, as the bytes it answers with, and the native side
  /// refuses it before it reads any of it, so the heap holds it once, with [heldBeside] beside it.
  const farOverTheLimit = 4 * maxReplyBytes;

  /// What an Android app's heap holds meanwhile, as an app that holds much of its own does, so the replies are made on
  /// a heap that has little room.
  const heldBeside = 2 * maxReplyBytes;

  /// The most of the app heap the test of replies over the limit holds at once: [heldBeside], and the largest reply it
  /// asks for, which the stand-in makes once it has let go of the one before.
  const overTheLimitHolds = heldBeside + farOverTheLimit + 1;

  /// The most of the app heap a test of one reply at the limit holds at once, taken as four times the limit: the
  /// stand-in makes the reply as bytes, an mcp line also arrives as bytes and is made text whose reply is text again,
  /// and a job's result is made text of the bytes. On an API 34 emulator each of these tests passed with 72 MiB free,
  /// short of this and [headroom] together.
  const atTheLimitHolds = 4 * maxReplyBytes;

  /// The room a test leaves free beside what it holds, for what the app and the bridge allocate while it runs.
  const headroom = maxReplyBytes;

  /// An engine for a test that asks for a reply of the limit or over it, or `null`, with the test marked skipped, on
  /// an Android whose app heap has less free, when the test starts, than the test [holds] at once with [headroom]
  /// beside it: the stand-in engine makes the replies in that heap, so its allocation would run out there, as it does
  /// on a heap of 48 MB (an API 29 emulator's).
  Future<(CraftEngine, Future<void> Function(CraftEngine))?> startForTheLimit({
    int holds = atTheLimitHolds,
  }) async {
    final (engine, shutDown) = await start();
    final memory = await answered(
      engine.request('memory', {}),
      'the app heap\'s own room, asked before the reply sizes',
    ) as Map?;
    final heapMax = memory?['heapMax'];
    final heapUsed = memory?['heapUsed'];
    final needed = holds + headroom;
    if (heapMax is int && heapUsed is int && heapMax - heapUsed < needed) {
      markTestSkipped(
        'the app heap has ${heapMax - heapUsed} bytes free, under the $needed '
        'the test needs',
      );
      await answered(
        shutDown(engine),
        'the end of the engine that measured the heap',
      );
      return null;
    }
    return (engine, shutDown);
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

  boundedTest('a reply of exactly the limit comes back', () async {
    final started = await startForTheLimit();
    if (started == null) return;
    final (engine, shutDown) = started;
    final reply = await answered(
      engine.request('big', replyOf(maxReplyBytes)),
      'the reply of the limit',
    );
    expect((reply! as String).length, maxReplyBytes - 2);
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  boundedTest(
    'a reply over the limit is a typed error, and the next call answers',
    () async {
      final started = await startForTheLimit(holds: overTheLimitHolds);
      if (started == null) return;
      final (engine, shutDown) = started;
      if (Platform.isAndroid) {
        await answered(
          engine.request('hold', {'bytes': heldBeside}),
          'the stand-in holding heap back before the oversized replies',
        );
      }
      for (final size in [
        maxReplyBytes + 1,
        farOverTheLimit,
        // Another as large: the stand-in has let go of the one before it.
        farOverTheLimit + 1,
      ]) {
        await expectLater(
          answered(
            engine.request('big', replyOf(size)),
            'a reply of $size bytes the limit was to refuse',
          ),
          refusedAsTooLarge(size),
        );
      }
      expect(
        await answered(
          engine.request('echo', {'next': true}),
          'the echo after the oversized replies',
        ),
        {'next': true},
      );
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'an mcp reply over the limit is refused as a request is',
    () async {
      final started = await startForTheLimit();
      if (started == null) return;
      final (engine, shutDown) = started;
      // The stand-in answers `re:` and the line.
      final line = 'x' * (maxReplyBytes - 2);
      await expectLater(
        answered(
          engine.mcp(line),
          'the mcp line whose reply the limit was to refuse',
        ),
        refusedAsTooLarge(maxReplyBytes + 1),
      );
      expect(await answered(engine.mcp('é'), 'the mcp line'), 're:é');
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'a command whose reply is refused has still changed the document',
    () async {
      final started = await startForTheLimit();
      if (started == null) return;
      final (engine, shutDown) = started;
      await expectLater(
        answered(
          engine.request('edit', replyOf(maxReplyBytes + 1)),
          'the edit whose reply the limit was to refuse',
        ),
        refusedAsTooLarge(maxReplyBytes + 1),
      );
      expect(await answered(engine.request('edits', {}), 'the edits count'), {
        'edits': 1,
      });
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest('a job\'s result over the limit fails the job, and the next job '
      'answers', () async {
    final started = await startForTheLimit();
    if (started == null) return;
    final (engine, shutDown) = started;
    final job = await answered(
      engine.startJob('big', replyOf(maxReplyBytes + 1)),
      'the job over the limit',
    );
    await expectLater(
      answered(job.result, 'the job whose answer the limit was to refuse'),
      refusedAsTooLarge(maxReplyBytes + 1),
    );
    final next = await answered(
      engine.startJob('echo', {'next': true}),
      'the next job',
    );
    expect(await answered(next.result, 'the next job answering'), {
      'next': true,
    });
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  boundedTest('a failure far longer than its limit crosses cut, with its '
      'kind', () async {
    final (engine, shutDown) = await start();
    await expectLater(
      answered(
        engine.request('fail', {
          'kind': 'notFound',
          'detail': 'é' * maxFailureTextBytes,
        }),
        'the failure far longer than its limit',
      ),
      throwsA(
        isA<NotFoundException>().having(
          (error) => utf8.encode(error.detail).length,
          'the detail\'s bytes',
          lessThanOrEqualTo(maxFailureTextBytes),
        ),
      ),
    );
    expect(
      await answered(
        engine.request('echo', {'next': true}),
        'the echo after the long failure',
      ),
      {'next': true},
    );
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  boundedTest(
    'the count of a text\'s bytes is what this device\'s encoder makes',
    () async {
      final (engine, shutDown) = await start();
      final check = await answered(
        engine.request('utf8Check', {}),
        'the encoder check',
      ) as Map?;
      expect(check?['samples'], greaterThan(2000));
      expect(check?['below'], isEmpty);
      expect(check?['inexact'], isEmpty);
      await answered(shutDown(engine), 'the shut down');
    },
    skip: Platform.isAndroid
        ? false
        : 'Swift reads the count from the view its encoder writes',
    timeout: testLimit,
  );

  boundedTest('a frame larger than a reply may be comes back, as only its address '
      'crosses', () async {
    final (engine, shutDown) = await start();
    const width = 2200;
    const height = 2000;
    final frame = await answered(
      engine.frameBytes({'width': width, 'height': height}),
      'the frame of $width by $height pixels, of which only the address crosses',
    );
    expect(frame.bytes.length, width * height * 4);
    expect(frame.bytes.length, greaterThan(maxReplyBytes));
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);
}
