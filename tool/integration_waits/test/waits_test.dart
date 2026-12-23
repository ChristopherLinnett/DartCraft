// The runtime bounds of these waits, held to their words. A wait that never gets its answer ends
// the test with the name of what it waited for; a listenable waited for by default names itself;
// everything a wait awaits inside itself — a condition's own answer, a frame asked of the app —
// is held to the same bound, and a timer it set and a frame it asked go with it; and a thing a
// test must end is ended whichever way its wait went, exactly once — a body that fails before
// the end it meant has the tear-down send it, and a body that ended it through its guard leaves
// that tear-down nothing to send. The shapes no test can see from its own
// inside — a limit shorter than the suite's refused at declaration, a wait that fails between the
// pumps of a widget test, a tear-down's wait, a body whose waits leave less of the test than
// patience by the last of them, a body that fails before its own end and one that fails after
// it, and a frame an app off the screen never draws, on the live
// binding a device runs — run as planted files through a `flutter test` of their own, whose
// output is what the test weighs. That run names a patience of a few seconds, and the test's limit
// and margin follow it, so a plant that waits out a whole limit proves its failure in seconds; the
// failures and their words are the ones the full limits give. A child that outstays its welcome is
// ended through its own handle, and the child's run belongs to no widget-test binding: its waits
// keep their real clocks.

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

  test('a timeout that what is waited for ends with is its own failure, not '
      'the wait\'s', () async {
    await expectLater(
      answered(
        Future<void>.error(TimeoutException('its own timeout')),
        'the answer that timed out itself',
      ),
      throwsA(
        isA<TimeoutException>().having(
          (TimeoutException out) => out.message,
          'message',
          'its own timeout',
        ),
      ),
    );
  });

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

  test('a reading of where the waited-for thing stands that fails adds its '
      'failure to the wait\'s words, and does not take their place', () async {
    Object? unreadable() => throw StateError('nothing to read');
    const within = Duration(milliseconds: 50);
    const unread = 'could not be read: Bad state: nothing to read';
    final told = await _caught(
      nextChangeOf(
        ChangeNotifier(),
        what: 'the word that never came',
        standsAt: unreadable,
        within: within,
      ),
    );
    expect(
      told.message,
      endsWith(
        'the word that never came told nothing within $within; '
        'what it stood at $unread',
      ),
    );
    final asked = await _caught(
      waitUntil(
        () => false,
        'the truth that never came',
        standsAt: unreadable,
        within: within,
      ),
    );
    expect(
      asked.message,
      endsWith(
        'the truth that never came had not come within $within; '
        'what it stood at $unread',
      ),
    );
    final pumped = await _caught(
      pumpUntil(
        _Screen(draws: true, scheduled: false),
        () => false,
        'the screen that never came',
        standsAt: unreadable,
        within: within,
      ),
    );
    expect(
      pumped.message,
      endsWith(
        'the screen that never came had not come within $within; '
        'what it says $unread',
      ),
    );
  });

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

  test(
    'a pumped wait that outlasts what is left of its test is ended by the '
    'test, naming what it waited for, after frames drawn between its asks',
    () async {
      final said = await _plantRun('pumps_out.dart');
      expect(said, contains('the pump that never came'));
      expect(said, contains('the test ran out first'));
      // The condition says how often it was asked: more than once is a frame drawn between two
      // asks, so the deadline ended a wait that kept polling, and not one first pump that hung.
      expect(said, matches(RegExp(r'it says asked ([2-9]|\d{2,}) times')));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'a frame an app off the screen never draws ends its wait by name, is '
    'not left standing, and the next test of the run begins and draws',
    () async {
      // The framework wraps a failure's words to its width: they are read with the wraps undone.
      final said = (await _plantRun('off_screen.dart'))
          .replaceAll(RegExp(r'\s+'), ' ');
      expect(said, contains('the frame of an app off the screen had not come'));
      // The screen is read once the frame has ended, and the words say so in that order.
      expect(
        said,
        contains(
          'the app had not drawn the frame asked of it; it was drawn only once the wait had '
          'given up on it; it says [the only text]',
        ),
      );
      expect(said, contains('+1 -1: Some tests failed'));
      expect(said, isNot(contains('Failed assertion')));
      expect(said, isNot(contains(_guardRefused)));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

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
    final said = await _plantRun('last_words.dart');
    expect(said, contains('the last wait did not answer within'));
    expect(said, contains('the test ran out first'));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('a wait made in a tear-down takes plain patience and says its own name, '
      'not the test\'s', () async {
    final said = await _plantRun('tear_wait.dart');
    expect(said, contains('the tear-down wait did not answer within'));
    expect(said, isNot(contains('the test ran out first')));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('a condition whose own answer never comes ends the wait with its words, '
      'within its bound', () async {
    final started = Stopwatch()..start();
    final failure = await _caught(
      waitUntil(
        () => Completer<bool>().future,
        'the asking that never answers',
        within: const Duration(milliseconds: 50),
      ),
    );
    expect(
      failure.message,
      contains('the asking that never answers had not come within'),
    );
    expect(started.elapsed, lessThan(const Duration(seconds: 5)));
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('nothing is asked of a condition once its bound is spent', () async {
    // A pause as long as a day is cut to what is left of the bound, so the bound is spent by the
    // time the pause ends: the wait fails there, without a last ask. A timer may end a moment
    // short of what it was asked for — one on a Linux runner wakes on the whole millisecond — so
    // the clock cannot be what says the bound is spent. Every timer here ends at half of what it
    // was asked for: short by more than any machine's late wake-up can hide. A busy machine can
    // still resume the pause after the bound has gone, where a loop that asks the clock asks
    // nothing more either, so an attempt counts only when its pause resumed with time left.
    const within = Duration(milliseconds: 50);
    for (var attempt = 1; ; attempt++) {
      var asks = 0;
      Duration? resumed;
      final clock = Stopwatch()..start();
      final failure = await runZoned(
        () => _caught(
          waitUntil(
            () {
              asks++;
              return false;
            },
            'the condition asked once',
            within: within,
            every: const Duration(days: 1),
          ),
        ),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) =>
              parent.createTimer(zone, duration ~/ 2, () {
                resumed ??= clock.elapsed;
                callback();
              }),
        ),
      );
      expect(
        failure.message,
        contains('the condition asked once had not come'),
      );
      expect(asks, 1);
      if (resumed != null && resumed! < within) return;
      expect(
        attempt,
        lessThan(5),
        reason:
            'no attempt resumed its pause while its bound had time left, '
            'so none held the loop to asking nothing after it',
      );
    }
  });

  test('a condition that comes true only after the bound counts for '
      'nothing', () async {
    final failure = await _caught(
      waitUntil(
        () =>
            Future<bool>.delayed(const Duration(milliseconds: 300), () => true),
        'the truth that came late',
        within: const Duration(milliseconds: 50),
      ),
    );
    expect(failure.message, contains('the truth that came late had not come'));
  });

  test('a frame the app never draws ends a pumped wait and a settle by their '
      'own words, within their bound, and is drawn out of turn rather than '
      'left standing', () async {
    final started = Stopwatch()..start();
    final pumping = _Screen(draws: false, scheduled: true);
    final pumped = await _caught(
      pumpUntil(
        pumping,
        () => false,
        'the screen that waits on a frame',
        within: const Duration(milliseconds: 400),
      ),
    );
    expect(
      pumped.message,
      allOf(
        contains('the screen that waits on a frame had not come within'),
        contains('the app had not drawn the frame asked of it'),
        isNot(contains('nor did the warm-up frame draw it')),
      ),
    );
    expect(pumping.binding.standing, isNull);
    final settling = _Screen(draws: false, scheduled: true);
    final settled = await _caught(
      settleFrames(
        settling,
        'the settle after a step',
        within: const Duration(milliseconds: 400),
      ),
    );
    expect(
      settled.message,
      allOf(
        contains('the settle after a step left the screen still moving'),
        contains('the app had not drawn the frame asked of it'),
      ),
    );
    expect(settling.binding.standing, isNull);
    expect(started.elapsed, lessThan(const Duration(seconds: 5)));
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('a settle draws a frame before it asks whether the screen has more to '
      'draw', () async {
    final screen = _Screen(draws: true, scheduled: false);
    await settleFrames(screen, 'the settle after a step that set nothing yet');
    expect(screen.pumps, 1);
  });

  test(
    'a span its bound cut short leaves no timer of its own behind',
    () async {
      final set = <Duration, Timer>{};
      await runZoned(
        () async {
          await _caught(
            spend(
              const Duration(days: 1),
              'a day of standing',
              within: const Duration(milliseconds: 50),
            ),
          );
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) =>
              set[duration] = parent.createTimer(zone, duration, callback),
        ),
      );
      expect(set[const Duration(days: 1)]?.isActive, isFalse);
    },
  );

  test('a thing made after its wait gave up is ended as it comes', () async {
    final ended = <String>[];
    await _caught(
      made<String>(
        Future<String>.delayed(const Duration(milliseconds: 200), () => 'late'),
        'the slow thing',
        end: ended.add,
        within: const Duration(milliseconds: 50),
      ),
    );
    expect(ended, isEmpty, reason: 'nothing is made yet');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(ended, <String>['late']);
  });

  test('a thing made in time is ended by the test\'s own tear-down', () async {
    final ended = <String>[];
    // Tear-downs run last first: this one, added before the thing is made, runs after its end.
    addTearDown(() => expect(ended, <String>['ready']));
    expect(
      await made(
        Future<String>.value('ready'),
        'the ready thing',
        end: ended.add,
      ),
      'ready',
    );
    expect(ended, isEmpty, reason: 'the body still holds it');
  });

  test(
    'a thing the test ends itself is ended once: the body\'s guard leaves the '
    'tear-down nothing to send, and one made late is ended all the same',
    () async {
      final ended = <String>[];
      addTearDown(() => expect(ended, <String>['ready', 'late']));
      final end = endsOnce(ended.add);
      final String ready = await made(
        Future<String>.value('ready'),
        'the thing the test ends',
        end: end,
      );
      await end(ready);
      expect(ended, <String>[
        'ready',
      ], reason: 'the body\'s end was the one end sent');
      await _caught(
        made<String>(
          Future<String>.delayed(
            const Duration(milliseconds: 200),
            () => 'late',
          ),
          'the slow thing the test would have ended',
          end: endsOnce(ended.add),
          within: const Duration(milliseconds: 50),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 600));
    },
  );

  test('a body that fails around its end is held to one end: a body that fails before the '
      'end it meant leaves the tear-down to send it, and a body that fails after its own '
      'end sends no second', () async {
    final said = (await _plantRun('ends_after_fail.dart'))
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(
      said,
      contains(
        'nothing stands running after the test that failed before its end',
      ),
    );
    expect(
      said,
      contains('nothing was ended twice by the test that failed after its end'),
    );
    expect(said, contains('+2 -2: Some tests failed'));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('a tear-down that joins an ending still running is told how that ending went: the '
      'end\'s own failure stands in the report beside the wait that gave up on it', () async {
    final said = (await _plantRun('end_heard.dart'))
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(said, contains('the end asked by the body did not answer within'));
    expect(said, contains('the end went wrong while the tear-down waited'));
    // Another tear-down holds the join back until the ending has failed: the failure came to no
    // waiter, so the join is told it all the same.
    expect(
      said,
      contains('the end asked by the late body did not answer within'),
    );
    expect(said, contains('the end went wrong before the tear-down joined'));
    expect(said, contains('+0 -2: Some tests failed'));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('every call after the first is handed the ending the first one started: the joiner '
      'waits its length and hears its failure', () async {
    final ending = Completer<void>();
    final guard = endsOnce((int _) => ending.future);
    Object? firstHeard;
    guard(1)
        .then<void>(
          (_) {},
          onError: (Object error) {
            firstHeard = error;
          },
        )
        .ignore();
    Object? heard;
    var joined = false;
    guard(2)
        .then<void>(
          (_) {
            joined = true;
          },
          onError: (Object error) {
            heard = error;
          },
        )
        .ignore();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      joined,
      isFalse,
      reason:
          'a second call that simply returned tells a tear-down the end was asked while it '
          'still runs, and hears nothing of how it goes',
    );
    final Object failure = StateError('the end went wrong');
    ending.completeError(failure);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      heard,
      same(failure),
      reason: 'the joiner waited on the one ending and was told how it ended',
    );
    expect(
      firstHeard,
      same(failure),
      reason: 'the first call is no less told: it is the very ending, not its receipt',
    );
  });

  test(
    'the end\'s failure is told once: a body that waited the ending through and took '
    'its failure hears no second report of it when the tear-down joins',
    () async {
      final ending = Completer<void>();
      final guard = endsOnce((int _) => ending.future);
      final Object failure = StateError('the end went wrong once');
      ending.completeError(failure);
      Object? heard;
      try {
        await answered(guard(1), 'the end the body waits through');
      } on StateError catch (error) {
        heard = error;
      }
      expect(
        heard,
        same(failure),
        reason: 'the first wait hears how the ending went',
      );
      // The failure stands where the body took it; a join after is told the ending answered,
      // for the same failure surfacing twice is a second, stranger failure of the test.
      await guard(2);
    },
  );

  test(
    'an end\'s failure that came after the body\'s wait gave up on it is told '
    'to the call after: the wait was handed nothing, so the failure is still '
    'the guard\'s to tell',
    () async {
      final ending = Completer<void>();
      final guard = endsOnce((int _) => ending.future);
      final TestFailure gaveUp = await _caught(
        answered(
          guard(1),
          'the end the body gave up on',
          within: const Duration(milliseconds: 50),
        ),
      );
      expect(
        gaveUp.message,
        contains('the end the body gave up on did not answer'),
      );
      final Object failure = StateError('the end went wrong after the wait');
      ending.completeError(failure);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      Object? told;
      try {
        await answered(guard(2), 'the end the tear-down joins');
      } on StateError catch (error) {
        told = error;
      }
      expect(
        told,
        same(failure),
        reason:
            'a guard that counted the failure told when it reached the wait that had given '
            'up hands the tear-down a clean end, and the failure is heard by no one',
      );
    },
  );

  test('an answer that comes after its wait gave up is ended as it comes, and one that '
      'comes in time is left to the caller', () async {
    final ended = <String>[];
    await _caught(
      answered<String>(
        Future<String>.delayed(const Duration(milliseconds: 200), () => 'late'),
        'the slow answer',
        within: const Duration(milliseconds: 50),
        endLate: ended.add,
      ),
    );
    expect(ended, isEmpty, reason: 'nothing has come yet');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(ended, <String>['late']);
    expect(
      await answered(
        Future<String>.value('in time'),
        'the quick answer',
        endLate: ended.add,
      ),
      'in time',
    );
    expect(ended, <String>[
      'late',
    ], reason: 'the caller holds what came in time');
  });

  test('the late end of an answer that came after its wait gave up says once in the log how it '
      'went: finished, or failed with its words', () async {
    final lines = <String>[];
    final DebugPrintCallback kept = debugPrint;
    debugPrint = (String? line, {int? wrapWidth}) => lines.add('$line');
    addTearDown(() => debugPrint = kept);
    await _caught(
      answered<String>(
        Future<String>.delayed(
          const Duration(milliseconds: 200),
          () => 'ended',
        ),
        'the late thing that ends',
        within: const Duration(milliseconds: 50),
        endLate: (String late) {},
      ),
    );
    await _caught(
      answered<String>(
        Future<String>.delayed(
          const Duration(milliseconds: 250),
          () => 'broken',
        ),
        'the late thing whose end fails',
        within: const Duration(milliseconds: 50),
        endLate: (String late) => throw StateError('the late end broke'),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(lines, <String>[
      'the late thing that ends came after its wait gave up, and its late end finished',
      'the late thing whose end fails came after its wait gave up, and its late end failed: '
          'Bad state: the late end broke',
    ]);
  });

  test('a step longer than what is left of the bound asks no frame at all, so none is '
      'left standing, and the wait fails by its words', () async {
    final _Screen screen = _Screen(draws: false, scheduled: true);
    final Stopwatch gone = Stopwatch()..start();
    final TestFailure failure = await _caught(
      pumpFrame(
        screen,
        'the frame after a day',
        after: const Duration(days: 1),
        within: const Duration(milliseconds: 50),
      ),
    );
    expect(
      failure.message,
      contains('the frame after a day did not come within'),
    );
    expect(
      screen.pumps,
      0,
      reason: 'the step passed within the bound and no pump was asked',
    );
    expect(screen.binding.standing, isNull);
    expect(gone.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test(
    'a frame is asked only with the warm-up\'s time still to spare in its bound, so the '
    'recovery of a frame that does not come stays inside the bound',
    () async {
      final _Screen screen = _Screen(draws: false, scheduled: true);
      final TestFailure failure = await _caught(
        pumpFrame(
          screen,
          'the frame with no time left for its warm-up',
          within: const Duration(milliseconds: 80),
        ),
      );
      expect(
        failure.message,
        allOf(
          contains(
            'the frame with no time left for its warm-up did not come within',
          ),
          isNot(contains('the app had not drawn the frame asked of it')),
        ),
      );
      expect(
        screen.pumps,
        0,
        reason: 'no frame was asked that the bound had no time to recover',
      );
    },
  );

  test(
    'a frame whose step passed within the bound is asked after it and drawn',
    () async {
      final _Screen screen = _Screen(draws: true, scheduled: false);
      final Stopwatch gone = Stopwatch()..start();
      await pumpFrame(
        screen,
        'the frame after a short step',
        after: const Duration(milliseconds: 60),
      );
      expect(screen.pumps, 1);
      expect(
        gone.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 60)),
      );
    },
  );

  test('a texture\'s newest image is waited for by a frame for each image Flutter can hold '
      'back, after the moment an image takes to reach it', () async {
    final _Screen screen = _Screen(draws: true, scheduled: false);
    final Stopwatch gone = Stopwatch()..start();
    await pumpTexture(screen);
    expect(screen.pumps, 6);
    expect(
      gone.elapsed,
      greaterThanOrEqualTo(const Duration(milliseconds: 150)),
    );
  });

  test('on the live binding, a frame wait whose bound ends inside its step fails by its '
      'words, and the next test of the run begins and draws', () async {
    final said = (await _plantRun('pump_step.dart'))
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(said, contains('the frame after a long step did not come within'));
    expect(said, contains('+1 -1: Some tests failed'));
    expect(said, isNot(contains('Failed assertion')));
    expect(said, isNot(contains(_guardRefused)));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('on the live binding, a frame neither the app nor the warm-up draws loses the binding: '
      'the failure says so, a frame asked after it fails at once with the same words, and the '
      'binding refuses the next test at once', () async {
    final started = Stopwatch()..start();
    final said = (await _plantRun('binding_lost.dart'))
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(
      said,
      contains('first: the frame held in the binding had not come within'),
    );
    expect(said, contains('it still stands asked, and the binding is lost'));
    // The frame never ended, so the screen was never read.
    expect(said, contains('what the screen says was not read'));
    expect(said, isNot(contains('it says')));
    expect(said, isNot(contains(_guardRefused)));
    expect(
      said,
      contains(
        'the frame asked after the binding was lost was not asked of the app, whose binding is lost',
      ),
    );
    expect(said, contains('+0 -2: Some tests failed'));
    expect(said, isNot(contains('did not complete')));
    expect(started.elapsed, lessThan(const Duration(minutes: 2)));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('the frame drawn out of turn after a failed wait is waited for to the end of that '
      'wait\'s own bound, never a patience of its own', () async {
    final _Screen screen = _Screen(
      draws: false,
      scheduled: true,
      warmUpDraws: false,
    );
    final Stopwatch gone = Stopwatch()..start();
    final TestFailure failure = await _caught(
      pumpUntil(
        screen,
        () => false,
        'the frame that never came, nor out of turn',
        within: const Duration(milliseconds: 300),
        every: const Duration(milliseconds: 100),
      ),
    );
    expect(
      failure.message,
      allOf(
        contains('the frame that never came, nor out of turn had not come'),
        contains(
          'nor did the warm-up frame draw it: it still stands asked, and the binding is lost',
        ),
      ),
    );
    expect(
      screen.binding.standing,
      isNotNull,
      reason: 'the frame the failure says still stands is the one the binding holds',
    );
    expect(
      gone.elapsed,
      lessThan(const Duration(seconds: 1)),
      reason:
          'the out-of-turn frame is waited for in the time the wait kept back for it, inside '
          'its 300 ms bound, never on a patience of its own',
    );
    // Every frame asked of that binding after it fails at once, with the same words, and asks
    // nothing of it.
    final int pumps = screen.pumps;
    final TestFailure after = await _caught(
      pumpFrame(screen, 'the frame asked after the binding was lost'),
    );
    expect(
      after.message,
      allOf(
        contains(
          'the frame asked after the binding was lost was not asked of the app',
        ),
        contains(failure.message),
      ),
    );
    expect(screen.pumps, pumps);
  }, timeout: const Timeout(Duration(seconds: 20)));

  test(
    'a frame that ends with an error while the warm-up is waited for adds that error to the '
    'failure that named the wait, which it does not take the place of',
    () async {
      final _Screen screen = _Screen(
        draws: false,
        scheduled: true,
        warmUpBreaks: true,
      );
      final TestFailure failure = await _caught(
        pumpFrame(
          screen,
          'the frame that broke as it was drawn out of turn',
          within: const Duration(milliseconds: 300),
        ),
      );
      expect(
        failure.message,
        allOf(
          contains(
            'the frame that broke as it was drawn out of turn did not come within',
          ),
          contains('; the frame then ended with Bad state: the frame broke'),
          isNot(contains('the binding is lost')),
        ),
      );
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );
}

/// What Flutter's test framework says where a call of the tester meets one still running, a pump
/// among them, or one that was never waited for.
final RegExp _guardRefused = RegExp('guarded function', caseSensitive: false);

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

/// The seconds of patience a plant run names: room enough for every short wait a plant makes and
/// for a busy machine's late timers, and still so few that a plant that waits out a whole test's
/// limit — six of them — ends in half a minute.
const int _plantPatienceSeconds = 5;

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
    [
      'test',
      // The callers weigh the compact reporter's words; left to choose, a run on a GitHub
      // runner reports in GitHub's own form, and none of those words appear.
      '--reporter=compact',
      '--dart-define=integration_waits.patience_seconds=$_plantPatienceSeconds',
      'test/plants/$plant',
    ],
  );
  final lines = <String>[];
  final out = process.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .listen(lines.add);
  final err = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .listen(lines.add);
  // Each pipe's end is heard from the moment it is listened to, so an end that comes before the
  // exit is not waited for again.
  final outClosed = out.asFuture<void>();
  final errClosed = err.asFuture<void>();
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
      outClosed
          .timeout(const Duration(seconds: 5), onTimeout: () {})
          .whenComplete(out.cancel),
      errClosed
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

/// A tester over a [_Binding] of the test's own making, which counts the frames it is asked for.
class _Screen implements WidgetTester {
  _Screen({
    required bool draws,
    required bool scheduled,
    bool warmUpDraws = true,
    bool warmUpBreaks = false,
  }) : binding = _Binding(
         draws: draws,
         hasScheduledFrame: scheduled,
         warmUpDraws: warmUpDraws,
         warmUpBreaks: warmUpBreaks,
       );

  @override
  final _Binding binding;

  int pumps = 0;

  @override
  Future<void> pump([
    Duration? duration,
    EnginePhase phase = EnginePhase.sendSemanticsUpdate,
  ]) {
    pumps++;
    return binding.ask();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A binding that draws the frames asked of it, or — where it does not [draws], as a device does
/// not while the app is off the screen — keeps the one asked as the live binding does, refusing
/// a second while it stands, until Flutter's warm-up frame draws it out of turn.
/// [hasScheduledFrame] says whether the screen has a frame to come. Where [warmUpDraws] is false
/// the warm-up is asked and draws nothing either, the case of a frame that nothing will draw;
/// the failed wait is then weighed on how long it waits for a warm-up that answers nothing. Where
/// [warmUpBreaks], the frame ends with an error as the warm-up draws it.
class _Binding implements TestWidgetsFlutterBinding {
  _Binding({
    required this.draws,
    required this.hasScheduledFrame,
    this.warmUpDraws = true,
    this.warmUpBreaks = false,
  });

  final bool draws;

  final bool warmUpDraws;

  final bool warmUpBreaks;

  @override
  final bool hasScheduledFrame;

  /// The frame asked and not yet drawn.
  Completer<void>? standing;

  Future<void> ask() {
    if (standing != null) {
      throw StateError('a frame was asked while another stood asked');
    }
    if (draws) return Future<void>.value();
    return (standing = Completer<void>()).future;
  }

  @override
  void scheduleWarmUpFrame() {
    if (!warmUpDraws) return;
    if (warmUpBreaks) {
      standing?.completeError(StateError('the frame broke'));
    } else {
      standing?.complete();
    }
    standing = null;
  }

  @override
  Future<void> delayed(Duration duration) => Future<void>.delayed(duration);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
