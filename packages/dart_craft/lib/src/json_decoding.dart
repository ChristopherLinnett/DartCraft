// Where the JSON an engine answers with is decoded: on the UI isolate when that costs a frame little, and on
// another isolate when it would not. The one place the limits and the choice are written.

import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'craft_exception.dart';
import 'own_words.dart';
import 'reply_bytes.dart';

/// The size, in bytes, up to which a plain reply is decoded on the UI isolate and above which it goes through
/// `Isolate.run`. Measured on the acceptance Xiaomi 17 Pro Max in a release build against a quarter of a 60 Hz
/// frame (4.2 ms): the in-place stall was 2.0 ms at 108,006 bytes and 5.4 ms at 138,834, the in-place median
/// crosses 4 ms between 116 and 120 KB, and its 95th percentile sits at about 4 ms from 100 KB. The iPhone 12 Pro
/// stayed at its floor through 208,552 bytes, so it does not set the line.
const int replyInlineLimit = 100000;

/// The size, in bytes, up to which an `mcp` line is decoded on the UI isolate and above which it goes through
/// `Isolate.run`. A line is parsed twice, the JSON-RPC envelope and then the escaped JSON text inside it, so it
/// costs more than a plain reply of its size. Measured on the acceptance Xiaomi 17 Pro Max in a release build,
/// twenty calls a size: a 22,749-byte line stalls the UI isolate 3.0 ms (95th percentile 3.7 ms) decoded in place
/// and a 29,970-byte line 4.0 ms (5.1 ms), against 11.1 ms for a 100 KB line; off the isolate the stall stays at
/// the idle floor at every size.
const int mcpLineInlineLimit = 22000;

/// The most bytes of reply, or of a job's result, an `mcp` line's reply or a recovery report, the bridge carries.
/// The native side refuses a longer one before it copies any of it, and the call fails with a
/// [ReplyTooLargeException] holding the reply's size and this limit. The engine has done the work by then, a change
/// to the document included; the engine and the app go on, and the next call answers. An app asks the engine for
/// anything larger in parts.
///
/// The native sides hold their own constant of this number, Kotlin's `MAX_REPLY_BYTES` and Swift's `maxReplyBytes`, and
/// a test holds the three to one. A reply above [nativeReplyBytes] crosses as native memory, as a frame does, so the
/// channel's own copies of it, which on Android sit in a Java heap that may have little room, are never made. On
/// Android a request's reply is the parent's own native memory, read from there a piece at a time, so no copy of it is
/// whole in the Java heap: on an API 34 emulator a reply of 16,717,843 bytes crossed with 86,352 bytes of that heap
/// allocated, where the parent's text of the same reply took 33,456,472; on a Xiaomi 17 Pro Max, in release, with
/// 69,944 to 119,160 where the text took 33,456,488, and with 248 MiB of its 256 MiB heap held it still crossed, where
/// the text ran out of memory with 224 MiB held. An `mcp` line's reply and a job's result the parent answers only as a
/// `String`, so each is in the Android heap once, as that string: on a Xiaomi 17 Pro Max, whose heap may grow to 256
/// MiB, a reply whose text the heap held ended the app at the limit with 192 MiB held before it crossed as native
/// memory, and comes back with 216 MiB held; with 224 MiB held the text's allocation fails, a typed
/// [InternalErrorException] with the app going on, as a failure of the host's own allocations is, so such a reply is
/// not safe on a heap with less room than its text takes. An iPhone 12 Pro, which lets an app use about 3.2 GB, has far
/// more room: walking up the sizes it carried 384 MB at a peak of 2.2 GB, and the next, 448 MB, never answered, with
/// the app's Dart stopped and no error to read. So the number is the one the Android heap needs, which leaves an iPhone
/// room for an app that holds much of its own. A frame is no reply, and carries no such limit: its pixels are memory
/// Dart is handed, and only their address crosses.
const int maxReplyBytes = 16 * 1024 * 1024;

/// The size, in bytes, above which a reply crosses as the address of native memory, as a frame does, and up to which
/// it crosses as bytes. The native sides hold their own constant of this number, Kotlin's `NATIVE_REPLY_BYTES` and
/// Swift's `nativeReplyBytes`, and a test holds the three to one; Dart reads a reply in either form.
///
/// Bytes the channel carries are held several times over on the way to Dart, and on Android that is in a Java heap
/// that may have little room, where nothing can catch the failure. Memory the native side allocates for the reply
/// is held once, outside the heap. The size is not a matter of time: from 256 KiB to 4 MiB the native form was no
/// slower than the channel's beyond a run's noise (the channel's form alone measured up to 2 ms apart between two runs
/// on a Xiaomi 17 Pro Max) and was faster from 2 MiB up on that phone, and an iPhone 12 Pro never read it slower, so
/// the size leaves the replies that need no saving on the path they always took.
const int nativeReplyBytes = 1024 * 1024;

/// The most bytes of UTF-8 each text of a failure carries across the bridge: its [CraftException.message], its detail
/// and the command it names. A failure's words are the engine's and can be of any length, and they cross by the same
/// channel as a reply, so the native side cuts a longer one, ending it with a note that says so, and the failure keeps
/// its kind. The native sides hold their own constant of this number, and a test holds the three to one.
const int maxFailureTextBytes = 64 * 1024;

/// What is being decoded, which decides the limit it is held to.
enum JsonKind {
  /// The answer to a `request`: parsed once.
  reply(replyInlineLimit),

  /// A line of an MCP transport: parsed twice, both times in the same place.
  mcpLine(mcpLineInlineLimit);

  const JsonKind(this.inlineLimit);

  /// The most bytes of this kind that are decoded on the UI isolate.
  final int inlineLimit;
}

/// How a function is run on another isolate; `Isolate.run`, unless a test watches it.
typedef OffIsolateRunner = Future<R> Function<R>(R Function() computation);

Future<R> _isolateRun<R>(R Function() computation) => Isolate.run(computation);

/// Decodes the UTF-8 JSON in [bytes], on the UI isolate when it is no longer than [kind]'s limit and on one
/// `Isolate.run` otherwise, and answers the tree.
///
/// [thenParse], when given, is the second parse of an `mcp` line, made on the tree the first parse answered, and
/// runs in the same place as the first: both on the UI isolate or both off it, so a line never crosses an isolate
/// twice. Whatever it answers is what this answers. It captures only what an isolate may be sent.
///
/// Bytes that are not JSON are an [InternalErrorException] in the words of what the decoder said, never a
/// `FormatException`: nothing that crosses the bridge is trusted to be what it should be. A `FormatException`
/// that [thenParse] throws is one too, in words of its own, so whoever reads the failure knows which parse it
/// was: the line, or the text inside it. Anything else [thenParse] throws is its own, and is thrown as it is.
Future<Object?> decodeJson(
  Uint8List bytes, {
  JsonKind kind = JsonKind.reply,
  Object? Function(Object? tree)? thenParse,
  OffIsolateRunner runOffIsolate = _isolateRun,
}) => decodeReply(
  HeldBytes(bytes),
  kind: kind,
  thenParse: thenParse,
  runOffIsolate: runOffIsolate,
);

/// [decodeJson] for a reply in either of the forms it crosses in: the isolate that decodes a native reply makes its
/// own view of the block, so the bytes are never copied to it.
///
/// An isolate that ends before it answers, as a hot restart leaves every isolate but the root one, is told as an
/// [InternalErrorException] in this package's own words: the reply had come over and nothing was heard of its
/// reading being lost, so the engine is none the worse and answers the next call.
Future<Object?> decodeReply(
  ReplyBytes bytes, {
  JsonKind kind = JsonKind.reply,
  Object? Function(Object? tree)? thenParse,
  OffIsolateRunner runOffIsolate = _isolateRun,
}) async {
  Object? decode() {
    final Object? tree = _parsed(
      'the engine answered with text that is not JSON',
      () => json.fuse(utf8).decode(bytes.view),
    );
    return thenParse == null
        ? tree
        : _parsed(
            'the engine answered a line whose inner text is not JSON',
            () => thenParse(tree),
          );
  }

  if (bytes.length <= kind.inlineLimit) {
    return decode();
  }
  try {
    return await runOffIsolate(decode);
  } on RemoteError catch (ended) {
    // The isolate that was given the reply ended before it answered. An isolate's end is one message with no
    // result in it, whether it ended itself or was ended from outside — as every isolate but the root one ends
    // at a hot restart — and so `Isolate.run` has nothing to give back but that it happened. What the runtime
    // calls it is no rule of this package's: a reply this package asked for and lost on the way is told like
    // every other failure of the crossing, in its own words, and the next call is answered.
    throw ownWords(
      'the isolate that reads a reply ended before it answered: $ended',
    );
  }
}

/// What [parse] answers. A `FormatException` it throws becomes the [InternalErrorException] that says [what]
/// happened, in the decoder's words. It is made where the parse ran, since the two parses of a line run in one
/// place and only there is it known which of them failed; a typed error crosses back from another isolate as it
/// is.
T _parsed<T>(String what, T Function() parse) {
  try {
    return parse();
  } on FormatException catch (error) {
    final words = '$what: ${error.message}';
    throw InternalErrorException(words, message: words);
  }
}
