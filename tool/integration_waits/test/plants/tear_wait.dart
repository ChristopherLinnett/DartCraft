// A planted file: a bounded test whose tear-down waits for an answer that never comes. Outside
// any test body the wait takes plain patience and its own words — nothing of the test's limit
// reaches it, because the test is done by then.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

void main() {
  tearDown(() async {
    await answered(
      Future<void>.delayed(const Duration(days: 1)),
      'the tear-down wait',
    );
  });

  boundedTest('a body that ended, and a tear-down that waits', () async {
    expect(1 + 1, 2);
  });
}
