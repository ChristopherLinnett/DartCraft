// The engine's door: its start, the calls of the engine's method table that need only a way to
// send a method and read its reply, and its end. Each call names its method and its keys through the
// generated method table.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';

import 'core_transport.dart';
import 'engine_job.dart';
import 'engine_transport.dart';
import 'frame_request.dart';
import 'generated/engine_methods.dart';
import 'request_fields.dart';
import 'generated/item_reference.dart';
import 'preview_transport.dart';
import 'reply_shape.dart';
import 'run_step.dart';

/// An EffectCraft engine, as an app holds it: its start, the calls that send one request of the
/// engine's method table and answer its reply, and its end.
///
/// ```dart
/// final engine = await EffectsEngine.start();
/// await engine.exec('a.command', params: {'name': 'Title'});
/// await engine.shutDown();
/// ```
///
/// [start] answers an engine that runs natively. An app's own tests, and a UI library built on this
/// package, make one over a transport of their own instead, and run the same calls with no engine:
/// `EffectsEngine(transport)`.
///
/// Every value a call carries is checked to be JSON before anything is sent: a value that is not
/// is refused with an `InvalidParamsException` that names where it sits, and never reaches the
/// transport. An optional argument that is left out, or is `null`, is not sent; `jsonNull` is
/// sent as JSON `null`, wherever a call carries it. What the engine
/// refuses a call with, and what the transport fails with, reaches the caller as the
/// [CraftException] it is, always through the returned future. A reply of the wrong shape for its
/// call is an [InternalErrorException].
///
/// Times are seconds, as a `double`, because the engine reads a time as one and rounds it to its own
/// ticks: frame `n` of a composition is at `n / frameRate` seconds, the same seconds the engine
/// itself gives frame `n`. A `Duration` would not do: it counts whole microseconds, and the start of
/// one frame in three at 24, 23.976, 29.97 or 60 frames a second falls a fraction of a microsecond
/// after the nearest one, which the engine reads as the frame before.
final class EffectsEngine {
  /// An engine that sends its requests through the transport it is given.
  const EffectsEngine(this._transport);

  /// The key that names the composition a command acts in, which a call or a step whose typed
  /// parameters take no `comp` passes among its extra keys:
  /// `extra: {EffectsEngine.compositionKey: comp}`. One whose typed parameters take `comp` is given
  /// the composition there.
  ///
  /// The engine takes the key with every command, and its description of a command, which the
  /// typed parameters and the constants of `package:effects_dart/command_keys.dart` are generated
  /// from, names it for some alone. So it is the one key of a command the package writes by hand,
  /// here, once, and a stand-in engine reads it by this name.
  static const String compositionKey = 'comp';

  /// Starts an EffectCraft engine natively, and answers it.
  ///
  /// No document sees an engine started here, so this is the start of an app that keeps none of
  /// the document's state. An app that does starts a document, which starts its engine and hands
  /// it out: `EffectsDocument.start`. `EffectsDocument.running` finds every engine that runs, this
  /// one too, and the document it answers holds it from then on and ends it with its own end.
  ///
  /// The engine starts in [folders], or in the folders the platform gives the app when there are
  /// none, and asks for a GPU as [gpu] says, whose start it does not wait for: what the engine does
  /// until then is told in the docs of [GpuChoice.preferred]. It has its own thread and its own
  /// document, which it keeps in memory and nowhere on disk until a call writes one. The start
  /// checks that it can write where the folders point, and removes what an export the system stopped
  /// had written: [recovery] tells what it did, and the docs of `EffectsEngine.export` what it
  /// leaves.
  ///
  /// Starting again starts another engine, with a document of its own: an app may run one for each
  /// document. An engine runs until [shutDown], or until the Flutter engine that started it
  /// detaches, and a start after a shut down is a new engine, which holds nothing of the one before.
  ///
  /// Throws a [CraftException] for whatever refuses the start: an [IoException] that names the
  /// folder when one of [folders] cannot be made or written, and an [UnsupportedException] that
  /// names the platform when the app runs where this package registers no engine.
  static Future<EffectsEngine> start({
    Folders? folders,
    GpuChoice gpu = GpuChoice.preferred,
  }) async =>
      EffectsEngine(await CoreTransport.start(folders: folders, gpu: gpu));

  final EngineTransport _transport;

  /// Runs the command [command] with [params], as the engine's `exec` answers it, and returns its
  /// reply.
  ///
  /// ```dart
  /// await engine.exec('a.command', params: {'name': 'Title'});
  /// ```
  ///
  /// The reply is whatever JSON the command answers with.
  ///
  /// Throws a [CraftException] with whatever the engine refuses the command with.
  Future<Object?> exec(
    String command, {
    Map<String, Object?> params = const <String, Object?>{},
  }) async {
    checkJson(params, path: 'params');
    return _transport.request(
      EngineMethods.exec,
      RunStep(command, params: params).toJson(),
    );
  }

  /// Runs [steps] in order through the engine's `run`, and returns the list of what each step
  /// answered.
  ///
  /// The engine reads every step before the first runs, so a malformed step runs none of them. A
  /// step that fails stops the run there, and the steps before it keep what they did.
  ///
  /// Throws a [CraftException] naming the failing step, with what the engine answered it with.
  Future<List<Object?>> run(List<RunStep> steps) async {
    final List<Object?> envelopes = <Object?>[];
    for (int index = 0; index < steps.length; index++) {
      final RunStep step = steps[index];
      checkJson(step.params, path: 'steps[$index].params');
      envelopes.add(step.toJson());
    }
    final Object? reply = await _transport.request(
      EngineMethods.run,
      <String, Object?>{RunMethodKeys.steps: envelopes},
    );
    return _list(EngineMethods.run, reply);
  }

  /// Lists the properties of [layer] in [comp], the active composition when left out, as the
  /// engine's `props` answers.
  ///
  /// [flat] asks for the leaf properties rather than the tree, [time] reads them at that time in
  /// seconds rather than the current one, and [depth] bounds how deep the tree goes.
  ///
  /// Throws a [CraftException] when the engine refuses the request.
  Future<Map<String, Object?>> props({
    required ItemReference layer,
    ItemReference? comp,
    bool? flat,
    double? time,
    int? depth,
  }) => _askForObject(EngineMethods.props, <String, Object?>{
    PropsMethodKeys.comp: comp,
    PropsMethodKeys.layer: layer,
    PropsMethodKeys.flat: flat,
    PropsMethodKeys.time: time,
    PropsMethodKeys.depth: depth,
  });

  /// Reads the property [path] of [layer] in [comp], the active composition when left out, at
  /// [time] in seconds when one is given, as the engine's `get` answers: the property as a whole,
  /// its value under `value`.
  ///
  /// Throws a [CraftException] when there is no such property.
  Future<Map<String, Object?>> get({
    required String path,
    required ItemReference layer,
    ItemReference? comp,
    double? time,
  }) => _askForObject(EngineMethods.get_, <String, Object?>{
    GetMethodKeys.comp: comp,
    GetMethodKeys.layer: layer,
    GetMethodKeys.path: path,
    GetMethodKeys.time: time,
  });

  /// Sets the property [path] of [layer] in [comp], the active composition when left out, to
  /// [value], to the [expression] that drives it, or to both, as the engine's `set` answers: the
  /// property as the engine reads it now, its new value under `value`.
  ///
  /// [time] in seconds writes a keyframe there. A [value] of `null` is a value left out, which the
  /// engine reads the same; `jsonNull` sends `null`.
  ///
  /// Throws a [CraftException] when the engine cannot make the change.
  Future<Map<String, Object?>> set({
    required String path,
    required ItemReference layer,
    ItemReference? comp,
    Object? value,
    String? expression,
    double? time,
  }) => _askForObject(EngineMethods.set_, <String, Object?>{
    SetMethodKeys.comp: comp,
    SetMethodKeys.layer: layer,
    SetMethodKeys.path: path,
    SetMethodKeys.value: value,
    SetMethodKeys.expression: expression,
    SetMethodKeys.time: time,
  });

  /// Times the render of [comp], the active composition when left out, as the engine's `timings`
  /// answers.
  ///
  /// [time] in seconds picks the frame, [scale] the size, [runs] how many passes, and [play] how
  /// many consecutive frames from [time] on to time as well. [gpu] also times the paths that ask
  /// the GPU. The engine takes [runs] and [play] as whole numbers from 1 to 1000.
  ///
  /// Throws a [CraftException] when the engine cannot time the composition.
  Future<Map<String, Object?>> timings({
    ItemReference? comp,
    double? time,
    double? scale,
    int? runs,
    int? play,
    bool? gpu,
  }) => _askForObject(EngineMethods.timings, <String, Object?>{
    TimingsMethodKeys.comp: comp,
    TimingsMethodKeys.time: time,
    TimingsMethodKeys.scale: scale,
    TimingsMethodKeys.runs: runs,
    TimingsMethodKeys.play: play,
    TimingsMethodKeys.gpu: gpu,
  });

  /// Replays the repro [script], the text of one step per line, through the engine's `replay` and
  /// returns its report.
  ///
  /// The engine checks each step as the replay reaches it. One it refuses, or that fails, is no
  /// failure of the call: the report says so, its `ok` false, unless the script allows the step its
  /// error, and its first failure named, and the steps before it have run and stay. [keepGoing]
  /// runs the whole script even when a step fails.
  ///
  /// Throws a [CraftException] when the engine refuses the script before running any of it.
  Future<Map<String, Object?>> replay(String script, {bool? keepGoing}) =>
      _askForObject(EngineMethods.replay, <String, Object?>{
        ReplayMethodKeys.script: script,
        ReplayMethodKeys.keepGoing: keepGoing,
      });

  /// Renders one frame of [comp], the active composition when left out, and answers its pixels as
  /// data: rows of four-byte pixels, blue, green, red and alpha, each colour already multiplied by
  /// its alpha, as [FrameData] says, and the cost and the lifetime of its memory with it. An app
  /// that only draws the frame asks for [frameImage], which holds less and lets go at once.
  ///
  /// ```dart
  /// final FrameData frame = await engine.frameBytes(comp: card.comp, time: 1.5, maxSide: 540);
  /// ```
  ///
  /// The frame is at [time] in seconds, or at [frame], a frame number the composition's frame rate
  /// turns into seconds, and at the active composition's current time with neither. Its size is the
  /// composition's, bounded by [maxSide], the pixels across its longest side, or by [scale], a
  /// fraction of it: the engine renders full size with neither. With [transparent] the frame keeps
  /// the composition's own alpha instead of being composited over its background colour. The
  /// engine checks every key, and reads a request that names both of a pair as it words it.
  ///
  /// A frame changes nothing in the engine's document, so a document that holds the engine does
  /// not read again after one. It waits its turn behind a running export, as every call does.
  ///
  /// Throws a [CraftException] for whatever the engine refuses the frame with.
  Future<FrameData> frameBytes({
    ItemReference? comp,
    double? time,
    int? frame,
    int? maxSide,
    double? scale,
    bool? transparent,
  }) => _frameIn(
    FrameLayout.bgra8Premultiplied,
    comp: comp,
    time: time,
    frame: frame,
    maxSide: maxSide,
    scale: scale,
    transparent: transparent,
  );

  /// Renders one frame of [comp] as [frameBytes] does, and answers its pixels straight: rows of
  /// four-byte pixels, red, green, blue and alpha, the colours not multiplied by the alpha, so a
  /// pixel that is half transparent keeps the colour the composition gave it. The engine's core
  /// writes the layout, and no byte of it is changed on the way to the app. The arguments are
  /// those of [frameBytes], and so is the memory's lifetime.
  ///
  /// Throws a [CraftException] for whatever the engine refuses the frame with.
  Future<FrameData> frameRgba({
    ItemReference? comp,
    double? time,
    int? frame,
    int? maxSide,
    double? scale,
    bool? transparent,
  }) => _frameIn(
    FrameLayout.rgba8Straight,
    comp: comp,
    time: time,
    frame: frame,
    maxSide: maxSide,
    scale: scale,
    transparent: transparent,
  );

  /// Renders one frame of [comp] as [frameBytes] does, and answers the bytes of the PNG file the
  /// engine encodes of it, to write to a file or to share. The arguments are those of
  /// [frameBytes], and so is the memory's lifetime. An app that wants the picture's size with the
  /// file asks [EffectsEngine.frame] for [FrameLayout.png].
  ///
  /// Throws a [CraftException] for whatever the engine refuses the frame with.
  Future<Uint8List> framePng({
    ItemReference? comp,
    double? time,
    int? frame,
    int? maxSide,
    double? scale,
    bool? transparent,
  }) async => (await _frameIn(
    FrameLayout.png,
    comp: comp,
    time: time,
    frame: frame,
    maxSide: maxSide,
    scale: scale,
    transparent: transparent,
  )).bytes;

  /// Renders one frame of [comp] as [frameBytes] does, and answers it as an image Flutter draws on a
  /// canvas or in a `RawImage`, with the arguments of [frameBytes].
  ///
  /// The app disposes the image when it is done with it, which gives its memory back at once. An
  /// image is read back (`toByteData`) only after it has been drawn once; an app that wants the
  /// pixels asks for [frameBytes].
  ///
  /// Throws a [CraftException] for whatever the engine refuses the frame with, and for a frame that
  /// cannot be decoded.
  Future<ui.Image> frameImage({
    ItemReference? comp,
    double? time,
    int? frame,
    int? maxSide,
    double? scale,
    bool? transparent,
  }) async => _transport.frameImage(
    frameRequest(
      comp: comp,
      time: time,
      frame: frame,
      maxSide: maxSide,
      scale: scale,
      transparent: transparent,
    ),
  );

  /// Renders the frame the engine's `frame` method is asked for with [params], and answers its
  /// bytes in [format], with the picture's size.
  ///
  /// This is the generic door for a frame that the typed calls do not name, as [request] is for a
  /// method and [job] for a job: an app prefers [frameBytes], [frameRgba] or [framePng] where the
  /// six arguments they take say what it wants, and a binding that carries a frame's parameters as
  /// JSON sends them here. The engine checks every key. What [format] lays out is [FrameLayout]'s to
  /// say, and the memory's lifetime is [FrameData]'s.
  ///
  /// A template's frame is asked for here, with its `template`, its `values` and the `frame` that
  /// holds its time. It changes the document, as `engine.templates.open` does: the engine makes the
  /// template's instance in the project, renders it and leaves it there, so each such call adds its
  /// compositions and its undo steps, and the instance's composition becomes the active one. An app
  /// that asks for several frames of a template opens it once and asks for frames of its `comp`.
  ///
  /// A document that holds the engine reads again after a frame asked for with any key but the six
  /// [frameBytes] sends, answered or refused, and after no other.
  ///
  /// Throws an [InvalidParamsException] that names where [params] holds something that is not
  /// JSON, before anything is sent, and a [CraftException] for whatever the engine refuses the
  /// frame with.
  Future<FrameData> frame(
    Map<String, Object?> params,
    FrameLayout format,
  ) async {
    checkJson(params, path: 'params');
    return _transport.frame(params, format);
  }

  /// Sends the frame request the six arguments make, each checked to be JSON under its own key,
  /// asking for [layout]: the one place a typed frame call sends from, whichever form it is.
  Future<FrameData> _frameIn(
    FrameLayout layout, {
    required ItemReference? comp,
    required double? time,
    required int? frame,
    required int? maxSide,
    required double? scale,
    required bool? transparent,
  }) async => _transport.frame(
    frameRequest(
      comp: comp,
      time: time,
      frame: frame,
      maxSide: maxSide,
      scale: scale,
      transparent: transparent,
    ),
    layout,
  );

  /// Sends [method] of the engine's method table with [params], and answers its reply as the
  /// engine wrote it.
  ///
  /// This is the generic door for a method that answers at once and that no call of this package
  /// names, as [job] is for one that reports progress: an app prefers the typed call of the method
  /// where there is one, such as `engine.templates.open`, and a binding that carries a method's
  /// name and its parameters as JSON sends it here. The engine checks every key.
  ///
  /// Throws an [InvalidParamsException] that names where [params] holds something that is not
  /// JSON, before anything is sent, and a [CraftException] with whatever the engine refuses the
  /// method with. A method the table does not have is refused as the engine words it.
  Future<Object?> request(
    String method, [
    Map<String, Object?> params = const <String, Object?>{},
  ]) async {
    checkJson(params, path: 'params');
    return _transport.request(method, params);
  }

  /// Starts [method] of the engine's method table with [params] as a job, and answers the job once
  /// it is under way, as [ExportCalls.export] does for its own method.
  ///
  /// This is the generic door for a method that reports progress, as [request] is for one that
  /// answers at once: an app prefers the typed call, such as `engine.templates.render`. The engine
  /// checks every key, and what it refuses the method with is the failure of the job's
  /// [EngineJob.result].
  ///
  /// [systemHeld] says that the app already runs under a task of the system that holds it for the
  /// job, such as iOS's continued processing task, so that the job goes on once the app has left the
  /// foreground. Every call that starts a job takes it, and the docs of `CraftJob.systemHeld` say
  /// what it changes, and that it changes nothing on Android. The two words an app may say later,
  /// that such a task holds the job from there on and that none does any longer, are the job's own:
  /// [EngineJob.systemHeld] and [EngineJob.systemHeldNoLonger].
  ///
  /// Throws an [InvalidParamsException] that names where [params] holds something that is not
  /// JSON, before anything is started.
  Future<EngineJob> job(
    String method,
    Map<String, Object?> params, {
    bool systemHeld = false,
  }) async {
    checkJson(params, path: 'params');
    return _transport.startJob(method, params, systemHeld: systemHeld);
  }

  /// Passes one [line] of the MCP transport to the engine, and returns the line it answers with,
  /// or `null` for a line that needs no reply.
  ///
  /// Throws a [CraftException] when the engine refuses the line outright.
  Future<String?> mcp(String line) async => _transport.mcp(line);

  /// Passes one [message] of the MCP transport to the engine as JSON, and returns its reply
  /// decoded, or `null` for a message that needs no reply. It is [mcp] for a caller that holds JSON
  /// rather than text.
  ///
  /// [thenParse], when given, is the second parse of the reply, of the JSON a tool answers as text
  /// inside the reply's envelope. It runs in the same place as the first parse, which for a long
  /// reply is another isolate, so it captures only what an isolate may be sent, and what it answers
  /// is what this returns.
  ///
  /// Throws a [CraftException] when the engine refuses the message, or answers text that is not
  /// JSON. Anything [thenParse] throws that is no `FormatException` is thrown as it is.
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) async {
    checkJson(message, path: 'message');
    return _transport.mcpJson(message, thenParse: thenParse);
  }

  /// A preview of this engine, asking [pixelSize] physical pixels: the controller `dart_craft` answers, whose handle
  /// holds the texture an app shows with Flutter's own `Texture` widget. [CompositionPreviews] draws a composition
  /// into it. A preview calls no command, so it adds nothing to the document's history and leaves its state as it
  /// was. Throws an [UnsupportedException] for an engine of a transport that carries requests only.
  Future<PreviewController> startPreview({required ui.Size pixelSize}) async =>
      previewingOf(_transport).startPreview(pixelSize: pixelSize);

  /// What the engine's start did about the files an export left behind when the system killed the
  /// app: what it deleted, what it left as it was, and what it could not delete. The start has
  /// done all of it by the time the engine is in hand, so this only tells it back — and it tells
  /// it back after [shutDown] too, answering then exactly what it answered before, as the parent's
  /// own engine does, for as long as the native side keeps the report ([CraftEngine]'s note on
  /// the end says how long).
  ///
  /// Throws a [CraftException] when the engine cannot answer, and an [InternalErrorException]
  /// whose message begins `not-started` for an engine whose report the native side keeps no
  /// longer.
  Future<Recovery> recovery() async => _transport.recovery();

  /// Ends the engine: its thread finishes and its document is gone. Every later call on it fails
  /// with an [InternalErrorException] whose message begins `not-started` but two, which the
  /// parent's own engine answers after its end: [recovery], which answers what it answered before,
  /// and a second [shutDown], which succeeds once the engine has stopped and ends nothing. The
  /// native side remembers that much of the engines it ended last, as [CraftEngine] says, and
  /// refuses the two as `not-started` too for one it has forgotten.
  ///
  /// Throws a [CraftException] when the engine did not end cleanly: it has ended all the same, and
  /// a later shut down succeeds.
  Future<void> shutDown() async => _transport.shutDown();

  /// Sends [method] with the entries of [fields] that hold a value, each checked to be JSON
  /// under its own key, so a refusal names the argument to fix, and answers its reply as the JSON
  /// object every such method replies with.
  Future<Map<String, Object?>> _askForObject(
    String method,
    Map<String, Object?> fields,
  ) async =>
      _object(method, await _transport.request(method, requestFields(fields)));
}

/// [reply] of [method] as a JSON object, or an [InternalErrorException] naming what came instead.
Map<String, Object?> _object(String method, Object? reply) =>
    asJsonObject(reply) ?? (throw answeredBadly(method, reply, 'an object'));

/// [reply] of [method] as a JSON list, or an [InternalErrorException] naming what came instead.
List<Object?> _list(String method, Object? reply) => reply is List<Object?>
    ? reply
    : throw answeredBadly(method, reply, 'a list');
