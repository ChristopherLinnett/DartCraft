// Every wait of these tests is bounded in this one file, and in the file of the same name beside the
// other example's integration tests. The two files hold one definition of the waits, not two: a test
// in `tool/craft_gate` reads both with the analyzer and fails when their wait names, shapes or numbers
// differ. Nothing here waits for good: a wait says, as it starts, what it waits for, and a wait that
// does not get it ends the test with those words, before the test's own limit can. That limit is
// longer than the waits of the test can add up to on the slowest device of the suite, so what ends a
// test that is waiting is always a wait, and what it says is the words of what was waited for.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// How long one wait may wait before it fails by the name of what it waited for.
///
/// Measured on the suite's slowest device — an API 29 emulator — each kind of wait keeps the margin
/// its own worst case on that device needs, stated beside this file's measurements: no wait here is
/// longer than its kind's measured worst case plus that margin, and none was lengthened to make a
/// test pass.
const Duration patience = Duration(seconds: 30);

/// The limit a test holds itself to when its own waits do not already say a longer one.
///
/// Longer than [patience] — so a wait, with its words, ends a waiting test first — and longer than
/// what one test's waits add up to at their bounds on the suite's slowest device. Plain tests of
/// either example also stand under their package's `dart_test.yaml`, which names this same span for
/// the whole folder; a `testWidgets` test needs it as its own `timeout:`, since the integration
/// binding gives those tests no limit otherwise.
const Timeout testLimit = Timeout(Duration(minutes: 3));

/// Awaits [answer], and fails with [what]'s own words when it has not answered within [within].
Future<T> answered<T>(
  Future<T> answer,
  String what, {
  Duration within = patience,
}) async {
  try {
    return await answer.timeout(within);
  } on TimeoutException {
    fail('$what did not answer within $within');
  }
}

/// Completes when [listenable] next tells its listeners, and fails within [within] rather than
/// wait for good: with [what]'s own words, and — where the listenable itself, or [standsAt], can
/// say it — the value it stood at throughout.
Future<void> nextChangeOf(
  Listenable listenable, {
  String what = 'the listenable',
  Object? Function()? standsAt,
  Duration within = patience,
}) async {
  final Completer<void> told = Completer<void>();
  void listener() {
    if (!told.isCompleted) told.complete();
  }

  listenable.addListener(listener);
  try {
    await told.future.timeout(within);
  } on TimeoutException {
    final Object? at =
        standsAt?.call() ??
        (listenable is ValueListenable<Object?> ? listenable.value : null);
    fail(
      '$what told nothing within $within'
      '${at == null ? '' : '; it stood at $at'}',
    );
  } finally {
    listenable.removeListener(listener);
  }
}

/// Keeps asking [done] — pausing [every] between asks — until it is true, and fails with [what]'s
/// own words when it has not become true within [within] — naming, through [standsAt], what the
/// thing it waits for stood at when the wait gave up.
Future<void> waitUntil(
  bool Function() done,
  String what, {
  Object? Function()? standsAt,
  Duration within = patience,
  Duration every = const Duration(milliseconds: 20),
}) async {
  final Stopwatch waited = Stopwatch()..start();
  while (!done()) {
    if (waited.elapsed > within) {
      final Object? at = standsAt?.call();
      fail(
        '$what had not come within $within'
        '${at == null ? '' : '; it stood at $at'}',
      );
    }
    await Future<void>.delayed(every);
  }
}
