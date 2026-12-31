// The plugin's own transport in front of the core's stand-in host: each of its members is the core's, so what it is
// given is what crosses, and what the native side answers is what it answers.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:dart_craft/testing.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/core_transport.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final TestWidgetsFlutterBinding binding =
      TestWidgetsFlutterBinding.ensureInitialized();
  late StandInHost host;

  setUp(() {
    host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
      ..onStart((_) => 7);
  });

  tearDown(() => host.uninstall());

  group('a start', () {
    test('names the plugin\'s noun, the platform\'s own folders and a GPU, and '
        'answers the handle the native side gave', () async {
      expect((await CoreTransport.start()).handle, 7);
      expect(host.starts, <StartCall>[
        (noun: 'effects', folders: null, gpu: GpuChoice.preferred),
      ]);
    });

    test('carries the folders and the GPU choice it is given', () async {
      const Folders folders = Folders(
        container: '/c',
        config: '/c/config',
        cache: '/c/cache',
        models: '/c/models',
        staged: '/c/staged',
        fonts: <String>['/f'],
      );
      await CoreTransport.start(folders: folders, gpu: GpuChoice.cpuOnly);
      expect(host.starts, <StartCall>[
        (noun: 'effects', folders: folders, gpu: GpuChoice.cpuOnly),
      ]);
    });

    test('the native side refuses fails as the native side refused it', () {
      host.onStart(
        (_) => throw const IoException('/c: read-only', message: 'no start'),
      );
      expect(CoreTransport.start(), throwsA(isA<IoException>()));
    });

    test('and a listing of what runs never reach the host where the package '
        'registers no engine', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      host.onRunning(() => <HeldEngine>[(handle: 7, noun: 'effects')]);
      await expectLater(
        CoreTransport.start(),
        throwsA(isA<UnsupportedException>()),
      );
      await expectLater(
        CoreTransport.running(),
        throwsA(isA<UnsupportedException>()),
      );
      expect(host.starts, isEmpty);
    });
  });

  test('the running engines are the plugin\'s own, each called by the handle '
      'it runs under', () async {
    host
      ..onRunning(
        () => <HeldEngine>[
          (handle: 3, noun: 'film'),
          (handle: 4, noun: 'effects'),
          (handle: 5, noun: 'effects'),
        ],
      )
      ..onRequest((RequestCall request) => '${request.handle}');
    final List<CoreTransport> found = await CoreTransport.running();
    expect(
      <int>[for (final CoreTransport engine in found) engine.handle],
      <int>[4, 5],
    );
    expect(await found.last.request('exec', <String, Object?>{}), 5);
  });

  group('a call', () {
    test('of request crosses as the method and its parameters, and the reply '
        'comes back read', () async {
      host.onRequest((_) => '{"comp":3}');
      final CoreTransport transport = await CoreTransport.start();
      expect(
        await transport.request('exec', <String, Object?>{
          'command': 'comp.new',
          'fps': 24.0,
        }),
        <String, Object?>{'comp': 3},
      );
      expect(host.requests, <RequestCall>[
        (handle: 7, method: 'exec', params: '{"command":"comp.new","fps":24}'),
      ]);
    });

    test('of mcp crosses as the line it is, and the line answered comes back '
        'as it is, or none', () async {
      host.onMcp(
        (McpCall call) => call.line == '{ "id": 1 }' ? '{ "id": 1.0 }' : null,
      );
      final CoreTransport transport = await CoreTransport.start();
      expect(await transport.mcp('{ "id": 1 }'), '{ "id": 1.0 }');
      expect(await transport.mcp('{}'), isNull);
      expect(host.mcpLines, <McpCall>[
        (handle: 7, line: '{ "id": 1 }'),
        (handle: 7, line: '{}'),
      ]);
    });

    test('of mcpJson crosses as the one writer writes it, and its reply is '
        'parsed again by the caller\'s second parse', () async {
      host.onMcp((_) => '{"result":"[1]"}');
      final CoreTransport transport = await CoreTransport.start();
      final Map<String, Object?> message = <String, Object?>{'id': 2.0};
      expect(await transport.mcpJson(message), <String, Object?>{
        'result': '[1]',
      });
      expect(
        await transport.mcpJson(
          message,
          thenParse: (Object? reply) => <Object?>['parsed', reply],
        ),
        <Object?>[
          'parsed',
          <String, Object?>{'result': '[1]'},
        ],
      );
      expect(host.mcpLines, <McpCall>[
        (handle: 7, line: '{"id":2}'),
        (handle: 7, line: '{"id":2}'),
      ]);
    });

    test('of frame in each layout and of frameImage crosses as its parameters, '
        'and the frame comes back as data in the layout asked for and as an '
        'image', () async {
      final Uint8List pixels = Uint8List.fromList(
        List<int>.generate(24, (int index) => index),
      );
      host.onFrame((_) => FrameData(width: 3, height: 2, bytes: pixels));
      final CoreTransport transport = await CoreTransport.start();
      final FrameData data = await transport.frame(<String, Object?>{
        'time': 1.0,
      }, FrameLayout.bgra8Premultiplied);
      expect((data.width, data.height), (3, 2));
      expect(data.bytes, pixels);
      expect(data.layout, FrameLayout.bgra8Premultiplied);
      final FrameData straight = await transport.frame(<String, Object?>{
        'time': 3.0,
      }, FrameLayout.rgba8Straight);
      expect(straight.bytes, pixels);
      expect(straight.layout, FrameLayout.rgba8Straight);
      expect(
        (await transport.frame(<String, Object?>{}, FrameLayout.png)).layout,
        FrameLayout.png,
      );
      final ui.Image image = await transport.frameImage(<String, Object?>{
        'time': 2.5,
      });
      addTearDown(image.dispose);
      expect((image.width, image.height), (3, 2));
      expect(host.frames, <FrameCall>[
        (
          handle: 7,
          params: '{"time":1}',
          layout: FrameLayout.bgra8Premultiplied,
        ),
        (handle: 7, params: '{"time":3}', layout: FrameLayout.rgba8Straight),
        (handle: 7, params: '{}', layout: FrameLayout.png),
        (
          handle: 7,
          params: '{"time":2.5}',
          layout: FrameLayout.bgra8Premultiplied,
        ),
      ]);
    });

    test('of recovery answers the report of its engine, and ends '
        'nothing', () async {
      const Recovery report = Recovery(
        removed: <String>['/c/a.mp4'],
        untouched: <String>[],
        refused: <RecoveryNote>[],
        failed: <RecoveryNote>[RecoveryNote(path: '/c/b', reason: 'busy')],
        journal: <String>[],
      );
      host
        ..onRecovery((_) => report)
        ..onShutDown((_) {});
      final Recovery answered = await (await CoreTransport.start()).recovery();
      expect(answered.removed, report.removed);
      expect(answered.failed, report.failed);
      expect(host.recoveries, <int>[7]);
      expect(host.shutDowns, isEmpty);
    });

    test('of shutDown crosses the engine\'s handle, each time it is '
        'called', () async {
      host.onShutDown((_) {});
      final CoreTransport transport = await CoreTransport.start();
      await transport.shutDown();
      await transport.shutDown();
      expect(host.shutDowns, <int>[7, 7]);
    });

    test(
      'the native side refuses fails as the native side refused it',
      () async {
        Never refuse(Object? _) => throw const CommandFailedException(
          'layer.new',
          'no composition',
          step: 2,
          message: 'step 2 failed',
        );
        host
          ..onRequest(refuse)
          ..onMcp(refuse)
          ..onRecovery(refuse)
          ..onFrame(refuse)
          ..onShutDown(refuse);
        final Matcher refused = throwsA(
          isA<CommandFailedException>()
              .having((CommandFailedException e) => e.step, 'step', 2)
              .having(
                (CommandFailedException e) => e.command,
                'command',
                'layer.new',
              )
              .having(
                (CommandFailedException e) => e.message,
                'message',
                'step 2 failed',
              ),
        );
        final CoreTransport transport = await CoreTransport.start();
        await expectLater(
          transport.request('run', <String, Object?>{}),
          refused,
        );
        await expectLater(transport.mcp('{}'), refused);
        await expectLater(transport.mcpJson(null), refused);
        await expectLater(transport.recovery(), refused);
        for (final FrameLayout layout in FrameLayout.values) {
          await expectLater(
            transport.frame(<String, Object?>{}, layout),
            refused,
          );
        }
        await expectLater(transport.frameImage(<String, Object?>{}), refused);
        await expectLater(transport.shutDown(), refused);
      },
    );
  });

  test('the words of the engine\'s background tasks are the core engine\'s, '
      'and no other engine\'s', () async {
    final CoreTransport transport = await CoreTransport.start();
    final List<TaskEvent> heard = <TaskEvent>[];
    transport.tasks.listen(heard.add);
    // The bound is given to the native side before it is listened to.
    await pumpEventQueue();
    await host.reportTask(8, const TasksMissed());
    await host.reportTask(7, const TaskLanded(<String, Object?>{'id': 't'}));
    await host.reportTask(7, const TasksMissed());
    await pumpEventQueue();
    expect(heard, <Matcher>[
      // A listener's first word, as it listens: it heard nothing of what landed before.
      isA<TasksMissed>(),
      isA<TaskLanded>().having(
        (TaskLanded word) => word.record,
        'record',
        <String, Object?>{'id': 't'},
      ),
      isA<TasksMissed>(),
    ]);
  });

  group('a job', () {
    test('is started as the method and its parameters, reports how far it has '
        'got, and ends with its answer', () async {
      final Completer<String> answer = Completer<String>();
      host.onJob((_) => answer.future);
      final CoreTransport transport = await CoreTransport.start();
      final EngineJob job = await transport.startJob(
        'export',
        <String, Object?>{'out': 'a.mp4'},
        systemHeld: true,
      );
      expect(job.method, 'export');
      final Future<List<Progress>> heard = job.progress.toList();
      const Progress half = Progress(done: 120, total: 240, secondsLeft: 2);
      await host.reportProgress(job.id, half);
      answer.complete('{"file":"a.mp4"}');
      expect(await job.result, <String, Object?>{'file': 'a.mp4'});
      expect(await heard, <Progress>[half]);
      expect(host.jobs, <JobCall>[
        (
          handle: 7,
          id: job.id,
          method: 'export',
          params: '{"out":"a.mp4"}',
          systemHeld: true,
        ),
      ]);
    });

    test('takes the words of the system\'s hold by its own id', () async {
      host
        ..onJob((_) => Completer<String>().future)
        ..onSystemHeld((_) {});
      final CoreTransport transport = await CoreTransport.start();
      final EngineJob job = await transport.startJob(
        'export',
        <String, Object?>{},
      );
      expect(host.jobs.single.systemHeld, isFalse);
      await job.systemHeld();
      await job.systemHeldNoLonger();
      expect(host.systemHeldWords, <SystemHeldCall>[
        (id: job.id, held: true),
        (id: job.id, held: false),
      ]);
    });

    test('is cancelled by its own id, and ends as the native side ends '
        'it', () async {
      final Completer<String> answer = Completer<String>();
      host
        ..onJob((_) => answer.future)
        ..onCancel(
          (_) => answer.completeError(
            const CancelledException(message: 'cancelled'),
          ),
        );
      final CoreTransport transport = await CoreTransport.start();
      final EngineJob job = await transport.startJob(
        'export',
        <String, Object?>{},
      );
      await job.cancel();
      expect(host.cancels, <int>[job.id]);
      await expectLater(job.result, throwsA(isA<CancelledException>()));
    });

    test('the native side holds is found by its own engine, and ends with its '
        'answer', () async {
      host
        ..onJobs(
          () => <HeldJob>[
            (id: 11, handle: 7, method: 'export'),
            (id: 12, handle: 8, method: 'export'),
            (id: 13, handle: 7, method: 'template.render'),
          ],
        )
        ..onHeldJob((int id) => '$id');
      final List<EngineJob> jobs = await (await CoreTransport.start()).jobs();
      expect(
        <(int, String)>[for (final EngineJob job in jobs) (job.id, job.method)],
        <(int, String)>[(11, 'export'), (13, 'template.render')],
      );
      expect(await jobs.last.result, 13);
    });

    test('of startPreview makes a preview of the engine at the size it is '
        'given', () async {
      host.onPreviewCreate(
        (_) => (textureId: 41, feed: PreviewFeed.gpu, width: 160, height: 90),
      );
      final CoreTransport transport = await CoreTransport.start();
      final PreviewController preview = await transport.startPreview(
        pixelSize: const ui.Size(320, 180),
      );
      expect(preview.handle.textureId, 41);
      expect(preview.handle.pixelSize.value, const ui.Size(160, 90));
      expect(host.previewCreates, <PreviewCreateCall>[
        (handle: 7, width: 320, height: 180),
      ]);
    });

    test(
      'of startPreview the native side refuses fails as it refused it',
      () async {
        host.onPreviewCreate(
          (_) => throw const UnsupportedException(
            'no preview',
            message: 'unsupported: no preview',
          ),
        );
        final CoreTransport transport = await CoreTransport.start();
        await expectLater(
          transport.startPreview(pixelSize: const ui.Size(320, 180)),
          throwsA(isA<UnsupportedException>()),
        );
      },
    );
  });
}
