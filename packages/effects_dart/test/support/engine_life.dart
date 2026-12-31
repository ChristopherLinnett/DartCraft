// How every stand-in transport of the tests answers the calls of an engine's start and of its
// end, the start of a job and a frame: written once, so that no stand-in has a reading of
// `EngineTransport.recovery`, `EngineTransport.shutDown`, `EngineTransport.startJob`,
// `EngineTransport.frame` or `EngineTransport.frameImage` of its own.

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';

/// The report of a start that found nothing an export left behind.
const Recovery nothingRecovered = Recovery(
  removed: <String>[],
  untouched: <String>[],
  refused: <RecoveryNote>[],
  failed: <RecoveryNote>[],
  journal: <String>[],
);

/// What every call of a stand-in's engine other than `recovery` and `shutDown` fails with once it
/// was shut down: the kind `dart_craft`'s engine answers such a call with, in words of the
/// stand-in's own. The two the parent's own engine answers after its end are not among them: a
/// second shut down succeeds and ends nothing, and `recovery` answers what it answered before.
const InternalErrorException shutDownAlready = InternalErrorException(
  'not-started: the stand-in engine was shut down',
  message: 'not-started: the stand-in engine was shut down',
);

/// What a stand-in's engine was asked of its start and of its end, and whether it has ended. A
/// stand-in holds one, and answers the two calls through [answerRecovery] and [answerShutDown].
final class EngineLife {
  /// What the engine's start is said to have recovered.
  Recovery recovered = nothingRecovered;

  /// How many times the engine was asked what its start recovered.
  int recoveries = 0;

  /// How many times the engine was asked to shut down.
  int shutDowns = 0;

  /// Whether the engine was shut down. A shut down that failed has ended it all the same, as the
  /// core lets go of an engine whose end failed.
  bool hasEnded = false;

  /// The jobs the engine was asked to start, in order: a test moves each by hand.
  final List<StandInJob> jobs = <StandInJob>[];

  /// What the start of a job waits for before it is answered, when set: how a test holds one in
  /// flight, as a real engine's is while the bridge reserves the job.
  Future<void>? startsWhen;

  /// The frame requests the engine was asked for, in order, each as the parameters the transport
  /// was given.
  final List<Map<String, Object?>> frames = <Map<String, Object?>>[];

  /// The layout each request of [frames] asked for, in the same order: an image is asked for as
  /// premultiplied pixels, as the core does.
  final List<FrameLayout> frameLayouts = <FrameLayout>[];

  /// The frame every request of a frame is answered with: a single orange pixel, blue, green, red
  /// and alpha, whose colour is a test's to compare. A request for another layout is answered with
  /// the same bytes under that layout's name.
  FrameData frame = FrameData(
    width: 1,
    height: 1,
    bytes: Uint8List.fromList(const <int>[0x20, 0x80, 0xE0, 0xFF]),
  );

  /// What a request of a frame in a layout is answered with in place of [frame], when set.
  FrameData Function(FrameLayout layout)? frameIn;

  /// What a shut down waits for before it ends the engine or fails, when set: how a test holds one
  /// in flight, as a real engine's is while its thread winds down.
  Future<void>? endsWhen;

  /// What any other call of the engine fails with now: [shutDownAlready] once it was shut down,
  /// and `null` while it runs. Only [answerRecovery] and [answerShutDown] do not consult it, being
  /// the two the parent's own engine answers after its end.
  CraftException? get refusal => hasEnded ? shutDownAlready : null;
}

/// Answers `EngineTransport.recovery` for a stand-in whose engine is [life]: with [failure] when
/// the stand-in is made to fail, and with what the start recovered otherwise, after the end as
/// before it: the parent's own engine answers `recovery` at any time, the ended one among them,
/// and the core hands back the report it read at the start.
Future<Recovery> answerRecovery(
  EngineLife life, {
  CraftException? failure,
}) async {
  life.recoveries++;
  if (failure != null) {
    throw failure;
  }
  return life.recovered;
}

/// Answers `EngineTransport.shutDown` for a stand-in whose engine is [life]: it ends the engine,
/// and fails with [failure] when the stand-in is made to fail, having ended it all the same, as
/// the core lets go of an engine whose end failed. A shut down of an engine that has already
/// ended succeeds and ends nothing, as the parent's own engine has it and the core keeps: once the
/// engine has stopped, a second shut down answers without asking the engine again, so only the
/// shut down that ended it tells its failure. It answers once [EngineLife.endsWhen] has completed,
/// when that is set, and at once otherwise.
Future<void> answerShutDown(EngineLife life, {CraftException? failure}) async {
  life.shutDowns++;
  final Future<void>? held = life.endsWhen;
  if (held != null) {
    await held;
  }
  if (life.hasEnded) {
    return;
  }
  life.hasEnded = true;
  if (failure != null) {
    throw failure;
  }
}

/// A job a stand-in engine runs, which a test moves by hand: it reports progress, ends with an
/// answer or a failure, and is stopped by [cancel] as the engine stops one.
final class StandInJob implements EngineJob {
  /// The job [id] of [method] with [params], started held by a task of the system where
  /// [startedHeld] says so.
  StandInJob(this.id, this.method, this.params, {this.startedHeld = false}) {
    // As the core's job does: a failure nobody listens for is not reported anywhere else.
    _result.future.ignore();
  }

  @override
  final int id;

  @override
  final String method;

  /// What the job was started with.
  final Map<String, Object?> params;

  /// Whether the job was started held by a task of the system.
  final bool startedHeld;

  /// What was said of the system's hold on the job since, in order: `true` for each [systemHeld],
  /// `false` for each [systemHeldNoLonger].
  final List<bool> heldWords = <bool>[];

  final StreamController<Progress> _progress =
      StreamController<Progress>.broadcast(sync: true);
  final Completer<Object?> _result = Completer<Object?>();

  /// How many times the job was asked to stop.
  int cancels = 0;

  /// What a cancel fails with, when set: the engine could not be told, so the job goes on.
  CraftException? cancelFailure;

  /// What the answer of a cancel waits for, when set, once the cancel has stopped the job: how a test has
  /// the job's end told before the answer, as a bridge that is slow to answer does.
  Future<void>? cancelAnswersWhen;

  /// How the job had settled to end before a cancel was read, when set, by [finish] or by [fail]: a
  /// told cancel is counted and stops nothing — the job ends so, as a call that had its answer or
  /// its failure settled before the cancel reached it keeps it.
  void Function()? settled;

  @override
  Stream<Progress> get progress => _progress.stream;

  @override
  Future<Object?> get result => _result.future;

  /// Whether the job has ended.
  bool get hasEnded => _result.isCompleted;

  /// Whether anything listens to the job's progress.
  bool get isListened => _progress.hasListener;

  /// The engine reports that [done] of [total] are done, if the job has not ended.
  void report(int done, int total, {double? secondsLeft}) {
    if (!hasEnded) {
      _progress.add(
        Progress(done: done, total: total, secondsLeft: secondsLeft),
      );
    }
  }

  /// The job ends with [answer]. Its progress closes first, as the core's does.
  void finish(Object? answer) {
    if (!hasEnded) {
      unawaited(_progress.close());
      _result.complete(answer);
    }
  }

  /// The job ends with [failure], a [CraftException] as the core's job fails with, or anything else
  /// to try what a document makes of a failure that is none.
  void fail(Object failure) {
    if (!hasEnded) {
      unawaited(_progress.close());
      _result.completeError(failure);
    }
  }

  /// Stops the job: its result fails with a [CancelledException], unless it has ended. It fails
  /// with [cancelFailure] instead, and stops nothing, when that is set. With [settled] set it is
  /// told and stops nothing too, ending so: a cancel that finds the end already settled changes
  /// nothing of it.
  ///
  /// The job ends once the call that asked has returned, never within it, as the core's does, whose
  /// answer crosses the bridge first: so a listener of the job's own progress may ask, as an app's
  /// does, while the report that decided it is still being delivered.
  @override
  Future<void> cancel() async {
    cancels++;
    final CraftException? untold = cancelFailure;
    if (untold != null) {
      throw untold;
    }
    await null;
    final void Function()? end = settled;
    if (end != null) {
      end();
    } else {
      fail(const CancelledException(message: 'the stand-in stopped the job'));
    }
    await cancelAnswersWhen;
  }

  @override
  Future<void> systemHeld() async => heldWords.add(true);

  @override
  Future<void> systemHeldNoLonger() async => heldWords.add(false);
}

/// Answers `EngineTransport.startJob` for a stand-in whose engine is [life]: the job is under way
/// at once, or once [EngineLife.startsWhen] has completed when that is set, and kept in
/// [EngineLife.jobs] with whether it was started held ([systemHeld]). A stand-in made to fail with [failure], and one whose
/// engine was shut down, answer a job whose result fails with it, as the engine's transport
/// answers a job it cannot run.
Future<EngineJob> answerStartJob(
  EngineLife life,
  String method,
  Map<String, Object?> params, {
  required bool systemHeld,
  CraftException? failure,
}) async {
  final Future<void>? held = life.startsWhen;
  if (held != null) {
    await held;
  }
  final StandInJob job = StandInJob(
    life.jobs.length + 1,
    method,
    params,
    startedHeld: systemHeld,
  );
  life.jobs.add(job);
  final CraftException? error = failure ?? life.refusal;
  if (error != null) {
    job.fail(error);
  }
  return job;
}

/// Answers `EngineTransport.frame` for a stand-in whose engine is [life]: the request and its
/// layout are kept in [EngineLife.frames] and [EngineLife.frameLayouts] and the answer is
/// [EngineLife.frame] in that layout, or the refusal the stand-in is made to fail with, or that its
/// engine was shut down.
Future<FrameData> answerFrame(
  EngineLife life,
  Map<String, Object?> params,
  FrameLayout layout, {
  CraftException? failure,
}) async {
  life.frames.add(params);
  life.frameLayouts.add(layout);
  final CraftException? error = failure ?? life.refusal;
  if (error != null) {
    throw error;
  }
  final FrameData Function(FrameLayout layout)? frameIn = life.frameIn;
  if (frameIn != null) {
    return frameIn(layout);
  }
  return layout == life.frame.layout
      ? life.frame
      : FrameData(
          width: life.frame.width,
          height: life.frame.height,
          bytes: life.frame.bytes,
          layout: layout,
        );
}

/// Answers `EngineTransport.frameImage` as [answerFrame] answers the bytes, with the image
/// those pixels make. The caller disposes it.
Future<ui.Image> answerFrameImage(
  EngineLife life,
  Map<String, Object?> params, {
  CraftException? failure,
}) async {
  final FrameData frame = await answerFrame(
    life,
    params,
    FrameLayout.bgra8Premultiplied,
    failure: failure,
  );
  final Completer<ui.Image> decoded = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    frame.bytes,
    frame.width,
    frame.height,
    ui.PixelFormat.bgra8888,
    decoded.complete,
  );
  return decoded.future;
}
