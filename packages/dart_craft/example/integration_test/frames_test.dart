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

// The package's own test support, which the tests of the package itself count frees with: one definition of it.
import '../../test/support/native_blocks.dart';
import '../../test/support/recording_messenger.dart';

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
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RawImage(image: image),
    ),
  );
  await rastered.future.timeout(const Duration(seconds: 20));
  SchedulerBinding.instance.removeTimingsCallback(timings);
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
      test('arrives pixel for pixel as bytes, $width by $height', () async {
        final engine = await CraftEngine.start(standInNoun);
        final frame = await engine.frameBytes(_sized(width, height));
        expect(frame.width, width);
        expect(frame.height, height);
        expect(frame.rowBytes, width * 4);
        expect(frame.bytes.sublist(0, 4), standInTranslucentPixel);
        expect(frame.bytes, standInFrame(width, height));
        await engine.shutDown();
      });

      testWidgets('arrives pixel for pixel as an image, read back once it has '
          'been drawn, $width by $height', (tester) async {
        final engine = await CraftEngine.start(standInNoun);
        final image = await engine.frameImage(_sized(width, height));
        expect(image.width, width);
        expect(image.height, height);
        await _drawOnce(tester, image);
        final read = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        expect(read.sublist(0, 4), [100, 50, 25, 128]);
        expect(read, _asRgba(standInFrame(width, height)));
        await tester.pumpWidget(const SizedBox());
        image.dispose();
        await engine.shutDown();
      });
    }
  });

  group('every block is freed exactly once', () {
    late CountedBlocks blocks;
    late int decodedAtOnce;
    late int decodedByTheFallback;

    /// An engine whose frames are freed by the counting free, with every block the native side hands over watched
    /// from the moment its answer arrives.
    Future<CraftEngine> counting() {
      blocks = CountedBlocks();
      decodedAtOnce = 0;
      decodedByTheFallback = 0;
      final real = FrameForms();
      return CraftBridge(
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
    }

    test('a hundred frames as bytes, dropped', () async {
      final engine = await counting();
      // Each frame is taken and let go inside a call of its own, so nothing of this test still holds the last one.
      Future<void> takeAndDrop() async {
        final frame = await engine.frameBytes(_sized(16, 16));
        expect(frame.bytes.sublist(0, 4), standInTranslucentPixel);
      }

      for (var taken = 0; taken < 100; taken++) {
        await takeAndDrop();
      }
      expect(blocks.addresses, hasLength(100));
      await collectUntil(() => !blocks.counts.contains(0));
      expect(blocks.counts, {1});
      await collectHard();
      expect(blocks.counts, {1});
      await engine.shutDown();
    });

    test('a hundred frames as images, disposed', () async {
      final engine = await counting();
      for (var taken = 0; taken < 100; taken++) {
        (await engine.frameImage(_sized(16, 16))).dispose();
      }
      expect(blocks.addresses, hasLength(100));
      expect(blocks.counts, {1});
      await collectHard();
      expect(blocks.counts, {1});
      expect(decodedAtOnce + decodedByTheFallback, 100);
      // Which decode this device's renderer has: all at once on Impeller, all by the fallback on Skia.
      // ignore: avoid_print
      print(
        'decoded at once: $decodedAtOnce, by the fallback: '
        '$decodedByTheFallback',
      );
      await engine.shutDown();
    });

    test('a frame held as bytes is not freed, and its view alone keeps it '
        'readable', () async {
      final engine = await counting();
      Uint8List? kept = Uint8List.sublistView(
        (await engine.frameBytes(_sized(16, 16))).bytes,
        4,
        12,
      );
      await collectHard();
      expect(blocks.counts, {0});
      expect(kept, standInFrame(16, 16).sublist(4, 12));
      kept = null;
      await collectUntil(() => blocks.counts.contains(1));
      expect(blocks.counts, {1});
      await engine.shutDown();
    });
  });

  test('a frame held as bytes when its engine is shut down is not freed by '
      'that, and still reads right', () async {
    final blocks = CountedBlocks();
    final engine = await CraftBridge(
      binaryMessenger: RecordingMessenger(
        ServicesBinding.instance.defaultBinaryMessenger,
        (frame) => blocks.watch(frame.address),
      ),
      frames: FrameForms(free: countingFree),
    ).startEngine(standInNoun);
    Uint8List? held = (await engine.frameBytes(_sized(16, 16))).bytes;
    await engine.shutDown();
    await collectHard();
    expect(blocks.counts, {0});
    expect(held, standInFrame(16, 16));
    held = null;
    await collectUntil(() => blocks.counts.contains(1));
    expect(blocks.counts, {1});
  });

  test('straight RGBA arrives as the bytes the engine wrote, asked for as '
      'straight RGBA', () async {
    final engine = await CraftEngine.start(standInNoun);
    final frame = await engine.frameRgba(_sized(5, 3));
    expect((frame.width, frame.height), (5, 3));
    expect(frame.layout, FrameLayout.rgba8Straight);
    expect(frame.bytes, standInFrame(5, 3));
    // The wrong layout is refused by name, and a bad size of this one as a premultiplied one's.
    await expectLater(
      engine.frameRgba({..._sized(5, 3), 'drop': 4}),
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
      engine.frameRgba({..._sized(5, 3), 'answerAs': 'bgra8Premultiplied'}),
      throwsA(
        isA<InternalErrorException>().having(
          (error) => error.message,
          'message',
          'bad-frame: the engine answered a 5 by 3 frame of premultiplied '
              'BGRA in 60 bytes where straight RGBA was asked for',
        ),
      ),
    );
    await engine.shutDown();
  });

  test('a PNG arrives as the bytes the engine wrote', () async {
    final engine = await CraftEngine.start(standInNoun);
    expect(await engine.framePng(_sized(640, 360)), standInPng);
    await engine.shutDown();
  });

  test(
    'a job and a frame are asked of the engine from IO workers',
    () async {
      final engine = await CraftEngine.start(standInNoun);
      expect(await (await engine.startJob('echo', {'a': 1})).result, {'a': 1});
      await engine.frameBytes(_sized(5, 3));
      // A test on a device cannot watch the bridge's threads, so the stand-in tells what it saw, as it does for
      // the bridge's other calls: the thread it was made on, the `recovery` its start reads, and the thread each of
      // its three calls was entered on, this one included; and what dispatched each of them.
      final threads =
          (await engine.request('threads', {}))! as Map<String, Object?>;
      expect(threads['seen'], hasLength(5));
      expect(threads['offIo'], isEmpty);
      await engine.shutDown();
    },
    skip: Platform.isAndroid
        ? null
        : 'Swift runs an async call of an engine off every actor whoever makes it, so where a job or a frame '
              'was entered says nothing there; where a frame is copied is the host\'s own, which the Swift '
              'tests hold',
  );

  test(
    'the stand-in times the copy the native side makes of a frame',
    () async {
      final engine = await CraftEngine.start(standInNoun);
      final cost = await engine.request('copyCost', {
        ..._sized(8, 8),
        'reps': 3,
      }) as Map<String, Object?>;
      expect(cost['bytes'], 8 * 8 * 4);
      expect(cost['allocateMicros'], hasLength(3));
      expect(cost['copyMicros'], hasLength(3));
      await engine.shutDown();
    },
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
      test(name, () async {
        final engine = await CraftEngine.start(standInNoun);
        for (final ask in [engine.frameBytes, engine.frameImage]) {
          await expectLater(
            ask({..._sized(5, 3), ...wrong}),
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
        await engine.shutDown();
      });
    }

    test('pixels where a PNG was asked for', () async {
      final engine = await CraftEngine.start(standInNoun);
      await expectLater(
        engine.framePng({..._sized(5, 3), 'answerAs': 'bgra8Premultiplied'}),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'bad-frame: the engine answered a 5 by 3 frame of premultiplied '
                'BGRA in 16 bytes where PNG was asked for',
          ),
        ),
      );
      await engine.shutDown();
    });
  });

  test('what the engine refuses a frame with arrives as its type', () async {
    final engine = await CraftEngine.start(standInNoun);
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
        ask(refused),
        throwsA(
          isA<NotFoundException>().having(
            (error) => error.message,
            'message',
            contains('no comp called main'),
          ),
        ),
      );
    }
    await engine.shutDown();
    await expectLater(
      engine.frameBytes(_sized(5, 3)),
      throwsA(
        isA<InternalErrorException>().having(
          (error) => error.message,
          'message',
          'not-started: no engine is running under handle ${engine.handle}',
        ),
      ),
    );
  });
}
