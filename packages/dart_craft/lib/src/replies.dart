// The bytes of an engine's reply, in the form they crossed in: held by Dart, or in native memory the native side
// allocated for them. The one place a reply's block is taken over and given back.

import 'dart:ffi';

import 'generated/bridge.g.dart';
import 'json_decoding.dart';
import 'native_blocks.dart';
import 'own_words.dart';
import 'reply_bytes.dart';

/// A reply taken over from the bridge: its [bytes], and the one call that gives its memory back.
final class TakenReply {
  TakenReply._(this.bytes, this._holder);

  /// What to decode.
  final ReplyBytes bytes;

  final BlockHolder? _holder;

  /// Gives the reply's memory back, if it has any, once, however often it is called.
  void release() => _holder?.release();

  /// [runOff], which for a reply in native memory hands the block to the isolate that reads it.
  OffIsolateRunner _handing(OffIsolateRunner runOff) {
    final holder = _holder;
    return holder == null
        ? runOff
        : <R>(R Function() work) => holder.handedTo(runOff, work);
  }
}

/// How a reply that crossed becomes bytes to decode, and how a large one is given back.
///
/// An app never makes one: the bridge holds one over the same `free` as its frames.
final class Replies {
  /// Replies whose native memory is given back through [blocks], and whose large decodes go through [runOffIsolate].
  const Replies(this._blocks, this._runOffIsolate);

  final NativeBlocks _blocks;
  final OffIsolateRunner _runOffIsolate;

  /// Finds the `free` before a call is made, as a frame's call does, so a platform without one refuses before the
  /// native side allocates anything that nothing could give back.
  void ready() => _blocks.ready();

  /// Takes over [reply], which is this isolate's from here on, once what the bridge said of it has been checked:
  /// nothing that crossed the bridge is trusted to have the shape Dart expects. A block the check refuses is given
  /// back here, once, since nothing else will.
  ///
  /// Throws an [InternalErrorException] for a block this isolate cannot take ([NativeBlocks.take]), for a reply that is
  /// both or neither of bytes and a block, for bytes whose length is not the one it says, and for a block of no length
  /// or of more than [maxReplyBytes].
  TakenReply take(ReplyMessage reply) {
    final block = Pointer<Void>.fromAddress(reply.address);
    if (block != nullptr) {
      _blocks.take(block);
    }
    final bytes = reply.bytes;
    final inBytes =
        bytes != null && block == nullptr && reply.byteLength == bytes.length;
    final inBlock =
        bytes == null &&
        block != nullptr &&
        reply.byteLength > 0 &&
        reply.byteLength <= maxReplyBytes;
    if (!inBytes && !inBlock) {
      if (block != nullptr) {
        _blocks.free(block);
      }
      throw ownWords(
        'the bridge answered a reply this version cannot read: '
        '${bytes == null ? 'no bytes' : '${bytes.length} bytes'} and '
        '${reply.byteLength} bytes at address ${reply.address}',
      );
    }
    if (inBytes) {
      return TakenReply._(HeldBytes(bytes), null);
    }
    return TakenReply._(
      BlockBytes(reply.address, reply.byteLength),
      _blocks.hold(block),
    );
  }

  /// Runs [use] on the bytes of [reply] and gives the reply's memory back when it is done, whether it answered or
  /// threw. [use] finishes with the bytes before its future completes, and reads them off this isolate only through
  /// the runner it is handed, which moves a block to the isolate that reads it.
  Future<T> reading<T>(
    ReplyMessage reply,
    Future<T> Function(ReplyBytes bytes, OffIsolateRunner runOffIsolate) use,
  ) async {
    final taken = take(reply);
    try {
      return await use(taken.bytes, taken._handing(_runOffIsolate));
    } finally {
      taken.release();
    }
  }

  /// The JSON of [reply] decoded, as [decodeJson] decodes it, with its memory given back once.
  Future<Object?> decoded(
    ReplyMessage reply, {
    JsonKind kind = JsonKind.reply,
    Object? Function(Object? tree)? thenParse,
  }) => reading(
    reply,
    (bytes, runOffIsolate) => decodeReply(
      bytes,
      kind: kind,
      thenParse: thenParse,
      runOffIsolate: runOffIsolate,
    ),
  );
}
