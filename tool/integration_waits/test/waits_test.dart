// The runtime bounds of these waits, held to their words. A wait that never gets its answer ends
// the test with the name of what it waited for; a listenable waited for by default names itself;
// and the three shapes no test can see from its own inside — a limit shorter than the suite's
// refused at declaration, a wait that fails between the pumps of a widget test, and a tear-down's
// wait — run as planted files through a `flutter test` of their own, whose output is what the
// test weighs. A child that outstays its welcome is ended through its own handle, and the child's
// run belongs to no widget-test binding: its waits keep their real clocks. The slower shape
// still, a body whose waits leave less of the test than patience by the last of them, spends
// minutes standing under a test's real limit: it runs among the integration tests on a device,
// where minutes are what a device is measured in.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

void main() {
  test(
    'a wait that never gets its answer ends with its own name and words',
    () async {
      final started = Stopwatch()..start();
      final failure = await _caught(
        answered(
          Future<void>.delayed(const Duration(days: 1)),
          'the first wait',
          within: const Duration(milliseconds: 50),
        ),
      );
      expect(
        failure.message,
        allOf(
          contains('the first wait did not answer within'),
          isNot(contains('the test ran out first')),
        ),
      );
      expect(
        started.elapsed,
        lessThan(const Duration(seconds: 5)),
        reason: 'the wait\'s own bound ended it, not the day its future named',
      );
    },
  );

  test(
    'a listenable waited for by default says the listenable told nothing',
    () async {
      final failure = await _caught(
        nextChangeOf(
          ValueNotifier<int>(0),
          within: const Duration(milliseconds: 50),
        ),
      );
      expect(failure.message, contains('the listenable told nothing'));
      expect(failure.message, contains('it stood at 0'));
    },
  );

  test('a spent span says what it spent, and ends with those words when the '
      'clock does not move as asked', () async {
    final started = Stopwatch()..start();
    await spend(
      const Duration(milliseconds: 20),
      'a short span',
      within: const Duration(seconds: 5),
    );
    expect(
      started.elapsed,
      greaterThanOrEqualTo(const Duration(milliseconds: 20)),
      reason: 'the span was spent, not skipped',
    );
    final failure = await _caught(
      spend(
        const Duration(days: 1),
        'a day of standing',
        within: const Duration(milliseconds: 50),
      ),
    );
    expect(
      failure.message,
      allOf(
        contains('a day of standing, after ${const Duration(days: 1)}'),
        contains('did not answer within'),
      ),
    );
  });

  test('a pumped wait that outlasts what is left of its test is ended by the '
      'test, naming what it waited for', () async {
    final said = await _plantRun(
      'pumps_out.dart',
      within: const Duration(minutes: 6),
    );
    expect(said, contains('the pump that never came'));
    expect(said, contains('the test ran out first'));
  }, timeout: const Timeout(Duration(minutes: 8)));

  test(
    'a limit shorter than the suite\'s own is refused as it is declared',
    () async {
      expect(
        await _plantRun('refuse_short.dart'),
        contains('no longer than testLimit'),
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'a wait asked between pumps of a widget test keeps its bound and its words',
    () async {
      expect(
        await _plantRun('pumps_around_wait.dart'),
        contains('the pumped wait did not answer within'),
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('a body whose short waits together pass its limit fails by the last '
      'wait, naming the test that ran out', () async {
    final said = await _plantRun(
      'last_words.dart',
      within: const Duration(minutes: 7),
    );
    expect(said, contains('the last wait did not answer within'));
    expect(said, contains('the test ran out first'));
  }, timeout: const Timeout(Duration(minutes: 9)));

  test('a wait made in a tear-down takes plain patience and says its own name, '
      'not the test\'s', () async {
    final said = await _plantRun('tear_wait.dart');
    expect(said, contains('the tear-down wait did not answer within'));
    expect(said, isNot(contains('the test ran out first')));
  }, timeout: const Timeout(Duration(minutes: 5)));
}

/// The failure [awaiting] ends with, caught the moment it is thrown so one test can read what
/// the wait said while failing another shape of test on purpose.
Future<TestFailure> _caught(Future<void> awaiting) async {
  try {
    await awaiting;
  } on TestFailure catch (failure) {
    return failure;
  }
  fail('the wait answered when it was planted to fail');
}

/// Runs the planted file [plant] of `test/plants/` through a `flutter test` of its own and
/// answers every line it printed. The child must end in failure — a plant whose test passed is
/// the fault the parent names — so its own output is expected to hold the words the caller
/// weighs. A child that answers nothing within [within] is ended through its own handle.
Future<String> _plantRun(
  String plant, {
  Duration within = const Duration(minutes: 3),
}) async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  expect(flutterRoot, isNotNull, reason: 'flutter test gives its own root');
  final process = await Process.start(
    Uri.file('$flutterRoot/bin/flutter').toFilePath(),
    ['test', 'test/plants/$plant'],
  );
  final lines = <String>[];
  final out = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(lines.add);
  final err = process.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(lines.add);
  late int exit;
  try {
    try {
      exit = await process.exitCode.timeout(within);
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      fail(
        'the planted $plant answered nothing in ${within.inSeconds} seconds, '
        'last said:\n${lines.join("\n")}',
      );
    }
  } finally {
    // The child's own tools can leave a grandchild holding the pipe's write
    // end open after the child itself has ended, and the way out of this
    // reading is a failure as often as an exit: the listening is given up on
    // every path — a pipe that outlives the child must not outlive the
    // parent's hold on it. The pipes get their seconds to close first.
    await Future.wait<void>(<Future<void>>[
      out
          .asFuture<void>()
          .timeout(const Duration(seconds: 5), onTimeout: () {})
          .whenComplete(out.cancel),
      err
          .asFuture<void>()
          .timeout(const Duration(seconds: 5), onTimeout: () {})
          .whenComplete(err.cancel),
    ]);
  }
  final said = lines.join('\n');
  expect(
    exit,
    isNot(0),
    reason: 'the planted $plant passed, and its test was meant to fail: $said',
  );
  return said;
}
