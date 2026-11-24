// A slice as the document keeps it: what it holds, when it asks to be read, and how it closes.

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_slice.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';

void main() {
  late int asked;
  late StateSlice<WorkArea> slice;
  const WorkArea first = WorkArea(start: 0, end: 10);

  setUp(() {
    asked = 0;
    slice = StateSlice<WorkArea>(() => asked++);
  });

  test('it starts open, with no value and no error', () {
    expect(slice.value, isNull);
    expect(slice.isClosed, isFalse);
    expect(slice.error.value, isNull);
    expect(slice.isListened, isFalse);
  });

  test('it asks to be read when it gains its first listener while it holds '
      'nothing, and not for the listeners after', () {
    final Calls one = Calls(slice);
    expect(asked, 1);
    expect(slice.isListened, isTrue);
    final Calls two = Calls(slice);
    expect(asked, 1);
    one.stop();
    two.stop();
    expect(slice.isListened, isFalse);
    Calls(slice);
    expect(asked, 2, reason: 'the first listener again');
  });

  test('it does not ask when it already holds a value', () {
    slice.take(first);
    Calls(slice);
    expect(asked, 0);
  });

  test('it takes a value that differs, and says so, without telling anyone '
      'until it is told to', () {
    final Calls calls = Calls(slice);
    expect(slice.take(first), isTrue);
    expect(slice.value, first);
    expect(calls.count, 0);
    slice.announce();
    expect(calls.count, 1);
  });

  test('it keeps the value it has when given one that is equal to it', () {
    slice.take(first);
    expect(slice.take(const WorkArea(start: 0, end: 10)), isFalse);
    expect(slice.value, same(first));
    expect(slice.take(const WorkArea(start: 1, end: 10)), isTrue);
  });

  test('closed, it holds nothing, takes nothing more and never asks to be '
      'read', () {
    slice.take(first);
    expect(slice.close(), isTrue);
    expect(slice.isClosed, isTrue);
    expect(slice.value, isNull);
    expect(slice.close(), isFalse, reason: 'it closes once');
    expect(slice.take(first), isFalse);
    expect(slice.value, isNull);
    Calls(slice);
    expect(asked, 0);
  });

  test('its error is told to whoever listens to that', () {
    final Calls errors = Calls(slice.error);
    final Calls values = Calls(slice);
    const IoException failure = IoException('d', message: 'm');
    slice.fail(failure);
    expect(slice.error.value, same(failure));
    slice.fail(null);
    expect(slice.error.value, isNull);
    expect(errors.count, 2);
    expect(values.count, 0);
  });
}
