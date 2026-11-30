import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'printed.dart';

/// A program that ends and prints in the order the test says, which the system
/// decides of a real one.
final class _ToldProgram implements Process {
  final _out = StreamController<List<int>>();
  final _errors = StreamController<List<int>>();

  @override
  Future<int> get exitCode async => 0;

  @override
  Stream<List<int>> get stdout => _out.stream;

  @override
  Stream<List<int>> get stderr => _errors.stream;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('what a program printed is whole once both its streams have ended, and '
      'not when its exit is told', () async {
    final program = _ToldProgram();
    final printed = Printed(program);
    var whole = false;
    final read = printed.whole().then((_) => whole = true);
    await program.exitCode;
    await pumpEventQueue();
    expect(whole, isFalse);

    program._out.add(utf8.encode('the last word'));
    await program._out.close();
    await pumpEventQueue();
    expect(whole, isFalse);

    program._errors.add(utf8.encode(', and why'));
    await program._errors.close();
    await read;
    expect('$printed', 'the last word, and why');
  });

  test('an output that is held open is a failure that says what was '
      'printed', () async {
    final program = _ToldProgram();
    var parts = 0;
    final printed = Printed(program, onWords: () => parts++);
    program._out.add(utf8.encode('so far'));
    await pumpEventQueue();
    expect(parts, 1);
    await expectLater(
      printed.whole(within: Duration.zero),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          'the output was still held open after 0 s; it said: so far',
        ),
      ),
    );
    await printed.stop();
    expect(program._out.hasListener, isFalse);
    expect(program._errors.hasListener, isFalse);
  });
}
