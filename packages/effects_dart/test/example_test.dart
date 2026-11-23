import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../example/example.dart' show idIn;
import 'support/workbench.dart';

void main() {
  // pub.dev shows the example as the package's first use, so it is run as a reader runs it, and what it
  // prints is held to what its comments say each call sends.
  test('the example runs and prints what it says it does', () {
    final ProcessResult run = Process.runSync('dart', <String>[
      'run',
      'example/example.dart',
    ], workingDirectory: repositoryRoot.path);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(
      run.stdout,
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
    expect(idIn(jsonDecode('{"layer":4}'), 'layer'), 4);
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
        () => idIn(reply, 'layer'),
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
