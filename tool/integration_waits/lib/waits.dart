// Every wait of both examples' integration tests is bounded here, in this one package that
// neither of them publishes, so the rule that a wait says, as it starts, what it waits for is
// held in one place. A test declared with `boundedTest` or `boundedTestWidgets` hands its own
// limit to every wait made inside it: each wait takes the lesser of its own bound and the time
// the test has left off its limit, less the `tearMargin` the test keeps back for its own ending.
// However many waits a test stacks up they therefore cannot add past the test, and a wait that
// ends one says which of the two — its own bound or the test's limit — ended it. A wait outside
// a bounded body, one made in `setUp` or in tear-down, keeps the plain `patience` it was
// written with. Nothing waits for good: a wait that does not get what it waits for ends the test
// with those words, before the test's own limit can say anything duller.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// How long one wait may wait before it fails by the name of what it waited for.
///
/// Measured on the suite's slowest device — an API 29 emulator — over a full run of both folders
/// of integration tests: of the 1,302 waits that run made, the slowest single one took 1.04
/// seconds. patience is near thirty times that, so a wait that runs the whole of patience is not
/// a device being slow but an answer that is never coming. No wait here was lengthened to make a
/// test pass.
const Duration patience = Duration(seconds: 30);

/// The limit a test stands under when it names none of its own.
///
/// Longer than [patience] — so a wait, with its words, ends a waiting test first — and what a
/// [boundedTest] holds every wait of its body to. Plain tests of either example also stand under
/// their package's `dart_test.yaml`, which names this same span for the whole folder; a
/// `testWidgets` test needs it as its own `timeout:`, since the integration binding gives those
/// tests no limit otherwise.
const Timeout testLimit = Timeout(Duration(minutes: 3));

/// The time a bounded test keeps back off its limit for its own tear-down: patience itself, so
/// the room a last cut wait leaves is as much as every wait of the suite was ever given, for the
/// engine that must be asked to end, the files to remove and the listeners to let go. A
/// tear-down slower than that is no wait's doing, and the test's own limit is finite too.
const Duration tearMargin = patience;

/// The time a running bounded test has left, carried to every wait of its body by the zone the
/// body runs in.
final Object _testTimeKey = Object();

class _TestTime {
  _TestTime(this.span) : _gone = Stopwatch()..start();

  /// The test's own limit, counted from the moment its body started.
  final Duration span;
  final Stopwatch _gone;

  Duration left() => span - _gone.elapsed;
}

/// The bound one wait was given, and which clock gave it: the wait's own `within`, or the test's
/// remaining time when that is the lesser.
class _Bound {
  _Bound.own(this.on) : left = null, span = null;
  _Bound.byTest(this.on, this.left, this.span);

  /// The bound the wait runs to.
  final Duration on;

  /// The time the test had left when the wait started. Nothing where the wait's own bound ruled.
  final Duration? left;

  /// The running test's limit. Nothing where the wait's own bound ruled.
  final Duration? span;

  bool get byTest => left != null;

  /// The words that end the test, saying which clock ended the wait — its own span, or the test
  /// running out, naming the span the test stands under and the margin it keeps back.
  String ended(String did, String what) {
    if (!byTest) return '$what $did within $on';
    if (on <= Duration.zero) {
      return '$what was asked when its test had no time left to wait: it stood $left '
          'from its $span limit, $tearMargin of which the test keeps back for its own '
          'tear-down';
    }
    return '$what $did within $on — the test ran out first: it had $left left of its '
        '$span limit when the wait started, $tearMargin of which it keeps back for its '
        'own tear-down';
  }
}

/// The bound [within] shrinks to inside a running bounded test: the test's remaining time less
/// [tearMargin] where that is shorter, and [within] everywhere else — outside a bounded body,
/// and in a test whose time is nowhere near out.
_Bound _boundOf(Duration within) {
  final _TestTime? time = Zone.current[_testTimeKey] as _TestTime?;
  if (time == null) return _Bound.own(within);
  final Duration left = time.left();
  final Duration give = left - tearMargin;
  return give < within
      ? _Bound.byTest(give, left, time.span)
      : _Bound.own(within);
}

/// Awaits [answer], and fails with [what]'s own words when it has not answered within [within]
/// — or sooner still, with the test's words, when the running test has less than that left.
Future<T> answered<T>(
  Future<T> answer,
  String what, {
  Duration within = patience,
}) async {
  final _Bound bound = _boundOf(within);
  if (bound.on <= Duration.zero) fail(bound.ended('did not answer', what));
  try {
    return await answer.timeout(bound.on);
  } on TimeoutException {
    fail(bound.ended('did not answer', what));
  }
}

/// Completes when [listenable] next tells its listeners, and fails rather than wait for good:
/// with [what]'s own words, and — where the listenable itself, or [standsAt], can say it — the
/// value it stood at throughout. Like every wait here it takes the lesser of [within] and the
/// running test's remaining time.
Future<void> nextChangeOf(
  Listenable listenable, {
  String what = 'the listenable',
  Object? Function()? standsAt,
  Duration within = patience,
}) async {
  final _Bound bound = _boundOf(within);
  final Completer<void> told = Completer<void>();
  void listener() {
    if (!told.isCompleted) told.complete();
  }

  listenable.addListener(listener);
  try {
    if (bound.on <= Duration.zero) fail(bound.ended('told nothing', what));
    await told.future.timeout(bound.on);
  } on TimeoutException {
    final Object? at =
        standsAt?.call() ??
        (listenable is ValueListenable<Object?> ? listenable.value : null);
    fail(
      '${bound.ended('told nothing', what)}'
      '${at == null ? '' : '; it stood at $at'}',
    );
  } finally {
    listenable.removeListener(listener);
  }
}

/// Keeps asking [done] — pausing [every] between asks — until it is true, and fails with [what]'s
/// own words when it has not become true within [within] — or within the running test's remaining
/// time, whichever is sooner — naming, through [standsAt], what the thing it waits for stood at
/// when the wait gave up.
Future<void> waitUntil(
  bool Function() done,
  String what, {
  Object? Function()? standsAt,
  Duration within = patience,
  Duration every = const Duration(milliseconds: 20),
}) async {
  final _Bound bound = _boundOf(within);
  final Stopwatch waited = Stopwatch()..start();
  while (!done()) {
    if (bound.on <= Duration.zero || waited.elapsed > bound.on) {
      final Object? at = standsAt?.call();
      fail(
        '${bound.ended('had not come', what)}'
        '${at == null ? '' : '; it stood at $at'}',
      );
    }
    await Future<void>.delayed(every);
  }
}

/// A test under [timeout], with its own time handed to every wait of [body]: a wait takes the
/// lesser of its own bound and the time the test has left off [timeout] less [tearMargin], so
/// however many waits the body stacks up none of them can add past the test, and a wait that
/// ends it says whether it was the wait's bound or the test's limit. The time may be longer than
/// [testLimit] — a test of long work says so — but never shorter, and never none.
void boundedTest(
  String name,
  FutureOr<void> Function() body, {
  Timeout timeout = testLimit,
  Object? skip,
}) {
  _refuseShortOfLimit(name, timeout);
  test(
    name,
    () => _insideDeadline(timeout, body),
    timeout: timeout,
    skip: skip,
  );
}

/// A `testWidgets` test under [timeout], with its own time handed to every wait of [body]
/// through the same rule as [boundedTest], pumping and all that the tester is asked to do
/// standing under the same arithmetic.
void boundedTestWidgets(
  String name,
  Future<void> Function(WidgetTester tester) body, {
  Timeout timeout = testLimit,
  bool? skip,
}) {
  _refuseShortOfLimit(name, timeout);
  testWidgets(
    name,
    (WidgetTester tester) => _insideDeadline(timeout, () => body(tester)),
    timeout: timeout,
    skip: skip,
  );
}

/// Refuses a bounded test whose own limit is shorter than [testLimit]: the suite stands on every
/// test living long enough for one whole patience to be spent waiting, so a test that would cut
/// a plain wait below patience before it starts is a mistake about its own work, not a limit.
void _refuseShortOfLimit(String name, Timeout timeout) {
  final Duration? span = timeout.duration;
  if (span == null || span < testLimit.duration!) {
    throw StateError(
      'the bounded test "$name" names $timeout, which is no longer than testLimit '
      '(${testLimit.duration}): one patience must always fit inside a test\'s time, or a '
      'first wait would be cut below patience before it started.',
    );
  }
}

/// Runs [body] with [_TestTime] in its zone, counted from this moment: every wait body made here
/// reads the time left from the zone, across every await of it.
Future<void> _insideDeadline(
  Timeout limit,
  FutureOr<void> Function() body,
) async {
  await runZoned(body, zoneValues: {_testTimeKey: _TestTime(limit.duration!)});
}
