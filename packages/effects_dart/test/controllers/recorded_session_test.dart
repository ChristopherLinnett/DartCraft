// The stand-in the controllers' tests run over: a recorded session answers a command only with the
// one it recorded next, and a round only with what was read at that point, and refuses a command
// the engine refused as the SDKs refuse it, as the parent's host command line answered.

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/recorded_commands.dart' show Refusal;
import '../../example/integration_test/refusal_kind.dart';
import '../../tool/record_sessions.dart' show refusalsKey;
import '../support/document_harness.dart';
import '../support/recorded_engine.dart';
import '../support/recorded_session.dart';

/// The command the case `move by` of the timeline's session recorded, and its parameters, which
/// name each layer by its id alone, as the controller does.
const String moveCommand = EngineCommandIds.layerTiming;
const Map<String, Object?> moveParams = <String, Object?>{
  LayerTimingKeys.layers: <ItemReference>[
    ItemReference.id(4),
    ItemReference.id(28),
  ],
  LayerTimingKeys.delta: 1.5,
  LayerTimingKeys.comp: 1,
};

/// The parameters of the first call of the case `drag a move`, with [key] as its step's key.
Map<String, Object?> dragParams(String key, {double delta = 0.2}) =>
    <String, Object?>{
      LayerTimingKeys.layers: <ItemReference>[
        ItemReference.id(4),
        ItemReference.id(28),
      ],
      LayerTimingKeys.delta: delta,
      LayerTimingKeys.merge: key,
      LayerTimingKeys.comp: 1,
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
    await document.engine.exec(EngineCommandIds.editUndo);
    await settle();
    expect(layers.value, before);
    session.expectDone();
  });

  test('a command that is not the next one recorded, by its id or by a '
      'parameter, is refused naming the line', () async {
    await expectLater(
      document.engine.exec(EngineCommandIds.layerArrange, params: moveParams),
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
        params: <String, Object?>{...moveParams, LayerTimingKeys.delta: 1.25},
      ),
      throwsA(isA<TestFailure>()),
    );
    expect(session.answered, isEmpty);
  });

  test('a command sent when the case holds no more is refused', () async {
    await document.engine.exec(moveCommand, params: moveParams);
    await document.engine.exec(EngineCommandIds.editUndo);
    await expectLater(
      document.engine.exec(EngineCommandIds.editUndo),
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

  test('a refusal the engine recorded is thrown as the typed error the SDKs '
      'throw, of the kind and in the sentence the recordings hold for the line, '
      'and the matcher of a recorded refusal holds it so', () async {
    session.open('refused: a layer that is none');
    final Future<Object?> refused = document.engine.exec(
      moveCommand,
      params: <String, Object?>{
        LayerTimingKeys.layers: <ItemReference>[ItemReference.id(999)],
        LayerTimingKeys.delta: 1,
        LayerTimingKeys.comp: 1,
      },
    );
    await expectLater(refused, throwsA(refusedAsRecorded(session)));
    // The index as the recorder wrote it, read past the session's own reading of it.
    final Map<String, Object?> listed =
        (recordingsIndex()['sessions']! as List<Object?>)
            .cast<Map<String, Object?>>()
            .singleWhere(
              (Map<String, Object?> entry) => entry['name'] == session.name,
            );
    final int line = session.answered.single.line.number;
    final Refusal recorded = Refusal.fromJson(
      (listed[refusalsKey]! as List<Object?>)
          .cast<Map<String, Object?>>()
          .singleWhere(
            (Map<String, Object?> entry) => entry['line'] == line,
          )[Refusal.answerKey],
    )!;
    await expectLater(
      refused,
      throwsA(
        isA<CraftException>()
            .having(refusalKind, 'kind', recorded.kind)
            .having(
              (CraftException e) => e.message,
              'message',
              recorded.message,
            ),
      ),
    );
    session.expectDone();
  });

  group('a recorded refusal is made the typed error of its kind, for each kind '
      'the parent names', () {
    for (final (String kind, TypeMatcher<CraftException> type)
        in <(String, TypeMatcher<CraftException>)>[
          ('NotFound', isA<NotFoundException>()),
          ('CommandFailed', isA<CommandFailedException>()),
          ('InvalidParams', isA<InvalidParamsException>()),
          ('Unsupported', isA<UnsupportedException>()),
          ('Cancelled', isA<CancelledException>()),
          ('Io', isA<IoException>()),
          ('Gpu', isA<GpuException>()),
          ('Internal', isA<InternalErrorException>()),
          ('Busy', isA<BusyException>()),
        ]) {
      test(kind, () {
        final CraftException made = typedRefusal(
          Refusal(kind, 'prop.set: no layer 99'),
          'prop.set',
        );
        expect(made, type);
        expect(refusalKind(made), kind);
        expect(made.message, 'prop.set: no layer 99');
      });
    }

    test('a failed command naming the command of the call', () {
      expect(
        typedRefusal(const Refusal('CommandFailed', 'x.y: no'), 'x.y'),
        isA<CommandFailedException>().having(
          (CommandFailedException e) => e.command,
          'command',
          'x.y',
        ),
      );
    });

    test('and a kind no report of the crossing reads fails by its name', () {
      for (final String kind in <String>['Nope', 'notFound', '']) {
        expect(
          () => typedRefusal(Refusal(kind, 'gone'), 'x.y'),
          throwsA(
            isA<TestFailure>().having(
              (TestFailure failure) => failure.message,
              'message',
              startsWith('the recordings hold a refusal of the kind `$kind`'),
            ),
          ),
          reason: kind,
        );
      }
    });
  });

  test('the matcher of a recorded refusal refuses another kind, other words, '
      'and an error when the last command was answered', () async {
    session.open('refused: a layer that is none');
    await expectLater(
      document.engine.exec(
        moveCommand,
        params: <String, Object?>{
          LayerTimingKeys.layers: <ItemReference>[ItemReference.id(999)],
          LayerTimingKeys.delta: 1,
          LayerTimingKeys.comp: 1,
        },
      ),
      throwsA(anything),
    );
    final Refusal recorded = session.answered.single.line.refusal!;
    final Matcher matcher = refusedAsRecorded(session);
    expect(typedRefusal(recorded, moveCommand), matcher);
    for (final CraftException other in <CraftException>[
      typedRefusal(
        Refusal(
          recorded.kind == 'NotFound' ? 'CommandFailed' : 'NotFound',
          recorded.message,
        ),
        moveCommand,
      ),
      typedRefusal(Refusal(recorded.kind, '${recorded.message}.'), moveCommand),
    ]) {
      expect(other, isNot(matcher), reason: '$other');
    }
    expect('a reply', isNot(matcher));
    session.open('move by');
    await document.engine.exec(moveCommand, params: moveParams);
    expect(typedRefusal(recorded, moveCommand), isNot(matcher));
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
