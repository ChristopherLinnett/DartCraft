// The playback controller over the core's stand-in host: a real preview the host scripts, a
// document read from the recordings, frames a test begins by hand and a clock it turns by hand —
// and on those, every rule of the class: where the playhead comes from, where a play ends, and how
// calls order themselves against each other.

import 'dart:ui' show Size;

import 'package:dart_craft/testing.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/core_transport.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/manual_frames.dart';
import '../support/recorded_engine.dart';
import '../support/reply_changes.dart';

const String stateLine = 'facts.fields.0.get_state';
const String projectLine = 'facts.fields.1.get_project';
const String compLine = 'facts.fields.2.get_comp';
const String jobsLine = 'facts.job_list.0.exec-jobs.list';

/// The microsecond the scripted play starts at: not 0, so a playhead reading any other clock
/// shows it at once.
const int startMicros = 1000;

void main() {
  late Rig rig;

  setUp(() async {
    rig = Rig();
    await rig.start();
  });

  tearDown(() => rig.tearDown());

  /// Reads the document again, as a call that changed it would have: the slices a play holds are
  /// read, and their listeners told.
  Future<void> readAgain() async {
    await rig.document.refresh();
    await pumpEventQueue();
  }

  group('the playhead', () {
    test(
      'a play moves it by the play\'s own clock, on the controller\'s frames',
      () async {
        final c = rig.controller();
        expect(c.playhead.value, 0.0);
        rig.now = startMicros;
        final playback = await c.play();
        expect(playback.startMicros, startMicros);
        expect(c.isPlaying, isTrue);
        expect(rig.frames.isAsked, isTrue);
        expect(c.playhead.value, 0.0);
        rig.now = startMicros + 1000000;
        rig.frames.frame();
        expect(c.playhead.value, 1.0);
        rig.now = startMicros + 2500000;
        rig.frames.frame();
        expect(c.playhead.value, 2.5);
        // One pacer, never a second: each frame took one ask and left exactly one ask standing.
        expect(rig.frames.asks, 3);
        expect(rig.frames.asked.length, 1);
      },
    );

    test('a frame reported late moves nothing', () async {
      final c = rig.controller();
      rig.now = startMicros;
      await c.play();
      await rig.host.reportPreview(
        const PreviewReport(
          preview: 1,
          shown: (seconds: 7.5, presentedMicros: 9, token: null),
        ),
      );
      rig.now = startMicros + 2000000;
      rig.frames.frame();
      expect(c.playhead.value, 2.0);
    });

    test('a pause holds it where the preview last drew', () async {
      final c = rig.controller();
      rig.now = startMicros;
      await c.play();
      rig.now = startMicros + 3000000;
      rig.frames.frame();
      rig.stoppedAt = 2.25;
      final shown = await c.pause();
      expect(shown!.seconds, 2.25);
      expect(c.playhead.value, 2.25);
      expect(c.isPlaying, isFalse);
      expect(rig.frames.isAsked, isFalse);
      rig.now = startMicros + 8000000;
      rig.frames.frame();
      expect(c.playhead.value, 2.25);
    });

    test(
      'a seek sets it at once, and a scrub previews only the newest',
      () async {
        final c = rig.controller();
        rig.now = startMicros;
        await c.play();
        await c.seek(1.0);
        expect(c.playhead.value, 1.0);
        expect(c.isPlaying, isFalse);
        final behind = c.scrub(3.0);
        final newest = c.scrub(4.0);
        // Whether a replaced ask is answered or dropped is the preview's, not the controller's; the
        // drag's own story is that every ask crossed and the playhead ended at the newest.
        expect(await behind, anyOf(isNull, isA<PreviewShown>()));
        expect((await newest)!.seconds, 4.0);
        expect(c.playhead.value, 4.0);
        rig.now += 5000000;
        rig.frames.frame();
        expect(c.playhead.value, 4.0);
        expect(rig.shows.map((show) => show.seconds), <double>[1.0, 3.0, 4.0]);
      },
    );
  });

  group('where a play ends', () {
    test('it holds at until, and wraps there when it loops', () async {
      final c = rig.controller();
      rig.now = startMicros;
      await c.play(until: 2.0);
      rig.now = startMicros + 5000000;
      rig.frames.frame();
      expect(c.playhead.value, 2.0);
      final looping = await c.play(rate: 2, until: 2.0, loop: true);
      expect(looping.loop, isTrue);
      rig.now = startMicros + 1500000;
      rig.frames.frame();
      expect(c.playhead.value, 1.0);
    });

    test('a loop naming no end gets the composition\'s own figures', () async {
      final c = rig.controller();
      rig.now = startMicros;
      await c.play(loop: true);
      expect(rig.plays.single.until, 10.0);
      expect(rig.plays.single.loop, isTrue);
      expect(rig.plays.single.framesPerSecond, 30.0);
    });

    test(
      'the status leaving ready ends it, and the playhead freezes',
      () async {
        final c = rig.controller();
        rig.now = startMicros;
        await c.play();
        rig.now = startMicros + 1000000;
        rig.frames.frame();
        await rig.host.reportPreview(
          const PreviewReport(
            preview: 1,
            status: PreviewStatus(PreviewState.lost),
          ),
        );
        expect(c.isPlaying, isFalse);
        expect(rig.stops, 1);
        expect(rig.frames.isAsked, isFalse);
        rig.now += 1000000;
        rig.frames.frame();
        expect(c.playhead.value, 1.0);
      },
    );

    test(
      'an error at ready ends it too, as surely as a refused frame',
      () async {
        final c = rig.controller();
        rig.now = startMicros;
        await c.play();
        await rig.host.reportPreview(
          PreviewReport(
            preview: 1,
            status: PreviewStatus(
              PreviewState.ready,
              error: CommandFailedException(
                'preview.show',
                'comp gone',
                message: 'no comp',
              ),
            ),
          ),
        );
        expect(c.isPlaying, isFalse);
        expect(rig.stops, 1);
      },
    );

    test('the composition changing its frame rate ends it', () async {
      final c = rig.controller();
      rig.now = startMicros;
      await c.play();
      rig.engine.composition(
        withField(recorded(compLine), <Object>['frameRate'], 24.0),
      );
      await readAgain();
      expect(c.isPlaying, isFalse);
      expect(rig.stops, 1);
      rig.now += 1000000;
      rig.frames.frame();
      expect(c.playhead.value, 0.0);
    });

    test('the composition closing ends it', () async {
      final c = rig.controller();
      rig.now = startMicros;
      await c.play();
      final Object? items = jsonOf(recorded(projectLine))['items'];
      rig.engine.project(
        withField(
          recorded(projectLine),
          <Object>['items'],
          <Object?>[
            for (final Object? item in items! as List<Object?>)
              if ((item! as Map<String, Object?>)['id'] != 1) item,
          ],
        ),
      );
      await readAgain();
      expect(c.isPlaying, isFalse);
      expect(rig.stops, 1);
    });

    test('the active composition moving ends a play that named none', () async {
      final c = rig.controller();
      rig.now = startMicros;
      await c.play();
      rig.engine.state(
        withField(recorded(stateLine), <Object>['state', 'active_comp'], 177),
      );
      await readAgain();
      expect(c.isPlaying, isFalse);
      expect(rig.stops, 1);
    });

    test('a change of the size leaves the play be', () async {
      final c = rig.controller();
      rig.now = startMicros;
      await c.play();
      rig.engine.composition(
        withField(recorded(compLine), <Object>['width'], 1280),
      );
      await readAgain();
      expect(c.isPlaying, isTrue);
      rig.now = startMicros + 1000000;
      rig.frames.frame();
      expect(c.playhead.value, 1.0);
    });
  });

  group('how calls order themselves', () {
    test('a play called off before it starts never crosses', () async {
      final c = rig.controller();
      await c.seek(
        0.5,
      ); // a show first, so a stop has a drawn frame under a known token.
      rig.stoppedAt = 2.25;
      final playing = c.play();
      final paused = c.pause();
      await expectLater(playing, throwsA(isA<CancelledException>()));
      expect(await paused, isNotNull);
      expect(rig.plays, isEmpty);
      expect(rig.stops, 1);
      expect(c.playhead.value, 2.25);
      expect(c.isPlaying, isFalse);
    });

    test(
      'a play that started under an older call answers, but yields the state',
      () async {
        var first = true;
        rig.host.onPreviewPlay((play) async {
          rig.plays.add(play);
          if (first) {
            first = false;
            await Future<void>.delayed(const Duration(milliseconds: 30));
          }
          return (startMicros: startMicros);
        });
        final c = rig.controller();
        rig.now = startMicros;
        rig.stoppedAt = 2.25;
        final slow = c.play();
        await pumpEventQueue();
        final paused = c.pause();
        final answers = await Future.wait<Object?>(<Future<Object?>>[
          slow,
          paused,
        ]);
        expect((answers.first as PreviewPlayback).startMicros, startMicros);
        expect(c.isPlaying, isFalse);
        expect(c.playhead.value, 2.25);
        rig.now = startMicros + 9000000;
        rig.frames.frame();
        expect(c.playhead.value, 2.25);
        expect(rig.stops, 1);
      },
    );

    test(
      'a new play replaces the one in flight, pacing and following its own',
      () async {
        final c = rig.controller();
        rig.now = startMicros;
        await c.play(rate: 1);
        await c.play(rate: 2);
        expect(rig.plays.length, 2);
        expect(
          rig.stops,
          0,
        ); // a play replaces the other on the engine, unasked.
        expect(
          rig.frames.asks,
          2,
        ); // one pacer, taken over — not a second beside it.
        expect(
          rig.frames.asked.length,
          1,
        ); // the older play's ask was given up, not left to leak.
        rig.now = startMicros + 1000000;
        rig.frames.frame();
        expect(
          c.playhead.value,
          2.0,
        ); // the newer play's clock, not the older's.
      },
    );

    test(
      'a composition named, and one placed, play by the list\'s answer',
      () async {
        rig.engine.composition(
          withField(asComposition(recorded(compLine), 177), <Object>[
            'frameRate',
          ], 60.0),
        );
        final named = rig.controller(comp: ItemReference.name('C1'));
        rig.now = startMicros;
        await named.play();
        expect(rig.plays.single.framesPerSecond, 60.0);
        expect(rig.plays.single.source, '{"comp":"C1"}');
        final placed = rig.controller(comp: ItemReference.index(2));
        await placed.play();
        expect(
          rig.plays.last.framesPerSecond,
          60.0,
        ); // C1 stands second among compositions.
      },
    );

    test('a composition that is not there is the engine\'s not found, and starts nothing', () async {
      final c = rig.controller(comp: ItemReference.id(999));
      await expectLater(c.play(), throwsA(isA<NotFoundException>()));
      expect(rig.plays, isEmpty);
    });

    test('a seek that is no time is refused with nothing sent', () async {
      final c = rig.controller();
      await expectLater(
        c.seek(double.nan),
        throwsA(isA<InvalidParamsException>()),
      );
      expect(rig.shows, isEmpty);
    });

    test(
      'a dispose ends the play at once, and every later call is refused',
      () async {
        final c = rig.controller();
        rig.now = startMicros;
        await c.play();
        rig.now = startMicros + 1000000;
        rig.frames.frame();
        c.dispose();
        expect(rig.stops, 1);
        expect(rig.frames.isAsked, isFalse);
        expect(c.playhead.value, 1.0);
        await expectLater(c.play(), throwsA(isA<InvalidParamsException>()));
        await expectLater(c.pause(), throwsA(isA<InvalidParamsException>()));
        await expectLater(c.seek(1), throwsA(isA<InvalidParamsException>()));
        rig.now += 1000000;
        rig.frames.frame();
        expect(c.playhead.value, 1.0);
      },
    );
  });
}

/// Everything one test stands on: a host that scripts a real preview and answers the document's
/// rounds from the recordings, frames begun by hand, and a clock the test turns by hand.
final class Rig {
  final StandInHost host = StandInHost();
  final RecordedEngine engine = RecordedEngine();
  final ManualFrames frames = ManualFrames();

  /// The microsecond the fake clock stands at.
  int now = 0;

  /// What the scripted stop answers as the last frame drawn.
  double stoppedAt = 0.0;

  final List<PreviewPlayCall> plays = <PreviewPlayCall>[];
  final List<PreviewShowCall> shows = <PreviewShowCall>[];
  int stops = 0;

  late final EffectsDocument document;
  late final PreviewController preview;

  Future<void> start() async {
    final TestWidgetsFlutterBinding binding =
        TestWidgetsFlutterBinding.ensureInitialized();
    final SetMockMessageHandler setMock =
        binding.defaultBinaryMessenger.setMockMessageHandler;
    engine
      ..jobs(recorded(jobsLine))
      ..state(recorded(stateLine))
      ..history(recorded('facts.fields.3.history'))
      ..project(recorded(projectLine))
      ..composition(recorded(compLine));
    host
      ..install(setMock)
      ..onStart((_) => 7)
      ..onMcp((call) => engine.answer(call.line))
      ..onPreviewCreate(
        (create) => (
          textureId: 41,
          feed: PreviewFeed.frame,
          width: create.width,
          height: create.height,
        ),
      )
      ..onPreviewShow((show) {
        shows.add(show);
        return (seconds: show.seconds, presentedMicros: now + 1);
      })
      ..onPreviewPlay((play) {
        plays.add(play);
        return (startMicros: startMicros);
      })
      ..onPreviewStop((_) {
        stops++;
        return (seconds: stoppedAt, presentedMicros: now + 1);
      })
      ..onPreviewEnd((_) {});
    final CraftEngine craft = await CraftEngine.start('effects');
    document = EffectsDocument(CoreTransport(craft));
    preview = await PreviewController.create(
      craft,
      pixelSize: const Size(640, 480),
    );
  }

  void tearDown() {
    preview.dispose();
    document.dispose();
    host.uninstall();
  }

  /// A controller over the rig's document and preview, on the rig's frames and clock.
  PlaybackController controller({ItemReference? comp}) => PlaybackController(
    document,
    preview,
    comp: comp,
    frames: frames,
    micros: () => now,
  );
}
