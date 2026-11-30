// The model the timeline's tests run over, held to the engine: the session of the timeline's
// controller that the engine's own command line recorded is run through it, command by command, and
// what it answers, and what it answers a round's reads with after each, is what the engine did.

import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'timeline_fake.dart';

/// The recorded session, which the package's tests of the controller run over.
const String session = '../test/fixtures/ct.timeline';

/// The lines of the session's file [name], decoded.
List<Map<String, Object?>> linesOf(String name) => <Map<String, Object?>>[
  for (final String line in File('$session.$name.jsonl').readAsLinesSync())
    jsonDecode(line) as Map<String, Object?>,
];

void main() {
  test('the model answers what the engine answered', () {
    final List<Map<String, Object?>> steps = linesOf('steps');
    final List<Map<String, Object?>> replies = linesOf('replies');
    final FakeComposition fake =
        FakeComposition(<FakeLayer>[
            FakeLayer(52, 'C'),
            FakeLayer(28, 'B'),
            FakeLayer(4, 'A'),
          ])
          ..selected = <int>[52]
          ..timeSet = 4
          // The session's other composition and its layer took the numbers up to it.
          ..nextLayer = 100;

    // No row is reordered above another by the other's id.
    const Set<String> notMade = <String>{
      'case: reorder above a layer',
      'case: refused: above itself',
    };
    final List<String> held = <String>[];
    final int first = steps.indexWhere(
      (Map<String, Object?> step) => step['method'] == 'ping',
    );
    bool made = true;
    for (int at = first; at < steps.length; at++) {
      if (steps[at]['method'] == 'ping') {
        // From here on the session locks a layer, and then opens another composition: no model of
        // a timeline does.
        if (steps[at]['id'] == 'setup: lock A') break;
        final String name = steps[at]['id']! as String;
        made = !notMade.contains(name);
        if (made) held.add(name);
        continue;
      }
      if (!made) continue;
      final Map<String, Object?> call =
          steps[at]['params']! as Map<String, Object?>;
      final Map<String, Object?> arguments =
          call['arguments']! as Map<String, Object?>;
      final Map<String, Object?> result =
          replies[at]['result']! as Map<String, Object?>;
      final String text =
          ((result['content']! as List<Object?>).single!
                  as Map<String, Object?>)['text']!
              as String;
      final String where = '${held.last}, line ${at + 1}';
      final String tool = call['name']! as String;
      if (tool != EngineTools.commandRun ||
          arguments['id'] == EngineCommandIds.jobsList) {
        Object? engine = jsonDecode(text);
        Object? given = fake.read(tool, arguments);
        // What the session holds beside the one composition: the steps that made it, and the
        // project's other items.
        switch (tool) {
          case EngineTools.getState:
            engine = (engine! as Map<String, Object?>)['state'];
            given = (given! as Map<String, Object?>)['state'];
            const List<String> figures = <String>[
              'active_comp',
              'selected_layers',
              'times',
            ];
            given = <String, Object?>{
              for (final String figure in figures)
                figure: (given! as Map<String, Object?>)[figure],
            };
          case EngineTools.history:
            // Six steps made the session's compositions.
            engine = (engine! as Map<String, Object?>)['current'];
            given = fake.steps + 6;
          case EngineTools.getProject:
            continue;
        }
        expectSaid(given, engine, where);
        continue;
      }
      final String command = arguments['id']! as String;
      final Map<String, Object?> params =
          arguments['params']! as Map<String, Object?>;
      Object? answered;
      try {
        answered = fake.run(command, <String, Object?>{
          ...params,
          if (params['steps'] case final List<Object?> batch)
            'steps': <RunStep>[
              for (final Object? step in batch)
                RunStep(
                  (step! as Map<String, Object?>)['command']! as String,
                  params:
                      (step as Map<String, Object?>)['params']!
                          as Map<String, Object?>,
                ),
            ],
        });
      } on CraftException catch (refusal) {
        expect(result['isError'], isTrue, reason: where);
        expect(refusal.message, text, reason: where);
        continue;
      }
      expect(result['isError'], isNot(isTrue), reason: where);
      expectSaid(answered, jsonDecode(text), where);
    }
    expect(held, hasLength(13));
  });

  test('a step is folded into the one before, and into no other', () {
    final FakeComposition fake = FakeComposition.named(<String>['A']);
    void move(double by, String merge) =>
        fake.run(EngineCommandIds.layerTiming, <String, Object?>{
          'layers': <int>[4],
          'delta': by,
          'merge': merge,
          'comp': FakeComposition.id,
        });
    move(1, 'one');
    expect(fake.steps, 1);
    move(1, 'one');
    // The two calls are the one step the engine folds them into.
    expect(fake.steps, 1);
    move(1, 'another');
    // The key of a step further back folds nothing: the engine folded only the step before.
    move(1, 'one');
    expect(fake.steps, 3);
    expect(fake.layer(4).inPoint, 4);
  });

  test('a batch is taken back whole when a step of it is refused', () {
    final FakeComposition fake = FakeComposition.named(<String>['A']);
    late Object? refusal;
    try {
      fake.run(EngineCommandIds.engineBatch, <String, Object?>{
        'label': 'Two Moves',
        'steps': <RunStep>[
          RunStep(
            EngineCommandIds.layerTiming,
            params: <String, Object?>{
              'layers': <int>[4],
              'delta': 2,
              'comp': FakeComposition.id,
            },
          ),
          RunStep(
            EngineCommandIds.layerTiming,
            params: <String, Object?>{
              'layers': <int>[999],
              'delta': 1,
              'comp': FakeComposition.id,
            },
          ),
        ],
      });
    } on CraftException catch (failure) {
      refusal = failure;
    }
    // The engine answers the refusal and keeps nothing of the batch: what the step before the
    // refused one had moved is moved back with it, and no step of the history is made.
    expect(
      (refusal! as CraftException).message,
      'step 2 (layer.timing): no layer 999 (use a layer id, "#n" or a name from '
      'comp.info); the batch was rolled back (nothing changed)',
    );
    expect(fake.steps, 0);
    expect(fake.layer(4).inPoint, 0);
  });

  test('the undo of the state a project starts in is refused, as the engine refuses it', () {
    final FakeComposition fake = FakeComposition.named(<String>['A']);
    late Object? refusal;
    try {
      fake.run(EngineCommandIds.editUndo, <String, Object?>{});
    } on CraftException catch (failure) {
      refusal = failure;
    }
    expect(
      (refusal! as CraftException).message,
      'command `edit.undo` is not available right now: nothing to undo',
    );
    expect(fake.steps, 0);
  });

  test(
    'a figure the model gives that the engine names not is a difference',
    () {
      // The model leaves figures out that no timeline reads, which is agreement. What it gives has to
      // be there: read against a figure the engine leaves out it agrees with nothing.
      expect(
        () => expectSaid(
          <String, Object?>{'in': 1.0, 'shy': null},
          <String, Object?>{'in': 1.0},
          'a layer',
        ),
        throwsA(isA<TestFailure>()),
      );
      expectSaid(
        <String, Object?>{'in': 1.0},
        <String, Object?>{'in': 1.0},
        'a layer',
      );
    },
  );
}
