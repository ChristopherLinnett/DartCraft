// The stand-in of the engine's undo history lists what the engine lists. Each listing below is what
// the engine's own command line answered `edit.history.list` with after the same calls, at the pin's
// engine: its branches, and its states in order, `>` before one for each branch it lies in, `*` after
// the one the document is in and `+` after one a redo reaches.

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/sent_params.dart';
import '../integration_test/recorded_refusals.dart' show recordedAs;
import 'stand_in_engine.dart';

void main() {
  String listed(StandInHistory history) {
    final Map<String, Object?> listing = history.listing;
    return '${listing['branches']}: ${<String>[for (final Object? state in listing['states']! as List<Object?>)
      if (state case {'label': final String label, 'depth': final int depth, 'current': final bool current, 'future': final bool future}) '${'>' * depth}$label${current ? '*' : ''}${future ? '+' : ''}'].join(', ')}';
  }

  test('an undo, an edit after it, a second branch from one state, and jumps between them', () {
    final StandInHistory history = StandInHistory(<String>['Original'])
      ..edit('New Composition')
      ..edit('New Text Layer');
    expect(listed(history), '0: Original, New Composition, New Text Layer*');

    expect(history.undo(), 'New Text Layer');
    expect(listed(history), '0: Original, New Composition*, New Text Layer+');

    history.edit('New Solid');
    expect(
      listed(history),
      '1: Original, New Composition, New Solid*, >New Text Layer',
    );

    history
      ..edit('New Null Object')
      ..undo()
      ..undo();
    expect(
      listed(history),
      '1: Original, New Composition*, New Solid+, New Null Object+, '
      '>New Text Layer',
    );

    history.edit('New Text Layer');
    expect(
      listed(history),
      '2: Original, New Composition, New Text Layer*, >New Text Layer, '
      '>New Solid, >New Null Object',
    );

    expect(history.goTo(4), 'New Solid');
    expect(
      listed(history),
      '2: Original, New Composition, New Solid*, New Null Object+, '
      '>New Text Layer, >New Text Layer',
    );

    expect(history.redo(), 'New Null Object');
    expect(
      listed(history),
      '2: Original, New Composition, New Solid, New Null Object*, '
      '>New Text Layer, >New Text Layer',
    );

    expect(history.goTo(0), 'Original');
    expect(
      listed(history),
      '2: Original*, New Composition+, New Solid+, New Null Object+, '
      '>New Text Layer, >New Text Layer',
    );

    expect(history.goTo(5), 'New Text Layer');
    expect(
      listed(history),
      '2: Original, New Composition, New Text Layer*, >New Solid, '
      '>New Null Object, >New Text Layer',
    );
  });

  test('a call that names the state the history must stand at is refused, '
      'changing nothing, where it stands elsewhere; a jump names its state by '
      'its id; and no state is given an id another had', () {
    final StandInHistory history = StandInHistory(<String>['Original'])
      ..edit('New Solid');
    String idOf(int place) =>
        ((history.listing['states']! as List<Object?>)[place]!
                as Map<String, Object?>)['id']!
            as String;
    final String original = idOf(0);
    final String solid = idOf(1);
    // The engine's words for a refusal of the call's parameters name the refusal the recordings
    // hold the SDKs giving, the states' ids among them: the stand-in counts its states from its
    // first as a fresh engine does.
    Matcher refusedIn(String command, String reason) => throwsA(
      recordedAs(command, 'invalid parameters for `$command`: $reason'),
    );

    for (final (String command, SentParams params) in <(String, SentParams)>[
      (
        EngineCommandIds.editUndo,
        SentParams(<String, Object?>{EditUndoKeys.expect: original}),
      ),
      (
        EngineCommandIds.editRedo,
        SentParams(<String, Object?>{EditRedoKeys.expect: original}),
      ),
      (
        EngineCommandIds.editHistoryGoto,
        SentParams(<String, Object?>{
          EditHistoryGotoKeys.id: original,
          EditHistoryGotoKeys.expect: original,
        }),
      ),
    ]) {
      expect(
        () => history.command(command, params),
        refusedIn(command, StandInHistory.elsewhere(original, solid)),
      );
      expect(listed(history), '0: Original, New Solid*');
    }
    expect(
      () => history.command(
        EngineCommandIds.editHistoryGoto,
        SentParams(<String, Object?>{EditHistoryGotoKeys.id: 'sNone'}),
      ),
      refusedIn(EngineCommandIds.editHistoryGoto, 'no history state `sNone`'),
    );
    expect(
      history.command(
        EngineCommandIds.editHistoryGoto,
        SentParams(<String, Object?>{
          EditHistoryGotoKeys.id: original,
          EditHistoryGotoKeys.expect: solid,
        }),
      ),
      <String, Object?>{'label': 'Original'},
    );
    expect(listed(history), '0: Original*, New Solid+');
    // A state made where another was undone gets an id of its own, and the one left on a branch
    // keeps its own.
    history.edit('New Solid');
    expect(listed(history), '1: Original, New Solid*, >New Solid');
    expect(
      <String>[idOf(0), idOf(1), idOf(2)],
      <Object>[original, isNot(anyOf(original, solid)), solid],
    );
  });

  test('past the steps the engine keeps, each edit drops the oldest, and a '
      'branch goes with the state it grew from', () {
    final StandInHistory history = StandInHistory(<String>['Original'])
      ..edit('New Composition')
      ..edit('New Text Layer')
      ..undo()
      ..edit('New Solid');
    for (int edits = 0; edits < 30; edits++) {
      history.edit('New Null Object');
    }
    final String nulls = List<String>.filled(30, 'New Null Object').join(', ');
    expect(
      listed(history),
      '1: Original, New Composition, New Solid, $nulls*, >New Text Layer',
    );
    history.edit('New Null Object');
    expect(
      listed(history),
      '1: Original, New Solid, $nulls, New Null Object*, >New Text Layer',
    );
    history.edit('New Null Object');
    expect(
      listed(history),
      '0: Original, $nulls, New Null Object, New Null Object*',
    );
  });
}
