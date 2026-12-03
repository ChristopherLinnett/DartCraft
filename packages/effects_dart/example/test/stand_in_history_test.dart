// The stand-in of the engine's undo history lists what the engine lists. Each listing below is what
// the engine's own command line answered `edit.history.list` with after the same calls, at the pin's
// engine: its branches, and its states in order, `>` before one for each branch it lies in, `*` after
// the one the document is in and `+` after one a redo reaches.

import 'package:flutter_test/flutter_test.dart';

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
