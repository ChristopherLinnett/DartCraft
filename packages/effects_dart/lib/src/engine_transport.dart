// The one seam between this package and whatever carries a request to the engine.

import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';

import 'engine_job.dart';

/// How an `EffectsEngine` reaches the engine: it sends a method of the engine's method table with
/// its JSON parameters and gets the JSON reply, it sends one line of the MCP transport and gets
/// the line the engine answers with, as text or as JSON, it starts a job, it renders a frame as bytes
/// in the layout asked for or as an image, and it asks what the engine's start did and ends the
/// engine.
///
/// `dart_craft`'s engine is adapted to this interface; an app's own tests, and a UI library built
/// on `effects_dart`, stand in a transport of their own to run an `EffectsEngine` with no engine.
/// A transport whose engine can be previewed is a `PreviewingTransport` beside it, and one whose
/// engine tells when its background tasks land is a `TaskTellingTransport`.
///
/// A transport must pass on the engine's replies as they are, and a document reads the project's
/// identity from them: every reply of the tools `get_state` and `get_project` carries
/// `projectEpoch`, the whole number CraftBridge answers beside what the engine wrote, which changes
/// whenever the engine replaces the project. A transport whose replies to those tools omit it is
/// refused by the document in words that name the field, and the document takes in no composition,
/// layer or property until the identity is read.
///
/// Every failure is a [CraftException], thrown from the returned future and never any other
/// exception: the call that made the request hands it to its caller unchanged. A caller's own
/// second parse of an [mcpJson] reply is the one way another comes: what it throws is thrown as
/// it is, and one that holds what an isolate may not be sent is refused where it is sent.
abstract interface class EngineTransport {
  /// Sends [method], such as `exec`, with [params], and answers the engine's JSON reply.
  ///
  /// [params] holds JSON and values that are [JsonRepresentable]. The engine's own transport writes
  /// them with [encodeJson], the one writer of what crosses to an engine, so a whole number reaches
  /// the engine whole whether an `int` or a `double` holds it. A stand-in that only records them
  /// may write them with `dart:convert`'s `jsonEncode`, which asks such a value to write itself
  /// too. The reply is JSON as `dart:convert` reads it: `null`, a bool, a number, a string, a list
  /// or a map with string keys.
  Future<Object?> request(String method, Map<String, Object?> params);

  /// Sends one [line] of the MCP transport, and answers the one line the engine replies with, or
  /// `null` when the line needs no reply.
  Future<String?> mcp(String line);

  /// Sends one message of the MCP transport as JSON, and answers the engine's reply decoded, or
  /// `null` when the message needs no reply. It is [mcp] for a caller that holds JSON rather than
  /// text: [message] is the line as JSON, and the reply is the line the engine answers, read as
  /// JSON the way `dart:convert` reads it.
  ///
  /// [message] holds JSON and values that are [JsonRepresentable], as the `params` of [request]
  /// do.
  ///
  /// [thenParse], when given, is the second parse of the reply: an MCP reply carries a tool's JSON
  /// as text inside its envelope, and whoever knows the envelope parses that text here, on the
  /// tree the first parse answered and in the same place as it. `dart_craft`'s engine runs both
  /// parses of a long reply on another isolate, so [thenParse] captures only what an isolate may
  /// be sent, and answers only that. What it answers is what this answers. It is not called for a
  /// message that needs no reply.
  ///
  /// A reply that is not JSON is an [InternalErrorException], and so is a `FormatException` that
  /// [thenParse] throws, each in words that say which parse it was: the line, or the text inside
  /// it. Anything else [thenParse] throws is its own and is thrown as it is, so it answers an
  /// envelope of a shape it cannot read with a [CraftException] of its own.
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  });

  /// Starts [method], such as `export`, with [params] as a job: a call that runs for a while and
  /// reports how far it has got. It answers the job once it is under way.
  ///
  /// [params] holds JSON and values that are [JsonRepresentable], as the `params` of [request] do.
  ///
  /// [systemHeld] says that a task of the system holds the app for the job from its first moment, as
  /// [EngineJob.systemHeld] says it of a job that runs already. A transport whose engine takes no
  /// such word starts the job all the same.
  ///
  /// Throws an [InvalidParamsException] that names where [params] holds something that is not JSON,
  /// before anything is started. Whatever the engine refuses the job with, a transport whose engine
  /// has ended included, is the failure of the job's [EngineJob.result], and not of this call.
  Future<EngineJob> startJob(
    String method,
    Map<String, Object?> params, {
    bool systemHeld = false,
  });

  /// Renders one frame and answers its bytes in [layout]: the core's `frame`, whose [params] are the frame's request
  /// as the engine words it. The pixel layouts answer rows of four-byte pixels, premultiplied blue, green, red and
  /// alpha or straight red, green, blue and alpha, and [FrameLayout.png] the file the engine encodes.
  ///
  /// [params] holds JSON and values that are [JsonRepresentable], as the `params` of [request] do.
  /// A frame of a composition changes nothing in the engine's document, and a template's frame makes
  /// its instance there.
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout);

  /// Renders one frame and answers it as an image Flutter draws: the core's `frameImage`, for the
  /// same request as [frame]. The caller disposes the image.
  Future<ui.Image> frameImage(Map<String, Object?> params);

  /// Answers what the engine's start did about the files an export left behind when the system
  /// killed the app. The start has done all of it by the time an engine is in hand: this only tells
  /// it back — and it tells it back after [shutDown] too, with what it answered before, as the
  /// parent's own engine answers `recovery` at any time and the core keeps the start's report for
  /// an engine it has ended.
  Future<Recovery> recovery();

  /// Ends the engine: its thread finishes, and every later call through this transport fails but
  /// [recovery], which answers as it did before, and a second shut down of an engine that has
  /// ended, which succeeds and ends nothing, as the parent's own engine has both.
  Future<void> shutDown();
}
