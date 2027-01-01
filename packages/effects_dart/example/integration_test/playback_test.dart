// The playback controller on a device, against a real engine: what the native pacer drew of a play,
// as it reports each frame and when it put it into the texture, held to the play's own clock at every
// speed, to an end and over a loop; the playhead held to the same clock; and the texture read back.
// Nothing in this file asks which platform it runs on.

import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:math' show max, min;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support.dart';

/// The size of every composition these tests play.
const int width = 320;
const int height = 180;

/// The length of every composition, in seconds. The opacity of its one solid is keyed from full at
/// the start to none at the end, and the engine interpolates between the two, so a pixel's alpha says
/// which second of the composition a texture shows.
const double length = 4;

/// How far from the second it shows a pixel may read: a few steps of alpha, for the engine's rounding
/// and the read back's.
const double readTolerance = 4 * length / 255;

/// How long a frame may be in drawing, the render and the write, on a machine that has other work: what
/// a test waits before it says that nothing more is drawn. How long one did take is held to nothing.
const Duration longestDraw = Duration(milliseconds: 700);

/// How long a test lets a play run: long enough that one at another speed than it was asked for is
/// further from its clock than [longestDraw] allows.
const Duration playing = Duration(milliseconds: 1800);

/// The length of a composition that is exported beside a play of it, in seconds: long enough for a play
/// to run, and to reach an end, while the export does. It shows what [length] says until then, and
/// nothing after.
const int exported = 90;

/// How many frames the movie of such an export holds.
final int exportedFrames = framesOf(exported);

/// How long each frame of the app is pumped for.
const Duration perPump = Duration(milliseconds: 16);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  late EffectsDocument document;
  late PreviewController preview;
  late PlaybackController playback;

  /// Every frame the preview reported, in order.
  late List<PreviewShown> reported;

  /// An engine in a folder of its own, its document, a preview of it with its texture on the screen,
  /// and a controller of the composition of the header, [length] or [seconds] long, named by its id
  /// or, when [named] is `false`, the active one. All end with the test.
  Future<void> start(
    WidgetTester tester, {
    bool named = true,
    int? seconds,
  }) async {
    scratch = Directory.systemTemp.createTempSync('playback-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    document = await made(
      EffectsDocument.start(folders: foldersIn('${scratch.path}/container')),
      'the started document',
      end: (held) => held.dispose(),
    );
    preview = await made(
      document.engine.startPreview(
        pixelSize: Size(width.toDouble(), height.toDouble()),
      ),
      'the started preview',
      end: (held) => held.dispose(),
    );
    final ItemReference comp = await makeSolidComposition(
      document.engine,
      seconds ?? length.toInt(),
      name: 'Playback',
      width: width,
      height: height,
    );
    for (final (double at, int opacity) in <(double, int)>[
      (0, 100),
      (length, 0),
    ]) {
      await answered(
        document.engine.set(
          path: 'transform/opacity',
          layer: const ItemReference.place(1),
          comp: comp,
          value: opacity,
          time: at,
        ),
        'the value set',
      );
    }
    playback = PlaybackController(
      document,
      preview,
      composition: named ? comp.toJson() as int : null,
    );
    addTearDown(playback.dispose);
    reported = <PreviewShown>[];
    preview.handle.shown.addListener(() {
      if (preview.handle.shown.value case final PreviewShown shown) {
        reported.add(shown);
      }
    });
    await mountFrame(
      tester,
      textureOnScreen(preview.handle.textureId),
      'the preview\'s texture laid out on the screen',
    );
  }

  /// The second of the composition the texture shows, read back from the screen.
  Future<double> shownInTexture(WidgetTester tester) async {
    final FrameData frame = await shownPixels(tester);
    final Pixel middle = pixelOf(frame, frame.width ~/ 2, frame.height ~/ 2);
    return length - middle.a * length / 255;
  }

  /// That the texture comes to show the frame at [seconds], which holds nothing from the end of the
  /// composition on, as its very last frame all but does.
  Future<void> expectInTexture(WidgetTester tester, double seconds) =>
      pumpUntil(
        tester,
        () async =>
            (await shownInTexture(tester) - min(seconds, length)).abs() <=
            readTolerance,
        'the texture shows the composition at $seconds s',
        every: perPump,
      );

  /// Whether [clock] shows [seconds], to the last bit, at a moment between [from] and [to].
  bool isOn(
    PreviewPlayback clock,
    double seconds, {
    required int from,
    required int to,
  }) {
    // No frame of a play here is up for less than 15 milliseconds.
    for (int at = to; at > from; at -= 2000) {
      if (clock.timeAt(at) == seconds) {
        return true;
      }
    }
    return clock.timeAt(from) == seconds;
  }

  /// That each of [frames] is one [clock] showed between the frame before it and its own moment, the
  /// two put into the texture in that order: the preview draws one frame at a time, and then the
  /// newest the clock has come to. So however long a machine takes over a frame, the first of a play
  /// among them, only the span it is looked for in is longer. A pacer that is told of a vsync late can
  /// have chosen a frame as much before the one that was being drawn landed, which [longestDraw]
  /// allows it; the first is chosen at the play's start and allowed nothing.
  void expectOnTheClock(PreviewPlayback clock, List<PreviewShown> frames) {
    expect(frames, isNot(isEmpty));
    int since = clock.startMicros;
    for (final PreviewShown frame in frames) {
      expect(
        isOn(clock, frame.seconds, from: since, to: frame.presentedMicros),
        isTrue,
        reason:
            '$frame is no frame of the clock from $since on, which shows '
            '${clock.timeAt(since)} s there and '
            '${clock.timeAt(frame.presentedMicros)} s where it was put into '
            'the texture: $clock',
      );
      since = max(
        clock.startMicros,
        frame.presentedMicros - longestDraw.inMicroseconds,
      );
    }
  }

  /// Pumps frames for [wall], and holds the playhead after each to the moment the frame began. A
  /// play that ended meanwhile, as one does when the app leaves the screen, leaves the playhead
  /// where it stood while its clock reads on, so a failure says whether the play still ran and
  /// what the preview's status was: an end tells itself apart from a playhead that lags.
  Future<void> runFor(
    WidgetTester tester,
    PreviewPlayback clock, [
    Duration wall = playing,
  ]) async {
    final int end = Timeline.now + wall.inMicroseconds;
    while (Timeline.now < end) {
      final int before = Timeline.now;
      await pumpFrame(
        tester,
        'a frame of the play, $perPump on',
        after: perPump,
      );
      final int after = Timeline.now;
      expect(
        isOn(clock, playback.playhead.value, from: before, to: after),
        isTrue,
        reason:
            'the playhead, ${playback.playhead.value} s, is not between '
            '${clock.timeAt(before)} and ${clock.timeAt(after)} s, with the '
            'play ${playback.isPlaying.value ? 'running' : 'ended'} and the '
            'preview ${preview.handle.status.value}',
      );
    }
  }

  /// The frames reported of the play of [clock], each once, and [last], which was drawn and may not
  /// have been.
  List<PreviewShown> framesOf(PreviewPlayback clock, PreviewShown last) =>
      <PreviewShown>{
        for (final PreviewShown shown in reported)
          if (identical(shown.source, clock.source)) shown,
        last,
      }.toList();

  /// Pauses, and holds what it answers to the playhead, to the texture and to the play of [clock],
  /// whose frames it answers.
  Future<List<PreviewShown>> pausing(
    WidgetTester tester,
    PreviewPlayback clock,
  ) async {
    final PreviewShown? last = await answered(
      playback.pause(),
      'the paused play',
    );
    final int paused = Timeline.now;
    expect(last?.source, same(clock.source));
    expect(playback.isPlaying.value, isFalse);
    expect(playback.playhead.value, last!.seconds);
    expect(
      paused - last.presentedMicros,
      lessThan(2 * longestDraw.inMicroseconds),
      reason: 'the preview had drawn until the pause',
    );
    await expectInTexture(tester, last.seconds);
    expect(playback.playhead.value, last.seconds);
    return framesOf(clock, last);
  }

  /// Runs [beside] while the engine of the preview exports the composition it plays, and answers when the
  /// export had ended, on the clock of the frames' own times. [beside] is handed whether the export runs
  /// still, and begins once it has told of itself.
  Future<int> exportingBeside(
    Future<void> Function(bool Function() exporting) beside,
  ) async {
    final Directory out = Directory('${scratch.path}/container/out')
      ..createSync();
    final EngineJob export = await answered(
      document.engine.export(
        comp: ItemReference.number(playback.composition!),
        output: '${out.path}/beside.mp4',
        format: RenderQueueAddFormat.h264,
      ),
      'the started export',
    );
    int? ended;
    await Future.wait(<Future<void>>[
      answered(
        export.result,
        'the ended export',
      ).whenComplete(() => ended = Timeline.now),
      answered(
        export.progress.first,
        'the first report of the export',
      ).then((_) => beside(() => ended == null)),
    ]);
    await expectEndedExport(
      out: out,
      name: 'beside.mp4',
      endedDone: true,
      movie: (
        engine: document.engine,
        width: width,
        height: height,
        frames: exportedFrames,
      ),
    );
    return ended!;
  }

  /// Everything the preview and the controller tell from now on of a play that ends or is refused a
  /// frame: nothing, while one goes on.
  List<String> toldOfAnEnd() {
    final List<String> told = <String>[];
    for (final (String what, ValueListenable<Object?> value)
        in <(String, ValueListenable<Object?>)>[
          ('playing', playback.isPlaying),
          ('the play', preview.handle.playback),
          ('the status', preview.handle.status),
        ]) {
      void hear() => told.add('$what: ${value.value}');
      value.addListener(hear);
      addTearDown(() => value.removeListener(hear));
    }
    return told;
  }

  for (final (String how, double from, double rate)
      in <(String, double, double)>[
        ('at its own speed', 0, 1),
        ('twice as fast', 0.5, 2),
        ('half as fast', 1, 0.5),
        ('backwards', 3.5, -1),
        ('backwards and twice as fast', 3.8, -2),
      ]) {
    boundedTestWidgets(
      'a play $how draws the frames of its clock, the playhead is on '
      'that clock, and a pause holds both where the preview stopped',
      (WidgetTester tester) async {
        await start(tester);
        final PreviewPlayback clock = await answered(
          playback.play(from: from, rate: rate),
          'the play started',
        );
        expect((clock.from, clock.rate, clock.until), (from, rate, null));
        expect(playback.isPlaying.value, isTrue);
        await runFor(tester, clock);
        final List<PreviewShown> frames = await pausing(tester, clock);
        expectOnTheClock(clock, frames);
        expect(frames.length, greaterThan(5));
        for (int at = 1; at < frames.length; at++) {
          expect(
            (frames[at].seconds - frames[at - 1].seconds) * rate,
            greaterThanOrEqualTo(0),
            reason: 'a frame was drawn out of its order: $frames',
          );
        }
      },
    );
  }

  for (final (String how, double from, double rate, double until)
      in <(String, double, double, double)>[
        ('at its own speed', 0.5, 1, 1.5),
        ('twice as fast', 0.5, 2, 2.5),
        ('half as fast', 1, 0.5, 1.5),
        ('backwards', 3, -1, 2),
      ]) {
    boundedTestWidgets(
      'a play $how that names an end ends there: the playhead and the '
      'texture stand at it, however long after',
      (WidgetTester tester) async {
        await start(tester);
        final PreviewPlayback clock = await answered(
          playback.play(from: from, rate: rate, until: until),
          'the play started',
        );
        await pumpUntil(
          tester,
          () => !playback.isPlaying.value,
          'the play has ended',
          every: perPump,
        );
        expect(playback.playhead.value, until);
        await pumpUntil(
          tester,
          () => preview.handle.shown.value?.seconds == until,
          'the frame at the end is drawn',
          every: perPump,
        );
        final PreviewShown last = preview.handle.shown.value!;
        await runFor(tester, clock, longestDraw);
        expect(playback.playhead.value, until);
        expect(await answered(preview.currentShown(), 'the shown frame'), last);
        await expectInTexture(tester, until);
        expectOnTheClock(clock, framesOf(clock, last));
        // What was played is stopped by the pause, which changes nothing else.
        expect(await answered(playback.pause(), 'the paused play'), last);
        expect(playback.playhead.value, until);
      },
    );
  }

  for (final (String how, double from, double rate, double? until)
      in <(String, double, double, double?)>[
        ('at its own speed', 0.5, 1, 1.5),
        ('twice as fast', 1, 2, 3),
        ('half as fast', 1, 0.5, 1.5),
        ('backwards', 3, -1, 2),
        ('that names no end, so at the composition\'s length', 3, 1, null),
      ]) {
    boundedTestWidgets(
      'a loop $how is drawn around, each time from where it started, '
      'on its clock',
      (WidgetTester tester) async {
        await start(tester);
        final PreviewPlayback clock = await answered(
          playback.play(from: from, rate: rate, until: until, loop: true),
          'the play started',
        );
        expect(clock.until, until ?? length);
        await runFor(tester, clock, const Duration(milliseconds: 2600));
        expect(playback.isPlaying.value, isTrue);
        final List<PreviewShown> frames = await pausing(tester, clock);
        expectOnTheClock(clock, frames);
        expect(
          <double>[
            for (int at = 1; at < frames.length; at++)
              if ((frames[at].seconds - frames[at - 1].seconds) * rate < 0)
                frames[at].seconds,
          ],
          isNot(isEmpty),
          reason: 'the pacer drew no second time around: $frames',
        );
        final Iterable<double> drawn = <double>[
          for (final PreviewShown frame in frames) frame.seconds,
        ];
        final double least = rate > 0 ? from : clock.until! + 1 / 30;
        final double most = rate > 0 ? clock.until! - 1 / 30 : from;
        expect(
          drawn,
          everyElement(inInclusiveRange(least - 1e-9, most + 1e-9)),
          reason: 'a frame past an end of the loop was drawn',
        );
      },
    );
  }

  boundedTestWidgets(
    'a play goes on beside an export of its composition by the same engine: '
    'nothing of it ends, and it draws on at its clock once the export has',
    (WidgetTester tester) async {
      await start(tester, seconds: exported);
      final PreviewPlayback clock = await answered(
        playback.play(until: length, loop: true),
        'the play started',
      );
      await runFor(tester, clock, const Duration(milliseconds: 400));
      final List<String> told = toldOfAnEnd();
      final int ended = await exportingBeside((bool Function() going) async {
        while (going()) {
          await runFor(tester, clock, const Duration(milliseconds: 100));
        }
      });
      await pumpUntil(
        tester,
        () => (preview.handle.shown.value?.presentedMicros ?? 0) > ended,
        'a frame of the play is drawn after the export',
        every: perPump,
      );
      await runFor(tester, clock, const Duration(milliseconds: 400));
      expect(told, isEmpty);
      expect(playback.isPlaying.value, isTrue);
      expect(preview.handle.playback.value, same(clock));
      expect(
        preview.handle.stats.value.replaced,
        greaterThan(0),
        reason: 'the frames chosen while the export ran are counted',
      );
      expectOnTheClock(clock, await pausing(tester, clock));
    },
  );

  boundedTestWidgets(
    'a play that reaches its end beside an export stands at it, and the '
    'texture shows that frame once the export has ended',
    (WidgetTester tester) async {
      await start(tester, seconds: exported);
      const double until = 0.5;
      final PreviewPlayback clock = await answered(
        playback.play(until: until),
        'the play started',
      );
      late final List<String> told;
      await exportingBeside((bool Function() going) async {
        await pumpUntil(
          tester,
          () => !playback.isPlaying.value,
          'the play has reached its end',
          every: perPump,
        );
        expect(going(), isTrue, reason: 'the export ended before the play');
        told = toldOfAnEnd();
      });
      await expectInTexture(tester, until);
      expect(preview.handle.shown.value?.seconds, until);
      expect(playback.playhead.value, until);
      expect(told, isEmpty);
      expect(preview.handle.playback.value, same(clock));
      expect(preview.handle.status.value.error, isNull);
    },
  );

  boundedTestWidgets(
    'a play asked of the preview while the engine exports starts once the '
    'export lets the engine draw again',
    (WidgetTester tester) async {
      await start(tester, seconds: exported);
      late final PreviewPlay asked;
      await exportingBeside((bool Function() going) async {
        asked = preview.play(
          compositionSource(ItemReference.number(playback.composition!)),
          from: 0,
          framesPerSecond: 30,
          until: length,
          loop: true,
        );
        expect(going(), isTrue, reason: 'the export ended before the play');
        await answered(asked, 'the play started');
      });
      final PreviewPlayback clock = await answered(asked, 'the play started');
      expect(preview.handle.playback.value, same(clock));
      await pumpFrame(tester, 'the play\'s frames', after: playing);
      expect(preview.handle.playback.value, same(clock));
      final PreviewShown? last = await answered(
        asked.stop(),
        'the stopped play',
      );
      expectOnTheClock(clock, framesOf(clock, last!));
    },
  );

  boundedTestWidgets(
    'a pause is answered while the engine exports, and of a bar dragged '
    'meanwhile the preview shows where it was left once the export has ended',
    (WidgetTester tester) async {
      await start(tester, seconds: exported);
      await answered(
        playback.play(until: length, loop: true),
        'the play started',
      );
      const double left = 3;
      late final Future<PreviewShown?> last;
      await exportingBeside((bool Function() going) async {
        final PreviewShown? paused = await answered(
          playback.pause(),
          'the paused play',
        );
        expect(going(), isTrue, reason: 'the pause waited for the export');
        expect(playback.playhead.value, paused!.seconds);
        final List<Future<PreviewShown?>> passed = <Future<PreviewShown?>>[
          playback.scrub(1),
          playback.scrub(2),
        ];
        last = playback.scrub(left);
        for (final Future<PreviewShown?> one in passed) {
          expect(await answered(one, 'a place the bar passed'), isNull);
        }
        expect(going(), isTrue, reason: 'a passed place waited for the export');
        expect(playback.playhead.value, left);
      });
      expect((await answered(last, 'the bar\'s last place'))?.seconds, left);
      await expectInTexture(tester, left);
      expect(reported.last.seconds, left);
      expect(preview.handle.status.value.error, isNull);
    },
  );

  boundedTestWidgets(
    'while the engine exports a preview is disposed of and another made, '
    'which draws once the export has ended',
    (WidgetTester tester) async {
      await start(tester, seconds: exported);
      await answered(playback.seek(1), 'the frame shown');
      final ItemReference comp = ItemReference.number(playback.composition!);
      late final PreviewController another;
      late final Future<PreviewShown?> asked;
      await exportingBeside((bool Function() going) async {
        await answered(preview.dispose(), 'the disposed preview');
        expect(going(), isTrue, reason: 'the dispose waited for the export');
        another = await made(
          document.engine.startPreview(
            pixelSize: Size(width.toDouble(), height.toDouble()),
          ),
          'the preview made during the export',
          end: (held) => held.dispose(),
        );
        expect(going(), isTrue, reason: 'the preview waited for the export');
        asked = another.showComp(comp: comp, seconds: 2);
      });
      expect((await answered(asked, 'its first frame'))?.seconds, 2);
      await mountFrame(
        tester,
        textureOnScreen(another.handle.textureId),
        'the new preview\'s texture laid out on the screen',
      );
      await expectInTexture(tester, 2);
      expect(another.handle.status.value.error, isNull);
    },
  );

  boundedTestWidgets(
    'a play goes on at its clock while the app works for forty '
    'milliseconds in every frame, and so does the playhead',
    (WidgetTester tester) async {
      await start(tester);
      int built = 0;
      await mountFrame(
        tester,
        ValueListenableBuilder<double>(
          valueListenable: playback.playhead,
          builder: (BuildContext context, double at, Widget? texture) {
            built++;
            final Stopwatch busy = Stopwatch()..start();
            while (busy.elapsed < const Duration(milliseconds: 40)) {}
            return texture!;
          },
          child: textureOnScreen(preview.handle.textureId),
        ),
        'the playhead\'s widget laid out on the screen',
      );
      final PreviewPlayback clock = await answered(
        playback.play(),
        'the play started',
      );
      final int before = built;
      await runFor(tester, clock);
      expect(
        built - before,
        greaterThan(8),
        reason: 'the work was not done in each frame',
      );
      expectOnTheClock(clock, await pausing(tester, clock));
    },
  );

  boundedTestWidgets(
    'a seek draws where it asked and ends a play, and of two that '
    'are under way together the newest is drawn last',
    (WidgetTester tester) async {
      await start(tester);
      final PreviewPlayback clock = await answered(
        playback.play(),
        'the play started',
      );
      await runFor(tester, clock, const Duration(milliseconds: 400));
      expect(
        (await answered(playback.seek(1), 'the sought frame'))?.seconds,
        1,
      );
      expect((playback.playhead.value, playback.isPlaying.value), (1, false));
      await expectInTexture(tester, 1);
      // Both scrubs are under way together, joined as they are made: a failure of either
      // reaches the await below, and each keeps its own words.
      final Future<List<PreviewShown?>> scrubbed = Future.wait(
        <Future<PreviewShown?>>[
          answered(
            playback.scrub(2),
            'the older scrub, from its ask to its end',
          ),
          answered(
            playback.scrub(3.5),
            'the newest scrub, from its ask to its end',
          ),
        ],
      );
      expect(playback.playhead.value, 3.5);
      final List<PreviewShown?> shown = await scrubbed;
      expect(shown[1]?.seconds, 3.5);
      expect(shown[0]?.seconds, anyOf(isNull, 2));
      expect(playback.playhead.value, 3.5);
      await expectInTexture(tester, 3.5);
      expect(preview.handle.shown.value?.seconds, 3.5);
    },
  );

  boundedTestWidgets(
    'a play called off before it is answered leaves the preview to '
    'the call that was made after it',
    (WidgetTester tester) async {
      await start(tester);
      // The play and the seek that calls it off are joined as they are made: a failure of
      // either reaches this await.
      await Future.wait(<Future<Object?>>[
        expectLater(
          answered(
            playback.play(),
            'the play that is called off before it is answered',
          ),
          throwsA(isA<CancelledException>()),
        ),
        answered(
          playback.seek(2),
          'the sought frame',
        ).then((PreviewShown? sought) => expect(sought?.seconds, 2)),
      ]);
      reported.clear();
      await pumpFrame(
        tester,
        'the frames after the stop, in which nothing is reported',
        after: longestDraw,
      );
      // A stop ends whatever plays and answers the frame last drawn, which is the seek's.
      expect(
        (await answered(preview.stop(), 'the stopped preview'))?.seconds,
        2,
      );
      expect(reported, isEmpty);
      expect((playback.playhead.value, playback.isPlaying.value), (2, false));
      await expectInTexture(tester, 2);
    },
  );

  boundedTestWidgets(
    'a play of the active composition is of that one to its end, '
    'whichever is active meanwhile',
    (WidgetTester tester) async {
      await start(tester, named: false);
      final PreviewPlayback clock = await answered(
        playback.play(),
        'the play started',
      );
      // The new one is the active one, and holds nothing: a picture of it is transparent, as the
      // composition is at its very end.
      await answered(
        document.engine.comp.new_(
          name: 'Active',
          width: width,
          height: height,
          frameRate: 30,
          duration: 4,
        ),
        'the made composition',
      );
      await answered(document.refresh(), 'the refreshed document');
      await runFor(tester, clock, const Duration(milliseconds: 600));
      expect(playback.isPlaying.value, isTrue);
      final List<PreviewShown> frames = await pausing(tester, clock);
      expect(frames.last.seconds, lessThan(length - 1));
      await answered(playback.seek(frames.last.seconds), 'the sought frame');
      await expectInTexture(tester, length);
    },
  );

  boundedTestWidgets(
    'a composition that changes its frame rate, and one that is '
    'deleted, end a play, and the playhead stays',
    (WidgetTester tester) async {
      await start(tester);
      final int comp = playback.composition!;
      for (final (String what, Future<Object?> Function() change)
          in <(String, Future<Object?> Function())>[
            (
              'the frame rate changed',
              () => answered(
                document.engine.comp.settings(
                  comp: ItemReference.number(comp),
                  frameRate: 24,
                ),
                'the frame rate, changed',
              ),
            ),
            (
              'the composition is deleted',
              () => answered(
                document.engine.project.delete(
                  items: <ItemReference>[ItemReference.number(comp)],
                ),
                'the composition, deleted',
              ),
            ),
          ]) {
        final PreviewPlayback clock = await answered(
          playback.play(),
          'the play started',
        );
        await runFor(tester, clock, const Duration(milliseconds: 400));
        expect(playback.isPlaying.value, isTrue, reason: 'before $what');
        await answered(change(), 'the change: $what');
        await pumpUntil(
          tester,
          () => !playback.isPlaying.value,
          what,
          every: perPump,
        );
        final double stood = playback.playhead.value;
        await pumpFrame(
          tester,
          'the frames after the playhead stood, in which it does not move',
          after: longestDraw,
        );
        expect(playback.playhead.value, stood);
      }
      await expectLater(
        answered(playback.play(), 'a play after the composition is gone'),
        throwsA(isA<CommandFailedException>()),
      );
      await expectLater(
        answered(playback.seek(1), 'a seek after the composition is gone'),
        throwsA(isA<NotFoundException>()),
      );
    },
  );
}
