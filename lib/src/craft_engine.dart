// The engine an app starts and calls: the Dart face of the bridge, and nothing of a widget.

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import 'craft_exception.dart';
import 'folders.dart';
import 'generated/bridge.g.dart';
import 'gpu_choice.dart';
import 'json_decoding.dart';
import 'json_values.dart';
import 'recovery.dart';

/// One engine of a Craft app, running natively, and the calls an app makes on it.
///
/// An app starts one with [start], naming the Craft app by its noun (`effects` for EffectCraft), and gets back an
/// object that stands for the engine the native side holds. Every call is a future of JSON values, and every
/// failure is a [CraftException]: nothing else is ever thrown by a call of the engine, unless the caller's own
/// second parse of an [mcpJson] reply throws it.
///
/// The native side holds the engine under a [handle], not this object, so an app that restarts its Dart code (a
/// hot restart) finds its engines again with [running] and keeps calling them. A Flutter engine's detach ends the
/// engines it started.
///
/// The calls are made on the engine's own thread and encoded off the platform thread, so a slow call never holds
/// the UI up or another engine's call back. A reply larger than [replyInlineLimit] bytes is decoded on another
/// isolate.
final class CraftEngine {
  CraftEngine._(this._bridge, this.noun, this.handle);

  /// Starts an engine of the Craft app called [noun], which that app's plugin registered natively, and answers it.
  ///
  /// The engine starts in [folders], or in the platform's own default folders when there are none, and asks for a
  /// GPU as [gpu] says.
  ///
  /// Starting the same noun again starts another engine: an app may run one engine for each document.
  ///
  /// Throws a [CraftException] for whatever refuses the start, among them an [InternalErrorException] whose
  /// message begins `unknown-noun` when no plugin registered [noun].
  static Future<CraftEngine> start(
    String noun, {
    Folders? folders,
    GpuChoice gpu = GpuChoice.preferred,
  }) => _shared.startEngine(noun, folders: folders, gpu: gpu);

  /// The engines this Flutter engine started that are still running, in the order they started, optionally only
  /// those of the Craft app called [noun].
  ///
  /// This is how Dart code that restarted gets its engines back.
  static Future<List<CraftEngine>> running({String? noun}) =>
      _shared.runningEngines(noun: noun);

  static final CraftBridge _shared = CraftBridge();

  /// The noun of the Craft app this engine belongs to.
  final String noun;

  /// The number the native side holds this engine under. It names the engine for as long as it runs, even across
  /// a restart of the Dart code, and is not used again afterwards.
  final int handle;

  final CraftBridge _bridge;

  /// Asks the engine for [method] with [params], which must be JSON, and answers its reply as a JSON value.
  ///
  /// Any method the engine has can be asked for: nothing here lists them. [params] are written by [encodeJson],
  /// the one writer of what crosses, so a whole number reaches the engine whole whether an `int` or a `double`
  /// holds it.
  ///
  /// Throws an [InvalidParamsException] naming where [params] holds something that is not JSON, and a
  /// [CraftException] for whatever the engine answers the call with. An engine that has been shut down answers an
  /// [InternalErrorException] whose message begins `not-started`.
  Future<Object?> request(String method, Map<String, Object?> params) async {
    // Checked and written before anything is sent: a refusal of the parameters never reaches the engine.
    final written = encodeJson(params);
    final reply = await _bridge._crossing(
      () => _bridge._api.request(handle, method, written),
    );
    return decodeJson(reply, runOffIsolate: _bridge.runOffIsolate);
  }

  /// Hands the engine one [line] of an MCP transport and answers the one line it replies with, or `null` for a
  /// line that needs no reply. The line crosses as the caller wrote it, and the reply is text, made on the UI
  /// isolate whatever its length: a caller that holds JSON asks [mcpJson], which writes the line as [encodeJson]
  /// does and holds a long reply to the decode rule.
  ///
  /// Throws a [CraftException] when the engine refuses the line.
  Future<String?> mcp(String line) async {
    final reply = await _bridge._crossing(
      () => _bridge._api.mcp(handle, Uint8List.fromList(utf8.encode(line))),
    );
    if (reply == null) {
      return null;
    }
    try {
      return utf8.decode(reply);
    } on FormatException catch (error) {
      final words =
          'the engine answered with text that is not UTF-8: '
          '${error.message}';
      throw InternalErrorException(words, message: words);
    }
  }

  /// Hands the engine one message of an MCP transport as JSON, and answers its reply decoded, or `null` for a
  /// message that needs no reply. It is [mcp] for a caller that holds JSON rather than text: [message] is the
  /// line, written by [encodeJson] under the name `message`, and the reply is the line the engine answers,
  /// read by [decodeJson] as a [JsonKind.mcpLine].
  ///
  /// [thenParse], when given, is the second parse of the reply: an MCP reply carries a tool's JSON as text
  /// inside its envelope, and whoever knows the envelope parses that text here, in the same place as the first
  /// parse. A reply of up to [mcpLineInlineLimit] bytes has both parses on the UI isolate, and a longer one has
  /// both in one `Isolate.run`, so [thenParse] captures only what an isolate may be sent. What it answers is what
  /// this answers.
  ///
  /// Throws an [InvalidParamsException] naming where [message] holds something that is not JSON, and a
  /// [CraftException] when the engine refuses the line or answers text that is not JSON: an
  /// [InternalErrorException] whose words say which parse it was, the line itself or, when [thenParse] throws a
  /// `FormatException`, the text inside it. Anything else [thenParse] throws is its own and is thrown as it is,
  /// so it answers an envelope of a shape it cannot read with a [CraftException] of its own.
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) async {
    final written = encodeJson(message, path: 'message');
    final reply = await _bridge._crossing(
      () => _bridge._api.mcp(handle, written),
    );
    if (reply == null) {
      return null;
    }
    return decodeJson(
      reply,
      kind: JsonKind.mcpLine,
      thenParse: thenParse,
      runOffIsolate: _bridge.runOffIsolate,
    );
  }

  /// What the engine's start did about the files an export left behind when the system killed the app.
  ///
  /// Throws a [CraftException] when the engine cannot answer.
  Future<Recovery> recovery() async {
    final report = await _bridge._crossing(() => _bridge._api.recovery(handle));
    RecoveryNote note(RecoveryNoteMessage message) =>
        RecoveryNote(path: message.path, reason: message.reason);
    return Recovery(
      removed: report.removed,
      untouched: report.untouched,
      refused: report.refused.map(note).toList(growable: false),
      failed: report.failed.map(note).toList(growable: false),
      journal: report.journal,
    );
  }

  /// Ends the engine: its thread finishes, and every later call on it is an [InternalErrorException] whose
  /// message begins `not-started`.
  ///
  /// Throws a [CraftException] when the engine could not be ended.
  Future<void> shutDown() =>
      _bridge._crossing(() => _bridge._api.shutDown(handle));

  @override
  String toString() => 'CraftEngine($noun, handle: $handle)';
}

/// The host side of the bridge: the one place the generated API is reached, and the one place a failure that
/// crossed it becomes a [CraftException].
///
/// An app never makes one: [CraftEngine]'s own calls go through the shared one. A test makes one over a binary
/// messenger of its own.
@visibleForTesting
final class CraftBridge {
  /// A bridge over [binaryMessenger], or the app's own when there is none, whose large replies go to
  /// [runOffIsolate].
  CraftBridge({
    BinaryMessenger? binaryMessenger,
    this.runOffIsolate = _defaultRunner,
  }) : _api = CraftBridgeApi(binaryMessenger: binaryMessenger);

  static Future<R> _defaultRunner<R>(R Function() computation) =>
      Isolate.run(computation);

  final CraftBridgeApi _api;

  /// Where a reply too large to decode in place goes.
  final OffIsolateRunner runOffIsolate;

  /// Starts an engine of [noun]; see [CraftEngine.start].
  Future<CraftEngine> startEngine(
    String noun, {
    Folders? folders,
    GpuChoice gpu = GpuChoice.preferred,
  }) async {
    final handle = await _crossing(
      () => _api.startEngine(
        noun,
        StartMessage(
          folders: folders == null ? null : _foldersMessage(folders),
          gpu: switch (gpu) {
            GpuChoice.preferred => GpuChoiceMessage.preferred,
            GpuChoice.cpuOnly => GpuChoiceMessage.cpuOnly,
          },
        ),
      ),
    );
    return CraftEngine._(this, noun, handle);
  }

  /// The engines still running; see [CraftEngine.running].
  Future<List<CraftEngine>> runningEngines({String? noun}) async {
    final engines = await _crossing(_api.runningEngines);
    return [
      for (final engine in engines)
        if (noun == null || engine.noun == noun)
          CraftEngine._(this, engine.noun, engine.handle),
    ];
  }

  /// Makes [call], and turns whatever it fails with into a [CraftException].
  ///
  /// A native failure reaches Dart as a platform exception of three parts, which [CraftException.fromReport]
  /// reads. A channel nobody answers, which is an app without the plugin or a Flutter engine that has detached,
  /// reaches it the same way: Pigeon's generated Dart reports it under the kind `channel-error`, naming the
  /// channel, and it is an [InternalErrorException] in those words.
  Future<T> _crossing<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (error) {
      throw CraftException.fromReport(
        kind: error.code,
        message: error.message,
        details: error.details,
      );
    }
  }
}

FoldersMessage _foldersMessage(Folders folders) => FoldersMessage(
  container: folders.container,
  bundle: folders.bundle,
  config: folders.config,
  cache: folders.cache,
  models: folders.models,
  staged: folders.staged,
  plugins: folders.plugins,
  fonts: folders.fonts,
);
