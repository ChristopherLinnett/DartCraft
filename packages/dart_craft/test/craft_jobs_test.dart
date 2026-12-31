import 'dart:async';
import 'dart:convert';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft/src/testing/stand_in_host.dart' show failure;
import 'package:dart_craft/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

/// Lets everything already under way finish: the replies on their way, and what their listeners do.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late StandInHost host;
  late StreamController<JobEventMessage> events;
  late List<bool> offIsolate;
  late int listened;
  late int nextId;

  /// The answers of the jobs under way, by id: a test completes one to end its job.
  late Map<int, Completer<Object?>> answers;

  CraftBridge bridge() => CraftBridge(
    binaryMessenger: binding.defaultBinaryMessenger,
    runOffIsolate: <R>(R Function() computation) async {
      offIsolate.add(true);
      return computation();
    },
    events: () {
      listened++;
      return events.stream;
    },
  );

  setUp(() {
    host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
    // Synchronous, as the channel is: a report is handled whole, in the turn its message arrives in.
    events = StreamController<JobEventMessage>.broadcast(sync: true);
    offIsolate = [];
    listened = 0;
    nextId = 40;
    answers = {};
    host.handlers['startEngine'] = (arguments) => [7];
    host.handlers['reserveJob'] = (arguments) => [++nextId];
    host.handlers['runJob'] = (arguments) =>
        (answers[arguments[2]! as int] = Completer<Object?>()).future;
    host.handlers['awaitJob'] = (arguments) =>
        (answers[arguments[1]! as int] = Completer<Object?>()).future;
    host.handlers['cancelJob'] = (arguments) => [null];
    host.handlers['sayJobSystemHeld'] = (arguments) => [null];
    host.handlers['forgetJob'] = (arguments) => [null];
  });
  tearDown(() => events.close());

  Future<CraftEngine> engine() => bridge().startEngine('stand-in');

  JobEventMessage report(int job, int done, {double? left}) =>
      JobEventMessage(job: job, done: done, total: 100, secondsLeft: left);

  /// Everything [job]'s stream says, as it says it; `done` once it has closed.
  List<Object> heard(CraftJob job) {
    final said = <Object>[];
    job.progress.listen(said.add, onDone: () => said.add('done'));
    return said;
  }

  group('a job', () {
    test('is one call under an id of its own, carrying UTF-8 JSON', () async {
      final job = await (await engine()).startJob('export', {'out': 'é.mp4'});
      await _settle();
      expect(job.id, 41);
      expect(job.method, 'export');
      expect(host.callsOf('reserveJob'), hasLength(1));
      final arguments = host.callsOf('runJob').single;
      expect(arguments[0], host.session);
      expect(arguments[1], 7);
      expect(arguments[2], 41);
      expect(arguments[3], 'export');
      expect(utf8.decode(arguments[4]! as Uint8List), '{"out":"é.mp4"}');
      expect('$job', 'CraftJob(export, id: 41)');
    });

    test('is under way when it is answered, started or found: its call has '
        'crossed', () async {
      final jobs = await engine();
      await jobs.startJob('export', {});
      expect(host.callsOf('runJob'), hasLength(1));
      host.handlers['listJobs'] = (arguments) => [
        [HeldJobMessage(job: 12, handle: 7, method: 'export')],
      ];
      await jobs.jobs();
      expect(host.callsOf('awaitJob'), hasLength(1));
    });

    test('ends with the reply of its own call, decoded', () async {
      final job = await (await engine()).startJob('export', {});
      await _settle();
      answers[41]!.complete([_bytes('{"frames":[1,"é"]}')]);
      expect(await job.result, {
        'frames': [1, 'é'],
      });
    });

    test('a reply over the limit is decoded off the UI isolate', () async {
      final job = await (await engine()).startJob('export', {});
      await _settle();
      answers[41]!.complete([_bytes('["${'x' * replyInlineLimit}"]')]);
      await job.result;
      expect(offIsolate, [true]);
    });

    test('refuses what is not JSON before anything is sent', () async {
      final jobs = await engine();
      await expectLater(
        jobs.startJob('export', {'x': DateTime(2000)}),
        throwsA(isA<InvalidParamsException>()),
      );
      expect(host.callsOf('reserveJob'), isEmpty);
      expect(host.callsOf('runJob'), isEmpty);
      expect(listened, 0);
    });

    test('an app without the plugin gets a typed failure from the '
        'start', () async {
      final jobs = await engine();
      host.handlers.remove('reserveJob');
      await expectLater(
        jobs.startJob('export', {}),
        throwsA(isA<InternalErrorException>()),
      );
      expect(listened, 0);
    });
  });

  group('progress', () {
    test('reaches its own job, in order, as it was reported', () async {
      final jobs = await engine();
      final first = await jobs.startJob('export', {});
      final second = await jobs.startJob('export', {});
      final ofFirst = heard(first);
      final ofSecond = heard(second);
      events
        ..add(report(41, 1))
        ..add(report(42, 50, left: 2.5))
        ..add(report(41, 2, left: 9))
        ..add(report(999, 3));
      await _settle();
      expect(ofFirst, [
        const Progress(done: 1, total: 100),
        const Progress(done: 2, total: 100, secondsLeft: 9),
      ]);
      expect(ofSecond, [
        const Progress(done: 50, total: 100, secondsLeft: 2.5),
      ]);
    });

    test('is listened for once, however many jobs there are', () async {
      host.handlers['listJobs'] = (arguments) => [
        [HeldJobMessage(job: 3, handle: 7, method: 'export')],
      ];
      final jobs = await engine();
      await jobs.startJob('export', {});
      await jobs.startJob('export', {});
      expect(await jobs.jobs(), hasLength(1));
      expect(listened, 1);
    });

    test('the stream closes when the result arrives, and a later report '
        'for that job is dropped', () async {
      final job = await (await engine()).startJob('export', {});
      final said = heard(job);
      events.add(report(41, 1));
      await _settle();
      answers[41]!.complete([_bytes('{}')]);
      await job.result;
      events.add(report(41, 2));
      await _settle();
      expect(said, [const Progress(done: 1, total: 100), 'done']);
      // A listener that comes after the end hears only the end.
      expect(heard(job)..length, isEmpty);
      await _settle();
      expect(await job.progress.toList(), isEmpty);
    });

    test('a hundred reports and the result at once: none reaches the app '
        'after the result, and every one it gets is in order', () async {
      final job = await (await engine()).startJob('export', {});
      await _settle();
      final seen = <Object>[];
      job.progress.listen((progress) => seen.add(progress.done));
      unawaited(job.result.then((_) => seen.add('result')));
      // The reply overtakes the reports posted just before it: some arrive ahead of it, the rest behind.
      for (var done = 1; done <= 60; done++) {
        events.add(report(41, done));
      }
      answers[41]!.complete([_bytes('{}')]);
      await _settle();
      for (var done = 61; done <= 100; done++) {
        events.add(report(41, done));
      }
      await _settle();
      expect(seen, [for (var done = 1; done <= 60; done++) done, 'result']);
    });

    test('a report that cannot be read is dropped, and the job still '
        'answers', () async {
      final job = await (await engine()).startJob('export', {});
      final said = heard(job);
      events.addError(StateError('not a report'));
      events.add(report(41, 5));
      await _settle();
      answers[41]!.complete([_bytes('7')]);
      expect(await job.result, 7);
      await _settle();
      expect(said, [const Progress(done: 5, total: 100), 'done']);
    });

    test('comes over the event channel the native side sends on', () async {
      final real = CraftBridge(binaryMessenger: binding.defaultBinaryMessenger);
      final job = await (await real.startEngine('stand-in')).startJob('e', {});
      final said = heard(job);
      await _settle();
      const progress = Progress(done: 3, total: 100, secondsLeft: 1.5);
      await host.reportProgress(41, progress);
      expect(said, [progress]);
    });
  });

  group('a job that fails', () {
    final reports = <(String, Object?, TypeMatcher<CraftException>)>[
      ('invalidParams', {'detail': 'd'}, isA<InvalidParamsException>()),
      (
        'commandFailed',
        {'detail': 'd', 'command': 'export', 'step': 2},
        isA<CommandFailedException>().having((e) => e.step, 'step', 2),
      ),
      ('notFound', {'detail': 'd'}, isA<NotFoundException>()),
      ('unsupported', {'detail': 'd'}, isA<UnsupportedException>()),
      ('cancelled', <String, Object?>{}, isA<CancelledException>()),
      ('io', {'detail': 'd'}, isA<IoException>()),
      ('gpu', {'detail': 'd'}, isA<GpuException>()),
      ('internal', {'detail': 'd'}, isA<InternalErrorException>()),
      ('busy', {'detail': 'd'}, isA<BusyException>()),
    ];
    for (final (kind, details, matcher) in reports) {
      test('as $kind ends as its type, and its stream closes', () async {
        final job = await (await engine()).startJob('export', {});
        final said = heard(job);
        await _settle();
        answers[41]!.complete(failure(kind, 'the words for $kind', details));
        await expectLater(
          job.result,
          throwsA(
            matcher.having(
              (CraftException e) => e.message,
              'message',
              'the words for $kind',
            ),
          ),
        );
        events.add(report(41, 9));
        await _settle();
        expect(said, ['done']);
      });
    }

    test('on a handle that is not running fails its result, not its '
        'start', () async {
      final job = await (await engine()).startJob('export', {});
      await _settle();
      answers[41]!.complete(
        failure('not-started', 'no engine is running under handle 7'),
      );
      await expectLater(
        job.result,
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'not-started: no engine is running under handle 7',
          ),
        ),
      );
    });

    test('with nobody awaiting its result fails nobody', () async {
      final job = await (await engine()).startJob('export', {});
      await _settle();
      answers[41]!.complete(failure('io', 'the disk is full', {'detail': 'd'}));
      // An error nobody handles would fail this test from its zone.
      await _settle();
      await expectLater(job.result, throwsA(isA<IoException>()));
    });

    test('with a reply that is not JSON is an internal failure', () async {
      final job = await (await engine()).startJob('export', {});
      await _settle();
      answers[41]!.complete([_bytes('oops')]);
      await expectLater(job.result, throwsA(isA<InternalErrorException>()));
    });

    test('with a reply in a shape this version cannot read is an internal '
        'failure', () async {
      final job = await (await engine()).startJob('export', {});
      final said = heard(job);
      await _settle();
      answers[41]!.complete(['text where bytes belong']);
      await expectLater(
        job.result,
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            startsWith(
              'the bridge answered a job in a way this version cannot read: ',
            ),
          ),
        ),
      );
      await _settle();
      expect(said, ['done']);
    });
  });

  group('cancel', () {
    test('is a call of its own that names the job, and the job then ends '
        'as cancelled', () async {
      final job = await (await engine()).startJob('export', {});
      await _settle();
      await job.cancel();
      expect(host.callsOf('cancelJob'), [
        [41],
      ]);
      answers[41]!.complete(
        failure('cancelled', 'cancelled', <String, Object?>{}),
      );
      await expectLater(
        job.result,
        throwsA(
          isA<CancelledException>().having(
            (error) => error.message,
            'message',
            'cancelled',
          ),
        ),
      );
    });

    test('after the job has answered changes nothing', () async {
      final job = await (await engine()).startJob('export', {});
      await _settle();
      answers[41]!.complete([_bytes('"kept"')]);
      expect(await job.result, 'kept');
      await job.cancel();
      await job.cancel();
      expect(await job.result, 'kept');
    });

    test('that the native side cannot be told of is a typed failure', () async {
      final job = await (await engine()).startJob('export', {});
      host.handlers.remove('cancelJob');
      await expectLater(job.cancel(), throwsA(isA<InternalErrorException>()));
    });
  });

  group('the word that a task of the system holds the app', () {
    test('is told of a job started with it, in the call that runs it, and of '
        'no other', () async {
      final jobs = await engine();
      await jobs.startJob('export', {}, systemHeld: true);
      await jobs.startJob('export', {});
      expect(host.callsOf('runJob').map((call) => call[5]), [true, false]);
      expect(host.callsOf('sayJobSystemHeld'), isEmpty);
    });

    test('and the one that none does any longer are each a call of their own '
        'that names the job', () async {
      final job = await (await engine()).startJob('export', {});
      await job.systemHeld();
      await job.systemHeldNoLonger();
      expect(host.callsOf('sayJobSystemHeld'), [
        [41, true],
        [41, false],
      ]);
    });

    test('crosses once the one said before it has been answered, so the last '
        'one said is the last one told', () async {
      final told = [Completer<Object?>(), Completer<Object?>()];
      host.handlers['sayJobSystemHeld'] = (arguments) =>
          told[host.callsOf('sayJobSystemHeld').length - 1].future;
      final job = await (await engine()).startJob('export', {});
      final words = [job.systemHeldNoLonger(), job.systemHeld()];
      await _settle();
      expect(host.callsOf('sayJobSystemHeld'), [
        [41, false],
      ]);
      told[0].complete([null]);
      await words[0];
      await _settle();
      expect(host.callsOf('sayJobSystemHeld'), [
        [41, false],
        [41, true],
      ]);
      told[1].complete([null]);
      await words[1];
    });

    test('that the native side cannot be told is a typed failure, and holds '
        'no later one back', () async {
      final job = await (await engine()).startJob('export', {});
      final answer = host.handlers.remove('sayJobSystemHeld')!;
      final lost = job.systemHeld();
      final later = job.systemHeldNoLonger();
      await expectLater(lost, throwsA(isA<InternalErrorException>()));
      host.handlers['sayJobSystemHeld'] = answer;
      await later;
      expect(host.callsOf('sayJobSystemHeld').last, [41, false]);
    });
  });

  group('after a restart of Dart', () {
    setUp(() {
      host.handlers['listJobs'] = (arguments) => [
        [
          HeldJobMessage(job: 12, handle: 7, method: 'export'),
          HeldJobMessage(job: 13, handle: 8, method: 'export'),
          HeldJobMessage(job: 14, handle: 7, method: 'template.render'),
        ],
      ];
    });

    test('the jobs an engine still runs are found, and each ends with what '
        'its job answers', () async {
      final found = await (await engine()).jobs();
      expect(
        [for (final job in found) (job.id, job.method)],
        [(12, 'export'), (14, 'template.render')],
      );
      expect(host.callsOf('awaitJob'), [
        [host.session, 12],
        [host.session, 14],
      ]);
      expect(host.callsOf('runJob'), isEmpty);
      final said = heard(found.first);
      events.add(report(12, 70, left: 3));
      await _settle();
      answers[12]!.complete([_bytes('{"done":true}')]);
      expect(await found.first.result, {'done': true});
      answers[14]!.complete(
        failure('cancelled', 'cancelled', <String, Object?>{}),
      );
      await expectLater(found.last.result, throwsA(isA<CancelledException>()));
      await _settle();
      expect(said, [
        const Progress(done: 70, total: 100, secondsLeft: 3),
        'done',
      ]);
    });

    test('a listing whose element is no job is a typed error too', () async {
      // The listing crosses as a view checked element by element as it is read,
      // after the read is over: it is read to its elements within the reading,
      // where a wrong element is this reply's wrong shape, in its own words.
      host.handlers['listJobs'] = (arguments) => [
        ['text'],
      ];
      await expectLater(
        (await engine()).jobs(),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            startsWith(
              'the bridge answered the jobs it holds in a way this version '
              'cannot read:',
            ),
          ),
        ),
      );
    });

    test('a found job is cancelled as any job is', () async {
      final found = await (await engine()).jobs();
      await found.first.cancel();
      expect(host.callsOf('cancelJob'), [
        [12],
      ]);
    });

    test('a found job takes the words of its hold as any job does', () async {
      final found = await (await engine()).jobs();
      await found.first.systemHeldNoLonger();
      await found.last.systemHeld();
      expect(host.callsOf('sayJobSystemHeld'), [
        [12, false],
        [14, true],
      ]);
    });

    test('a job this Dart already holds is answered as the one it '
        'holds', () async {
      final jobs = await engine();
      nextId = 11;
      final started = await jobs.startJob('export', {});
      await _settle();
      final found = await jobs.jobs();
      expect(found.first, same(started));
      expect(host.callsOf('awaitJob'), [
        [host.session, 14],
      ]);
      expect((await jobs.jobs()).last, same(found.last));
      expect(host.callsOf('awaitJob'), hasLength(1));
    });

    test('a job whose answer was pushed out before it was joined is an '
        'internal failure that says so', () async {
      host.handlers['awaitJob'] = (arguments) =>
          failure('unknown-job', 'no job is held under id 12');
      final found = await (await engine()).jobs();
      final said = heard(found.first);
      await expectLater(
        found.first.result,
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'unknown-job: no job is held under id 12',
          ),
        ),
      );
      // The job is over for this Dart as any ended job is: its stream has closed, and nothing waits on it.
      await _settle();
      expect(said, ['done']);
    });

    test('a job that ended with no Dart to hear it is found, and its result '
        'is ready', () async {
      host.handlers['awaitJob'] = (arguments) => [_bytes('{"frames":240}')];
      final found = await (await engine()).jobs();
      final said = heard(found.first);
      expect(await found.first.result, {'frames': 240});
      await _settle();
      expect(said, ['done']);
    });
  });

  group('the native side keeps a job until it is told its answer was '
      'heard', () {
    test('it is told once the answer has arrived, however the job '
        'ended', () async {
      final jobs = await engine();
      final answered = await jobs.startJob('export', {});
      final refused = await jobs.startJob('export', {});
      await _settle();
      expect(host.callsOf('forgetJob'), isEmpty);
      answers[41]!.complete([_bytes('{}')]);
      await answered.result;
      expect(host.callsOf('forgetJob'), [
        [41],
      ]);
      answers[42]!.complete(failure('io', 'the disk is full', {'detail': 'd'}));
      await expectLater(refused.result, throwsA(isA<IoException>()));
      expect(host.callsOf('forgetJob'), [
        [41],
        [42],
      ]);
    });

    test('it is told of a job the app let go of without ever asking how it '
        'ended', () async {
      final jobs = await engine();
      // Started and dropped: nothing listens to its progress, awaits its result or holds the job.
      await jobs.startJob('export', {});
      await _settle();
      answers[41]!.complete(
        failure('cancelled', 'the call was cancelled', <String, Object?>{}),
      );
      await _settle();
      // Only a Dart that is no longer there leaves an answer unheard: one that merely stopped caring does not.
      expect(host.callsOf('forgetJob'), [
        [41],
      ]);
      // Told, the native side holds it no longer, and nothing is found again.
      host.handlers['listJobs'] = (arguments) => [<HeldJobMessage>[]];
      expect(await jobs.jobs(), isEmpty);
    });

    test('it is told of a job that was joined, too', () async {
      host.handlers['listJobs'] = (arguments) => [
        [HeldJobMessage(job: 12, handle: 7, method: 'export')],
      ];
      final found = (await (await engine()).jobs()).single;
      answers[12]!.complete([_bytes('{}')]);
      await found.result;
      expect(host.callsOf('forgetJob'), [
        [12],
      ]);
    });

    test('a joined job whose result is waited for before its answer arrives is '
        'told of as it arrives', () async {
      host.handlers['listJobs'] = (arguments) => [
        [HeldJobMessage(job: 12, handle: 7, method: 'export')],
      ];
      final found = (await (await engine()).jobs()).single;
      // Someone is already waiting when the answer arrives, so its arrival is the hearing.
      final end = found.result.then((answer) => answer);
      answers[12]!.complete([_bytes('{}')]);
      expect(await end, <String, Object?>{});
      await _settle();
      expect(host.callsOf('forgetJob'), [
        [12],
      ]);
    });

    test('a native side that cannot be told fails nobody', () async {
      host.handlers.remove('forgetJob');
      final job = await (await engine()).startJob('export', {});
      await _settle();
      answers[41]!.complete([_bytes('"kept"')]);
      expect(await job.result, 'kept');
      // An error nobody handles would fail this test from its zone.
      await _settle();
    });

    test('a job whose answer arrived while the listing was on its way is not '
        'found again', () async {
      final listing = Completer<Object?>();
      host.handlers['listJobs'] = (arguments) => listing.future;
      final jobs = await engine();
      final job = await jobs.startJob('export', {});
      await _settle();
      final found = jobs.jobs();
      await _settle();
      answers[41]!.complete([_bytes('{}')]);
      await job.result;
      await _settle();
      // The native side listed the job before it was told that its answer had been heard.
      listing.complete([
        [HeldJobMessage(job: 41, handle: 7, method: 'export')],
      ]);
      expect(await found, isEmpty);
      expect(host.callsOf('awaitJob'), isEmpty);
    });

    test('a job the native side is still being told of is not found '
        'again', () async {
      final told = Completer<Object?>();
      host.handlers['forgetJob'] = (arguments) => told.future;
      host.handlers['listJobs'] = (arguments) => [
        [HeldJobMessage(job: 41, handle: 7, method: 'export')],
      ];
      final jobs = await engine();
      final job = await jobs.startJob('export', {});
      await _settle();
      answers[41]!.complete([_bytes('{}')]);
      await job.result;
      expect(await jobs.jobs(), isEmpty);
      expect(host.callsOf('awaitJob'), isEmpty);
      // Once it has been told, a job it still lists is one this Dart has not heard: it is joined.
      told.complete([null]);
      await _settle();
      expect(await jobs.jobs(), hasLength(1));
      expect(host.callsOf('awaitJob'), [
        [host.session, 41],
      ]);
    });
  });

  group('a joined answer waits to be heard, so a listing that fails partway '
      'loses no end', () {
    test('a job joined from the first engine still shows its end on the next '
        'listing, and is heard not listed again', () async {
      final dart = bridge();
      final first = await dart.startEngine('stand-in');
      host.handlers['startEngine'] = (arguments) => [8];
      final second = await dart.startEngine('stand-in');
      final held = [
        HeldJobMessage(job: 12, handle: 7, method: 'export'),
        HeldJobMessage(job: 13, handle: 8, method: 'export'),
      ];
      var listings = 0;
      // The listing of the second engine is the one that fails, after the first's job was joined.
      host.handlers['listJobs'] = (arguments) => ++listings == 2
          ? failure('io', 'the engine would not answer', {
              'detail': 'the engine would not answer',
            })
          : [held];
      host.handlers['forgetJob'] = (arguments) {
        held.removeWhere((job) => job.job == arguments[0]!);
        return [null];
      };
      final found = await first.jobs();
      expect([for (final job in found) job.id], [12]);
      await expectLater(second.jobs(), throwsA(isA<IoException>()));
      answers[12]!.complete([_bytes('{"frames":240}')]);
      await _settle();
      // Nothing has heard the end yet: the native side still holds it, told of nothing.
      expect(host.callsOf('forgetJob'), isEmpty);
      final again = await first.jobs();
      expect(again.single, same(found.single));
      expect(await again.single.result, {'frames': 240});
      await _settle();
      // The answer has reached a listener: only now is the native side told, and only now does it let go.
      expect(host.callsOf('forgetJob'), [
        [12],
      ]);
      expect(await first.jobs(), isEmpty);
      expect(host.callsOf('awaitJob'), [
        [host.session, 12],
      ]);
    });

    test('a joined job whose answer no one hears goes on being listed, as the '
        'job it is', () async {
      host.handlers['listJobs'] = (arguments) => [
        [HeldJobMessage(job: 12, handle: 7, method: 'export')],
      ];
      final jobs = await engine();
      final found = (await jobs.jobs()).single;
      answers[12]!.complete([_bytes('{"frames":240}')]);
      await _settle();
      expect(host.callsOf('forgetJob'), isEmpty);
      expect(await jobs.jobs(), [same(found)]);
      expect(await jobs.jobs(), [same(found)]);
      expect(await found.result, {'frames': 240});
      await _settle();
      expect(host.callsOf('forgetJob'), [
        [12],
      ]);
      expect(host.callsOf('awaitJob'), [
        [host.session, 12],
      ]);
    });

    group('while the native side holds one', () {
      late List<HeldJobMessage> held;

      setUp(() {
        held = [HeldJobMessage(job: 12, handle: 7, method: 'export')];
        host.handlers['listJobs'] = (arguments) => [
          [...held],
        ];
        host.handlers['forgetJob'] = (arguments) {
          held.removeWhere((job) => job.job == arguments[0]!);
          return [null];
        };
      });

      void answer([String json = '{"frames":240}']) =>
          answers[12]!.complete([_bytes(json)]);

      test('a wait that gave up before the answer came has not '
          'heard it', () async {
        final jobs = await engine();
        final found = (await jobs.jobs()).single;
        await expectLater(
          found.result.timeout(const Duration(milliseconds: 5)),
          throwsA(isA<TimeoutException>()),
        );
        await found.result.asStream().listen((_) {}).cancel();
        answer();
        await _settle();
        expect(host.callsOf('forgetJob'), isEmpty);
        expect(await jobs.jobs(), [same(found)]);
        expect(await found.result, {'frames': 240});
        await _settle();
        expect(await jobs.jobs(), isEmpty);
      });

      test('it is told once, however many listeners the answer '
          'reaches', () async {
        final jobs = await engine();
        final found = (await jobs.jobs()).single;
        final ends = Future.wait([
          found.result,
          Future.any([found.result]),
          found.result.then((value) => value),
          found.result.asStream().single,
        ]);
        answer();
        expect(await ends, List.filled(4, {'frames': 240}));
        // One that listens once the job has been heard is answered all the same, and tells nothing again.
        expect(await found.result, {'frames': 240});
        await _settle();
        expect(host.callsOf('forgetJob'), [
          [12],
        ]);
      });

      test('a failure nobody listens for fails nobody, and is answered to who '
          'lists next', () async {
        final jobs = await engine();
        final found = (await jobs.jobs()).single;
        answers[12]!.complete(
          failure('io', 'the disk is full', {'detail': 'the disk is full'}),
        );
        // An error nobody handles would fail this test from its zone.
        await _settle();
        expect(host.callsOf('forgetJob'), isEmpty);
        expect(await jobs.jobs(), [same(found)]);
        await expectLater(found.result, throwsA(isA<IoException>()));
        await _settle();
        expect(await jobs.jobs(), isEmpty);
      });

      test('a native side that cannot be told of a joined job fails '
          'nobody', () async {
        final found = (await (await engine()).jobs()).single;
        host.handlers.remove('forgetJob');
        answer('"kept"');
        expect(await found.result, 'kept');
        await _settle();
      });

      test('a listing that fails at the first engine joins nothing, and the '
          'next joins what it finds', () async {
        final lists = host.handlers['listJobs']!;
        host.handlers['listJobs'] = (arguments) =>
            failure('io', 'no', {'detail': 'no'});
        final jobs = await engine();
        await expectLater(jobs.jobs(), throwsA(isA<IoException>()));
        expect(host.callsOf('awaitJob'), isEmpty);
        host.handlers['listJobs'] = lists;
        final found = (await jobs.jobs()).single;
        answer();
        expect(await found.result, {'frames': 240});
      });

      test('a listing that names a job twice joins it once, and is answered '
          'the one job for both', () async {
        held.add(held.single);
        final jobs = await engine();
        final found = await jobs.jobs();
        expect(found, [same(found.first), same(found.first)]);
        answer();
        await _settle();
        expect(await jobs.jobs(), [same(found.first), same(found.first)]);
        expect(host.callsOf('awaitJob'), [
          [host.session, 12],
        ]);
      });

      test('a joined job heard while a listing is on its way is not listed '
          'by it', () async {
        final jobs = await engine();
        final found = (await jobs.jobs()).single;
        answer();
        await _settle();
        final listing = Completer<Object?>();
        host.handlers['listJobs'] = (arguments) => listing.future;
        final again = jobs.jobs();
        await _settle();
        final listed = [...held];
        expect(await found.result, {'frames': 240});
        await _settle();
        // The native side listed the job before it was told that its answer had been heard.
        listing.complete([listed]);
        expect(await again, isEmpty);
        expect(host.callsOf('awaitJob'), hasLength(1));
      });

      test('a joined job the native side holds no longer is let go of, its '
          'answer unheard', () async {
        final jobs = await engine();
        final found = (await jobs.jobs()).single;
        answer();
        await _settle();
        // Its engine ended, or newer answers nobody heard pushed it out.
        final gone = held.removeLast();
        expect(await jobs.jobs(), isEmpty);
        // Nothing of it is held here: whoever kept it has its answer still, and a listing would join it anew.
        expect(await found.result, {'frames': 240});
        await _settle();
        expect(host.callsOf('forgetJob'), isEmpty);
        held.add(gone);
        expect(await jobs.jobs(), [isNot(same(found))]);
        expect(host.callsOf('awaitJob'), hasLength(2));
      });

      test('a listing made before the native side held a job lets nothing of '
          'it go', () async {
        final jobs = await engine();
        final lists = host.handlers['listJobs']!;
        final early = Completer<Object?>();
        host.handlers['listJobs'] = (arguments) => early.future;
        final listing = jobs.jobs();
        await _settle();
        host.handlers['listJobs'] = lists;
        final found = (await jobs.jobs()).single;
        answer();
        await _settle();
        early.complete([<HeldJobMessage>[]]);
        expect(await listing, isEmpty);
        expect(await jobs.jobs(), [same(found)]);
      });

      test('a Dart that restarts again finds the job nothing has heard, and '
          'its answer', () async {
        await (await engine()).jobs();
        answer();
        await _settle();
        // The Dart that joined it is gone with what it held, and the native side still has the answer.
        host.handlers['awaitJob'] = (arguments) => [_bytes('{"frames":240}')];
        final found = (await (await engine()).jobs()).single;
        expect(await found.result, {'frames': 240});
        await _settle();
        expect(held, isEmpty);
      });
    });
  });
}
