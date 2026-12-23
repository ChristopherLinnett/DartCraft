// What the stand-ins of the engine throw for a refusal they make in the engine's own words: the
// typed error the recordings hold the SDKs giving a call of the same command refused in the same
// words (`example/integration_test/recorded_refusals.dart`), and nothing of their own.

import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/recorded_commands.dart';
import '../../example/integration_test/recorded_refusals.dart';
import '../../example/integration_test/refusal_kind.dart';
import '../support/recorded_session.dart';

/// A line of a session that the engine refused in [words], and the SDKs as [refusal].
RecordedCommand refusedLine(String command, String words, Refusal refusal) => (
  line: 2,
  command: command,
  params: const <String, Object?>{},
  read: false,
  refusal: refusal,
  text: words,
);

void main() {
  test('a refusal is found by its command and the engine\'s words, and the '
      'same words of another command are another refusal', () {
    final Map<(String, String), Refusal> found = refusalsByWords(
      <String, List<RecordedCommand>>{
        'one': <RecordedCommand>[
          refusedLine('a.b', 'no x', const Refusal('NotFound', 'no x')),
          (
            line: 3,
            command: 'a.b',
            params: const <String, Object?>{},
            read: false,
            refusal: null,
            text: '{}',
          ),
        ],
        'two': <RecordedCommand>[
          refusedLine(
            'c.d',
            'no x',
            const Refusal('CommandFailed', 'c.d: no x'),
          ),
        ],
      },
    );
    expect(
      <(String, String), String>{
        for (final MapEntry<(String, String), Refusal> one in found.entries)
          one.key: '${one.value}',
      },
      <(String, String), String>{
        ('a.b', 'no x'): 'NotFound (no x)',
        ('c.d', 'no x'): 'CommandFailed (c.d: no x)',
      },
    );
  });

  test('two refusals in the same words of one command fail by both, unless '
      'they are the same', () {
    expect(
      refusalsByWords(<String, List<RecordedCommand>>{
        'one': <RecordedCommand>[
          refusedLine('a.b', 'no x', const Refusal('NotFound', 'no x')),
        ],
        'two': <RecordedCommand>[
          refusedLine('a.b', 'no x', const Refusal('NotFound', 'no x')),
        ],
      }),
      hasLength(1),
    );
    for (final Refusal other in <Refusal>[
      const Refusal('CommandFailed', 'no x'),
      const Refusal('NotFound', 'a.b: no x'),
    ]) {
      expect(
        () => refusalsByWords(<String, List<RecordedCommand>>{
          'one': <RecordedCommand>[
            refusedLine('a.b', 'no x', const Refusal('NotFound', 'no x')),
          ],
          'two': <RecordedCommand>[refusedLine('a.b', 'no x', other)],
        }),
        throwsA(
          isA<TestFailure>().having(
            (TestFailure failure) => failure.message,
            'message',
            'the recordings hold two refusals of `a.b` in the engine\'s words "no x": '
                'NotFound (no x) and $other',
          ),
        ),
        reason: '$other',
      );
    }
  });

  test('the recordings hold a refusal of the SDKs for the engine\'s words of '
      'each refused line, and a call refused in words none recorded fails by '
      'them', () {
    // ct.timeline's line 255, as the engine's command line refused it.
    const String words =
        'no layer "@999" (use a layer id, "@id", "#n" or a name from comp.info)';
    final SessionLine line = RecordedSession('ct.timeline').everyLine[254];
    expect(line.text, words);
    expect(
      asRefusal(recordedRefusal('layer.timing', words)).toJson(),
      line.refusal!.toJson(),
    );
    expect(
      () => recordedRefusal('layer.timing', 'no layer 7'),
      throwsA(
        isA<TestFailure>().having(
          (TestFailure failure) => failure.message,
          'message',
          'no recorded session holds `layer.timing` refused in the engine\'s words '
              '"no layer 7": record a call refused so, so the parent says how the SDKs '
              'refuse it',
        ),
      ),
    );
  });
}
