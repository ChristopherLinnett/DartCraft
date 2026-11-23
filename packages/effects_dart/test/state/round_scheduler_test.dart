import 'dart:async';

import 'package:effects_dart/src/state/round_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/turns.dart';

/// What a scheduler of these tests answers an ask with, by how the ask ended.
enum Told {
  /// A round that started after the ask read everything.
  readEverything,

  /// A round that started after the ask left reads for later.
  leftForLater,

  /// The scheduler was stopped.
  stopped,
}

/// A scheduler of [round] that answers its asks with a [Told].
RoundScheduler<Told> scheduling(RunRound round) => RoundScheduler<Told>(
  round,
  readEverything: Told.readEverything,
  leftForLater: Told.leftForLater,
  stopped: Told.stopped,
);

/// Rounds a test ends by hand.
final class Rounds {
  /// The rounds that have started and not ended, the oldest first.
  final List<Completer<RoundEnd>> running = <Completer<RoundEnd>>[];

  /// How many rounds have started.
  int started = 0;

  /// What each round was told, as it started, about a round queued behind it.
  final List<bool Function()> isAnotherQueued = <bool Function()>[];

  /// The round function a scheduler is given.
  Future<RoundEnd> run(bool Function() isAnotherQueued) {
    started++;
    this.isAnotherQueued.add(isAnotherQueued);
    final Completer<RoundEnd> round = Completer<RoundEnd>();
    running.add(round);
    return round.future;
  }

  /// Ends the oldest round, which read everything unless [as] says otherwise.
  Future<void> end({RoundEnd as = RoundEnd.readEverything}) async {
    running.removeAt(0).complete(as);
    await pumpEventQueue();
  }
}

/// One thing that can happen to a scheduler.
enum Event {
  /// A round is asked for.
  ask,

  /// The code that is running finishes, and what it left to do afterwards is done.
  turn,

  /// The round in flight ends, having read everything.
  endsHavingReadAll,

  /// The round in flight ends, having left reads to a round that is to come.
  endsLeavingReadsToTheNext,

  /// The round in flight ends, having left reads for a time nothing says is near.
  endsLeavingReadsForLater,

  /// The scheduler is stopped.
  stop;

  /// How a round ends by this event, or `null` when the event ends none.
  RoundEnd? get ends => switch (this) {
    endsHavingReadAll => RoundEnd.readEverything,
    endsLeavingReadsToTheNext => RoundEnd.leftToTheNextRound,
    endsLeavingReadsForLater => RoundEnd.leftForLater,
    ask || turn || stop => null,
  };
}

/// One ask made of a scheduler.
final class Ask {
  /// An ask made when [roundsStarted] rounds had started.
  Ask(this.roundsStarted);

  /// How many rounds had started when the ask was made: a round counts for it from this one on.
  final int roundsStarted;

  /// What the ask was answered with, each time it was.
  final List<Told> answers = <Told>[];
}

/// A scheduler walked through one order of events, with what it must do checked at every step.
///
/// The scheduler's states are these four, and [_check] holds each to what it promises:
///
/// - idle: no round in flight and none to start;
/// - starting: a round was asked for and starts at the next turn;
/// - in flight: one round runs and none waits behind it;
/// - in flight with one queued: an ask came while the round ran.
final class Walk {
  /// A walk of a new scheduler.
  Walk() {
    _scheduler = _turns.run(() => scheduling(_round));
  }

  final Turns _turns = Turns();
  late final RoundScheduler<Told> _scheduler;
  final List<Ask> _asks = <Ask>[];

  /// How each round ended, or `null` while it is in flight.
  final List<RoundEnd?> _rounds = <RoundEnd?>[];

  Completer<RoundEnd>? _inFlight;
  bool Function()? _isAnotherQueued;
  bool _stopped = false;

  /// The events that have happened, for a failure to name.
  final List<Event> path = <Event>[];

  /// Fails, naming the order of events, unless [holds].
  void _must(bool holds, String rule) {
    if (!holds) {
      fail('$rule, after ${path.map((Event event) => event.name).join(', ')}');
    }
  }

  Future<RoundEnd> _round(bool Function() isAnotherQueued) {
    _must(_inFlight == null, 'two rounds ran at once');
    _must(!_stopped, 'a round started after the scheduler was stopped');
    _must(
      _wasAskedSince(_rounds.length),
      'a round started that nobody asked for since the one before it started',
    );
    _isAnotherQueued = isAnotherQueued;
    _rounds.add(null);
    return (_inFlight = Completer<RoundEnd>()).future;
  }

  /// Whether an ask was made after [started] rounds had started.
  bool _wasAskedSince(int started) =>
      _asks.any((Ask ask) => ask.roundsStarted >= started);

  /// How the first round ended that started after [started] rounds had and that answers whoever
  /// waits for it: one that read everything, or one that left reads for later. `null` when there
  /// is none yet: every round since left its reads to the next, or is in flight.
  RoundEnd? _answeredBy(int started) => _rounds
      .skip(started)
      .where(
        (RoundEnd? end) =>
            end == RoundEnd.readEverything || end == RoundEnd.leftForLater,
      )
      .firstOrNull;

  /// Whether [event] can happen now and would change anything.
  bool allows(Event event) => switch (event) {
    Event.ask => true,
    Event.turn => _turns.isPending,
    Event.endsHavingReadAll ||
    Event.endsLeavingReadsToTheNext ||
    Event.endsLeavingReadsForLater => _inFlight != null,
    Event.stop => !_stopped,
  };

  /// Makes [event] happen, and checks what the scheduler promises.
  void apply(Event event) {
    path.add(event);
    switch (event) {
      case Event.ask:
        final Ask ask = Ask(_rounds.length);
        _asks.add(ask);
        _turns.run(() => unawaited(_scheduler.request().then(ask.answers.add)));
        _must(
          _rounds.length == ask.roundsStarted,
          'a round started inside the ask, before the code that asked had '
          'finished',
        );
      case Event.turn:
        _turns.turn();
      case Event.endsHavingReadAll ||
          Event.endsLeavingReadsToTheNext ||
          Event.endsLeavingReadsForLater:
        _rounds[_rounds.length - 1] = event.ends;
        final Completer<RoundEnd> round = _inFlight!;
        _inFlight = null;
        round.complete(event.ends);
      case Event.stop:
        _stopped = true;
        _scheduler.stop();
    }
    _check();
  }

  /// What holds after every event, and what holds once nothing is left to do.
  void _check() {
    for (final Ask ask in _asks) {
      _must(ask.answers.length < 2, 'an ask was answered twice');
      if (ask.answers.isEmpty) {
        continue;
      }
      final RoundEnd? answeredBy = _answeredBy(ask.roundsStarted);
      switch (ask.answers.single) {
        case Told.readEverything:
          _must(
            answeredBy == RoundEnd.readEverything,
            'an ask was told that everything was read before a round that '
            'started after it had read everything',
          );
        case Told.leftForLater:
          _must(
            answeredBy == RoundEnd.leftForLater,
            'an ask was told that reads were left for later, though no round '
            'that started after it left them so',
          );
        case Told.stopped:
          _must(
            _stopped,
            'an ask was told that the scheduler was stopped, though it was '
            'not',
          );
      }
    }
    if (!_stopped && _inFlight != null) {
      _must(
        _isAnotherQueued!() == _wasAskedSince(_rounds.length),
        'the round in flight was told wrongly whether another waits behind it',
      );
    }
    if (_turns.isPending) {
      return;
    }
    for (final Ask ask in _asks) {
      _must(
        ask.answers.length == 1 ||
            !(_stopped || _answeredBy(ask.roundsStarted) != null),
        'an ask was kept waiting though a round that started after it had '
        'read everything or left reads for later, or though the scheduler '
        'was stopped',
      );
    }
    _must(
      _stopped || _inFlight != null || !_wasAskedSince(_rounds.length),
      'an ask was made and no round started after it',
    );
  }
}

void main() {
  test('worked through as a state machine, in every order of events up to '
      'twelve: never two rounds at once, never a round nobody asked for, '
      'never an ask lost, never one answered early, wrongly, twice or kept '
      'waiting, and nothing after it is stopped', () {
    int orders = 0;
    void explore(List<Event> path) {
      final Walk walk = Walk();
      path.forEach(walk.apply);
      orders++;
      if (path.length == 12) {
        return;
      }
      for (final Event event in Event.values) {
        if (walk.allows(event)) {
          explore(<Event>[...path, event]);
        }
      }
    }

    explore(const <Event>[]);
    expect(orders, greaterThan(100000));
  });

  late Rounds rounds;
  late RoundScheduler<Told> scheduler;

  setUp(() {
    rounds = Rounds();
    scheduler = scheduling(rounds.run);
  });

  test('an ask starts a round once the code that asked has finished', () async {
    unawaited(scheduler.request());
    expect(rounds.started, 0);
    await pumpEventQueue();
    expect(rounds.started, 1);
  });

  test('asks made together share one round', () async {
    for (int ask = 0; ask < 5; ask++) {
      unawaited(scheduler.request());
    }
    await pumpEventQueue();
    expect(rounds.started, 1);
    await rounds.end();
    expect(rounds.started, 1);
  });

  test('asks made while a round runs queue exactly one more, which starts when '
      'the running one ends', () async {
    unawaited(scheduler.request());
    await pumpEventQueue();
    for (int ask = 0; ask < 100; ask++) {
      unawaited(scheduler.request());
      await pumpEventQueue();
      expect(rounds.started, 1, reason: 'one round in flight');
      expect(rounds.running, hasLength(1));
    }
    await rounds.end();
    expect(rounds.started, 2, reason: 'the one that was queued');
    expect(rounds.running, hasLength(1));
    await rounds.end();
    expect(rounds.started, 2, reason: 'nothing more was asked');
    expect(rounds.running, isEmpty);
  });

  test(
    'an ask is answered when a round that started after it has ended',
    () async {
      bool first = false;
      bool second = false;
      unawaited(scheduler.request().then((_) => first = true));
      await pumpEventQueue();
      // Asked while the first round runs: that round started before the ask, so it does not count.
      unawaited(scheduler.request().then((_) => second = true));
      await pumpEventQueue();
      expect((first, second), (false, false));
      await rounds.end();
      expect((first, second), (true, false));
      await rounds.end();
      expect((first, second), (true, true));
    },
  );

  test('a round is told whether another waits behind it', () async {
    unawaited(scheduler.request());
    await pumpEventQueue();
    expect(rounds.isAnotherQueued.single(), isFalse);
    unawaited(scheduler.request());
    expect(rounds.isAnotherQueued.single(), isTrue);
    await rounds.end();
    expect(rounds.isAnotherQueued.last(), isFalse);
  });

  test(
    'a round that leaves reads to the one queued behind it hands its waiters '
    'on to that one',
    () async {
      bool answered = false;
      unawaited(scheduler.request().then((_) => answered = true));
      await pumpEventQueue();
      unawaited(scheduler.request());
      await rounds.end(as: RoundEnd.leftToTheNextRound);
      expect(answered, isFalse, reason: 'its round did not read everything');
      expect(rounds.started, 2);
      await rounds.end();
      expect(answered, isTrue);
    },
  );

  test('a round that leaves reads to a round that is yet to be asked for keeps '
      'its waiters for that one', () async {
    bool answered = false;
    unawaited(scheduler.request().then((_) => answered = true));
    await pumpEventQueue();
    await rounds.end(as: RoundEnd.leftToTheNextRound);
    expect(answered, isFalse);
    expect(rounds.started, 1, reason: 'nothing asked for another yet');
    unawaited(scheduler.request());
    await pumpEventQueue();
    expect(rounds.started, 2);
    await rounds.end();
    expect(answered, isTrue);
  });

  test('an ask is answered with how its round ended: a round that leaves '
      'reads for later keeps nobody waiting for them, and starts no round of '
      'its own', () async {
    final List<Told> answers = <Told>[];
    unawaited(scheduler.request().then(answers.add));
    await pumpEventQueue();
    await rounds.end(as: RoundEnd.leftForLater);
    expect(answers, <Told>[
      Told.leftForLater,
    ], reason: 'answered, and told what was left');
    expect(rounds.started, 1);
    unawaited(scheduler.request().then(answers.add));
    await pumpEventQueue();
    await rounds.end();
    expect(answers, <Told>[Told.leftForLater, Told.readEverything]);
    // Waiters a round handed on are answered by the round that takes them, as it ends.
    unawaited(scheduler.request().then(answers.add));
    await pumpEventQueue();
    unawaited(scheduler.request().then(answers.add));
    await rounds.end(as: RoundEnd.leftToTheNextRound);
    expect(answers, hasLength(2));
    await rounds.end(as: RoundEnd.leftForLater);
    expect(answers, <Told>[
      Told.leftForLater,
      Told.readEverything,
      Told.leftForLater,
      Told.leftForLater,
    ]);
  });

  test(
    'after it is stopped it starts no round and keeps nobody waiting: each is '
    'told that it was stopped, whoever waited for the round in flight too, '
    'whatever that round answers afterwards',
    () async {
      final List<Told> answers = <Told>[];
      unawaited(scheduler.request().then(answers.add));
      await pumpEventQueue();
      unawaited(scheduler.request().then(answers.add));
      scheduler.stop();
      await pumpEventQueue();
      expect(answers, <Told>[Told.stopped, Told.stopped]);
      await rounds.end();
      expect(answers, hasLength(2), reason: 'nobody is answered twice');
      expect(rounds.started, 1, reason: 'the queued round never starts');
      expect(await scheduler.request(), Told.stopped);
      await pumpEventQueue();
      expect(rounds.started, 1);
    },
  );

  test('a round that throws, which none should, keeps nobody waiting and '
      'vouches for nothing: whoever waited is told that reads were left, and '
      'the next ask starts a round', () async {
    final List<Object> uncaught = <Object>[];
    final List<Told> answers = <Told>[];
    int started = 0;
    await runZonedGuarded(() async {
      final RoundScheduler<Told> failing = scheduling((_) async {
        started++;
        return started == 1
            ? throw StateError('a round')
            : RoundEnd.readEverything;
      });
      unawaited(failing.request().then(answers.add));
      await pumpEventQueue();
      unawaited(failing.request().then(answers.add));
      await pumpEventQueue();
    }, (Object error, StackTrace stack) => uncaught.add(error));
    expect(answers, <Told>[Told.leftForLater, Told.readEverything]);
    expect(started, 2);
    expect(uncaught, <Matcher>[isA<StateError>()]);
  });

  test(
    'a round asked for and stopped before it started never starts',
    () async {
      unawaited(scheduler.request());
      scheduler.stop();
      await pumpEventQueue();
      expect(rounds.started, 0);
    },
  );
}
