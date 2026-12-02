// What an opened template's card stands on: whether edits alone can have made one reading of the
// history of another. The readings are of the stand-in history, which lists what the engine lists
// (`stand_in_history_test.dart`); `integration_test/text_test.dart` holds the cards to a real engine.

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/text/edits_alone.dart';
import 'package:flutter_test/flutter_test.dart';

import 'stand_in_engine.dart';

/// What a template's open makes of a history.
const List<String> open = <String>[
  'Import Template',
  'Duplicate',
  'Clear',
  'Add Footage to Comp',
];

void main() {
  late StandInHistory history;

  setUp(() => history = StandInHistory(<String>['Original']));

  void edits(Iterable<String> labels) => labels.forEach(history.edit);

  void undo(int steps) {
    for (int step = 0; step < steps; step++) {
      history.undo();
    }
  }

  HistoryState read() {
    final Map<String, Object?> listing = history.listing;
    return HistoryState(
      current: listing['current']! as int,
      branches: listing['branches']! as int,
      steps: <HistoryStep>[
        for (final Object? state in listing['states']! as List<Object?>)
          if (state case {
            'label': final String label,
            'depth': final int depth,
            'current': final bool current,
            'future': final bool future,
          })
            HistoryStep(
              label: label,
              depth: depth,
              isCurrent: current,
              isFuture: future,
            ),
      ],
    );
  }

  /// Whether edits alone can have made of the history what [calls] make of it.
  bool editsAloneAre(void Function() calls) {
    final HistoryState before = read();
    calls();
    return editsAloneMade(read(), before: before);
  }

  group('edits alone made', () {
    test('what nothing was done to, with a step ahead too', () {
      edits(open);
      expect(editsAloneAre(() {}), isTrue);
      undo(1);
      expect(editsAloneAre(() {}), isTrue);
    });

    test('what an undo and the redo of it leave, which is the same state', () {
      edits(open);
      expect(
        editsAloneAre(() {
          undo(2);
          history
            ..redo()
            ..redo();
        }),
        isTrue,
      );
    });

    test('one step, and many', () {
      expect(editsAloneAre(() => edits(open)), isTrue);
      expect(editsAloneAre(() => history.edit('Edit Text')), isTrue);
    });

    test('a step beside branches that were there', () {
      edits(open);
      undo(2);
      edits(open);
      undo(1);
      edits(open);
      expect(read().branches, 2);
      expect(editsAloneAre(() => history.edit('Edit Text')), isTrue);
    });

    test('the step that leaves what lay ahead on a branch, whatever branches '
        'there were', () {
      edits(<String>['New Solid']);
      undo(1);
      edits(<String>['New Text Layer']);
      undo(1);
      expect(read().canRedo, isTrue);
      expect(editsAloneAre(() => edits(open)), isTrue);
    });

    test('every step from the one before the engine\'s limit to one far past '
        'it, and several at once across it', () {
      edits(open);
      for (
        int steps = open.length;
        steps < 3 * StandInHistory.levels;
        steps++
      ) {
        expect(
          editsAloneAre(() => history.edit('Change Property $steps')),
          isTrue,
          reason: 'after $steps steps',
        );
      }
      expect(read().steps, hasLength(StandInHistory.levels + 1));

      for (int below = 0; below < open.length; below++) {
        history = StandInHistory(<String>['Original']);
        for (int step = below; step < StandInHistory.levels; step++) {
          history.edit('Step $step');
        }
        expect(
          editsAloneAre(() => edits(open)),
          isTrue,
          reason: '$below steps below the limit',
        );
      }
    });
  });

  group('edits alone did not make', () {
    test('what an undo leaves, of one step or of many', () {
      edits(open);
      for (int steps = 1; steps <= open.length; steps++) {
        expect(
          editsAloneAre(() => undo(1)),
          isFalse,
          reason: '$steps steps back',
        );
      }
    });

    test('what a redo leaves of a state with a step ahead', () {
      edits(open);
      undo(2);
      expect(editsAloneAre(() => history.redo()), isFalse);
    });

    test(
      'what an undo and the very steps made again leave, at one reading',
      () {
        edits(open);
        for (int back = 1; back <= open.length; back++) {
          expect(
            editsAloneAre(() {
              undo(back);
              edits(open.skip(open.length - back));
            }),
            isFalse,
            reason: '$back steps made again',
          );
        }
      },
    );

    test('what a jump to another branch leaves, with as many states, as many '
        'branches and the same label where the document stood', () {
      // The first open and nine fills of it, then the second open from the same state: the ids of
      // the two are the same, and so is every label down to the last of the second.
      edits(open);
      edits(List<String>.filled(9, 'Change Property'));
      undo(open.length + 9);
      edits(open);
      final HistoryState before = read();
      history.goTo(before.steps.length - 1);
      final HistoryState now = read();
      expect(now.steps, hasLength(before.steps.length));
      expect(now.branches, before.branches);
      expect(now.canRedo, isFalse);
      expect(
        now.steps[before.current].label,
        before.steps[before.current].label,
      );
      expect(editsAloneMade(now, before: before), isFalse);
    });

    test('what a jump leaves between two branches of the same steps in another '
        'order', () {
      edits(<String>['Edit Text', 'New Solid']);
      undo(2);
      edits(<String>['New Solid', 'Edit Text']);
      final HistoryState before = read();
      history.goTo(before.steps.length - 1);
      expect(editsAloneMade(read(), before: before), isFalse);
    });

    test('what another project in this one\'s place leaves, empty or with '
        'steps of its own', () {
      edits(open);
      expect(editsAloneAre(() => history.startedAnew()), isFalse);

      history = StandInHistory(<String>['Original']);
      edits(open);
      expect(
        editsAloneAre(() {
          history.startedAnew();
          edits(List<String>.filled(9, 'New Text Layer'));
        }),
        isFalse,
      );
    });

    test('what a step leaves that drops a branch with the state it grew from, '
        'which the reading cannot tell from another branch gone', () {
      history
        ..edit('New Solid')
        ..undo();
      for (int step = 0; step < StandInHistory.levels; step++) {
        history.edit('Step $step');
      }
      expect(read().branches, 1);
      expect(editsAloneAre(() => history.edit('Edit Text')), isFalse);
      expect(read().branches, 0);
    });
  });

  test('two histories that read the same are the same to it, whichever lies '
      'between them: nothing read tells them apart', () {
    edits(open);
    expect(
      editsAloneAre(() {
        history.startedAnew();
        edits(open);
      }),
      isTrue,
    );
    undo(open.length);
    edits(open);
    final HistoryState before = read();
    history.goTo(before.steps.length - 1);
    expect(read(), before);
    expect(editsAloneMade(read(), before: before), isTrue);
  });
}
