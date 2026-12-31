// How a test asks a real engine, or a stand-in for one, what it holds, and how it shows that a
// question changed nothing. The gate's tests over a stand-in (`test/state/`) and the integration
// tests over a real engine share it, so that what is shown of one is the same as what is shown of
// the other.

import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/reply_value.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

/// What the tool [tool] answers when called with [arguments] over [send], one line of an engine's
/// MCP transport, as the JSON it wrote: the text inside the envelope of the transport, parsed. This
/// asks by the same tools the document's round does. A test that wants an answer the round did not
/// give asks for it by a command or a method of the engine instead, and one that must not be
/// followed by a round sends it past the document's door.
Future<Object?> askTool(
  Future<String?> Function(String line) send,
  String tool, [
  Map<String, Object?> arguments = const <String, Object?>{},
]) async {
  final String line = await _call(send, tool, arguments);
  if (jsonDecode(line) case {
    'result': {'content': [{'text': final String text}, ...]},
  }) {
    return jsonDecode(text);
  }
  throw TestFailure(
    'the engine did not answer the tool $tool with a text: $line',
  );
}

/// What the engine answers [read] over [send], as the read's own parser reads it: the question a
/// round asks, asked by a test that wants the answer and not the words the engine gives it in.
Future<R> askRead<R extends Object>(
  Future<String?> Function(String line) send,
  DocumentRead<R> read,
) async => read.parse(
  ReplyValue(read.tool, await askTool(send, read.tool, read.arguments)),
);

/// The words the engine refuses the tool [tool] with when it is called with [arguments] over
/// [send]: the text inside the envelope of the transport, which says it is an error. A tool that
/// answers fails the test.
Future<String> wordsRefusing(
  Future<String?> Function(String line) send,
  String tool,
  Map<String, Object?> arguments,
) async {
  final String line = await _call(send, tool, arguments);
  if (jsonDecode(line) case {
    'result': {'isError': true, 'content': [{'text': final String words}, ...]},
  }) {
    return words;
  }
  throw TestFailure('the engine did not refuse the tool $tool: $line');
}

Future<String> _call(
  Future<String?> Function(String line) send,
  String tool,
  Map<String, Object?> arguments,
) async => (await answered<String?>(
  send(
    jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'tools/call',
      'params': <String, Object?>{'name': tool, 'arguments': arguments},
    }),
  ),
  'the engine\'s answer to the tool $tool',
))!;

/// What the engine's `info` says under `gpu` while its GPU is starting, in the parent's words, which
/// nothing the bindings are generated from holds.
const String gpuStarting =
    'the GPU is starting; renders run on the CPU until it is ready';

/// What [engine] answers `info` with.
Future<Object?> infoOf(EffectsEngine engine) =>
    answered(engine.request(EngineMethods.info), 'the engine\'s info');

/// Whether [info], as [infoOf] answers it, says that the engine's GPU is still starting.
bool saysTheGpuIsStarting(Object? info) => switch (info) {
  {'gpu': gpuStarting} => true,
  _ => false,
};

/// What [engine] answers `info` with once that no longer says that its GPU is starting, asked again
/// until then: it names the adapter by then, or why the engine renders on the CPU. An engine answers
/// before its GPU has started, so whoever needs what it draws drawn on the GPU waits here first. The
/// bound is far longer than a start takes a phone, and one that comes to it fails with the words.
Future<Object?> infoOnceTheGpuStarted(
  EffectsEngine engine, {
  Duration within = const Duration(seconds: 60),
}) async {
  Object? info;
  await waitUntil(
    () async => !saysTheGpuIsStarting(info = await infoOf(engine)),
    'the start of the engine\'s GPU',
    standsAt: () => gpuStarting,
    within: within,
  );
  return info;
}

/// Runs each of [reads] in turn, and fails, naming the read, when it left the history or the
/// state as [history] and [state] answer them before any ran.
///
/// The answers are compared as values with `equals`, which compares numbers as numbers: a whole
/// number and the same number written with a decimal point are one, as the engine writes a whole
/// number either way.
Future<void> expectReadsChangeNothing({
  required Map<String, Future<void> Function()> reads,
  required Future<Object?> Function() history,
  required Future<Object?> Function() state,
}) async {
  final Object? historyBefore = await history();
  final Object? stateBefore = await state();
  for (final MapEntry<String, Future<void> Function()> read in reads.entries) {
    await answered(read.value(), 'the read `${read.key}`, run in full');
    expect(
      await history(),
      equals(historyBefore),
      reason: '`${read.key}` changed the history',
    );
    expect(
      await state(),
      equals(stateBefore),
      reason: '`${read.key}` changed the state',
    );
  }
}

/// The name the recordings give [read]: its tool, and the command it runs when it is run through
/// the tool that runs commands.
///
/// The switch has no default, so a read the state layer gains is a compile error here until it
/// is named, and then the recordings and the table of the gate's tests must hold it.
String readName(DocumentRead<Object> read) => switch (read) {
  ReadJobs() => '${read.tool}:${read.arguments['id']}',
  ReadState() ||
  ReadHistory() ||
  ReadProject() ||
  ReadComposition() ||
  ReadLayerProperties() ||
  ReadProperty() => read.tool,
};

/// One read of each kind the state layer makes of the layer [layer] of the composition [comp],
/// [depth] groups deep, with one read of a property for each of [properties]: the reads of a
/// round of a document that listens to every slice. The gate's tests take it with ids that name
/// nothing, since the parse of a reply does not read them; the integration test takes the
/// document's own, so that there is one list of what the state layer reads.
List<DocumentRead<Object>> everyRead({
  required int comp,
  required int layer,
  required int depth,
  required List<String> properties,
}) => <DocumentRead<Object>>[
  const ReadJobs(),
  const ReadState(),
  const ReadHistory(),
  const ReadProject(),
  ReadComposition(comp),
  ReadLayerProperties(comp, layer, depth),
  for (final String path in properties) ReadProperty(comp, layer, path),
];
