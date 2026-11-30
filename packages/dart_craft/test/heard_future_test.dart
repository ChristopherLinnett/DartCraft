import 'dart:async';

import 'package:dart_craft/src/heard_future.dart';
import 'package:flutter_test/flutter_test.dart';

/// What an app does with a future it is given, and what it has in the end.
typedef Use = Future<Object?> Function(Future<Object?> answer);

/// Long enough for everything already under way to finish.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

const _soon = Duration(milliseconds: 5);
const _late = Duration(seconds: 30);

/// Every way an app takes what a future completes with, and waits for it to come.
final Map<String, Use> _listens = {
  'await': (answer) async => await answer,
  'then': (answer) => answer.then((value) => 'then $value'),
  'then, with a callback that throws': (answer) =>
      answer.then((value) => throw StateError('told $value')),
  'then, with a callback for a failure': (answer) =>
      answer.then((value) => value, onError: (Object error) => 'not $error'),
  'then, with a callback for a failure and where it was': (answer) =>
      answer.then(
        (value) => value,
        onError: (Object error, StackTrace stack) => ('not $error', '$stack'),
      ),
  'catchError': (answer) => answer.catchError((Object error) => 'not $error'),
  'catchError, of the failures it takes': (answer) => answer.catchError(
    (Object error) => 'not $error',
    test: (error) => error is FormatException,
  ),
  'catchError, of none of them': (answer) => answer.catchError(
    (Object error) => 'not $error',
    test: (error) => error is UnsupportedError,
  ),
  'onError': (answer) =>
      answer.onError<FormatException>((error, stack) => 'not $error'),
  'whenComplete': (answer) => answer.whenComplete(() {}),
  'whenComplete, with an action that throws': (answer) =>
      answer.whenComplete(() => throw StateError('the action')),
  'whenComplete, with an action that fails later': (answer) => answer
      .whenComplete(() async => await Future<void>.error(StateError('later'))),
  'timeout': (answer) => answer.timeout(_late),
  'timeout, with an answer of its own': (answer) =>
      answer.timeout(_late, onTimeout: () => 'late'),
  'asStream': (answer) => answer.asStream().toList(),
  'asStream, listened to twice': (answer) async {
    final stream = answer.asStream();
    final first = stream.toList();
    try {
      stream.listen((_) {});
    } on StateError catch (error) {
      return (error.message, await first);
    }
    return null;
  },
  'asStream, listened to late': (answer) async {
    final stream = answer.asStream();
    await _settle();
    return stream.toList();
  },
  'Future.wait': (answer) => Future.wait([answer, Future.value('more')]),
  'Future.any': (answer) => Future.any([answer, Completer<Object?>().future]),
  'a completer': (answer) => (Completer<Object?>()..complete(answer)).future,
};

/// Every way an app stops waiting before the answer comes, or never waits at all.
final Map<String, Use> _givesUp = {
  'timeout': (answer) => answer.timeout(_soon),
  'timeout, with an answer of its own': (answer) =>
      answer.timeout(_soon, onTimeout: () => 'late'),
  'timeout, with an answer that comes later': (answer) =>
      answer.timeout(_soon, onTimeout: () => _settle().then((_) => 'later')),
  'timeout, with an answer that throws': (answer) =>
      answer.timeout(_soon, onTimeout: () => throw StateError('late')),
  'asStream, nobody listening': (answer) async => answer.asStream().isBroadcast,
  'asStream, cancelled': (answer) async =>
      answer.asStream().listen((_) {}).cancel().then((_) => 'cancelled'),
  'nothing': (answer) async => 'nothing',
};

/// How [use] of the future [made] makes of its completer ends, the future completing as [complete] says meanwhile:
/// with what, or with which failure, in words that compare.
Future<String> _end(
  Use use,
  Future<Object?> Function(Completer<Object?> completer) made,
  void Function(Completer<Object?> completer) complete,
) async {
  final completer = Completer<Object?>();
  completer.future.ignore();
  final end = use(made(completer)).then(
    (value) => 'value $value',
    onError: (Object error) => 'failure ${error.runtimeType} $error',
  );
  await Future<void>.value();
  complete(completer);
  return end;
}

void main() {
  final stack = StackTrace.fromString('where it was');
  final completions = <String, void Function(Completer<Object?> completer)>{
    'a value': (completer) => completer.complete(240),
    'a failure': (completer) =>
        completer.completeError(const FormatException('refused'), stack),
  };

  /// What was heard, as it was: each listener is told of one hearing, as the answer reaches it.
  late int heard;
  Future<Object?> heardFuture(Completer<Object?> completer) =>
      HeardFuture(completer.future, () => heard++);
  setUp(() => heard = 0);

  for (final MapEntry(key: how, value: complete) in completions.entries) {
    group('of $how', () {
      for (final MapEntry(key: way, value: use) in _listens.entries) {
        test('$way ends as with the future it stands for, and hears '
            'it once', () async {
          expect(
            await _end(use, heardFuture, complete),
            await _end(use, (completer) => completer.future, complete),
          );
          await _settle();
          expect(heard, 1);
        });
      }

      for (final MapEntry(key: way, value: use) in _givesUp.entries) {
        test('$way that gives up ends as with the future it stands for, and '
            'hears nothing', () async {
          void completeLate(Completer<Object?> completer) =>
              Timer(_soon * 2, () => complete(completer));
          expect(
            await _end(use, heardFuture, completeLate),
            await _end(use, (completer) => completer.future, completeLate),
          );
          await _settle();
          expect(heard, 0);
        });
      }

      test('each listener is a hearing of its own, and one that comes late '
          'hears it too', () async {
        final completer = Completer<Object?>();
        completer.future.ignore();
        final answer = heardFuture(completer);
        answer.ignore();
        expect(heard, 0);
        complete(completer);
        await _settle();
        expect(heard, 1);
        answer.ignore();
        await _settle();
        expect(heard, 2);
      });
    });
  }

  test('it is heard before its listener is told, in the listener\'s own '
      'zone', () async {
    final completer = Completer<Object?>();
    final said = <String>[];
    final answer = HeardFuture(
      completer.future,
      () => said.add('heard in ${Zone.current[#zone]}'),
    );
    await runZoned(() {
      final told = answer.then(
        (value) => said.add('told $value in ${Zone.current[#zone]}'),
      );
      completer.complete(240);
      return told;
    }, zoneValues: {#zone: 'the listener\'s'});
    expect(said, ['heard in the listener\'s', 'told 240 in the listener\'s']);
  });

  test('a failure its listener has no callback for is that listener\'s to '
      'report, as any future\'s is', () async {
    final reported = <Object>[];
    await runZonedGuarded(() async {
      final completer = Completer<Object?>();
      completer.future.ignore();
      unawaited(heardFuture(completer).then((_) {}));
      completer.completeError(const FormatException('refused'));
      await _settle();
    }, (error, stack) => reported.add(error));
    expect(reported, [isA<FormatException>()]);
    expect(heard, 1);
  });
}
