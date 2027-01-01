// The testing library as a package built on `dart_craft` sees it: what its stand-in host answers and holds, that it
// reaches no app, and that it is the one stand-in of the repository.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:craft_gate/craft_gate.dart';
import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/testing/stand_in_host.dart'
    show hostMethods, replyMethods;
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/bridge_rules.dart';
import 'support/native_blocks.dart' show collectHard;
import 'support/public_api.dart';
import 'support/second_hosts.dart';

/// One failure of each type an engine's call can throw, with every part it can carry.
const _refusals = <CraftException>[
  InvalidParamsException('no such key', message: 'bad parameters: no such key'),
  CommandFailedException('layer.new', 'no composition', message: 'it failed'),
  CommandFailedException('layer.new', 'none', step: 2, message: 'step 2'),
  NotFoundException('layer 3', message: 'not found: layer 3'),
  UnsupportedException('prores', message: 'unsupported: prores'),
  CancelledException(message: 'cancelled'),
  IoException('/c/a.mp4: full', message: 'i/o: /c/a.mp4: full'),
  GpuException('no adapter', message: 'gpu: no adapter'),
  GpuException(
    'no device',
    reason: GpuRefusal.noDevice,
    message: 'gpu: no device',
  ),
  InternalErrorException('a panic', message: 'internal: a panic'),
  BusyException('export', message: 'busy: export'),
  ReplyTooLargeException(size: 20, limit: 10, message: 'too long to carry'),
];

/// Everything [failure] tells an app: its type, its sentence, and the fields of its own.
Object _told(CraftException failure) => (
  failure.runtimeType,
  failure.message,
  switch (failure) {
    InvalidParamsException(:final detail) => detail,
    CommandFailedException(:final command, :final detail, :final step) => (
      command,
      detail,
      step,
    ),
    NotFoundException(:final detail) => detail,
    UnsupportedException(:final detail) => detail,
    CancelledException() => null,
    IoException(:final detail) => detail,
    GpuException(:final detail, :final reason) => (detail, reason),
    InternalErrorException(:final detail) => detail,
    BusyException(:final detail) => detail,
    ReplyTooLargeException(:final size, :final limit) => (size, limit),
  },
);

/// What [body] answers, run in a zone that ends with it, as the zone of fake time a test of a widget runs in does: what
/// is asked of the zone afterwards is never done.
Future<T> _inAZoneThatEnds<T>(Future<T> Function() body) async {
  var hasEnded = false;
  final answer = await Zone.current
      .fork(
        specification: ZoneSpecification(
          scheduleMicrotask: (self, parent, zone, work) {
            if (!hasEnded) {
              parent.scheduleMicrotask(zone, work);
            }
          },
        ),
      )
      .run(body);
  hasEnded = true;
  return answer;
}

/// [answer], handed on once [handOn] completes. A function of its own, so that what waits holds these two and nothing
/// else of whoever asked.
Future<ByteData?> _after(Future<void> handOn, Future<ByteData?> answer) =>
    answer.then((answered) => handOn.then((_) => answered));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late StandInHost host;

  setUp(() {
    host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
      ..onStart((_) => 7);
  });

  tearDown(() => host.uninstall());

  Future<CraftEngine> started() => CraftEngine.start('stand-in');

  /// That [call] is refused as a call nothing answers is.
  Future<void> expectUnanswered(Future<Object?> call) => expectLater(
    call,
    throwsA(
      isA<InternalErrorException>().having(
        (failure) => failure.message,
        'message',
        startsWith('channel-error'),
      ),
    ),
  );

  group('an engine over the stand-in host', () {
    test('starts under the handle the script answers, and the start is held '
        'as it was asked for', () async {
      final engine = await started();
      expect((engine.noun, engine.handle), ('stand-in', 7));
      expect(host.starts, [
        (noun: 'stand-in', folders: null, gpu: GpuChoice.preferred),
      ]);
    });

    test('starts in the folders and with the GPU choice it was given, every '
        'folder among them', () async {
      const folders = Folders(
        container: '/c',
        bundle: '/b',
        config: '/c/config',
        cache: '/c/cache',
        models: '/c/models',
        staged: '/c/staged',
        plugins: '/p',
        fonts: ['/f', '/g'],
      );
      await CraftEngine.start('a', folders: folders, gpu: GpuChoice.cpuOnly);
      expect(host.starts, [
        (noun: 'a', folders: folders, gpu: GpuChoice.cpuOnly),
      ]);
    });

    test(
      'is found running as the script lists it, by its own noun alone',
      () async {
        host.onRunning(
          () => [(handle: 3, noun: 'film'), (handle: 4, noun: 'effects')],
        );
        expect(
          [for (final found in await CraftEngine.running()) found.handle],
          [3, 4],
        );
        final found = (await CraftEngine.running(noun: 'effects')).single;
        expect((found.handle, found.noun), (4, 'effects'));
      },
    );

    test('a request is held as it crossed, and answered with the text of the '
        'script', () async {
      final engine = await started();
      host.onRequest((request) => '{"asked":"${request.method}"}');
      expect(await engine.request('exec', {'command': 'comp.new', 'at': 3.0}), {
        'asked': 'exec',
      });
      expect(host.requests, [
        (handle: 7, method: 'exec', params: '{"command":"comp.new","at":3}'),
      ]);
    });

    test(
      'a reply that is no JSON fails the call, as a real one does',
      () async {
        final engine = await started();
        host.onRequest((_) => 'no JSON');
        await expectLater(
          engine.request('exec', {}),
          throwsA(isA<InternalErrorException>()),
        );
      },
    );

    test(
      'an mcp line is held and answered as text, and as JSON alike',
      () async {
        final engine = await started();
        host.onMcp(
          (call) => call.line == '{"id":1}' ? '{"id":1,"result":{}}' : null,
        );
        expect(await engine.mcp('{"id":1}'), '{"id":1,"result":{}}');
        expect(await engine.mcp('{}'), isNull);
        expect(await engine.mcpJson({'id': 1.0}), {
          'id': 1,
          'result': <String, Object?>{},
        });
        expect(await engine.mcpJson(const <String, Object?>{}), isNull);
        expect(host.mcpLines, [
          (handle: 7, line: '{"id":1}'),
          (handle: 7, line: '{}'),
          (handle: 7, line: '{"id":1}'),
          (handle: 7, line: '{}'),
        ]);
      },
    );

    test('a recovery is answered whole, each of its lists', () async {
      final engine = await started();
      host.onRecovery(
        (handle) => Recovery(
          removed: ['/c/$handle.mp4'],
          untouched: const ['/c/b'],
          refused: const [RecoveryNote(path: '/x', reason: 'outside')],
          failed: const [RecoveryNote(path: '/c/y', reason: 'busy')],
          journal: const ['one line'],
        ),
      );
      final report = await engine.recovery();
      expect(report.removed, ['/c/7.mp4']);
      expect(report.untouched, ['/c/b']);
      expect(report.refused, const [
        RecoveryNote(path: '/x', reason: 'outside'),
      ]);
      expect(report.failed, const [RecoveryNote(path: '/c/y', reason: 'busy')]);
      expect(report.journal, ['one line']);
      expect(host.recoveries, [7]);
    });

    test('a shut down is held by its handle, and ends when the script '
        'does', () async {
      final engine = await started();
      final ended = Completer<void>();
      host.onShutDown((handle) => ended.future);
      var answered = false;
      final shutDown = engine.shutDown().then((_) => answered = true);
      await pumpEventQueue();
      expect(host.shutDowns, [7]);
      expect(answered, isFalse);
      ended.complete();
      await shutDown;
    });

    test(
      'a frame comes back with its pixels and its size, as data, straight and '
      'as an image, and as a file\'s bytes, each asked for in its layout',
      () async {
        final engine = await started();
        final pixels = Uint8List.fromList(List.generate(24, (index) => index));
        host.onFrame(
          (frame) => frame.layout == FrameLayout.png
              ? FrameData(
                  width: 3,
                  height: 2,
                  bytes: utf8.encode('a file'),
                  layout: FrameLayout.png,
                )
              : FrameData(width: 3, height: 2, bytes: pixels),
        );
        final data = await engine.frameBytes({'at': 1});
        expect((data.width, data.height), (3, 2));
        expect(data.bytes, pixels);
        expect(data.layout, FrameLayout.bgra8Premultiplied);
        final image = await engine.frameImage({'at': 2});
        expect((image.width, image.height), (3, 2));
        image.dispose();
        expect(utf8.decode(await engine.framePng({'at': 3})), 'a file');
        final straight = await engine.frameRgba({'at': 4});
        expect((straight.width, straight.height), (3, 2));
        expect(straight.bytes, pixels);
        expect(straight.layout, FrameLayout.rgba8Straight);
        expect(host.frames, [
          (
            handle: 7,
            params: '{"at":1}',
            layout: FrameLayout.bgra8Premultiplied,
          ),
          (
            handle: 7,
            params: '{"at":2}',
            layout: FrameLayout.bgra8Premultiplied,
          ),
          (handle: 7, params: '{"at":3}', layout: FrameLayout.png),
          (handle: 7, params: '{"at":4}', layout: FrameLayout.rgba8Straight),
        ]);
      },
    );

    test(
      'a frame whose size does not agree with its bytes fails the call',
      () async {
        final engine = await started();
        host.onFrame(
          (_) => FrameData(width: 3, height: 3, bytes: Uint8List(24)),
        );
        await expectLater(
          engine.frameBytes({}),
          throwsA(isA<InternalErrorException>()),
        );
      },
    );

    test('an answer the script takes its time with is waited for, and two are '
        'answered in the order the script ends them', () async {
      final engine = await started();
      final answers = {
        'first': Completer<String>(),
        'second': Completer<String>(),
      };
      host.onRequest((request) => answers[request.method]!.future);
      final said = <Object?>[];
      final first = engine.request('first', {}).then(said.add);
      final second = engine.request('second', {}).then(said.add);
      answers['second']!.complete('2');
      await second;
      answers['first']!.complete('1');
      await first;
      expect(said, [2, 1]);
    });

    for (final (name, then) in [
      ('is taken away', null),
      ('has another in its place', StandInHost.new),
    ]) {
      test('a frame its script takes its time with comes back once the host '
          '$name', () async {
        final engine = await started();
        final answer = Completer<FrameData>();
        host.onFrame((_) => answer.future);
        final frame = engine.frameBytes({});
        await pumpEventQueue();
        host.uninstall();
        final next = then?.call();
        next?.install(binding.defaultBinaryMessenger.setMockMessageHandler);
        final pixels = Uint8List.fromList([1, 2, 3, 4]);
        answer.complete(FrameData(width: 1, height: 1, bytes: pixels));
        expect((await frame).bytes, pixels);
        // A block is the host's that answered it, whichever host answers now.
        expect(host.taken, hasLength(1));
        expect(next?.taken, next == null ? isNull : isEmpty);
      });
    }

    test('a script replaces the one before', () async {
      final engine = await started();
      host
        ..onRequest((_) => '1')
        ..onRequest((_) => '2');
      expect(await engine.request('m', {}), 2);
    });
  });

  group('a job over the stand-in host', () {
    test('is held as it was started, under ids of the stand-in\'s own, and '
        'ends with the text of the script', () async {
      final engine = await started();
      host.onJob((job) => '{"job":${job.id}}');
      final first = await engine.startJob('export', {
        'out': 'a.mp4',
      }, systemHeld: true);
      final second = await engine.startJob('render', {});
      expect(await first.result, {'job': 1});
      expect(await second.result, {'job': 2});
      expect(host.jobs, [
        (
          handle: 7,
          id: 1,
          method: 'export',
          params: '{"out":"a.mp4"}',
          systemHeld: true,
        ),
        (handle: 7, id: 2, method: 'render', params: '{}', systemHeld: false),
      ]);
    });

    test('is told each word of its hold, and answers as the script '
        'says', () async {
      host.onJob((_) => Completer<String>().future);
      final job = await (await started()).startJob('export', {});
      await expectLater(
        job.systemHeld(),
        throwsA(isA<InternalErrorException>()),
      );
      host.onSystemHeld((word) {
        if (word.held) throw CancelledException(message: 'job ${word.id}');
      });
      await job.systemHeldNoLonger();
      await expectLater(job.systemHeld(), throwsA(isA<CancelledException>()));
      expect(host.systemHeldWords, [
        (id: 1, held: true),
        (id: 1, held: false),
        (id: 1, held: true),
      ]);
    });

    test('hears every report made before its answer, and none after', () async {
      final engine = await started();
      final answer = Completer<String>();
      host.onJob((_) => answer.future);
      final job = await engine.startJob('export', {});
      final heard = job.progress.toList();
      const reports = [
        Progress(done: 1, total: 3, secondsLeft: 2.5),
        Progress(done: 2, total: 3),
      ];
      const late = Progress(done: 3, total: 3);
      await host.reportProgress(job.id + 1, late);
      for (final report in reports) {
        await host.reportProgress(job.id, report);
      }
      answer.complete('{}');
      await job.result;
      await host.reportProgress(job.id, late);
      expect(await heard, reports);
    });

    test('that was never started is told nothing, and nothing waits', () async {
      await host.reportProgress(1, const Progress(done: 1, total: 2));
      final answer = Completer<String>();
      host.onJob((_) => answer.future);
      final job = await (await started()).startJob('export', {});
      final heard = <Progress>[];
      job.progress.listen(heard.add);
      await pumpEventQueue();
      expect((job.id, heard.length), (1, 0));
      host.uninstall();
      await host.reportProgress(1, const Progress(done: 2, total: 2));
      expect(heard, isEmpty);
    });

    test(
      'is cancelled as the script says, and ends as the script says',
      () async {
        final engine = await started();
        final answer = Completer<String>();
        host
          ..onJob((_) => answer.future)
          ..onCancel(
            (id) => answer.completeError(
              CancelledException(message: 'job $id was cancelled'),
            ),
          );
        final job = await engine.startJob('export', {});
        await job.cancel();
        expect(host.cancels, [job.id]);
        await expectLater(
          job.result,
          throwsA(
            isA<CancelledException>().having(
              (failure) => failure.message,
              'message',
              'job 1 was cancelled',
            ),
          ),
        );
      },
    );

    test('another Dart started is found by its own engine alone, and ends '
        'with its script', () async {
      final engine = await started();
      host
        ..onJobs(
          () => [
            (id: 11, handle: 7, method: 'export'),
            (id: 12, handle: 8, method: 'export'),
          ],
        )
        ..onHeldJob((id) => '{"held":$id}');
      final found = (await engine.jobs()).single;
      expect((found.id, found.method), (11, 'export'));
      expect(await found.result, {'held': 11});
    });

    test('of a test that left it running is none of the next one\'s', () async {
      final left = Completer<String>();
      host.onJob((_) => left.future);
      await (await started()).startJob('export', {});
      final next = StandInHost()
        ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
        ..onStart((_) => 7)
        ..onJob((_) => Completer<String>().future);
      final job = await (await started()).startJob('export', {});
      final heard = <Progress>[];
      job.progress.listen(heard.add);
      left.complete('{}');
      await pumpEventQueue();
      await next.reportProgress(job.id, const Progress(done: 1, total: 2));
      expect(heard, const [Progress(done: 1, total: 2)]);
    });

    test('of a host an earlier test started its first job over is refused '
        'the report in words, and waits for nothing', () async {
      host.onJob((_) => Completer<String>().future);
      final job = await _inAZoneThatEnds(
        () async => (await started()).startJob('export', {}),
      );
      await expectLater(
        host.reportProgress(job.id, const Progress(done: 1, total: 2)),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'no job heard the report: reports are heard in the zone the first '
                'job over this host was started in. Install a host in setUp '
                'and not in setUpAll, so each test has its own, and report '
                'where that job was started.',
          ),
        ),
      );
    });

    for (final time in ['first', 'second']) {
      testWidgets('is heard in a test of a widget, the $time of a file as the '
          'other', (tester) async {
        final answer = Completer<String>();
        host.onJob((_) => answer.future);
        final job = await (await started()).startJob('export', {});
        final heard = job.progress.toList();
        await host.reportProgress(job.id, const Progress(done: 1, total: 2));
        answer.complete('{}');
        await job.result;
        expect(await heard, const [Progress(done: 1, total: 2)]);
      });
    }
  });

  group('a preview over the stand-in host', () {
    // The host numbers the previews of a test from 1, and each of these makes one.
    const number = 1;
    final source = PreviewSource(Uint8List.fromList('{"comp":1}'.codeUnits));
    final other = PreviewSource(Uint8List.fromList('{"comp":2}'.codeUnits));

    Future<PreviewController> made() async {
      host.onPreviewCreate(
        (create) =>
            (textureId: 41, feed: PreviewFeed.gpu, width: 270, height: 480),
      );
      return PreviewController.create(
        await started(),
        pixelSize: const Size(540, 960),
      );
    }

    /// A preview whose shows draw what they ask, at the moment of their time in microseconds, and whose stop, and whose
    /// question after the frame last drawn, are answered.
    Future<PreviewController> drawing() async {
      host
        ..onPreviewShow(
          (show) => (
            seconds: show.seconds,
            presentedMicros: (show.seconds * 1000000).round(),
          ),
        )
        ..onPreviewStop((_) {})
        ..onPreviewShown((_) {});
      return made();
    }

    /// Has the preview told to stand at [state], for [error] when it failed.
    Future<void> stands(PreviewState state, [CraftException? error]) =>
        host.reportPreview(
          PreviewReport(
            preview: number,
            status: PreviewStatus(state, error: error),
          ),
        );

    /// Has the preview report the frame at [seconds], drawn at [micros].
    Future<void> drew(double seconds, int micros) => host.reportPreview(
      PreviewReport(
        preview: number,
        shown: (seconds: seconds, presentedMicros: micros),
      ),
    );

    /// How many frames the preview has drawn, as it tells its counts.
    Future<int> drawnBy(PreviewController preview) async {
      await host.reportPreview(
        const PreviewReport(preview: number, stats: PreviewStats()),
      );
      return preview.handle.stats.value.drawn;
    }

    /// Puts a host that answers a start, and nothing else, in the place of the one before.
    void anotherHost() => host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
      ..onStart((_) => 7);

    const noComposition = NotFoundException('1', message: 'no composition 1');

    /// A show of [seconds] that is being drawn until the completer it is drawn by completes.
    (Completer<void>, Future<PreviewShown?>) beingDrawn(
      PreviewController preview,
      double seconds,
    ) {
      final drawn = Completer<void>();
      host.onPreviewShow((show) async {
        if (show.seconds == seconds) {
          await drawn.future;
        }
        return (seconds: show.seconds, presentedMicros: 100);
      });
      return (drawn, preview.show(source, seconds: seconds));
    }

    Matcher isOver(String why) => throwsA(
      isA<InternalErrorException>().having(
        (failure) => failure.message,
        'message',
        'preview-play-ended: the play ended before its first frame was drawn: '
            '$why',
      ),
    );

    test('is the texture, the feed and the size its script answers, and is '
        'asked for on its engine at the size asked', () async {
      final preview = await made();
      expect(
        (preview.handle.textureId, preview.handle.feed),
        (41, PreviewFeed.gpu),
      );
      expect(preview.handle.pixelSize.value, const Size(270, 480));
      expect(
        preview.handle.status.value,
        const PreviewStatus(PreviewState.starting),
      );
      expect(host.previewCreates, [(handle: 7, width: 540, height: 960)]);
    });

    test('answers nothing where a call has no script, and holds every call '
        'all the same', () async {
      final preview = await made();
      await expectUnanswered(preview.show(source, seconds: 1.5));
      final play = preview.play(
        other,
        from: 1,
        framesPerSecond: 24,
        rate: -2,
        until: 3,
        loop: true,
        reportShown: false,
      );
      await expectUnanswered(play);
      await expectUnanswered(play.stop());
      await expectUnanswered(preview.stop());
      await expectUnanswered(preview.currentShown());
      await expectUnanswered(preview.setPixelSize(const Size(20, 10)));
      await expectUnanswered(preview.dispose());
      expect(host.previewShows, [
        (preview: number, source: '{"comp":1}', seconds: 1.5),
      ]);
      expect(host.previewPlays, [
        (
          preview: number,
          source: '{"comp":2}',
          from: 1.0,
          framesPerSecond: 24.0,
          rate: -2.0,
          until: 3.0,
          loop: true,
          reportShown: false,
        ),
      ]);
      expect(host.previewPlayStops, host.previewPlays);
      expect(host.previewStops, [number]);
      expect(host.previewShownCalls, [number]);
      expect(host.previewSizes, [(preview: number, width: 20, height: 10)]);
      expect(host.previewEnds, [number]);
    });

    test('hands each call to its script, and a refusal the script throws '
        'is the call\'s', () async {
      final asked = <Object>[];
      Never refuse(Object call) {
        asked.add(call);
        throw const GpuException('no device', message: 'gpu: no device');
      }

      host
        ..onPreviewShow(refuse)
        ..onPreviewPlay(refuse)
        ..onPreviewStop(refuse)
        ..onPreviewShown(refuse)
        ..onPreviewSize(refuse)
        ..onPreviewEnd(refuse);
      final preview = await made();
      late PreviewPlay play;
      for (final call in <Future<Object?> Function()>[
        () => preview.show(source, seconds: 2),
        () => play = preview.play(source, from: 2, framesPerSecond: 24),
        () => play.stop(),
        preview.stop,
        preview.currentShown,
        () => preview.setPixelSize(const Size(20, 10)),
        preview.dispose,
      ]) {
        await expectLater(
          call(),
          throwsA(
            isA<GpuException>().having(
              (refused) => refused.message,
              'message',
              'gpu: no device',
            ),
          ),
        );
      }
      expect(asked, [
        host.previewShows.single,
        host.previewPlays.single,
        number,
        number,
        number,
        host.previewSizes.single,
        number,
      ]);
    });

    test('answers a show with the frame it drew, of its own source', () async {
      final preview = await drawing();
      final shown = await preview.show(source, seconds: 2.5);
      expect(shown?.source, same(source));
      expect((shown?.seconds, shown?.presentedMicros), (2.5, 2500000));
      expect(preview.handle.shown.value, shown);
      host.onPreviewShow((_) => null);
      expect(await preview.show(other, seconds: 3), isNull);
      expect(preview.handle.shown.value, shown);
    });

    test('a newer request replaces the one waiting, and never the one being '
        'drawn', () async {
      final preview = await drawing();
      final (firstDrawn, first) = beingDrawn(preview, 1);
      final second = preview.show(other, seconds: 2);
      final third = preview.show(other, seconds: 3);
      expect(await second, isNull);
      expect(preview.handle.shown.value, isNull);
      firstDrawn.complete();
      expect((await first)?.source, same(source));
      expect((await third)?.seconds, 3);
      expect(preview.handle.shown.value, await third);
      expect(host.previewShows.map((show) => show.seconds), [1, 2, 3]);
      // The one that was replaced was never drawn.
      await host.reportPreview(
        const PreviewReport(preview: number, stats: PreviewStats(replaced: 1)),
      );
      expect(
        preview.handle.stats.value,
        const PreviewStats(drawn: 2, replaced: 1),
      );
    });

    test('a show asked as the one before it is answered is drawn after the '
        'one that waited for it', () async {
      final preview = await drawing();
      final (firstDrawn, first) = beingDrawn(preview, 1);
      final drawn = <double>[];
      preview.handle.shown.addListener(
        () => drawn.add(preview.handle.shown.value!.seconds),
      );
      final second = preview.show(source, seconds: 2);
      firstDrawn.complete();
      await first;
      await Future.wait([second, preview.show(source, seconds: 3)]);
      expect(drawn, [1, 2, 3]);
    });

    test(
      'a show that is refused leaves its turn to the one that waits',
      () async {
        final preview = await drawing();
        final refused = Completer<PreviewDrawn>();
        host.onPreviewShow(
          (show) => show.seconds == 1
              ? refused.future
              : (seconds: show.seconds, presentedMicros: 100),
        );
        final first = preview.show(source, seconds: 1);
        final second = preview.show(source, seconds: 2);
        final failed = expectLater(first, throwsA(isA<NotFoundException>()));
        refused.completeError(const NotFoundException('1', message: 'no 1'));
        await failed;
        expect((await second)?.seconds, 2);
      },
    );

    test('a play is answered with the moment it started at once its first '
        'frame is in the texture', () async {
      final preview = await drawing();
      final start = Completer<PreviewStarted>();
      host.onPreviewPlay((_) => start.future);
      final playing = preview.play(
        source,
        from: 1.04,
        framesPerSecond: 10,
        rate: 2,
      );
      expect(await preview.currentShown(), isNull);
      start.complete((startMicros: 250));
      final playback = await playing;
      expect((playback.startMicros, playback.from), (250, 1.04));
      final first = await preview.currentShown();
      expect(first?.source, same(source));
      // The frame nearest to where it plays from.
      expect((first?.seconds, first?.presentedMicros), (1.0, 250));
    });

    test('a stop answers the last frame drawn, as does the question after it, '
        'and neither draws one', () async {
      final preview = await drawing();
      host.onPreviewPlay((_) => (startMicros: 250));
      expect(await preview.stop(), isNull);
      await preview.show(other, seconds: 1);
      await preview.play(source, from: 2, framesPerSecond: 10);
      await drew(2.5, 500250);
      final last = await preview.stop();
      expect(last?.source, same(source));
      expect((last?.seconds, last?.presentedMicros), (2.5, 500250));
      expect(await preview.currentShown(), last);
      expect(await preview.stop(), last);
      expect(await drawnBy(preview), 3);
    });

    test('a stop with nothing playing answers the last frame drawn, as it was '
        'told, and waits for none that is being drawn', () async {
      final preview = await drawing();
      final before = await preview.show(other, seconds: 1);
      final (secondDrawn, second) = beingDrawn(preview, 2);
      expect(await preview.stop(), before);
      secondDrawn.complete();
      expect((await second)?.source, same(source));
      expect((await preview.stop())?.seconds, 2);
    });

    test(
      'a stop, and the question after the frame last drawn, answer the one '
      'drawn as they were asked, whatever is drawn before their answer',
      () async {
        final preview = await drawing();
        host.onPreviewPlay((_) => (startMicros: 250));
        await preview.play(source, from: 2, framesPerSecond: 10);
        final first = await preview.currentShown();
        final answered = Completer<void>();
        host
          ..onPreviewStop((_) => answered.future)
          ..onPreviewShown((_) => answered.future);
        final stopping = preview.stop();
        final asking = preview.currentShown();
        await preview.play(other, from: 4, framesPerSecond: 10);
        answered.complete();
        expect(await stopping, first);
        expect(await asking, first);
        expect(first?.source, same(source));
        expect(first?.seconds, 2);
        expect(preview.handle.shown.value, first);
      },
    );

    test('a play that a stop, a newer play, the preview\'s end or the loss of '
        'its surface comes before never starts', () async {
      for (final (why, ends)
          in <(String, Future<void> Function(PreviewController))>[
            ('it was stopped', (preview) => preview.stop()),
            (
              'a newer play replaced it',
              (preview) async {
                host.onPreviewPlay((_) => (startMicros: 9));
                await preview.play(other, from: 4, framesPerSecond: 10);
              },
            ),
            (
              'the preview has ended',
              (preview) {
                host.onPreviewEnd((_) {});
                return preview.dispose();
              },
            ),
            (
              'the platform took the surface',
              (preview) => stands(PreviewState.lost),
            ),
            (
              'the engine has ended',
              (preview) => stands(PreviewState.unavailable),
            ),
          ]) {
        anotherHost();
        final preview = await drawing();
        final start = Completer<PreviewStarted>();
        host.onPreviewPlay((_) => start.future);
        final failed = expectLater(
          preview.play(source, from: 0, framesPerSecond: 10),
          isOver(why),
          reason: why,
        );
        await ends(preview);
        await failed;
        // What its script answers later draws nothing.
        start.complete((startMicros: 250));
        await pumpEventQueue();
        if (why != 'the preview has ended') {
          expect(
            (await preview.currentShown())?.seconds,
            why == 'a newer play replaced it' ? 4 : null,
            reason: why,
          );
        }
      }
    });

    test('a refusal told of an earlier play leaves one that has not started '
        'to its start', () async {
      for (final state in [PreviewState.ready, PreviewState.starting]) {
        anotherHost();
        final preview = await drawing();
        final start = Completer<PreviewStarted>();
        host.onPreviewPlay((_) => start.future);
        final playing = preview.play(source, from: 0, framesPerSecond: 10);
        await stands(state, noComposition);
        start.complete((startMicros: 250));
        expect((await playing).startMicros, 250, reason: '$state');
      }
    });

    test('a loss told of an earlier request leaves a play that has not '
        'started to its own answer', () async {
      final preview = await drawing();
      final start = Completer<PreviewStarted>();
      host.onPreviewPlay((_) => start.future);
      final playing = preview.play(source, from: 0, framesPerSecond: 10);
      await stands(
        PreviewState.lost,
        const GpuException('gone', message: 'gpu: gone'),
      );
      start.complete((startMicros: 250));
      expect((await playing).startMicros, 250);
    });

    test('a refusal that is said to be another request\'s is told, and leaves '
        'the play under way', () async {
      final preview = await drawing();
      host.onPreviewPlay((_) => (startMicros: 250));
      final playing = await preview.play(source, from: 0, framesPerSecond: 10);
      for (final state in [
        PreviewState.ready,
        PreviewState.starting,
        PreviewState.lost,
      ]) {
        await host.reportPreview(
          PreviewReport(
            preview: number,
            status: PreviewStatus(state, error: noComposition),
            endsPlay: false,
          ),
        );
        await pumpEventQueue();
        expect(preview.handle.status.value.state, state);
        expect(preview.handle.status.value.error, isNotNull);
        expect(preview.handle.playback.value, same(playing), reason: '$state');
      }
      // The frame reported next is the play's.
      await drew(0.1, 300);
      expect(preview.handle.shown.value?.source, same(source));
      await stands(PreviewState.ready, noComposition);
      await pumpEventQueue();
      expect(preview.handle.playback.value, isNull);
    });

    test(
      'a refusal for the long job the engine is busy with ends no play',
      () async {
        final preview = await drawing();
        host.onPreviewPlay((_) => (startMicros: 250));
        final playing = await preview.play(
          source,
          from: 0,
          framesPerSecond: 10,
        );
        const busy = BusyException('export', message: 'busy: export');
        await stands(PreviewState.ready, busy);
        await pumpEventQueue();
        expect(preview.handle.status.value.error, isA<BusyException>());
        expect(preview.handle.playback.value, same(playing));
      },
    );

    test('a play is never said to go on once the platform has taken the '
        'surface or the engine has ended', () async {
      final preview = await drawing();
      for (final state in [PreviewState.lost, PreviewState.unavailable]) {
        await expectLater(
          host.reportPreview(
            PreviewReport(
              preview: number,
              status: PreviewStatus(state),
              endsPlay: false,
            ),
          ),
          throwsA(
            isA<ArgumentError>().having(
              (error) => error.message,
              'message',
              startsWith('a play goes on after the refusal of another request'),
            ),
          ),
        );
        expect(preview.handle.status.value.state, PreviewState.starting);
      }
    });

    test(
      'a play that is refused is over to whoever asks for its end',
      () async {
        final preview = await drawing();
        host.onPreviewPlay((_) => throw noComposition);
        await expectLater(
          preview.play(source, from: 0, framesPerSecond: 10),
          throwsA(isA<NotFoundException>()),
        );
        final token = host.callsOf('playPreview').single[1];
        expect(await host.handlers['awaitPlayEnd']!([number, token]), [null]);
      },
    );

    test('a status the preview stands at already is not told again, and ends '
        'the play it ends', () async {
      final preview = await drawing();
      host.onPreviewPlay((_) => (startMicros: 250));
      var told = 0;
      preview.handle.status.addListener(() => told++);
      for (var play = 1; play <= 2; play++) {
        await preview.play(source, from: 0, framesPerSecond: 10);
        // Each is a refusal of its own that reads the same, as an engine's of one missing composition does.
        await stands(
          PreviewState.ready,
          NotFoundException('$number', message: 'no composition $number'),
        );
        await pumpEventQueue();
        expect(preview.handle.playback.value, isNull, reason: 'play $play');
        expect(told, 1, reason: 'play $play');
      }
      // Another refusal is another status.
      await stands(
        PreviewState.ready,
        const NotFoundException('2', message: 'no composition 2'),
      );
      expect(told, 2);
    });

    test('a play that is over draws no frame: what is drawn after it is the '
        'texture\'s own picture, which is told', () async {
      for (final (how, ends)
          in <(String, Future<void> Function(PreviewController))>[
            ('stopped', (preview) => preview.stop()),
            (
              'refused a frame',
              (preview) => stands(PreviewState.ready, noComposition),
            ),
            (
              'refused a frame before one was shown',
              (preview) => stands(PreviewState.starting, noComposition),
            ),
            ('lost', (preview) => stands(PreviewState.lost)),
            (
              'without an engine',
              (preview) => stands(PreviewState.unavailable),
            ),
            (
              'in the place of one that is refused',
              (preview) async {
                host.onPreviewPlay(
                  (_) => throw const GpuException('gone', message: 'gpu: gone'),
                );
                await expectLater(
                  preview.play(other, from: 0, framesPerSecond: 10),
                  throwsA(isA<GpuException>()),
                );
              },
            ),
          ]) {
        anotherHost();
        host.onPreviewPlay((_) => (startMicros: 250));
        final preview = await drawing();
        await preview.play(
          source,
          from: 0,
          framesPerSecond: 10,
          reportShown: false,
        );
        // What is told of the play's, as the newest of the preview's, is asked for before it is over.
        await preview.currentShown();
        await ends(preview);
        await drew(0.1, 300);
        expect(preview.handle.shown.value?.seconds, 0.1, reason: how);
        expect(preview.handle.shown.value?.source, same(source), reason: how);
      }
    });

    test('a report\'s frame is the play\'s while one is under way, and the '
        'texture\'s own picture drawn again after it', () async {
      final preview = await drawing();
      host.onPreviewPlay((_) => (startMicros: 250));
      Future<PreviewSource?> reported(double seconds) async {
        await drew(seconds, 300);
        expect(preview.handle.shown.value?.seconds, seconds);
        return preview.handle.shown.value?.source;
      }

      await preview.play(source, from: 0, framesPerSecond: 10);
      expect(await reported(0.1), same(source));
      await preview.show(other, seconds: 5);
      expect(await reported(0.2), same(source));
      await preview.show(other, seconds: 5);
      await preview.stop();
      expect(await reported(5), same(other));
    });

    test('a play that does not report its frames tells none, and still '
        'answers the newest when asked', () async {
      final preview = await drawing();
      host.onPreviewPlay((_) => (startMicros: 250));
      await preview.play(
        source,
        from: 0,
        framesPerSecond: 10,
        reportShown: false,
      );
      await drew(0.1, 100250);
      expect(preview.handle.shown.value, isNull);
      expect((await preview.currentShown())?.seconds, 0.1);
    });

    test('a preview that has drawn nothing has no frame to report', () async {
      await drawing();
      await expectLater(
        drew(1, 1),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'the preview draws no frame unasked: nothing plays, and nothing '
                'was drawn that it would draw again',
          ),
        ),
      );
    });

    test('ending a preview answers the requests that wait and are being drawn '
        'null, and it is held no more', () async {
      host.onPreviewEnd((_) {});
      final preview = await drawing();
      final (firstDrawn, first) = beingDrawn(preview, 1);
      final second = preview.show(source, seconds: 2);
      final ending = preview.dispose();
      expect(await second, isNull);
      firstDrawn.complete();
      expect(await first, isNull);
      await ending;
      expect(
        preview.handle.status.value,
        const PreviewStatus(PreviewState.disposed),
      );
      await host.reportPreview(
        const PreviewReport(preview: number, size: Size(1, 1)),
      );
      expect(preview.handle.pixelSize.value, const Size(270, 480));
    });

    test('a new size is the one its script answers', () async {
      host.onPreviewSize((asked) => Size(asked.width / 2, asked.height / 2));
      final preview = await made();
      await preview.setPixelSize(const Size(640, 480));
      expect(preview.handle.pixelSize.value, const Size(320, 240));
    });

    test('a report reaches the handle, each part of it and any of them '
        'together', () async {
      const lost = GpuException('surface gone', message: 'gpu: surface gone');
      final preview = await drawing();
      final handle = preview.handle;
      await preview.show(source, seconds: 0.5);
      await host.reportPreview(
        const PreviewReport(
          preview: number,
          status: PreviewStatus(PreviewState.ready),
          shown: (seconds: 0.5, presentedMicros: 50),
          stats: PreviewStats(drawn: 9, replaced: 2, late: 1, renderMillis: 12),
          size: Size(640, 480),
        ),
      );
      expect(handle.status.value, const PreviewStatus(PreviewState.ready));
      expect(handle.shown.value?.presentedMicros, 50);
      // The host counts the frames it drew.
      expect(
        handle.stats.value,
        const PreviewStats(drawn: 2, replaced: 2, late: 1, renderMillis: 12),
      );
      expect(handle.pixelSize.value, const Size(640, 480));
      for (final state in [
        PreviewState.lost,
        PreviewState.unavailable,
        PreviewState.starting,
        PreviewState.ready,
      ]) {
        await stands(state, lost);
        expect(handle.status.value.state, state);
        expect(_told(handle.status.value.error!), _told(lost));
      }
      expect(handle.shown.value?.presentedMicros, 50);
      expect(handle.pixelSize.value, const Size(640, 480));
    });

    test('a report of a preview made in a zone that has ended is refused in '
        'words, and waits for nothing', () async {
      final preview = await _inAZoneThatEnds(made);
      await expectLater(
        stands(PreviewState.ready),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            startsWith('no preview heard the report'),
          ),
        ),
      );
      expect(preview.handle.status.value.state, PreviewState.starting);
    });

    test('a report of a preview the host does not hold is dropped', () async {
      const ready = PreviewStatus(PreviewState.ready);
      await stands(PreviewState.ready);
      final preview = await made();
      await host.reportPreview(
        const PreviewReport(preview: number + 1, status: ready),
      );
      expect(preview.handle.status.value.state, PreviewState.starting);
    });

    test('a report of a preview the host holds while nothing hears the '
        'events is dropped', () async {
      final preview = await made();
      await stands(PreviewState.ready);
      expect(preview.handle.status.value.state, PreviewState.ready);
      // The host keeps holding the preview and stops hearing the events:
      // nothing tells it again until the first listen.
      host.uninstall();
      await stands(PreviewState.lost);
      expect(preview.handle.status.value.state, PreviewState.ready);
    });

    test('a frame of a preview that has ended is no frame to report, and is '
        'dropped', () async {
      host.onPreviewEnd((_) {});
      final preview = await made();
      await preview.dispose();
      await drew(1, 1);
      expect(preview.handle.shown.value, isNull);
    });

    test('a call of a preview the host does not hold is refused as a real host '
        'refuses it', () async {
      final preview = await drawing();
      host.onPreviewPlay((_) => (startMicros: 1));
      final playback = await preview.play(source, from: 0, framesPerSecond: 10);
      final another = StandInHost()
        ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
        ..onPreviewShow((_) => (seconds: 1.0, presentedMicros: 1))
        ..onPreviewPlay((_) => (startMicros: 1))
        ..onPreviewStop((_) {})
        ..onPreviewShown((_) {})
        ..onPreviewSize((_) => const Size(1, 1))
        ..onPreviewEnd((_) {});
      addTearDown(another.uninstall);
      for (final call in <Future<Object?> Function()>[
        () => preview.show(source, seconds: 1),
        () => preview.play(source, from: 0, framesPerSecond: 10),
        playback.stop,
        preview.stop,
        preview.currentShown,
        () => preview.setPixelSize(const Size(2, 2)),
        preview.dispose,
      ]) {
        await expectLater(
          call(),
          throwsA(
            isA<InternalErrorException>().having(
              (refused) => refused.message,
              'message',
              'unknown-preview: no preview is held under id $number',
            ),
          ),
        );
      }
    });

    test('a preview is never reported disposed, for its Dart side alone '
        'disposes of one', () async {
      await expectLater(
        stands(PreviewState.disposed),
        throwsA(
          isA<ArgumentError>().having(
            (error) => error.message,
            'message',
            'a preview is never reported disposed: its Dart side alone '
                'disposes of it',
          ),
        ),
      );
    });
  });

  group('a call the native side refuses', () {
    for (final refusal in _refusals) {
      test('as ${refusal.runtimeType} (${refusal.message}) throws what the '
          'script threw', () async {
        // What the script threw is never what the call throws: it crossed, and was made again from what crossed.
        final thrown = throwsA(
          isA<CraftException>()
              .having(_told, 'what it tells', _told(refusal))
              .having(
                (found) => identical(found, refusal),
                'is the one thrown',
                isFalse,
              ),
        );
        Never refuse(Object? _) => throw refusal;
        final engine = await started();
        host
          ..onRequest(refuse)
          ..onMcp(refuse)
          ..onRecovery(refuse)
          ..onShutDown(refuse)
          ..onFrame(refuse)
          ..onJob(refuse)
          ..onCancel(refuse)
          ..onRunning(() => throw refusal)
          ..onJobs(() => [(id: 99, handle: 7, method: 'export')])
          ..onHeldJob(refuse);
        await expectLater(engine.request('m', {}), thrown);
        await expectLater(engine.mcp('{}'), thrown);
        await expectLater(engine.recovery(), thrown);
        await expectLater(engine.shutDown(), thrown);
        await expectLater(engine.frameBytes({}), thrown);
        final job = await engine.startJob('m', {});
        await expectLater(job.result, thrown);
        await expectLater(job.cancel(), thrown);
        await expectLater(CraftEngine.running(), thrown);
        await expectLater((await engine.jobs()).single.result, thrown);
        host
          ..onJobs(() => throw refusal)
          ..onStart(refuse);
        await expectLater(engine.jobs(), thrown);
        await expectLater(started(), thrown);
      });
    }

    test('is told from a mistake of the test\'s own, which is thrown as it '
        'is', () async {
      final mistake = StateError('a mistake');
      host
        ..onRequest((_) => throw mistake)
        ..onJob((_) => throw mistake);
      final engine = await started();
      await expectLater(engine.request('m', {}), throwsA(same(mistake)));
      await expectLater(
        (await engine.startJob('m', {})).result,
        throwsA(
          isA<InternalErrorException>().having(
            (failure) => failure.message,
            'message',
            endsWith('$mistake'),
          ),
        ),
      );
    });

    test('is refused so later too, when the script takes its time', () async {
      final engine = await started();
      host.onRequest((_) async {
        await pumpEventQueue();
        throw const NotFoundException('it', message: 'gone');
      });
      await expectLater(
        engine.request('m', {}),
        throwsA(isA<NotFoundException>()),
      );
    });
  });

  group('a call nothing answers', () {
    test(
      'is one that was never scripted, and it is held all the same',
      () async {
        final engine = await started();
        await expectUnanswered(engine.request('m', {}));
        await expectUnanswered(engine.mcp('{}'));
        await expectUnanswered(engine.recovery());
        await expectUnanswered(engine.shutDown());
        await expectUnanswered(engine.startJob('m', {}));
        await expectUnanswered(engine.jobs());
        await expectUnanswered(engine.frameBytes({}));
        await expectUnanswered(CraftEngine.running());
        await expectUnanswered(Folders.appDefault());
        expect(
          (
            host.requests.length,
            host.mcpLines.length,
            host.recoveries.length,
            host.shutDowns.length,
            host.frames.length,
          ),
          (1, 1, 1, 1, 1),
        );
      },
    );

    test('is every call once the host is taken away, until one is installed '
        'again', () async {
      host.onRequest((_) => '1');
      final engine = await started();
      expect(await engine.request('m', {}), 1);
      host.uninstall();
      await expectUnanswered(engine.request('m', {}));
      await expectUnanswered(started());
      expect(host.requests, hasLength(1));
      host
        ..uninstall()
        ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
      expect(await (await started()).request('m', {}), 1);
    });
  });

  test('what answers once the host is taken away, as a device does, is asked '
      'for all that a Dart that has just started asks', () async {
    await started();
    host.uninstall();
    await expectLater(
      started(),
      throwsA(
        isA<InternalErrorException>().having(
          (failure) => failure.message,
          'message',
          allOf(startsWith('channel-error'), contains(hostMethods.first)),
        ),
      ),
    );
  });

  test('a host a test has done with is let go of by the collector, though its '
      'session lives as long as the isolate', () async {
    WeakReference<StandInHost> used() {
      final mine = StandInHost()
        ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
        ..onStart((_) => 3);
      return WeakReference(mine);
    }

    final gone = used();
    await started();
    gone.target!.uninstall();
    await collectHard();
    expect(gone.target, isNull);
  });

  for (final another in [false, true]) {
    test('a frame on its way when its host is let go of comes back'
        '${another ? ', and another host has begun since' : ''}', () async {
      final handOn = Completer<void>();
      final pixels = Uint8List.fromList([1, 2, 3, 4]);
      // A binding may hand an answer on later than the host gave it, and only the answer then holds anything of it.
      WeakReference<StandInHost> used() {
        final mine = StandInHost()
          ..install(
            (channel, handler) =>
                binding.defaultBinaryMessenger.setMockMessageHandler(
                  channel,
                  handler == null || !channel.endsWith('.frame')
                      ? handler
                      : (message) => _after(handOn.future, handler(message)!),
                ),
          )
          ..onStart((_) => 3)
          ..onFrame((_) => FrameData(width: 1, height: 1, bytes: pixels));
        return WeakReference(mine);
      }

      final gone = used();
      final frame = (await started()).frameBytes({});
      await pumpEventQueue();
      gone.target!.uninstall();
      await collectHard();
      expect(gone.target, isNull);
      if (another) {
        StandInHost()
          ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
          ..onStart((_) => 4);
        await started();
      }
      handOn.complete();
      expect((await frame).bytes, pixels);
    });
  }

  group('the host installed last', () {
    test('goes on answering when the one before is taken away', () async {
      final earlier = host;
      host = StandInHost()
        ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
        ..onStart((_) => 8)
        ..onRequest((_) => '2');
      earlier.uninstall();
      final engine = await started();
      expect(engine.handle, 8);
      expect(await engine.request('m', {}), 2);
      expect(earlier.starts, isEmpty);
    });

    test('has the channels the one before was given, wherever that was '
        'installed', () {
      final given = <String>{};
      void elsewhere(String channel, Object? handler) =>
          handler == null ? given.remove(channel) : given.add(channel);
      host.install(elsewhere);
      // Every host method's channel, and the three the native side tells Dart on unasked.
      expect(given, hasLength(hostMethods.length + 3));
      StandInHost()
        ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
        ..uninstall();
      expect(given, isEmpty);
    });

    test('hears no report of the one before', () async {
      host.onJob((_) => Completer<String>().future);
      await (await started()).startJob('export', {});
      final earlier = host;
      host = StandInHost()
        ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
        ..onStart((_) => 7)
        ..onJob((_) => Completer<String>().future);
      final job = await (await started()).startJob('export', {});
      final heard = <Progress>[];
      job.progress.listen(heard.add);
      await earlier.reportProgress(job.id, const Progress(done: 1, total: 2));
      await pumpEventQueue();
      expect(heard, isEmpty);
    });

    test('can be the one before, installed again', () async {
      host.onJob((_) => Completer<String>().future);
      await _inAZoneThatEnds(
        () async => (await started()).startJob('export', {}),
      );
      host.install(binding.defaultBinaryMessenger.setMockMessageHandler);
      await host.reportProgress(1, const Progress(done: 1, total: 2));
      final job = await (await started()).startJob('export', {});
      final heard = <Progress>[];
      job.progress.listen(heard.add);
      await host.reportProgress(job.id, const Progress(done: 1, total: 2));
      expect(heard, hasLength(1));
    });
  });

  group('the host answers the bridge as it is defined:', () {
    late List<({String name, bool answersAReply})> defined;

    setUpAll(() => defined = hostMethodsOf('pigeons/bridge.dart'));

    test('every host method and no other', () {
      expect(hostMethods, [for (final method in defined) method.name]);
    });

    test('a reply for each method that answers one', () {
      expect(replyMethods, {
        for (final method in defined)
          if (method.answersAReply) method.name,
      });
    });
  });

  group('an app that imports the main library', () {
    late LibraryElement main;
    late LibraryElement testing;

    setUpAll(() async {
      main = await resolvedLibrary('lib/dart_craft.dart', (found) => found);
      testing = await resolvedLibrary('lib/testing.dart', (found) => found);
    });

    test('has no name of the testing library', () {
      final names = testing.exportNamespace.definedNames2.keys.toSet();
      expect(names, contains('StandInHost'));
      expect(
        names.intersection(main.exportNamespace.definedNames2.keys.toSet()),
        isEmpty,
      );
      expect([
        for (final own in ownLibraries(main))
          if ('${own.uri}'.contains('/testing')) '${own.uri}',
      ], isEmpty);
    });

    /// Whether [element] is no author's. A field and what reads and sets it are marked by whichever of them is
    /// written down.
    bool isInternal(Element element) =>
        element.metadata.hasInternal ||
        switch (element) {
          PropertyAccessorElement(:final variable) =>
            variable.metadata.hasInternal,
          PropertyInducingElement(:final getter?) =>
            getter.metadata.hasInternal,
          _ => false,
        };

    // What speaks the bridge's words is the core's own, whatever its name is: a member that is neither here nor
    // internal is one a plugin's test may come to rest on.
    test('shows an author these names of the testing library, these members of '
        'the host and no other, and none of the rest in its docs', () {
      expect(testing.exportNamespace.definedNames2.keys.toSet(), {
        'FrameCall',
        'HeldEngine',
        'HeldJob',
        'JobCall',
        'McpCall',
        'PreviewCreateCall',
        'PreviewDrawn',
        'PreviewMade',
        'PreviewPlayCall',
        'PreviewReport',
        'PreviewShowCall',
        'PreviewSizeCall',
        'PreviewStarted',
        'RequestCall',
        'SetMockMessageHandler',
        'StandInHost',
        'StartCall',
        'SystemHeldCall',
      });
      final host =
          testing.exportNamespace.definedNames2['StandInHost']! as ClassElement;
      final members = host.children.where((member) => member.isPublic);
      expect(
        {
          for (final member in members)
            if (!isInternal(member)) member.displayName,
        },
        {
          'StandInHost.new',
          'install',
          'uninstall',
          'onDefaultFolders',
          'onStart',
          'onRunning',
          'onRequest',
          'onMcp',
          'onRecovery',
          'onShutDown',
          'onJob',
          'onCancel',
          'onSystemHeld',
          'onJobs',
          'onHeldJob',
          'onFrame',
          'onPreviewCreate',
          'onPreviewShow',
          'onPreviewPlay',
          'onPreviewStop',
          'onPreviewShown',
          'onPreviewSize',
          'onPreviewEnd',
          'reportProgress',
          'reportTask',
          'reportPreview',
          'starts',
          'requests',
          'mcpLines',
          'jobs',
          'frames',
          'cancels',
          'systemHeldWords',
          'recoveries',
          'shutDowns',
          'previewCreates',
          'previewShows',
          'previewPlays',
          'previewPlayStops',
          'previewStops',
          'previewShownCalls',
          'previewSizes',
          'previewEnds',
        },
      );
      expect([
        for (final member in members)
          if (member.metadata.hasInternal &&
              !'${member.documentationComment}'.contains('@nodoc'))
            member.displayName,
      ], isEmpty);
    });

    // A session is the bridge's, as a handler is: a plugin's test names neither, and reads of neither.
    test('reads of no session in the testing library, in a name or in the '
        'words about one', () {
      final words = <String>[];
      // What an author reads of a name besides its own words: the names and types of its parameters, a function type's
      // among them, and what a typedef stands for.
      String typed(DartType type) => switch (type) {
        FunctionType(:final formalParameters, :final returnType) =>
          '${type.getDisplayString()} ${typed(returnType)} '
              '${[for (final parameter in formalParameters) '${parameter.name} ${typed(parameter.type)}'].join(' ')}',
        RecordType(:final namedFields, :final positionalFields) =>
          '${type.getDisplayString()} '
              '${[for (final field in namedFields) '${field.name} ${typed(field.type)}'].join(' ')} '
              '${[for (final field in positionalFields) typed(field.type)].join(' ')}',
        _ => type.getDisplayString(),
      };
      String signature(Element element) => switch (element) {
        ExecutableElement(:final formalParameters) => [
          for (final parameter in formalParameters)
            '${parameter.name} ${typed(parameter.type)}',
        ].join(' '),
        TypeAliasElement(:final aliasedType) => typed(aliasedType),
        _ => '',
      };
      void read(Element element) {
        if (element.isPublic && !isInternal(element)) {
          words.add(
            '${element.displayString()} ${signature(element)} '
            '${element.documentationComment ?? ''}',
          );
          element.children.forEach(read);
        }
      }

      // The library's own words are the first an author reads.
      words.add(testing.documentationComment ?? '');
      testing.exportNamespace.definedNames2.values.forEach(read);
      expect(words, isNot(isEmpty));
      expect([
        for (final said in words)
          if (said.toLowerCase().contains('session')) said,
      ], isEmpty);
    });

    // What the package depends on every app that depends on the package resolves, whatever the app imports, and a test
    // framework pins versions of its own. Pub says what that is.
    test('resolves no test framework, whichever library it imports', () {
      final answer = Process.runSync(
        p.join(
          Platform.environment['FLUTTER_ROOT']!,
          'bin',
          'cache',
          'dart-sdk',
          'bin',
          'dart',
        ),
        ['pub', 'deps', '--json'],
      );
      expect(answer.exitCode, 0, reason: '${answer.stderr}');
      final resolution =
          jsonDecode(answer.stdout as String) as Map<String, Object?>;
      final needs = {
        for (final package
            in (resolution['packages']! as List<Object?>)
                .cast<Map<String, Object?>>())
          package['name']! as String:
              (package['directDependencies']! as List<Object?>).cast<String>(),
      };
      final resolved = <String>{};
      void add(String name) {
        if (resolved.add(name)) {
          needs[name]!.forEach(add);
        }
      }

      add('dart_craft');
      expect(resolved, containsAll(<String>['flutter', 'meta']));
      // Every test framework of Dart's is built on the one, Flutter's among them.
      expect(resolved, isNot(contains('test_api')));
    });

    // An import or an export of what the package does not depend on compiles in its own workspace all the same.
    for (final path in ['lib/dart_craft.dart', 'lib/testing.dart']) {
      test('reaches no test framework and no test through $path', () async {
        final library = path == 'lib/testing.dart' ? testing : main;
        expect([
          for (final reached in reachedBy(library))
            if (reached.uri.scheme == 'package' &&
                !{
                  'dart_craft',
                  'flutter',
                  'meta',
                }.contains(reached.uri.pathSegments.first))
              '${reached.uri}',
        ], isEmpty);
      });
    }
  });

  group('the stand-in is one definition', () {
    const host = 'packages/dart_craft/lib/src/testing/stand_in_host.dart';

    /// What writes a channel's name beside the host: each watches what crosses, and hands it on to the messenger of
    /// the app it runs in.
    const watchers = {
      'packages/dart_craft/example/integration_test/jobs_test.dart',
      'packages/dart_craft/example/tool/hot_restart.dart',
      'packages/dart_craft/test/support/recording_messenger.dart',
    };

    /// The bridge's Dart, which its generator writes from the definition: it names every channel, and calls them.
    const generated = 'packages/dart_craft/lib/src/generated/bridge.g.dart';

    late Map<String, SourceRead> reads;

    setUpAll(() async {
      final root = Directory(p.normalize(p.absolute('..', '..')));
      reads = {
        for (final path in filesOfKind(
          root,
          await filesOf(root, SystemShell()),
          '.dart',
        ))
          path: readOf(File(p.join(root.path, path)).readAsStringSync()),
      };
    });

    test('so no other file of the repository writes a channel\'s name', () {
      expect(
        {
          for (final MapEntry(key: path, value: read) in reads.entries)
            if (read.writesAChannel) path,
        },
        {host, generated, ...watchers},
      );
    });

    test('so no other file of the repository answers the bridge', () {
      expect(
        [
          for (final MapEntry(key: path, value: read) in reads.entries)
            if (read.namesTheBridge && read.answersAChannel) path,
        ],
        [host],
      );
    });

    // What only a host needs is in the libraries an app is built of, beside what it belongs to, and none of them uses
    // it: a bridge made anew in an app would lose its jobs.
    test('and what only it needs is called by no library of an app', () {
      expect([
        for (final MapEntry(key: path, value: read) in reads.entries)
          if (path.startsWith('packages/dart_craft/lib/') && path != host)
            for (final name in {
              'startBridgeAnew',
              'reportOf',
              'cLibraryMalloc',
            }.intersection(read.called))
              '$path calls $name',
      ], isEmpty);
      expect(
        reads[host]!.called,
        containsAll(<String>['startBridgeAnew', 'reportOf', 'cLibraryMalloc']),
      );
    });

    // A preview report is made by the preview's host and by the bridge that reads it, and by the
    // one test that stands at the host's raw door for what no real preview tells. Every stand is
    // listed with its reason; an entry no file holds any more is stale, and the test fails on it.
    const reportHolders = {
      host:
          'the host, which builds each report of what its own preview drew and told, and the '
          'failure only its raw door tells',
      generated:
          "the bridge's own Dart, which its generator writes from the definition: it reads every "
          'message and hands its report on to whatever listens',
      'packages/dart_craft/test/preview_test.dart':
          'the raw door of what no real preview says: this test builds the message as the '
          'native side would tell it, and hands it to the host\'s own door',
    };

    test('so no other file of the repository makes a preview report', () {
      expect({
        for (final MapEntry(key: path, value: read) in reads.entries)
          if (read.makesPreviewReports) path,
      }, reportHolders.keys.toSet());
    });

    for (final (what, source) in [
      (
        'a preview answered with its own message',
        'm.setMockMessageHandler(channelPrefix, (b) => PreviewMessage(textureId: 1));',
      ),
      (
        'a status told as the native side tells it',
        'final report = PreviewStatusMessage(state: s);',
      ),
      (
        'a drawn frame told as the native side tells it',
        'final report = PreviewShownMessage(token: t);',
      ),
      (
        'a call answered as the native side answers it',
        'final report = PreviewAnswerMessage(released: []);',
      ),
      (
        'a whole event told as the native side tells it',
        'final report = PreviewEventMessage(preview: 1);',
      ),
      (
        'the statistics told as the native side tells them',
        'final report = PreviewStatsMessage(drawn: 1);',
      ),
      (
        'the report of a failure',
        'final report = pigeonMethodCodec.encodeErrorEnvelope(code: "gone");',
      ),
      (
        'the stream of reports handed to a bridge',
        'CraftBridge(previewEvents: () => stream);',
      ),
      (
        'the stream of reports handed to a bridge under another name',
        'CraftBridge(events: previewEvents);',
      ),
      (
        "a message's constructor handed over as a value",
        'final make = PreviewShownMessage.new;',
      ),
      (
        "a preview's call answered by name in another package's host",
        'host.handlers["showPreview"] = (a) => r;',
      ),
      (
        'a message built with new',
        'final report = new PreviewShownMessage(token: t);',
      ),
      (
        'a message built with const',
        'final report = const PreviewStatusMessage(state: s);',
      ),
      (
        'a message told by a factory of its own type',
        'final report = PreviewEventMessage.decode([1]);',
      ),
      (
        'a factory of a message handed over as a value',
        'final make = PreviewEventMessage.decode;',
      ),
      (
        'the failure envelope handed over as a value',
        'give(encodeErrorEnvelope);',
      ),
      (
        "a preview's answer filled on the host reached along a chain",
        'rig.host.handlers["sizePreview"] = (a) => r;',
      ),
      (
        "a preview's answer filled in a cascade on the host",
        'host..handlers["shownPreview"] = (a) => r;',
      ),
      (
        "a preview's answer filled on a host that may stand absent",
        'host?.handlers["playPreview"] = (a) => r;',
      ),
      (
        "a preview's answer filled null-aware on the map itself",
        'host.handlers?["stopPreview"] = (a) => r;',
      ),
      (
        "a preview's answer filled null-aware on a map reached along a chain",
        'rig.host.handlers?["sizePreview"] = (a) => r;',
      ),
      (
        "a preview's answer filled null-aware under a key written in two pieces",
        "host.handlers?['show' 'Preview'] = (a) => r;",
      ),
      (
        "a preview's answer filled under a key written in two pieces",
        "host.handlers['show' 'Preview'] = (a) => r;",
      ),
      (
        "a preview's answer left in by putIfAbsent",
        'handlers.putIfAbsent("showPreview", () => (a) => r);',
      ),
      (
        "a preview's answer brought in by update",
        'host.handlers.update("endPreview", (_) => (a) => r);',
      ),
      (
        "a preview's answer filled whole by addAll",
        'host.handlers.addAll({"createPreview": (a) => r});',
      ),
      (
        "a preview's answer added whole by addEntries",
        'host.handlers.addEntries([MapEntry("stopPreview", (a) => r)]);',
      ),
    ]) {
      test('a preview report is found in $what', () {
        expect(readOf('void f() { $source }').makesPreviewReports, isTrue);
      });
    }

    // A prefix a source imported is the only distance a report name can stand at and still build:
    // every one of these is the same act a line further down, told across that distance.
    for (final (what, source) in [
      (
        'a message built through an import prefix',
        "import 'bridge.g.dart' as bridge;\n"
            'void f() { final report = bridge.PreviewShownMessage(token: t); }',
      ),
      (
        'a message built with new through an import prefix',
        "import 'bridge.g.dart' as bridge;\n"
            'void f() { final report = new bridge.PreviewStatsMessage(drawn: 1); }',
      ),
      (
        'a message told by a factory through an import prefix',
        "import 'bridge.g.dart' as bridge;\n"
            'void f() { final report = bridge.PreviewEventMessage.decode([1]); }',
      ),
      (
        'a factory of a message through an import prefix handed over',
        "import 'bridge.g.dart' as bridge;\n"
            'void f() { final make = bridge.PreviewEventMessage.decode; }',
      ),
    ]) {
      test('a preview report is found in $what', () {
        expect(readOf(source).makesPreviewReports, isTrue);
      });
    }

    test('a library that only reads the messages makes no report', () {
      expect(
        readOf(
          'PreviewState read(PreviewStatusMessage message) => message.state;',
        ).makesPreviewReports,
        isFalse,
      );
    });

    // Every way of meeting these names that reads instead of writes. The last one is the
    // limitation the rule says of itself: keys made in another source and handed whole arrive as
    // a name this text cannot see through.
    for (final (where, source) in [
      (
        'in a generic argument naming the message',
        'final Stream<PreviewEventMessage> events = empty;',
      ),
      ('in an is test', 'void tell(x) { if (x is PreviewEventMessage) {} }'),
      ('in an as cast', 'final held = x as PreviewEventMessage;'),
      ('in a member read of that name', 'final held = report.PreviewMessage;'),
      (
        'in the report stream read off its bridge',
        'final stream = bridge.previewEvents;',
      ),
      (
        'in an import that shows the name',
        "import 'bridge.g.dart' show PreviewMessage;\nvoid f() {}",
      ),
      (
        'in a doc comment naming it',
        '/// See [PreviewMessage] and [bridge.PreviewEventMessage.decode].'
            '\nvoid f() {}',
      ),
      (
        "in the message's own definition",
        'class PreviewMessage {\n'
            '  PreviewMessage({required int textureId});\n'
            '  int get textureId => 0;\n'
            '}',
      ),
      (
        'in an answer read from the host map',
        'void f() { final answer = host.handlers["showPreview"]; }',
      ),
      (
        'in an answer taken out again',
        'void f() { handlers.remove("showPreview"); }',
      ),
      (
        'in another call keyed null-aware on the map itself',
        'void f() { host.handlers?["otherPreview"] = (a) => r; }',
      ),
      (
        'in the same word keyed in another map',
        'void f() { state["endPreview"] = (a) => r; '
            'state.addAll({"endPreview": (a) => r}); }',
      ),
      (
        'in a map made elsewhere and handed whole',
        'void f() { host.handlers.addAll(made); }',
      ),
    ]) {
      test('no report is made $where', () {
        expect(readOf(source).makesPreviewReports, isFalse);
      });
    }

    for (final (what, source) in [
      ('in one text', "final name = 'dev.flutter.${bridgeWords}Api.m';"),
      (
        'in two',
        "final name = 'dev.flutter.pigeon.' "
            "'${bridgeWords.replaceFirst('pigeon.', '')}Api.m';",
      ),
      ('around a name', "final n = 'dev.flutter.${bridgeWords}Api.\$m';"),
      (
        'in two, one of them around a name',
        "final n = 'dev.flutter.pigeon.' 'dart_craft.\$api.m';",
      ),
      ('in a sum', "final n = 'dev.flutter.pigeon.' + ('dart_craft.' + m);"),
      ('in a part', "final n = 'dev.flutter.\${'pigeon'}.dart_craft.Api.m';"),
    ]) {
      test('a channel\'s name is found written $what', () {
        expect(readOf(source).writesAChannel, isTrue);
        expect(readOf(source).namesTheBridge, isTrue);
        expect(readOf(source).answersAChannel, isFalse);
      });
    }

    for (final source in [
      r"m.setMockMessageHandler('${channelPrefix}m', null);",
      'm.setMockMethodCallHandler(MethodChannel(name, pigeonMethodCodec), f);',
      'm.setMockDecodedMessageHandler(of(CraftBridgeApi()), f);',
      'm.setMockStreamHandler(EventChannel(name, pigeonMethodCodec), h);',
      'm.allMessagesHandler = (c, _, _) => c == channelPrefix ? f() : null;',
      'final set = m.setMockMessageHandler; set(channelPrefix, f);',
      'TestDefaultBinaryMessenger(m, outboundHandlers: {channelPrefix: f});',
      'second(m.setMockMessageHandler); final c = channelPrefix;',
    ]) {
      test('a second host is found in $source', () {
        final found = readOf('void second() { $source }');
        expect(found.namesTheBridge, isTrue);
        expect(found.answersAChannel, isTrue);
      });
    }

    test('a test that stands the one host in is no second', () {
      final found = readOf(
        'void one() => host.install(b.defaultBinaryMessenger.setMockMessageHandler);',
      );
      expect(found.namesTheBridge, isFalse);
      expect(found.answersAChannel, isFalse);
    });
  });

  test('the README shows a host test of ten lines, the one of '
      'readme_example_test.dart, whole', () {
    final example = File('test/readme_example_test.dart').readAsStringSync();
    expect(
      File('README.md').readAsStringSync().contains('```dart\n$example```\n'),
      isTrue,
      reason: 'a code block of the README is not readme_example_test.dart',
    );
    final lines = LineSplitter.split(example).toList();
    final first = lines.indexWhere((line) => line.startsWith('  test('));
    final last = lines.indexOf('  });');
    expect(last - first + 1, 10);
  });
}
