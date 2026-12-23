// What a measuring run is once it has ended: it begins no call and says that it has ended, however its end came and
// whatever a call in flight then answers.

import 'dart:async';

import 'package:app_trip/measuring_run.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const Duration limit = Duration(milliseconds: 100);

  void unheard(String kind, Map<String, Object?> row) {}

  for (final (String how, void Function(Completer<int> held) answer)
      in <(String, void Function(Completer<int>))>[
        ('answers', (Completer<int> held) => held.complete(1)),
        (
          'fails',
          (Completer<int> held) => held.completeError(StateError('late')),
        ),
      ]) {
    test('a call in flight at the deadline that $how after it is the last: the '
        'run has ended by then, and the next call is not begun', () async {
      final Completer<int> held = Completer<int>();
      final Completer<void> over = Completer<void>();
      final List<bool> ended = <bool>[];
      bool begun = false;
      Object? refused;
      await endMeasuring(
        limit,
        (MeasuringRun run) async {
          try {
            ended.add(run.ended);
            try {
              await run.on('the call in flight', () => held.future);
            } on StateError {
              // What it failed with changes nothing of the run's end.
            }
            ended.add(run.ended);
            await run.on('the next call', () async => begun = true);
          } on RunEnded catch (refusal) {
            refused = refusal;
            rethrow;
          } finally {
            over.complete();
          }
        },
        row: unheard,
        say: (_) {},
      );
      answer(held);
      // The measurement is over here, so whatever it would still have begun has had its turn.
      await over.future;
      expect(ended, <bool>[false, true]);
      expect(begun, isFalse);
      expect(
        '$refused',
        'RunEnded: the next call was not begun, since the run had ended',
      );
    });
  }

  test('a run whose measurement ended begins no call either', () async {
    late final MeasuringRun ended;
    await endMeasuring(
      limit,
      (MeasuringRun run) async => ended = run,
      row: unheard,
      say: (_) {},
    );
    bool begun = false;
    await expectLater(
      ended.on('a call of a timer left running', () async => begun = true),
      throwsA(isA<RunEnded>()),
    );
    expect(begun, isFalse);
    expect(ended.ended, isTrue);
  });
}
