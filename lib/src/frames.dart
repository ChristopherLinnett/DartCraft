// One frame an engine rendered, in the two forms Flutter takes image data in: its bytes, and an image.
//
// The native side renders the frame, copies it once into memory from the C library's `malloc`, and answers where
// that memory is. No pixel crosses the channel. The memory is Dart's from the moment the answer is sent, and each
// form gives it back in its own way, exactly once: the bytes when the collector takes the list that views them,
// the image as soon as its decode has copied them. No block ever gets both.

import 'dart:async';
import 'dart:ffi';
import 'dart:io' show Platform;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'craft_exception.dart';
import 'generated/bridge.g.dart';
import 'own_words.dart';

/// One frame as its bytes: [height] rows of [width] pixels, four bytes a pixel in the order blue, green, red,
/// alpha, each colour already multiplied by its alpha. `dart:ui` calls this layout `PixelFormat.bgra8888`, so the
/// bytes go to Flutter's own decoders as they are, and an app that wants the pixels as data reads them here.
///
/// **What it costs.** The [bytes] of a frame an engine answered are a view of native memory, not a copy: making
/// the view took the UI isolate 0.15 ms for 1080 by 1920 pixels and 0.24 ms for 2160 by 3840 on a Xiaomi 17 Pro
/// Max, where copying the same frames into Dart's own memory took 3.2 and 10.8 ms. The frame holds four bytes for
/// every pixel, 7.9 MB at 1080 by 1920 and 33 MB at 2160 by 3840, for as long as it is reachable and until the
/// collector next runs after that.
///
/// **Who frees it.** Nobody calls anything. The memory is freed when the collector finds that [bytes], and every
/// view made of it, can no longer be reached: a view through `Uint8List.sublistView` or `bytes.buffer` keeps it
/// alive as the list itself does, and a copy (`Uint8List.fromList`, `sublist`) owns memory of its own.
///
/// **When.** At the collector's next run, which is not the moment the app lets go. The collector is told what
/// each frame weighs, so taking frames makes it run even where an app allocates nothing else. Measured on an
/// iPhone 12 Pro and a Xiaomi 17 Pro Max, in release builds:
///
/// - An app that took a frame of 1080 by 1920 thirty times a second had two frames allocated at a time when it
///   kept each until the next arrived, as an app that shows them does, and one when it let each go at once.
/// - Frames taken one straight after another, as fast as the engine answered, piled up for a moment: up to 13 of
///   1080 by 1920 on the iPhone and 20 on the Xiaomi, and 2 of 2160 by 3840 on both.
/// - A frame an app has kept for a while goes later than one it dropped at once. Ten frames of 2160 by 3840 kept
///   together and then dropped, 316 MB, were still allocated after five seconds in which the app neither drew nor
///   allocated. They were freed within five seconds of the app drawing again, and at once when it allocated a
///   few megabytes of its own.
///
/// So an app that drops large frames and then sits idle keeps their memory until it next draws or allocates.
///
/// **There is no call that frees it sooner,** because there is no safe one: a list once handed out cannot be made
/// to refuse a read, so freeing its memory early would let a later read reach memory that is no longer the
/// frame's. An app that must bound its memory asks for the frame as an image, whose `dispose` lets it go at once;
/// asks the engine for a smaller frame; or holds fewer frames at a time.
///
/// Hand another isolate a copy, never these [bytes]: the view belongs to the isolate that asked for the frame.
final class FrameData {
  /// A frame of [width] by [height] pixels whose rows are in [bytes]. An engine answers one; an app makes one of
  /// its own to test how it draws a frame without an engine.
  const FrameData({
    required this.width,
    required this.height,
    required this.bytes,
  });

  /// How many bytes one pixel takes: blue, green, red and alpha.
  static const int bytesPerPixel = 4;

  /// How many pixels wide the frame is.
  final int width;

  /// How many pixels high the frame is.
  final int height;

  /// How many bytes one row takes, which is what a decoder asks for as `rowBytes`: [width] times
  /// [bytesPerPixel], with nothing between one row and the next.
  int get rowBytes => width * bytesPerPixel;

  /// The pixels, row after row from the top, [rowBytes] to a row.
  final Uint8List bytes;

  @override
  String toString() => 'FrameData($width by $height)';
}

/// How a frame's pixels become an image without waiting: `dart:ui`'s `decodeImageFromPixelsSync`.
typedef SyncFrameDecoder = ui.Image Function(
  Uint8List pixels,
  int width,
  int height,
  ui.PixelFormat format,
);

/// How a frame's pixels become an image where the first way does not exist: `dart:ui`'s `decodeImageFromPixels`,
/// which hands the image to [callback] later.
typedef AsyncFrameDecoder = void Function(
  Uint8List pixels,
  int width,
  int height,
  ui.PixelFormat format,
  ui.ImageDecoderCallback callback,
);

void _decodeLater(
  Uint8List pixels,
  int width,
  int height,
  ui.PixelFormat format,
  ui.ImageDecoderCallback callback,
) => ui.decodeImageFromPixels(pixels, width, height, format, callback);

/// The C library, where the platform keeps it: a library of its own on Android, and part of the process
/// everywhere else.
DynamicLibrary cLibrary() => Platform.isAndroid
    ? DynamicLibrary.open('libc.so')
    : DynamicLibrary.process();

/// The C library's `free`, which gives back what the native side's `malloc` took.
Pointer<NativeFinalizerFunction> cLibraryFree() =>
    cLibrary().lookup<NativeFinalizerFunction>('free');

/// The two forms of a frame, made from what the bridge answered: the one place a frame's native memory is taken
/// over, and the one place it is given back.
///
/// An app never makes one: the engine's frame calls go through the shared one. A test makes one whose `free`
/// counts, and whose decoders are its own.
final class FrameForms {
  /// The forms that give memory back through what [free] finds, the C library's own unless a test counts with
  /// another, and decode with [decodeSync] and, where that is not there, [decodeAsync].
  FrameForms({
    Pointer<NativeFinalizerFunction> Function() free = cLibraryFree,
    this.decodeSync = ui.decodeImageFromPixelsSync,
    this.decodeAsync = _decodeLater,
  }) : _findFree = free;

  final Pointer<NativeFinalizerFunction> Function() _findFree;

  /// How pixels become an image at once.
  final SyncFrameDecoder decodeSync;

  /// How pixels become an image where [decodeSync] is not implemented.
  final AsyncFrameDecoder decodeAsync;

  /// What gives a block back, as the function a list is finalized with and as the call that frees at once: one
  /// function, found once, so both forms free the same way and a test counts both in one place.
  late final Pointer<NativeFinalizerFunction> _free = _findFree();

  late final void Function(Pointer<Void>) _freeNow = _free
      .asFunction<void Function(Pointer<Void>)>();

  /// Finds this platform's `free`, which a frame call does before it asks for a frame: a platform without one
  /// then refuses the frame before the native side has allocated anything that nothing could give back.
  ///
  /// Throws an [InternalErrorException] when the C library has no `free` to find.
  void ready() {
    try {
      _freeNow;
    } on ArgumentError catch (error) {
      throw ownWords('the C library of this platform has no free: $error');
    }
  }

  /// The bytes form of [frame]: a view of its memory that the C library's `free` finalizes, so the memory goes
  /// when the collector takes the view and every view made of it. Nothing else ever frees it.
  ///
  /// Throws an [InternalErrorException] for a frame that is not rows of four-byte pixels.
  FrameData data(FrameMessage frame) {
    final block = _taken(frame, pixels: true);
    return FrameData(
      width: frame.width,
      height: frame.height,
      bytes: _finalized(block, frame.byteLength),
    );
  }

  /// The bytes of an encoded [frame], such as a PNG file: the same finalized view as [data] makes.
  ///
  /// Throws an [InternalErrorException] for a frame with no bytes.
  Uint8List encoded(FrameMessage frame) =>
      _finalized(_taken(frame, pixels: false), frame.byteLength);

  /// The image form of [frame]: its pixels decoded into an image of Flutter's own, and its memory freed exactly
  /// once, as soon as the decode has copied them.
  ///
  /// The decode is the synchronous one, which copies before it returns, so the memory is freed right after it,
  /// whether it answered or threw. Where the renderer has no synchronous decode (Skia, which says so by throwing a
  /// `String`), the asynchronous one runs instead and the memory is freed in its callback, the one moment its copy
  /// is known to be made. Nothing frees around that fallback: a `finally` there would free memory the decode is
  /// still reading.
  ///
  /// Throws an [InternalErrorException] for a frame that is not rows of four-byte pixels, and for a decode that
  /// fails. A fallback decode that fails leaves the memory allocated, since nothing says whether the decode still
  /// reads it.
  Future<ui.Image> image(FrameMessage frame) {
    final block = _taken(frame, pixels: true);
    final pixels = block.cast<Uint8>().asTypedList(frame.byteLength);
    final ui.Image image;
    try {
      image = decodeSync(
        pixels,
        frame.width,
        frame.height,
        ui.PixelFormat.bgra8888,
      );
    } on String {
      return _decodedLater(pixels, block, frame);
    } on Object catch (error) {
      _freeNow(block);
      throw _undecoded(error);
    }
    _freeNow(block);
    return Future<ui.Image>.value(image);
  }

  Future<ui.Image> _decodedLater(
    Uint8List pixels,
    Pointer<Void> block,
    FrameMessage frame,
  ) {
    final decoded = Completer<ui.Image>();
    void failed(Object error) {
      if (!decoded.isCompleted) {
        decoded.completeError(_undecoded(error));
      }
    }

    // The decode reports a failure of its later steps to its zone and never calls back, so the zone is this
    // call's own: the failure becomes this call's answer, not an error nobody awaits.
    runZonedGuarded(() {
      decodeAsync(pixels, frame.width, frame.height, ui.PixelFormat.bgra8888, (
        ui.Image image,
      ) {
        _freeNow(block);
        decoded.complete(image);
      });
    }, (Object error, StackTrace stack) => failed(error));
    return decoded.future;
  }

  /// The failure of a decode that failed with [error].
  InternalErrorException _undecoded(Object error) =>
      ownWords('the frame could not be decoded: $error');

  /// A list over [length] bytes at [block] that frees the block when the collector takes it.
  Uint8List _finalized(Pointer<Void> block, int length) =>
      block.cast<Uint8>().asTypedList(length, finalizer: _free, token: block);

  /// The memory of [frame], which is this isolate's from here on, once what the bridge said about it has been
  /// checked: nothing that crossed the bridge is trusted to have the shape Dart expects. A frame whose sizes do
  /// not agree is freed here, once, since nothing else will ever free it.
  Pointer<Void> _taken(FrameMessage frame, {required bool pixels}) {
    final block = Pointer<Void>.fromAddress(frame.address);
    final sized =
        frame.width > 0 &&
        frame.height > 0 &&
        frame.byteLength > 0 &&
        (!pixels ||
            frame.byteLength ==
                frame.width * frame.height * FrameData.bytesPerPixel);
    if (block == nullptr || !sized) {
      if (block != nullptr) {
        _freeNow(block);
      }
      throw ownWords(
        'the bridge answered a frame this version cannot read: ${frame.width} by ${frame.height} pixels in '
        '${frame.byteLength} bytes at address ${frame.address}',
      );
    }
    return block;
  }
}
