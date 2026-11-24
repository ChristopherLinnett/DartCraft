// Native memory for the tests of frames: blocks from the C library's allocator, and a `free` that counts, by
// address, how often a block was given back, without giving it back.
//
// A list's finalizer is a native function the collector calls, and it may not call into Dart, so no Dart closure
// can count for it. The C library's own `rand_r` can: it steps the 32-bit word at the address it is handed to the
// next of a fixed sequence and touches nothing else. Handed a block's address in place of `free`, it leaves the
// block allocated and its first word says how many times the block was "freed". A real `free` could only crash on
// the second.

import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_craft/src/native_blocks.dart';

final DynamicLibrary _c = cLibrary();
final Pointer<Void> Function(int, int) _calloc = _c
    .lookupFunction<
      Pointer<Void> Function(IntPtr, IntPtr),
      Pointer<Void> Function(int, int)
    >('calloc');

final Pointer<Void> Function(int) _malloc = _c
    .lookupFunction<
      Pointer<Void> Function(IntPtr),
      Pointer<Void> Function(int)
    >('malloc');

/// A block of [length] bytes from the C library's `malloc`, every byte of it [value], as the native side hands one
/// over: whoever takes it frees it, with the C library's `free`.
int mallocFilled(int length, int value) {
  final block = _malloc(length);
  block.cast<Uint8>().asTypedList(length).fillRange(0, length, value);
  return block.address;
}

/// How much memory the process holds now, in bytes.
int residentBytes() => ProcessInfo.currentRss;

/// The free that counts: `rand_r`, as the native function a frame's forms take in place of the C library's
/// `free`.
Pointer<NativeFinalizerFunction> countingFree() =>
    _c.lookup<NativeFinalizerFunction>('rand_r');

final void Function(Pointer<Void>) _step = countingFree()
    .asFunction<void Function(Pointer<Void>)>();

/// The most frees of one block a count tells apart: a block freed more often than this is counted as this many.
const _mostCounted = 4;

/// Blocks of native memory a test owns, each of which tells how many times the counting free was called for it.
///
/// A counted block is never given back, and a test's blocks are small or never written to: the collector may still
/// call the counting free for a list long after the test that made it has ended, and that call writes to the
/// block.
final class CountedBlocks {
  /// What the first word of each block held when it was first seen, by its address.
  final Map<int, int> _firstWords = {};
  final Pointer<Uint32> _scratch = _calloc(1, 4).cast<Uint32>();

  /// Allocates a block holding [bytes], which must be at least four, and answers its address.
  int allocate(Uint8List bytes) {
    final block = _calloc(1, bytes.length);
    block.cast<Uint8>().asTypedList(bytes.length).setAll(0, bytes);
    watch(block.address);
    return block.address;
  }

  /// Allocates a block of [length] zeroed bytes that nothing writes to, so that a large one costs the process next
  /// to nothing, and answers its address.
  int allocateBlank(int length) {
    final block = _calloc(1, length);
    watch(block.address);
    return block.address;
  }

  /// Starts counting for the block at [address], which something else allocated with the C library's `malloc`
  /// and which holds at least four bytes. [firstWord] is what the block's first word held before anything was
  /// counted, for a block that another isolate counted for and that has been counted for since.
  void watch(int address, {int? firstWord}) {
    _firstWords[address] =
        firstWord ?? Pointer<Uint32>.fromAddress(address).value;
  }

  /// The addresses of every block, in the order they were first seen.
  List<int> get addresses => _firstWords.keys.toList();

  /// How many times the counting free was called for the block at [address].
  int frees(int address) {
    final word = Pointer<Uint32>.fromAddress(address).value;
    _scratch.value = _firstWords[address]!;
    for (var count = 0; count < _mostCounted; count++) {
      if (_scratch.value == word) {
        return count;
      }
      _step(_scratch.cast());
    }
    return _mostCounted;
  }

  /// How many times each block was freed, as the set of the counts: `{1}` when every block was freed exactly
  /// once.
  Set<int> get counts => {
    for (final address in _firstWords.keys) frees(address),
  };
}

/// Makes garbage until [done] answers true or [timeout] has passed, so that the collector runs and the finalizers
/// of what it takes run with it, and answers whether [done] came true.
Future<bool> collectUntil(
  bool Function() done, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final clock = Stopwatch()..start();
  while (!done() && clock.elapsed < timeout) {
    await _makeGarbage();
  }
  return done();
}

/// Makes enough garbage for the collector to have run many times over, so that whatever it could take by now, it
/// has taken, and what is still there is there because something holds it.
Future<void> collectHard() async {
  for (var round = 0; round < 40; round++) {
    await _makeGarbage();
  }
}

/// 16 MB of lists nothing keeps, then a pause in which the collector's finalizers run.
Future<void> _makeGarbage() async {
  var garbage = <Uint8List>[];
  for (var made = 0; made < 64; made++) {
    garbage.add(Uint8List(256 * 1024));
  }
  garbage = [];
  await Future<void>.delayed(const Duration(milliseconds: 5));
}
