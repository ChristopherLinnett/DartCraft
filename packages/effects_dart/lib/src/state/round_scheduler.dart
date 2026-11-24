// When a round runs: one at a time, exactly one more waiting behind it, and no timer.

import 'dart:async';

/// How a round ended.
enum RoundEnd {
  /// It read everything that is listened to.
  readEverything,

  /// It left reads to a round that waits behind it, or that is sure to be asked for: its waiters
  /// wait for that one.
  leftToTheNextRound,

  /// It left reads to a time nothing says is near, as the end of a burst an app holds open: its
  /// waiters are answered now, and told that not everything was read. Nobody waits for what may
  /// never come.
  leftForLater,
}

/// What a round is to the scheduler: something to run to its end, told how to ask whether another
/// round already waits behind it, and answering how it ended.
typedef RunRound = Future<RoundEnd> Function(bool Function() isAnotherQueued);

/// Runs rounds one at a time, and answers whoever asked for one with an [A].
///
/// An ask made while no round runs starts one, once the code that asked has finished, so that
/// asks made together share it. An ask made while a round runs queues one more round, however
/// many asks arrive meanwhile, which starts when the running one ends and reads once for all of
/// them. There is no timer and no clock: a round that takes long means fewer rounds, never a queue
/// of them.
///
/// An ask ends in one of three ways, and whoever owns the scheduler says what each is answered
/// with, so that an answer is made where the ask ends and by nobody after it.
final class RoundScheduler<A extends Object> {
  /// A scheduler that runs each round with [_round], which never throws. It answers an ask with
  /// [readEverything] when a round that started after it read everything that is listened to, with
  /// [leftForLater] when such a round left reads for later, as [RoundEnd.leftForLater] says, and
  /// with [stopped] when the scheduler was stopped and no round answers it.
  RoundScheduler(
    this._round, {
    required this._readEverything,
    required this._leftForLater,
    required this._stopped,
  });

  final RunRound _round;
  final A _readEverything;
  final A _leftForLater;
  final A _stopped;

  /// Whether a round is in flight.
  bool _running = false;

  /// Whether a round is to start as soon as the code that asked for it has finished.
  bool _starting = false;

  /// Whether a round waits behind the one in flight.
  bool _queued = false;

  /// Whether no round is to start any more.
  bool _isStopped = false;

  /// Whether a round is in flight, or starts as soon as the code that asked for it has finished:
  /// what a read made outside the rounds waits on, since that round makes it too.
  bool get isBusy => _running || _starting;

  /// Who waits for the round in flight to end.
  List<Completer<A>> _waitingOnThis = <Completer<A>>[];

  /// Who waits for a round that has not started yet.
  List<Completer<A>> _waitingOnNext = <Completer<A>>[];

  /// Asks for a round, and answers when a round that started after the ask has ended, with what
  /// stands for how it ended: it read everything that is listened to, or left reads for later.
  ///
  /// A round that leaves some reads to the round after it hands its waiters on to that one. After
  /// [stop] the answer comes at once, and is what stands for that: no round ran for the ask.
  Future<A> request() {
    if (_isStopped) {
      return Future<A>.value(_stopped);
    }
    final Completer<A> ended = Completer<A>();
    _waitingOnNext.add(ended);
    if (_running) {
      _queued = true;
    } else if (!_starting) {
      _starting = true;
      scheduleMicrotask(_start);
    }
    return ended.future;
  }

  /// Starts no round any more, and lets go of everyone who waits for one: each is told that it
  /// was stopped, the waiters of a round in flight among them, since what that round reads is
  /// taken in by nobody.
  void stop() {
    _isStopped = true;
    _queued = false;
    _answer(<Completer<A>>[..._waitingOnThis, ..._waitingOnNext], _stopped);
    _waitingOnThis = <Completer<A>>[];
    _waitingOnNext = <Completer<A>>[];
  }

  void _answer(List<Completer<A>> waiters, A answer) {
    for (final Completer<A> waiter in waiters) {
      waiter.complete(answer);
    }
  }

  void _start() {
    _starting = false;
    if (_isStopped) {
      return;
    }
    _running = true;
    _queued = false;
    _waitingOnThis = _waitingOnNext;
    _waitingOnNext = <Completer<A>>[];
    unawaited(_run());
  }

  Future<void> _run() async {
    // A round that throws, which none should, vouches for nothing it read.
    RoundEnd end = RoundEnd.leftForLater;
    try {
      end = await _round(() => _queued);
    } finally {
      _running = false;
      switch (end) {
        case RoundEnd.readEverything:
          _answer(_waitingOnThis, _readEverything);
        case RoundEnd.leftForLater:
          _answer(_waitingOnThis, _leftForLater);
        case RoundEnd.leftToTheNextRound:
          _waitingOnNext.insertAll(0, _waitingOnThis);
      }
      _waitingOnThis = <Completer<A>>[];
      if (_queued) {
        _start();
      }
    }
  }
}
