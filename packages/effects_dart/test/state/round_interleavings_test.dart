// The orders of events a document can meet: calls made and answered, rounds answered, listeners
// that come and go, the jobs read alone, bursts, and dispose. First the ones worth naming, each
// answered by hand, and then a long walk through orders nobody thought to name.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_jobs.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/recorded_engine.dart';
import '../support/recording_transport.dart';
import '../support/reply_changes.dart';
import '../support/turns.dart';

const String readProperty =
    'get_property {"comp":1,"layer":43,"path":"transform/opacity"}';

/// A length the recorded composition's reply is over and the recorded property's is under, so that
/// a document made with it reads the composition as it reads a big one.
const int smallBudget = 1000;

/// The number a reply built here holds in place of what the engine's state is.
const int marker = 987654321;

/// The number a reply built here holds, in a field no slice reads, in place of a count of the
/// times the engine wrote that reply anew: a reply that says nothing new is then another text all
/// the same.
const int serialMarker = 123456789;

/// What a slice of the walked document shows of the engine's state.
enum Watched {
  /// The playhead, which holds no id and is read by every round.
  playhead,

  /// The project, which holds no id and is read while it is listened to.
  project,

  /// A composition's layers: a slice that holds an id, over the walk's budget.
  layers,

  /// A property: a slice that holds an id, under the budget.
  property,
}

/// A stand-in engine with a state of its own, which every reply shows: the number of changes it
/// has made. It answers one line at a time, the oldest first, as the engine does.
///
/// Each reply is a recorded one with that number written into one field by a named change.
final class WalkedEngine {
  /// An engine that writes a reply anew, in a field no slice reads, whenever [writesAnew] says so.
  WalkedEngine(this._writesAnew);

  final bool Function() _writesAnew;

  /// How many changes the engine has made: one for each edit it answered and each finished task it
  /// applied.
  int version = 0;

  /// What the engine writes into the field no slice reads of each tool's reply. Each tool has a
  /// count of its own, so that a tool answers with the text it answered last about as often as
  /// with another: both a reply that is not parsed again and one that is parsed and says nothing
  /// new are then met at every turn of a walk, also across a time in which the tool was not read.
  final Map<String, int> _serials = <String, int>{};

  /// The tasks that have finished in the background, which the next read of the jobs applies.
  int finishedUnapplied = 0;

  /// The ids of the tasks a read of the jobs has applied.
  final List<String> applied = <String>[];

  static final String _state = asBridgeAnswers(
    'get_state',
    withField(
      withField(
        recorded('facts.fields.0.get_state'),
        <Object>['state', 'times'],
        <String, Object?>{'1': marker},
      ),
      <Object>['app', 'commands'],
      serialMarker,
    ),
  );
  static final String _project = asBridgeAnswers(
    'get_project',
    withField(
      withField(recorded('facts.fields.1.get_project'), <Object>[
        'items',
        0,
        'name',
      ], 'V$marker'),
      <Object>['time'],
      serialMarker,
    ),
  );
  static final String _composition = withField(
    withField(recorded('facts.fields.2.get_comp'), <Object>[
      'layers',
      0,
      'name',
    ], 'V$marker'),
    <Object>['resolutionFactor'],
    serialMarker,
  );
  static final String _property = withField(
    withField(recorded('b2facts.stale.0.get_property'), <Object>[
      'value',
    ], marker),
    <Object>['time'],
    serialMarker,
  );
  static final String _history = recorded('facts.fields.3.history');
  static final String _edit = recorded('b2facts.stale.1.set_property');
  static final String _finishedJobs = entryOf(
    recorded('jobline.line_first.2.batch'),
    0,
  );

  /// The reply line of the jobs with every applied task finished: the recorded finished task, once
  /// for each, under its id.
  String get _jobs => applied.isEmpty
      ? idleJobs
      : changed(_finishedJobs, (Map<String, Object?> json) {
          final Object? task = (json['finished']! as List<Object?>).single;
          json['finished'] = <Object?>[
            for (final String id in applied)
              <String, Object?>{...task! as Map<String, Object?>, 'id': id},
          ];
        });

  /// What the engine answers [line] with: a line of one call is an app's edit, which changes the
  /// state, and a batch is read call by call, in order.
  String answer(String line) {
    final Object? message = jsonDecode(line);
    if (message is! List<Object?>) {
      version++;
      return _edit;
    }
    return '[${message.map(_answerTo).join(',')}]';
  }

  String _answerTo(Object? call) {
    if (call case {'id': final int id, 'params': {'name': final String tool}}) {
      final String reply = switch (tool) {
        'command_run' => _applyingFinishedTasks(),
        'get_state' => _state,
        'history' => _history,
        'get_project' => _project,
        'get_comp' => _composition,
        'get_property' => _property,
        _ => throw TestFailure('the walk has no reply for $tool'),
      };
      final int serial = _serials.update(
        tool,
        (int written) => _writesAnew() ? written + 1 : written,
        ifAbsent: () => 0,
      );
      return reIdentified(reply, id)
          .replaceFirst('$marker', '$version')
          .replaceFirst('$serialMarker', '$serial');
    }
    throw TestFailure('the stand-in was sent what is no tool call: $call');
  }

  /// The reply of the jobs, which applies the finished tasks as EffectCraft's command line, where
  /// the sessions were recorded, does: each changes the state for every read after it.
  String _applyingFinishedTasks() {
    while (finishedUnapplied > 0) {
      finishedUnapplied--;
      version++;
      applied.add('task:${applied.length + 1}');
    }
    return _jobs;
  }
}

/// The state of the engine [slice] shows, which [watched] reads from the field the walked engine
/// writes it into.
int versionOf(Watched watched, DocumentSlice<Object> slice) =>
    switch (slice.value) {
      final PlayheadState playhead => playhead.ticksOf(1),
      final ProjectState project => int.parse(
        project.items.first.name.substring(1),
      ),
      final CompositionLayers layers => int.parse(
        layers.layers.first.name.substring(1),
      ),
      final PropertyState property => (property.value! as num).toInt(),
      _ => throw TestFailure('${watched.name} holds ${slice.value}'),
    };

/// What a line the document sent is.
enum Sent {
  /// An app's own line.
  edit,

  /// A read of the jobs alone.
  jobsAlone,

  /// The first line of a round.
  round,

  /// The second line of a round: the reads over the budget.
  heavy,
}

final Map<String, Sent> _kinds = <String, Sent>{};

/// What [line] is, by the calls it makes.
Sent kindOf(String line) => _kinds[line] ??= () {
  if (!line.startsWith('[')) {
    return Sent.edit;
  }
  final List<String> calls = callsOf(line);
  if (calls.contains(eagerReads[1])) {
    return Sent.round;
  }
  return calls.length == 1 && calls.single == eagerReads.first
      ? Sent.jobsAlone
      : Sent.heavy;
}();

/// One listener of the walk, which checks as it is told that it is told of a change.
final class Listening {
  /// A listener of [slice], which shows [watched], from the walk's step [since].
  Listening(this.watched, this.slice, this.since) {
    _seen = slice.value;
    slice.addListener(_told);
  }

  /// What the slice shows.
  final Watched watched;

  /// The slice.
  final DocumentSlice<Object> slice;

  /// The step of the walk at which the listener came.
  final int since;

  Object? _seen;

  /// How often the listener was told.
  int told = 0;

  /// What the listener was told that it should not have been.
  final List<String> wrongly = <String>[];

  void _told() {
    told++;
    if (!slice.isClosed && slice.value == _seen) {
      wrongly.add('${watched.name} was told of no change');
    }
    _seen = slice.value;
  }

  /// Stops listening.
  void stop() => slice.removeListener(_told);
}

/// One ask for fresh state the walk made.
final class Refresh {
  /// An ask made at [step], when every edit sent would leave the engine at [floor] at least.
  Refresh(this.step, this.floor);

  /// The step of the walk at which the ask was made.
  final int step;

  /// The state of the engine once every edit sent before the ask was answered.
  final int floor;

  /// What the ask was answered with, or `null` while it waits.
  RefreshOutcome? answer;

  /// Whether the ask was answered.
  bool get answered => answer != null;
}

/// One walk of a document through a random order of events.
final class DocumentWalk {
  /// A walk whose choices are made by [random].
  DocumentWalk(this.random) {
    transport = RecordingTransport(answerLine: engine.answer)..holdLines = true;
    document = turns.run(
      () => EffectsDocument(transport, heavyReadLength: smallBudget),
    );
  }

  final Random random;
  final Turns turns = Turns();
  late final WalkedEngine engine = WalkedEngine(random.nextBool);
  late final RecordingTransport transport;
  late final EffectsDocument document;

  final Map<Watched, Listening> listening = <Watched, Listening>{};
  final List<Listening> everyListener = <Listening>[];
  final List<Refresh> refreshes = <Refresh>[];
  Completer<void>? burst;

  /// How many bursts the document still holds open: one that the walk has ended is the
  /// document's until the turn in which its end is taken in.
  int burstsTheDocumentHolds = 0;

  /// How many it held when the step that is being made began. Within one turn a burst's end and a
  /// round's end are taken in in whatever order their futures complete, so a round that found a
  /// burst open may answer after the walk has seen that burst end: what a round can have found
  /// open is what was open as the turn began.
  int _burstsAsTheStepBegan = 0;

  /// How many refreshes were answered while a burst was open, with what it left for its end.
  int answeredInsideABurst = 0;
  bool disposed = false;
  int checkedLines = 0;
  int roundsAtDispose = 0;
  int toldAtDispose = 0;
  List<Object?> heldAtDispose = const <Object?>[];

  /// What happened, for a failure to name.
  final List<String> trace = <String>[];

  /// Fails, naming what happened, unless [holds].
  void must(bool holds, String rule) {
    if (!holds) {
      fail('$rule, after: ${trace.join(', ')}');
    }
  }

  DocumentSlice<Object> _sliceOf(Watched watched) => switch (watched) {
    Watched.playhead => document.playhead,
    Watched.project => document.project,
    Watched.layers => document.composition(1).layers,
    Watched.property =>
      document.composition(1).layer(43).property('transform/opacity'),
  };

  /// How many lines of rounds were sent, first lines and second ones.
  int get _roundLines => transport.lines
      .map(kindOf)
      .where((Sent sent) => sent == Sent.round || sent == Sent.heavy)
      .length;

  /// How often the listeners of the walk were told, all together.
  int get _told => everyListener.fold(
    0,
    (int told, Listening listener) => told + listener.told,
  );

  int get _editsUnanswered => transport.held
      .where((HeldLine held) => kindOf(held.line) == Sent.edit)
      .length;

  /// The things that can happen now, each with what makes it happen.
  Map<String, void Function()> get _possible => <String, void Function()>{
    if (turns.isPending) 'turn': turns.turn,
    if (transport.held.isNotEmpty) 'answer': transport.answerHeld,
    'edit': () => unawaited(document.engine.mcp(setOpacityLine)),
    for (final Watched watched in Watched.values)
      if (listening.containsKey(watched))
        'unlisten ${watched.name}': () => listening.remove(watched)!.stop()
      else
        'listen ${watched.name}': () {
          // As a widget does: the slice is asked of the document where it is listened to.
          final Listening listener = Listening(
            watched,
            _sliceOf(watched),
            trace.length,
          );
          listening[watched] = listener;
          everyListener.add(listener);
        },
    'refresh': () {
      final Refresh refresh = Refresh(
        trace.length,
        engine.version + _editsUnanswered,
      );
      refreshes.add(refresh);
      unawaited(
        document.refresh().then(
          (RefreshOutcome outcome) => _answered(refresh, outcome),
        ),
      );
    },
    'a task finishes': () => engine.finishedUnapplied++,
    'jobs alone': () => unawaited(DocumentJobs.readAlone(document)),
    if (burst == null)
      'burst begins': () {
        final Completer<void> ends = burst = Completer<void>();
        burstsTheDocumentHolds++;
        unawaited(
          document
              .burst(() => ends.future)
              .then((_) => burstsTheDocumentHolds--),
        );
      }
    else
      'burst ends': () {
        burst!.complete();
        burst = null;
      },
  };

  /// What a refresh promises when it is answered. Told that everything was read, every slice
  /// that was listened to when it was asked for is at least as new as the ask. Told that reads
  /// were left for a burst, one is open, and every such slice but the one over the budget is as
  /// new as that. Told that the document was disposed of, it was, and a document that was is
  /// told nothing else.
  void _answered(Refresh refresh, RefreshOutcome outcome) {
    refresh.answer = outcome;
    must(
      (outcome == RefreshOutcome.disposed) == disposed,
      disposed
          ? 'a refresh was told ${outcome.name} by a document that was '
                'disposed of'
          : 'a refresh was told that the document was disposed of, though it '
                'was not',
    );
    if (disposed) {
      return;
    }
    final bool readAll = outcome == RefreshOutcome.readEverything;
    must(
      readAll || _burstsAsTheStepBegan > 0,
      'a refresh was told that reads were left for a burst, though no burst '
      'was open',
    );
    if (!readAll) {
      answeredInsideABurst++;
    }
    for (final Listening listener in listening.values) {
      if (listener.since < refresh.step &&
          (readAll || listener.watched != Watched.layers)) {
        must(
          listener.slice.value != null &&
              versionOf(listener.watched, listener.slice) >= refresh.floor,
          'a refresh was answered while ${listener.watched.name} was older '
          'than the ask',
        );
      }
    }
  }

  /// Makes one thing happen, chosen among what can, and checks what the document promises.
  ///
  /// A turn and an answer are each as likely as everything else together, so that rounds run
  /// through the middle of what the app does rather than pile up behind it.
  void step() {
    final Map<String, void Function()> possible = _possible;
    final List<String> choices = <String>[
      for (final String what in possible.keys)
        for (
          int weight = what == 'turn' || what == 'answer' ? 12 : 1;
          weight > 0;
          weight--
        )
          what,
    ];
    final String chosen = choices[random.nextInt(choices.length)];
    _happens(chosen, possible[chosen]!);
  }

  void _happens(String what, void Function() happen) {
    trace.add(what);
    _burstsAsTheStepBegan = burstsTheDocumentHolds;
    turns.run(happen);
    _check();
  }

  /// Disposes of the document, after which no round sends a line and nobody is kept waiting.
  void dispose() {
    _happens('dispose', () => unawaited(document.dispose()));
    disposed = true;
    roundsAtDispose = _roundLines;
    toldAtDispose = _told;
    heldAtDispose = <Object?>[
      for (final Listening listener in everyListener) listener.slice.value,
    ];
  }

  /// Lets everything that was started end: every burst, every line and every turn.
  void settle() {
    if (burst != null) {
      _happens('burst ends', _possible['burst ends']!);
    }
    while (turns.isPending || transport.held.isNotEmpty) {
      if (turns.isPending) {
        _happens('turn', turns.turn);
      } else {
        _happens('answer', transport.answerHeld);
      }
    }
  }

  void _check() {
    // What was sent since the last look.
    for (; checkedLines < transport.lines.length; checkedLines++) {
      final String line = transport.lines[checkedLines];
      final List<String> calls = line.startsWith('[')
          ? callsOf(line)
          : const <String>[];
      switch (kindOf(line)) {
        case Sent.edit || Sent.jobsAlone:
          break;
        case Sent.round:
          must(
            calls.take(3).join('|') == eagerReads.join('|'),
            'a round did not start with the jobs, the state and the history',
          );
          must(
            !calls.contains(readProject) || calls[3] == readProject,
            'a round did not read the project right after them',
          );
          must(
            calls.contains(readProject) ||
                !(calls.contains(readComposition) ||
                    calls.contains(readProperty)),
            'a round read a slice that holds an id without the project',
          );
        case Sent.heavy:
          must(
            _editsUnanswered == 0 && burst == null,
            'a slice over the budget was read while a call was unanswered or '
            'a burst was open',
          );
      }
    }
    must(
      transport.held
              .where(
                (HeldLine held) =>
                    kindOf(held.line) == Sent.round ||
                    kindOf(held.line) == Sent.heavy,
              )
              .length <=
          1,
      'two rounds were in flight at once',
    );
    must(
      !transport.held.any(
            (HeldLine held) => kindOf(held.line) == Sent.jobsAlone,
          ) ||
          !transport.held.any(
            (HeldLine held) =>
                kindOf(held.line) == Sent.round ||
                kindOf(held.line) == Sent.heavy,
          ),
      'a read of the jobs alone and a line of a round were in flight at once',
    );
    for (final Listening listener in everyListener) {
      must(listener.wrongly.isEmpty, listener.wrongly.join('; '));
    }
    if (disposed) {
      must(
        _roundLines == roundsAtDispose,
        'a round sent a line after the document was disposed of',
      );
      must(
        _told == toldAtDispose,
        'a listener was told after the document was disposed of',
      );
      for (int index = 0; index < heldAtDispose.length; index++) {
        must(
          identical(everyListener[index].slice.value, heldAtDispose[index]),
          'a slice took a value after the document was disposed of',
        );
      }
      if (!turns.isPending) {
        must(
          refreshes.every((Refresh refresh) => refresh.answered),
          'a refresh was kept waiting by a document that was disposed of',
        );
      }
      return;
    }
    // Nothing is in flight: what is listened to must be the engine's state as it is, since no
    // round is on its way to mend it. Inside a burst that holds for every slice but the one over
    // the budget, which waits for the burst's end with what it last read: the others stay current
    // round by round.
    if (turns.isPending || transport.held.isNotEmpty) {
      return;
    }
    for (final Listening listener in listening.values) {
      must(
        !listener.slice.isClosed,
        '${listener.watched.name} closed, though what it holds is there',
      );
      if (burst != null && listener.watched == Watched.layers) {
        must(
          listener.slice.value != null,
          'layers were never read, though a first read is no read over the '
          'budget',
        );
        continue;
      }
      must(
        listener.slice.value != null &&
            versionOf(listener.watched, listener.slice) == engine.version,
        '${listener.watched.name} was left stale with no round to come: it '
        'shows ${listener.slice.value == null ? 'nothing' : versionOf(listener.watched, listener.slice)} '
        'and the engine is at ${engine.version}',
      );
    }
    must(document.error.value == null, 'a round failed');
    // Inside a burst too: a refresh never waits for a burst's end, which may never come.
    must(
      refreshes.every((Refresh refresh) => refresh.answered),
      'a refresh was kept waiting with no round to come',
    );
  }
}

void main() {
  group('a walk through orders of events nobody named', () {
    test('never runs two rounds at once, never leaves a listened slice stale '
        'with no round to come, never keeps a refresh waiting, for a burst '
        'least of all, or answers it early or wrongly, never reads a slice '
        'over the budget inside a burst, tells a listener only of a change, '
        'and does nothing once disposed of', () {
      final Random random = Random(20261123);
      final Map<Sent, int> sent = <Sent, int>{};
      final Map<RefreshOutcome?, int> refreshed = <RefreshOutcome?, int>{};
      int insideABurst = 0;
      for (int walked = 0; walked < 300; walked++) {
        final DocumentWalk walk = DocumentWalk(random);
        for (int step = 0; step < 120; step++) {
          walk.step();
        }
        walk.settle();
        // One walk in four ends with the document disposed of in the middle of things.
        if (walked % 4 == 0) {
          for (int step = 0; step < 20; step++) {
            walk.step();
          }
          walk.dispose();
          for (int step = 0; step < 20; step++) {
            walk.step();
          }
          walk.settle();
        }
        for (final String line in walk.transport.lines) {
          sent.update(
            kindOf(line),
            (int count) => count + 1,
            ifAbsent: () => 1,
          );
        }
        insideABurst += walk.answeredInsideABurst;
        for (final Refresh refresh in walk.refreshes) {
          refreshed.update(
            refresh.answer,
            (int count) => count + 1,
            ifAbsent: () => 1,
          );
        }
      }
      // The walks went where the rules are: thousands of rounds, and second lines among them,
      // and refreshes answered each way, none left waiting.
      printOnFailure('$sent $refreshed $insideABurst');
      expect(sent[Sent.round], greaterThan(5000));
      expect(sent[Sent.heavy], greaterThan(500));
      expect(sent[Sent.edit], greaterThan(1500));
      // A read alone asked for while a round runs or is about to is that round's, and is not sent.
      expect(sent[Sent.jobsAlone], greaterThan(500));
      expect(refreshed[RefreshOutcome.readEverything], greaterThan(1500));
      expect(refreshed[RefreshOutcome.leftForBurst], insideABurst);
      expect(insideABurst, greaterThan(200));
      expect(refreshed[RefreshOutcome.disposed], greaterThan(50));
      expect(refreshed[null], isNull);
    });
  });

  group('a listener', () {
    late Harness h;

    setUp(() => h = Harness());

    tearDown(() => h.expectAllAnswered());

    test('that comes while a round is in flight is read by the round queued '
        'behind it, which the round in flight does not wait for', () async {
      h.transport.holdLines = true;
      bool refreshed = false;
      unawaited(h.document.refresh().then((_) => refreshed = true));
      await settle();
      expect(h.rounds, <List<String>>[eagerReads]);
      final Calls project = Calls(h.document.project);
      await settle();
      expect(h.transport.held, hasLength(1), reason: 'one round in flight');
      h.transport.answerHeld();
      await settle();
      expect(refreshed, isTrue);
      expect(h.document.project.value, isNull, reason: 'that round read none');
      expect(h.rounds.last, <String>[...eagerReads, readProject]);
      h.transport.answerHeld();
      await settle();
      expect(h.document.project.value, isNotNull);
      expect(project.count, 1);
      expect(h.transport.held, isEmpty);
    });

    test(
      'that leaves while its round is in flight is not told, and one that '
      'comes back before a round starts holds what that round read',
      () async {
        final DocumentSlice<CompositionLayers> layers = h.document
            .composition(1)
            .layers;
        final Calls first = Calls(layers);
        await settle();
        h.transport.holdLines = true;
        h.engine.composition(recorded('facts2.ids_reuse.3.get_comp'));
        unawaited(h.document.engine.exec('a.command'));
        await settle();
        expect(h.rounds.last, contains(readComposition));
        first.stop();
        h.transport.answerHeld();
        await settle();
        expect(first.count, 1, reason: 'it had left');
        expect(layers.isClosed, isFalse, reason: 'no round has started since');
        expect(
          layers.value!.layers,
          hasLength(8),
          reason: 'the reply was taken',
        );
        final Calls second = Calls(layers);
        await settle();
        expect(h.transport.lines, hasLength(2), reason: 'it asks for no round');
        expect(second.count, 0);
        // The next round reads it for the listener that came.
        h.engine.composition(recorded('facts2.ids_reuse.8.get_comp'));
        unawaited(h.document.engine.exec('a.command'));
        await settle();
        h.transport.answerHeld();
        await settle();
        expect(layers.value!.layers, hasLength(7));
        expect(second.count, 1);
      },
    );

    test(
      'that leaves and comes back in one go, as a widget that is rebuilt '
      'does, keeps its slice though a round was asked for in between',
      () async {
        final LayerSlices layer = h.document.composition(1).layer(43);
        h.engine.property(
          recorded('b2facts.stale.0.get_property'),
          comp: 1,
          path: 'transform/opacity',
        );
        final DocumentSlice<PropertyState> property = layer.property(
          'transform/opacity',
        );
        final Calls first = Calls(property);
        await settle();
        // A call is answered and asks for its round, which starts once this code has finished.
        await h.document.engine.exec('a.command');
        first.stop();
        final DocumentSlice<PropertyState> rebuilt = layer.property(
          'transform/opacity',
        );
        final Calls second = Calls(rebuilt);
        await settle();
        expect(rebuilt, same(property));
        expect(property.isClosed, isFalse);
        expect(h.rounds.last, contains(readProperty));
        expect((first.count, second.count), (1, 0));
      },
    );
  });

  group('a document disposed of', () {
    late Harness h;

    setUp(() => h = Harness(heavyReadLength: smallBudget));

    test('between the two lines of a round sends no second line, tells nobody '
        'and keeps no refresh waiting', () async {
      final DocumentSlice<CompositionLayers> layers = h.document
          .composition(1)
          .layers;
      final Calls calls = Calls(layers);
      await settle();
      h.transport.holdLines = true;
      h.engine.composition(recorded('facts2.ids_reuse.3.get_comp'));
      bool refreshed = false;
      unawaited(h.document.refresh().then((_) => refreshed = true));
      await settle();
      expect(h.rounds.last, <String>[...eagerReads, readProject]);
      await h.document.dispose();
      h.transport.answerHeld();
      await settle();
      expect(refreshed, isTrue);
      expect(h.transport.held, isEmpty, reason: 'no second line');
      expect(h.rounds, hasLength(2));
      expect(calls.count, 1);
    });

    test('while the second line of a round is in flight takes nothing from '
        'it', () async {
      final DocumentSlice<CompositionLayers> layers = h.document
          .composition(1)
          .layers;
      final Calls calls = Calls(layers);
      await settle();
      h.transport.holdLines = true;
      h.engine.composition(recorded('facts2.ids_reuse.3.get_comp'));
      unawaited(h.document.refresh());
      await settle();
      h.transport.answerHeld();
      await settle();
      expect(h.rounds.last, <String>[readComposition]);
      await h.document.dispose();
      h.transport.answerHeld();
      await settle();
      expect(layers.value!.layers, hasLength(7), reason: 'as it was');
      expect(calls.count, 1);
    });
  });

  group('a call', () {
    late Harness h;
    late DocumentSlice<CompositionLayers> layers;

    setUp(() async {
      h = Harness(heavyReadLength: smallBudget);
      layers = h.document.composition(1).layers;
      Calls(layers);
      await settle();
      h.transport.holdLines = true;
    });

    test(
      'answered while the second line of a round is in flight is followed '
      'by a whole round, which reads the slice over the budget again',
      () async {
        unawaited(h.document.refresh());
        await settle();
        h.transport.answerHeld();
        await settle();
        expect(h.rounds.last, <String>[readComposition]);
        // The engine answers the line in flight, and then the call, which changed the composition.
        await h.document.engine.exec('a.command');
        h.transport.answerHeld();
        await settle();
        expect(layers.value!.layers, hasLength(7));
        h.engine.composition(recorded('facts2.ids_reuse.3.get_comp'));
        expect(h.rounds.last, <String>[...eagerReads, readProject]);
        h.transport.answerHeld();
        await settle();
        expect(h.rounds.last, <String>[readComposition]);
        h.transport.answerHeld();
        await settle();
        expect(layers.value!.layers, hasLength(8));
        expect(h.transport.held, isEmpty);
        expect(h.rounds, hasLength(5));
      },
    );

    test(
      'made between the two lines of a round keeps that round from reading '
      'the slice over the budget, and the round it asks for reads it',
      () async {
        bool refreshed = false;
        unawaited(h.document.refresh().then((_) => refreshed = true));
        await settle();
        h.transport.holdRequests = true;
        unawaited(h.document.engine.exec('a.command'));
        await settle();
        h.transport.answerHeld();
        await settle();
        expect(h.rounds.last, <String>[...eagerReads, readProject]);
        expect(h.transport.held, isEmpty, reason: 'the round ended there');
        expect(refreshed, isFalse, reason: 'the layers were not read');
        h.engine.composition(recorded('facts2.ids_reuse.3.get_comp'));
        h.transport.answerHeldRequest();
        await settle();
        h.transport.answerHeld();
        await settle();
        expect(h.rounds.last, <String>[readComposition]);
        h.transport.answerHeld();
        await settle();
        expect(refreshed, isTrue);
        expect(layers.value!.layers, hasLength(8));
      },
    );
  });

  group('a read of the jobs alone', () {
    late Harness h;
    final String oneFinished = entryOf(
      recorded('jobline.line_first.2.batch'),
      0,
    );

    setUp(() => h = Harness());

    test(
      'asked for while a round is in flight is that round\'s: it is not '
      'sent, and the round\'s own read of the jobs applies the task',
      () async {
        final Calls project = Calls(h.document.project);
        await settle();
        h.transport.holdLines = true;
        unawaited(h.document.refresh());
        await settle();
        unawaited(DocumentJobs.readAlone(h.document));
        await settle();
        expect(h.transport.held, hasLength(1), reason: 'the round alone');
        // The engine finished the task before it answered the round, whose jobs read applies it for
        // every read after it in the line.
        h.engine
          ..jobs(oneFinished)
          ..project(recorded('facts2.ids_reuse.2.get_project'));
        h.transport.answerHeld();
        await settle();
        expect(h.transport.held, isEmpty);
        expect(h.rounds, hasLength(2));
        expect(DocumentJobs.last(h.document)!.finishedIds, <String>['task:1']);
        expect(h.document.project.value!.items.first.layerCount, 8);
        expect(project.count, 2);
      },
    );

    test('in flight as a round is asked for keeps the round\'s line back until '
        'it was answered, and one that shows a finished task is followed by '
        'one round more, queued behind that one', () async {
      Calls(h.document.project);
      await settle();
      h.transport.holdLines = true;
      unawaited(DocumentJobs.readAlone(h.document));
      await settle();
      unawaited(h.document.refresh());
      await settle();
      expect(h.transport.held.map((HeldLine held) => held.line), <String>[
        jobsAloneLine,
      ], reason: 'the round waits for the read alone');
      h.engine.jobs(oneFinished);
      h.transport.answerHeld();
      await settle();
      expect(h.transport.held, hasLength(1), reason: 'the round is in flight');
      expect(h.rounds.last, <String>[...eagerReads, readProject]);
      h.transport.answerHeld();
      await settle();
      expect(h.transport.held, hasLength(1), reason: 'the one it asked for');
      h.transport.answerHeld();
      await settle();
      expect(h.transport.held, isEmpty);
      expect(DocumentJobs.last(h.document)!.finishedIds, <String>['task:1']);
    });
  });
}
