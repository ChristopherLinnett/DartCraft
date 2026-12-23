// How a big composition's slices are read during a burst of calls: a slice whose last reply was
// longer than the document's budget is read only by a round with no round waiting behind it.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/expectations.dart';
import '../support/reads.dart';
import '../support/recorded_engine.dart';
import '../support/recording_transport.dart';
import '../support/reply_changes.dart';

const String readProperty =
    'get_property {"comp":1,"layer":"@1005","path":"transform/opacity"}';

/// The reply line of the recorded composition with [count] layers, whose text is made [length]
/// characters long, when one is given, by the name of its first layer.
String composition(int count, {int? length}) {
  final String line = withLayers(recorded('facts.fields.2.get_comp'), count);
  if (length == null) {
    return line;
  }
  final int missing = length - textOf(line).length;
  if (missing < 0) {
    throw TestFailure('$count layers are longer than $length already');
  }
  return withField(line, <Object>[
    'layers',
    0,
    'name',
  ], 'Layer 1${'x' * missing}');
}

/// The reply line of the recorded opacity with [value] as its value, as that of the layer [layer].
String opacity(double value, {int layer = 1005}) => onLayer(
  withField(recorded('b2facts.stale.0.get_property'), <Object>['value'], value),
  layer,
);

final Map<int, String> _afterFrame = <int, String>{};

/// A drag as a UI library outside this package writes one, with nothing but the document: it
/// begins, makes one call a frame, and ends.
final class Drag {
  /// A drag of the opacity of the layer 1005 in the document's first composition.
  Drag(this.document);

  /// The document the drag edits.
  final EffectsDocument document;

  Completer<void>? _ended;

  /// The gesture begins: every call until [end] is one burst.
  void begin() {
    final Completer<void> ended = _ended = Completer<void>();
    unawaited(document.burst(() => ended.future));
  }

  /// One frame of the gesture, which is one call.
  Future<void> move(double value) => document.engine.set(
    path: 'transform/opacity',
    layer: const ItemReference.number(1005),
    comp: const ItemReference.number(1),
    value: value,
  );

  /// The gesture ends, or is cancelled.
  void end() {
    _ended?.complete();
    _ended = null;
  }
}

void main() {
  late Harness h;
  late DocumentSlice<CompositionLayers> layers;
  late DocumentSlice<PropertyState> property;
  late Calls layerCalls;

  /// Listens to the layers of a composition answered with [line], and to one property of it.
  Future<void> listen(String line) async {
    h = Harness();
    h.engine
      ..composition(line)
      ..property(opacity(0), comp: 1, layer: 1005, path: 'transform/opacity');
    layers = h.document.composition(1).layers;
    property = h.document
        .composition(1)
        .layer(1005)
        .property('transform/opacity');
    layerCalls = Calls(layers);
    Calls(property);
    await settle();
  }

  test('the budget is the reply of a composition of 250 layers, at the 477 '
      'bytes a layer the engine answers', () {
    expect(EffectsDocument.defaultHeavyReadLength, 119250);
    expect(EffectsDocument.defaultHeavyReadLength, 250 * 477);
    // A thousand of the recorded layers are well over it.
    expect(
      textOf(composition(1000)).length,
      greaterThan(3 * EffectsDocument.defaultHeavyReadLength),
    );
  });

  test(
    'a burst of edits in a composition of 1,000 layers reads the layers '
    'once, when it ends, while every round of it reads the other slices',
    () async {
      final String big = composition(1000);
      expect(
        textOf(big).length,
        greaterThan(EffectsDocument.defaultHeavyReadLength),
      );
      await listen(big);
      expect(h.rounds, <List<String>>[
        // Nothing was known of the composition's size before its first read.
        <String>[
          ...eagerReads,
          'get_project {}',
          readComposition,
          readProperty,
        ],
      ]);
      expect(layers.value!.layers, hasLength(1000));

      h.transport.holdLines = true;
      bool refreshed = false;
      final List<Object?> shown = <Object?>[];
      for (int call = 1; call <= 100; call++) {
        // Each edit sets the property, and the last one also renames a layer.
        h.engine.property(
          opacity(call.toDouble()),
          comp: 1,
          layer: 1005,
          path: 'transform/opacity',
        );
        if (call == 100) {
          h.engine.composition(
            withField(big, <Object>['layers', 499, 'name'], 'Renamed'),
          );
        }
        await h.document.engine.exec('a.command');
        await settle();
        if (call == 50) {
          unawaited(h.document.refresh().then((_) => refreshed = true));
        }
        expect(h.transport.held, hasLength(1), reason: 'one round in flight');
        if (call % 10 == 0 && call < 100) {
          // The round in flight is answered while another waits behind it.
          h.transport.answerHeld();
          await settle();
          shown.add(property.value!.value);
          expect(
            property.value!.value,
            call.toDouble(),
            reason: 'stays current',
          );
        }
      }
      expect(shown, hasLength(9));
      expect(
        h.rounds.skip(1),
        everyElement(<String>[...eagerReads, 'get_project {}', readProperty]),
        reason: 'no round of the burst read the layers',
      );
      expect(layers.value!.layers[499].name, 'Layer 500');
      expect(layerCalls.count, 1);
      expect(refreshed, isFalse);

      // The burst is over. The round in flight still has the one behind it that the last calls
      // asked for, so it leaves the layers to that one too.
      h.transport.answerHeld();
      await settle();
      expect(h.rounds.last, <String>[
        ...eagerReads,
        'get_project {}',
        readProperty,
      ]);
      // That one is the last: it has none behind it, and reads the layers after everything else.
      h.transport.answerHeld();
      await settle();
      expect(h.rounds.last, <String>[readComposition]);
      expect(
        refreshed,
        isFalse,
        reason: 'the layers are not as new as the ask',
      );
      expect(layers.value!.layers[499].name, 'Layer 500');
      h.transport.answerHeld();
      await settle();
      expect(h.transport.held, isEmpty);
      expect(
        h.rounds.where((List<String> round) => round.contains(readComposition)),
        hasLength(2),
        reason: 'the first round of all, and the burst\'s last',
      );
      expect(h.rounds, hasLength(13));
      expect(
        layers.value,
        parse(
          const ReadComposition(1),
          withField(big, <Object>['layers', 499, 'name'], 'Renamed'),
        ).layers,
      );
      expect(layerCalls.count, 2);
      expect(property.value!.value, 100.0);
      expect(refreshed, isTrue);
      h.expectAllAnswered();
    },
  );

  test('a lone edit reads a big composition after everything else, in a line '
      'of its own', () async {
    final String big = composition(1000);
    await listen(big);
    h.engine.composition(
      withField(big, <Object>['layers', 0, 'name'], 'Renamed'),
    );
    await h.edit();
    expect(h.rounds.skip(1), <List<String>>[
      <String>[...eagerReads, 'get_project {}', readProperty],
      <String>[readComposition],
    ]);
    expect(layers.value!.layers.first.name, 'Renamed');
    expect(h.document.error.value, isNull);
  });

  test('a composition whose reply is the budget long is read by every round, '
      'and one a character longer is not', () async {
    // The most layers that fit, with a name that fills what is left of the budget.
    int count = 200;
    while (textOf(composition(count + 1)).length <=
        EffectsDocument.defaultHeavyReadLength) {
      count++;
    }
    for (final (int over, bool everyRound) in <(int, bool)>[
      (0, true),
      (1, false),
    ]) {
      final String line = composition(
        count,
        length: EffectsDocument.defaultHeavyReadLength + over,
      );
      expect(
        textOf(line).length,
        EffectsDocument.defaultHeavyReadLength + over,
        reason: 'a reply of exactly that length',
      );
      await listen(line);
      h.transport.holdLines = true;
      await h.edit();
      await h.edit();
      expect(h.rounds.last, <String>[
        ...eagerReads,
        'get_project {}',
        if (everyRound) readComposition,
        readProperty,
      ], reason: '$over over the budget');
      while (h.transport.held.isNotEmpty) {
        h.transport.answerHeld();
        await settle();
      }
      expect(
        h.rounds.where((List<String> round) => round.contains(readComposition)),
        hasLength(everyRound ? 3 : 2),
        reason: 'two rounds followed the first: $over over the budget',
      );
    }
  });

  test(
    'a big composition that closes during a round is not read after it',
    () async {
      final String big = composition(1000);
      await listen(big);
      // The project lists no composition any more.
      h.engine.project(recorded('facts.reopen.8.get_project'));
      await h.edit();
      expect(layers.isClosed, isTrue);
      expect(h.rounds.last, <String>[
        ...eagerReads,
        'get_project {}',
        readProperty,
      ], reason: 'no second line was sent for what closed');
    },
  );

  test('a round whose first line fails still reads the big composition, and '
      'the first failure is the document\'s', () async {
    final String big = composition(1000);
    await listen(big);
    h.engine.state(asToolResult('{"state":7}'));
    await h.edit();
    expect(h.rounds.last, <String>[readComposition]);
    expect(
      h.document.error.value,
      internalError(
        '`get_state`: the engine replied with a number for `state` where an '
        'object was expected',
      ),
    );
    expect(layers.error.value, isNull);
  });

  test(
    'a burst of edits made one after the other, each awaited, reads the '
    'layers of a composition of 1,000 layers once, when the last is answered',
    () async {
      final String big = composition(1000);
      await listen(big);
      for (int call = 1; call <= 100; call++) {
        h.engine.property(
          opacity(call.toDouble()),
          comp: 1,
          layer: 1005,
          path: 'transform/opacity',
        );
        if (call == 100) {
          h.engine.composition(
            withField(big, <Object>['layers', 499, 'name'], 'Renamed'),
          );
        }
        // Nothing waits here for the round after the call: the next call is made at once.
        await h.document.engine.exec('a.command');
      }
      await h.document.refresh();
      expect(
        h.rounds.where((List<String> round) => round.contains(readComposition)),
        hasLength(2),
        reason: 'the first round of all, and one when the burst was over',
      );
      expect(h.rounds.last, <String>[readComposition]);
      expect(layers.value!.layers[499].name, 'Renamed');
      expect(property.value!.value, 100.0);
      expect(layerCalls.count, 2);
      h.expectAllAnswered();
    },
  );

  group('a drag of thirty calls a frame apart, each answered and read before '
      'the next is made, as a UI library outside this package makes one,', () {
    late String big;
    late Drag drag;

    /// The composition as the engine holds it after the frame [frame] of the drag: its first
    /// layer named for that frame. Each is built once for all the tests of the group.
    String after(int frame) => _afterFrame[frame] ??= withField(big, <Object>[
      'layers',
      0,
      'name',
    ], 'Frame $frame');

    setUp(() async {
      big = composition(1000);
      await listen(big);
      drag = Drag(h.document);
    });

    /// Makes [frames] frames of the drag, each changing the property and the composition, and
    /// lets the round after each end.
    Future<void> frames(int frames, {int from = 1}) async {
      for (int frame = from; frame < from + frames; frame++) {
        h.engine
          ..property(
            opacity(frame.toDouble()),
            comp: 1,
            layer: 1005,
            path: 'transform/opacity',
          )
          ..composition(after(frame));
        await drag.move(frame.toDouble());
        await settle();
        expect(property.value!.value, frame.toDouble(), reason: 'frame $frame');
      }
    }

    /// What a refresh asked for now is answered with once every round asked for has ended, or
    /// nothing while it waits: a refresh that waits for what will not come is then a failure in
    /// words, and not a test that runs out of time.
    Future<List<RefreshOutcome>> refreshed() async {
      final List<RefreshOutcome> answers = <RefreshOutcome>[];
      unawaited(h.document.refresh().then(answers.add));
      await settle();
      return answers;
    }

    /// How many rounds read the composition, the first round of all not counted.
    int bigReads() =>
        h.rounds
            .where((List<String> round) => round.contains(readComposition))
            .length -
        1;

    test('outside burst is followed by the big read after every call: thirty '
        'of them, and the last frame is shown at the end', () async {
      await frames(30);
      expect(bigReads(), 30);
      expect(layers.value!.layers.first.name, 'Frame 30');
      expect(property.value!.value, 30.0);
      expect(layerCalls.count, 31);
      h.expectAllAnswered();
    });

    test('inside burst is followed by the big read once, when it ends: every '
        'round of it reads the other slices, and the last frame is shown at '
        'the end', () async {
      drag.begin();
      await frames(30);
      // A refresh asked for while the burst is open is answered by the round it asks for, and
      // says that the layers were left for the burst's end.
      expect(await refreshed(), <RefreshOutcome>[RefreshOutcome.leftForBurst]);
      expect(
        h.rounds.skip(1),
        everyElement(<String>[...eagerReads, 'get_project {}', readProperty]),
        reason: 'no round inside the burst read the layers',
      );
      expect(h.rounds, hasLength(32), reason: 'one for each call and the ask');
      expect(bigReads(), 0);
      expect(layers.value!.layers.first.name, 'Layer 1', reason: 'as before');

      drag.end();
      await settle();
      expect(h.rounds.skip(32), <List<String>>[
        <String>[...eagerReads, 'get_project {}', readProperty],
        <String>[readComposition],
      ]);
      expect(bigReads(), 1);
      expect(layers.value!.layers.first.name, 'Frame 30');
      // Once the burst has ended a refresh reads everything, and says so.
      expect(await refreshed(), <RefreshOutcome>[
        RefreshOutcome.readEverything,
      ]);
      expect(bigReads(), 2);
      expect(property.value!.value, 30.0);
      expect(layerCalls.count, 2);
      h.expectAllAnswered();
    });

    test(
      'whose code throws inside the burst ends the burst with what it '
      'threw: the big read follows, and the next call is no part of it',
      () async {
        const GpuException failure = GpuException('d', message: 'm');
        final Future<void> gesture = h.document.burst(() async {
          await frames(3);
          throw failure;
        });
        await expectLater(gesture, throwsA(same(failure)));
        await settle();
        expect(bigReads(), 1, reason: 'the burst ended as it failed');
        expect(layers.value!.layers.first.name, 'Frame 3');
        await frames(1, from: 4);
        expect(bigReads(), 2, reason: 'a call after it is read as any other');
        expect(layers.value!.layers.first.name, 'Frame 4');
      },
    );

    test('that never ends its burst keeps nobody waiting: the layers stay as '
        'they were, every other slice stays current, and each refresh is '
        'answered by its own round with what was left', () async {
      drag.begin();
      await frames(30);
      // The gesture's code went away without ending the burst.
      expect(await refreshed(), <RefreshOutcome>[RefreshOutcome.leftForBurst]);
      await frames(3, from: 31);
      expect(await refreshed(), <RefreshOutcome>[RefreshOutcome.leftForBurst]);
      expect(bigReads(), 0);
      expect(layers.value!.layers.first.name, 'Layer 1');
      expect(property.value!.value, 33.0);
      expect(h.document.error.value, isNull);
      expect(h.transport.lines, hasLength(1 + 33 + 2));
      await h.document.dispose();
      expect(await refreshed(), <RefreshOutcome>[
        RefreshOutcome.disposed,
      ], reason: 'nothing is read');
    });

    test('whose code awaits a refresh inside its own burst is answered and '
        'goes on: the burst ends, and the big read follows', () async {
      final List<RefreshOutcome> answers = <RefreshOutcome>[];
      bool ended = false;
      unawaited(
        h.document
            .burst(() async {
              for (int frame = 1; frame <= 3; frame++) {
                await frames(1, from: frame);
                answers.add(await h.document.refresh());
              }
            })
            .then((_) => ended = true),
      );
      // Time enough for the three frames, were none of them kept waiting.
      for (int turn = 0; turn < 20 && !ended; turn++) {
        await settle();
      }
      expect(ended, isTrue, reason: 'the burst waited for its own refresh');
      await settle();
      expect(
        answers,
        List<RefreshOutcome>.filled(3, RefreshOutcome.leftForBurst),
      );
      expect(bigReads(), 1, reason: 'when the burst ended, and not before');
      expect(h.rounds.last, <String>[readComposition]);
      expect(layers.value!.layers.first.name, 'Frame 3');
      expect(property.value!.value, 3.0);
      expect(await refreshed(), <RefreshOutcome>[
        RefreshOutcome.readEverything,
      ]);
    });

    test('whose refresh is asked for while a call is unanswered too is '
        'answered by its own round all the same: no round before the '
        'burst\'s end reads more', () async {
      drag.begin();
      await frames(1);
      h.transport.holdRequests = true;
      unawaited(drag.move(2));
      expect(await refreshed(), <RefreshOutcome>[RefreshOutcome.leftForBurst]);
      expect(h.transport.heldRequests, hasLength(1), reason: 'unanswered');
      expect(bigReads(), 0);
      h.transport.answerHeldRequest();
      await settle();
      drag.end();
      await settle();
      expect(bigReads(), 1);
    });

    test('inside two bursts that overlap is followed by the big read when the '
        'last of them ends, and not when the first does', () async {
      final Drag other = Drag(h.document);
      drag.begin();
      await frames(10);
      other.begin();
      await frames(10, from: 11);
      drag.end();
      await settle();
      expect(bigReads(), 0, reason: 'the other burst is open');
      expect(layers.value!.layers.first.name, 'Layer 1');
      await frames(10, from: 21);
      other.end();
      await settle();
      expect(bigReads(), 1);
      expect(layers.value!.layers.first.name, 'Frame 30');
      expect(property.value!.value, 30.0);
      // Ending a burst twice, or one that never began, does nothing.
      other.end();
      await settle();
      expect(bigReads(), 1);
    });

    test('inside a burst that is made inside another waits for the outer '
        'one', () async {
      bool innerEnded = false;
      final Completer<void> outer = Completer<void>();
      unawaited(h.document.burst(() => outer.future));
      await h.document.burst(() => frames(5));
      innerEnded = true;
      await settle();
      expect((innerEnded, bigReads()), (true, 0));
      outer.complete();
      await settle();
      expect(bigReads(), 1);
      expect(layers.value!.layers.first.name, 'Frame 5');
    });
  });

  test('a burst answers what its calls answer and fails with what they fail '
      'with, and is followed by a round either way', () async {
    h = Harness();
    expect(await h.document.burst(() async => 7), 7);
    await settle();
    expect(h.rounds, <List<String>>[eagerReads]);
    const GpuException failure = GpuException('d', message: 'm');
    await expectLater(
      h.document.burst<void>(() async => throw failure),
      throwsA(same(failure)),
    );
    await settle();
    expect(h.rounds, <List<String>>[eagerReads, eagerReads]);
  });

  group('a document made with another length holds to that one:', () {
    test('it says which, and one made with none says the default', () {
      expect(Harness(heavyReadLength: 1000).document.heavyReadLength, 1000);
      // Made by the constructor alone: the harness hands every argument on by name.
      expect(
        EffectsDocument(RecordingTransport()).heavyReadLength,
        EffectsDocument.defaultHeavyReadLength,
      );
    });

    test('one below 0 is no length, and is refused by its name', () {
      for (final int below in <int>[-1, -5]) {
        expect(
          () => EffectsDocument(RecordingTransport(), heavyReadLength: below),
          throwsA(
            refusedArgument('heavyReadLength is $below: a length is 0 or more'),
          ),
        );
      }
      expect(
        EffectsDocument(
          RecordingTransport(),
          heavyReadLength: 0,
        ).heavyReadLength,
        0,
      );
    });

    test('a shorter one leaves a composition of seven layers to the last '
        'round', () async {
      h = Harness(heavyReadLength: 1000);
      expect(
        textOf(recorded('facts.fields.2.get_comp')).length,
        greaterThan(1000),
      );
      Calls(h.document.composition(1).layers);
      await settle();
      await h.edit();
      expect(h.rounds.skip(1), <List<String>>[
        <String>[...eagerReads, 'get_project {}'],
        <String>[readComposition],
      ]);
    });

    test('one no reply reaches has every round read a composition of 1,000 '
        'layers with everything else', () async {
      h = Harness(heavyReadLength: 1 << 40);
      h.engine.composition(composition(1000));
      Calls(h.document.composition(1).layers);
      await settle();
      await h.edit();
      expect(h.rounds.last, <String>[
        ...eagerReads,
        'get_project {}',
        readComposition,
      ]);
    });

    test('0 leaves every slice of a composition, a layer or a property '
        'that was read before to the last round, and never the project or '
        'a first read', () async {
      h = Harness(heavyReadLength: 0);
      const String readOpacity =
          'get_property {"comp":1,"layer":"@43","path":"transform/opacity"}';
      h.engine.property(
        opacity(1, layer: 43),
        comp: 1,
        layer: 43,
        path: 'transform/opacity',
      );
      Calls(h.document.project);
      Calls(h.document.composition(1).layers);
      Calls(h.document.composition(1).layer(43).property('transform/opacity'));
      await settle();
      expect(h.rounds, <List<String>>[
        // Nothing was read before, so nothing is left to a second line.
        <String>[...eagerReads, 'get_project {}', readComposition, readOpacity],
      ]);
      await h.edit();
      expect(h.rounds.skip(1), <List<String>>[
        <String>[...eagerReads, 'get_project {}'],
        <String>[readComposition, readOpacity],
      ]);
    });
  });

  test(
    'a round is not the last while a call that can change the document is '
    'unanswered: the round that call asks for reads the big composition',
    () async {
      final String big = composition(1000);
      await listen(big);
      final int before = h.transport.lines.length;
      h.transport.holdRequests = true;
      bool answered = false;
      bool refreshed = false;
      bool read = false;
      // A read of the bridge's own, unanswered too, says nothing of a round to come.
      unawaited(
        h.document.engine
            .get(path: 'p', layer: const ItemReference.number(1))
            .then((_) => read = true),
      );
      unawaited(
        h.document.engine.exec('a.command').then((_) => answered = true),
      );
      unawaited(h.document.refresh().then((_) => refreshed = true));
      await settle();
      expect(h.transport.heldRequests, hasLength(2));
      expect(
        h.rounds.skip(before),
        <List<String>>[
          <String>[...eagerReads, 'get_project {}', readProperty],
        ],
        reason: 'the round ended without the layers, which it left to the next',
      );
      expect((answered, refreshed), (false, false));

      // The read is answered: nothing follows it.
      h.transport.answerHeldRequest();
      await settle();
      expect(read, isTrue);
      expect(h.rounds.skip(before), hasLength(1));
      expect(refreshed, isFalse);

      // The call is answered, and asks for its round: the last for now.
      h.engine.composition(
        withField(big, <Object>['layers', 0, 'name'], 'Renamed'),
      );
      h.transport.answerHeldRequest();
      await settle();
      expect(h.rounds.skip(before + 1), <List<String>>[
        <String>[...eagerReads, 'get_project {}', readProperty],
        <String>[readComposition],
      ]);
      expect((answered, refreshed), (true, true));
      expect(layers.value!.layers.first.name, 'Renamed');
    },
  );
}
