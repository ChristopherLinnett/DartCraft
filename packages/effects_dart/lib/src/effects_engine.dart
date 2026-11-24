// The engine's door: its start, the calls of the engine's method table that need only a way to
// send a method and read its reply, and its end.

import 'package:dart_craft/dart_craft.dart';

import 'core_transport.dart';
import 'engine_job.dart';
import 'engine_methods.dart';
import 'engine_transport.dart';
import 'item_reference.dart';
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

  /// Starts an EffectCraft engine natively, and answers it.
  ///
  /// No document sees an engine started here, so this is the start of an app that keeps none of
  /// the document's state. An app that does starts a document, which starts its engine and hands
  /// it out: `EffectsDocument.start`. `EffectsDocument.running` finds every engine that runs, this
  /// one too, and the document it answers holds it from then on and ends it with its own end.
  ///
  /// The engine starts in [folders], or in the folders the platform gives the app when there are
  /// none, and asks for a GPU as [gpu] says. It has its own thread and its own document, which it
  /// keeps in memory and nowhere on disk until a call writes one. The start checks that it can
  /// write where the folders point, and removes what an export the system stopped left behind:
  /// [recovery] tells what it did.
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
      <String, Object?>{'steps': envelopes},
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
    'comp': comp,
    'layer': layer,
    'flat': flat,
    'time': time,
    'depth': depth,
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
  }) => _askForObject(EngineMethods.get, <String, Object?>{
    'comp': comp,
    'layer': layer,
    'path': path,
    'time': time,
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
  }) => _askForObject(EngineMethods.set, <String, Object?>{
    'comp': comp,
    'layer': layer,
    'path': path,
    'value': value,
    'expression': expression,
    'time': time,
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
    'comp': comp,
    'time': time,
    'scale': scale,
    'runs': runs,
    'play': play,
    'gpu': gpu,
  });

  /// Replays the repro [script], the text of one step per line, through the engine's `replay` and
  /// returns its report.
  ///
  /// A step that fails is no failure of the call: the report says so, its `ok` false and its first
  /// failure named. [keepGoing] runs the whole script even when a step fails.
  ///
  /// Throws a [CraftException] when the engine refuses the script before running any of it.
  Future<Map<String, Object?>> replay(String script, {bool? keepGoing}) =>
      _askForObject(EngineMethods.replay, <String, Object?>{
        'script': script,
        'keepGoing': keepGoing,
      });

  /// Starts an export of the render request [request] as a job, and answers the job once it is
  /// under way: [EngineJob.progress] reports how far it has got, [EngineJob.result] is the engine's
  /// answer or the failure it ended with, and [EngineJob.cancel] stops it, which fails the result
  /// with a [CancelledException].
  ///
  /// [request] is the engine's render request: which composition, which format, where the files go.
  /// The engine writes only inside the folders it was started in, so an output elsewhere fails the
  /// job's result, in the engine's words. It renders one export at a time: of two started
  /// together it takes either first, and the other reports nothing until it begins. The job's
  /// answer overtakes the reports sent just before it, so the last report heard need not count
  /// every frame done. The export makes an undo step, a cancelled one too.
  ///
  /// An engine of a document's holds the export in the document's `jobs` slice from now to its
  /// end, and the document reads again when it ends.
  ///
  /// Throws an [InvalidParamsException] that names where [request] holds something that is not
  /// JSON, before anything is started. What the engine refuses the export with is the failure of
  /// the job's result.
  Future<EngineJob> export(Map<String, Object?> request) async {
    checkJson(request, path: 'request');
    return _transport.startJob(EngineMethods.export, request);
  }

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
  /// it is under way, as [export] does for its own method.
  ///
  /// This is the generic door for a method that reports progress, as [request] is for one that
  /// answers at once: an app prefers the typed call, such as `engine.templates.render`. The engine
  /// checks every key, and what it refuses the method with is the failure of the job's
  /// [EngineJob.result].
  ///
  /// Throws an [InvalidParamsException] that names where [params] holds something that is not
  /// JSON, before anything is started.
  Future<EngineJob> job(
    String method, [
    Map<String, Object?> params = const <String, Object?>{},
  ]) async {
    checkJson(params, path: 'params');
    return _transport.startJob(method, params);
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

  /// What the engine's start did about the files an export left behind when the system killed the
  /// app: what it deleted, what it left as it was, and what it could not delete. The start has
  /// done all of it by the time the engine is in hand, so this only tells it back — and it tells
  /// it back after [shutDown] too, answering then exactly what it answered before, as the parent's
  /// own engine does, for as long as the native side remembers the engine ([CraftEngine]'s note
  /// on the end says how long).
  ///
  /// Throws a [CraftException] when the engine cannot answer, and an [InternalErrorException]
  /// whose message begins `not-started` for an engine the native side no longer remembers.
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
  ) async {
    final Map<String, Object?> params = <String, Object?>{
      for (final MapEntry<String, Object?> field in fields.entries)
        if (field.value != null) field.key: field.value,
    };
    for (final MapEntry<String, Object?> field in params.entries) {
      checkJson(field.value, path: field.key);
    }
    return _object(method, await _transport.request(method, params));
  }
}

/// [reply] of [method] as a JSON object, or an [InternalErrorException] naming what came instead.
Map<String, Object?> _object(String method, Object? reply) =>
    asJsonObject(reply) ?? (throw answeredBadly(method, reply, 'an object'));

/// [reply] of [method] as a JSON list, or an [InternalErrorException] naming what came instead.
List<Object?> _list(String method, Object? reply) => reply is List<Object?>
    ? reply
    : throw answeredBadly(method, reply, 'a list');
