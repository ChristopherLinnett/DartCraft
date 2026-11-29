import 'dart:async';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/background_export.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// An engine job the test drives: its reports, its answer and what was asked of it.
final class FakeJob implements EngineJob {
  final StreamController<Progress> reports = StreamController<Progress>();
  final Completer<Object?> answer = Completer<Object?>();
  final List<String> asked = <String>[];

  @override
  int get id => 1;

  @override
  String get method => 'export';

  @override
  Stream<Progress> get progress => reports.stream;

  @override
  Future<Object?> get result => answer.future;

  @override
  Future<void> cancel() async {
    asked.add('cancel');
    if (!answer.isCompleted) {
      await end(const CancelledException(message: 'cancelled'));
    }
  }

  /// The end of the job, as [failure] when it is given: its answer, and the end of its reports.
  Future<void> end([CraftException? failure]) async {
    if (failure == null) {
      answer.complete('done');
    } else {
      answer.completeError(failure);
    }
    await reports.close();
  }
}

const CraftException refusal = InvalidParamsException(
  'no way',
  message: 'no way',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> calls;
  late Object? Function(MethodCall call) onCall;

  setUp(() {
    calls = <String>[];
    onCall = (MethodCall call) => null;
    messenger.setMockMethodCallHandler(exportServiceChannel, (call) async {
      calls.add(
        call.arguments == null
            ? call.method
            : '${call.method} ${call.arguments}',
      );
      return onCall(call);
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(exportServiceChannel, null);
  });

  /// What the notification's Cancel is to Dart: a call from the service.
  Future<void> serviceCalls(String method) async {
    await messenger.handlePlatformMessage(
      exportServiceChannel.name,
      exportServiceChannel.codec.encodeMethodCall(MethodCall(method)),
      (ByteData? _) {},
    );
  }

  test('the service is asked for before the export starts, its progress is '
      'shown as it comes, and the service ends once the export has '
      'answered', () async {
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(() async {
      calls.add('export');
      return job;
    });
    expect(calls, <String>['start', 'export']);

    job.reports.add(const Progress(done: 0, total: 0));
    job.reports.add(const Progress(done: 3, total: 30));
    await pumpEventQueue();
    expect(calls.skip(2), <String>[
      'progress {done: 0, total: 0}',
      'progress {done: 3, total: 30}',
    ]);
    expect(calls, isNot(contains('finish')));

    await job.end();
    expect(await export.result, 'done');
    expect(calls.last, 'finish');
    expect(calls.where((String call) => call == 'finish'), hasLength(1));
  });

  test('Cancel in the notification cancels the engine job, and the service '
      'ends with the cancelled export', () async {
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(
      () async => job,
    );
    final Future<void> cancelled = expectLater(
      export.result,
      throwsA(isA<CancelledException>()),
    );
    await serviceCalls('cancel');
    await cancelled;
    expect(job.asked, <String>['cancel']);
    expect(calls.last, 'finish');
  });

  test('an export that fails ends the service and fails with the engine\'s '
      'words', () async {
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(
      () async => job,
    );
    final Future<void> failed = expectLater(
      export.result,
      throwsA(isA<InvalidParamsException>()),
    );
    await job.end(refusal);
    await failed;
    expect(calls.last, 'finish');
  });

  test('an export that cannot start ends the service the app began', () async {
    await expectLater(
      BackgroundExport.start(() async => throw refusal),
      throwsA(isA<InvalidParamsException>()),
    );
    expect(calls, <String>['start', 'finish']);
  });

  test('a refusal of the service is thrown and no export is started', () async {
    onCall = (MethodCall call) =>
        throw PlatformException(code: 'service-refused', message: 'later');
    bool started = false;
    await expectLater(
      BackgroundExport.start(() async {
        started = true;
        return FakeJob();
      }),
      throwsA(
        isA<PlatformException>().having(
          (PlatformException error) => error.code,
          'code',
          'service-refused',
        ),
      ),
    );
    expect(started, isFalse);
    expect(calls, <String>['start']);
  });

  test('a call of the service that is not a cancel is refused', () async {
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(
      () async => job,
    );
    await serviceCalls('rewind');
    expect(job.asked, isEmpty);
    await job.end();
    await export.result;
  });

  test('where the platform has no service the export runs alone', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(
      () async => job,
    );
    job.reports.add(const Progress(done: 1, total: 2));
    unawaited(job.end());
    expect(await export.result, 'done');
    expect(calls, isEmpty);
  });

  test('a cancel the service asks for before there is a job stops the job as '
      'soon as there is one', () async {
    final FakeJob job = FakeJob();
    final Completer<EngineJob> starting = Completer<EngineJob>();
    onCall = (MethodCall call) {
      if (call.method == 'start') {
        unawaited(serviceCalls('cancel'));
      }
      return null;
    };
    final Future<BackgroundExport> export = BackgroundExport.start(
      () => starting.future,
    );
    await pumpEventQueue();
    starting.complete(job);
    await expectLater(
      (await export).result,
      throwsA(isA<CancelledException>()),
    );
    expect(job.asked, <String>['cancel']);
  });

  test('a cancel the service asks for while an export fails to start is '
      'answered, and cancels nothing', () async {
    final Completer<EngineJob> starting = Completer<EngineJob>();
    final Future<void> failed = expectLater(
      BackgroundExport.start(() => starting.future),
      throwsA(refusal),
    );
    final Future<void> answered = serviceCalls('cancel');
    await pumpEventQueue();
    starting.completeError(refusal);
    await failed;
    await answered;
  });

  test('a cancel the service asks for as it is ended is of the export that '
      'ended, and the next one runs on', () async {
    final FakeJob first = FakeJob();
    onCall = (MethodCall call) {
      if (call.method == 'finish') {
        // As Flutter hands a message of the platform over: kept when there is no one to take it.
        ui.channelBuffers.push(
          exportServiceChannel.name,
          exportServiceChannel.codec.encodeMethodCall(
            const MethodCall('cancel'),
          ),
          (ByteData? _) {},
        );
      }
      return null;
    };
    final BackgroundExport export = await BackgroundExport.start(
      () async => first,
    );
    await first.end();
    expect(await export.result, 'done');
    expect(first.asked, <String>['cancel']);

    onCall = (MethodCall call) => null;
    final FakeJob second = FakeJob();
    final BackgroundExport next = await BackgroundExport.start(
      () async => second,
    );
    await pumpEventQueue();
    expect(second.asked, isEmpty);
    await second.end();
    expect(await next.result, 'done');
  });

  test('one export at a time runs under the service, and the next may start '
      'once its result has answered', () async {
    final FakeJob first = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(
      () async => first,
    );
    calls.clear();
    await expectLater(
      BackgroundExport.start(() async => fail('a second export started')),
      throwsA(
        isA<StateError>().having(
          (StateError error) => error.message,
          'message',
          'an export already runs under the service',
        ),
      ),
    );
    expect(calls, isEmpty);
    // The first still has its Cancel and its end.
    await serviceCalls('cancel');
    expect(first.asked, <String>['cancel']);
    await expectLater(export.result, throwsA(isA<CancelledException>()));
    expect(calls, <String>['finish']);

    final FakeJob second = FakeJob();
    final BackgroundExport next = await BackgroundExport.start(
      () async => second,
    );
    await second.end();
    expect(await next.result, 'done');
  });

  test('an export the service was refused for, or that could not start, '
      'leaves the service to the next one', () async {
    onCall = (MethodCall call) =>
        throw PlatformException(code: 'service-refused', message: 'later');
    await expectLater(
      BackgroundExport.start(() async => FakeJob()),
      throwsA(isA<PlatformException>()),
    );
    onCall = (MethodCall call) => null;
    await expectLater(
      BackgroundExport.start(() async => throw refusal),
      throwsA(refusal),
    );
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(
      () async => job,
    );
    await job.end();
    expect(await export.result, 'done');
  });

  test('what the service cannot be told is reported as Flutter\'s own failures '
      'are, and the result is still how the export ended', () async {
    final List<String> reported = <String>[];
    final FlutterExceptionHandler? before = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) =>
        reported.add('${details.context}: ${details.exception}');
    addTearDown(() => FlutterError.onError = before);
    onCall = (MethodCall call) => call.method == 'start'
        ? null
        : throw PlatformException(code: 'gone', message: call.method);
    for (final CraftException? failure in <CraftException?>[null, refusal]) {
      reported.clear();
      final FakeJob job = FakeJob();
      final BackgroundExport export = await BackgroundExport.start(
        () async => job,
      );
      job.reports.add(const Progress(done: 1, total: 2));
      job.reports.add(const Progress(done: 2, total: 2));
      await job.end(failure);
      await expectLater(
        export.result,
        failure == null ? completion('done') : throwsA(failure),
      );
      expect(reported, <String>[
        'while telling the export service progress: PlatformException(gone, progress, null, null)',
        'while telling the export service progress: PlatformException(gone, progress, null, null)',
        'while telling the export service finish: PlatformException(gone, finish, null, null)',
      ]);
    }
  });

  test('a failure nobody listens for is not reported anywhere else, as the '
      'job\'s own is not', () async {
    final FakeJob job = FakeJob();
    await BackgroundExport.start(() async => job);
    await job.end(refusal);
    await pumpEventQueue();
    expect(calls.last, 'finish');
  });
}
