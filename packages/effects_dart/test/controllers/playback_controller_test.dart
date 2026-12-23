// The playback controller over the core's stand-in host: a preview the host stands in for, a document
// read from the recordings, frames a test begins by hand and a clock it sets, so that whatever a call
// is answered, or the preview tells, can come at any moment.

import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:ui' show Size;

import 'package:dart_craft/testing.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/core_transport.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MessageHandler;
import 'package:flutter_test/flutter_test.dart';

import '../support/manual_frames.dart';
import '../support/recorded_engine.dart';
import '../support/reply_changes.dart';

/// The composition that is active as the rig starts, and another, which the project lists too.
const int active = 1;
const int another = 177;

/// What the preview refused a play's frame with.
const PreviewStatus refused = PreviewStatus(
  PreviewState.ready,
  error: NotFoundException('1', message: 'not found: no composition 1'),
);

/// What a controller is doing as it is asked for something else.
enum Doing {
  nothing('nothing plays'),
  reading('a play\'s figures are being read'),
  starting('a play\'s start is on its way'),
  running('a play runs'),
  standing('a play stands at its end'),
  pausing('a pause\'s answer is on its way');

  const Doing(this.words);

  final String words;
}

/// How far a play has got as something ends it.
enum Moment {
  pending('its start is pending'),
  answered('its start is answered and not read yet'),
  playing('it plays'),
  over('it is over by a refusal, and its end is not told yet');

  const Moment(this.words);

  final String words;
}

/// What the preview was asked, and where the controller stands, once everything on its way was answered.
typedef Outcome = ({List<String> asked, double playhead, bool isPlaying});

void main() {
  late Rig rig;
  late PlaybackController c;

  setUp(() async {
    rig = Rig();
    await rig.start();
    c = rig.controller();
  });

  tearDown(() => rig.end());

  /// Plays from [from] and lets the clock run for [seconds].
  Future<void> playFor(double seconds, {double from = 0}) async {
    await c.play(from: from);
    rig.runFor(seconds);
  }

  group('the playhead', () {
    test('is the play\'s own clock, read on the controller\'s frames and at '
        'no other time', () async {
      expect(c.playhead.value, 0);
      expect(c.isPlaying.value, isFalse);
      expect(rig.frames.asks, 0);
      final PreviewPlayback playback = await c.play(from: 2, rate: 0.5);
      expect(playback.startMicros, Rig.startMicros);
      expect((c.playhead.value, c.isPlaying.value), (2, true));
      rig.now = Rig.startMicros + 1000000;
      await pumpEventQueue();
      expect(c.playhead.value, 2);
      final List<double> told = <double>[];
      c.playhead.addListener(() => told.add(c.playhead.value));
      rig.frames.frame();
      expect(c.playhead.value, 2.5);
      rig.now += 10000;
      rig.frames.frame();
      rig.now += 2000000;
      rig.frames.frame();
      // Ten milliseconds are no frame of the composition, so nobody was told of one.
      expect(told, <double>[2.5, 3.5]);
      // Each frame asks for one more.
      expect(rig.frames.asks, 4);
      expect(rig.frames.asked, hasLength(1));
    });

    test(
      'is read at Dart\'s own timeline when the controller is given no other '
      'clock',
      () async {
        final PlaybackController own = PlaybackController(
          rig.document,
          rig.preview,
          frames: rig.frames,
        );
        addTearDown(own.dispose);
        rig.host.onPreviewPlay((_) => (startMicros: Timeline.now - 3000000));
        final PreviewPlayback clock = await own.play();
        expect(
          own.playhead.value,
          inInclusiveRange(3, clock.timeAt(Timeline.now)),
        );
      },
    );

    test('moves with no message to the preview or the engine', () async {
      await playFor(1);
      await pumpEventQueue();
      final int lines = rig.host.mcpLines.length;
      rig.asked.clear();
      for (int frame = 0; frame < 60; frame++) {
        rig.runFor(1 / 60);
      }
      await pumpEventQueue();
      expect(c.playhead.value, closeTo(2, 1 / 30));
      expect(rig.asked, isEmpty);
      expect(rig.host.mcpLines, hasLength(lines));
    });

    test('is never moved by the frames the preview reports, however many and '
        'however late, while a play runs and after it', () async {
      final List<double> told = <double>[];
      await playFor(4);
      c.playhead.addListener(() => told.add(c.playhead.value));
      for (final double late in <double>[0, 0.5, 1, 9]) {
        await rig.drew(late);
      }
      expect(c.playhead.value, 4);
      expect(told, isEmpty);
      rig.runFor(1);
      expect(told, <double>[5]);
      await c.pause();
      expect(told, <double>[5, 9]);
      await rig.drew(7);
      expect(c.playhead.value, 9);
      expect(told, <double>[5, 9]);
    });

    test('is at the frame a pause answers, and stays there', () async {
      await playFor(3);
      await rig.drew(2.9);
      final PreviewShown? shown = await c.pause();
      expect(shown?.seconds, 2.9);
      expect((c.playhead.value, c.isPlaying.value), (2.9, false));
      expect(rig.frames.isAsked, isFalse);
      rig.runFor(5);
      expect(c.playhead.value, 2.9);
    });

    test('is where a seek asks at once, before it is drawn', () async {
      rig.drawing = Completer<void>();
      final Future<PreviewShown?> seeking = c.seek(2.5);
      expect(c.playhead.value, 2.5);
      rig.drawing!.complete();
      expect((await seeking)?.seconds, 2.5);
      expect(c.playhead.value, 2.5);
    });

    test('of a scrub is at its newest position, which is the one the preview '
        'draws', () async {
      await playFor(1);
      rig.drawing = Completer<void>();
      final List<Future<PreviewShown?>> scrubs = <Future<PreviewShown?>>[
        for (final double at in <double>[1, 2, 3, 4]) c.scrub(at),
      ];
      expect((c.playhead.value, c.isPlaying.value), (4, false));
      rig.drawing!.complete();
      expect(
        <double?>[
          for (final PreviewShown? shown in await Future.wait(scrubs))
            shown?.seconds,
        ],
        <double?>[1, null, null, 4],
      );
      // Every one of them crossed, the play was stopped once, and only the first, which was being
      // drawn, and the newest were drawn.
      expect(
        <double>[
          for (final PreviewShowCall show in rig.host.previewShows)
            show.seconds,
        ],
        <double>[1, 2, 3, 4],
      );
      expect(rig.asked, <String>['play 0.0', 'stop', 'show 1.0', 'show 4.0']);
      expect(c.playhead.value, 4);
      expect(rig.preview.handle.shown.value?.seconds, 4);
    });
  });

  group('a play ends', () {
    /// That the play has ended with the playhead at [seconds], and that nothing moves it any more.
    Future<void> expectEnded(double seconds) async {
      await pumpEventQueue();
      expect((c.playhead.value, c.isPlaying.value), (seconds, false));
      expect(rig.frames.isAsked, isFalse);
      rig.runFor(5);
      expect(c.playhead.value, seconds);
    }

    test('at its end, where the playhead stands and the preview is left to '
        'show the frame there', () async {
      final List<bool> told = <bool>[];
      c.isPlaying.addListener(() => told.add(c.isPlaying.value));
      await c.play(from: 1, until: 2);
      rig.runFor(0.5);
      expect((c.playhead.value, c.isPlaying.value), (1.5, true));
      rig.runFor(5);
      await expectEnded(2);
      expect(told, <bool>[true, false]);
      expect(rig.asked, <String>['play 1.0']);
    });

    test('at its end backwards, at 0 when it names none, and where it begins '
        'at a rate of 0', () async {
      await c.play(from: 3, rate: -1, until: 2);
      rig.runFor(0.5);
      expect((c.playhead.value, c.isPlaying.value), (2.5, true));
      rig.runFor(5);
      await expectEnded(2);
      await c.play(from: 3, rate: -1);
      rig.runFor(2.5);
      expect((c.playhead.value, c.isPlaying.value), (0.5, true));
      rig.runFor(5);
      await expectEnded(0);
      await c.play(from: 3, rate: 0);
      await expectEnded(3);
    });

    test('nowhere by itself when it loops or names no end', () async {
      await c.play(from: 1, rate: 2, until: 3, loop: true);
      rig.runFor(1);
      expect((c.playhead.value, c.isPlaying.value), (1, true));
      rig.runFor(0.5);
      expect((c.playhead.value, c.isPlaying.value), (2, true));
      for (int frame = 0; frame < 60; frame++) {
        rig.runFor(1 / 60);
        expect(c.isPlaying.value, isTrue, reason: 'at ${c.playhead.value}');
      }
      await playFor(60);
      expect((c.playhead.value, c.isPlaying.value), (60, true));
    });

    for (final PreviewStatus status in <PreviewStatus>[
      const PreviewStatus(PreviewState.lost),
      const PreviewStatus(
        PreviewState.lost,
        error: GpuException('no device', message: 'gpu: no device'),
      ),
      const PreviewStatus(PreviewState.unavailable),
      // A play that showed none of its frames leaves its preview starting.
      PreviewStatus(PreviewState.starting, error: refused.error),
      refused,
    ]) {
      test('when the preview\'s status is $status, and is not taken up again '
          'when it is ready', () async {
        await rig.reports(const PreviewStatus(PreviewState.ready));
        await playFor(1);
        await rig.reports(status);
        expect((c.playhead.value, c.isPlaying.value), (1, false));
        // The preview ended it, so nothing is left to be stopped.
        expect(rig.asked, <String>['play 0.0']);
        await rig.reports(const PreviewStatus(PreviewState.ready));
        await expectEnded(1);
        await c.play(from: 4);
        rig.runFor(1);
        expect((c.playhead.value, c.isPlaying.value), (5, true));
      });
    }

    test('when a preview is lost and made ready again before one send, the '
        'playhead standing where it ended', () async {
      await playFor(1);
      // What one send carries home from a surface taken and given back while the main
      // thread was busy to send: the lost first, and the ready after it, both heard.
      await rig.reports(const PreviewStatus(PreviewState.lost));
      await rig.reports(const PreviewStatus(PreviewState.ready));
      expect(rig.asked, <String>['play 0.0']);
      // The play stood where the surface went: the return to ready does not take it
      // up again, and running the clock on moves nothing.
      rig.runFor(3);
      await pumpEventQueue();
      expect((c.playhead.value, c.isPlaying.value), (1, false));
    });

    test('when its preview is disposed of', () async {
      await playFor(1);
      await rig.preview.dispose();
      await expectEnded(1);
    });

    test('never by a status that ends no play', () async {
      await playFor(1);
      await rig.reports(const PreviewStatus(PreviewState.ready));
      await rig.reports(const PreviewStatus(PreviewState.starting));
      rig.runFor(1);
      expect((c.playhead.value, c.isPlaying.value), (2, true));
    });

    test('never by the refusal of another request, after which the preview '
        'plays on, lost by it or not', () async {
      await playFor(1);
      for (final PreviewState state in <PreviewState>[
        PreviewState.ready,
        PreviewState.lost,
      ]) {
        await rig.reports(
          PreviewStatus(state, error: refused.error),
          endsPlay: false,
        );
        expect(rig.preview.handle.status.value.state, state);
        rig.runFor(1);
        expect(c.isPlaying.value, isTrue, reason: '$state');
      }
      expect(c.playhead.value, 3);
      expect(rig.asked, <String>['play 0.0']);
    });

    // A status is told only as it changes, and says nothing of which play it is about.
    for (final (String what, PreviewStatus status) in <(String, PreviewStatus)>[
      ('refusal', refused),
      (
        'loss',
        const PreviewStatus(
          PreviewState.lost,
          error: GpuException('gone', message: 'gpu: gone'),
        ),
      ),
      ('trip off the screen', const PreviewStatus(PreviewState.lost)),
    ]) {
      test('by the same $what as the play before it, which the preview\'s '
          'status does not tell again', () async {
        await playFor(1);
        await rig.reports(status);
        final List<PreviewStatus> told = <PreviewStatus>[];
        void hears() => told.add(rig.preview.handle.status.value);
        rig.preview.handle.status.addListener(hears);
        await c.play(from: 4);
        rig.runFor(1);
        expect((c.playhead.value, c.isPlaying.value), (5, true));
        await rig.reports(status);
        await expectEnded(5);
        expect(told, isEmpty);
      });
    }

    test('that ended on the preview before its start was answered, whichever '
        'of the two is told first', () async {
      rig.starting = Completer<void>();
      final Future<PreviewPlayback> playing = c.play(from: 2);
      await pumpEventQueue();
      // The start is given, and on its way as the next frame is refused.
      rig.crossing = Completer<void>();
      rig.starting!.complete();
      await pumpEventQueue();
      await rig.reports(
        PreviewStatus(PreviewState.starting, error: refused.error),
      );
      expect(rig.preview.handle.status.value.error, isNotNull);
      rig.crossing!.complete();
      rig.crossing = null;
      expect((await playing).from, 2);
      await expectEnded(2);
      // The one after it is its own, and the refusal that stands is not of it.
      await c.play(from: 6);
      rig.runFor(1);
      expect((c.playhead.value, c.isPlaying.value), (7, true));
    });

    test('that is over as soon as it is told to have begun, by a listener that '
        'disposes of the preview', () async {
      rig.preview.handle.playback.addListener(
        () => unawaited(rig.preview.dispose()),
      );
      expect((await c.play(from: 2)).from, 2);
      await expectEnded(0);
      expect(rig.asked, <String>['play 2.0']);
    });

    test('by a play the app starts on the same preview before the start of the '
        'one here is read', () async {
      rig.starting = Completer<void>();
      final Future<PreviewPlayback> playing = c.play(from: 2);
      await pumpEventQueue();
      rig.crossing = Completer<void>();
      rig.starting!.complete();
      await pumpEventQueue();
      final Future<PreviewPlayback> apps = rig.appPlays();
      await pumpEventQueue();
      rig.crossing!.complete();
      rig.crossing = null;
      await playing;
      await expectEnded(2);
      expect(rig.preview.handle.playback.value, same(await apps));
      expect(rig.asked, <String>['play 2.0', 'play 0.0']);
    });

    test('by a play the app starts on the same preview, which is left to '
        'play', () async {
      await playFor(1);
      final PreviewPlayback apps = await rig.appPlays();
      await expectEnded(1);
      expect(rig.preview.handle.playback.value, same(apps));
      expect(rig.asked, <String>['play 0.0', 'play 0.0']);
    });

    test('by a play the app starts on the same preview as the one here is '
        'started, which is refused, and the app\'s is left to play', () async {
      rig.starting = Completer<void>();
      final Future<Object?> playing = outcomeOf(c.play(from: 2));
      await pumpEventQueue();
      final Future<PreviewPlayback> apps = rig.appPlays();
      expect(
        await playing,
        isA<InternalErrorException>().having(
          (InternalErrorException why) => why.message,
          'message',
          startsWith('preview-play-ended'),
        ),
      );
      rig.starting!.complete();
      await expectEnded(0);
      expect(rig.preview.handle.playback.value, same(await apps));
    });

    for (final bool isRead in <bool>[true, false]) {
      test(
        'by a play of the app\'s that has started by the time its own start '
        'is read, ${isRead ? 'before anyone is told that it began' : 'and '
                  'whoever is told of it first and pauses leaves the app\'s'}',
        () async {
          final List<Object> told = <Object>[];
          c.playhead.addListener(() {
            told.add(c.playhead.value);
            unawaited(c.pause());
          });
          c.isPlaying.addListener(() => told.add(c.isPlaying.value));
          rig.starting = Completer<void>();
          final Future<PreviewPlayback> playing = c.play(from: 2);
          await pumpEventQueue();
          final Completer<void> onItsWay = rig.crossing = Completer<void>();
          rig.starting!.complete();
          await pumpEventQueue();
          if (isRead) {
            // The start of the app's is answered at once, and overtakes the one that is on its way.
            rig.crossing = null;
          }
          final Future<PreviewPlayback> apps = rig.appPlays();
          await pumpEventQueue();
          rig.crossing = null;
          onItsWay.complete();
          expect((await playing).from, 2);
          await expectEnded(isRead ? 0 : 2);
          expect(told, isRead ? isEmpty : <double>[2]);
          expect(rig.preview.handle.playback.value, same(await apps));
        },
      );
    }

    for (final (String what, Future<void> Function() ends)
        in <(String, Future<void> Function())>[
          ('a pause', () => c.pause()),
          ('a seek', () => c.seek(8)),
          ('a play', () => c.play(from: 6)),
          ('a dispose', () async => c.dispose()),
          (
            'a change of its composition',
            () {
              rig.changes(<Object>['frameRate'], 24.0);
              return rig.document.refresh();
            },
          ),
        ]) {
      for (final bool started in <bool>[true, false]) {
        test('by $what as the app starts a play of its own, '
            '${started ? 'which plays on' : 'before its own start is answered, '
                      'which starts'}', () async {
          if (started) {
            await playFor(1);
          } else {
            rig.starting = Completer<void>();
            unawaited(outcomeOf(c.play(from: 2)));
          }
          await pumpEventQueue();
          rig.starting = Completer<void>();
          // The app's play is asked of the preview, and nothing of it has reached the controller.
          final Future<Object?> apps = outcomeOf(rig.appPlays());
          unawaited(outcomeOf(ends()));
          await pumpEventQueue();
          rig.starting!.complete();
          final Object? playback = await apps;
          if (what == 'a play') {
            // Asked after the app's, it takes that one's place.
            expect(playback, isA<InternalErrorException>());
          } else {
            await pumpEventQueue();
            expect(rig.preview.handle.playback.value, same(playback));
          }
        });
      }
    }

    for (final (String what, Object? Function(Rig) change)
        in <(String, Object? Function(Rig))>[
          (
            'frame rate changes',
            (Rig rig) => rig.changes(<Object>['frameRate'], 24.0),
          ),
          (
            'duration changes',
            (Rig rig) => rig.changes(<Object>['duration'], 9.0),
          ),
          ('slice closes', (Rig rig) => rig.deletes(active)),
        ]) {
      test('when its composition\'s $what', () async {
        await playFor(1);
        await pumpEventQueue();
        change(rig);
        await rig.document.refresh();
        await expectEnded(1);
        expect(rig.asked, <String>['play 0.0', 'stop']);
      });
    }

    test('and a frame that was taken back as it began moves nothing', () async {
      await c.play();
      // The app pauses in a frame before the controller's own, which is begun all the same.
      rig.frames.asked.insert(0, () => unawaited(c.pause()));
      rig.runFor(1);
      await expectEnded(0);
    });

    test('never by a change of another kind, of another composition or of '
        'which one is active', () async {
      await playFor(1);
      rig
        ..changes(<Object>['width'], 1280)
        ..changes(<Object>['frameRate'], 24.0, of: another)
        ..deletes(another)
        ..activates(null);
      await rig.document.refresh();
      await pumpEventQueue();
      rig.runFor(1);
      expect((c.playhead.value, c.isPlaying.value), (2, true));
    });

    test('with no listener left on the composition, so that no round reads it '
        'any more', () async {
      Future<bool> isRead() async {
        final int lines = rig.host.mcpLines.length;
        await rig.document.refresh();
        return rig.host.mcpLines
            .skip(lines)
            .any((McpCall call) => call.line.contains(EngineTools.getComp));
      }

      await c.play(until: 2);
      await pumpEventQueue();
      expect(await isRead(), isTrue);
      rig.runFor(5);
      expect(await isRead(), isFalse);
      await c.play();
      await pumpEventQueue();
      expect(await isRead(), isTrue);
      await c.pause();
      expect(await isRead(), isFalse);
    });
  });

  group('of who ends a play, and when:', () {
    /// Everything that is heard once something ends a play: what the play's own future comes to, what each of the
    /// preview's playback and status tells, and what the controller does, in the order they are heard.
    final List<String> heard = <String>[];

    void listen() {
      final PreviewHandle handle = rig.preview.handle;
      handle.playback.addListener(
        () => heard.add(switch (handle.playback.value) {
          null => 'the preview plays none',
          PreviewPlayback(:final double from) => 'the preview plays from $from',
        }),
      );
      handle.status.addListener(() {
        final PreviewStatus status = handle.status.value;
        heard.add(
          'the status is ${status.state.name}${status.error == null ? '' : ', refused'}',
        );
      });
      c.playhead.addListener(
        () => heard.add('the playhead is at ${c.playhead.value}'),
      );
      c.isPlaying.addListener(
        () => heard.add(
          'the controller ${c.isPlaying.value ? 'plays' : 'rests'}',
        ),
      );
    }

    /// Plays from 2 to [until], brings the play to [moment] and answers what lets go of the answer that is on its way.
    Future<void Function()> bringTo(Moment moment, {double? until}) async {
      heard.clear();
      await rig.reports(const PreviewStatus(PreviewState.ready));
      listen();
      final Completer<void> onItsWay = Completer<void>();
      final Completer<void> starting = rig.starting = Completer<void>();
      unawaited(
        outcomeOf(c.play(from: 2, until: until)).then(
          (Object? outcome) => heard.add(switch (outcome) {
            PreviewPlayback() => 'the play started',
            CancelledException() => 'the play was called off',
            final CraftException why =>
              'the play was refused: ${why.message.split(':').first}',
            _ => fail('the play came to $outcome'),
          }),
        ),
      );
      await pumpEventQueue();
      if (moment == Moment.pending) {
        return () => starting.isCompleted ? null : starting.complete();
      }
      if (moment == Moment.answered) {
        rig.crossing = onItsWay;
      }
      starting.complete();
      await pumpEventQueue();
      if (moment != Moment.answered) {
        rig.runFor(1);
        heard.clear();
      }
      if (moment == Moment.over) {
        rig.crossing = onItsWay;
        await rig.reports(refused);
        expect(heard, <String>['the status is ready, refused']);
        heard.clear();
      }
      rig.crossing = null;
      return () => onItsWay.isCompleted ? null : onItsWay.complete();
    }

    const String started = 'the play started';
    const List<String> starts = <String>[
      'the preview plays from 2.0',
      'the playhead is at 2.0',
      'the controller plays',
      started,
    ];
    // The controller listens to the preview from before the test does, and so hears its end first.
    const List<String> ends = <String>[
      'the controller rests',
      'the preview plays none',
    ];
    const String isRefused = 'the play was refused: preview-play-ended';
    const String calledOff = 'the play was called off';
    const String apps = 'the preview plays from 0.0';

    // A refused frame is the one thing that cannot end a play that is over, which draws none.
    final Map<
      String,
      (Future<void> Function(Moment), Map<Moment, List<String>>)
    >
    table =
        <String, (Future<void> Function(Moment), Map<Moment, List<String>>)>{
          // It stands there, and is the preview's still.
          'its own end': (
            (_) async => rig.runFor(1),
            const <Moment, List<String>>{
              Moment.pending: <String>[
                'the preview plays from 2.0',
                'the playhead is at 2.0',
                started,
              ],
              Moment.answered: <String>[
                'the preview plays from 2.0',
                'the playhead is at 2.0',
                started,
              ],
              Moment.playing: <String>[
                'the playhead is at 3.5',
                'the controller rests',
              ],
              Moment.over: <String>['the playhead is at 3.5', ...ends],
            },
          ),
          'a refusal of its frame': (
            (Moment moment) async => moment == Moment.pending
                ? rig.starting!.completeError(refused.error!)
                : await rig.reports(refused),
            const <Moment, List<String>>{
              Moment.pending: <String>['the play was refused: not found'],
              Moment.answered: <String>[
                'the status is ready, refused',
                ...starts,
                ...ends,
              ],
              Moment.playing: <String>['the status is ready, refused', ...ends],
            },
          ),
          'a stop that names it': (
            (Moment moment) async => unawaited(
              moment.index < Moment.playing.index
                  ? c.pause()
                  : rig.preview.handle.playback.value!.stop(),
            ),
            const <Moment, List<String>>{
              Moment.pending: <String>[calledOff],
              // It started, so the pause answers its first frame.
              Moment.answered: <String>['the playhead is at 2.0', calledOff],
              Moment.playing: ends,
              Moment.over: ends,
            },
          ),
          'a stop of whatever plays': (
            (_) async => unawaited(rig.appStops()),
            const <Moment, List<String>>{
              Moment.pending: <String>[isRefused],
              Moment.answered: <String>[started],
              Moment.playing: ends,
              Moment.over: ends,
            },
          ),
          'a newer play': (
            (_) async => unawaited(rig.appPlays()),
            const <Moment, List<String>>{
              Moment.pending: <String>[isRefused, apps],
              Moment.answered: <String>[apps, started],
              Moment.playing: <String>[...ends, apps],
              // The newer one's start overtakes the older one's end.
              Moment.over: <String>['the controller rests', apps],
            },
          ),
          'the end of its preview': (
            (_) async => unawaited(rig.preview.dispose()),
            const <Moment, List<String>>{
              Moment.pending: <String>['the status is disposed', isRefused],
              Moment.answered: <String>['the status is disposed', started],
              Moment.playing: <String>['the status is disposed', ...ends],
              Moment.over: <String>['the status is disposed', ...ends],
            },
          ),
          for (final (String what, PreviewState state)
              in <(String, PreviewState)>[
                ('the end of its engine', PreviewState.unavailable),
                ('a trip off the screen', PreviewState.lost),
              ])
            what: (
              (_) => rig.reports(PreviewStatus(state)),
              <Moment, List<String>>{
                Moment.pending: <String>[
                  'the status is ${state.name}',
                  isRefused,
                ],
                Moment.answered: <String>[
                  'the status is ${state.name}',
                  ...starts,
                  ...ends,
                ],
                Moment.playing: <String>[
                  'the status is ${state.name}',
                  ...ends,
                ],
                Moment.over: <String>['the status is ${state.name}', ...ends],
              },
            ),
        };
    for (final MapEntry<
          String,
          (Future<void> Function(Moment), Map<Moment, List<String>>)
        >(
          key: String ender,
          value: (happens, hears),
        )
        in table.entries) {
      for (final MapEntry<Moment, List<String>>(
            key: Moment moment,
            value: List<String> expected,
          )
          in hears.entries) {
        test('$ender while ${moment.words}', () async {
          final void Function() arrives = await bringTo(
            moment,
            until: ender != 'its own end'
                ? null
                : moment.index < Moment.playing.index
                ? 2
                : 3.5,
          );
          await happens(moment);
          await pumpEventQueue();
          arrives();
          await pumpEventQueue();
          expect(heard, expected);
        });
      }
    }
  });

  group('of the calls', () {
    /// Brings [c] to [doing]: what plays plays from 2, and where its clock runs it has run for a second
    /// and the preview has drawn 2.9. Before that the preview had drawn 4. Answers the futures of the
    /// calls that are on their way, each as what it comes to.
    Future<List<Future<Object?>>> bringTo(Doing doing) async {
      await c.seek(4);
      rig.now = Rig.startMicros;
      if (doing == Doing.reading) {
        rig.reading = Completer<void>();
      }
      if (doing == Doing.starting) {
        rig.starting = Completer<void>();
      }
      final List<Future<Object?>> onTheirWay = <Future<Object?>>[];
      if (doing != Doing.nothing) {
        final Future<Object?> playing = outcomeOf(
          c.play(from: 2, until: doing == Doing.standing ? 3 : null),
        );
        await pumpEventQueue();
        if (doing == Doing.reading || doing == Doing.starting) {
          onTheirWay.add(playing);
        } else {
          await playing;
          rig.runFor(1);
          await rig.drew(2.9);
        }
      }
      if (doing == Doing.pausing) {
        rig.stopping = Completer<void>();
        onTheirWay.add(outcomeOf(c.pause()));
        await pumpEventQueue();
      }
      expect(c.isPlaying.value, doing == Doing.running);
      expect(c.playhead.value, switch (doing) {
        Doing.nothing || Doing.reading || Doing.starting => 4,
        Doing.running || Doing.standing || Doing.pausing => 3,
      });
      rig.asked.clear();
      return onTheirWay;
    }

    /// Lets whatever is held back be answered, and answers what the preview was asked since [bringTo]
    /// and where the controller stands.
    Future<Outcome> settled() async {
      for (final Completer<void>? held in <Completer<void>?>[
        rig.reading,
        rig.starting,
        rig.stopping,
      ]) {
        await pumpEventQueue();
        if (held != null && !held.isCompleted) {
          held.complete();
        }
      }
      await pumpEventQueue();
      return (
        asked: List<String>.of(rig.asked),
        playhead: c.playhead.value,
        isPlaying: c.isPlaying.value,
      );
    }

    Outcome plays(double from, [List<String> before = const <String>[]]) => (
      asked: <String>[...before, 'play $from'],
      playhead: from,
      isPlaying: true,
    );
    Outcome runsOn(double at) =>
        (asked: const <String>[], playhead: at, isPlaying: true);
    Outcome stands(double at, [List<String> asked = const <String>[]]) =>
        (asked: asked, playhead: at, isPlaying: false);
    const List<String> stop = <String>['stop'];
    const List<String> shown = <String>['shown'];

    // What is asked of the preview, and where the controller stands, for each thing that can happen in
    // each state.
    final Map<String, (Future<void> Function(), Map<Doing, Outcome>)>
    table = <String, (Future<void> Function(), Map<Doing, Outcome>)>{
      'a play is asked': (
        () async => unawaited(outcomeOf(c.play(from: 6))),
        <Doing, Outcome>{
          Doing.nothing: plays(6),
          Doing.reading: plays(6),
          Doing.starting: plays(6, stop),
          Doing.running: plays(6, stop),
          Doing.standing: plays(6, stop),
          // The pause had asked for the stop, and its answer is of a play that is over.
          Doing.pausing: plays(6),
        },
      ),
      'a pause is asked': (
        () async => unawaited(outcomeOf(c.pause())),
        <Doing, Outcome>{
          Doing.nothing: stands(4, shown),
          Doing.reading: stands(4, shown),
          // Nothing of the play was drawn: the preview's last frame is of what was shown before it.
          Doing.starting: stands(4, stop),
          Doing.running: stands(2.9, stop),
          Doing.standing: stands(2.9, stop),
          // The second pause changes nothing, so the first one's answer still says where.
          Doing.pausing: stands(2.9, shown),
        },
      ),
      for (final (String call, Future<void> Function() ask)
          in <(String, Future<void> Function())>[
            ('a seek', () async => unawaited(outcomeOf(c.seek(8)))),
            ('a scrub', () async => unawaited(outcomeOf(c.scrub(8)))),
          ])
        '$call is asked': (
          ask,
          <Doing, Outcome>{
            Doing.nothing: stands(8, <String>['show 8.0']),
            Doing.reading: stands(8, <String>['show 8.0']),
            Doing.starting: stands(8, <String>['stop', 'show 8.0']),
            Doing.running: stands(8, <String>['stop', 'show 8.0']),
            Doing.standing: stands(8, <String>['stop', 'show 8.0']),
            Doing.pausing: stands(8, <String>['show 8.0']),
          },
        ),
      'the controller is disposed of': (
        () async => c.dispose(),
        <Doing, Outcome>{
          Doing.nothing: stands(4),
          Doing.reading: stands(4),
          Doing.starting: stands(4, stop),
          Doing.running: stands(3, stop),
          Doing.standing: stands(3, stop),
          Doing.pausing: stands(3),
        },
      ),
      for (final (PreviewStatus status, Outcome starting)
          in <(PreviewStatus, Outcome)>[
            // Its own answer refuses it, which leaves nothing of it to stop.
            (const PreviewStatus(PreviewState.lost), stands(4)),
            (const PreviewStatus(PreviewState.unavailable), stands(4)),
            // It is of a request before the play, whose own answer is on its way.
            (refused, runsOn(2)),
          ])
        'the preview\'s status is $status': (
          () => rig.reports(status),
          <Doing, Outcome>{
            Doing.nothing: stands(4),
            // Nothing of the play is the preview's yet, which answers for itself when it is.
            Doing.reading: plays(2),
            Doing.starting: starting,
            Doing.running: stands(3),
            Doing.standing: stands(3),
            Doing.pausing: stands(2.9),
          },
        ),
      'the preview says ready': (
        () => rig.reports(const PreviewStatus(PreviewState.ready)),
        <Doing, Outcome>{
          Doing.nothing: stands(4),
          Doing.reading: plays(2),
          Doing.starting: runsOn(2),
          Doing.running: runsOn(3),
          Doing.standing: stands(3),
          Doing.pausing: stands(2.9),
        },
      ),
      for (final (String what, void Function() change)
          in <(String, void Function())>[
            ('changes', () => rig.changes(<Object>['frameRate'], 24.0)),
            ('closes', () => rig.deletes(active)),
          ])
        'its composition $what': (
          () async {
            change();
            await rig.document.refresh();
          },
          <Doing, Outcome>{
            Doing.nothing: stands(4),
            // It is read with the new figures, and one that is gone is refused, as a test below holds.
            if (what == 'changes') Doing.reading: plays(2),
            Doing.starting: stands(4, stop),
            Doing.running: stands(3, stop),
            Doing.standing: stands(3),
            Doing.pausing: stands(2.9),
          },
        ),
      'a frame begins': (
        () async => rig.frames.frame(),
        <Doing, Outcome>{
          Doing.nothing: stands(4),
          Doing.reading: plays(2),
          Doing.starting: runsOn(2),
          Doing.running: runsOn(3),
          Doing.standing: stands(3),
          Doing.pausing: stands(2.9),
        },
      ),
    };

    for (final MapEntry<String, (Future<void> Function(), Map<Doing, Outcome>)>
        row
        in table.entries) {
      final (Future<void> Function() happens, Map<Doing, Outcome> outcomes) =
          row.value;
      for (final MapEntry<Doing, Outcome> cell in outcomes.entries) {
        test('${row.key} while ${cell.key.words}', () async {
          final List<Future<Object?>> onTheirWay = await bringTo(cell.key);
          await happens();
          final Outcome outcome = await settled();
          expect(outcome.asked, cell.value.asked);
          expect(
            (outcome.playhead, outcome.isPlaying),
            (cell.value.playhead, cell.value.isPlaying),
          );
          if (cell.key == Doing.reading || cell.key == Doing.starting) {
            expect(await onTheirWay.single, switch (row.key) {
              _ when cell.value.isPlaying && row.key != 'a play is asked' =>
                isA<PreviewPlayback>(),
              // The preview says so itself of a play whose surface or engine went before it started.
              'the preview\'s status is PreviewStatus(PreviewState.lost)' ||
              'the preview\'s status is PreviewStatus(PreviewState.unavailable)' =>
                isA<InternalErrorException>().having(
                  (InternalErrorException why) => why.message,
                  'message',
                  startsWith('preview-play-ended'),
                ),
              _ => isA<CancelledException>().having(
                (CancelledException why) => why.message,
                'message',
                'PlaybackController.play was called off before it was answered',
              ),
            });
          }
          // Only a play that runs goes on.
          expect(rig.frames.isAsked, cell.value.isPlaying);
          if (!cell.value.isPlaying) {
            rig.runFor(5);
            expect(c.playhead.value, cell.value.playhead);
          }
          // A play that stands at its end is the preview's still, which holds its last frame.
          if (!cell.value.isPlaying && cell.key != Doing.standing) {
            expect(
              rig.preview.handle.playback.value,
              isNull,
              reason: 'the preview plays what the controller does not',
            );
          }
        });
      }
    }

    for (final (String what, Future<Object?> Function() call, double playhead)
        in <(String, Future<Object?> Function(), double)>[
          // Its first frame, which the pause answers.
          ('a pause', () => c.pause(), 2),
          ('a seek', () => c.seek(8), 8),
          ('a play', () => c.play(from: 6), 6),
          ('a dispose', () async => c.dispose(), 4),
        ]) {
      test('a play that has started as $what is asked, and is answered after '
          'it, is called off', () async {
        final List<Future<Object?>> onTheirWay = await bringTo(Doing.starting);
        rig.starting!.complete();
        await Future<void>.value();
        unawaited(outcomeOf(call()));
        final Outcome outcome = await settled();
        expect(await onTheirWay.single, isA<CancelledException>());
        expect(outcome.asked.first, 'stop');
        expect(
          (outcome.playhead, outcome.isPlaying),
          (playhead, what == 'a play'),
        );
      });
    }

    test('a play asked while one runs has ended it at once, and the playhead '
        'stays until the new one is answered', () async {
      await bringTo(Doing.running);
      rig.starting = Completer<void>();
      final Future<PreviewPlayback> playing = c.play(from: 6);
      expect((c.playhead.value, c.isPlaying.value), (3, false));
      expect(rig.frames.isAsked, isFalse);
      rig.starting!.complete();
      await playing;
      expect((c.playhead.value, c.isPlaying.value), (6, true));
    });

    test('a pause of a play that drew nothing leaves the playhead at the seek '
        'before it, which is being drawn still', () async {
      await c.seek(4);
      rig
        ..now = Rig.startMicros
        ..drawing = Completer<void>()
        ..starting = Completer<void>();
      final Future<PreviewShown?> seeking = c.seek(5);
      unawaited(outcomeOf(c.play(from: 2)));
      await pumpEventQueue();
      expect((await c.pause())?.seconds, 4);
      expect(c.playhead.value, 5);
      rig.drawing!.complete();
      expect((await seeking)?.seconds, 5);
      expect(c.playhead.value, 5);
    });

    test(
      'a pause where nothing was drawn answers none and moves nothing',
      () async {
        expect(await c.pause(), isNull);
        expect(c.playhead.value, 0);
        expect(rig.asked, <String>['shown']);
      },
    );

    test('a status told before a play\'s first frame, of a preview that drew '
        'none before, is not its end', () async {
      rig.starting = Completer<void>();
      final Future<Object?> playing = outcomeOf(c.play());
      await pumpEventQueue();
      await rig.reports(const PreviewStatus(PreviewState.lost));
      await playing;
      rig
        ..asked.clear()
        ..starting = Completer<void>();
      final Future<PreviewPlayback> again = c.play(from: 2);
      await pumpEventQueue();
      await rig.reports(const PreviewStatus(PreviewState.starting));
      rig.starting!.complete();
      await again;
      expect((c.playhead.value, c.isPlaying.value), (2, true));
      expect(rig.asked, <String>['play 2.0']);
    });

    test('a play whose first frame the GPU refuses is answered with its '
        'refusal and the reason, though the preview\'s status says it '
        'first', () async {
      const GpuException refusal = GpuException(
        'no device',
        reason: GpuRefusal.noDevice,
        message: 'gpu: no device',
      );
      rig.host.onPreviewPlay((_) async {
        await rig.reports(
          const PreviewStatus(PreviewState.lost, error: refusal),
        );
        throw refusal;
      });
      await expectLater(
        c.play(from: 5),
        throwsA(
          isA<GpuException>().having(
            (GpuException e) => e.reason,
            'reason',
            GpuRefusal.noDevice,
          ),
        ),
      );
      expect((c.playhead.value, c.isPlaying.value), (0, false));
    });

    test('a play the preview refuses has ended the one before it', () async {
      await playFor(1);
      rig.host.onPreviewPlay(
        (_) => throw const GpuException('no device', message: 'gpu: no device'),
      );
      await expectLater(c.play(from: 5), throwsA(isA<GpuException>()));
      expect((c.playhead.value, c.isPlaying.value), (1, false));
      expect(rig.frames.isAsked, isFalse);
      // It is over, and nothing is left to be stopped.
      rig.asked.clear();
      await c.pause();
      expect(rig.asked, <String>['shown']);
    });

    test('a play whose composition the engine refuses has ended the one '
        'before it, and starts nothing', () async {
      await playFor(1);
      rig
        ..asked.clear()
        ..engine.answers(
          EngineTools.getComp,
          const <String, Object?>{},
          asToolResult('no active composition', isError: true),
        );
      await expectLater(
        c.play(from: 5),
        throwsA(
          isA<CommandFailedException>()
              .having((e) => e.command, 'command', EngineTools.getComp)
              .having((e) => e.detail, 'detail', 'no active composition'),
        ),
      );
      expect((c.playhead.value, c.isPlaying.value), (1, false));
      expect(rig.asked, <String>['stop']);
    });

    test('a play the caller\'s own numbers refuse is refused before it takes '
        'up anything, and the play before it runs on', () async {
      await playFor(1);
      rig.asked.clear();
      final List<(Future<void> Function(), String)>
      refuses = <(Future<void> Function(), String)>[
        (
          () => c.play(from: double.nan),
          'from is NaN: it must be a finite number',
        ),
        (
          () => c.play(rate: double.infinity),
          'rate is Infinity: it must be a finite number',
        ),
        (
          () => c.play(until: double.negativeInfinity),
          'until is -Infinity: it must be a finite number',
        ),
        (
          () => c.play(rate: 1000001),
          'rate is 1000001.0: it must be no more than 1000000 either way',
        ),
        (
          () => c.play(rate: -1, loop: true),
          'from is 0.0: a backwards loop that names no until wraps at 0, '
              'which a start at or below 0 leaves nothing to wrap back from',
        ),
        (
          () => c.play(from: -2, rate: -1, loop: true),
          'from is -2.0: a backwards loop that names no until wraps at 0, '
              'which a start at or below 0 leaves nothing to wrap back from',
        ),
      ];
      for (final (Future<void> Function() call, String words) in refuses) {
        await expectLater(
          call(),
          throwsA(
            isA<InvalidParamsException>().having(
              (InvalidParamsException e) => e.message,
              'message',
              words,
            ),
          ),
        );
        // The play before it was never handed over to stop, and stands nowhere.
        expect((c.playhead.value, c.isPlaying.value), (1, true), reason: words);
      }
      expect(rig.asked, isEmpty);
      // And it is really that play running on: its own clock still moves the playhead.
      rig.runFor(1);
      expect(c.playhead.value, closeTo(2, 1 / 30));
    });

    test(
      'a pause that fails throws, and the playhead stays where it was',
      () async {
        await playFor(1);
        await rig.drew(0.9);
        rig.host.onPreviewStop(
          (_) => throw const GpuException('gone', message: 'gpu: gone'),
        );
        await expectLater(c.pause(), throwsA(isA<GpuException>()));
        expect((c.playhead.value, c.isPlaying.value), (1, false));
        rig.asked.clear();
        await c.pause();
        expect(rig.asked, <String>['shown'], reason: 'nothing plays any more');
      },
    );

    test('a stop nobody waits for may fail', () async {
      await playFor(1);
      rig.host.onPreviewStop(
        (_) => throw const GpuException('gone', message: 'gpu: gone'),
      );
      expect((await c.seek(5))?.seconds, 5);
      expect((c.playhead.value, c.isPlaying.value), (5, false));
    });

    test('a seek that is no number is refused, with nothing changed', () async {
      await playFor(1);
      rig.asked.clear();
      for (final double none in <double>[double.nan, double.infinity]) {
        await expectLater(
          c.seek(none),
          throwsA(
            isA<InvalidParamsException>().having(
              (e) => e.message,
              'message',
              'PlaybackController.seek takes a finite number of seconds, not '
                  '$none',
            ),
          ),
        );
      }
      expect((c.playhead.value, c.isPlaying.value), (1, true));
      expect(rig.asked, isEmpty);
    });

    test('a seek the engine refuses throws, with the playhead where it '
        'asked', () async {
      rig.host.onPreviewShow(
        (_) => throw const NotFoundException('1', message: 'not found: 1'),
      );
      await expectLater(c.seek(5), throwsA(isA<NotFoundException>()));
      expect(c.playhead.value, 5);
    });

    test(
      'a dispose leaves nobody listening to what the preview plays',
      () async {
        final ValueListenable<PreviewPlayback?> playback =
            rig.preview.handle.playback;
        bool isListenedTo() =>
            // A listener that does nothing any more shows in no other way.
            // ignore: invalid_use_of_protected_member
            (playback as ValueNotifier<PreviewPlayback?>).hasListeners;
        expect(isListenedTo(), isTrue);
        c.dispose();
        expect(isListenedTo(), isFalse);
      },
    );

    test('each is refused after a dispose, with nothing asked', () async {
      final int lines = rig.host.mcpLines.length;
      c
        ..dispose()
        ..dispose();
      for (final (String call, Future<Object?> Function() made)
          in <(String, Future<Object?> Function())>[
            ('play', c.play),
            ('pause', c.pause),
            ('seek', () => c.seek(1)),
            ('seek', () => c.scrub(1)),
          ]) {
        await expectLater(
          made(),
          throwsA(
            isA<InvalidParamsException>().having(
              (e) => e.message,
              'message',
              'PlaybackController.$call was called after dispose',
            ),
          ),
        );
      }
      expect(rig.asked, isEmpty);
      expect(rig.host.mcpLines, hasLength(lines));
    });
  });

  group('a listener that is told', () {
    test('of a seek and makes another asks for its own after it', () async {
      void again() {
        c.playhead.removeListener(again);
        unawaited(c.seek(2));
      }

      c.playhead.addListener(again);
      rig.drawing = Completer<void>();
      final Future<PreviewShown?> first = c.seek(1);
      rig.drawing!.complete();
      await first;
      await pumpEventQueue();
      expect(rig.asked, <String>['show 1.0', 'show 2.0']);
      expect(c.playhead.value, 2);
      expect(rig.preview.handle.shown.value?.seconds, 2);
    });

    for (final (String what, void Function(PlaybackController) call)
        in <(String, void Function(PlaybackController))>[
          ('pauses', (PlaybackController c) => unawaited(c.pause())),
          ('seeks', (PlaybackController c) => unawaited(c.seek(8))),
          ('disposes', (PlaybackController c) => c.dispose()),
        ]) {
      test('of a frame and $what leaves no frame asked for', () async {
        await c.play();
        void ends() {
          c.playhead.removeListener(ends);
          call(c);
        }

        c.playhead.addListener(ends);
        rig.runFor(1);
        expect(rig.frames.isAsked, isFalse);
        expect(c.isPlaying.value, isFalse);
        await pumpEventQueue();
        expect(rig.asked.sublist(0, 2), <String>['play 0.0', 'stop']);
      });

      test('of a play\'s start and $what leaves no frame asked for', () async {
        await c.seek(4);
        rig.asked.clear();
        void ends() {
          c.playhead.removeListener(ends);
          call(c);
        }

        c.playhead.addListener(ends);
        await c.play();
        expect(rig.frames.isAsked, isFalse);
        expect(c.isPlaying.value, isFalse);
        await pumpEventQueue();
        expect(rig.asked.sublist(0, 2), <String>['play 0.0', 'stop']);
      });
    }

    test(
      'that a play has ended and plays again has its own play run',
      () async {
        await playFor(1);
        void again() {
          if (!c.isPlaying.value) {
            c.isPlaying.removeListener(again);
            unawaited(c.play(from: 6));
          }
        }

        c.isPlaying.addListener(again);
        await c.pause();
        await pumpEventQueue();
        expect((c.playhead.value, c.isPlaying.value), (6, true));
        expect(rig.asked, <String>['play 0.0', 'stop', 'play 6.0']);
      },
    );

    test('and throws has what it threw handed to the zone, and everything else '
        'goes on', () async {
      final List<Object> uncaught = <Object>[];
      // Where nothing reports what a listener threw, its notifier throws it on.
      final FlutterExceptionHandler? binding = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) =>
          Error.throwWithStackTrace(
            details.exception,
            details.stack ?? StackTrace.empty,
          );
      addTearDown(() => FlutterError.onError = binding);
      final List<(double, bool)> stood = <(double, bool)>[];
      await runZonedGuarded(() async {
        Never failing() => throw StateError('a listener');
        c.playhead.addListener(failing);
        c.isPlaying.addListener(failing);
        await c.play(from: 1);
        rig.runFor(1);
        stood.add((c.playhead.value, c.isPlaying.value));
        await c.pause();
        stood.add((c.playhead.value, c.isPlaying.value));
      }, (Object error, StackTrace stack) => uncaught.add(error));
      expect(stood, <(double, bool)>[(2, true), (1, false)]);
      // The start's playhead and its running, the frame, the pause's end and its playhead.
      expect(uncaught, hasLength(5));
      expect(uncaught, everyElement(isA<StateError>()));
    });
  });

  group('what is played', () {
    test('is handed to the preview as it was asked, at the composition\'s own '
        'frame rate', () async {
      final PreviewPlayback playback = await c.play(
        from: 2,
        rate: -0.5,
        until: 1,
        loop: true,
        reportShown: false,
      );
      expect(rig.host.previewPlays, <PreviewPlayCall>[
        (
          preview: 1,
          source: '{"comp":1}',
          from: 2,
          framesPerSecond: 30,
          rate: -0.5,
          until: 1,
          loop: true,
          reportShown: false,
        ),
      ]);
      expect(
        (playback.from, playback.rate, playback.until, playback.loop),
        (2, -0.5, 1, true),
      );
    });

    test('has the end it names and no other, but for a loop, which wraps at '
        'the composition\'s duration', () async {
      // The work area is a part of the composition, and no play keeps to it unasked.
      rig.changes(<Object>['workArea'], <double>[0, 4]);
      await c.play();
      await c.play(until: 4);
      await c.play(loop: true);
      await c.play(until: 4, loop: true);
      expect(
        <(double?, bool)>[
          for (final PreviewPlayCall play in rig.host.previewPlays)
            (play.until, play.loop),
        ],
        <(double?, bool)>[(null, false), (4, false), (10, true), (4, true)],
      );
      expect(rig.host.previewPlays.first.reportShown, isTrue);
    });

    test('is the composition that is active as it is asked, by its id, so a '
        'picture of it is of no other one', () async {
      rig
        ..changes(<Object>['frameRate'], 60.0, of: another)
        ..activates(another);
      await c.play();
      expect(rig.host.previewPlays.single.source, '{"comp":177}');
      expect(rig.host.previewPlays.single.framesPerSecond, 60);
      rig.activates(active);
      await c.play();
      expect(rig.host.previewPlays.last.source, '{"comp":1}');
      expect(rig.host.previewPlays.last.framesPerSecond, 30);
    });

    test(
      'is the one the controller was made with, whichever is active',
      () async {
        rig.changes(<Object>['frameRate'], 60.0, of: another);
        c = rig.controller(composition: another);
        await c.play();
        expect(rig.host.previewPlays.single.source, '{"comp":177}');
        expect(rig.host.previewPlays.single.framesPerSecond, 60);
        await c.seek(1);
        expect(rig.host.previewShows.single.source, '{"comp":177}');
      },
    );

    test('of a seek is the composition that is active as it is drawn, when '
        'none is named', () async {
      await c.seek(1);
      expect(rig.host.previewShows.single.source, '{}');
    });

    test('has the figures the engine holds as it is asked, and not those the '
        'document read last', () async {
      rig.document.composition(active).settings.addListener(() {});
      await rig.document.refresh();
      rig.changes(<Object>['frameRate'], 24.0);
      await c.play();
      expect(rig.host.previewPlays.single.framesPerSecond, 24);
      await rig.document.refresh();
      rig.runFor(1);
      expect((c.playhead.value, c.isPlaying.value), (1, true));
    });

    test(
      'is ended by a change the round that follows it reads, however soon it '
      'comes',
      () async {
        rig.host.onPreviewPlay((_) {
          rig.changes(<Object>['frameRate'], 24.0);
          return (startMicros: Rig.startMicros);
        });
        final Object? outcome = await outcomeOf(c.play());
        await pumpEventQueue();
        expect(
          outcome,
          anyOf(isA<PreviewPlayback>(), isA<CancelledException>()),
        );
        expect(c.isPlaying.value, isFalse);
        expect(rig.frames.isAsked, isFalse);
        expect(rig.asked, <String>['stop']);
      },
    );

    test(
      'is not ended by a round that began before its figures were read',
      () async {
        rig.document.composition(active).settings.addListener(() {});
        await rig.document.refresh();
        // The engine answers the round with 25, is asked for 24, and answers the play with that: the
        // round is told last.
        rig
          ..changes(<Object>['frameRate'], 25.0)
          ..round = Completer<void>();
        final Future<RefreshOutcome> older = rig.document.refresh();
        await pumpEventQueue();
        rig.changes(<Object>['frameRate'], 24.0);
        await c.play();
        rig.round!.complete();
        await older;
        expect(rig.document.composition(active).settings.value?.frameRate, 25);
        expect(c.isPlaying.value, isTrue);
        await pumpEventQueue();
        expect(rig.document.composition(active).settings.value?.frameRate, 24);
        expect(c.isPlaying.value, isTrue);
      },
    );

    test(
      'asks for one read of its own, and for one round to follow it by',
      () async {
        final int before = rig.host.mcpLines.length;
        rig.round = Completer<void>();
        final List<List<String>> lines = <List<String>>[];
        await c.play();
        rig.round!.complete();
        await pumpEventQueue();
        for (final McpCall call in rig.host.mcpLines.skip(before)) {
          lines.add(<String>[
            for (final Object? one in jsonDecode(call.line) as List<Object?>)
              ((one! as Map<String, Object?>)['params']!
                      as Map<String, Object?>)['name']!
                  as String,
          ]);
        }
        expect(lines, hasLength(2));
        expect(lines.first, <String>[EngineTools.getComp]);
        expect(
          lines.last,
          containsAll(<String>[EngineTools.getProject, EngineTools.getComp]),
        );
      },
    );

    test('is not followed any more once its clock stands, by a round that was '
        'asked for before either', () async {
      rig.round = Completer<void>();
      await c.play(from: 2, until: 2);
      expect((c.playhead.value, c.isPlaying.value), (2, false));
      rig.changes(<Object>['frameRate'], 24.0);
      rig.round!.complete();
      await rig.document.refresh();
      await pumpEventQueue();
      expect(rig.asked, <String>['play 2.0']);
    });

    test('is followed by a document that leaves its composition unread for a '
        'burst, once the burst has ended', () async {
      final EffectsDocument heavy = EffectsDocument(
        CoreTransport(rig.craft),
        heavyReadLength: 0,
      );
      addTearDown(heavy.dispose);
      heavy.composition(active).settings.addListener(() {});
      await heavy.refresh();
      c = rig.controller(of: heavy);
      final Completer<void> drag = Completer<void>();
      final Future<void> burst = heavy.burst(() => drag.future);
      rig.changes(<Object>['frameRate'], 24.0);
      await c.play();
      await pumpEventQueue();
      // The document holds what it read before the burst, which is no change of what is played.
      expect(heavy.composition(active).settings.value?.frameRate, 30);
      expect(rig.host.previewPlays.single.framesPerSecond, 24);
      expect(c.isPlaying.value, isTrue);
      rig.changes(<Object>['frameRate'], 25.0);
      drag.complete();
      await burst;
      await heavy.refresh();
      expect(c.isPlaying.value, isFalse);
    });
  });
}

/// What [call] comes to: what it answers, or the failure it throws.
Future<Object?> outcomeOf(Future<Object?> call) =>
    call.then((Object? answer) => answer, onError: (Object failure) => failure);

/// Everything one test stands on: a host that stands in for the preview and answers the document's
/// lines from the recordings, frames begun by hand, and a clock that is set by hand.
final class Rig {
  /// The moment the pacer chooses a play's first frame at: not 0, so a playhead that counts from
  /// anywhere else shows it at once.
  static const int startMicros = 1000;

  static const String _composition = 'facts.fields.2.get_comp';
  static const String _project = 'facts.fields.1.get_project';
  static const String _state = 'facts.fields.0.get_state';

  final StandInHost host = StandInHost();
  final RecordedEngine engine = RecordedEngine();
  final ManualFrames frames = ManualFrames();

  /// The moment the clock stands at, in microseconds.
  int now = 0;

  /// What the preview was asked, in order, each show as it was drawn.
  final List<String> asked = <String>[];

  int _appStops = 0;

  /// What a test holds an answer back by: the figures of a play, its start, the next frame of a show,
  /// a stop, and a round's line, whose answer is the engine's from before.
  Completer<void>? reading;
  Completer<void>? starting;
  Completer<void>? drawing;
  Completer<void>? stopping;
  Completer<void>? round;

  /// What a test holds every answer of the host back by, each already given, on its way to Dart: what the preview
  /// reports meanwhile overtakes them, as a real one's reports can.
  Completer<void>? crossing;

  late final CraftEngine craft;
  late final EffectsDocument document;
  late final PreviewController preview;

  final Map<int, String> _compositions = <int, String>{};
  int? _active = active;
  final List<PlaybackController> _controllers = <PlaybackController>[];

  Future<void> start() async {
    final TestWidgetsFlutterBinding binding =
        TestWidgetsFlutterBinding.ensureInitialized();
    final SetMockMessageHandler setMock =
        binding.defaultBinaryMessenger.setMockMessageHandler;
    _compositions[active] = recorded(_composition);
    _compositions[another] = asComposition(recorded(_composition), another);
    engine
      ..jobs(recorded('facts.job_list.0.exec-jobs.list'))
      ..state(recorded(_state))
      ..history(recorded('facts.fields.3.history'))
      ..project(recorded(_project));
    _answerCompositions();
    host
      ..install(
        (String channel, MessageHandler? handler) => setMock(
          channel,
          handler == null
              ? null
              : (ByteData? message) async {
                  final ByteData? answer = await handler(message);
                  await crossing?.future;
                  return answer;
                },
        ),
      )
      ..onStart((_) => 7)
      ..onMcp((McpCall call) async {
        final bool alone = (jsonDecode(call.line) as List<Object?>).length == 1;
        if (alone) {
          await reading?.future;
          return engine.answer(call.line);
        }
        final String answer = engine.answer(call.line);
        await round?.future;
        return answer;
      })
      ..onPreviewCreate(
        (PreviewCreateCall create) => (
          textureId: 41,
          feed: PreviewFeed.frame,
          width: create.width,
          height: create.height,
        ),
      )
      ..onPreviewShow((PreviewShowCall show) async {
        asked.add('show ${show.seconds}');
        await drawing?.future;
        return (seconds: show.seconds, presentedMicros: now);
      })
      ..onPreviewPlay((PreviewPlayCall play) async {
        asked.add('play ${play.from}');
        await starting?.future;
        now = startMicros;
        return (startMicros: startMicros);
      })
      ..onPreviewStop((_) async {
        asked.add('stop');
        await stopping?.future;
      })
      ..onPreviewShown((_) => asked.add('shown'))
      ..onPreviewEnd((_) {});
    craft = await CraftEngine.start('effects');
    document = EffectsDocument(CoreTransport(craft));
    // A document's first word of its engine's tasks, `TasksMissed` as it listens, asks for a round:
    // it is read here, so that each test begins with the document quiet.
    await document.refresh();
    preview = await PreviewController.create(
      craft,
      pixelSize: const Size(640, 480),
    );
  }

  Future<void> end() async {
    for (final PlaybackController controller in _controllers) {
      controller.dispose();
    }
    await document.dispose();
    await preview.dispose();
    // A stop of whatever plays would end a play of the app's, or of another controller's, that is the preview's by then.
    expect(host.previewStops, hasLength(_appStops));
    host.uninstall();
    expect(engine.unanswered, isEmpty);
  }

  /// A controller over [of], the rig's document, and the rig's preview, on its frames and its clock.
  PlaybackController controller({int? composition, EffectsDocument? of}) {
    final PlaybackController made = PlaybackController(
      of ?? document,
      preview,
      composition: composition,
      frames: frames,
      micros: () => now,
    );
    _controllers.add(made);
    return made;
  }

  /// A play of the app's own on the preview.
  Future<PreviewPlayback> appPlays() =>
      preview.play(compositionSource(), from: 0, framesPerSecond: 30);

  /// A stop of the app's own, of whatever the preview plays: the controller asks none of these.
  Future<PreviewShown?> appStops() {
    _appStops++;
    return preview.stop();
  }

  /// Lets the clock run for [seconds], and begins a frame.
  void runFor(double seconds) {
    now += (seconds * 1000000).round();
    frames.frame();
  }

  /// Has the preview draw the frame at [seconds] and report it.
  Future<void> drew(double seconds) => host.reportPreview(
    PreviewReport(preview: 1, shown: (seconds: seconds, presentedMicros: now)),
  );

  /// Has the preview say that it stands at [status], and waits for the end of the play it ended, which is told a
  /// moment after.
  /// A refusal is of the play's own frame unless [endsPlay] is `false`.
  Future<void> reports(PreviewStatus status, {bool endsPlay = true}) async {
    await host.reportPreview(
      PreviewReport(preview: 1, status: status, endsPlay: endsPlay),
    );
    await pumpEventQueue();
  }

  /// Gives the composition [of] another [value] at [path].
  void changes(List<Object> path, Object value, {int of = active}) {
    _compositions[of] = withField(_compositions[of]!, path, value);
    _answerCompositions();
  }

  /// Takes the composition [id] out of the project.
  void deletes(int id) => engine.project(
    changed(recorded(_project), (Map<String, Object?> project) {
      (project['items']! as List<Object?>).removeWhere(
        (Object? item) => (item! as Map<String, Object?>)['id'] == id,
      );
    }),
  );

  /// Makes the composition [id] the active one, or none.
  void activates(int? id) {
    _active = id;
    engine.state(
      withField(recorded(_state), <Object>['state', 'active_comp'], id),
    );
    _answerCompositions();
  }

  void _answerCompositions() {
    _compositions.values.forEach(engine.composition);
    final int? active = _active;
    engine.answers(
      EngineTools.getComp,
      const <String, Object?>{},
      active == null
          ? asToolResult('no active composition', isError: true)
          : _compositions[active]!,
    );
  }
}
