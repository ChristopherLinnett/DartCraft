// The requests a test expects a controller of this package to send, made by the generated calls
// themselves as the controller makes them, so that no test writes a key of the engine's by hand.

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'recording_transport.dart';
import 'sent_params.dart';

/// The generated calls a test expects, made on an engine and given what a controller of this
/// package passes as `extra` to name a composition where the typed call takes no `comp`.
typedef ExpectedCalls = Future<void> Function(
  EffectsEngine engine,
  Map<String, Object?> Function(int composition) inComposition,
);

/// The parameters of each command [calls] sends, in order, as `exec` carries them. [calls] makes
/// them through an engine of its own, which answers each with nothing.
Future<List<SentParams>> requestsMadeBy(ExpectedCalls calls) async {
  final RecordingTransport transport = RecordingTransport();
  final _Naming naming = _Naming(EffectsDocument(transport));
  try {
    await calls(EffectsEngine(transport), naming.composition);
  } finally {
    await naming.document.dispose();
  }
  return commandParams(transport);
}

/// Fails unless [sent] is, whole and in order, the requests [calls] makes.
Future<void> expectMadeBy(
  List<SentParams> sent,
  ExpectedCalls calls, {
  String? reason,
}) async => expect(sent, await requestsMadeBy(calls), reason: reason);

/// The steps of the batch the removal of one keyframe is expected to send: the removal, which names
/// the keyframe at [time] on [timeBase] and its composition, between two readings of its property,
/// which say between them which one went.
List<RunStep> keyframeRemoval({
  required int composition,
  required int layer,
  required String path,
  required double time,
  required KeysDeleteTimeBase timeBase,
}) {
  final RunStep read = PropCommands.getStep(
    layer: ItemReference.id(layer),
    path: path,
    comp: ItemReference.number(composition),
  );
  return <RunStep>[
    read,
    KeysCommands.deleteStep(
      // The model types the keyframes a removal names as JSON, so their fields are written as the
      // engine's description of the key spells them.
      keys: <Object?>[
        <String, Object?>{
          'layer': ItemReference.id(layer),
          'path': path,
          'time': time,
        },
      ],
      timeBase: timeBase,
      comp: ItemReference.number(composition),
    ),
    read,
  ];
}

/// The key of the undo step that [request], what [command] was sent with, carries: the same in
/// every call of one gesture.
String undoStepOf(String command, SentParams request) =>
    undoStepIn(command, request)!.$2! as String;

/// A controller of the test's own, as an app may make one, for the one thing every controller of
/// this package passes alike: how a command whose typed call takes no `comp` names the composition
/// it acts in.
final class _Naming extends DocumentController {
  _Naming(super.document);

  /// What a controller passes as `extra` to name [composition] where the typed call takes no `comp`.
  Map<String, Object?> composition(int composition) =>
      inComposition(composition);
}
