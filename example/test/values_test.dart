import 'package:dart_craft_example/values.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The example shows a package's values as an app uses them, so what it says
  // is held to what its comments say: a call's parameters written as JSON, and
  // a value no JSON can write refused.
  test('the values example says what it says it does', () {
    final lines = <String>[];
    showValues(lines.add);
    expect(lines, <String>[
      'a call would carry '
          '{"position":[960,540],"tint":"#ff8800","size":[1,1,1]}',
      'fix the parameters: params.position[0] is not JSON: NaN',
    ]);
  });
}
