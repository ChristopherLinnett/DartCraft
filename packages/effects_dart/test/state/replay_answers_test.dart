// How a real engine's answer to a recorded session's command is judged on a device
// (`answerDifferences`, `example/integration_test/recorded_commands.dart`), each rule proven here
// over answers made for it, since the device that runs it holds nothing a failure could be read
// from but its own words.

import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/recorded_commands.dart';

/// The jobs' read, as a session runs it: its answer is not recorded.
const RecordedCommand jobsRead = (
  line: 10,
  command: 'jobs.list',
  params: <String, Object?>{},
  read: true,
  refused: false,
  text: '',
);

/// A command the recording answered with a number: a value set, as the engine holds it.
const RecordedCommand valueSet = (
  line: 15,
  command: 'prop.set',
  params: <String, Object?>{'path': 'transform/opacity', 'value': 50},
  read: false,
  refused: false,
  text: '50.0',
);

/// A command the recording answered with an object.
const RecordedCommand layerMade = (
  line: 2,
  command: 'layer.newSolid',
  params: <String, Object?>{'name': 'A'},
  read: false,
  refused: false,
  text: '{"layer":4}',
);

/// A command the recording refused.
const RecordedCommand refusedMove = (
  line: 255,
  command: 'layer.timing',
  params: <String, Object?>{
    'layers': <int>[999],
  },
  read: false,
  refused: true,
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
          refusal: 'InternalErrorException (not-started)',
        ),
        <String>[
          'line 10, jobs.list: the read was refused as '
              'InternalErrorException (not-started)',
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
    test('of a line the recording refused passes, whatever its kind and '
        'words', () {
      expect(
        answerDifferences(
          refusedMove,
          reply: null,
          refusal: 'NotFoundException (no layer 999)',
        ),
        isEmpty,
      );
    });

    test('of a line the recording answered fails it by name', () {
      expect(
        answerDifferences(
          valueSet,
          reply: null,
          refusal: 'CommandFailedException (prop.set: no)',
        ),
        <String>[
          'line 15, prop.set: refused as CommandFailedException '
              '(prop.set: no), and answered in the recording',
        ],
      );
    });

    test('that does not come, where the recording refused, fails the line by '
        'name', () {
      expect(
        answerDifferences(refusedMove, reply: null, refusal: null),
        <String>[
          'line 255, layer.timing: answered, and refused in the recording as '
              'no layer 999',
        ],
      );
    });
  });
}
