// An export that outlives the foreground work, as the app asks for it. The engine runs the export
// and the library only reports its progress and takes its cancel, so what keeps the process alive
// is the example's own native code, reached through this one channel: on Android a foreground
// service with a partial wake lock and a notification that shows the progress and cancels, on iOS
// 26 and later a continued processing task that the system shows the progress of and can end. Before
// iOS 26 the engine itself keeps an export going for the time the system grants, and nothing here
// asks for more.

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

  /// Whether an export runs under the service, or is starting or ending there. The service has one
  /// notification and one Cancel, which are one export's.
  static bool _serviceTaken = false;

  /// Starts the export [start] makes under the service of the app's native code, and answers once
  /// it is under way.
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
    Future<EngineJob> Function() start,
  ) async {
    if (!_platformHasService) {
      final EngineJob job = await start();
      return BackgroundExport._(job, job.result, noSystemTask: platformHasNone);
    }
    if (_serviceTaken) {
      throw StateError('an export already runs under the service');
    }
    _serviceTaken = true;
    // The service can ask for the cancel from the moment it is started, so it is listened to from
    // before that, and a cancel that comes before there is a job waits for it.
    final Completer<EngineJob?> begun = Completer<EngineJob?>();
    exportServiceChannel.setMethodCallHandler((MethodCall call) async {
      if (call.method != 'cancel') {
        throw MissingPluginException(
          'no such call from the service: ${call.method}',
        );
      }
      await (await begun.future)?.cancel();
    });
    bool serviceStarted = false;
    try {
      final String? noSystemTask = await exportServiceChannel
          .invokeMethod<String>('start');
      serviceStarted = true;
      final EngineJob job = await start();
      begun.complete(job);
      return BackgroundExport._(
        job,
        _underService(job)..ignore(),
        noSystemTask: noSystemTask,
      );
    } on Object {
      begun.complete(null);
      await _leave(serviceStarted: serviceStarted, whole: false);
      rethrow;
    }
  }

  /// Gives the service's one place back to the next asking. A test that mocks the service's own
  /// channel cannot answer its end the way the platform does, so the notice of an end may reach
  /// the app after the test that made it has ended; each test then ends where it stands, and the
  /// next begins with the place free. No app path calls this.
  @visibleForTesting
  static void endServiceForTests() {
    exportServiceChannel.setMethodCallHandler(null);
    _serviceTaken = false;
  }

  /// Whether the platform's native side is the example's own service: Android's foreground service, or
  /// iOS's continued processing task.
  static bool get _platformHasService =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  static Future<Object?> _underService(EngineJob job) async {
    // The notification's bar follows the reports, each shown before the next is taken.
    final Future<void> shown = job.progress
        .asyncMap(
          (Progress report) => _tell('progress', <String, int>{
            'done': report.done,
            'total': report.total,
          }),
        )
        .drain<void>();
    bool whole = false;
    try {
      final Object? answer = await job.result;
      whole = true;
      return answer;
    } finally {
      await shown;
      await _leave(serviceStarted: true, whole: whole);
    }
  }

  /// Ends the service, when it was started, and leaves it to the next export. The service is told
  /// whether the export is [whole], as iOS asks of a task's end. It is listened to until it has
  /// answered: a cancel it asked for before that is this export's, and one that reached no listener
  /// would be kept for the next one, and cancel it.
  static Future<void> _leave({
    required bool serviceStarted,
    required bool whole,
  }) async {
    if (serviceStarted) {
      await _tell('finish', <String, bool>{'success': whole});
    }
    exportServiceChannel.setMethodCallHandler(null);
    _serviceTaken = false;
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
