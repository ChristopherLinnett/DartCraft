import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// What a program a test started prints, on both its streams, from the moment
/// this is made.
///
/// A program's exit can be told before the last of what it printed has been
/// read, so a test judges the words only once they are [whole]: before that a
/// word may be missing, and that a word is missing says nothing.
final class Printed {
  /// Reads what [program] prints, handing each part of its output to [onWords]
  /// once it is among the words.
  Printed(Process program, {void Function()? onWords}) {
    _listen(program.stdout, onWords);
    _listen(program.stderr, null);
  }

  final _words = StringBuffer();
  final _subscriptions = <StreamSubscription<String>>[];
  final _ends = <Future<void>>[];

  void _listen(Stream<List<int>> stream, void Function()? onWords) {
    final subscription = stream.transform(utf8.decoder).listen((part) {
      _words.write(part);
      onWords?.call();
    });
    _subscriptions.add(subscription);
    _ends.add(subscription.asFuture<void>());
  }

  /// Completes once all of it has been read, which is when the program has
  /// closed its output and whatever it started has too. Fails, saying what was
  /// printed, when that takes longer than [within].
  Future<void> whole({Duration within = const Duration(seconds: 60)}) =>
      Future.wait(_ends).timeout(
        within,
        onTimeout: () => fail(
          'the output was still held open after ${within.inSeconds} s; it '
          'said: $this',
        ),
      );

  /// Reads no more of it, as a closed terminal does not.
  Future<void> stop() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
  }

  @override
  String toString() => '$_words';
}
