// Futures that are more than the one they answer as: one that says when what it completes with has been heard, which no
// future of the language does, since a future can tell whoever listens to it and nobody can ask it whether anyone did,
// and what such a future is made of.

import 'dart:async';

import 'package:meta/meta.dart';

/// A future that answers everything as the one it stands for, for a class that is awaited and is more than a future.
@internal
abstract base class StandingFuture<T> implements Future<T> {
  /// Answers as [_answer].
  StandingFuture(this._answer);

  final Future<T> _answer;

  /// [_answer] for one listener, who is there until it comes.
  Future<T> get _listenedTo => _answer;

  @override
  Future<R> then<R>(
    FutureOr<R> Function(T value) onValue, {
    Function? onError,
  }) => _listenedTo.then<R>(onValue, onError: onError);

  @override
  Future<T> catchError(Function onError, {bool Function(Object error)? test}) =>
      _listenedTo.catchError(onError, test: test);

  @override
  Future<T> whenComplete(FutureOr<void> Function() action) =>
      _listenedTo.whenComplete(action);

  @override
  Future<T> timeout(Duration timeLimit, {FutureOr<T> Function()? onTimeout}) =>
      _answer.timeout(timeLimit, onTimeout: onTimeout);

  @override
  Stream<T> asStream() => _answer.asStream();
}

/// A future that answers everything as the one it stands for, and calls back as what that one completes with, a
/// value or a failure, reaches a listener.
///
/// Reaching a listener is the hearing, and not the listening: whoever stopped waiting before the answer came, as a
/// [timeout] that passes or a cancelled subscription of [asStream] does, has heard nothing.
@internal
final class HeardFuture<T> extends StandingFuture<T> {
  /// The answer, with [_heard] called each time it reaches a listener, just before the listener is told.
  HeardFuture(super._answer, this._heard);

  final void Function() _heard;

  @override
  Future<T> get _listenedTo => _answer.whenComplete(_heard);

  @override
  Future<T> timeout(Duration timeLimit, {FutureOr<T> Function()? onTimeout}) {
    var waiting = true;
    return _answer
        .whenComplete(() {
          if (waiting) _heard();
        })
        .timeout(
          timeLimit,
          onTimeout: () {
            waiting = false;
            return onTimeout == null
                // The words of the language's own.
                ? throw TimeoutException('Future not completed', timeLimit)
                : onTimeout();
          },
        );
  }

  @override
  Stream<T> asStream() => _answer.asStream().transform(
    StreamTransformer.fromHandlers(
      handleData: (value, sink) {
        _heard();
        sink.add(value);
      },
      handleError: (error, stack, sink) {
        _heard();
        sink.addError(error, stack);
      },
    ),
  );
}
