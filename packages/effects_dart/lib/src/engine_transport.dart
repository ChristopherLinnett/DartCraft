// The one seam between this package and whatever carries a request to the engine.

import 'package:dart_craft/dart_craft.dart';

/// How an `EffectsEngine` reaches the engine: it sends a method of the engine's method table with
/// its JSON parameters and gets the JSON reply, and it sends one line of the MCP transport and gets
/// the line the engine answers with.
///
/// `dart_craft`'s engine is adapted to this interface; an app's own tests, and a UI library built
/// on `effects_dart`, stand in a transport of their own to run an `EffectsEngine` with no engine.
///
/// Every failure is a [CraftException], thrown from the returned future and never any other
/// exception: the call that made the request hands it to its caller unchanged.
abstract interface class EngineTransport {
  /// Sends [method], such as `exec`, with [params], and answers the engine's JSON reply.
  ///
  /// [params] holds JSON and values that are [JsonRepresentable]; write it with
  /// `dart:convert`'s `jsonEncode`, which asks such a value to write itself. The reply is JSON as
  /// `dart:convert` reads it: `null`, a bool, a number, a string, a list or a map with string keys.
  Future<Object?> request(String method, Map<String, Object?> params);

  /// Sends one [line] of the MCP transport, and answers the one line the engine replies with, or
  /// `null` when the line needs no reply.
  Future<String?> mcp(String line);
}
