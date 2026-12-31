// An export that outlives the foreground work, as the app asks for it. The engine runs the export
// and the library only reports its progress and takes its cancel, so what keeps the process alive
// is the example's own native code, reached through this one channel: on Android a foreground
// service with a partial wake lock and a notification that shows the progress and cancels, on iOS
// 26 and later a continued processing task that the system shows the progress of and can end. Either
// holds the export to its end with the app waiting in the background. The engine is told that a task
// holds it, since it otherwise cancels an iOS export once the seconds the system grants every app are
// over, as it does where no task holds one: before iOS 26, and where the system refuses the task.
// When the system takes its task back the export is cancelled, and ends as any other cancel ends,
// leaving nothing at the temporary path.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The channel of the example's native side of an export; `ExportChannel.kt` and `ExportChannel.swift` hold
/// the same name.
const MethodChannel exportServiceChannel = MethodChannel(
  'effects_dart_example/export_service',
);

/// An export that is running under the app's system task, where there is one: its Android service, or its
/// iOS continued processing task.
final class BackgroundExport {
  BackgroundExport._(this.job, this.result, {required this.noSystemTask});

  /// The engine's job: [EngineJob.cancel] stops the export, and so does Cancel in the notification, or the
  /// system's ending of the continued processing task on iOS.
  final EngineJob job;

  /// The engine's answer once the export has finished, or the failure it ended with, a
  /// [CancelledException] when it was cancelled: what [EngineJob.result] answers, and nothing the
  /// service does changes it. Whichever it is, the service has been ended by the time this answers,
  /// and as with the job's own, a failure nobody listens for is not reported anywhere else.
  final Future<Object?> result;

  /// Why the system holds no task for this export, or `null` when it holds one: the foreground service
  /// on Android, the continued processing task on iOS 26 and later. A system has none, or refuses one
  /// to an app that is not in the foreground or that it has no room for, and says which by its own name
  /// and number of it. The export then runs for the time the system grants an app that has left the
  /// foreground.
  final String? noSystemTask;

  /// What [noSystemTask] is on a platform whose native side has no task for an export.
  static const String platformHasNone =
      'the platform has no task for an export';

  /// Which one export stands under the service, or nothing when none does: the service has one
  /// notification and one Cancel, which are one export's. The place is given to the next asking
  /// the moment the export it serves has answered — what the service is still told of that end is
  /// its own bookkeeping, and the next export waits for none of it — and the Cancel's listening
  /// goes with the telling, unless a newer export already stands in the place by then.
  static Object? _serving;

  /// What every message of one export names it by: made once for an export as its start asks
  /// the service, and carried by every progress and finish, and back on the cancel the service
  /// tells that export. A native side keeps only the name of the export that stands, and a
  /// message for any other — the last frames and the end of an export that is over — finds
  /// nothing of the next to change.
  static int _tokens = 0;

  /// Starts the export [start] makes under the service of the app's native code, and answers once
  /// it is under way. [start] is told whether a task of the system holds the app for the export, and
  /// hands that on as the `systemHeld` of the call that starts it, on every platform alike.
  ///
  /// The service is asked for first, which must happen while the app is in the foreground, since
  /// Android refuses one started from the background and iOS refuses a task for an app that is not
  /// in it, so call this from the user's tap. A refusal of Android's is thrown as the
  /// [PlatformException] of the channel, and no export is started; one of iOS's is in [noSystemTask],
  /// and the export runs without a task, as every one did before iOS 26. One export at a time runs
  /// under the service: asking for a second before the [result] of the first has answered throws a
  /// [StateError], and starts nothing. Where the platform has no such service, the export runs without
  /// one.
  static Future<BackgroundExport> start(
    Future<EngineJob> Function(bool systemHeld) start,
  ) async {
    if (!_platformHasService) {
      final EngineJob job = await start(false);
      return BackgroundExport._(job, job.result, noSystemTask: platformHasNone);
    }
    if (_serving != null) {
      throw StateError('an export already runs under the service');
    }
    final Object serving = Object();
    _serving = serving;
    final int token = ++_tokens;
    // The service can ask for the cancel from the moment it is started, so it is listened to from
    // before that, and a cancel that comes before there is a job waits for it.
    final Completer<EngineJob?> begun = Completer<EngineJob?>();
    exportServiceChannel.setMethodCallHandler((MethodCall call) async {
      if (call.method != 'cancel') {
        throw MissingPluginException(
          'no such call from the service: ${call.method}',
        );
      }
      // A cancel names the export the service stood under when it asked: one the channel kept
      // for want of a listener is kept for that export, and is no stop of this one.
      if (call.arguments is! Map || (call.arguments as Map)['token'] != token) {
        return;
      }
      final EngineJob? job = await begun.future;
      if (job == null) {
        return;
      }
      // The cancel comes first: a job whose hold is gone runs on in the time the engine asks for, and
      // this one has only to wind down in it. A cancel that could not be told leaves it to that time.
      try {
        await job.cancel();
      } finally {
        await job.systemHeldNoLonger();
      }
    });
    bool serviceStarted = false;
    try {
      final String? noSystemTask = await exportServiceChannel
          .invokeMethod<String>('start', <String, int>{'token': token});
      serviceStarted = true;
      final EngineJob job = await start(noSystemTask == null);
      begun.complete(job);
      return BackgroundExport._(
        job,
        _underService(job, serving, token)..ignore(),
        noSystemTask: noSystemTask,
      );
    } on Object {
      begun.complete(null);
      await _leave(
        serviceStarted: serviceStarted,
        whole: false,
        serving: serving,
        token: token,
      );
      rethrow;
    }
  }

  /// Whether the platform's native side is the example's own service: Android's foreground service, or
  /// iOS's continued processing task.
  static bool get _platformHasService =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  static Future<Object?> _underService(
    EngineJob job,
    Object serving,
    int token,
  ) async {
    // The notification's bar follows the reports, each shown before the next is taken.
    final Future<void> shown = job.progress
        .asyncMap(
          (Progress report) => _tell('progress', <String, int>{
            'done': report.done,
            'total': report.total,
            'token': token,
          }),
        )
        .drain<void>();
    bool whole = false;
    try {
      final Object? answer = await job.result;
      whole = true;
      return answer;
    } finally {
      // The place goes free in this same breath as the export's answer, before anything this
      // ending still waits on: a next export is no one's to hold behind the telling of this one.
      // What is told from here on names this export, and the next one lets it pass unheard.
      if (identical(_serving, serving)) {
        _serving = null;
      }
      await shown;
      await _leave(
        serviceStarted: true,
        whole: whole,
        serving: serving,
        token: token,
      );
    }
  }

  /// Ends the service's bookkeeping for the export [serving] served. The place goes free first, in
  /// case the export was never [underService] and its end came another way: an export that is over
  /// stands in no one's way. The service is then told whether the movie is [whole], as iOS asks of
  /// a task's end, and the Cancel's listening goes only when no newer export stands in the place
  /// by then: a cancel answered to no export of its own is one kept for an export that never
  /// asked for it.
  static Future<void> _leave({
    required bool serviceStarted,
    required bool whole,
    required Object serving,
    required int token,
  }) async {
    if (identical(_serving, serving)) {
      _serving = null;
    }
    if (serviceStarted) {
      await _tell('finish', <String, Object>{'success': whole, 'token': token});
    }
    if (identical(_serving, null)) {
      exportServiceChannel.setMethodCallHandler(null);
    }
  }

  /// Tells the service [method]. A failure to is reported as Flutter's own are, and neither stops the
  /// export nor stands in for how it ended.
  static Future<void> _tell(
    String method, [
    Map<String, Object>? arguments,
  ]) async {
    try {
      await exportServiceChannel.invokeMethod<void>(method, arguments);
    } on Exception catch (failure, trace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: failure,
          stack: trace,
          library: 'effects_dart example',
          context: ErrorDescription('while telling the export service $method'),
        ),
      );
    }
  }
}
