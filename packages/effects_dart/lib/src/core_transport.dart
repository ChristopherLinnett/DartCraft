// The transport of an engine that runs natively: `dart_craft`'s engine, as this package's seam. It
// lives in a library the package does not export, so an app never makes one: the start of an
// engine and the start of a document do.

import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';

import 'engine_job.dart';
import 'engine_platforms.dart';
import 'engine_transport.dart';
import 'preview_transport.dart';
import 'task_telling_transport.dart';

/// The engine `dart_craft` holds natively, as the transport an `EffectsEngine` sends through.
///
/// Every member hands its call to the member of [CraftEngine] that carries it, and adds nothing: the
/// one writer of the JSON that crosses, the decode rule of a reply and of an MCP line, and the
/// typed failure of everything the native side refuses are the core's, and are not written again
/// here.
final class CoreTransport
    implements EngineTransport, PreviewingTransport, TaskTellingTransport {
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

  /// The transports of the EffectCraft engines this Flutter engine started that still run, in the
  /// order they started: a restart of the Dart code ends none of them.
  ///
  /// Throws a [CraftException] when they cannot be listed, an [UnsupportedException] that names
  /// the platform among them, where the package registers no engine.
  static Future<List<CoreTransport>> running() async {
    requireEnginePlatform();
    return <CoreTransport>[
      for (final CraftEngine engine in await CraftEngine.running(
        noun: effectsNoun,
      ))
        CoreTransport(engine),
    ];
  }

  final CraftEngine _engine;

  /// The number the native side holds this engine under. It names the engine for as long as it
  /// runs, across a restart of the Dart code included, and is used again by no engine of the
  /// process afterwards: so it is what a found engine and its document are known by.
  int get handle => _engine.handle;

  /// The jobs of this engine whose results this Dart has not been given, in the order they
  /// started: those still running, and those that ended while no Dart code was there to hear them.
  ///
  /// Throws a [CraftException] when the native side cannot answer.
  Future<List<EngineJob>> jobs() async => <EngineJob>[
    for (final CraftJob job in await _engine.jobs()) _CoreJob(job),
  ];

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
    Map<String, Object?> params, {
    bool systemHeld = false,
  }) async =>
      _CoreJob(await _engine.startJob(method, params, systemHeld: systemHeld));

  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      _engine.frame(params, layout);

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      _engine.frameImage(params);

  @override
  Future<PreviewController> startPreview({required ui.Size pixelSize}) =>
      PreviewController.create(_engine, pixelSize: pixelSize);

  @override
  Stream<TaskEvent> get tasks => _engine.tasks;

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

  @override
  Future<void> systemHeld() => _job.systemHeld();

  @override
  Future<void> systemHeldNoLonger() => _job.systemHeldNoLonger();
}
