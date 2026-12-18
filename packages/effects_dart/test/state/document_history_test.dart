// The undo history as a slice, and undo and redo through the document: the slice is the engine's
// own list, every other slice is the engine's answer after an undo and after a redo, a refusal
// is the engine's own words, and no state is held by an index or an id.

import 'package:analyzer/dart/element/element.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/reply_parsers.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/exported_names.dart';
import '../support/expectations.dart';
import '../support/recorded_engine.dart';
import '../support/recorded_session.dart';
import '../support/recording_transport.dart';
import '../support/reply_changes.dart';

/// The recording's composition and its layer.
const int main_ = 1;
const int layerA = 4;
const String opacity = 'transform/opacity';

/// A document over one case of the history's recorded session, with a listener on every slice the
/// round reads in that case.
final class Rig {
  /// A rig placed at the start of the case [name]. [withComposition] says whether the case's
  /// document holds the composition the recording makes: the first state does not.
  Rig(String name, {this.withComposition = true})
    : session = RecordedSession('st35.history')..open(name) {
    document = EffectsDocument(session.transport);
    listeners = <Calls>[
      Calls(document.project),
      Calls(document.compositions),
      Calls(document.activeComposition),
      Calls(document.selection),
      Calls(document.playhead),
      historyCalls = Calls(document.history),
      if (withComposition) ...<Calls>[
        Calls(document.composition(main_).settings),
        Calls(document.composition(main_).layers),
        Calls(document.composition(main_).workArea),
        Calls(document.composition(main_).layer(layerA).row),
        Calls(document.composition(main_).layer(layerA).properties(depth: 2)),
        Calls(document.composition(main_).layer(layerA).property(opacity)),
      ],
    ];
  }

  /// Whether the document holds the recording's composition.
  final bool withComposition;

  /// The recorded session.
  final RecordedSession session;

  /// The document over the session.
  late final EffectsDocument document;

  /// What listens to each slice.
  late final List<Calls> listeners;

  /// What listens to the history slice.
  late final Calls historyCalls;

  /// What the engine answers [read] with at the point the session has reached.
  R engine<R extends Object>(DocumentRead<R> read) => session.engineSays(read);

  /// The history as the engine lists it now.
  HistoryState get enginesHistory => engine(const ReadHistory()).state;

  /// Lets every round that was asked for end, and fails unless every slice holds exactly what the
  /// engine answers at this point of the recording.
  Future<void> expectEverySliceIsTheEngines() async {
    await settle();
    final StateAnswer state = engine(const ReadState());
    final ProjectAnswer project = engine(const ReadProject());
    expect(document.project.value, project.project);
    expect(document.compositions.value, project.compositions);
    expect(document.activeComposition.value, state.active);
    expect(document.selection.value, state.selection);
    expect(document.playhead.value, state.playhead);
    expect(document.history.value, enginesHistory);
    if (withComposition) {
      final CompositionAnswer comp = engine(const ReadComposition(main_));
      final CompositionSlices slices = document.composition(main_);
      expect(slices.settings.value, comp.settings);
      expect(slices.layers.value, comp.layers);
      expect(slices.workArea.value, comp.workArea);
      final LayerSlices layer = slices.layer(layerA);
      expect(
        layer.row.value,
        comp.layers.layers.firstWhere((LayerState l) => l.id == layerA),
      );
      expect(
        layer.properties(depth: 2).value,
        engine(const ReadLayerProperties(main_, layerA, 2)),
      );
      expect(
        layer.property(opacity).value,
        engine(const ReadProperty(main_, layerA, opacity)),
      );
    }
    expect(document.error.value, isNull);
  }
}

/// The labels of [history]'s states, in its order.
List<String> labels(HistoryState history) => <String>[
  for (final HistoryStep step in history.steps) step.label,
];

void main() {
  group('the history slice is the engine\'s own list', () {
    test('each state with its label, the one the document is in, and what an '
        'undo and a redo can do', () async {
      final Rig rig = Rig('an edit, its undo and its redo');
      await rig.expectEverySliceIsTheEngines();
      final HistoryState history = rig.document.history.value!;
      expect(labels(history), <String>[
        'Original',
        'New Composition',
        'New Solid',
        'Add Keyframe',
        'Add Keyframe',
      ]);
      expect(history.current, 4);
      expect(history.currentStep.label, 'Add Keyframe');
      expect(history.currentStep.isCurrent, isTrue);
      expect(history.canUndo, isTrue);
      expect(history.canRedo, isFalse);
      expect(history.branches, 0);
      expect(
        history.steps.where((HistoryStep step) => step.isCurrent),
        hasLength(1),
      );
    });

    test('is read before any listener of another slice: nobody asks the slice '
        'for a round of its own', () async {
      final Rig rig = Rig('an edit, its undo and its redo');
      await settle();
      expect(rig.historyCalls.count, 1);
      expect(rig.document.history.isClosed, isFalse);
    });

    test('the first state: nothing to undo and nothing to redo', () async {
      final Rig rig = Rig('the first state', withComposition: false);
      await rig.expectEverySliceIsTheEngines();
      final HistoryState history = rig.document.history.value!;
      expect(labels(history), <String>['Original']);
      expect(history.current, 0);
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);
    });

    test('a jump to a state: the states after it lie ahead, and a jump to none '
        'is refused with the engine\'s words', () async {
      final Rig rig = Rig('a jump to a state');
      await rig.expectEverySliceIsTheEngines();
      final HistoryState before = rig.document.history.value!;
      expect(before.canRedo, isFalse);

      // As a history panel's click on the third state does: the document names that state, and
      // the one the value shows it in, by the ids of the last round that read the history.
      expect(await rig.document.goTo(before.steps[2]), 'New Solid');
      await rig.expectEverySliceIsTheEngines();
      final HistoryState jumped = rig.document.history.value!;
      expect(jumped.current, 2);
      expect(jumped.canUndo, isTrue);
      expect(jumped.canRedo, isTrue);
      expect(
        jumped.steps.map((HistoryStep step) => step.isFuture).toList(),
        <bool>[false, false, false, true, true, true, true, false],
      );
      expect(
        rig.document.composition(main_).layers.value!.layers,
        hasLength(1),
      );

      await expectLater(
        rig.document.engine.edit.history.goto(index: 99),
        throwsA(
          refusedCommand(
            'edit.history.goto',
            'invalid parameters for `edit.history.goto`: no state 99 (0..8)',
          ),
        ),
      );
      await rig.expectEverySliceIsTheEngines();
      expect(rig.document.history.value, jumped);
      rig.session.expectDone();
    });
  });

  group('undo and redo, through the document', () {
    test('after an undo and after a redo every slice is the engine\'s answer, '
        'and each answers the label of the step it took', () async {
      final Rig rig = Rig('an edit, its undo and its redo');
      await rig.expectEverySliceIsTheEngines();
      await rig.document.engine.exec(
        'layer.newSolid',
        params: <String, Object?>{'name': 'B', 'color': '#00ff00'},
      );
      await rig.expectEverySliceIsTheEngines();
      final HistoryState edited = rig.document.history.value!;
      expect(edited.current, 5);
      expect(edited.canUndo, isTrue);
      expect(edited.canRedo, isFalse);

      expect(await rig.document.undo(), 'New Solid');
      await rig.expectEverySliceIsTheEngines();
      final HistoryState undone = rig.document.history.value!;
      expect(undone.current, 4);
      expect(undone.canUndo, isTrue);
      expect(undone.canRedo, isTrue);
      expect(undone.steps.last.isFuture, isTrue);
      expect(undone.steps.last.label, 'New Solid');
      expect(
        rig.document.composition(main_).layers.value!.layers,
        hasLength(1),
        reason: 'the layer the edit made is gone',
      );

      expect(await rig.document.redo(), 'New Solid');
      await rig.expectEverySliceIsTheEngines();
      expect(rig.document.history.value, edited);
      expect(
        rig.document.composition(main_).layers.value!.layers,
        hasLength(2),
      );
      rig.session.expectDone();
    });

    test('an undo in the first state and a redo with nothing ahead are '
        'refused with the engine\'s words, and the slices stay true', () async {
      final Rig rig = Rig('the first state', withComposition: false);
      await rig.expectEverySliceIsTheEngines();
      final HistoryState first = rig.document.history.value!;
      expect(first.canUndo, isFalse);

      await expectLater(
        rig.document.undo(),
        throwsA(
          refusedCommand(
            'edit.undo',
            'command `edit.undo` is not available right now: nothing to undo',
          ),
        ),
      );
      await rig.expectEverySliceIsTheEngines();
      await expectLater(
        rig.document.redo(),
        throwsA(
          refusedCommand(
            'edit.redo',
            'command `edit.redo` is not available right now: nothing to redo',
          ),
        ),
      );
      await rig.expectEverySliceIsTheEngines();
      expect(rig.document.history.value, same(first));
      rig.session.expectDone();
    });

    test('an edit after an undo keeps the undone states as a branch, which no '
        'redo reaches', () async {
      final Rig rig = Rig('an edit, an undo, and an edit that starts a branch');
      await rig.expectEverySliceIsTheEngines();
      await rig.document.engine.exec(
        'layer.newSolid',
        params: <String, Object?>{'name': 'C', 'color': '#0000ff'},
      );
      await rig.expectEverySliceIsTheEngines();
      expect(await rig.document.undo(), 'New Solid');
      await rig.expectEverySliceIsTheEngines();
      expect(rig.document.history.value!.canRedo, isTrue);
      await rig.document.engine.exec(
        'layer.newNull',
        params: <String, Object?>{'name': 'N'},
      );
      await rig.expectEverySliceIsTheEngines();
      final HistoryState branched = rig.document.history.value!;
      expect(branched.branches, 1);
      expect(
        branched.steps.where((HistoryStep step) => step.depth > 0),
        isNotEmpty,
        reason: 'the undone state is kept on a branch',
      );
      expect(
        branched.canRedo,
        isFalse,
        reason: 'a branch is not ahead of the current state',
      );
      await expectLater(
        rig.document.redo(),
        throwsA(
          refusedCommand(
            'edit.redo',
            'command `edit.redo` is not available right now: nothing to redo',
          ),
        ),
      );
      await rig.expectEverySliceIsTheEngines();
      rig.session.expectDone();
    });

    test('an undo answers what the engine did not say as a failure of the '
        'package\'s own', () async {
      final Harness h = Harness();
      h.engine.answers('undo', <String, Object?>{}, '');
      h.transport.reply = <String, Object?>{'undone': 7};
      await expectLater(
        h.document.undo(),
        throwsA(
          internalError(
            '`edit.undo`: the engine replied with a number for `undone` where '
            'text was expected',
          ),
        ),
      );
      h.transport.reply = <String, Object?>{};
      await expectLater(
        h.document.redo(),
        throwsA(
          internalError(
            '`edit.redo`: the engine replied with nothing for `redone` where '
            'text was expected',
          ),
        ),
      );
    });
  });

  group('a jump to a state through the document goes only to a state of the '
      'history as the engine still lists it', () {
    const String line = 'facts.fields.3.history';

    /// What the engine answers a jump to the first state with.
    const Map<String, Object?> wentToFirst = <String, Object?>{
      'current': 0,
      'label': 'Original',
    };
    late Harness h;
    late HistoryState shown;

    setUp(() async {
      h = Harness();
      Calls(h.document.history);
      await settle();
      shown = h.document.history.value!;
      expect(shown.steps, hasLength(greaterThan(1)));
    });

    /// How many lines were a read of the history alone.
    int historyReads() => h.rounds
        .where((List<String> calls) => calls.length == 1)
        .where((List<String> calls) => calls.single.startsWith('history'))
        .length;

    /// The id [history], a reply line of the history, gives the state at [place] of its listing.
    String idAt(String history, int place) =>
        ((jsonOf(history)['states']! as List<Object?>)[place]!
                as Map<String, Object?>)['id']!
            as String;

    /// What a jump to the first state of [history] is sent with: that state's id, and the one the
    /// history stands at as the state the jump expects.
    Map<String, Object?> jumpToFirst(String history) => <String, Object?>{
      'id': idAt(history, 0),
      'expect': historyStates(history).$1,
    };

    test(
      'names its step\'s state, and the state the value shows the document in '
      'as the one it expects, by the ids of the round that read the value, '
      'reads nothing more, and answers the label the engine says',
      () async {
        h.transport.reply = wentToFirst;
        expect(await h.document.goTo(shown.steps.first), 'Original');
        expect(historyReads(), 0);
        expectSent(h.transport, (
          'exec',
          <String, Object?>{
            'command': 'edit.history.goto',
            'params': jumpToFirst(recorded(line)),
          },
        ));
      },
    );

    test('names the ids of the last round that read the history, where it '
        'found a value equal to the one shown: a call that folds into a state '
        'gives it a new id, and changes nothing the value shows', () async {
      final String folded = withField(recorded(line), <Object>[
        'states',
        jsonOf(recorded(line))['current']!,
        'id',
      ], 'sFolded');
      h.engine.history(folded);
      await h.edit();
      expect(h.document.history.value, same(shown));
      h.transport.reply = wentToFirst;
      await h.document.goTo(shown.steps.first);
      expect(commandParams(h.transport).last, jumpToFirst(folded));
      expect(jumpToFirst(folded)['expect'], 'sFolded');
    });

    test('refuses a step of a value an earlier round made, and sends '
        'nothing', () async {
      h.engine.history(withStepOnTop(recorded(line), id: 'sNext'));
      await h.edit();
      final int lines = h.transport.lines.length;
      final int requests = h.transport.requests.length;
      expect(h.document.history.value, isNot(same(shown)));
      // An equal step of the value as it stands is another object, and names a place in it alone.
      await expectLater(
        h.document.goTo(shown.steps.first),
        throwsA(isA<InvalidParamsException>()),
      );
      expect(h.transport.lines, hasLength(lines));
      expect(h.transport.requests, hasLength(requests));
    });

    test('leaves a jump on a history that moved on with no round since to the '
        'engine, naming the state the value shows, and throws the engine\'s '
        'refusal as it is', () async {
      // The history moved with no round since, as a task that lands or another holder of the
      // engine moves it.
      h.engine.history(withStepOnTop(recorded(line), id: 'sElse'));
      const CommandFailedException refusal = CommandFailedException(
        EngineCommandIds.editHistoryGoto,
        'the engine\'s refusal',
        message: 'the engine\'s refusal',
      );
      h.transport.answerRequest = (String method, Map<String, Object?> _) {
        throw refusal;
      };
      await expectLater(
        h.document.goTo(shown.steps.first),
        throwsA(same(refusal)),
      );
      expect(historyReads(), 0);
      expect(commandParams(h.transport), <Map<String, Object?>>[
        jumpToFirst(recorded(line)),
      ]);
    });

    test('sends the jump after a call made through the document that left '
        'the history where it stood: the engine checks the state the jump '
        'expects, and nothing counts the calls', () async {
      await h.document.engine.exec('another.command');
      await settle();
      expect(h.document.history.value, same(shown));
      h.transport.reply = wentToFirst;
      expect(await h.document.goTo(shown.steps.first), 'Original');
      expect(commandParams(h.transport), <Map<String, Object?>>[
        <String, Object?>{},
        jumpToFirst(recorded(line)),
      ]);
    });
  });

  group('no state is held by an index or an id', () {
    test('the value is whole and new each round: a value taken before is '
        'left as it was, and a round that changes nothing leaves the same '
        'one', () async {
      final Rig rig = Rig('an edit, its undo and its redo');
      await rig.expectEverySliceIsTheEngines();
      final HistoryState first = rig.document.history.value!;
      await rig.document.engine.exec(
        'layer.newSolid',
        params: <String, Object?>{'name': 'B', 'color': '#00ff00'},
      );
      await rig.expectEverySliceIsTheEngines();
      final HistoryState second = rig.document.history.value!;
      expect(second, isNot(first));
      expect(first.current, 4, reason: 'the value taken before is as it was');
      expect(first.steps, hasLength(5));
      expect(
        () => second.steps.add(second.steps.first),
        throwsUnsupportedError,
      );
      await rig.document.undo();
      await rig.document.redo();
      await rig.expectEverySliceIsTheEngines();
      expect(rig.document.history.value, second);
    });

    test('nothing the slice shows is a state\'s id: it follows the labels, '
        'whatever ids the states hold', () async {
      final Harness h = Harness();
      final String line = recorded('facts.fields.3.history');
      final Calls calls = Calls(h.document.history);
      await settle();
      final HistoryState first = h.document.history.value!;
      expect(first.steps[1].label, 'Add Keyframe');

      // The same ids on the same places, each state now called something else.
      h.engine.history(
        withField(line, <Object>['states', 1, 'label'], 'Renamed'),
      );
      await h.edit();
      final HistoryState second = h.document.history.value!;
      expect(second.steps[1].label, 'Renamed');
      expect(second.steps[2].label, first.steps[2].label);
      expect(calls.count, 2);

      // Ids exchanged between two states: nothing the slice holds is an id.
      final String swapped = changed(line, (Map<String, Object?> json) {
        final List<Object?> list = json['states']! as List<Object?>;
        final Map<String, Object?> one = list[1]! as Map<String, Object?>;
        final Map<String, Object?> two = list[2]! as Map<String, Object?>;
        final Object? id = one['id'];
        one['id'] = two['id'];
        two['id'] = id;
      });
      h.engine.history(swapped);
      await h.edit();
      expect(h.document.history.value, first);
      h.expectAllAnswered();
    });

    test('neither the slice\'s value nor a step names a state by an index or '
        'an id', () async {
      final Map<String, Element> exported = await exportedNames();
      for (final String name in <String>['HistoryState', 'HistoryStep']) {
        final InterfaceElement type = exported[name]! as InterfaceElement;
        final List<String> members = <String>[
          for (final FieldElement field in type.fields) ?field.name,
          for (final MethodElement method in type.methods) ?method.name,
        ];
        expect(
          members.where(
            (String member) =>
                member.toLowerCase().contains('id') ||
                member.toLowerCase().contains('index'),
          ),
          isEmpty,
          reason: name,
        );
      }
    });
  });
}
