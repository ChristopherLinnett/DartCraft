// The engine's door: the calls of the engine's method table that need only a way to send a
// method and read its reply.

import 'package:dart_craft/dart_craft.dart';

import 'engine_transport.dart';
import 'item_reference.dart';
import 'run_step.dart';

/// An EffectCraft engine, as an app holds it: the calls that send one request of the engine's
/// method table and answer its reply.
///
/// ```dart
/// final engine = EffectsEngine(transport);
/// await engine.exec('a.command', params: {'name': 'Title'});
/// ```
///
/// Every value a call carries is checked to be JSON before anything is sent: a value that is not
/// is refused with an `InvalidParamsException` that names where it sits, and never reaches the
/// transport. An optional argument that is left out, or is `null`, is not sent. What the engine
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
    return _transport.request('exec', _execEnvelope(command, params));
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
      envelopes.add(_execEnvelope(step.command, step.params));
    }
    final Object? reply = await _transport.request('run', <String, Object?>{
      'steps': envelopes,
    });
    return _list('run', reply);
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
  }) async => _object(
    'props',
    await _ask('props', <String, Object?>{
      'comp': comp,
      'layer': layer,
      'flat': flat,
      'time': time,
      'depth': depth,
    }),
  );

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
  }) async => _object(
    'get',
    await _ask('get', <String, Object?>{
      'comp': comp,
      'layer': layer,
      'path': path,
      'time': time,
    }),
  );

  /// Sets the property [path] of [layer] in [comp], the active composition when left out, to
  /// [value], to the [expression] that drives it, or to both, as the engine's `set` answers: the
  /// property as the engine reads it now, its new value under `value`.
  ///
  /// [time] in seconds writes a keyframe there. A [value] of `null` is a value left out, which the
  /// engine reads the same.
  ///
  /// Throws a [CraftException] when the engine cannot make the change.
  Future<Map<String, Object?>> set({
    required String path,
    required ItemReference layer,
    ItemReference? comp,
    Object? value,
    String? expression,
    double? time,
  }) async => _object(
    'set',
    await _ask('set', <String, Object?>{
      'comp': comp,
      'layer': layer,
      'path': path,
      'value': value,
      'expression': expression,
      'time': time,
    }),
  );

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
  }) async => _object(
    'timings',
    await _ask('timings', <String, Object?>{
      'comp': comp,
      'time': time,
      'scale': scale,
      'runs': runs,
      'play': play,
      'gpu': gpu,
    }),
  );

  /// Replays the repro [script], the text of one step per line, through the engine's `replay` and
  /// returns its report.
  ///
  /// A step that fails is no failure of the call: the report says so, its `ok` false and its first
  /// failure named. [keepGoing] runs the whole script even when a step fails.
  ///
  /// Throws a [CraftException] when the engine refuses the script before running any of it.
  Future<Map<String, Object?>> replay(String script, {bool? keepGoing}) async =>
      _object(
        'replay',
        await _ask('replay', <String, Object?>{
          'script': script,
          'keepGoing': keepGoing,
        }),
      );

  /// Passes one [line] of the MCP transport to the engine, and returns the line it answers with,
  /// or `null` for a line that needs no reply.
  ///
  /// Throws a [CraftException] when the engine refuses the line outright.
  Future<String?> mcp(String line) async => _transport.mcp(line);

  /// Sends [method] with the entries of [fields] that hold a value, each checked to be JSON
  /// under its own key, so a refusal names the argument to fix.
  Future<Object?> _ask(String method, Map<String, Object?> fields) {
    final Map<String, Object?> params = <String, Object?>{
      for (final MapEntry<String, Object?> field in fields.entries)
        if (field.value != null) field.key: field.value,
    };
    for (final MapEntry<String, Object?> field in params.entries) {
      checkJson(field.value, path: field.key);
    }
    return _transport.request(method, params);
  }
}

/// The engine's `exec` envelope, the command's id and its parameters, written the one way for
/// `exec` and for each step of `run`.
Map<String, Object?> _execEnvelope(
  String command,
  Map<String, Object?> params,
) => <String, Object?>{'command': command, 'params': params};

/// [reply] of [method] as a JSON object, or an [InternalErrorException] naming what came instead.
///
/// A JSON object is a map whose keys are all text, whatever its type arguments, as `checkJson`
/// reads one.
Map<String, Object?> _object(String method, Object? reply) => switch (reply) {
  final Map<String, Object?> object => object,
  final Map<Object?, Object?> map when _keyedByText(map) =>
    Map<String, Object?>.from(map),
  _ => throw _answeredBadly(method, reply, 'an object'),
};

/// Whether every key of [map] is text, which makes it a JSON object.
bool _keyedByText(Map<Object?, Object?> map) =>
    map.keys.every((Object? key) => key is String);

/// [reply] of [method] as a JSON list, or an [InternalErrorException] naming what came instead.
List<Object?> _list(String method, Object? reply) => reply is List<Object?>
    ? reply
    : throw _answeredBadly(method, reply, 'a list');

/// The failure of a [method] whose [reply] is not [expected]: found by this package rather than
/// answered by the engine, so its words are its own, as the core's own internal failure reads.
InternalErrorException _answeredBadly(
  String method,
  Object? reply,
  String expected,
) {
  final String words =
      '`$method`: the engine replied with ${_describe(reply)} where $expected was expected';
  return InternalErrorException(words, message: words);
}

/// What kind of JSON [value] is, as a phrase for a sentence.
String _describe(Object? value) => switch (value) {
  null => 'null',
  bool() => 'a bool',
  num() => 'a number',
  String() => 'text',
  List<Object?>() => 'a list',
  final Map<Object?, Object?> map when _keyedByText(map) => 'an object',
  Map<Object?, Object?>() => 'an object whose keys are not all text',
  _ => 'a value of type ${value.runtimeType}',
};
