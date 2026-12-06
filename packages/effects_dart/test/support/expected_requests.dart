// The requests a test expects a controller of this package to send, made by the generated calls
// themselves as the controller makes them, so that no test writes a key of the engine's by hand.

import 'package:effects_dart/effects_dart.dart';

import 'recording_transport.dart';

/// The parameters of each command [calls] sends, in order, as `exec` carries them. [calls] makes
/// them through an engine of its own, which answers each with nothing, and is given what a
/// controller of this package passes as `extra` to name a composition.
Future<List<Map<String, Object?>>> requestsMadeBy(
  Future<void> Function(
    EffectsEngine engine,
    Map<String, Object?> Function(int composition) inComposition,
  )
  calls,
) async {
  final RecordingTransport transport = RecordingTransport();
  final _Naming naming = _Naming(EffectsDocument(transport));
  try {
    await calls(EffectsEngine(transport), naming.composition);
  } finally {
    await naming.document.dispose();
  }
  return commandParams(transport);
}

/// The undo step [request] carries, read under the key the generated calls carry a gesture's
/// undo step under, which every call of one gesture carries alike.
Future<String> undoStepOf(Map<String, Object?> request) async {
  final Map<String, Object?> probe = (await requestsMadeBy(
    (EffectsEngine engine, _) => engine.layer.timing(merge: ''),
  )).single;
  return request[probe.keys.single]! as String;
}

/// A controller of the test's own, as an app may make one, for the one thing every controller of
/// this package passes alike: how a command names the composition it acts in.
final class _Naming extends DocumentController {
  _Naming(super.document);

  /// What a controller passes as `extra` to name [composition].
  Map<String, Object?> composition(int composition) =>
      inComposition(composition);
}
