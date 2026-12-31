import 'dart:async';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/export/background_export.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// An engine job the test drives: its reports, its answer and what was asked of it.
final class FakeJob implements EngineJob {
  final StreamController<Progress> reports = StreamController<Progress>();
  final Completer<Object?> answer = Completer<Object?>();
  final List<String> asked = <String>[];

  /// What a cancel fails with, when set: the engine could not be told, so the job goes on.
  CraftException? cancelFailure;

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
    if (cancelFailure case final CraftException failure) {
      throw failure;
    }
    if (!answer.isCompleted) {
      await end(const CancelledException(message: 'cancelled'));
    }
  }

  @override
  Future<void> systemHeld() async => asked.add('held');

  @override
  Future<void> systemHeldNoLonger() async => asked.add('held no longer');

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

/// The service's end, told that the export is whole, and told that it is not.
const String endedWhole = 'finish {success: true}';
const String endedNotWhole = 'finish {success: false}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> calls;
  late List<int> names;
  late Object? Function(MethodCall call) onCall;

  setUp(() {
    calls = <String>[];
    names = <int>[];
    onCall = (MethodCall call) => null;
    messenger.setMockMethodCallHandler(exportServiceChannel, (call) async {
      // A token only says which export a message is of: what a test says of one export need not
      // repeat its name, and the tests of the name itself read what was sent through `names`.
      Object? arguments = call.arguments;
      if (arguments is Map && arguments.containsKey('token')) {
        names.add(arguments['token']! as int);
        final Map<Object?, Object?> theRest = {...arguments}..remove('token');
        arguments = theRest.isEmpty ? null : theRest;
      }
      calls.add(arguments == null ? call.method : '${call.method} $arguments');
      return onCall(call);
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(exportServiceChannel, null);
  });

  /// What the notification's Cancel is to Dart: a call from the service, naming the export it
  /// stands under when it names [token].
  Future<void> serviceCalls(String method, {int? token}) async {
    await messenger.handlePlatformMessage(
      exportServiceChannel.name,
      exportServiceChannel.codec.encodeMethodCall(
        MethodCall(
          method,
          token == null ? null : <String, int>{'token': token},
        ),
      ),
      (ByteData? _) {},
    );
  }

  test('the service is asked for before the export starts, its progress is '
      'shown as it comes, and the service ends once the export has '
      'answered', () async {
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start((_) async {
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
    expect(calls.where((String call) => call.startsWith('finish')), isEmpty);

    await job.end();
    expect(await export.result, 'done');
    expect(calls.last, endedWhole);
    expect(
      calls.where((String call) => call.startsWith('finish')),
      hasLength(1),
    );
  });

  test('Cancel in the notification cancels the engine job, and the service '
      'ends with the cancelled export', () async {
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(
      (_) async => job,
    );
    final Future<void> cancelled = expectLater(
      export.result,
      throwsA(isA<CancelledException>()),
    );
    await serviceCalls('cancel', token: names.last);
    await cancelled;
    expect(job.asked, <String>['cancel', 'held no longer']);
    expect(calls.last, endedNotWhole);
  });

  test('a cancel the engine could not be told of leaves the export to the time '
      'the engine asks for: it is told that the hold is gone', () async {
    final FakeJob job = FakeJob()..cancelFailure = refusal;
    final BackgroundExport export = await BackgroundExport.start(
      (_) async => job,
    );
    await serviceCalls('cancel', token: names.last);
    expect(job.asked, <String>['cancel', 'held no longer']);
    await job.end();
    expect(await export.result, 'done');
  });

  test('an export that fails ends the service and fails with the engine\'s '
      'words', () async {
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(
      (_) async => job,
    );
    final Future<void> failed = expectLater(
      export.result,
      throwsA(isA<InvalidParamsException>()),
    );
    await job.end(refusal);
    await failed;
    expect(calls.last, endedNotWhole);
  });

  test('an export that cannot start ends the service the app began', () async {
    await expectLater(
      BackgroundExport.start((_) async => throw refusal),
      throwsA(isA<InvalidParamsException>()),
    );
    expect(calls, <String>['start', endedNotWhole]);
  });

  test('a refusal of the service is thrown and no export is started', () async {
    onCall = (MethodCall call) =>
        throw PlatformException(code: 'service-refused', message: 'later');
    bool started = false;
    await expectLater(
      BackgroundExport.start((_) async {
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
      (_) async => job,
    );
    await serviceCalls('rewind');
    expect(job.asked, isEmpty);
    await job.end();
    await export.result;
  });

  test('where the platform has no service the export runs alone', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start((
      bool systemHeld,
    ) async {
      expect(systemHeld, isFalse);
      return job;
    });
    job.reports.add(const Progress(done: 1, total: 2));
    unawaited(job.end());
    expect(await export.result, 'done');
    expect(calls, isEmpty);
    expect(export.noSystemTask, 'the platform has no task for an export');
  });

  group('on iOS the same channel reaches the continued processing task', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);

    test('its answer says why the system holds no task for the export, and '
        'nothing where it holds one, as Android\'s does, and the export is '
        'started held where one holds it', () async {
      for (final (TargetPlatform platform, String? answer)
          in <(TargetPlatform, String?)>[
            (TargetPlatform.iOS, null),
            (TargetPlatform.iOS, 'BGTaskSchedulerErrorDomain 1'),
            (TargetPlatform.android, null),
          ]) {
        debugDefaultTargetPlatformOverride = platform;
        onCall = (MethodCall call) => call.method == 'start' ? answer : null;
        final FakeJob job = FakeJob();
        final List<bool> held = <bool>[];
        final BackgroundExport export = await BackgroundExport.start((
          bool systemHeld,
        ) async {
          held.add(systemHeld);
          return job;
        });
        expect(export.noSystemTask, answer, reason: '$platform');
        expect(held, <bool>[answer == null], reason: '$platform');
        await job.end();
        await export.result;
      }
    });

    test('the task is asked for before the export, told its progress, and '
        'ended with the export, and the system taking its time back cancels '
        'the job', () async {
      final FakeJob job = FakeJob();
      final BackgroundExport export = await BackgroundExport.start((_) async {
        calls.add('export');
        return job;
      });
      expect(calls, <String>['start', 'export']);
      job.reports.add(const Progress(done: 3, total: 30));
      await pumpEventQueue();
      expect(calls.last, 'progress {done: 3, total: 30}');
      final Future<void> cancelled = expectLater(
        export.result,
        throwsA(isA<CancelledException>()),
      );
      await serviceCalls('cancel', token: names.last);
      await cancelled;
      expect(job.asked, <String>['cancel', 'held no longer']);
      expect(calls.last, endedNotWhole);
    });
  });

  test('a cancel the service asks for before there is a job stops the job as '
      'soon as there is one', () async {
    final FakeJob job = FakeJob();
    final Completer<EngineJob> starting = Completer<EngineJob>();
    onCall = (MethodCall call) {
      if (call.method == 'start') {
        unawaited(serviceCalls('cancel', token: names.last));
      }
      return null;
    };
    final Future<BackgroundExport> export = BackgroundExport.start(
      (_) => starting.future,
    );
    await pumpEventQueue();
    starting.complete(job);
    await expectLater(
      (await export).result,
      throwsA(isA<CancelledException>()),
    );
    await pumpEventQueue();
    expect(job.asked, <String>['cancel', 'held no longer']);
  });

  test('a cancel the service asks for while an export fails to start is '
      'answered, and cancels nothing', () async {
    final Completer<EngineJob> starting = Completer<EngineJob>();
    final Future<void> failed = expectLater(
      BackgroundExport.start((_) => starting.future),
      throwsA(refusal),
    );
    final Future<void> answered = serviceCalls('cancel', token: names.last);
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
            MethodCall('cancel', <String, int>{'token': names.last}),
          ),
          (ByteData? _) {},
        );
      }
      return null;
    };
    final BackgroundExport export = await BackgroundExport.start(
      (_) async => first,
    );
    await first.end();
    expect(await export.result, 'done');
    await pumpEventQueue();
    expect(first.asked, <String>['cancel', 'held no longer']);

    onCall = (MethodCall call) => null;
    final FakeJob second = FakeJob();
    final BackgroundExport next = await BackgroundExport.start(
      (_) async => second,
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
      (_) async => first,
    );
    calls.clear();
    await expectLater(
      BackgroundExport.start((_) async => fail('a second export started')),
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
    await serviceCalls('cancel', token: names.last);
    expect(first.asked, <String>['cancel', 'held no longer']);
    await expectLater(export.result, throwsA(isA<CancelledException>()));
    expect(calls, <String>[endedNotWhole]);

    final FakeJob second = FakeJob();
    final BackgroundExport next = await BackgroundExport.start(
      (_) async => second,
    );
    await second.end();
    expect(await next.result, 'done');
  });

  test('an export the service was refused for, or that could not start, '
      'leaves the service to the next one', () async {
    onCall = (MethodCall call) =>
        throw PlatformException(code: 'service-refused', message: 'later');
    await expectLater(
      BackgroundExport.start((_) async => FakeJob()),
      throwsA(isA<PlatformException>()),
    );
    onCall = (MethodCall call) => null;
    await expectLater(
      BackgroundExport.start((_) async => throw refusal),
      throwsA(refusal),
    );
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(
      (_) async => job,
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
        (_) async => job,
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
    await BackgroundExport.start((_) async => job);
    await job.end(refusal);
    await pumpEventQueue();
    expect(calls.last, endedNotWhole);
  });

  test('the start names an export once, and every message after carries that '
      'name, so the next export can let it pass', () async {
    final FakeJob job = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(
      (_) async => job,
    );
    final int named = names.last;
    job.reports.add(const Progress(done: 1, total: 2));
    await pumpEventQueue();
    expect(names, <int>[named, named]);
    await job.end();
    expect(await export.result, 'done');
    expect(names, <int>[named, named, named]);

    final FakeJob next = FakeJob();
    final BackgroundExport following = await BackgroundExport.start(
      (_) async => next,
    );
    expect(names.last, isNot(named));
    final int nextNamed = names.last;
    await next.end();
    expect(await following.result, 'done');
    expect(names, <int>[named, named, named, nextNamed, nextNamed]);
  });

  test('an export that starts while the last one\'s reports are still on '
      'their way is not ended by them', () async {
    final Completer<void> held = Completer<void>();
    onCall = (MethodCall call) async {
      if (call.method != 'start') await held.future;
      return null;
    };
    final FakeJob first = FakeJob();
    final BackgroundExport export = await BackgroundExport.start(
      (_) async => first,
    );
    final int named = names.last;
    first.reports.add(const Progress(done: 1, total: 2));
    await pumpEventQueue();
    // The job answers while its held progress reply is still owed: the close of its reports waits
    // on that reply, and nothing of the next export waits on the close.
    unawaited(first.end());
    await pumpEventQueue(); // the place frees as the export answers, reply owed or not
    final FakeJob second = FakeJob();
    final BackgroundExport next = await BackgroundExport.start(
      (_) async => second,
    );
    final int nextNamed = names.last;
    // The last export's progress is answered, and its end arrives after the next one started.
    held.complete();
    await pumpEventQueue();
    expect(await export.result, 'done');
    expect(
      calls.where((String call) => call.startsWith('finish')),
      hasLength(1),
    );
    // A stop the service told on the last export's account reaches this export's listener, as a
    // kept one always does: named for that export, it stops nothing of this one.
    final Future<void> cancelled = expectLater(
      next.result,
      throwsA(isA<CancelledException>()),
    );
    await serviceCalls('cancel', token: named);
    expect(second.asked, isEmpty);
    await serviceCalls('cancel', token: nextNamed);
    await cancelled;
    expect(second.asked, <String>['cancel', 'held no longer']);
  });
}
