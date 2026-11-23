import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // pub.dev shows the example as the package's first use, so it is run as a
  // reader runs it, and what it prints is held to what its comments say: a
  // call's parameters written as JSON, and a value no JSON can write refused.
  test('the example runs and prints what it says it does', () {
    final ProcessResult run = Process.runSync('dart', <String>[
      'run',
      'example/example.dart',
    ]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(
      run.stdout,
      'a call would carry '
      '{"position":[960.0,540.0],"tint":"#ff8800","size":[1.0,1.0,1.0]}\n'
      'fix the parameters: params.position[0] is not JSON: NaN\n',
    );
  });
}
