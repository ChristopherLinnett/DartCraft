// Where the JSON an engine answers with is decoded: on the UI isolate when that costs a frame little, and on
// another isolate when it would not. The one place the limits and the choice are written.

import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'craft_exception.dart';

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
/// The native sides hold their own constant of this number, Kotlin's `MAX_REPLY_BYTES` and Swift's
/// `maxReplyBytes`, and a test holds the three to one. A reply is held in memory several times over on its way
/// to Dart, and what ends first is the Android heap: on an emulator whose heap may grow to 192 MB, replies through
/// 48 MB came back and a 56 MB one ended the app with no error to read. The limit is a third of the last size
/// that came back there. A reply under it is not safe on a heap with little room: with 144 MB of that heap held, 10 MB
/// came back and 12 MB ended the app the same way. Which allocation runs out first decides what an app meets: on an
/// API 29 emulator's 48 MB heap, walking up the sizes, 12 MB failed in the stand-in engine's own allocation of the
/// reply, a typed [InternalErrorException] with the app going on. An iPhone 12 Pro has far more room: walking up the
/// sizes it carried 384 MB, and the next, 448 MB, never answered. A frame is no reply, and carries no such limit: its pixels are memory Dart is handed, and only
/// their address crosses.
const int maxReplyBytes = 16 * 1024 * 1024;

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
}) async {
  Object? decode() {
    final Object? tree = _parsed(
      'the engine answered with text that is not JSON',
      () => json.fuse(utf8).decode(bytes),
    );
    return thenParse == null
        ? tree
        : _parsed(
            'the engine answered a line whose inner text is not JSON',
            () => thenParse(tree),
          );
  }

  return bytes.length <= kind.inlineLimit
      ? decode()
      : await runOffIsolate(decode);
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
