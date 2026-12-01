// The playback controller on a device, against a real engine: play at every speed, backwards among
// them, where a play holds an end and what is drawn there, that a loop wraps to where it started,
// that a seek and a scrub draw where they asked, and that a composition changed under a play ends
// it — the playhead weighed against the texture's own pixels every time. Nothing in this file asks
// which platform it runs on.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support.dart';

/// The size of every composition these tests play.
const int width = 320;
const int height = 180;

/// The length of every composition, in seconds: its one solid's opacity is keyed from full at the
/// start to none at the end, so a pixel's alpha says where in the composition the drawn frame is.
const double length = 4;

/// The alpha a fully covered pixel of a frame of this composition shows [seconds] in, and the time
/// back an alpha reads as: the opacity is keyed 100 at 0 and 0 at [length], and the engine
/// interpolates between the keys.
int expectedAlpha(double seconds) =>
    (255 * (length - seconds) / length).round();
double secondsOf(int alpha) => length - alpha * length / 255;

/// How far a pixel read from the texture may stand from the second it should show: its rounding, and
/// the frames a slow render is behind the clock by.
const double secondsTolerance = 0.4;

/// How many times a test pumps each second of the wall while it waits.
const Duration perPump = Duration(milliseconds: 16);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late EffectsDocument document;
  late PreviewController preview;
  late PlaybackController playback;
  late ItemReference comp;

  /// An engine in a folder of its own, its document, a preview of that document's engine, and the
  /// composition of the header: all end with the test that made them.
  Future<void> start() async {
    final Directory scratch = Directory.systemTemp.createTempSync('playback-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    document = await EffectsDocument.start(
      folders: foldersIn('${scratch.path}/container'),
    );
    addTearDown(document.dispose);
    preview = await document.engine.startPreview(
      pixelSize: Size(width.toDouble(), height.toDouble()),
    );
    addTearDown(preview.dispose);
    comp = await makeSolidComposition(
      document.engine,
      length.toInt(),
      name: 'Playback',
      width: width,
      height: height,
    );
    for (final (double at, int opacity) in <(double, int)>[
      (0.0, 100),
      (length, 0),
    ]) {
      await document.engine.set(
        path: 'transform/opacity',
        layer: const ItemReference.index(1),
        comp: comp,
        value: opacity,
        time: at,
      );
    }
  }

  /// A controller over the started document and preview, playing the composition by its id.
  void play() {
    playback = PlaybackController(document, preview, comp: comp);
    addTearDown(playback.dispose);
  }

  /// The preview's texture on the screen, at its own size.
  Future<void> mount(WidgetTester tester) => tester.pumpWidget(
    Texture(
      textureId: preview.handle.textureId,
      filterQuality: FilterQuality.none,
    ),
  );

  /// The texture on the screen again, its middle, and the second in the composition the middle's
  /// alpha says is drawn: after enough time for a frame put into the texture to reach the screen.
  Future<double> drawn(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 150));
    final ui.Image screen = await captureImage(
      tester.element(find.byType(Texture)),
    );
    try {
      final FrameData frame = await readBack(screen);
      final Pixel middle = pixelOf(frame, frame.width ~/ 2, frame.height ~/ 2);
      return secondsOf(middle.a);
    } finally {
      screen.dispose();
    }
  }

  /// Pumps until [wall] of the real clock has gone by, or [maxPumps] frames have gone.
  Future<void> pumpFor(
    WidgetTester tester,
    Duration wall, {
    int maxPumps = 400,
  }) async {
    final Stopwatch clock = Stopwatch()..start();
    for (var pumped = 0; clock.elapsed < wall && pumped < maxPumps; pumped++) {
      await tester.pump(perPump);
    }
  }

  /// Pumps for [wall] and answers the playhead as each frame left it, at most
  /// [maxPumps] frames so that no stalled frame can run a test away.
  Future<List<double>> sampleFor(
    WidgetTester tester,
    Duration wall, {
    int maxPumps = 150,
  }) async {
    final List<double> seen = [];
    final Stopwatch clock = Stopwatch()..start();
    while (clock.elapsed < wall && seen.length < maxPumps) {
      await tester.pump(perPump);
      seen.add(playback.playhead.value);
    }
    return seen;
  }

  /// The samples that fell below the one before by more than a tenth of a second: a loop's wraps,
  /// each as the playhead's first value of its next time around.
  List<double> wrapsIn(List<double> seen) => <double>[
    for (var at = 1; at < seen.length; at++)
      if (seen[at] < seen[at - 1] - 0.1) seen[at],
  ];

  /// The clock between the play answering and the pause answering, which is when the playhead has
  /// moved as many seconds of the composition as [rate] says per second of the wall.
  Future<void> expectSpeed(
    WidgetTester tester, {
    required double rate,
    required Duration wall,
  }) async {
    final Stopwatch clock = Stopwatch()..start();
    await pumpFor(tester, wall);
    clock.stop();
    final double covered = playback.playhead.value;
    final double ratio = covered / (clock.elapsedMicroseconds / 1e6);
    expect(
      ratio,
      inExclusiveRange(rate * 0.7, rate * 1.35),
      reason:
          'the playhead covered $covered s in ${clock.elapsed} '
          'at a claimed rate of $rate',
    );
    final PreviewShown? stopped = await playback.pause();
    expect(stopped, isNotNull, reason: 'the stop answered no frame');
    expect(playback.isPlaying, isFalse);
    expect(playback.playhead.value, stopped!.seconds);
    expect(
      await drawn(tester),
      closeTo(stopped.seconds, secondsTolerance),
      reason: 'the texture does not show the frame the pause stopped at',
    );
  }

  testWidgets(
    'a play at one speed moves the playhead with the clock and the texture '
    'with the playhead, and a pause holds both where the preview stopped',
    (WidgetTester tester) async {
      await start();
      play();
      await mount(tester);
      await playback.play();
      await expectSpeed(tester, rate: 1, wall: const Duration(seconds: 1));
    },
  );

  testWidgets(
    'a play at double speed covers the composition twice as fast as the '
    'clock, and what is drawn says so too',
    (WidgetTester tester) async {
      await start();
      play();
      await mount(tester);
      await playback.play(rate: 2);
      await expectSpeed(
        tester,
        rate: 2,
        wall: const Duration(milliseconds: 700),
      );
    },
  );

  testWidgets(
    'a play at half speed covers the composition half as fast as the clock, '
    'and what is drawn says so too',
    (WidgetTester tester) async {
      await start();
      play();
      await mount(tester);
      await playback.play(rate: 0.5);
      await expectSpeed(
        tester,
        rate: 0.5,
        wall: const Duration(milliseconds: 900),
      );
    },
  );

  testWidgets(
    'a play backwards runs the composition back to its start, the playhead '
    'falling with the clock and the texture falling with it',
    (WidgetTester tester) async {
      await start();
      play();
      await mount(tester);
      await playback.play(from: 3, rate: -1);
      final Stopwatch clock = Stopwatch()..start();
      await pumpFor(tester, const Duration(milliseconds: 700));
      clock.stop();
      final double seconds = playback.playhead.value;
      expect(
        seconds,
        inExclusiveRange(1.6, 2.5),
        reason: 'the playhead ran back to $seconds in ${clock.elapsed}',
      );
      final PreviewShown? stopped = await playback.pause();
      expect(stopped, isNotNull);
      expect(playback.playhead.value, closeTo(seconds, 0.05));
      expect(
        await drawn(tester),
        closeTo(stopped!.seconds, secondsTolerance),
        reason: 'the texture does not show the frame the pause stopped at',
      );
    },
  );

  testWidgets(
    'a play that names an end and no loop holds there: the playhead stands '
    'at the end and the texture draws it, as long after as right at it',
    (WidgetTester tester) async {
      await start();
      play();
      await mount(tester);
      await playback.play(until: 1);
      await pumpFor(tester, const Duration(milliseconds: 1600));
      expect(playback.playhead.value, 1);
      await pumpFor(tester, const Duration(milliseconds: 600));
      expect(
        playback.playhead.value,
        1,
        reason: 'a play past its end moved on',
      );
      expect(
        playback.isPlaying,
        isTrue,
        reason: 'holding at the end is no end',
      );
      expect(
        await drawn(tester),
        closeTo(1, secondsTolerance / 2),
        reason: 'the texture does not hold the frame of the end',
      );
    },
  );

  testWidgets(
    'a loop wraps at its end back to where it started, and draws its second '
    'time around from there',
    (WidgetTester tester) async {
      await start();
      play();
      await mount(tester);
      await playback.play(from: 0.5, until: 1.5, loop: true);
      final List<double> seen = await sampleFor(
        tester,
        const Duration(seconds: 4),
      );
      final List<double> wraps = wrapsIn(seen);
      expect(wraps, isNotEmpty, reason: 'saw no second round: $seen');
      for (final double wrap in wraps) {
        // The sample of a wrap is the first playhead read after it, so it may
        // stand a frame-gap past 0.5, the second the slowest device pumps in;
        // a loop that wrapped at the start, or anywhere else, stands outside.
        expect(
          wrap,
          inExclusiveRange(0.5 - 0.05, 0.5 + 0.4),
          reason: 'a round began at $wrap, not at the 0.5 it started from',
        );
      }
      expect(
        seen.reduce((double a, double b) => a > b ? a : b),
        lessThan(1.5 + 0.05),
        reason: 'a sample passed the end the loop wraps at',
      );
      final PreviewShown? stopped = await playback.pause();
      expect(stopped, isNotNull);
      expect(
        stopped!.seconds,
        lessThan(1.5),
        reason: 'the stop drew past the end',
      );
    },
  );

  testWidgets(
    'a loop that names no end wraps at the composition\'s own length, back to '
    'the time it started from',
    (WidgetTester tester) async {
      await start();
      play();
      await mount(tester);
      await playback.play(from: 3.2, loop: true);
      final List<double> seen = await sampleFor(
        tester,
        const Duration(milliseconds: 2500),
      );
      final List<double> wraps = wrapsIn(seen);
      expect(wraps, isNotEmpty, reason: 'the loop never wrapped: $seen');
      expect(
        wraps.first,
        inExclusiveRange(3.2 - 0.05, 3.2 + 0.4),
        reason:
            'the round began at ${wraps.first}, not at the 3.2 it started from',
      );
      expect(
        seen.reduce((double a, double b) => a > b ? a : b),
        lessThan(length + 0.05),
        reason: 'a sample passed the composition\'s own end',
      );
    },
  );

  testWidgets(
    'the playhead counts the wall, not the frames: it goes on at its rate '
    'while the screen burns forty milliseconds of the isolate in every one',
    (WidgetTester tester) async {
      await start();
      play();
      await tester.pumpWidget(
        Builder(
          builder: (BuildContext context) {
            final Stopwatch busy = Stopwatch()..start();
            while (busy.elapsed < const Duration(milliseconds: 40)) {}
            return Texture(
              textureId: preview.handle.textureId,
              filterQuality: FilterQuality.none,
            );
          },
        ),
      );
      await playback.play();
      final Stopwatch clock = Stopwatch()..start();
      await pumpFor(tester, const Duration(milliseconds: 800));
      clock.stop();
      expect(
        playback.playhead.value / (clock.elapsedMicroseconds / 1e6),
        inExclusiveRange(0.7, 1.35),
        reason:
            'the playhead covered ${playback.playhead.value} s in '
            '${clock.elapsed} under a burning build',
      );
    },
  );

  testWidgets(
    'a seek draws where it asked, and a scrub that follows one leaves the '
    'preview at the newest time, whatever the older one answered',
    (WidgetTester tester) async {
      await start();
      play();
      await mount(tester);
      await playback.seek(1);
      expect(playback.playhead.value, 1);
      expect(
        await drawn(tester),
        closeTo(1, secondsTolerance),
        reason: 'the texture does not show where the seek asked',
      );
      final Future<PreviewShown?> older = playback.seek(2);
      final PreviewShown? newest = await playback.seek(3.5);
      expect(playback.playhead.value, 3.5);
      await older;
      expect(
        playback.playhead.value,
        3.5,
        reason: 'the older ask moved it back',
      );
      // The engine draws the newest ask, whichever of the two answers names it.
      expect(newest == null || newest.seconds >= 2, isTrue);
      expect(
        await drawn(tester),
        closeTo(3.5, secondsTolerance),
        reason: 'the texture did not draw the newest ask',
      );
    },
  );

  testWidgets(
    'a composition that changes its frame rate under a play ends the play, '
    'and the playhead freezes where it stood',
    (WidgetTester tester) async {
      await start();
      play();
      await mount(tester);
      await playback.play();
      await pumpFor(tester, const Duration(milliseconds: 400));
      expect(playback.isPlaying, isTrue);
      await document.engine.comp.settings(comp: comp, frameRate: 24);
      final Stopwatch clock = Stopwatch()..start();
      while (playback.isPlaying && clock.elapsed < const Duration(seconds: 5)) {
        await tester.pump(perPump);
        await pumpEventQueue();
      }
      expect(
        playback.isPlaying,
        isFalse,
        reason: 'the play outlived the frame rate it started at',
      );
      final double frozen = playback.playhead.value;
      await pumpFor(tester, const Duration(milliseconds: 300));
      expect(
        playback.playhead.value,
        frozen,
        reason: 'a frozen playhead moved',
      );
    },
  );
}
