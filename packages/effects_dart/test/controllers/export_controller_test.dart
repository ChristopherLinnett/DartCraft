// The export controller over a stand-in engine: every stage is reached and observable, the
// engine's end is the controller's end, a cancel is the job's cancel, and nothing is deleted here.

import 'dart:async';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/engine_life.dart';
import '../support/expectations.dart';

/// A controller over the harness's document, with every status it showed.
final class Rig {
  Rig() {
    controller = ExportController(h.document);
    controller.status.addListener(() => seen.add(controller.status.value));
  }

  final Harness h = Harness();
  late final ExportController controller;

  /// Every status the controller showed, in order, from the first it changed to.
  final List<ExportStatus> seen = <ExportStatus>[];

  StandInJob get job => h.transport.life.jobs.last;

  /// Starts the export an app asks for.
  Future<ExportStatus> start({
    String output = 'out.mp4',
    Map<String, Object?> extra = const <String, Object?>{},
    bool systemHeld = false,
  }) => controller.start(
    comp: const ItemReference.number(1),
    output: output,
    format: RenderQueueAddFormat.h264,
    extra: extra,
    systemHeld: systemHeld,
  );

  /// Holds the answer to every start from now on until what it answers is completed.
  Completer<void> holdStarts() {
    final Completer<void> starts = Completer<void>();
    h.transport.life.startsWhen = starts.future;
    return starts;
  }

  /// Calls [act] once, as a listener of the status, when it is first told [stage].
  void whenTold(ExportStage stage, void Function() act) {
    bool acted = false;
    controller.status.addListener(() {
      if (!acted && controller.status.value.stage == stage) {
        acted = true;
        act();
      }
    });
  }

  List<ExportStage> get stages => <ExportStage>[
    for (final ExportStatus status in seen) status.stage,
  ];
}

void main() {
  late Rig rig;

  setUp(() async {
    rig = Rig();
    await settle();
  });

  test('before any export it is idle, with nothing shown of one', () {
    expect(rig.controller.status.value, ExportStatus.idle);
    expect(rig.controller.status.value.isActive, isFalse);
  });

  test('an export that completes passes starting and running with progress '
      'to done, and answers what the engine answered', () async {
    final Future<ExportStatus> ended = rig.start();
    expect(
      rig.controller.status.value,
      const ExportStatus(stage: ExportStage.starting, output: 'out.mp4'),
    );
    await settle();
    expect(rig.job.method, 'export');
    expect(rig.job.params, <String, Object?>{
      'comp': const ItemReference.number(1),
      'output': 'out.mp4',
      'format': RenderQueueAddFormat.h264,
    });
    expect(rig.controller.status.value.stage, ExportStage.running);
    expect(rig.controller.status.value.jobId, rig.job.id);
    expect(rig.controller.status.value.progress, isNull);
    expect(rig.controller.status.value.isActive, isTrue);

    rig.job.report(12, 30, secondsLeft: 1.5);
    expect(
      rig.controller.status.value.progress,
      const Progress(done: 12, total: 30, secondsLeft: 1.5),
    );
    rig.job.report(30, 30);
    rig.job.finish(<String, Object?>{'frames': 30});
    final ExportStatus status = await ended;

    expect(status, rig.controller.status.value);
    expect(status.stage, ExportStage.done);
    expect(status.result, <String, Object?>{'frames': 30});
    expect(status.progress, const Progress(done: 30, total: 30));
    expect(status.failure, isNull);
    expect(status.output, 'out.mp4');
    expect(status.isActive, isFalse);
    expect(rig.stages, <ExportStage>[
      ExportStage.starting,
      ExportStage.running,
      ExportStage.running,
      ExportStage.running,
      ExportStage.done,
    ]);
  });

  test('an export the engine fails is failed, with its typed failure, '
      'and the answer is not a throw', () async {
    final Future<ExportStatus> ended = rig.start();
    await settle();
    rig.job.report(3, 30);
    const CommandFailedException failure = CommandFailedException(
      'export',
      'the output is outside the container',
      message: 'export: the output is outside the container',
    );
    rig.job.fail(failure);
    final ExportStatus status = await ended;
    expect(status.stage, ExportStage.failed);
    expect(status.failure, failure);
    expect(status.progress, const Progress(done: 3, total: 30));
    expect(status.result, isNull);
  });

  test('a failure that is no CraftException is typed in this package\'s '
      'words', () async {
    final Future<ExportStatus> ended = rig.start();
    await settle();
    rig.job.fail(StateError('boom'));
    final ExportStatus status = await ended;
    expect(status.stage, ExportStage.failed);
    expect(
      status.failure,
      internalError(
        'an export failed with StateError, which is no CraftException: '
        'Bad state: boom',
      ),
    );
  });

  test('a cancel stops the job, and the export ends as cancelled with the '
      'progress it had, and no failure', () async {
    final Future<ExportStatus> ended = rig.start();
    await settle();
    rig.job.report(5, 30);
    await rig.controller.cancel();
    final ExportStatus status = await ended;
    expect(rig.job.cancels, 1);
    expect(status.stage, ExportStage.cancelled);
    expect(status.failure, isNull);
    expect(status.progress, const Progress(done: 5, total: 30));
    expect(rig.controller.status.value, status);
  });

  test('a cancel asked twice is safe: the job is told twice, and the export '
      'ends once, as cancelled', () async {
    final Future<ExportStatus> ended = rig.start();
    await settle();
    await Future.wait(<Future<void>>[
      rig.controller.cancel(),
      rig.controller.cancel(),
    ]);
    expect((await ended).stage, ExportStage.cancelled);
    expect(rig.job.cancels, 2);
    expect(rig.stages, <ExportStage>[
      ExportStage.starting,
      ExportStage.running,
      ExportStage.cancelled,
    ]);
  });

  test('a cancel the engine could not be told is thrown, and the export goes '
      'on to its own end', () async {
    final Future<ExportStatus> ended = rig.start();
    await settle();
    const IoException untold = IoException('x', message: 'cannot be told');
    rig.job.cancelFailure = untold;
    await expectLater(rig.controller.cancel(), throwsA(same(untold)));
    expect(rig.controller.status.value.stage, ExportStage.running);
    rig.job.finish(<String, Object?>{});
    expect((await ended).stage, ExportStage.done);
  });

  test('a job that ends as cancelled though nobody cancelled it here, as one '
      'does whose engine ended, is cancelled', () async {
    final Future<ExportStatus> ended = rig.start();
    await settle();
    rig.job.fail(const CancelledException(message: 'the engine ended'));
    expect((await ended).stage, ExportStage.cancelled);
  });

  test('a cancel that reaches a job whose answer is settled ends nothing: the '
      'export ends as the job answered, done with its answer', () async {
    final Future<ExportStatus> ended = rig.start();
    await settle();
    rig.job.report(30, 30);
    // The job had settled its answer before the cancel came, so the cancel finds nothing to
    // stop: the controller ends the export as it is told and decides nothing of its own.
    final StandInJob job = rig.job;
    job.settled = () => job.finish(<String, Object?>{'frames': 30});
    await rig.controller.cancel();
    expect(rig.job.cancels, 1);
    final ExportStatus status = await ended;
    expect(status.stage, ExportStage.done);
    expect(status.failure, isNull);
    expect(status.result, <String, Object?>{'frames': 30});
    expect(rig.controller.status.value, status);
  });

  test('a cancel that reaches a job the engine has failed ends nothing: the '
      'export ends failed, with the engine\'s failure', () async {
    final Future<ExportStatus> ended = rig.start();
    await settle();
    rig.job.report(12, 30);
    // The engine's own failure stands over a cancel, so it is what the controller is told.
    const IoException failure = IoException(
      'the disk is full',
      message: 'io: the disk is full',
    );
    final StandInJob job = rig.job;
    job.settled = () => job.fail(failure);
    await rig.controller.cancel();
    expect(rig.job.cancels, 1);
    final ExportStatus status = await ended;
    expect(status.stage, ExportStage.failed);
    expect(status.failure, failure);
    expect(status.result, isNull);
    expect(rig.controller.status.value, status);
  });

  test(
    'a file that stands at the output of an export told as cancelled is '
    'left there: the controller invents no failure and deletes nothing',
    () async {
      final Directory folder = Directory.systemTemp.createTempSync('export-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final String output = '${folder.path}/out.mp4';
      final Future<ExportStatus> ended = rig.start(output: output);
      await settle();
      rig.job.report(30, 30);
      // What a cancelled export wrote the parent has deleted before the job ends, so a file there is
      // another's: one the export never wrote over, or one another export has finished there. The
      // controller was told a cancelled export and nothing more, and touches no file.
      File(output).writeAsStringSync('the file of another');
      await rig.controller.cancel();
      expect(rig.job.cancels, 1);
      final ExportStatus status = await ended;
      expect(status.stage, ExportStage.cancelled);
      expect(status.failure, isNull);
      expect(status.output, output);
      expect(status.progress, const Progress(done: 30, total: 30));
      expect(File(output).readAsStringSync(), 'the file of another');
      expect(rig.controller.status.value, status);
    },
  );

  test('a cancel while the export is starting stops its job once the engine '
      'has answered it', () async {
    final Completer<void> starts = rig.holdStarts();
    final Future<ExportStatus> ended = rig.start();
    final Future<void> cancelled = rig.controller.cancel();
    await settle();
    expect(rig.controller.status.value.stage, ExportStage.starting);
    expect(rig.h.transport.life.jobs, isEmpty);
    starts.complete();
    await cancelled;
    expect(rig.job.cancels, 1);
    expect((await ended).stage, ExportStage.cancelled);
  });

  test('a cancel from the listener that is told the export is starting stops '
      'it', () async {
    Future<void>? cancelled;
    rig.whenTold(
      ExportStage.starting,
      () => cancelled = rig.controller.cancel(),
    );
    final Future<ExportStatus> ended = rig.start();
    await cancelled;
    expect(rig.job.cancels, 1);
    expect((await ended).stage, ExportStage.cancelled);
  });

  test('a cancel while an export is starting that is then refused answers '
      'quietly, and the refusal is the start\'s', () async {
    final Future<ExportStatus> ended = rig.start(
      extra: <String, Object?>{'bad': Object()},
    );
    await rig.controller.cancel();
    expect((await ended).stage, ExportStage.failed);
    expect(rig.h.transport.life.jobs, isEmpty);
  });

  test('a cancel with no export, or after its end, changes nothing', () async {
    await rig.controller.cancel();
    expect(rig.seen, isEmpty);
    final Future<ExportStatus> ended = rig.start();
    await settle();
    rig.job.finish(<String, Object?>{});
    await ended;
    final int shown = rig.seen.length;
    await rig.controller.cancel();
    expect(rig.job.cancels, 0);
    expect(rig.seen, hasLength(shown));
  });

  test('an export is started held by a task of the system where it is said to '
      'be', () async {
    for (final bool held in <bool>[true, false]) {
      final Future<ExportStatus> ended = rig.start(systemHeld: held);
      await settle();
      expect(rig.job.startedHeld, held);
      rig.job.finish(<String, Object?>{});
      await ended;
    }
  });

  test('the job taken as an export starts is that export\'s for good: what is '
      'said of it once the next one runs is told to the first alone', () async {
    final Completer<void> starts = rig.holdStarts();
    final Future<ExportStatus> ended = rig.start(systemHeld: true);
    final Future<EngineJob> taken = rig.controller.job!;
    starts.complete();
    final EngineJob job = await taken;
    final StandInJob first = rig.job;
    final Completer<void> answer = Completer<void>();
    first.cancelAnswersWhen = answer.future;
    final Future<void> said = job.cancel().then(
      (_) => job.systemHeldNoLonger(),
    );
    expect((await ended).stage, ExportStage.cancelled);

    final Future<ExportStatus> next = rig.start(systemHeld: true);
    await settle();
    final StandInJob second = rig.job;
    expect(second, isNot(same(first)));
    // Nothing of the first is told while its cancel waits: the word comes with
    // the answer, which is what keeps it behind the second's start.
    expect(first.heldWords, isEmpty);
    answer.complete();
    await said;
    expect(first.heldWords, <bool>[false]);
    expect(second.heldWords, isEmpty);
    second.finish(<String, Object?>{});
    await next;
  });

  test('there is a job while an export starts or runs and at no other time, '
      'and one the engine refused fails as the start did', () async {
    expect(rig.controller.job, isNull);
    final Future<ExportStatus> ended = rig.start();
    expect(rig.controller.job, isNotNull);
    await settle();
    expect((await rig.controller.job!).id, rig.job.id);
    rig.job.finish(<String, Object?>{});
    await ended;
    expect(rig.controller.job, isNull);

    final Future<ExportStatus> refused = rig.start(
      extra: <String, Object?>{'bad': Object()},
    );
    final Object? failure = await rig.controller.job!.then<Object?>(
      (_) => null,
      onError: (Object failure) => failure,
    );
    expect(failure, isNotNull);
    expect((await refused).failure, failure);

    unawaited(rig.start());
    await settle();
    rig.controller.dispose();
    expect(rig.controller.job, isNull);
  });

  test('a second start while one starts or runs is refused by name, and '
      'starts nothing', () async {
    final Future<ExportStatus> first = rig.start();
    await expectLater(
      rig.start(),
      throwsA(
        refusedArgument(
          'ExportController.start takes no export while one is starting',
        ),
      ),
    );
    await settle();
    await expectLater(
      rig.start(),
      throwsA(
        refusedArgument(
          'ExportController.start takes no export while one is running',
        ),
      ),
    );
    expect(rig.h.transport.life.jobs, hasLength(1));
    rig.job.finish(<String, Object?>{});
    expect((await first).stage, ExportStage.done);
  });

  test('a new export may start once the last has ended, and shows its own '
      'state from the first', () async {
    final Future<ExportStatus> first = rig.start();
    await settle();
    rig.job.report(1, 2);
    rig.job.fail(const CancelledException(message: 'stopped'));
    expect((await first).stage, ExportStage.cancelled);
    final Future<ExportStatus> second = rig.start(output: 'again.mp4');
    expect(
      rig.controller.status.value,
      const ExportStatus(stage: ExportStage.starting, output: 'again.mp4'),
    );
    await settle();
    rig.job.finish(<String, Object?>{});
    expect((await second).stage, ExportStage.done);
  });

  test('a listener that is told of the end may start the next export at once: '
      'each start answers its own end', () async {
    Future<ExportStatus>? second;
    rig.whenTold(
      ExportStage.done,
      () => second = rig.start(output: 'next.mp4'),
    );
    final Future<ExportStatus> first = rig.start();
    await settle();
    rig.job.finish(<String, Object?>{'frames': 1});
    final ExportStatus status = await first;
    expect((status.stage, status.output), (ExportStage.done, 'out.mp4'));
    expect(status.result, <String, Object?>{'frames': 1});
    await settle();
    expect(rig.controller.status.value.output, 'next.mp4');
    rig.job.fail(const IoException('x', message: 'the disk is full'));
    expect((await second)!.stage, ExportStage.failed);
  });

  test(
    'a controller that is disposed of lets go of its job\'s progress',
    () async {
      final Future<ExportStatus> ended = rig.start();
      await settle();
      // The document listens to the job too, until it ends: from then on the controller is alone.
      await rig.h.document.dispose();
      expect(rig.job.isListened, isTrue);
      rig.controller.dispose();
      expect(rig.job.isListened, isFalse);
      expect((await ended).stage, ExportStage.running);
    },
  );

  group('a start that cannot be is answered as failed, in one place with an '
      'export that fails as it runs:', () {
    test('a request that is not JSON, which starts nothing; and the end of an '
        'export before it is not shown again', () async {
      final Future<ExportStatus> before = rig.start(output: 'before.mp4');
      await settle();
      rig.job.finish(<String, Object?>{'frames': 1});
      await before;
      rig.seen.clear();

      final ExportStatus status = await rig.start(
        extra: <String, Object?>{'bad': Object()},
      );
      expect(status.stage, ExportStage.failed);
      expect(status.failure, refusedArgument('extra.bad is not JSON: Object'));
      expect((status.output, status.jobId), ('out.mp4', null));
      expect(status.result, isNull);
      expect(rig.controller.status.value, status);
      expect(rig.stages, <ExportStage>[
        ExportStage.starting,
        ExportStage.failed,
      ]);
      expect(rig.h.transport.life.jobs, hasLength(1));
      // The controller still works.
      final Future<ExportStatus> after = rig.start();
      await settle();
      rig.job.finish(<String, Object?>{});
      expect((await after).stage, ExportStage.done);
    });

    test('what the engine refuses', () async {
      const NotFoundException refusal = NotFoundException(
        'no composition 9',
        message: 'no composition 9',
      );
      rig.h.transport.failure = refusal;
      final ExportStatus status = await rig.start();
      expect(status.stage, ExportStage.failed);
      expect(status.failure, same(refusal));
      rig.h.transport.failure = null;
      await settle();
    });

    test('an engine that has ended', () async {
      await rig.h.document.engine.shutDown();
      final ExportStatus status = await rig.start();
      expect(status.stage, ExportStage.failed);
      expect(status.failure, same(shutDownAlready));
    });
  });

  test('the engine\'s answer cannot be changed by whoever is shown it, and '
      'the job\'s own answer is not the one shown', () async {
    final Map<String, Object?> answer = <String, Object?>{
      'files': <Object?>['out.mp4'],
    };
    final Future<ExportStatus> ended = rig.start();
    await settle();
    rig.job.finish(answer);
    final ExportStatus status = await ended;
    final Map<Object?, Object?> shown = status.result! as Map<Object?, Object?>;
    expect(shown, answer);
    expect(() => shown['files'] = 1, throwsUnsupportedError);
    expect(
      () => (shown['files']! as List<Object?>).add('another'),
      throwsUnsupportedError,
    );
  });

  for (final ExportStage told in <ExportStage>[
    ExportStage.starting,
    ExportStage.running,
    ExportStage.done,
  ]) {
    test('a listener that throws as it is told the export is ${told.name} '
        'keeps it from nothing: what it threw reaches the zone, and the start '
        'answers the end', () async {
      final List<Object> uncaught = <Object>[];
      ExportStatus? answer;
      late final ExportStatus shown;
      late final int jobs;
      await runZonedGuarded(() async {
        final Rig guarded = Rig();
        await settle();
        guarded.whenTold(told, () => throw StateError('a listener'));
        unawaited(
          guarded.start().then((ExportStatus status) => answer = status),
        );
        await settle();
        jobs = guarded.h.transport.life.jobs.length;
        guarded.job
          ..report(1, 2)
          ..finish(<String, Object?>{});
        await settle();
        shown = guarded.controller.status.value;
      }, (Object error, StackTrace stack) => uncaught.add(error));
      expect(uncaught, <Matcher>[isA<StateError>()]);
      expect(jobs, 1);
      expect(answer?.stage, ExportStage.done);
      expect(answer?.progress, const Progress(done: 1, total: 2));
      expect(shown, answer);
    });

    test('a listener that disposes of the controller as it is told the export '
        'is ${told.name} ends it there: the start is answered with that '
        'status, and nothing more is told or listened to', () async {
      rig.whenTold(told, rig.controller.dispose);
      final Future<ExportStatus> ended = rig.start();
      await settle();
      if (told == ExportStage.done) {
        rig.job.finish(<String, Object?>{});
      }
      expect((await ended).stage, told);
      expect(rig.controller.status.value.stage, told);
      final int shown = rig.seen.length;
      rig.job
        ..report(1, 2)
        ..finish(<String, Object?>{});
      await settle();
      expect(rig.seen, hasLength(shown));
      expect(rig.job.cancels, 0);
    });
  }

  test('nothing here deletes a file, however the export ends: what is at the '
      'output is the engine\'s to leave or to remove', () async {
    final Directory folder = Directory.systemTemp.createTempSync('export-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final File movie = File('${folder.path}/out.mp4');
    final Map<ExportStage, void Function()> ends =
        <ExportStage, void Function()>{
          ExportStage.done: () => rig.job.finish(<String, Object?>{}),
          ExportStage.failed: () =>
              rig.job.fail(const IoException('x', message: 'the disk is full')),
          ExportStage.cancelled: () => unawaited(rig.controller.cancel()),
        };
    for (final MapEntry<ExportStage, void Function()> end in ends.entries) {
      final Future<ExportStatus> ended = rig.start(output: movie.path);
      await settle();
      movie.writeAsStringSync('as the engine left it');
      end.value();
      expect((await ended).stage, end.key);
      await settle();
      expect(movie.readAsStringSync(), 'as the engine left it');
    }
  });

  test('dispose answers a pending start with the status as it stands, stops '
      'listening, and leaves the export running: the status keeps what it '
      'said, the document shows the export to its end, and a cancel then does '
      'nothing', () async {
    final Future<ExportStatus> ended = rig.start();
    await settle();
    rig.job.report(4, 10);
    rig.controller.dispose();
    final ExportStatus status = await ended;
    expect(status.stage, ExportStage.running);
    expect(status.progress, const Progress(done: 4, total: 10));
    final int shown = rig.seen.length;
    rig.job.report(9, 10);
    expect(rig.seen, hasLength(shown), reason: 'it listens no more');
    await rig.controller.cancel();
    expect(rig.job.cancels, 0);
    expect(rig.job.hasEnded, isFalse);
    rig.job.finish(<String, Object?>{});
    await settle();
    expect(rig.controller.status.value, status);
    expect(
      rig.h.document.jobs.value!.exports.single.phase,
      ExportPhase.succeeded,
    );
    rig.h.expectRunning();
    rig.controller.dispose();
    await expectLater(
      rig.start(),
      throwsA(
        refusedArgument('ExportController.start was called after dispose'),
      ),
    );
  });

  test('dispose while the export is starting answers the start at once, with '
      'that status, and the export runs on unheard, unless a cancel came '
      'first', () async {
    final Completer<void> starts = rig.holdStarts();
    final Future<ExportStatus> ended = rig.start();
    rig.controller.dispose();
    expect((await ended).stage, ExportStage.starting);
    expect(rig.h.transport.life.jobs, isEmpty, reason: 'before its job');
    starts.complete();
    await settle();
    expect(rig.controller.status.value.stage, ExportStage.starting);
    expect(
      rig.h.document.jobs.value!.exports.single.phase,
      ExportPhase.running,
    );
    expect((rig.job.cancels, rig.job.hasEnded), (0, false));

    final ExportController stopped = ExportController(rig.h.document);
    final Future<ExportStatus> start = stopped.start(output: 'stopped.mp4');
    final Future<void> cancelled = stopped.cancel();
    stopped.dispose();
    await cancelled;
    expect((await start).stage, ExportStage.starting);
    expect(rig.job.params['output'], 'stopped.mp4');
    expect((rig.job.cancels, rig.job.hasEnded), (1, true));

    // One that is refused once nobody follows it answers as it stood, too.
    final ExportController refused = ExportController(rig.h.document);
    final Future<ExportStatus> never = refused.start(
      output: 'refused.mp4',
      extra: <String, Object?>{'bad': Object()},
    );
    refused.dispose();
    expect((await never).stage, ExportStage.starting);
    await settle();
    expect(refused.status.value.stage, ExportStage.starting);
  });

  test('a document whose export the controller started shows it in its '
      'jobs slice too, ending alike', () async {
    final Future<ExportStatus> ended = rig.start();
    await settle();
    expect(rig.h.document.jobs.value!.exports.single.id, rig.job.id);
    rig.job.finish(<String, Object?>{});
    await ended;
    await settle();
    expect(
      rig.h.document.jobs.value!.exports.single.phase,
      ExportPhase.succeeded,
    );
  });

  test(
    'a stage for each phase a document\'s jobs slice shows an export in',
    () {
      expect(
        <ExportPhase, ExportStage>{
          for (final ExportPhase phase in ExportPhase.values)
            phase: ExportStage.of(phase),
        },
        <ExportPhase, ExportStage>{
          ExportPhase.running: ExportStage.running,
          ExportPhase.succeeded: ExportStage.done,
          ExportPhase.failed: ExportStage.failed,
          ExportPhase.cancelled: ExportStage.cancelled,
        },
      );
    },
  );

  test('a status is active while its export starts or runs', () {
    expect(
      <ExportStage>[
        for (final ExportStage stage in ExportStage.values)
          if (ExportStatus(stage: stage).isActive) stage,
      ],
      <ExportStage>[ExportStage.starting, ExportStage.running],
    );
  });

  test('a status is a value, and a copy replaces what it is given and keeps '
      'the rest', () {
    const IoException failure = IoException('x', message: 'the disk is full');
    const IoException other = IoException('y', message: 'it is full');
    ExportStatus status({
      ExportStage stage = ExportStage.failed,
      String output = 'out.mp4',
      int jobId = 1,
      Progress progress = const Progress(done: 1, total: 2),
      Object? result,
      CraftException failure = failure,
    }) => ExportStatus(
      stage: stage,
      output: output,
      jobId: jobId,
      progress: progress,
      result: result ?? <Object?>[1],
      failure: failure,
    );
    const Progress later = Progress(done: 2, total: 2);
    expectValue(status, <Object>[
      status(stage: ExportStage.done),
      status(output: 'another.mp4'),
      status(jobId: 2),
      status(progress: later),
      status(result: <Object?>[2]),
      status(failure: other),
    ]);
    final ExportStatus was = status();
    expect(was.copyWith(), was);
    expect(
      was.copyWith(stage: ExportStage.done),
      status(stage: ExportStage.done),
    );
    expect(was.copyWith(jobId: 2), status(jobId: 2));
    expect(was.copyWith(progress: later), status(progress: later));
    expect(was.copyWith(result: <Object?>[2]), status(result: <Object?>[2]));
    expect(was.copyWith(failure: other), status(failure: other));
    expect(
      was.toString(),
      'ExportStatus(failed, out.mp4, Progress(done: 1, total: 2, '
      'secondsLeft: null))',
    );
  });
}
