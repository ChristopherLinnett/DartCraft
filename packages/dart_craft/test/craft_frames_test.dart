import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft/src/frames.dart';
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft/src/native_blocks.dart';
import 'package:dart_craft/src/testing/stand_in_host.dart' show failure;
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/native_blocks.dart';

/// A frame of [width] by [height] premultiplied BGRA pixels, no two alike in a row, whose first pixel is
/// translucent: straight (200, 100, 50) at an alpha of 128, which premultiplied is (100, 50, 25).
Uint8List _pattern(int width, int height) {
  final bytes = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      bytes.setAll((y * width + x) * 4, [
        (x * 7 + 1) & 0xff,
        (y * 13 + 2) & 0xff,
        (x + y + 3) & 0xff,
        0xff,
      ]);
    }
  }
  bytes.setAll(0, [25, 50, 100, 128]);
  return bytes;
}

/// [bgra] as `dart:ui` reads an image back: the same premultiplied pixels with red first.
Uint8List _asRgba(Uint8List bgra) {
  final rgba = Uint8List.fromList(bgra);
  for (var at = 0; at < rgba.length; at += 4) {
    rgba[at] = bgra[at + 2];
    rgba[at + 2] = bgra[at];
  }
  return rgba;
}

Future<Uint8List> _readBack(ui.Image image) async =>
    (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer
        .asUint8List();

/// An image of Flutter's own, for a decoder of a test's own to answer.
Future<ui.Image> _anImage() {
  final made = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    Uint8List.fromList([1, 2, 3, 255]),
    1,
    1,
    ui.PixelFormat.bgra8888,
    made.complete,
  );
  return made.future;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const width = 5;
  const height = 3;
  final pattern = _pattern(width, height);
  late StandInHost host;
  late CountedBlocks blocks;

  setUp(() {
    host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
    host.handlers['startEngine'] = (arguments) => [7];
    blocks = CountedBlocks();
  });

  /// An engine whose frames are freed by the counting free, and decoded by [decodeSync] and [decodeAsync] when a
  /// test names its own.
  Future<CraftEngine> engine({
    SyncFrameDecoder? decodeSync,
    AsyncFrameDecoder? decodeAsync,
  }) {
    final real = FrameForms();
    return CraftBridge(
      binaryMessenger: binding.defaultBinaryMessenger,
      frames: FrameForms(
        free: countingFree,
        decodeSync: decodeSync ?? real.decodeSync,
        decodeAsync: decodeAsync ?? real.decodeAsync,
      ),
    ).startEngine('stand-in');
  }

  /// Answers every frame call with a block of its own that holds [bytes], said to be [width] by [height].
  void answerFrames({
    Uint8List? bytes,
    int width = width,
    int height = height,
  }) {
    final held = bytes ?? pattern;
    host.handlers['frame'] = (arguments) => [
      FrameMessage(
        address: blocks.allocate(held),
        byteLength: held.length,
        width: width,
        height: height,
      ),
    ];
  }

  group('a frame as bytes', () {
    test('arrives pixel for pixel, with its size and its row', () async {
      answerFrames();
      final frame = await (await engine()).frameBytes({'comp': 'main'});
      expect(frame.width, width);
      expect(frame.height, height);
      expect(frame.rowBytes, width * 4);
      expect(frame.bytes, pattern);
      // The translucent pixel, as it was sent: premultiplied, blue first.
      expect(frame.bytes.sublist(0, 4), [25, 50, 100, 128]);
    });

    test(
      'asks with the request as it was built, for premultiplied BGRA',
      () async {
        answerFrames();
        await (await engine()).frameBytes({'comp': 'main', 'maxSide': 256});
        final arguments = host.callsOf('frame').single;
        expect(arguments[0], host.session);
        expect(arguments[1], 7);
        expect(
          utf8.decode(arguments[2]! as Uint8List),
          '{"comp":"main","maxSide":256}',
        );
        expect(arguments[3], FrameFormatMessage.bgra8Premultiplied);
      },
    );

    test('is not freed while it is held', () async {
      answerFrames();
      final held = await (await engine()).frameBytes({});
      await collectHard();
      expect(blocks.counts, {0});
      expect(held.bytes, pattern);
    });

    test('a hundred frames taken and dropped are each freed exactly '
        'once', () async {
      answerFrames();
      final frames = await engine();
      for (var taken = 0; taken < 100; taken++) {
        await frames.frameBytes({});
      }
      expect(blocks.addresses, hasLength(100));
      await collectUntil(() => !blocks.counts.contains(0));
      expect(blocks.counts, {1});
      // A second free of any of them would come from the collector too: none comes.
      await collectHard();
      expect(blocks.counts, {1});
    });

    /// Takes one frame and answers only what [view] makes of its bytes, so that nothing else holds the frame.
    Future<T> only<T>(T Function(Uint8List bytes) view) async {
      answerFrames();
      return view((await (await engine()).frameBytes({})).bytes);
    }

    test('the list kept alone still reads right', () async {
      var kept = await only<Uint8List?>((bytes) => bytes);
      await collectHard();
      expect(blocks.counts, {0});
      expect(kept, pattern);
      kept = null;
      await collectUntil(() => blocks.counts.contains(1));
      expect(blocks.counts, {1});
    });

    test('a sublist view kept alone still reads right', () async {
      var kept = await only<Uint8List?>(
        (bytes) => Uint8List.sublistView(bytes, 4, 12),
      );
      await collectHard();
      expect(blocks.counts, {0});
      expect(kept, pattern.sublist(4, 12));
      kept = null;
      await collectUntil(() => blocks.counts.contains(1));
      expect(blocks.counts, {1});
    });

    test("a view of the bytes' buffer kept alone still reads right", () async {
      var kept = await only<ByteData?>((bytes) => bytes.buffer.asByteData());
      await collectHard();
      expect(blocks.counts, {0});
      expect(kept!.buffer.asUint8List(), pattern);
      expect(kept.getUint8(7), pattern[7]);
      kept = null;
      await collectUntil(() => blocks.counts.contains(1));
      expect(blocks.counts, {1});
    });
  });

  group('a frame as an image', () {
    test('through the sync decode is freed once, right after it', () async {
      final image = await _anImage();
      final seen = <Object?>[];
      answerFrames();
      final frames = await engine(
        decodeSync: (pixels, width, height, format) {
          seen.addAll([
            Uint8List.fromList(pixels),
            width,
            height,
            format,
            blocks.counts,
          ]);
          return image;
        },
        decodeAsync: (pixels, width, height, format, callback) =>
            fail('the fallback ran although the sync decode answered'),
      );
      expect(await frames.frameImage({}), same(image));
      expect(seen, [
        pattern,
        width,
        height,
        ui.PixelFormat.bgra8888,
        {0},
      ]);
      expect(blocks.counts, {1});
      await collectHard();
      expect(blocks.counts, {1});
      image.dispose();
    });

    test('on Skia is decoded by the fallback, and freed once, in its '
        'callback', () async {
      // The renderer these tests run on is Skia, so the sync decode is the real one, refusing as Skia does.
      final real = FrameForms();
      final steps = <String>[];
      answerFrames();
      final frames = await engine(
        decodeAsync: (pixels, width, height, format, callback) {
          // The block is whole and untouched when the fallback starts.
          expect(Uint8List.fromList(pixels), pattern);
          steps.add('fallback starts: ${blocks.counts}');
          real.decodeAsync(pixels, width, height, format, (image) {
            steps.add('decoded: ${blocks.counts}');
            callback(image);
            steps.add('called back: ${blocks.counts}');
          });
          steps.add('fallback returns: ${blocks.counts}');
        },
      );
      final image = await frames.frameImage({});
      expect(steps, [
        'fallback starts: {0}',
        'fallback returns: {0}',
        'decoded: {0}',
        'called back: {1}',
      ]);
      expect(image.width, width);
      expect(image.height, height);
      expect(await _readBack(image), _asRgba(pattern));
      image.dispose();
      await collectHard();
      expect(blocks.counts, {1});
    });

    test('the sync decode of this renderer refuses as Skia does', () {
      expect(
        () => ui.decodeImageFromPixelsSync(
          Uint8List(4),
          1,
          1,
          ui.PixelFormat.bgra8888,
        ),
        throwsA('decodeImageFromPixelsSync is not implemented on Skia.'),
      );
    });

    test('a hundred frames through each decode are each freed exactly '
        'once', () async {
      final image = await _anImage();
      answerFrames();
      final sync = await engine(
        decodeSync: (pixels, width, height, format) => image,
      );
      final fallback = await engine();
      for (var taken = 0; taken < 100; taken++) {
        await sync.frameImage({});
        (await fallback.frameImage({})).dispose();
      }
      expect(blocks.addresses, hasLength(200));
      expect(blocks.counts, {1});
      await collectHard();
      expect(blocks.counts, {1});
      image.dispose();
    });

    test('a sync decode that fails any other way is a typed error, and the '
        'block is freed once', () async {
      answerFrames();
      final frames = await engine(
        decodeSync: (pixels, width, height, format) =>
            throw StateError('no decoder'),
        decodeAsync: (pixels, width, height, format, callback) =>
            fail('the fallback ran for a failure that is not Skia\'s'),
      );
      await expectLater(
        frames.frameImage({}),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'the frame could not be decoded: Bad state: no decoder',
          ),
        ),
      );
      expect(blocks.counts, {1});
    });

    test('a fallback that throws at once is a typed error, and frees '
        'nothing', () async {
      answerFrames();
      final frames = await engine(
        decodeAsync: (pixels, width, height, format, callback) =>
            throw StateError('no decoder'),
      );
      await expectLater(
        frames.frameImage({}),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'the frame could not be decoded: Bad state: no decoder',
          ),
        ),
      );
      // Nothing says whether the decode took the bytes, so nothing frees them.
      expect(blocks.counts, {0});
    });

    test('a fallback that fails later is a typed error, and frees '
        'nothing', () async {
      answerFrames();
      final frames = await engine(
        decodeAsync: (pixels, width, height, format, callback) {
          unawaited(
            Future<void>.delayed(
              Duration.zero,
              () => throw StateError('no codec'),
            ),
          );
        },
      );
      await expectLater(
        frames.frameImage({}),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'the frame could not be decoded: Bad state: no codec',
          ),
        ),
      );
      expect(blocks.counts, {0});
    });
  });

  group('a frame as a PNG', () {
    final file = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]);

    test('asks for a PNG, and its bytes are freed once when they are '
        'dropped', () async {
      answerFrames(bytes: file, width: 640, height: 360);
      final frames = await engine();
      Uint8List? bytes = await frames.framePng({'t': 1});
      expect(bytes, file);
      expect(host.callsOf('frame').single[3], FrameFormatMessage.png);
      await collectHard();
      expect(blocks.counts, {0});
      bytes = null;
      await collectUntil(() => blocks.counts.contains(1));
      expect(blocks.counts, {1});
    });
  });

  group('a frame as straight RGBA', () {
    test('asks for straight RGBA, and arrives byte for byte with its '
        'layout', () async {
      answerFrames();
      final frame = await (await engine()).frameRgba({'comp': 'main'});
      expect(host.callsOf('frame').single[3], FrameFormatMessage.rgba8Straight);
      expect((frame.width, frame.height), (width, height));
      expect(frame.layout, FrameLayout.rgba8Straight);
      expect(frame.rowBytes, width * 4);
      // Nothing is converted on the way: the bytes are the ones the native side wrote.
      expect(frame.bytes, pattern);
    });

    test('is freed once when it is dropped', () async {
      answerFrames();
      var held = await (await engine()).frameRgba({});
      await collectHard();
      expect(blocks.counts, {0});
      expect(held.bytes, pattern);
      held = FrameData(width: 1, height: 1, bytes: Uint8List(4));
      await collectUntil(() => blocks.counts.contains(1));
      expect(blocks.counts, {1});
    });
  });

  group('a frame in a layout of its own choosing', () {
    test('asks the bridge for the layout, and answers it with the bytes and '
        'the size', () async {
      final frames = await engine();
      for (final (FrameLayout layout, FrameFormatMessage format)
          in <(FrameLayout, FrameFormatMessage)>[
            (
              FrameLayout.bgra8Premultiplied,
              FrameFormatMessage.bgra8Premultiplied,
            ),
            (FrameLayout.rgba8Straight, FrameFormatMessage.rgba8Straight),
            (FrameLayout.png, FrameFormatMessage.png),
          ]) {
        answerFrames();
        final frame = await frames.frame({'at': 1}, layout);
        expect(host.callsOf('frame').last[3], format, reason: '$layout');
        expect(frame.layout, layout);
        expect((frame.width, frame.height), (width, height));
        expect(frame.bytes, pattern);
      }
    });

    test('a PNG has a size and no rows', () async {
      answerFrames();
      final frame = await (await engine()).frame({}, FrameLayout.png);
      expect(frame.layout, FrameLayout.png);
      expect(() => frame.rowBytes, throwsUnsupportedError);
    });

    test(
      'a request that is no JSON is refused before anything is sent',
      () async {
        answerFrames();
        await expectLater(
          (await engine()).frame({
            'at': DateTime(2000),
          }, FrameLayout.rgba8Straight),
          throwsA(isA<InvalidParamsException>()),
        );
        expect(host.callsOf('frame'), isEmpty);
      },
    );

    test('every layout has a word in the bridge, and the bridge\'s every word '
        'a layout', () {
      expect({
        for (final layout in FrameLayout.values) bridgeFormatOf(layout),
      }, FrameFormatMessage.values.toSet());
      for (final layout in FrameLayout.values) {
        expect(layoutOfBridgeFormat(bridgeFormatOf(layout)), layout);
      }
    });
  });

  group('a frame the bridge misreports is a typed error', () {
    Future<void> refused(
      FrameMessage frame,
      Future<Object?> Function(CraftEngine engine) ask,
    ) async {
      host.handlers['frame'] = (arguments) => [frame];
      await expectLater(
        ask(await engine()),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'the bridge answered a frame this version cannot read: '
                '${frame.width} by ${frame.height} pixels in '
                '${frame.byteLength} bytes at address ${frame.address}',
          ),
        ),
      );
    }

    test('no address: nothing to free', () async {
      await refused(
        FrameMessage(address: 0, byteLength: 60, width: 5, height: 3),
        (engine) => engine.frameBytes({}),
      );
    });

    for (final (name, byteLength, width, height) in [
      ('fewer bytes than its pixels', 56, 5, 3),
      ('more bytes than its pixels', 64, 5, 3),
      ('no width', 60, 0, 3),
      ('no height', 60, 5, 0),
      ('a size below nothing', 60, -5, -3),
    ]) {
      for (final (form, ask) in [
        ('bytes', (CraftEngine engine) => engine.frameBytes({})),
        ('straight RGBA', (CraftEngine engine) => engine.frameRgba({})),
        ('an image', (CraftEngine engine) => engine.frameImage({})),
      ]) {
        test('$name, as $form: freed once', () async {
          await refused(
            FrameMessage(
              address: blocks.allocate(Uint8List(64)),
              byteLength: byteLength,
              width: width,
              height: height,
            ),
            ask,
          );
          expect(blocks.counts, {1});
          await collectHard();
          expect(blocks.counts, {1});
        });
      }
    }

    for (final (name, byteLength, width, height) in [
      ('no bytes', 0, 5, 3),
      ('no width', 8, 0, 3),
      ('no height', 8, 5, 0),
    ]) {
      test('a PNG of $name: freed once', () async {
        await refused(
          FrameMessage(
            address: blocks.allocate(Uint8List(8)),
            byteLength: byteLength,
            width: width,
            height: height,
          ),
          (engine) => engine.framePng({}),
        );
        expect(blocks.counts, {1});
      });
    }
  });

  group('every form', () {
    final forms = <(String, Future<Object?> Function(CraftEngine))>[
      ('bytes', (engine) => engine.frameBytes({'x': DateTime(2000)})),
      ('an image', (engine) => engine.frameImage({'x': DateTime(2000)})),
      ('straight RGBA', (engine) => engine.frameRgba({'x': DateTime(2000)})),
      ('a PNG', (engine) => engine.framePng({'x': DateTime(2000)})),
      (
        'a layout asked for',
        (engine) => engine.frame({'x': DateTime(2000)}, FrameLayout.png),
      ),
    ];
    for (final (form, ask) in forms) {
      test(
        'as $form refuses what is not JSON before anything is sent',
        () async {
          final frames = await engine();
          await expectLater(
            ask(frames),
            throwsA(isA<InvalidParamsException>()),
          );
          expect(host.callsOf('frame'), isEmpty);
        },
      );
    }

    test('hands on what the engine refuses the frame with, as its '
        'type', () async {
      host.handlers['frame'] = (arguments) =>
          failure('notFound', 'no comp called main', {'detail': 'main'});
      final frames = await engine();
      for (final ask in [
        () => frames.frameBytes({}),
        () => frames.frameRgba({}),
        () => frames.frameImage({}),
        () => frames.framePng({}),
      ]) {
        await expectLater(
          ask(),
          throwsA(
            isA<NotFoundException>().having(
              (error) => error.message,
              'message',
              'no comp called main',
            ),
          ),
        );
      }
    });

    test('is refused before a frame is asked for where the C library has '
        'no free', () async {
      answerFrames();
      final frames = await CraftBridge(
        binaryMessenger: binding.defaultBinaryMessenger,
        frames: FrameForms(
          free: () =>
              cLibrary().lookup<NativeFinalizerFunction>('no_such_free'),
        ),
      ).startEngine('stand-in');
      for (final ask in [
        () => frames.frameBytes({}),
        () => frames.frameRgba({}),
        () => frames.frameImage({}),
        () => frames.framePng({}),
      ]) {
        await expectLater(
          ask(),
          throwsA(
            isA<InternalErrorException>().having(
              (error) => error.message,
              'message',
              startsWith('the C library of this platform has no free: '),
            ),
          ),
        );
      }
      expect(host.callsOf('frame'), isEmpty);
    });
  });

  group('the collector is told what a frame as bytes weighs', () {
    test('a hundred frames of 4 MB, taken and dropped with nothing else '
        'allocated, are freed as they go', () async {
      const side = 1024;
      const length = side * side * 4;
      host.handlers['frame'] = (arguments) => [
        FrameMessage(
          address: blocks.allocateBlank(length),
          byteLength: length,
          width: side,
          height: side,
        ),
      ];
      final frames = await engine();
      var mostAllocated = 0;
      for (var taken = 0; taken < 100; taken++) {
        await frames.frameBytes({});
        final allocated = blocks.addresses
            .where((address) => blocks.frees(address) == 0)
            .length;
        if (allocated > mostAllocated) mostAllocated = allocated;
      }
      // Nothing here makes garbage for the collector to run on. It runs because each list tells it of the 4 MB
      // it views, which the collector could not see otherwise: told, it lets two stand, and untold, most of the
      // hundred.
      expect(mostAllocated, lessThan(20));
      printOnFailure('at most $mostAllocated frames were allocated at once');
    });
  });

  group("with the C library's own free, which nothing counts", () {
    // 100 frames of 4 MB: freed, they leave the process where it was; kept, they add 400 MB to it.
    const side = 1024;
    const taken = 100;
    const megabyte = 1024 * 1024;
    final blank = Uint8List(side * side * 4);

    Future<int> growthOver(Future<void> Function(CraftEngine) take) async {
      // Each block is written to, so every page of it is the process's.
      host.handlers['frame'] = (arguments) {
        final address = mallocFilled(blank.length, 0x40);
        return [
          FrameMessage(
            address: address,
            byteLength: blank.length,
            width: side,
            height: side,
          ),
        ];
      };
      final frames = await CraftBridge(
        binaryMessenger: binding.defaultBinaryMessenger,
      ).startEngine('stand-in');
      await take(frames);
      await collectHard();
      final before = residentBytes();
      for (var frame = 0; frame < taken; frame++) {
        await take(frames);
      }
      await collectHard();
      return residentBytes() - before;
    }

    test('a hundred frames as bytes, dropped, leave memory flat', () async {
      final growth = await growthOver((frames) => frames.frameBytes({}));
      expect(growth, lessThan(taken * blank.length ~/ 4), reason: '$growth');
      printOnFailure('grew ${growth ~/ megabyte} MB');
    });

    test('a hundred frames as images, disposed, leave memory flat', () async {
      final growth = await growthOver(
        (frames) async => (await frames.frameImage({})).dispose(),
      );
      expect(growth, lessThan(taken * blank.length ~/ 4), reason: '$growth');
    });
  });
}
