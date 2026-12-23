// Every wait of both examples' integration tests is bounded here, in this one package that
// neither of them publishes, so the rule that a wait says, as it starts, what it waits for is
// held in one place. Every future this package hands back is a bounded wait that names what it
// waited for — an answer, a listenable's next word, a condition coming true, a pumped wait, a
// settle — and a wait holds everything it awaits inside itself to what is left of its one bound:
// the condition's own answer, a frame asked of the app, the clock it spends. A wait that ends
// leaves nothing of its own behind: its listener is taken off, its timer cancelled, and a frame
// it asked of the app drawn rather than left standing, or the failure says the binding is lost.
// What it cannot take back — an answer still on its way — it lets go, and a thing that must be
// ended is ended whichever way its wait went: one that comes after the wait gave up is ended as
// it comes (`answered`'s `endLate`); one made in time for a test to hold is ended by the test's
// tear-down, once and not twice, whether the body reached its own end or failed before it
// (`made`, and `endsOnce` where the body ends the thing itself).
//
// A test declared with `boundedTest` or `boundedTestWidgets` hands its own limit to every wait
// made inside it: each wait takes the lesser of its own bound and the time the test has left off
// its limit, less the `tearMargin` the test keeps back for what runs around its body. However
// many waits a test stacks up they therefore cannot add past the test, and a wait that ends one
// says which of the two — its own bound or the test's limit — ended it. A wait outside a bounded
// body, one made in `setUp` or in tear-down, keeps the plain `patience` it was written with.
// Nothing waits for good: a wait that does not get what it waits for ends the test with those
// words, before the test's own limit can say anything duller.
//
// The waits run on the real clock: they are written for the live binding a device runs the
// integration tests on, and hold as well in a plain `test`. A host widget test's binding runs its
// body on a fake clock that moves only as the test pumps, so there a wait that is not followed by
// a pump never reaches its bound; no test of either folder waits so.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Widget, WidgetsBinding;
import 'package:flutter_test/flutter_test.dart';

/// How long one wait may wait before it fails by the name of what it waited for.
///
/// Measured on an API 29 emulator, the slowest device of the run that measured it, over a full
/// run of both folders of integration tests: of the 1,302 waits that run made, the slowest single
/// one took 1.04 seconds. patience is near thirty times that, so on that device a wait that runs
/// the whole of patience is not the device being slow but an answer that is never coming. The
/// acceptance phones were not measured. No wait here was lengthened to make a test pass.
///
/// A run of this package's own plants names fewer seconds, through
/// `--dart-define=integration_waits.patience_seconds=<n>`, so a plant that waits out a whole
/// test's limit proves its failure in seconds; [testLimit] and [tearMargin] follow it. No run of
/// either example's tests names it.
const Duration patience = Duration(seconds: _patienceSeconds);

/// The seconds of [patience]: 30, or what a run of this package's plants names.
const int _patienceSeconds = int.fromEnvironment(
  'integration_waits.patience_seconds',
  defaultValue: 30,
);

/// The limit a test stands under when it names none of its own: the one definition of it.
///
/// Longer than [patience] — so a wait, with its words, ends a waiting test first — and what a
/// [boundedTest] holds every wait of its body to. Every test of either example's integration
/// folder is declared with [boundedTest] or [boundedTestWidgets], which hand the runner this limit
/// as the test's own; the integration binding would give a `testWidgets` test none otherwise.
/// Six patiences: three minutes.
const Timeout testLimit = Timeout(Duration(seconds: 6 * _patienceSeconds));

/// The time a bounded test keeps back off its limit for what runs around its body: patience
/// itself. The body's clock starts as the body does, so this is the room left for the test's
/// `setUp` before it and its tear-down after it together — the engine to start and to end, the
/// files to remove, the listeners to let go. What runs around a body slower than that is no
/// wait's doing, and the test's own limit is finite too.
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

/// The one bound of one wait, and which clock gave it: the wait's own `within`, or the test's
/// remaining time when that is the lesser. Everything the wait awaits is held to what is left of
/// it, so nothing inside a wait can outlast the wait.
class _Bound {
  _Bound._(this.on, this.left, this.span) : _since = Stopwatch()..start();

  /// The bound for a wait asked to wait [within]: the running bounded test's remaining time less
  /// [tearMargin] where that is shorter, and [within] everywhere else — outside a bounded body,
  /// and in a test whose time is nowhere near out.
  factory _Bound(Duration within) {
    final _TestTime? time = Zone.current[_testTimeKey] as _TestTime?;
    if (time == null) return _Bound._(within, null, null);
    final Duration left = time.left();
    final Duration give = left - tearMargin;
    return give < within
        ? _Bound._(give, left, time.span)
        : _Bound._(within, null, null);
  }

  /// The bound the wait runs to.
  final Duration on;

  /// The time the test had left when the wait started. Nothing where the wait's own bound ruled.
  final Duration? left;

  /// The running test's limit. Nothing where the wait's own bound ruled.
  final Duration? span;

  final Stopwatch _since;

  bool get byTest => left != null;

  /// What is left of the bound now.
  Duration get remaining => on - _since.elapsed;

  /// The words that end the test, saying which clock ended the wait — its own span, or the test
  /// running out, naming the span the test stands under and the margin it keeps back.
  String ended(String did, String what) {
    if (!byTest) return '$what $did within $on';
    if (on <= Duration.zero) {
      return '$what was asked when its test had no time left to wait: it stood $left '
          'from its $span limit, $tearMargin of which the test keeps back for what runs '
          'around its body';
    }
    return '$what $did within $on — the test ran out first: it had $left left of its '
        '$span limit when the wait started, $tearMargin of which it keeps back for what '
        'runs around its body';
  }

  /// Ends the test with [what]'s words, and [more] after them.
  Never fails(String did, String what, [String more = '']) =>
      fail('${ended(did, what)}$more');

  /// Awaits [inside] for what is left of this bound but [keep], and fails with [what]'s words, and
  /// [more]'s after them, when it has not answered by then: an answer that comes later counts for
  /// nothing and is let go — handed to [endLate] as it comes, where it is a thing that must be
  /// ended. [more] may take a moment to find its words, which it holds to [keep] itself, so that
  /// the failure stays inside the bound. A failure [inside] ends with in time is handed on to the
  /// waiter, which is what an [endsOnce] guard counts as its ending's failure told.
  Future<T> hold<T>(
    Future<T> inside,
    String did,
    String what, {
    FutureOr<String> Function()? more,
    FutureOr<void> Function(T late)? endLate,
    Duration keep = Duration.zero,
  }) async {
    final Duration rest = remaining - keep;
    try {
      if (rest <= Duration.zero) throw const _Out();
      return await inside.timeout(rest, onTimeout: () => throw const _Out());
    } on _Out {
      inside.then<void>((T late) => _endLate(what, late, endLate)).ignore();
      fails(did, what, await more?.call() ?? '');
    } catch (_) {
      _receipts[inside]?.call();
      rethrow;
    }
  }
}

/// Ends [late], what the wait for [what] gave up on and that came after, through [end] where there
/// is one, and says once in the test's log how that end went. No one waits on it: the test was
/// told of the wait as it gave up, and a late end that ran on into the next test would make that
/// test pay for this one.
Future<void> _endLate<T>(
  String what,
  T late,
  FutureOr<void> Function(T late)? end,
) async {
  if (end == null) return;
  try {
    await end(late);
    debugPrint('$what came after its wait gave up, and its late end finished');
  } on Object catch (error) {
    debugPrint(
      '$what came after its wait gave up, and its late end failed: $error',
    );
  }
}

/// What an [endsOnce] guard is told when a wait hands the failure of the ending it handed out on
/// to the waiter, by the future the guard handed out. A wait that gave up first hands nothing on:
/// that failure is still the guard's to tell.
final Expando<void Function()> _receipts = Expando<void Function()>(
  'the endings whose failure a wait handed on',
);

/// The bound of a wait running out: its own type, so a `TimeoutException` that what is waited for
/// ends with is that thing's own failure, passed on as it is, and never taken for the bound's.
class _Out implements Exception {
  const _Out();
}

/// The words a failed wait adds for what the waited-for thing stands at, as [read] answers it now,
/// where anything says. A reading that fails is told in its place: it adds to the words that name
/// the wait, and never takes theirs.
String _standing(String verb, Object? Function() read) {
  try {
    final Object? at = read();
    return at == null ? '' : '; $verb $at';
  } on Object catch (error) {
    return '; what $verb could not be read: $error';
  }
}

/// Awaits [answer], and fails with [what]'s own words when it has not answered within [within]
/// — or sooner still, with the test's words, when the running test has less than that left. An
/// answer that is a thing to be ended — an image, a codec — and comes after the wait gave up is
/// handed to [endLate] as it comes: the failed wait's caller never holds it to end it. One that
/// comes in time is the caller's to end.
Future<T> answered<T>(
  Future<T> answer,
  String what, {
  Duration within = patience,
  FutureOr<void> Function(T late)? endLate,
}) => _Bound(within).hold(answer, 'did not answer', what, endLate: endLate);

/// Lets [span] of real time pass, and names [what] the passing was for: a wait on the clock is
/// only honest when the passage of time is itself what the test holds — for a fact becoming
/// true, [waitUntil] asks the fact instead. Like every wait here it is bounded, and fails with
/// [what]'s words when the clock did not move as the test expected; its timer goes with it.
Future<void> spend(
  Duration span,
  String what, {
  Duration within = patience,
}) async {
  final Completer<void> spent = Completer<void>();
  final Timer timer = Timer(span, spent.complete);
  try {
    await _Bound(within)
        .hold(spent.future, 'did not answer', '$what, after $span');
  } finally {
    timer.cancel();
  }
}

/// Completes when [listenable] next tells its listeners, and fails rather than wait for good:
/// with [what]'s own words, and — where the listenable itself, or [standsAt], can say it — the
/// value it stood at throughout. Like every wait here it takes the lesser of [within] and the
/// running test's remaining time, and its listener goes with it.
Future<void> nextChangeOf(
  Listenable listenable, {
  String what = 'the listenable',
  Object? Function()? standsAt,
  Duration within = patience,
}) async {
  final _Bound bound = _Bound(within);
  final Completer<void> told = Completer<void>();
  void listener() {
    if (!told.isCompleted) told.complete();
  }

  listenable.addListener(listener);
  try {
    await bound.hold(
      told.future,
      'told nothing',
      what,
      more: () => _standing(
        'it stood at',
        () =>
            standsAt?.call() ??
            (listenable is ValueListenable<Object?> ? listenable.value : null),
      ),
    );
  } finally {
    listenable.removeListener(listener);
  }
}

/// Keeps asking [done], pausing [every] between the asks, until it comes true, and fails with
/// [what]'s own words if it has not come true within [within] — or the remaining time of the
/// running test, whichever is sooner — naming through [standsAt] what the waited-for thing was
/// sitting at when we gave up waiting. [done] may answer at once or take a moment to say, as an
/// asking that asks something of the bridge does: its answer is held to what is left of the same
/// bound, and an answer that comes after it counts for nothing. No pause runs past the bound, and
/// nothing is asked once the bound is spent.
Future<void> waitUntil(
  FutureOr<bool> Function() done,
  String what, {
  Object? Function()? standsAt,
  Duration within = patience,
  Duration every = const Duration(milliseconds: 20),
}) {
  final _Bound bound = _Bound(within);
  return _until(
    bound,
    done,
    what,
    () => _standing('it stood at', () => standsAt?.call()),
    every,
    (Duration pause) => Future<void>.delayed(pause),
  );
}

/// Asks [done] and draws [tester]'s frames between the asks — the wait of a widget test, where
/// nothing an engine or a timer holds arrives unless the tester draws it. It is [waitUntil] with a
/// frame in place of each pause: [done]'s answer and each frame are held to what is left of the
/// one bound, [within] or the running test's remaining time where that is shorter, so a frame the
/// app never draws — it draws none while it is off the screen — ends the wait with [what]'s own
/// words and, through [standsAt], what the screen said when it did. [standsAt] may read the tree
/// through the tester: it is never asked while a frame this wait asked for still runs.
Future<void> pumpUntil(
  WidgetController tester,
  FutureOr<bool> Function() done,
  String what, {
  Object? Function()? standsAt,
  Duration within = patience,
  Duration every = const Duration(milliseconds: 100),
}) {
  final _Bound bound = _Bound(within);
  String said() => _standing('it says', () => standsAt?.call());
  return _until(
    bound,
    done,
    what,
    said,
    every,
    (Duration pause) => _frameAfter(
      pause,
      tester,
      tester.pump,
      bound,
      'had not come',
      what,
      said,
    ),
  );
}

/// What a wait adds when the frame it asked of the app was never drawn.
const String _noFrame = '; the app had not drawn the frame asked of it';

/// The one loop of [waitUntil] and [pumpUntil]: ask, and between the asks do what the wait does
/// for its time to pass — a pause, or a frame — never past what is left of [bound]. The bound
/// is read before every ask, so nothing is asked of [done] once it is spent.
Future<void> _until(
  _Bound bound,
  FutureOr<bool> Function() done,
  String what,
  String Function() said,
  Duration every,
  Future<void> Function(Duration pause) between,
) async {
  while (true) {
    if (bound.remaining <= Duration.zero) {
      bound.fails('had not come', what, said());
    }
    if (await bound.hold(
      Future<bool>.sync(done),
      'had not come',
      what,
      more: said,
    )) {
      return;
    }
    final Duration rest = bound.remaining;
    if (rest <= Duration.zero) bound.fails('had not come', what, said());
    if (every < rest) {
      await between(every);
    } else {
      // A pause cut to the bound spends it, though its timer may end a moment short of it, so the
      // clock is not asked whether there is time for one more ask.
      await between(rest);
      bound.fails('had not come', what, said());
    }
  }
}

/// Lets [pause] pass on [tester]'s own clock and then asks the app for one frame, held to what is
/// left of [bound]. A widget test's clock is its binding's — the fake one of a test on the host,
/// the real one on a device — and a controller over an app's own binding stands in real time. A
/// frame is asked only with [_warmUp] of the bound still to spare after it, kept for the recovery
/// below: a pause that does not leave that runs to it and fails there with no frame asked, so the
/// pause needs no hold of its own; and the frame is asked with no pause of its own, so it stands
/// asked from the moment the wait waits on it.
///
/// A frame the app never draws is not left standing when the wait fails. The live binding a
/// device runs keeps the one frame asked and not yet drawn, refuses to ask another, and fails the
/// end of a test that ends with one standing, leaving every test after it unable to begin. So
/// the frame is drawn out of turn, by Flutter's warm-up frame, which needs no vsync — the vsync
/// an app off the screen is never given — in the time the wait kept for it, before the wait
/// fails by its words. Where even the warm-up does not draw it, the binding is lost: the failure
/// says so, and every frame asked of that binding after it fails at once with the same words,
/// rather than meeting the frame still standing there.
///
/// Flutter refuses every reading of the tree while a pump runs, with an error of its own, so
/// [said] is asked only where no frame stands: before one is asked, or once the one asked has
/// ended, drawn or broken. Of a frame that never ends the words say that the screen was not read.
Future<void> _frameAfter(
  Duration pause,
  WidgetController tester,
  Future<void> Function() ask,
  _Bound bound,
  String did,
  String what,
  String Function() said,
) async {
  final WidgetsBinding binding = tester.binding;
  if (_lost[binding] case final String lost?) {
    fail('$what was not asked of the app, whose binding is lost: $lost');
  }
  final Duration room = bound.remaining - _warmUp;
  final bool cut = pause >= room;
  final Duration passes = !cut
      ? pause
      : room > Duration.zero
      ? room
      : Duration.zero;
  await (binding is TestWidgetsFlutterBinding
      ? binding.delayed(passes)
      : Future<void>.delayed(passes));
  if (cut || bound.remaining <= _warmUp) bound.fails(did, what, said());
  final Future<void> frame = ask();
  // How the frame ended, in the words a wait that had given up on it adds: heard from the moment
  // the frame is asked, so a frame that fails after the wait did is no unhandled error.
  final Future<String?> ended = frame.then<String?>(
    (_) => _drawnLate,
    onError: (Object error) => '; the frame then ended with $error',
  );
  await bound.hold(
    frame,
    did,
    what,
    keep: _warmUp,
    more: () async {
      // The warm-up frame is drawn on the event loop's next turns, the binding's own work and no
      // device's, in the time this wait kept back for it: never a patience of its own, which would
      // run past the bound the wait stood under and into the time the test keeps for what runs
      // around its body. The frame's own end is only watched here, so a frame that fails now adds
      // to the failure that named the wait rather than taking its place.
      binding.scheduleWarmUpFrame();
      final String? end = await ended.timeout(_warmUp, onTimeout: () => null);
      if (end != null) return '$_noFrame$end${said()}';
      const String words = '$_noFrame$_lostBinding';
      _lost[binding] = '${bound.ended(did, what)}$words';
      return words;
    },
  );
}

/// The time a frame wait keeps at the end of its bound for the warm-up frame to land.
const Duration _warmUp = Duration(milliseconds: 100);

/// What a failed frame wait adds when the frame it had given up on was drawn after all, by the
/// warm-up frame or by the app: what the screen says is then read after that frame, so it may show
/// what the wait's condition was never asked about.
const String _drawnLate =
    '; it was drawn only once the wait had given up on it';

/// The bindings a frame wait left holding a frame that neither the app nor the warm-up frame
/// drew, with that wait's words.
final Expando<String> _lost = Expando<String>(
  'the bindings left holding a frame',
);

/// What a failed frame wait adds when the warm-up frame did not draw the frame either.
const String _lostBinding =
    '; nor did the warm-up frame draw it: it still stands asked, and the binding is lost — every '
    'frame asked of it after this fails at once with these words, and the binding fails the end '
    'of this test and the tests after it as they begin; what the screen says was not read, since '
    'Flutter refuses to read it while a frame stands asked';

/// Asks [tester]'s app for the one frame it is next to draw — after [after] of its clock, where
/// a step of time is what the frame is to show — and waits for it drawn, held to [within] or the
/// running test's remaining time, whichever is sooner, and failing with [what]'s own words when
/// it never comes. [after] passes before the frame is asked, as a part of the same bound, and a
/// step that does not fit in what is left of it ends the wait with no frame asked: on the live
/// binding a pump handed the step stands pending from the moment it is asked, and only a frame
/// drawn after the step has passed completes it, so a bound that ended inside the step would
/// leave it standing where no warm-up frame can complete it. Like every frame asked here, one the
/// app never draws is drawn out of turn by the warm-up frame before the wait fails, so the
/// binding is left as the next test can use it, or the failure says it is lost. A pump of a test
/// of these folders
/// is this and never [WidgetController.pump] handed to another wait: the plain pump that times
/// out leaves the frame standing in the binding, and every test after it in the file pays for
/// one test's missed frame.
Future<void> pumpFrame(
  WidgetController tester,
  String what, {
  Duration? after,
  Duration within = patience,
}) => _frameAfter(
  after ?? Duration.zero,
  tester,
  tester.pump,
  _Bound(within),
  'did not come',
  what,
  () => '',
);

/// How many images Flutter's Android texture can hold back at once: two of each size it has had,
/// for the three sizes a test gives a texture at most between two looks at it.
const int _imagesHeld = 6;

/// Draws the frames that bring the newest image of a texture onto [tester]'s screen, so that what
/// is read back after it is that image and none before it.
///
/// An image reaches Flutter a moment after it was put into the texture, on another thread. On
/// Android Flutter then keeps it behind those it already holds, up to two of each size, and takes
/// one up with each frame the app draws, the oldest first (`queueImage` and `dequeueImage` of its
/// `FlutterRenderer.java`). It asks for frames until none is left, but a test's binding draws only
/// the frames a test pumps, so after a single one the screen can show the image before the
/// newest. On iOS Flutter takes the newest at once, and the frames after the first change nothing.
Future<void> pumpTexture(WidgetController tester) async {
  await pumpFrame(
    tester,
    'the frame that takes the texture up onto the screen',
    after: const Duration(milliseconds: 150),
  );
  for (int taken = 1; taken < _imagesHeld; taken++) {
    await pumpFrame(
      tester,
      'the frame that takes up the texture\'s next image',
    );
  }
}

/// Mounts [widget] and waits for the frame that draws it, under the same bound and the same
/// recovery as [pumpFrame]: a mount whose frame never comes ends the test with [what]'s words
/// and leaves the binding clean, rather than standing pending into the tear-down.
Future<void> mountFrame(
  WidgetTester tester,
  Widget widget,
  String what, {
  Duration within = patience,
}) {
  final _Bound bound = _Bound(within);
  return _frameAfter(
    Duration.zero,
    tester,
    () => tester.pumpWidget(widget),
    bound,
    'did not come',
    what,
    () => '',
  );
}

/// Draws [tester]'s frames until the screen comes to rest, under the bound every wait here
/// stands under, and names [what] the rest was for when it does not come. A settle is asked
/// after a step that moves the screen, and [what] names that step. The rest is pumped for in
/// the tester's own small frame steps rather than [WidgetController.pumpAndSettle]: that asks
/// its one duration of the real clock as well as the fake one, so on a device a settle given a
/// whole patience would sleep a whole patience between two frames, and a screen that never
/// comes to rest would outlast its test without ever naming itself. As `pumpAndSettle` does, it
/// draws one frame before it asks whether another is to come, since the step it follows may have
/// set the screen moving with nothing yet scheduled. Each frame is held to what is left of the
/// bound, and drawn or released, as the frames of [pumpUntil] are.
Future<void> settleFrames(
  WidgetController tester,
  String what, {
  Duration within = patience,
}) async {
  const Duration step = Duration(milliseconds: 100);
  const String did = 'left the screen still moving';
  final _Bound bound = _Bound(within);
  String said() => '';
  do {
    final Duration rest = bound.remaining;
    if (rest <= Duration.zero) bound.fails(did, what);
    await _frameAfter(
      step < rest ? step : rest,
      tester,
      tester.pump,
      bound,
      did,
      what,
      said,
    );
  } while (tester.binding.hasScheduledFrame);
}

/// The ending [ending] is one end exactly once: the returned function sends it on its first
/// call, and every call after is handed the very ending the first one started — waited through
/// to its finish, so a tear-down that joins while the ending still runs waits it under its own
/// bound and hears how it went. A test that ends a thing in its body and the tear-down [made]
/// registers for a body that may fail before that end are two hands reaching for one ending;
/// hand [made] the guard as its [end], end through the same guard in the body, and whichever
/// hand comes first ends the thing and no second end is ever sent — not even as an accident,
/// where an engine whose end the host has forgotten would answer a repeat with a refusal.
/// The ending's failure is told until a wait of this package hands it on to its waiter: a body
/// that waited the ending through, and took its failure into a record of its own, has it, and a
/// call after that is told the ending answered — told again, the failure would surface beside
/// that record as a second, stranger failure of the test. A wait that gave up before the ending
/// failed was handed nothing, so the call after it, the tear-down's, is told the failure. The
/// first call goes through untouched, so a test may end through the guard and go on asking for
/// the ends that are its own subject after it.
Future<void> Function(T ended) endsOnce<T>(
  FutureOr<void> Function(T ended) ending,
) {
  Future<void>? once;
  var told = false;
  return (T ended) {
    final Future<void> shared = once ??= Future<void>.sync(() => ending(ended));
    if (told) return Future<void>.value();
    final Future<void> handed = shared.then<void>((_) {});
    _receipts[handed] = () => told = true;
    return handed;
  };
}

/// Awaits [making], a thing the test must end once it is made — an engine, a document, a preview,
/// a session, an image held across the test — as [answered] awaits an answer, and sees it ended
/// whichever way the wait goes. Made after the wait gave up, it is ended through [end] the moment
/// it comes, as [answered] ends a late answer: a timeout ends the wait, not the making, nothing of
/// the failed test holds the thing to end it then, and no one is left to hear how that end goes.
/// Made in time, the test's tear-down ends it through [end], under a wait of its own named for
/// it — always, so that nothing stands running when a body fails before the end it meant to make,
/// and never with what is left of the body's own time. A test that ends the thing itself, in its
/// body, as a test of what an end does must, hands [made] an [endsOnce] guard over that ending as
/// [end] and ends through the same guard in its body: the tear-down then sends nothing after the
/// body's end has sent, so the thing is ended once and never a second time.
Future<T> made<T>(
  Future<T> making,
  String what, {
  required FutureOr<void> Function(T made) end,
  Duration within = patience,
}) async {
  final T thing = await answered(making, what, within: within, endLate: end);
  addTearDown(
    () => answered(Future<void>.sync(() => end(thing)), 'the end of $what'),
  );
  return thing;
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
/// standing under the same arithmetic. Its waits run on the real clock, as the head of this file
/// says: a test of the live binding, not of a host binding's fake clock.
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
