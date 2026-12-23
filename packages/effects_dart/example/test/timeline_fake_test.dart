// The model the timeline's tests run over, held to the engine: the session of the timeline's
// controller that the engine's own command line recorded is run through it, command by command, and
// what it answers, and what it answers a round's reads with after each, is what the engine did.

import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/recorded_session.dart';
import '../../test/support/sent_params.dart';
import '../integration_test/recorded_refusals.dart';
import '../integration_test/refusal_kind.dart';
import 'timeline_fake.dart';

/// The recorded session, which the package's tests of the controller run over.
const String session = '../test/fixtures/ct.timeline';

/// The session's lines as the package's stand-in reads them, each refused one with the refusal of
/// the SDKs the recordings hold for it.
final List<SessionLine> recorded = RecordedSession('ct.timeline').everyLine;

/// Matches the failure the stand-in fails a test with that sends [what], which no timeline sends:
/// a failure of the test and no refusal, since no answer of an engine to it is imitated.
Matcher unsent(String what) => isA<TestFailure>().having(
  (TestFailure failure) => failure.message,
  'message',
  'no part of what the stand-in stands in for: $what, which no timeline sends',
);

/// The lines of the session's file [name], decoded.
List<Map<String, Object?>> linesOf(String name) => <Map<String, Object?>>[
  for (final String line in File('$session.$name.jsonl').readAsLinesSync())
    jsonDecode(line) as Map<String, Object?>,
];

/// What one round of a document reads of the engine: the one list [readsOf] reads, and the one
/// whole a case of the session is held to.
const List<String> round = <String>[
  EngineTools.getState,
  EngineTools.history,
  EngineTools.getProject,
  EngineTools.getComp,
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

  // No row is reordered above another by the other's id. These two cases stand outside what is
  // counted — and are still held to be lines of the file, by their names: a recording that
  // dropped them would otherwise drop them from the check too.
  const Set<String> notMade = <String>{
    'case: reorder above a layer',
    'case: refused: above itself',
  };
  expect(<String>[
    for (final Map<String, Object?> step in steps)
      if (step['method'] == 'ping') step['id']! as String,
  ], containsAll(notMade));
  final List<String> held = <String>[];
  final int first = steps.indexWhere(
    (Map<String, Object?> step) => step['method'] == 'ping',
  );
  bool made = true;
  String caseName = '';
  int commandsIn = 0;
  final Set<String> readsIn = <String>{};

  /// Counts the case that just ended: it is no case of the session until it has held its own
  /// command and, after the last of them, a whole round of reads, which is what the command is
  /// judged by. A case whose records were dropped from the file is named, not counted short of it.
  void counts() {
    expect(commandsIn, greaterThan(0), reason: '$caseName holds no command');
    expect(
      readsIn,
      containsAll(round),
      reason: '$caseName reads no whole round after its last command',
    );
    held.add(caseName);
  }

  for (int at = first; at < steps.length; at++) {
    if (steps[at]['method'] == 'ping') {
      if (caseName.isNotEmpty && made) counts();
      // From here on the session locks a layer, and then opens another composition: no model of
      // a timeline does.
      if (steps[at]['id'] == 'setup: lock A') break;
      final String name = steps[at]['id']! as String;
      caseName = name;
      made = !notMade.contains(name);
      commandsIn = 0;
      readsIn.clear();
      continue;
    }
    if (!made) continue;
    final Map<String, Object?> call =
        steps[at]['params']! as Map<String, Object?>;
    final Map<String, Object?> arguments =
        call['arguments']! as Map<String, Object?>;
    final String where = '$caseName, line ${at + 1}';
    final String tool = call['name']! as String;

    /// This line's reply, judged whole before anything else is read of it: it answers the step
    /// of its own line, and to no other; the engine refused it exactly when [refused] says the
    /// model was refused; and what it holds is weighed against what the model answered — a
    /// refusal by the kind and the sentence the recordings hold the SDKs refusing the line with,
    /// an answer by [agreement], which by default is every figure the model gives.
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
        expect(given, recorded[at].refusal?.toJson(), reason: where);
        return;
      }
      agreement(given, jsonDecode(text), where);
    }

    if (tool != EngineTools.commandRun ||
        arguments['id'] == EngineCommandIds.jobsList) {
      if (round.contains(tool)) readsIn.add(tool);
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
          // Six steps made the session's compositions, and the model starts from the last of
          // them: its line is held to the engine's from there on, the steps ahead of the cursor
          // among it.
          judge(
            given: lineOf(given, from: 0),
            agreement: (Object? model, Object? engine, String where) =>
                expect(model, lineOf(engine, from: 6), reason: where),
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
    commandsIn++;
    // What the command did is read by the round after it, and no read before it counts for it.
    readsIn.clear();
    final String command = arguments['id']! as String;
    final SentParams params = SentParams(
      arguments['params']! as Map<String, Object?>,
    );
    Object? given;
    bool refused = false;
    try {
      given = fake.run(
        command,
        SentParams(<String, Object?>{
          // The ids of the history's states are the engine's, which the model does not give out, so
          // the state an undo names as the one it expects is left out of what the model is sent.
          for (final MapEntry<String, Object?>(:String key, :Object? value)
              in params.entries)
            if (command != EngineCommandIds.editUndo ||
                key != EditUndoKeys.expect)
              key: value,
          if (command == EngineCommandIds.engineBatch)
            if (params[EngineBatchKeys.steps] case final List<Object?> batch)
              EngineBatchKeys.steps: <RunStep>[
                for (final Object? step in batch)
                  RunStep(
                    (step! as Map<String, Object?>)['command']! as String,
                    params:
                        (step as Map<String, Object?>)['params']!
                            as Map<String, Object?>,
                  ),
              ],
        }),
      );
    } on CraftException catch (refusal) {
      given = asRefusal(refusal).toJson();
      refused = true;
    }
    judge(given: given, refused: refused);
  }
  return held;
}

/// The line of [history], a reply of the engine's `history` read, from its state [from] on: each
/// state's name, whether it is ahead of the cursor, and whether it is the cursor. The name of the
/// first is left out, since a model names the state it starts from its own way; the branches the
/// engine keeps beside the line are left out, since no timeline reads them.
List<(String?, bool, bool)> lineOf(Object? history, {required int from}) =>
    <(String?, bool, bool)>[
      for (final Object? state
          in (history! as Map<String, Object?>)['states']! as List<Object?>)
        if (state
            case {
              'line': true,
              'index': final int at,
              'label': final String label,
              'future': final bool future,
              'current': final bool current,
            }
            when at >= from)
          (at == from ? null : label, future, current),
    ];

/// An agreement that weighs no figure: what the project says is of the run, and the reply being
/// there at all is all the model is held to.
void nothingOfTheRun(Object? given, Object? engine, String where) {}

/// Everything a round of a document reads of [fake].
Future<Map<String, Object?>> readsOf(FakeComposition fake) async =>
    <String, Object?>{
      for (final String tool in round)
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
    void move(double by, String merge) => fake.run(
      EngineCommandIds.layerTiming,
      SentParams(<String, Object?>{
        LayerTimingKeys.layers: byIds(<int>[4]),
        LayerTimingKeys.delta: by,
        LayerTimingKeys.merge: merge,
        LayerTimingKeys.comp: FakeComposition.id,
      }),
    );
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
    fake.run(
      EngineCommandIds.timeSet,
      SentParams(<String, Object?>{TimeSetKeys.time: 5}),
    );
    fake.run(
      EngineCommandIds.layerTiming,
      SentParams(<String, Object?>{
        LayerTimingKeys.layers: byIds(<int>[4]),
        LayerTimingKeys.delta: 1,
      }),
    );
    final Map<String, Object?> before = await readsOf(fake);
    final int nextLayer = fake.nextLayer;

    // Each step before the refused one changes another part of what the engine holds.
    final CraftException refusal = refusalOf(
      () => fake.run(
        EngineCommandIds.engineBatch,
        SentParams(<String, Object?>{
          EngineBatchKeys.label: 'Many',
          EngineBatchKeys.steps: <RunStep>[
            for (final (String command, SentParams params)
                in <(String, SentParams)>[
                  (
                    EngineCommandIds.layerTiming,
                    SentParams(<String, Object?>{
                      LayerTimingKeys.layers: byIds(<int>[4]),
                      LayerTimingKeys.delta: 2,
                    }),
                  ),
                  (
                    EngineCommandIds.editSplitLayer,
                    SentParams(<String, Object?>{
                      EditSplitLayerKeys.layers: byIds(<int>[28]),
                    }),
                  ),
                  (
                    EngineCommandIds.layerSelect,
                    SentParams(<String, Object?>{
                      LayerSelectKeys.layers: byIds(<int>[28]),
                    }),
                  ),
                  (
                    EngineCommandIds.timeSet,
                    SentParams(<String, Object?>{TimeSetKeys.time: 7}),
                  ),
                  (
                    EngineCommandIds.layerArrange,
                    SentParams(<String, Object?>{
                      LayerArrangeKeys.layers: byIds(<int>[4]),
                      LayerArrangeKeys.index: 3,
                    }),
                  ),
                  (
                    EngineCommandIds.fileSaveAs,
                    SentParams(<String, Object?>{
                      FileSaveAsKeys.path: '/other.ecproj',
                    }),
                  ),
                  (
                    EngineCommandIds.layerTiming,
                    SentParams(<String, Object?>{
                      LayerTimingKeys.layers: byIds(<int>[4, 999]),
                      LayerTimingKeys.delta: 1,
                    }),
                  ),
                ])
              RunStep(command, params: params),
          ],
        }),
      ),
    );
    expect(
      refusal,
      recordedAs(
        EngineCommandIds.engineBatch,
        'step 7 (layer.timing): no layer "@999" (use a layer id, "@id", "#n" or a name from '
        'comp.info); the batch was rolled back (nothing changed)',
      ),
    );
    expect(await readsOf(fake), before);
    expect(fake.nextLayer, nextLayer);
    // The next step is one of its own, over what stood before.
    fake.run(
      EngineCommandIds.layerTiming,
      SentParams(<String, Object?>{
        LayerTimingKeys.layers: byIds(<int>[4]),
        LayerTimingKeys.delta: 1,
      }),
    );
    expect(fake.steps, 2);
    expect(fake.layer(4).inPoint, 2);
  });

  test('an undo gives back the ids the step had taken', () {
    final FakeComposition fake = FakeComposition.named(<String>['A'])..time = 5;
    Object? split() => fake.run(
      EngineCommandIds.editSplitLayer,
      SentParams(<String, Object?>{
        EditSplitLayerKeys.layers: byIds(<int>[4]),
      }),
    );
    final Object? made = split();
    fake.run(EngineCommandIds.editUndo, SentParams(<String, Object?>{}));
    expect(split(), made);
  });

  test('a split gives no id a live layer holds', () {
    // The counter numbers from how many layers stand, and a test may write one down that sits
    // exactly where the counter then stands. It is live, so the half takes the next id instead.
    final FakeComposition fake = FakeComposition(<FakeLayer>[
      FakeLayer(27, 'Live'),
    ])..time = 5;
    expect(fake.nextLayer, 27);
    fake.run(
      EngineCommandIds.editSplitLayer,
      SentParams(<String, Object?>{
        EditSplitLayerKeys.layers: byIds(<int>[27]),
      }),
    );
    expect(
      <int>{for (final FakeLayer layer in fake.layers) layer.id},
      hasLength(2),
      reason: 'the half took an id of its own, not the one a live layer holds',
    );
  });

  test('the fake answers with values, changed only through the fake', () {
    final FakeLayer seed = FakeLayer(4, 'A');
    final FakeComposition fake = FakeComposition(<FakeLayer>[seed]);
    // Nothing handed in or handed out can be moved in place: no one can add to the lists of the
    // state, and what a test keeps of a layer is a value nothing moves behind the fake's back.
    expect(() => fake.layers.add(FakeLayer(5, 'B')), throwsUnsupportedError);
    expect(() => fake.selected.add(5), throwsUnsupportedError);
    expect(
      refusalOf(
        () => fake.run(
          EngineCommandIds.layerTiming,
          SentParams(<String, Object?>{
            LayerTimingKeys.layers: byIds(<int>[4, 999]),
            LayerTimingKeys.delta: 2,
          }),
        ),
      ),
      recordedAs(
        EngineCommandIds.layerTiming,
        'no layer "@999" (use a layer id, "@id", "#n" or a name from comp.info)',
      ),
    );
    expect(fake.layer(4).inPoint, 0);
    expect(seed.inPoint, 0);
    // The one way a test sets a new value — its own, or one read of the fake — is through the
    // fake, whole, which is how the engine's own layers change too.
    final FakeLayer later = FakeLayer(5, 'B');
    fake.layers = <FakeLayer>[later];
    expect(fake.layers, <FakeLayer>[later]);
    fake.replace(fake.layer(5).withInPoint(2));
    expect(fake.layer(5).inPoint, 2);
    expect(later.inPoint, 0, reason: 'what the test keeps stands as it was');
  });

  test('what a test keeps of the state stands as it was, refused or not', () {
    final FakeComposition fake = FakeComposition.named(<String>['A', 'B'])
      ..selected = <int>[4]
      ..time = 5;
    final FakeLayer kept = fake.layer(4);
    final List<FakeLayer> listed = fake.layers;
    final List<int> selection = fake.selected;
    final double timeWas = fake.time;
    // A timing that names a missing layer beside a live one looked at the live one and moved
    // nothing: a state is published only once its answer is whole.
    expect(
      refusalOf(
        () => fake.run(
          EngineCommandIds.layerTiming,
          SentParams(<String, Object?>{
            LayerTimingKeys.layers: byIds(<int>[4, 999]),
            LayerTimingKeys.delta: 2,
          }),
        ),
      ),
      recordedAs(
        EngineCommandIds.layerTiming,
        'no layer "@999" (use a layer id, "@id", "#n" or a name from comp.info)',
      ),
    );
    expect((kept.inPoint, kept.outPoint, kept.start), (0.0, 10.0, 0.0));
    expect(fake.layers, listed);
    expect(fake.selected, selection);
    expect(fake.time, timeWas, reason: 'a refusal moves no playhead');
    // A batch publishes none of its steps when one of them is refused, those before it
    // included, of the composition and of the selection alike.
    expect(
      refusalOf(
        () => fake.run(
          EngineCommandIds.engineBatch,
          SentParams(<String, Object?>{
            EngineBatchKeys.label: 'Two',
            EngineBatchKeys.steps: <RunStep>[
              RunStep(
                EngineCommandIds.layerTiming,
                params: <String, Object?>{
                  LayerTimingKeys.layers: byIds(<int>[4]),
                  LayerTimingKeys.delta: 2,
                },
              ),
              RunStep(
                EngineCommandIds.editSplitLayer,
                params: <String, Object?>{
                  EditSplitLayerKeys.layers: byIds(<int>[999]),
                },
              ),
            ],
          }),
        ),
      ),
      recordedAs(
        EngineCommandIds.engineBatch,
        'step 2 (edit.splitLayer): no layer "@999" (use a layer id, "@id", "#n" or a name from '
        'comp.info); the batch was rolled back (nothing changed)',
      ),
    );
    expect((kept.inPoint, kept.outPoint, kept.start), (0.0, 10.0, 0.0));
    expect(fake.layers, listed);
    expect(fake.selected, selection);
    // An accepted command answers a new state; what was kept of the old one still stands as it
    // was, moved by nothing.
    fake.run(
      EngineCommandIds.layerTiming,
      SentParams(<String, Object?>{
        LayerTimingKeys.layers: byIds(<int>[4]),
        LayerTimingKeys.delta: 2,
      }),
    );
    expect((kept.inPoint, kept.outPoint, kept.start), (0.0, 10.0, 0.0));
    expect(fake.layer(4).inPoint, 2);
    expect(fake.layers, isNot(listed));
    expect(fake.selected, selection);
  });

  test('the keys of a command are read by their kind, as the engine reads them', () async {
    final FakeComposition fake = FakeComposition.named(<String>['A', 'B', 'C'])
      ..selected = <int>[4];
    final Map<String, Object?> before = await readsOf(fake);
    // An app's `exec` writes a whole number whole, so a composition named by `1.0` reaches an
    // engine as `1`: the engine's command line refuses it as none, and no timeline meets that
    // refusal. A timeline names a layer by its id alone, never by a number, which the engine reads
    // as an id or else a place. So the stand-in takes either as no part of what it stands in for,
    // before the command of it can move a layer of the state.
    for (final (String command, SentParams params, String what)
        in <(String, SentParams, String)>[
          (
            EngineCommandIds.layerTiming,
            SentParams(<String, Object?>{
              LayerTimingKeys.layers: byIds(<int>[4]),
              LayerTimingKeys.delta: 1,
              LayerTimingKeys.comp: 1.0,
            }),
            'a composition named by 1.0, a whole number written as a real',
          ),
          (
            EngineCommandIds.layerArrange,
            SentParams(<String, Object?>{
              LayerArrangeKeys.layers: byIds(<int>[4]),
              LayerArrangeKeys.index: 2,
              LayerArrangeKeys.comp: 1.0,
            }),
            'a composition named by 1.0, a whole number written as a real',
          ),
          for (final num number in <num>[4, 4.0])
            for (final (String command, SentParams params)
                in <(String, SentParams)>[
                  (
                    EngineCommandIds.layerTiming,
                    SentParams(<String, Object?>{
                      LayerTimingKeys.layers: <Object?>[number],
                      LayerTimingKeys.delta: 1,
                    }),
                  ),
                  (
                    EngineCommandIds.layerArrange,
                    SentParams(<String, Object?>{
                      LayerArrangeKeys.layers: <Object?>[number],
                      LayerArrangeKeys.index: 2,
                    }),
                  ),
                  (
                    EngineCommandIds.editSplitLayer,
                    SentParams(<String, Object?>{
                      EditSplitLayerKeys.layers: <Object?>[number],
                    }),
                  ),
                  (
                    EngineCommandIds.layerSelect,
                    SentParams(<String, Object?>{
                      LayerSelectKeys.layers: <Object?>[number],
                    }),
                  ),
                ])
              (command, params, 'a layer named by the number $number'),
          // No timeline sends a place that is no `int`, or a `merge` that is no text: what the engine
          // cannot read of either it refuses, in words no session records.
          for (final double index in <double>[2.0, 2.5])
            (
              EngineCommandIds.layerArrange,
              SentParams(<String, Object?>{
                LayerArrangeKeys.layers: byIds(<int>[4]),
                LayerArrangeKeys.index: index,
              }),
              'a place given as $index',
            ),
          (
            EngineCommandIds.layerTiming,
            SentParams(<String, Object?>{
              LayerTimingKeys.layers: byIds(<int>[4]),
              LayerTimingKeys.delta: 1,
              LayerTimingKeys.merge: true,
            }),
            'a `merge` given as true',
          ),
        ]) {
      expect(
        () => fake.run(command, params),
        throwsA(unsent(what)),
        reason: '$command $params',
      );
    }
    // A time written otherwise than as a number is as no time at all, which an app can send, and
    // which is refused as the SDKs refuse a time that is none.
    expect(
      refusalOf(
        () => fake.run(
          EngineCommandIds.timeSet,
          SentParams(<String, Object?>{TimeSetKeys.time: '5'}),
        ),
      ),
      recordedAs(
        EngineCommandIds.timeSet,
        'invalid parameters for `time.set`: need `time`, `frame` or `timecode`',
      ),
    );
    expect(await readsOf(fake), before);
    // A `to` of no word the engine knows is no place: measured to be answered made, the default
    // taking the layer to the front, not refused.
    void arrange(SentParams place) => fake.run(
      EngineCommandIds.layerArrange,
      SentParams(<String, Object?>{
        LayerArrangeKeys.layers: byIds(<int>[28]),
        ...place,
      }),
    );
    List<int> ids() => <int>[for (final FakeLayer one in fake.layers) one.id];
    arrange(SentParams(<String, Object?>{LayerArrangeKeys.to: 'middle'}));
    expect(ids(), <int>[28, 4, 52]);
    // A whole index is a place, counted from the top of what the engine lists.
    arrange(SentParams(<String, Object?>{LayerArrangeKeys.index: 2}));
    expect(ids(), <int>[4, 28, 52]);
    // A lone id reads as the one-element list.
    fake.run(
      EngineCommandIds.layerSelect,
      SentParams(<String, Object?>{
        LayerSelectKeys.layers: byIds(<int>[28]),
      }),
    );
    expect(fake.selected, <int>[28]);
    fake.run(
      EngineCommandIds.layerSelect,
      SentParams(<String, Object?>{
        LayerSelectKeys.layers: const ItemReference.id(4),
      }),
    );
    expect(fake.selected, <int>[4]);
  });

  test('a command the engine would not take is not answered as made', () async {
    final FakeComposition fake = FakeComposition.named(<String>['A'])
      ..selected = <int>[4];
    final Map<String, Object?> before = await readsOf(fake);
    // A key no timeline sends fails the test that sent it: the engine's refusal of a key it does
    // not know lists every key the command takes, which the stand-in does not hold.
    for (final (String command, SentParams params, String keys)
        in <(String, SentParams, String)>[
          (
            EngineCommandIds.layerTiming,
            SentParams(<String, Object?>{
              LayerTimingKeys.layers: byIds(<int>[4]),
              'outdelta': 1,
            }),
            '`outdelta`',
          ),
          (
            EngineCommandIds.layerTiming,
            SentParams(<String, Object?>{
              LayerTimingKeys.layers: byIds(<int>[4]),
              LayerTimingKeys.delta: 1,
              'by': 1,
            }),
            '`by`',
          ),
          (
            EngineCommandIds.layerArrange,
            SentParams(<String, Object?>{
              LayerArrangeKeys.layers: byIds(<int>[4]),
              'spot': 1,
            }),
            '`spot`',
          ),
          (
            EngineCommandIds.timeSet,
            SentParams(<String, Object?>{'seconds': 1}),
            '`seconds`',
          ),
          (
            EngineCommandIds.layerSelect,
            SentParams(<String, Object?>{'ids': 4}),
            '`ids`',
          ),
        ]) {
      expect(
        () => fake.run(command, params),
        throwsA(unsent('`$command` with $keys')),
      );
    }
    // A composition or a layer that is none is refused as the SDKs refuse it.
    for (final (String command, SentParams params, String words)
        in <(String, SentParams, String)>[
          (
            EngineCommandIds.layerTiming,
            SentParams(<String, Object?>{
              LayerTimingKeys.layers: byIds(<int>[4]),
              LayerTimingKeys.delta: 1,
              LayerTimingKeys.comp: 99,
            }),
            'no composition 99',
          ),
          (
            EngineCommandIds.layerArrange,
            SentParams(<String, Object?>{
              LayerArrangeKeys.layers: byIds(<int>[4, 999]),
              LayerArrangeKeys.to: 'back',
            }),
            'no layer "@999" (use a layer id, "@id", "#n" or a name from comp.info)',
          ),
        ]) {
      expect(
        refusalOf(() => fake.run(command, params)),
        recordedAs(command, words),
      );
    }
    expect(await readsOf(fake), before);
  });

  test('what no timeline sends fails its test as no part of the stand-in, and '
      'changes nothing, the steps ahead of the history included', () async {
    final FakeComposition fake = FakeComposition.named(<String>['A', 'B'])
      ..time = 5;
    void move(double by) => fake.run(
      EngineCommandIds.layerTiming,
      SentParams(<String, Object?>{
        LayerTimingKeys.layers: byIds(<int>[4]),
        LayerTimingKeys.delta: by,
      }),
    );
    move(1);
    move(1);
    fake.run(EngineCommandIds.editUndo, SentParams(<String, Object?>{}));
    // The history now has a step ahead of its cursor, which a refusal must leave there.
    final Map<String, Object?> before = await readsOf(fake);
    RunStep step(String command, [SentParams? params]) => RunStep(
      command,
      params: params ?? const SentParams(<String, Object?>{}),
    );
    SentParams batch(List<RunStep> steps) => SentParams(<String, Object?>{
      EngineBatchKeys.label: 'Many',
      EngineBatchKeys.steps: steps,
    });
    for (final (String what, String command, SentParams params)
        in <(String, String, SentParams)>[
          (
            '`edit.undo` as a step of a batch',
            EngineCommandIds.engineBatch,
            batch(<RunStep>[
              step(EngineCommandIds.editUndo),
              step(
                EngineCommandIds.editSplitLayer,
                SentParams(<String, Object?>{
                  EditSplitLayerKeys.layers: byIds(<int>[999]),
                }),
              ),
            ]),
          ),
          (
            '`engine.batch` as a step of a batch',
            EngineCommandIds.engineBatch,
            batch(<RunStep>[
              step(
                EngineCommandIds.layerTiming,
                SentParams(<String, Object?>{
                  LayerTimingKeys.layers: byIds(<int>[28]),
                  LayerTimingKeys.delta: 1,
                }),
              ),
              step(
                EngineCommandIds.engineBatch,
                batch(<RunStep>[
                  step(
                    EngineCommandIds.layerTiming,
                    SentParams(<String, Object?>{
                      LayerTimingKeys.layers: byIds(<int>[4]),
                      LayerTimingKeys.delta: 1,
                    }),
                  ),
                ]),
              ),
            ]),
          ),
          (
            'a `layer.timing` that names no time',
            EngineCommandIds.layerTiming,
            SentParams(<String, Object?>{
              LayerTimingKeys.layers: byIds(<int>[4]),
            }),
          ),
          (
            '`layer.select` without layers',
            EngineCommandIds.layerSelect,
            SentParams(<String, Object?>{}),
          ),
          (
            'the command `edit.redo`',
            EngineCommandIds.editRedo,
            SentParams(<String, Object?>{}),
          ),
        ]) {
      expect(() => fake.run(command, params), throwsA(unsent(what)));
      expect(await readsOf(fake), before, reason: what);
    }
    expect(
      () => fake.run(
        EngineCommandIds.editSplitLayer,
        SentParams(<String, Object?>{}),
      ),
      throwsA(isNot(isA<CraftException>())),
      reason: 'no refusal, since the engine was heard to give none to it',
    );
    // The cursor stands where it stood: the next undo takes the one step left behind it back.
    fake.run(EngineCommandIds.editUndo, SentParams(<String, Object?>{}));
    expect(fake.steps, 0);
    expect(fake.layer(4).inPoint, 0);
  });

  test('a time is refused when it is missing, none or no number, and zero is '
      'one', () async {
    final FakeComposition fake = FakeComposition.named(<String>['A'])..time = 5;
    final Map<String, Object?> before = await readsOf(fake);
    for (final SentParams params in <SentParams>[
      const SentParams(<String, Object?>{}),
      const SentParams(<String, Object?>{TimeSetKeys.time: null}),
      const SentParams(<String, Object?>{TimeSetKeys.time: '5'}),
    ]) {
      expect(
        refusalOf(() => fake.run(EngineCommandIds.timeSet, params)),
        recordedAs(
          EngineCommandIds.timeSet,
          'invalid parameters for `time.set`: need `time`, `frame` or '
          '`timecode`',
        ),
        reason: '$params',
      );
      expect(await readsOf(fake), before, reason: '$params');
    }
    fake.run(
      EngineCommandIds.timeSet,
      SentParams(<String, Object?>{TimeSetKeys.time: 0}),
    );
    expect(fake.time, 0);
  });

  test('a split leaves selected what it made, which may be nothing', () {
    final FakeComposition fake = FakeComposition.named(<String>['A', 'B'])
      ..selected = <int>[28];
    Object? split() => fake.run(
      EngineCommandIds.editSplitLayer,
      SentParams(<String, Object?>{
        EditSplitLayerKeys.layers: byIds(<int>[4]),
      }),
    );
    expect(split(), isEmpty);
    expect(fake.selected, isEmpty);
    fake.time = 5;
    expect(split(), hasLength(1));
    expect(fake.selected, <int>[fake.layers.first.id]);
    // Nor does the engine select a layer it does not hold: it refuses the selection, which leaves
    // the one before.
    expect(
      refusalOf(
        () => fake.run(
          EngineCommandIds.layerSelect,
          SentParams(<String, Object?>{
            LayerSelectKeys.layers: byIds(<int>[4, 999]),
          }),
        ),
      ),
      recordedAs(
        EngineCommandIds.layerSelect,
        'no layer "@999" (an "@n" reference must name the id of a layer of the comp)',
      ),
    );
    expect(fake.selected, <int>[fake.layers.first.id]);
  });

  test('the undo of the state a project starts in is refused, as the engine refuses it', () {
    final FakeComposition fake = FakeComposition.named(<String>['A']);
    expect(
      refusalOf(
        () => fake.run(
          EngineCommandIds.editUndo,
          SentParams(<String, Object?>{}),
        ),
      ),
      recordedAs(
        EngineCommandIds.editUndo,
        'command `edit.undo` is not available right now: nothing to undo',
      ),
    );
    expect(fake.steps, 0);
  });

  test('an undo that names another state than the one the history stands at '
      'is refused in the engine\'s words before anything else is weighed, and '
      'a call that folds into a state gives it a new id', () async {
    final FakeComposition fake = FakeComposition.named(<String>['A']);
    Future<String> now() async {
      final Map<String, Object?> history =
          (await fake.read(EngineTools.history, const <String, Object?>{}))!
              as Map<String, Object?>;
      final List<Object?> states = history['states']! as List<Object?>;
      return (states[history['current']! as int]!
              as Map<String, Object?>)['id']!
          as String;
    }

    CraftException undoNaming(String expected) => refusalOf(
      () => fake.run(
        EngineCommandIds.editUndo,
        SentParams(<String, Object?>{EditUndoKeys.expect: expected}),
      ),
    );
    void move(double by) => fake.run(
      EngineCommandIds.layerTiming,
      SentParams(<String, Object?>{
        LayerTimingKeys.layers: byIds(<int>[4]),
        LayerTimingKeys.delta: by,
        LayerTimingKeys.merge: 'one',
        LayerTimingKeys.comp: FakeComposition.id,
      }),
    );

    // The engine's words, measured with its own command line, name the refusal the recordings
    // hold the SDKs giving: the stand-in counts its states from its first as a fresh engine does,
    // so its ids are the engine's.
    Matcher refusedFor(String expected, String current) => recordedAs(
      EngineCommandIds.editUndo,
      'invalid parameters for `edit.undo`: expected state `$expected` but the '
      'current state is `$current`; nothing was changed',
    );

    final String first = await now();
    expect(
      undoNaming('sNone'),
      refusedFor('sNone', first),
      reason: 'weighed before there is nothing to undo',
    );
    move(1);
    final String moved = await now();
    move(1);
    final String folded = await now();
    expect(fake.steps, 1);
    expect(<String>{first, moved, folded}, hasLength(3));
    expect(undoNaming(moved), refusedFor(moved, folded));
    expect((fake.steps, fake.layer(4).inPoint), (1, 2));
    fake.run(
      EngineCommandIds.editUndo,
      SentParams(<String, Object?>{EditUndoKeys.expect: folded}),
    );
    expect((fake.steps, fake.layer(4).inPoint, await now()), (0, 0, first));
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
      // A map the model answers empty says the engine's figure is empty too: it agrees with an
      // empty one alone, never with whatever the engine holds.
      expect(
        () => expectSaid(
          <String, Object?>{'in': 1.0, 'times': <String, Object?>{}},
          <String, Object?>{
            'in': 1.0,
            'times': <String, Object?>{'1': 5},
          },
          'a state',
        ),
        throwsA(isA<TestFailure>()),
      );
      expectSaid(
        <String, Object?>{'times': <String, Object?>{}},
        <String, Object?>{'times': <String, Object?>{}},
        'a state',
      );
    },
  );

  test("the active composition's time is compared present on both sides or "
      'neither', () {
    Map<String, Object?> engine(Map<String, Object?> times) =>
        <String, Object?>{
          'state': <String, Object?>{
            'active_comp': 1,
            'selected_layers': <int>[],
            'times': times,
          },
        };
    Map<String, Object?> model(Map<String, Object?> times) => <String, Object?>{
      'active_comp': 1,
      'selected_layers': <int>[],
      'times': times,
    };
    // A playhead the model answers that the engine did not, one it leaves out that the engine
    // answered, and one it answers at another tick, are each a difference.
    expect(
      () => sayState(
        model(<String, Object?>{'1': 126008000000}),
        engine(<String, Object?>{}),
        'a round',
      ),
      throwsA(isA<TestFailure>()),
    );
    expect(
      () => sayState(
        model(<String, Object?>{}),
        engine(<String, Object?>{'1': 126008000000}),
        'a round',
      ),
      throwsA(isA<TestFailure>()),
    );
    expect(
      () => sayState(
        model(<String, Object?>{'1': 126008000000}),
        engine(<String, Object?>{'1': 127000000000}),
        'a round',
      ),
      throwsA(isA<TestFailure>()),
    );
    // Present on each side with the one tick, and absent on each, are agreement.
    sayState(
      model(<String, Object?>{'1': 126008000000}),
      engine(<String, Object?>{'1': 126008000000}),
      'a round',
    );
    sayState(
      model(<String, Object?>{}),
      engine(<String, Object?>{}),
      'a round',
    );
  });
}
