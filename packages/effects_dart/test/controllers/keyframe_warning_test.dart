// The advice the engine gives beside what it did, answered in a shape this package does not
// read: the call stands on what the engine did, the caller is told the value as it came, and a
// drag asked to cancel still takes its own step back. A warning is advice about a finished
// call, never that call's answer, so none of its shapes turns a refusal where the engine gave
// none.

import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/manual_frames.dart';
import '../support/recorded_engine.dart';
import '../support/recorded_session.dart' show recordedAnswer;
import '../support/recording_transport.dart';
import '../support/reply_changes.dart';

const int mainComposition = 1;
const int layer = 4;
const String opacityPath = 'transform/opacity';

/// The words this package gives a caller when advice comes in a shape it does not read, naming
/// the value as it came.
String toldAsItCame(Object? value) =>
    'The engine gave a warning this package does not read: ${jsonEncode(value)}';

/// The reply of the first command of the case [case_] of `ct.inspector`, answered as the engine
/// answers it but with the value at [warningPath] in it given as [value].
Map<String, Object?> answerWithWarning(
  String case_,
  List<Object> warningPath,
  Object? value,
) => jsonDecode(
  textOf(withField(recordedAnswer('ct.inspector', case_), warningPath, value)),
) as Map<String, Object?>;

/// The engine's answer to an undo of a keyframe step.
const Map<String, Object?> undoReply = <String, Object?>{
  'undone': 'Edit Keyframe',
};

/// A document whose engine answers the commands [replies] names, and every round with the
/// recordings' eager reads. [answered] holds, in order, the commands it was sent.
final class WarnedRig {
  WarnedRig(this.replies) {
    engine
      ..jobs(idleJobs)
      ..state(recorded('facts.fields.0.get_state'))
      ..history(recorded('facts.fields.3.history'));
    transport = RecordingTransport(
      answerLine: engine.answer,
      answerRequest: (String method, Map<String, Object?> params) {
        if (method != EngineMethods.exec) {
          throw TestFailure(
            'the stand-in answers `exec` alone, and was sent $method',
          );
        }
        final String command = switch (jsonDecode(jsonEncode(params))) {
          {'command': final String command} => command,
          final Object? sent => throw TestFailure('this is no command: $sent'),
        };
        answered.add(command);
        final Object? reply = replies[command];
        if (reply == null) {
          throw TestFailure('the stand-in has no reply for $command');
        }
        return reply;
      },
    );
    document = EffectsDocument(transport);
    inspector = InspectorController(document, frames: frames);
  }

  /// The reply line each command is answered with, by command id.
  final Map<String, Object?> replies;

  /// The commands the engine was sent, in order.
  final List<String> answered = <String>[];

  /// The stand-in engine behind the rounds.
  final RecordedEngine engine = RecordedEngine();

  late final RecordingTransport transport;

  late final EffectsDocument document;

  late final InspectorController inspector;

  /// The frames the inspector paces its drags with.
  final ManualFrames frames = ManualFrames();

  /// Makes the history the engine next answers hold a step on top, of [id]: what the engine
  /// says when the calls really made their step.
  void stepOnTop(String id) =>
      engine.history(withStepOnTop(recorded('facts.fields.3.history'), id: id));
}

void main() {
  test('the move a call made stands when its warning is not words, and the '
      'answer says what came', () async {
    final WarnedRig rig = WarnedRig(<String, Object?>{
      EngineCommandIds.keysSet: answerWithWarning(
        'move a keyframe outside the time its layer shows',
        <Object>['warning'],
        90,
      ),
    });
    final KeyframeTime moved = await rig.inspector.moveKeyframe(
      composition: mainComposition,
      layer: layer,
      path: opacityPath,
      from: 3,
      to: -1,
    );
    expect((moved.layer, moved.composition), (-1.0, -1.0));
    expect(moved.warning, toldAsItCame(90));
    await settle();
    expect(rig.answered, <String>[EngineCommandIds.keysSet]);
    expect(rig.engine.unanswered, isEmpty);
  });

  test('the removal a batch made stands when a listed keyframe\'s warning is '
      'not words, and the answer says what came', () async {
    const Map<String, Object?> shape = <String, Object?>{'where': 'nowhere'};
    final WarnedRig rig = WarnedRig(<String, Object?>{
      EngineCommandIds.engineBatch: answerWithWarning(
        'remove a keyframe',
        <Object>['results', 1, 'keys', 0, 'warning'],
        shape,
      ),
    });
    final KeyframeTime removed = await rig.inspector.removeKeyframe(
      composition: mainComposition,
      layer: layer,
      path: opacityPath,
      time: 3,
    );
    expect((removed.layer, removed.composition), (3.0, 3.0));
    expect(removed.warning, toldAsItCame(shape));
    await settle();
    expect(rig.answered, <String>[EngineCommandIds.engineBatch]);
    expect(rig.engine.unanswered, isEmpty);
  });

  test('a drag whose warning is not words ends saying what came', () async {
    final WarnedRig rig = WarnedRig(<String, Object?>{
      EngineCommandIds.keysSet: answerWithWarning(
        'move a keyframe outside the time its layer shows',
        <Object>['warning'],
        90,
      ),
    });
    final DocumentGesture<double> drag = rig.inspector.beginKeyframeMove(
      composition: mainComposition,
      layer: layer,
      path: opacityPath,
      from: 3,
    )..update(-1);
    rig.frames.frame();
    await settle();
    expect(await drag.end(), toldAsItCame(90));
    await settle();
    expect(rig.answered, <String>[EngineCommandIds.keysSet]);
    expect(rig.engine.unanswered, isEmpty);
  });

  test('a drag whose warning is not words takes its step back when it is '
      'cancelled', () async {
    final WarnedRig rig = WarnedRig(<String, Object?>{
      EngineCommandIds.keysSet: answerWithWarning(
        'move a keyframe outside the time its layer shows',
        <Object>['warning'],
        90,
      ),
      EngineCommandIds.editUndo: undoReply,
    });
    final DocumentGesture<double> drag = rig.inspector.beginKeyframeMove(
      composition: mainComposition,
      layer: layer,
      path: opacityPath,
      from: 3,
    )..update(-1);
    rig.frames.frame();
    await settle();
    rig.stepOnTop('sGesture');
    expect(
      await drag.cancel(),
      isTrue,
      reason:
          'the step it takes back is the gesture\'s own, whatever the '
          'shape of the answer\'s advice was',
    );
    expect(
      await drag.end(),
      isNull,
      reason:
          'the cancel took back what the '
          'answer warned of',
    );
    expect(rig.answered, <String>[
      EngineCommandIds.keysSet,
      EngineCommandIds.editUndo,
    ]);
    expect(rig.engine.unanswered, isEmpty);
  });
}
