// Native memory the native side hands Dart: where the C library is found, and the one `free` that gives a block
// back, whether a frame's bytes, an image's decode or a large reply holds it.

import 'dart:async';
import 'dart:ffi';
import 'dart:io' show Platform;
import 'dart:isolate';

import 'block_session.dart';
import 'craft_exception.dart';
import 'json_decoding.dart';
import 'own_words.dart';

/// The C library, where the platform keeps it: a library of its own on Android, and part of the process
/// everywhere else.
DynamicLibrary cLibrary() => Platform.isAndroid
    ? DynamicLibrary.open('libc.so')
    : DynamicLibrary.process();

/// The C library's `free`, which gives back what the native side's `malloc` took.
Pointer<NativeFinalizerFunction> cLibraryFree() =>
    cLibrary().lookup<NativeFinalizerFunction>('free');

/// The C library's `malloc`, which the native side takes a block with: what stands in for that side takes one the same
/// way, so that whoever is handed the block gives it back as they give back any.
Pointer<Void> Function(int length) cLibraryMalloc() =>
    cLibrary().lookupFunction<
      Pointer<Void> Function(IntPtr),
      Pointer<Void> Function(int)
    >('malloc');

/// The one `take` and the one `free` of the memory the native side allocates for Dart. The `free` is found once: the
/// function a list or a holder is finalized with and the call that frees at once are the same function, so every form
/// frees the same way and a test counts all of them in one place.
///
/// An app never makes one: the bridge's frames and replies share the one its bridge holds. A test makes one
/// whose `free` counts.
final class NativeBlocks {
  /// Blocks that are given back through what [free] finds, the C library's own unless a test counts with another.
  NativeBlocks({
    Pointer<NativeFinalizerFunction> Function() free = cLibraryFree,
  }) : _findFree = free;

  final Pointer<NativeFinalizerFunction> Function() _findFree;

  /// The session the native side's blocks are sent to, which a bridge sets before the first call that can be answered
  /// with one. There is none where no native side sends any: in the isolate a block was handed to, and in a test that
  /// makes its blocks itself.
  BlockSession? session;

  /// Takes [block] over from the native side that sent it: from here on it is this isolate's to read and to give
  /// back, once. Whoever is handed a block by the bridge calls this before anything else, a check of its shape
  /// included.
  ///
  /// Throws an [InternalErrorException] for a block the native side does not have for this isolate, which is then
  /// neither read nor freed here.
  void take(Pointer<Void> block) {
    final session = this.session;
    if (session != null && !session.take(block)) {
      throw ownWords(
        'the bridge answered a block this isolate cannot take: address '
        '${block.address}, session ${session.number}',
      );
    }
  }

  /// What gives a block back, as the function a list is finalized with and as the call that frees at once.
  late final Pointer<NativeFinalizerFunction> finalizerFunction = _findFree();

  late final void Function(Pointer<Void>) _freeNow = finalizerFunction
      .asFunction<void Function(Pointer<Void>)>();

  /// What frees a holder's block when the collector takes the holder, or its isolate group ends.
  late final NativeFinalizer _finalizer = NativeFinalizer(finalizerFunction);

  /// Finds this platform's `free`, which a call does before it asks for memory: a platform without one then refuses
  /// before the native side has allocated anything that nothing could give back.
  ///
  /// Throws an [InternalErrorException] when the C library has no `free` to find.
  void ready() {
    try {
      _freeNow;
    } on ArgumentError catch (error) {
      throw ownWords('the C library of this platform has no free: $error');
    }
  }

  /// Gives [block] back now. Whoever calls this owns the block and gives it back once; a block a list's finalizer
  /// owns is never given back here.
  void free(Pointer<Void> block) => _freeNow(block);

  /// A holder of [block], which gives the block back once: when [BlockHolder.release] is called, or else when the
  /// collector takes the holder, or when the holder's isolate ends, which is what frees a block still held when Dart
  /// restarts.
  BlockHolder hold(Pointer<Void> block) {
    final holder = BlockHolder._(this, block);
    _finalizer.attach(holder, block, detach: holder);
    return holder;
  }
}

/// A block of native memory that is given back exactly once, as soon as its holder says so, and at the latest when
/// nothing can reach the holder or the holder's isolate ends.
///
/// A native finalizer runs when the isolate that attached it ends, even while other isolates of its group go on. So
/// whichever isolate reads a block must be the one that holds it: [handedTo] moves it to the isolate that reads it.
final class BlockHolder implements Finalizable {
  BlockHolder._(this._blocks, this.block);

  final NativeBlocks _blocks;

  /// The block held.
  final Pointer<Void> block;

  bool _released = false;

  /// Gives the block back, unless it already is. The finalizer is detached first, so nothing frees it twice.
  void release() {
    if (_released) {
      return;
    }
    _released = true;
    _blocks._finalizer.detach(this);
    _blocks.free(block);
  }

  /// Runs [work] on the isolate [runOff] starts, which holds the block from before [work] begins until it ends,
  /// so the end of this isolate, a hot restart's or a Flutter engine's, cannot free the block under the read. This
  /// holder lets the block go first, so at no moment do two isolates hold it. A block no isolate took, because the
  /// isolate could not be started, is given back here.
  Future<R> handedTo<R>(OffIsolateRunner runOff, R Function() work) async {
    _released = true;
    _blocks._finalizer.detach(this);
    var taken = false;
    final drained = Completer<void>();
    final heard = RawReceivePort((Object? said) {
      if (said == null) {
        drained.complete();
      } else {
        taken = true;
      }
    });
    try {
      return await runOff(
        _holdingWhileRun(
          _blocks._findFree,
          block.address,
          heard.sendPort,
          work,
        ),
      );
    } finally {
      // An isolate's messages arrive in the order it sent them, so its word that it took the block is heard before
      // this one, sent after its result.
      heard.sendPort.send(null);
      await drained.future;
      heard.close();
      if (!taken) {
        _blocks.free(block);
      }
    }
  }
}

/// [work], to run on another isolate as the holder of the block at [address]. A function of its own, so what is sent
/// to that isolate is these four values and nothing else of the caller's.
R Function() _holdingWhileRun<R>(
  Pointer<NativeFinalizerFunction> Function() findFree,
  int address,
  SendPort heard,
  R Function() work,
) => () {
  final holder = NativeBlocks(
    free: findFree,
  ).hold(Pointer<Void>.fromAddress(address));
  heard.send(true);
  try {
    return work();
  } finally {
    holder.release();
  }
};
