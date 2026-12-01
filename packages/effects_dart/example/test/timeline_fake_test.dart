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

/// Runs the session's [steps] through the model, holds each of its answers to the one of [replies]
/// that the engine gave, and answers the names of the cases it held.
Future<List<String>> replay(
  List<Map<String, Object?>> steps,
  List<Map<String, Object?>> replies,
) async {
  expect(replies, hasLength(steps.length));
  final FakeComposition fake =
      FakeComposition(<FakeLayer>[
          FakeLayer(52, 'C'),
          FakeLayer(28, 'B'),
          FakeLayer(4, 'A'),
        ])
        ..selected = <int>[52]
        ..time = 4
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
    final String where = '${held.last}, line ${at + 1}';
    final String tool = call['name']! as String;

    /// This line's reply, judged whole before anything else is read of it: it answers the step
    /// of its own line, and to no other; the engine refused it exactly when [refused] says the
    /// model was refused; and what it holds is weighed against what the model answered — a
    /// refusal by the words it says, an answer by [agreement], which by default is every figure
    /// the model gives.
    void judge({
      required Object? given,
      bool refused = false,
      void Function(Object? given, Object? engine, String where) agreement =
          expectSaid,
    }) {
      // What is read of a reply is read as the answer to this request, and to no other.
      expect(replies[at]['id'], steps[at]['id'], reason: 'line ${at + 1}');
      final Map<String, Object?> result =
          replies[at]['result']! as Map<String, Object?>;
      expect(
        result['isError'],
        refused ? isTrue : isNot(isTrue),
        reason: 'line ${at + 1}',
      );
      final String text =
          ((result['content']! as List<Object?>).single!
                  as Map<String, Object?>)['text']!
              as String;
      if (refused) {
        expect(given, text, reason: where);
        return;
      }
      agreement(given, jsonDecode(text), where);
    }

    if (tool != EngineTools.commandRun ||
        arguments['id'] == EngineCommandIds.jobsList) {
      final Object? given = await fake.read(tool, arguments);
      // What the session holds beside the one composition: the steps that made it, and the
      // project's other items.
      switch (tool) {
        case EngineTools.getState:
          judge(
            given: (given! as Map<String, Object?>)['state'],
            agreement: sayState,
          );
        case EngineTools.history:
          // Six steps made the session's compositions.
          judge(
            given: fake.steps + 6,
            agreement: (Object? model, Object? engine, String where) => expect(
              model,
              (engine! as Map<String, Object?>)['current'],
              reason: where,
            ),
          );
        case EngineTools.getProject:
          // What the project says of this run — where it is saved, whether it is dirty — the
          // model answers none of it; the reply is judged its id, its status and a payload.
          judge(given: given, agreement: nothingOfTheRun);
        default:
          judge(given: given);
      }
      continue;
    }
    final Map<String, Object?> params =
        arguments['params']! as Map<String, Object?>;
    Object? given;
    bool refused = false;
    try {
      given = fake.run(arguments['id']! as String, <String, Object?>{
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
      given = refusal.message;
      refused = true;
    }
    judge(given: given, refused: refused);
  }
  return held;
}

/// Whether the model's reading of the state, [given], agrees with the engine's [engine]: the
/// figures a timeline reads are compared as it reads them, and the composition the engine holds
/// active has its time compared whole — its presence on each side with its value, so a model
/// answering no time where the engine answered one, or the other way about, is a difference.
/// The recording's other compositions stand aside by name: their entries in [engine] name those
/// compositions and no comparison is made of them.
void sayState(Object? given, Object? engine, String where) {
  final Map<String, Object?> model = given! as Map<String, Object?>;
  final Map<String, Object?> state =
      (engine! as Map<String, Object?>)['state']! as Map<String, Object?>;
  expectSaid(
    <String, Object?>{
      for (final String figure in const <String>[
        'active_comp',
        'selected_layers',
      ])
        figure: model[figure],
    },
    state,
    where,
  );
  final Map<String, Object?> engineTimes =
      state['times']! as Map<String, Object?>;
  final Map<String, Object?> modelTimes =
      model['times']! as Map<String, Object?>;
  final String active = '${state['active_comp']}';
  expect(
    <String, Object?>{
      for (final MapEntry<String, Object?> time in modelTimes.entries)
        if (time.key == active) time.key: time.value,
    },
    <String, Object?>{
      if (engineTimes.containsKey(active)) active: engineTimes[active],
    },
    reason: where,
  );
}

/// An agreement that weighs no figure: what the project says is of the run, and the reply being
/// there at all is all the model is held to.
void nothingOfTheRun(Object? given, Object? engine, String where) {}

/// Everything a round of a document reads of [fake].
Future<Map<String, Object?>> readsOf(FakeComposition fake) async =>
    <String, Object?>{
      for (final String tool in const <String>[
        EngineTools.getState,
        EngineTools.history,
        EngineTools.getProject,
        EngineTools.getComp,
      ])
        tool: await fake.read(tool, const <String, Object?>{}),
    };

void main() {
  test('the model answers what the engine answered', () async {
    expect(await replay(linesOf('steps'), linesOf('replies')), hasLength(13));
  });

  test(
    'a reply is the answer to the request it names, and to no other',
    () async {
      final List<Map<String, Object?>> replies = linesOf('replies');
      String? answerAt(int line) => switch (replies[line]['result']) {
        {'content': [{'text': final String text}]} => text,
        _ => null,
      };
      final List<Map<String, Object?>> steps = linesOf('steps');
      // Two answers that read alike, so that nothing but what each names tells them apart.
      bool answersNothing(int line) =>
          line < steps.length &&
          jsonEncode(steps[line]).contains(EngineCommandIds.layerTiming) &&
          answerAt(line) == 'null';
      final int first = <int>[
        for (int line = 0; line < steps.length; line++) line,
      ].firstWhere(answersNothing);
      final int second = <int>[
        for (int line = first + 1; line < steps.length; line++) line,
      ].firstWhere(answersNothing);
      final Map<String, Object?> swapped = replies[first];
      replies[first] = replies[second];
      replies[second] = swapped;
      await expectLater(
        replay(steps, replies),
        throwsA(
          isA<TestFailure>().having(
            (TestFailure failure) => failure.message,
            'message',
            contains('line ${first + 1}'),
          ),
        ),
      );
    },
  );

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

  test('a batch is taken back whole when a step of it is refused', () async {
    final FakeComposition fake = FakeComposition.named(<String>['A', 'B'])
      ..selected = <int>[4];
    fake.run(EngineCommandIds.timeSet, <String, Object?>{'time': 5});
    fake.run(EngineCommandIds.layerTiming, <String, Object?>{
      'layers': <int>[4],
      'delta': 1,
    });
    final Map<String, Object?> before = await readsOf(fake);
    final int nextLayer = fake.nextLayer;

    // Each step before the refused one changes another part of what the engine holds.
    final String refusal = refusalOf(
      () => fake.run(EngineCommandIds.engineBatch, <String, Object?>{
        'label': 'Many',
        'steps': <RunStep>[
          for (final (String command, Map<String, Object?> params)
              in <(String, Map<String, Object?>)>[
                (
                  EngineCommandIds.layerTiming,
                  <String, Object?>{
                    'layers': <int>[4],
                    'delta': 2,
                  },
                ),
                (
                  EngineCommandIds.editSplitLayer,
                  <String, Object?>{
                    'layers': <int>[28],
                  },
                ),
                (
                  EngineCommandIds.layerSelect,
                  <String, Object?>{
                    'layers': <int>[28],
                  },
                ),
                (EngineCommandIds.timeSet, <String, Object?>{'time': 7}),
                (
                  EngineCommandIds.layerArrange,
                  <String, Object?>{
                    'layers': <int>[4],
                    'index': 3,
                  },
                ),
                (
                  EngineCommandIds.fileSaveAs,
                  <String, Object?>{'path': '/other.ecproj'},
                ),
                (
                  EngineCommandIds.layerTiming,
                  <String, Object?>{
                    'layers': <int>[4, 999],
                    'delta': 1,
                  },
                ),
              ])
            RunStep(command, params: params),
        ],
      }),
    );
    expect(
      refusal,
      'step 7 (layer.timing): no layer 999 (use a layer id, "#n" or a name from '
      'comp.info); the batch was rolled back (nothing changed)',
    );
    expect(await readsOf(fake), before);
    expect(fake.nextLayer, nextLayer);
    // The next step is one of its own, over what stood before.
    fake.run(EngineCommandIds.layerTiming, <String, Object?>{
      'layers': <int>[4],
      'delta': 1,
    });
    expect(fake.steps, 2);
    expect(fake.layer(4).inPoint, 2);
  });

  test('an undo gives back the ids the step had taken', () {
    final FakeComposition fake = FakeComposition.named(<String>['A'])..time = 5;
    Object? split() =>
        fake.run(EngineCommandIds.editSplitLayer, <String, Object?>{
          'layers': <int>[4],
        });
    final Object? made = split();
    fake.run(EngineCommandIds.editUndo, <String, Object?>{});
    expect(split(), made);
  });

  test('a split gives no id a live layer holds', () {
    // The counter numbers from how many layers stand, and a test may write one down that sits
    // exactly where the counter then stands. It is live, so the half takes the next id instead.
    final FakeComposition fake = FakeComposition(<FakeLayer>[
      FakeLayer(27, 'Live'),
    ])..time = 5;
    expect(fake.nextLayer, 27);
    fake.run(EngineCommandIds.editSplitLayer, <String, Object?>{
      'layers': <int>[27],
    });
    expect(
      <int>{for (final FakeLayer layer in fake.layers) layer.id},
      hasLength(2),
      reason: 'the half took an id of its own, not the one a live layer holds',
    );
  });

  test('the fake holds its own of the layers a test hands it', () {
    final FakeLayer seed = FakeLayer(4, 'A');
    final FakeComposition fake = FakeComposition(<FakeLayer>[seed]);
    // A timing that names a missing layer beside a live one is refused; it moves neither the
    // layer the fake holds nor the one it was handed.
    expect(
      refusalOf(
        () => fake.run(EngineCommandIds.layerTiming, <String, Object?>{
          'layers': <int>[4, 999],
          'delta': 2,
        }),
      ),
      'no layer 999 (use a layer id, "#n" or a name from comp.info)',
    );
    expect(fake.layer(4).inPoint, 0);
    expect(
      seed.inPoint,
      0,
      reason:
          'the fake took its own copy in, so nothing moves it behind the fake',
    );
    // The setter takes its copies too, and what the fake gives out are its own: a test moves a
    // layer of the fake through the fake, which is how the engine's own layers are moved.
    final FakeLayer later = FakeLayer(5, 'B');
    fake.layers = <FakeLayer>[later];
    later.inPoint = 2;
    expect(fake.layer(5).inPoint, 0);
    fake.layer(5).outPoint = 8;
    expect(fake.layers.single.outPoint, 8);
  });

  test('a command the engine would not take is not answered as made', () async {
    final FakeComposition fake = FakeComposition.named(<String>['A'])
      ..selected = <int>[4];
    final Map<String, Object?> before = await readsOf(fake);
    for (final (String command, Map<String, Object?> params, String words)
        in <(String, Map<String, Object?>, String)>[
          (
            EngineCommandIds.layerTiming,
            <String, Object?>{
              'layers': <int>[4],
              'outdelta': 1,
            },
            'invalid parameters for `layer.timing`: unknown parameter(s) `outdelta`',
          ),
          (
            EngineCommandIds.layerTiming,
            <String, Object?>{
              'layers': <int>[4],
              'delta': 1,
              'by': 1,
            },
            'invalid parameters for `layer.timing`: unknown parameter(s) `by`',
          ),
          (
            EngineCommandIds.layerArrange,
            <String, Object?>{
              'layers': <int>[4],
              'place': 1,
            },
            'invalid parameters for `layer.arrange`: unknown parameter(s) `place`',
          ),
          (
            EngineCommandIds.timeSet,
            <String, Object?>{'seconds': 1},
            'invalid parameters for `time.set`: unknown parameter(s) `seconds`',
          ),
          (
            EngineCommandIds.layerSelect,
            <String, Object?>{'ids': 4},
            'invalid parameters for `layer.select`: unknown parameter(s) `ids`',
          ),
          (
            EngineCommandIds.layerTiming,
            <String, Object?>{
              'layers': <int>[4],
              'delta': 1,
              'comp': 99,
            },
            'no composition 99',
          ),
          (
            EngineCommandIds.layerArrange,
            <String, Object?>{
              'layers': <int>[4, 999],
              'to': 'back',
            },
            'no layer 999 (use a layer id, "#n" or a name from comp.info)',
          ),
        ]) {
      expect(refusalOf(() => fake.run(command, params)), words);
    }
    // A timing that names no time is one the engine takes and does nothing by.
    expect(
      () => fake.run(EngineCommandIds.layerTiming, <String, Object?>{
        'layers': <int>[4],
      }),
      throwsStateError,
    );
    expect(await readsOf(fake), before);
  });

  test('a split leaves selected what it made, which may be nothing', () {
    final FakeComposition fake = FakeComposition.named(<String>['A', 'B'])
      ..selected = <int>[28];
    Object? split() =>
        fake.run(EngineCommandIds.editSplitLayer, <String, Object?>{
          'layers': <int>[4],
        });
    expect(split(), isEmpty);
    expect(fake.selected, isEmpty);
    fake.time = 5;
    expect(split(), hasLength(1));
    expect(fake.selected, <int>[fake.layers.first.id]);
    // Nor does the engine select a layer it does not hold.
    fake.run(EngineCommandIds.layerSelect, <String, Object?>{
      'layers': <int>[4, 999],
    });
    expect(fake.selected, <int>[4]);
  });

  test('the undo of the state a project starts in is refused, as the engine refuses it', () {
    final FakeComposition fake = FakeComposition.named(<String>['A']);
    expect(
      refusalOf(() => fake.run(EngineCommandIds.editUndo, <String, Object?>{})),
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
