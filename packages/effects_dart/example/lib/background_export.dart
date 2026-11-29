// An export that outlives the foreground work, as the app asks for it. The engine runs the export
// and the library only reports its progress and takes its cancel, so what keeps the process alive
// on Android, a foreground service with a partial wake lock and a notification that shows the
// progress and cancels, is the example's own Android code, reached through this one channel. On
// iOS the engine itself keeps an export going for the time the system grants, and nothing here
// asks for more.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The channel of the example's Android service; `ExportChannel.kt` holds the same name.
const MethodChannel exportServiceChannel = MethodChannel(
  'effects_dart_example/export_service',
);

/// An export that is running under the app's Android service, where there is one.
final class BackgroundExport {
  BackgroundExport._(this.job, this.result);

  /// The engine's job: [EngineJob.cancel] stops the export, and so does Cancel in the notification.
  final EngineJob job;

  /// The engine's answer once the export has finished, or the failure it ended with, a
  /// [CancelledException] when it was cancelled: what [EngineJob.result] answers, and nothing the
  /// service does changes it. Whichever it is, the service has been ended by the time this answers,
  /// and as with the job's own, a failure nobody listens for is not reported anywhere else.
  final Future<Object?> result;

  /// Whether an export runs under the service, or is starting or ending there. The service has one
  /// notification and one Cancel, which are one export's.
  static bool _serviceTaken = false;

  /// Starts the export [start] makes under the service of the app's Android code, and answers once
  /// it is under way.
  ///
  /// The service is asked for first, which must happen while the app is in the foreground, since
  /// Android refuses one started from the background, so call this from the user's tap. A refusal
  /// is thrown as the [PlatformException] of the channel, and no export is started. One export at a
  /// time runs under the service: asking for a second before the [result] of the first has answered
  /// throws a [StateError], and starts nothing. Where the platform has no such service, the export
  /// runs without one.
  static Future<BackgroundExport> start(
    Future<EngineJob> Function() start,
  ) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      final EngineJob job = await start();
      return BackgroundExport._(job, job.result);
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
      await exportServiceChannel.invokeMethod<void>('start');
      serviceStarted = true;
      final EngineJob job = await start();
      begun.complete(job);
      return BackgroundExport._(job, _underService(job)..ignore());
    } on Object {
      begun.complete(null);
      await _leave(serviceStarted: serviceStarted);
      rethrow;
    }
  }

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
    try {
      return await job.result;
    } finally {
      await shown;
      await _leave(serviceStarted: true);
    }
  }

  /// Ends the service, when it was started, and leaves it to the next export. It is listened to until
  /// it has answered: a cancel it asked for before that is this export's, and one that reached no
  /// listener would be kept for the next one, and cancel it.
  static Future<void> _leave({required bool serviceStarted}) async {
    if (serviceStarted) {
      await _tell('finish');
    }
    exportServiceChannel.setMethodCallHandler(null);
    _serviceTaken = false;
  }

  /// Tells the service [method]. A failure to is reported as Flutter's own are, and neither stops the
  /// export nor stands in for how it ended.
  static Future<void> _tell(
    String method, [
    Map<String, int>? arguments,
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
