// The transport of an engine that runs natively: `dart_craft`'s engine, as this package's seam. It
// lives in a library the package does not export, so an app never makes one: the start of an
// engine and the start of a document do.

import 'package:dart_craft/dart_craft.dart';

import 'engine_job.dart';
import 'engine_platforms.dart';
import 'engine_transport.dart';

/// The engine `dart_craft` holds natively, as the transport an `EffectsEngine` sends through.
///
/// Every member hands its call to the member of [CraftEngine] that carries it, and adds nothing: the
/// one writer of the JSON that crosses, the decode rule of a reply and of an MCP line, and the
/// typed failure of everything the native side refuses are the core's, and are not written again
/// here.
final class CoreTransport implements EngineTransport {
  /// The transport of [_engine], an engine the core started.
  const CoreTransport(this._engine);

  /// Starts an EffectCraft engine natively, in [folders] or in the platform's own when there are
  /// none, asking for a GPU as [gpu] says, and answers its transport. It is the one start of this
  /// package: an engine's and a document's are both this one.
  ///
  /// Throws a [CraftException] for whatever refuses the start, an [UnsupportedException] that
  /// names the platform among them, where the package registers no engine.
  static Future<CoreTransport> start({
    Folders? folders,
    GpuChoice gpu = GpuChoice.preferred,
  }) async {
    requireEnginePlatform();
    return CoreTransport(
      await CraftEngine.start(effectsNoun, folders: folders, gpu: gpu),
    );
  }

  final CraftEngine _engine;

  @override
  Future<Object?> request(String method, Map<String, Object?> params) =>
      _engine.request(method, params);

  @override
  Future<String?> mcp(String line) => _engine.mcp(line);

  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) => _engine.mcpJson(message, thenParse: thenParse);

  @override
  Future<EngineJob> startJob(
    String method,
    Map<String, Object?> params,
  ) async => _CoreJob(await _engine.startJob(method, params));

  @override
  Future<Recovery> recovery() => _engine.recovery();

  @override
  Future<void> shutDown() => _engine.shutDown();
}

/// The core's job as this package's own seam: every member is the job's.
final class _CoreJob implements EngineJob {
  const _CoreJob(this._job);

  final CraftJob _job;

  @override
  int get id => _job.id;

  @override
  String get method => _job.method;

  @override
  Stream<Progress> get progress => _job.progress;

  @override
  Future<Object?> get result => _job.result;

  @override
  Future<void> cancel() => _job.cancel();
}
