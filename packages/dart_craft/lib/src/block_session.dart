// Which Dart isolate the native side's blocks are sent to, and the two calls that tell it what became of them.

import 'dart:ffi';

import 'generated/bridge.g.dart';
import 'own_words.dart';

/// This isolate as the native side knows it while it has blocks of native memory on their way here: the number that
/// every call which can be answered with one names.
///
/// A block that was sent is the native side's until this isolate takes it, and both are told by a call into native
/// code, never by a message: the one that takes a block returns before a byte of it is read, and the one that ends the
/// session is a native finalizer's, which runs once this isolate has run its last line of Dart. So a block this
/// isolate took is never freed by the native side, and one it did not take always is, whichever way the isolate ends
/// and whatever was still on its way: there is no word of it that could be lost, late or overtaken.
final class BlockSession implements Finalizable {
  BlockSession._(this.number, this._take);

  /// The session that [begun] tells of, which ends with this isolate and with nothing else.
  ///
  /// Throws an [InternalErrorException] for a session without a number or without one of its two functions.
  factory BlockSession.begin(BlockSessionMessage begun) {
    if (begun.session <= 0 || begun.take == 0 || begun.end == 0) {
      throw ownWords(
        'the bridge began a session this version cannot read: session '
        '${begun.session}, take at ${begun.take} and end at ${begun.end}',
      );
    }
    final session = BlockSession._(
      begun.session,
      Pointer<NativeFunction<Int32 Function(Int64, Int64)>>.fromAddress(
        begun.take,
      ).asFunction<int Function(int, int)>(),
    );
    final end = NativeFinalizer(Pointer.fromAddress(begun.end))
      ..attach(session, Pointer.fromAddress(begun.session));
    _begun.add((session, end));
    return session;
  }

  /// Every session this isolate began, with what ends it. They are held here so that the collector takes none of
  /// them: a session that ended before its isolate would give back blocks the isolate is about to take.
  static final List<(BlockSession, NativeFinalizer)> _begun = [];

  /// What every call that can be answered with a block names.
  final int number;

  final int Function(int session, int block) _take;

  /// Makes [block], which a call of this session was answered with, this isolate's to read and to give back, and
  /// answers whether it is: the native side has no such block for this session when it answers that it is not.
  ///
  /// What takes a block holds it only after this has answered, so an isolate that is killed between the two leaves a
  /// block that nobody frees. The other order would leave one that both sides do.
  bool take(Pointer<Void> block) => _take(number, block.address) != 0;
}
