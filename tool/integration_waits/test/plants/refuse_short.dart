// A planted file: a bounded test naming a limit shorter than the suite's own. The declaration
// itself refuses it, before the test runs: one patience must always fit inside a test's time.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

void main() {
  boundedTest(
    'a test that named too short a limit',
    () async {},
    timeout: Timeout(testLimit.duration! - const Duration(seconds: 1)),
  );
}
