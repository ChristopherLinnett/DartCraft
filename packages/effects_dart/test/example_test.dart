import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../example/example.dart' as example;

/// A standard output that keeps what is written to it, for a test to read.
final class Kept implements Stdout {
  /// What was written, in order.
  final StringBuffer written = StringBuffer();

  @override
  void write(Object? object) => written.write(object);

  @override
  void writeln([Object? object = '']) => written.writeln(object);

  // The example writes lines and nothing else: any other use of its output is a failure that names
  // the member, since nothing here answers it.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  // pub.dev shows the example as the package's first use, so it is run, and what it prints is held to what
  // its comments say each call sends. It runs here, in the test's own process, with its output kept: the
  // package is a Flutter one, whose library the Dart VM does not load on its own, so `dart run` cannot run
  // it.
  test('the example runs and prints what it says it does', () async {
    final Kept output = Kept();
    await IOOverrides.runZoned(example.main, stdout: () => output);
    expect(
      output.written.toString(),
      'exec {"command":"comp.new","params":{"name":"Title card","width":1920,"height":1080,"duration":10}}\n'
      'exec {"command":"layer.newSolid","params":{"name":"Backdrop","color":"#102030"}}\n'
      'exec {"command":"layer.addMask","params":{"layer":4,"shape":"ellipse"}}\n'
      'a word the list does not hold is still a value: LayerAddMaskShape(heart)\n'
      'exec {"command":"layer.mask.invert","params":{"layer":4,"value":true}}\n'
      'exec {"command":"edit.history","params":{"steps":2}}\n'
      'exec {"command":"layer.addMask","params":{"comp":1,"layer":4}}\n'
      'exec {"command":"layer.addMask","params":{"layer":9}}\n'
      'make the layer first: layer.addMask: no layer 9\n',
    );
  });

  // An example is copied, so what its reader of a reply does with a reply of another shape is held as
  // well: the run above only ever hands it the two replies it expects.
  test('the example reads an id only from a reply that holds a whole number '
      'under the key, and refuses any other naming the reply and the key', () {
    expect(example.idIn(jsonDecode('{"layer":4}'), 'layer'), 4);
    for (final String other in <String>[
      '{"comp":1}',
      '{"layer":"4"}',
      '{"layer":4.5}',
      '{"layer":null}',
      '[4]',
      '4',
      'null',
    ]) {
      final Object? reply = jsonDecode(other);
      expect(
        () => example.idIn(reply, 'layer'),
        throwsA(
          isA<StateError>().having(
            (StateError refusal) => refusal.message,
            'message',
            'the reply $reply holds no id under layer',
          ),
        ),
        reason: other,
      );
    }
  });
}
