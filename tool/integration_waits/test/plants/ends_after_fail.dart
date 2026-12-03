// A planted file: two bounded tests that fail around an end — one after its thing is made in
// time and before the end its body meant to make, one after the end it did send through its
// guard — and two tests that look at what stands after them. The tear-down `made` registers
// ends what the first body left, so nothing stands running, and the guard the second body ends
// through sends nothing again, so nothing was ended twice. The passing tests' names are what
// the parent weighs: take the tear-down away and the first fails by name; send the second end
// and the second fails by name too.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

final List<String> ended = <String>[];

void main() {
  boundedTest('fails before the end its body meant to make', () async {
    await made(
      Future<String>.value('left standing'),
      'the thing its test fails to end',
      end: endsOnce((String thing) => ended.add(thing)),
    );
    fail('the body fails before its own end');
  });

  boundedTest('fails after the end its body made through its guard', () async {
    final end = endsOnce((String thing) => ended.add(thing));
    final String thing = await made(
      Future<String>.value('ended by the body'),
      'the thing its test ends',
      end: end,
    );
    await end(thing);
    fail('the body fails after the end it made');
  });

  boundedTest(
    'nothing stands running after the test that failed before its end',
    () async {
      expect(ended, contains('left standing'));
    },
  );

  boundedTest(
    'nothing was ended twice by the test that failed after its end',
    () async {
      expect(ended, <String>['left standing', 'ended by the body']);
    },
  );
}
