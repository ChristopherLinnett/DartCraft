// The stand-in the controllers' tests run over: a recorded session answers a command only with the
// one it recorded next, and a round only with what was read at that point.

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/recorded_session.dart';

/// The command the case `move by` of the timeline's session recorded, and its parameters.
const String moveCommand = 'layer.timing';
const Map<String, Object?> moveParams = <String, Object?>{
  'layers': <int>[4, 28],
  'delta': 1.5,
  'comp': 1,
};

/// The parameters of the first call of the case `drag a move`, with [key] as its step's key.
Map<String, Object?> dragParams(String key, {double delta = 0.2}) =>
    <String, Object?>{
      'layers': <int>[4, 28],
      'delta': delta,
      'merge': key,
      'comp': 1,
    };

void main() {
  late RecordedSession session;
  late EffectsDocument document;

  setUp(() {
    session = RecordedSession('ct.timeline')..open('move by');
    document = EffectsDocument(session.transport);
  });

  test('a command the case recorded next is answered with the recorded reply, '
      'and the rounds after it with what was read then', () async {
    final DocumentSlice<CompositionLayers> layers =
        document.composition(1).layers..addListener(() {});
    await settle();
    final CompositionLayers before = layers.value!;
    expect(before, session.engineSays(const ReadComposition(1)).layers);
    expect(await document.engine.exec(moveCommand, params: moveParams), isNull);
    await settle();
    expect(layers.value, isNot(before));
    expect(layers.value, session.engineSays(const ReadComposition(1)).layers);
    expect(session.answered.single.command, moveCommand);
    expect(
      () => session.expectDone(),
      throwsA(isA<TestFailure>()),
      reason: 'the case recorded an undo that was not sent',
    );
    await document.engine.exec('edit.undo');
    await settle();
    expect(layers.value, before);
    session.expectDone();
  });

  test('a command that is not the next one recorded, by its id or by a '
      'parameter, is refused naming the line', () async {
    await expectLater(
      document.engine.exec('layer.arrange', params: moveParams),
      throwsA(
        isA<TestFailure>().having(
          (TestFailure failure) => failure.message,
          'message',
          allOf(
            contains('line 15 of the session ct.timeline'),
            contains('the controller sent layer.arrange'),
          ),
        ),
      ),
    );
    await expectLater(
      document.engine.exec(
        moveCommand,
        params: <String, Object?>{...moveParams, 'delta': 1.25},
      ),
      throwsA(isA<TestFailure>()),
    );
    expect(session.answered, isEmpty);
  });

  test('a command sent when the case holds no more is refused', () async {
    await document.engine.exec(moveCommand, params: moveParams);
    await document.engine.exec('edit.undo');
    await expectLater(
      document.engine.exec('edit.undo'),
      throwsA(
        isA<TestFailure>().having(
          (TestFailure failure) => failure.message,
          'message',
          contains('the case holds no more commands'),
        ),
      ),
    );
  });

  test('a read the session did not record at the point it has reached is left '
      'unanswered, which fails the case', () async {
    document.composition(75).layers.addListener(() {});
    await settle();
    expect(() => session.expectDone(), throwsA(isA<TestFailure>()));
    expect(session.unanswered, contains(contains('get_comp {"comp":75}')));
  });

  test('a refusal the engine recorded is thrown as the failed command it is, '
      'with the engine\'s words', () async {
    session.open('refused: a layer that is none');
    await expectLater(
      document.engine.exec(
        moveCommand,
        params: <String, Object?>{
          'layers': <int>[999],
          'delta': 1,
          'comp': 1,
        },
      ),
      throwsA(
        isA<CommandFailedException>()
            .having(
              (CommandFailedException e) => e.command,
              'command',
              moveCommand,
            )
            .having(
              (CommandFailedException e) => e.message,
              'message',
              'layer.timing: no layer 999 (use a layer id, "@id", "#n" or a name '
                  'from comp.info)',
            ),
      ),
    );
    session.expectDone();
  });

  test('a key a controller makes up for an undo step stands for the one key '
      'the recipe wrote, and no second key does', () async {
    session.open('drag a move');
    await document.engine.exec(moveCommand, params: dragParams('made up'));
    await expectLater(
      document.engine.exec(
        moveCommand,
        params: dragParams('another', delta: 0.3),
      ),
      throwsA(isA<TestFailure>()),
      reason: 'the calls of one drag carry one key',
    );
    await document.engine.exec(
      moveCommand,
      params: dragParams('made up', delta: 0.3),
    );
    expect(session.answered, hasLength(2));
  });

  test('a case the session does not hold is refused by name', () {
    expect(
      () => session.open('no such case'),
      throwsA(
        isA<TestFailure>().having(
          (TestFailure failure) => failure.message,
          'message',
          'the session ct.timeline has no case "no such case"',
        ),
      ),
    );
    expect(session.cases, contains('move by'));
  });
}
