import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';
// The bridge and the frame's forms themselves, to free with a free that counts and to watch which decode ran.
// ignore: implementation_imports
import 'package:dart_craft/src/craft_engine.dart';
// ignore: implementation_imports
import 'package:dart_craft/src/frames.dart';
import 'package:dart_craft_example/main.dart';
import 'package:dart_craft_example/stand_in.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';

// The package's own test support, which the tests of the package itself count frees with: one definition of it.
import '../../test/support/native_blocks.dart';
import '../../test/support/recording_messenger.dart';
import 'stand_in_engine.dart';

/// [bgra] as `dart:ui` reads an image back: the same premultiplied pixels with red first.
Uint8List _asRgba(Uint8List bgra) {
  final rgba = Uint8List.fromList(bgra);
  for (var at = 0; at < rgba.length; at += 4) {
    rgba[at] = bgra[at + 2];
    rgba[at + 2] = bgra[at];
  }
  return rgba;
}

/// Shows [image] and waits until the frame that draws it has been rastered. An image decoded synchronously
/// reaches the GPU when it is first drawn, and a read of it before that fails.
Future<void> _drawOnce(WidgetTester tester, ui.Image image) async {
  final rastered = Completer<void>();
  final since = Timeline.now;
  void timings(List<ui.FrameTiming> frames) {
    final drawn = frames.any(
      (frame) =>
          frame.timestampInMicroseconds(ui.FramePhase.buildStart) >= since,
    );
    if (drawn && !rastered.isCompleted) {
      rastered.complete();
    }
  }

  SchedulerBinding.instance.addTimingsCallback(timings);
  try {
    await mountFrame(
      tester,
      Directionality(
        textDirection: TextDirection.ltr,
        child: RawImage(image: image),
      ),
      'the frame that lays the image out on the screen',
    );
    await answered(
      rastered.future,
      'the frame that first draws the image, reaching the GPU',
    );
  } finally {
    SchedulerBinding.instance.removeTimingsCallback(timings);
  }
}

/// The frame's request as the stand-in engine reads one.
Map<String, Object?> _sized(int width, int height) => {
  'width': width,
  'height': height,
};

/// The frame call on a device, against the stand-in engine: the native side renders, copies once into `malloc`ed
/// memory and answers where; Dart takes the memory over in both of the frame's forms.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('a known frame with a translucent pixel', () {
    for (final (width, height) in [(5, 3), (64, 48), (301, 200)]) {
      boundedTest(
        'arrives pixel for pixel as bytes, $width by $height',
        () async {
          final (engine, shutDown) = await startStandIn(
            'a stand-in engine start for the bytes of $width by $height',
          );
          final frame = await answered(
            engine.frameBytes(_sized(width, height)),
            'the frame answered as bytes, $width by $height',
          );
          expect(frame.width, width);
          expect(frame.height, height);
          expect(frame.rowBytes, width * 4);
          expect(frame.bytes.sublist(0, 4), standInTranslucentPixel);
          expect(frame.bytes, standInFrame(width, height));
          await answered(
            shutDown(engine),
            'the end of the engine behind the bytes of $width by $height',
          );
        },
        timeout: testLimit,
      );

      boundedTestWidgets(
        'arrives pixel for pixel as an image, read back once it has '
        'been drawn, $width by $height',
        (tester) async {
          final (engine, shutDown) = await startStandIn(
            'a stand-in engine start for the image of $width by $height',
          );
          final image = await made(
            engine.frameImage(_sized(width, height)),
            'the frame answered as an image, $width by $height',
            end: (held) => held.dispose(),
          );
          expect(image.width, width);
          expect(image.height, height);
          await _drawOnce(tester, image);
          final read = (await answered(
            image.toByteData(format: ui.ImageByteFormat.rawRgba),
            'the picture, read back raw',
          ))!.buffer.asUint8List();
          expect(read.sublist(0, 4), [100, 50, 25, 128]);
          expect(read, _asRgba(standInFrame(width, height)));
          await mountFrame(
            tester,
            const SizedBox(),
            'the frame that takes the image off the screen',
          );
          await answered(
            shutDown(engine),
            'the end of the engine behind the image of $width by $height',
          );
        },
        timeout: testLimit,
      );
    }
  });

  group('every block is freed exactly once', () {
    late CountedBlocks blocks;
    late int decodedAtOnce;
    late int decodedByTheFallback;

    /// An engine whose frames are freed by the counting free, with every block the native side hands over watched
    /// from the moment its answer arrives.
    Future<(CraftEngine, Future<void> Function(CraftEngine))> counting() async {
      blocks = CountedBlocks();
      decodedAtOnce = 0;
      decodedByTheFallback = 0;
      final real = FrameForms();
      final start = CraftBridge(
        binaryMessenger: RecordingMessenger(
          ServicesBinding.instance.defaultBinaryMessenger,
          (frame) => blocks.watch(frame.address),
        ),
        frames: FrameForms(
          free: countingFree,
          decodeSync: (pixels, width, height, format) {
            final image = real.decodeSync(pixels, width, height, format);
            decodedAtOnce++;
            return image;
          },
          decodeAsync: (pixels, width, height, format, callback) {
            decodedByTheFallback++;
            real.decodeAsync(pixels, width, height, format, callback);
          },
        ),
      ).startEngine(standInNoun);
      final shutDown = endsOnce((CraftEngine late) => late.shutDown());
      final engine = await made(
        start,
        'the start of an engine whose frames are counted',
        end: shutDown,
      );
      return (engine, shutDown);
    }

    boundedTest('a hundred frames as bytes, dropped', () async {
      final (engine, shutDown) = await counting();
      // Each frame is taken and let go inside a call of its own, so nothing of this test still holds the last one.
      Future<void> takeAndDrop() async {
        final frame = await answered(
          engine.frameBytes(_sized(16, 16)),
          'one of the hundred frames taken as bytes',
        );
        expect(frame.bytes.sublist(0, 4), standInTranslucentPixel);
      }

      for (var taken = 0; taken < 100; taken++) {
        await takeAndDrop();
      }
      expect(blocks.addresses, hasLength(100));
      await answered(
        collectUntil(() => !blocks.counts.contains(0)),
        'the counted blocks to leave the count',
      );
      expect(blocks.counts, {1});
      await answered(collectHard(), 'the collector, made to run its rounds');
      expect(blocks.counts, {1});
      await answered(
        shutDown(engine),
        'the end of the counted engine after the hundred bytes',
      );
    }, timeout: testLimit);

    boundedTest('a hundred frames as images, disposed', () async {
      final (engine, shutDown) = await counting();
      for (var taken = 0; taken < 100; taken++) {
        (await answered(
          engine.frameImage(_sized(16, 16)),
          'one of the hundred frames taken as images',
          endLate: (late) => late.dispose(),
        )).dispose();
      }
      expect(blocks.addresses, hasLength(100));
      expect(blocks.counts, {1});
      await answered(collectHard(), 'the collector, made to run its rounds');
      expect(blocks.counts, {1});
      expect(decodedAtOnce + decodedByTheFallback, 100);
      // Which decode this device's renderer has: all at once on Impeller, all by the fallback on Skia.
      // ignore: avoid_print
      print(
        'decoded at once: $decodedAtOnce, by the fallback: '
        '$decodedByTheFallback',
      );
      await answered(
        shutDown(engine),
        'the end of the counted engine after the hundred images',
      );
      // A hundred frames taken as images and disposed take more wall than a suite's
      // test limit, so this test names a longer one of its own; every wait inside
      // still keeps its patience' share of this longer time, and no single wait grows
      // with it.
    }, timeout: const Timeout(Duration(minutes: 5)));

    boundedTest(
      'a frame held as bytes is not freed, and its view alone keeps it '
      'readable',
      () async {
        final (engine, shutDown) = await counting();
        Uint8List? kept = Uint8List.sublistView(
          (await answered(
            engine.frameBytes(_sized(16, 16)),
            'the frame whose bytes the test keeps a view of',
          )).bytes,
          4,
          12,
        );
        await answered(collectHard(), 'the collector, made to run its rounds');
        expect(blocks.counts, {0});
        expect(kept, standInFrame(16, 16).sublist(4, 12));
        kept = null;
        await answered(
          collectUntil(() => blocks.counts.contains(1)),
          'the taken block to show once on the count',
        );
        expect(blocks.counts, {1});
        await answered(
          shutDown(engine),
          'the end of the counted engine under a kept view',
        );
      },
      timeout: testLimit,
    );
  });

  boundedTest(
    'a frame held as bytes when its engine is shut down is not freed by '
    'that, and still reads right',
    () async {
      final blocks = CountedBlocks();
      final shutDown = endsOnce((CraftEngine late) => late.shutDown());
      final engine = await made(
        CraftBridge(
          binaryMessenger: RecordingMessenger(
            ServicesBinding.instance.defaultBinaryMessenger,
            (frame) => blocks.watch(frame.address),
          ),
          frames: FrameForms(free: countingFree),
        ).startEngine(standInNoun),
        'the start of an engine whose frame the test holds',
        end: shutDown,
      );
      Uint8List? held = (await answered(
        engine.frameBytes(_sized(16, 16)),
        'the frame whose bytes outlive the engine\'s end',
      )).bytes;
      await answered(
        shutDown(engine),
        'the end of the engine whose held frame outlives it',
      );
      await answered(collectHard(), 'the collector, made to run its rounds');
      expect(blocks.counts, {0});
      expect(held, standInFrame(16, 16));
      held = null;
      await answered(
        collectUntil(() => blocks.counts.contains(1)),
        'the taken block to show once on the count',
      );
      expect(blocks.counts, {1});
    },
    timeout: testLimit,
  );

  boundedTest(
    'straight RGBA arrives as the bytes the engine wrote, asked for as '
    'straight RGBA',
    () async {
      final (engine, shutDown) = await startStandIn(
        'a stand-in engine start for straight RGBA',
      );
      final frame = await answered(
        engine.frameRgba(_sized(5, 3)),
        'the frame answered as straight RGBA, 5 by 3',
      );
      expect((frame.width, frame.height), (5, 3));
      expect(frame.layout, FrameLayout.rgba8Straight);
      expect(frame.bytes, standInFrame(5, 3));
      // The wrong layout is refused by name, and a bad size of this one as a premultiplied one's.
      await expectLater(
        answered(
          engine.frameRgba({..._sized(5, 3), 'drop': 4}),
          'the frame that came with bytes missing',
        ),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'bad-frame: the engine answered a 5 by 3 frame of straight RGBA in '
                '56 bytes where straight RGBA was asked for',
          ),
        ),
      );
      await expectLater(
        answered(
          engine.frameRgba({..._sized(5, 3), 'answerAs': 'bgra8Premultiplied'}),
          'the frame answered in another layout',
        ),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'bad-frame: the engine answered a 5 by 3 frame of premultiplied '
                'BGRA in 60 bytes where straight RGBA was asked for',
          ),
        ),
      );
      await answered(
        shutDown(engine),
        'the end of the engine behind the straight RGBA frame',
      );
    },
    timeout: testLimit,
  );

  boundedTest('a PNG arrives as the bytes the engine wrote', () async {
    final (engine, shutDown) = await startStandIn(
      'a stand-in engine start for a PNG',
    );
    expect(
      await answered(
        engine.framePng(_sized(640, 360)),
        'the PNG the engine wrote, 640 by 360',
      ),
      standInPng,
    );
    await answered(shutDown(engine), 'the end of the engine behind the PNG');
  }, timeout: testLimit);

  boundedTest(
    'a job and a frame are asked of the engine from IO workers',
    () async {
      final (engine, shutDown) = await startStandIn(
        'a stand-in engine start for the thread watch',
      );
      final echo = await answered(
        engine.startJob('echo', {'a': 1}),
        'the echo job asked on the thread watch',
      );
      expect(await answered(echo.result, 'the echo job\'s own answer'), {
        'a': 1,
      });
      await answered(
        engine.frameBytes(_sized(5, 3)),
        'the frame asked on the thread watch',
      );
      // A test on a device cannot watch the bridge's threads, so the stand-in tells what it saw, as it does for
      // the bridge's other calls: the thread it was made on, the `recovery` its start reads, and the thread each of
      // its three calls was entered on, this one included; and what dispatched each of them.
      final threads =
          (await answered(
                engine.request('threads', {}),
                'the answer of which threads a job and a frame ran on',
              ))!
              as Map<String, Object?>;
      expect(threads['seen'], hasLength(5));
      expect(threads['offIo'], isEmpty);
      await answered(
        shutDown(engine),
        'the end of the engine of the thread watch',
      );
    },
    skip: Platform.isAndroid
        ? null
        : 'Swift runs an async call of an engine off every actor whoever makes it, so where a job or a frame '
              'was entered says nothing there; where a frame is copied is the host\'s own, which the Swift '
              'tests hold',
    timeout: testLimit,
  );

  boundedTest(
    'the stand-in times the copy the native side makes of a frame',
    () async {
      final (engine, shutDown) = await startStandIn(
        'a stand-in engine start for the copy timing',
      );
      final cost = (await answered(
        engine.request('copyCost', {..._sized(8, 8), 'reps': 3}),
        'the timings of the native copy, three copies over',
      )) as Map<String, Object?>;
      expect(cost['bytes'], 8 * 8 * 4);
      expect(cost['allocateMicros'], hasLength(3));
      expect(cost['copyMicros'], hasLength(3));
      await answered(
        shutDown(engine),
        'the end of the engine of the copy timing',
      );
    },
    timeout: testLimit,
  );

  group('what the engine answers wrongly is a typed error', () {
    final cases = <(String, Map<String, Object?>, String)>[
      (
        'bytes short of its pixels',
        {'drop': 4},
        'a 5 by 3 frame of premultiplied BGRA in 56 bytes',
      ),
      (
        'a width its bytes do not make',
        {'claimWidth': 6},
        'a 6 by 3 frame of premultiplied BGRA in 60 bytes',
      ),
      (
        'no height',
        {'claimHeight': 0},
        'a 5 by 0 frame of premultiplied BGRA in 60 bytes',
      ),
      (
        'no bytes',
        {'drop': 60},
        'a 5 by 3 frame of premultiplied BGRA in 0 bytes',
      ),
      (
        'straight colours',
        {'answerAs': 'rgba8Straight'},
        'a 5 by 3 frame of straight RGBA in 60 bytes',
      ),
      (
        'a PNG nobody asked for',
        {'answerAs': 'png'},
        'a 5 by 3 frame of PNG in 60 bytes',
      ),
    ];
    for (final (name, wrong, words) in cases) {
      boundedTest(name, () async {
        final (engine, shutDown) = await startStandIn(
          'a stand-in engine start for the wrong answer $name',
        );
        for (final ask in [engine.frameBytes, engine.frameImage]) {
          await expectLater(
            answered(
              ask({..._sized(5, 3), ...wrong}),
              'the frame answered wrong, as $name',
            ),
            throwsA(
              isA<InternalErrorException>().having(
                (error) => error.message,
                'message',
                'bad-frame: the engine answered $words where premultiplied '
                    'BGRA was asked for',
              ),
            ),
          );
        }
        await answered(
          shutDown(engine),
          'the end of the engine of the wrong answer $name',
        );
      }, timeout: testLimit);
    }

    boundedTest('pixels where a PNG was asked for', () async {
      final (engine, shutDown) = await startStandIn(
        'a stand-in engine start for pixels asked as PNG',
      );
      await expectLater(
        answered(
          engine.framePng({..._sized(5, 3), 'answerAs': 'bgra8Premultiplied'}),
          'the PNG asked for, answered with pixels',
        ),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'bad-frame: the engine answered a 5 by 3 frame of premultiplied '
                'BGRA in 16 bytes where PNG was asked for',
          ),
        ),
      );
      await answered(
        shutDown(engine),
        'the end of the engine asked for a PNG it answers with pixels',
      );
    }, timeout: testLimit);
  });

  boundedTest(
    'what the engine refuses a frame with arrives as its type',
    () async {
      final (engine, shutDown) = await startStandIn(
        'a stand-in engine start for a refused frame',
      );
      final refused = {
        'fail': {'kind': 'notFound', 'detail': 'no comp called main'},
      };
      for (final ask in [
        engine.frameBytes,
        engine.frameRgba,
        engine.frameImage,
        engine.framePng,
      ]) {
        await expectLater(
          answered(ask(refused), 'the frame the engine was to refuse'),
          throwsA(
            isA<NotFoundException>().having(
              (error) => error.message,
              'message',
              contains('no comp called main'),
            ),
          ),
        );
      }
      await answered(
        shutDown(engine),
        'the end of the engine that refuses frames',
      );
      await expectLater(
        answered(
          engine.frameBytes(_sized(5, 3)),
          'a frame of the ended engine',
        ),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'not-started: no engine is running under handle ${engine.handle}',
          ),
        ),
      );
    },
    timeout: testLimit,
  );
}
