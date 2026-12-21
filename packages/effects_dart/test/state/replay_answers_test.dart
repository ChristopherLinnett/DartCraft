// How a real engine's answer to a recorded session's command is judged on a device
// (`answerDifferences`, `example/integration_test/recorded_commands.dart`), each rule proven here
// over answers made for it, since the device that runs it holds nothing a failure could be read
// from but its own words.

import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/generated/recorded_reads.dart';
import '../../example/integration_test/recorded_commands.dart';
import '../../tool/record_sessions.dart' show refusedKey;
import '../support/recorded_engine.dart';
import '../support/recorded_session.dart';

/// The jobs' read, as a session runs it: its answer is not recorded.
const RecordedCommand jobsRead = (
  line: 10,
  command: 'jobs.list',
  params: <String, Object?>{},
  read: true,
  refusal: null,
  text: '',
);

/// A command the recording answered with a number: a value set, as the engine holds it.
const RecordedCommand valueSet = (
  line: 15,
  command: 'prop.set',
  params: <String, Object?>{'path': 'transform/opacity', 'value': 50},
  read: false,
  refusal: null,
  text: '50.0',
);

/// A command the recording answered with an object.
const RecordedCommand layerMade = (
  line: 2,
  command: 'layer.newSolid',
  params: <String, Object?>{'name': 'A'},
  read: false,
  refusal: null,
  text: '{"layer":4}',
);

/// A command the recording refused: the kind and the sentence the SDKs refuse it with.
const RecordedCommand refusedMove = (
  line: 255,
  command: 'layer.timing',
  params: <String, Object?>{
    'layers': <int>[999],
  },
  read: false,
  refusal: Refusal('NotFound', 'no layer 999'),
  text: 'no layer 999',
);

void main() {
  group('the jobs\' read', () {
    test('is answered with whatever its moment holds', () {
      for (final Object? reply in <Object?>[
        <String, Object?>{'finished': <Object?>[], 'running': <Object?>[]},
        <String, Object?>{
          'running': <Object?>[
            <String, Object?>{'id': 'task:1', 'fraction': null},
          ],
        },
      ]) {
        expect(
          answerDifferences(jobsRead, reply: reply, refusal: null),
          isEmpty,
        );
      }
    });

    test('fails its line by name when it is refused', () {
      expect(
        answerDifferences(
          jobsRead,
          reply: null,
          refusal: const Refusal('Internal', 'not-started'),
        ),
        <String>[
          'line 10, jobs.list: the read was refused as Internal (not-started)',
        ],
      );
    });
  });

  group('a command\'s answer', () {
    test('of the recorded kind and fields passes, whatever its values', () {
      expect(answerDifferences(valueSet, reply: 60, refusal: null), isEmpty);
      expect(
        answerDifferences(
          layerMade,
          reply: <String, Object?>{'layer': 28},
          refusal: null,
        ),
        isEmpty,
      );
    });

    test('of another kind than the recorded one fails its line by name, a '
        'scalar\'s among them', () {
      for (final (Object? reply, String kind) in <(Object?, String)>[
        (null, 'null'),
        (false, 'bool'),
        ('50', 'text'),
        (<String, Object?>{}, 'object'),
      ]) {
        expect(answerDifferences(valueSet, reply: reply, refusal: null), <
          String
        >[
          'line 15, prop.set: the reply is $kind where the recording holds number',
        ], reason: '$reply');
      }
    });

    test('that lacks a recorded field fails its line by the field', () {
      expect(
        answerDifferences(
          layerMade,
          reply: <String, Object?>{'comp': 1},
          refusal: null,
        ),
        <String>[
          'line 2, layer.newSolid: `comp` is not in the recording',
          'line 2, layer.newSolid: `layer` is missing',
        ],
      );
    });
  });

  group('a refusal', () {
    test('of a line the recording refused passes in the recorded kind and '
        'words, whatever the fields the parent does not answer', () {
      expect(
        answerDifferences(
          refusedMove,
          reply: null,
          refusal: const Refusal('NotFound', 'no layer 999'),
        ),
        isEmpty,
      );
    });

    test('of another kind, or in other words, than the recorded one fails its '
        'line by the field that differs, to the letter', () {
      expect(
        answerDifferences(
          refusedMove,
          reply: null,
          refusal: const Refusal('CommandFailed', 'no layer 999'),
        ),
        <String>[
          'line 255, layer.timing: refused, and `kind` is ["CommandFailed"] '
              'where the recording holds ["NotFound"]',
        ],
      );
      expect(
        answerDifferences(
          refusedMove,
          reply: null,
          refusal: const Refusal('NotFound', 'layer.timing: no layer 999'),
        ),
        <String>[
          'line 255, layer.timing: refused, and `message` is '
              '["layer.timing: no layer 999"] where the recording holds '
              '["no layer 999"]',
        ],
      );
      expect(
        answerDifferences(
          refusedMove,
          reply: null,
          refusal: const Refusal('NotFound', 'No layer 999'),
        ),
        hasLength(1),
        reason: 'words are held to the letter, a capital among them',
      );
    });

    test('of a line the recording answered fails it by name', () {
      expect(
        answerDifferences(
          valueSet,
          reply: null,
          refusal: const Refusal('CommandFailed', 'prop.set: no'),
        ),
        <String>[
          'line 15, prop.set: refused as CommandFailed (prop.set: no), and '
              'answered in the recording',
        ],
      );
    });

    test('that does not come, where the recording refused, fails the line by '
        'name', () {
      expect(
        answerDifferences(refusedMove, reply: null, refusal: null),
        <String>[
          'line 255, layer.timing: answered, and refused in the recording as '
              'NotFound (no layer 999)',
        ],
      );
    });
  });

  group('a line as a run sends it', () {
    test('has the marker written as the run\'s folder in its parameters and '
        'in its refusal\'s sentence, and nothing else changed', () {
      const RecordedCommand imported = (
        line: 7,
        command: 'file.import',
        params: <String, Object?>{'path': '<container>/missing.png'},
        read: false,
        refusal: Refusal('Io', 'cannot read <container>/missing.png'),
        text: '',
      );
      final RecordedCommand sent = inContainerOf(imported, '/run/a "b"');
      expect(sent.params, <String, Object?>{'path': '/run/a "b"/missing.png'});
      expect(sent.refusal?.kind, 'Io');
      expect(sent.refusal?.message, 'cannot read /run/a "b"/missing.png');
      expect(
        (sent.line, sent.command, sent.read, sent.text),
        (imported.line, imported.command, imported.read, imported.text),
      );
    });
  });

  test('the commands a device is given read back as the recordings hold them: '
      'each refused line with the refusal of the SDKs the recordings hold for '
      'it, every line the sessions list as refused among them', () {
    final Map<String, List<RecordedCommand>> sessions = recordedCommands(
      recordedCommandsText,
    );
    int refused = 0;
    for (final MapEntry<String, List<RecordedCommand>> session
        in sessions.entries) {
      final List<SessionLine> lines = RecordedSession(session.key).everyLine;
      for (final RecordedCommand command in session.value) {
        final SessionLine line = lines[command.line - 1];
        expect(
          command.refusal?.toJson(),
          line.refusal?.toJson(),
          reason: '${session.key}, line ${command.line}',
        );
        if (command.refusal != null) refused++;
      }
    }
    expect(refused, isPositive);
    expect(
      refused,
      <Object?>[
        for (final Object? session
            in recordingsIndex()['sessions']! as List<Object?>)
          ...(session! as Map<String, Object?>)[refusedKey] as List<Object?>? ??
              const <Object?>[],
      ].length,
    );
  });

  group('a recorded refusal', () {
    test('is read as the parent\'s host command line answers one, and nothing '
        'else is', () {
      expect(
        Refusal.answeredIn(<String, Object?>{
          'refused': <String, Object?>{'kind': 'NotFound', 'message': 'gone'},
        })?.toJson(),
        <String, Object?>{'kind': 'NotFound', 'message': 'gone'},
      );
      for (final Object? answer in <Object?>[
        <String, Object?>{'comp': 1},
        <String, Object?>{
          'refused': <String, Object?>{'kind': 'NotFound'},
        },
        <String, Object?>{
          'refused': <String, Object?>{'kind': 'NotFound', 'message': 7},
        },
        <String, Object?>{
          'refused': <String, Object?>{
            'kind': 'NotFound',
            'message': 'gone',
            'detail': 'gone',
          },
        },
        <String, Object?>{
          'refused': <String, Object?>{'kind': 'NotFound', 'message': 'gone'},
          'comp': 1,
        },
        <Object?>[],
        null,
      ]) {
        expect(Refusal.answeredIn(answer), isNull, reason: '$answer');
      }
    });
  });
}
