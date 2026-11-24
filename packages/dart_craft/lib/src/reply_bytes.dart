// The bytes of an engine's reply in the form they crossed in: held by Dart, or in native memory the native side
// allocated for them.

import 'dart:ffi';
import 'dart:typed_data';

/// The bytes of a reply, for a decode to read wherever it runs. Both forms hold only numbers or bytes, so either
/// goes to another isolate: a view of native memory is made there from the address, where a view made here would be
/// copied as it was sent.
sealed class ReplyBytes {
  const ReplyBytes();

  /// How many bytes there are.
  int get length;

  /// The bytes, as a list. A native reply's list is a view of its block, never a copy, and is good only while the
  /// block is held.
  Uint8List get view;
}

/// A reply Dart holds: what the channel carried.
final class HeldBytes extends ReplyBytes {
  /// A reply whose bytes are [view].
  const HeldBytes(this.view);

  @override
  final Uint8List view;

  @override
  int get length => view.length;
}

/// A reply in native memory: [length] bytes at [address].
final class BlockBytes extends ReplyBytes {
  /// The [length] bytes at [address].
  const BlockBytes(this.address, this.length);

  /// Where the bytes are, in this process.
  final int address;

  @override
  final int length;

  @override
  Uint8List get view => Pointer<Uint8>.fromAddress(address).asTypedList(length);
}
