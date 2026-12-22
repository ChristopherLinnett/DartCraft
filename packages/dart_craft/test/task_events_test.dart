// What an engine tells of its background tasks, as Dart hears it: each word handed to the engine it
// names, in the order the native side told them, a landing's record read as JSON; each listener's
// words begun with TasksMissed and held within the bound; one upstream for every listener at once.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft/src/tasks.dart';
import 'package:dart_craft/testing.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';

/// A landing's record, as the engine writes the one it keeps of a task that has ended.
const Map<String, Object?> record = {
  'id': 'task:1',
  'kind': 'import',
  'status': 'done',
};

/// [record] as the UTF-8 JSON it crosses as.
Uint8List crossed(Object? record) =>
    Uint8List.fromList(utf8.encode(jsonEncode(record)));

/// A native side of the test's own: each opening of the task words is a stream of its own, listened to once, and
/// what each bound was given with.
final class NativeWords {
  /// Every opening so far, the newest last.
  final List<StreamController<TaskEventMessage>> openings = [];

  /// Each bound given, as words and bytes.
  final List<(int, int)> bounds = [];

  /// What a bound is refused with, when set.
  CraftException? refusal;

  /// The opening that stands, which every word is told on.
  StreamController<TaskEventMessage> get open => openings.last;

  Stream<TaskEventMessage> events() {
    final opening = StreamController<TaskEventMessage>();
    openings.add(opening);
    return opening.stream;
  }

  Future<void> giveBound(int words, int bytes) async {
    bounds.add((words, bytes));
    final refused = refusal;
    if (refused != null) throw refused;
  }

  /// A landing of [record] for the engine under [handle].
  TaskEventMessage landed(int handle, [Object? record = record]) =>
      TaskEventMessage(handle: handle, landed: crossed(record));
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  group('an engine over the stand-in host', () {
    late StandInHost host;

    setUp(() {
      host = StandInHost()
        ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
      var handle = 6;
      host.onStart((_) => ++handle);
    });

    tearDown(() => host.uninstall());

    test('gives the native side Dart\'s bound before it listens to the task '
        'words', () async {
      final engine = await CraftEngine.start('myapp');
      engine.tasks.listen((_) {});
      await pumpEventQueue();
      expect(host.taskListens, [
        (words: maxTaskBacklogWords, bytes: maxTaskBacklogBytes),
      ]);
    });

    test('hears TasksMissed first, then each word of its own, in order: a '
        'landing with its record, and the word that tasks may have landed '
        'untold', () async {
      final engine = await CraftEngine.start('myapp');
      final heard = <TaskEvent>[];
      engine.tasks.listen(heard.add);
      await pumpEventQueue();
      await host.reportTask(engine.handle, const TasksMissed());
      await host.reportTask(engine.handle, const TaskLanded(record));
      await pumpEventQueue();
      expect(heard, [
        isA<TasksMissed>(),
        isA<TasksMissed>(),
        isA<TaskLanded>(),
      ]);
      expect((heard.last as TaskLanded).record, record);
    });

    test('hears no other engine\'s word', () async {
      final one = await CraftEngine.start('myapp');
      final other = await CraftEngine.start('myapp');
      final heard = <TaskEvent>[];
      one.tasks.listen(heard.add);
      await pumpEventQueue();
      await host.reportTask(other.handle, const TaskLanded(record));
      await pumpEventQueue();
      expect(heard, [isA<TasksMissed>()]);
    });

    test('with any number of listeners, each hears TasksMissed first and every '
        'word from when it listens on', () async {
      final engine = await CraftEngine.start('myapp');
      final first = <TaskEvent>[];
      final second = <TaskEvent>[];
      engine.tasks.listen(first.add);
      await pumpEventQueue();
      await host.reportTask(engine.handle, const TaskLanded(record));
      await pumpEventQueue();
      engine.tasks.listen(second.add);
      await host.reportTask(engine.handle, const TaskLanded(record));
      await pumpEventQueue();
      expect(first, [isA<TasksMissed>(), isA<TaskLanded>(), isA<TaskLanded>()]);
      expect(second, [isA<TasksMissed>(), isA<TaskLanded>()]);
    });
  });

  group('the words of one bridge', () {
    late NativeWords native;
    late Tasks tasks;

    setUp(() {
      native = NativeWords();
      tasks = Tasks(native.events, native.giveBound);
    });

    test('are one upstream for the listeners that overlap, of every engine, '
        'opened once Dart gave the bound', () async {
      final heard = <TaskEvent>[];
      tasks.of(1).listen(heard.add);
      tasks.of(2).listen(heard.add);
      tasks.of(1).listen(heard.add);
      await pumpEventQueue();
      expect(native.openings, hasLength(1));
      expect(native.bounds, [(maxTaskBacklogWords, maxTaskBacklogBytes)]);
      native.open
        ..add(native.landed(1))
        ..add(TaskEventMessage(handle: 2));
      await pumpEventQueue();
      expect(heard.whereType<TaskLanded>(), hasLength(2));
      expect(heard.whereType<TasksMissed>(), hasLength(3 + 1));
    });

    test(
      'close the upstream when the last listener leaves, and a listener that '
      'comes back opens it again and hears TasksMissed first',
      () async {
        final first = tasks.of(1).listen((_) {});
        await pumpEventQueue();
        final opened = native.open;
        await first.cancel();
        expect(opened.hasListener, isFalse, reason: 'the upstream is closed');
        // A landing while nobody listens is no word of anyone's.
        expect(native.openings, hasLength(1));
        final heard = <TaskEvent>[];
        tasks.of(1).listen(heard.add);
        await pumpEventQueue();
        expect(native.openings, hasLength(2));
        expect(native.bounds, hasLength(2));
        native.open.add(native.landed(1));
        await pumpEventQueue();
        expect(heard, [isA<TasksMissed>(), isA<TaskLanded>()]);
      },
    );

    test('hold a paused listener\'s words within the bound: past it, one '
        'TasksMissed, then the words after it', () async {
      final heard = <TaskEvent>[];
      final listening = tasks.of(1).listen(heard.add);
      await pumpEventQueue();
      expect(heard, [isA<TasksMissed>()]);
      listening.pause();
      for (var at = 0; at < maxTaskBacklogWords; at++) {
        native.open.add(native.landed(1, {'n': at}));
      }
      await pumpEventQueue();
      expect(heard, hasLength(1), reason: 'nothing reaches a paused listener');
      listening.resume();
      await pumpEventQueue();
      expect(heard, hasLength(1 + maxTaskBacklogWords));
      listening.pause();
      for (var at = 0; at <= maxTaskBacklogWords; at++) {
        native.open.add(native.landed(1, {'n': at}));
      }
      native.open.add(native.landed(1));
      await pumpEventQueue();
      listening.resume();
      await pumpEventQueue();
      expect(heard.sublist(1 + maxTaskBacklogWords), [
        isA<TasksMissed>(),
        isA<TaskLanded>().having((word) => word.record, 'record', record),
      ]);
    });

    test('stop telling a listener that pauses in its handler, and hold what '
        'comes after within the bound', () async {
      final heard = <TaskEvent>[];
      late final StreamSubscription<TaskEvent> listening;
      listening = tasks.of(1).listen((word) {
        heard.add(word);
        if (heard.length == 2) {
          listening.pause();
        }
      });
      await pumpEventQueue();
      for (var at = 0; at < maxTaskBacklogWords; at++) {
        native.open.add(native.landed(1, {'n': at}));
      }
      await pumpEventQueue();
      expect(heard, hasLength(2), reason: 'the listener paused at the first');
      // With the rest held, two more pass the bound, and a record after them.
      native.open
        ..add(native.landed(1, {'n': -1}))
        ..add(native.landed(1, {'n': -2}))
        ..add(native.landed(1));
      await pumpEventQueue();
      listening.resume();
      await pumpEventQueue();
      expect(heard.sublist(2), [
        isA<TasksMissed>(),
        isA<TaskLanded>().having((word) => word.record, 'record', record),
      ]);
    });

    test('hand each word over as it is taken, so that a listener that pauses '
        'in its handler holds nothing in the stream\'s own buffer past the '
        'bound', () async {
      final heard = <Object>[];
      late final StreamSubscription<TaskEvent> listening;
      listening = tasks
          .of(1)
          .listen(
            heard.add,
            onError: (Object failure) {
              heard.add(failure);
              listening.pause();
            },
          );
      await pumpEventQueue();
      listening.pause();
      // Failures are handed over with no read between them, as a run of words is.
      for (var at = 0; at < maxTaskBacklogWords; at++) {
        native.open.addError(TypeError());
      }
      await pumpEventQueue();
      listening.resume();
      await pumpEventQueue();
      expect(heard, hasLength(2), reason: 'the listener paused at the first');
      // With the rest held, one more fills the bound, and a landing passes it.
      native.open
        ..addError(TypeError())
        ..add(native.landed(1))
        ..add(native.landed(1));
      await pumpEventQueue();
      listening.resume();
      await pumpEventQueue();
      expect(heard.sublist(2), [
        isA<TasksMissed>(),
        isA<TaskLanded>().having((word) => word.record, 'record', record),
      ]);
    });

    test('hold a paused listener\'s records within the bound in bytes, one '
        'over it alone among them', () async {
      final heard = <TaskEvent>[];
      final listening = tasks.of(1).listen(heard.add);
      await pumpEventQueue();
      listening.pause();
      native.open
        ..add(native.landed(1, 'x' * maxTaskBacklogBytes))
        ..add(native.landed(1));
      await pumpEventQueue();
      listening.resume();
      await pumpEventQueue();
      expect(heard, [
        isA<TasksMissed>(),
        isA<TasksMissed>(),
        isA<TaskLanded>(),
      ]);
    });

    test('hold what comes while a long record is read within the bound, the '
        'record read among it', () async {
      final heard = <TaskEvent>[];
      final all = Completer<void>();
      tasks.of(1).listen((word) {
        heard.add(word);
        if (heard.length == 3) all.complete();
      });
      await pumpEventQueue();
      final long = {...record, 'result': 'x' * (replyInlineLimit + 1)};
      native.open.add(native.landed(1, long));
      for (var at = 0; at < maxTaskBacklogWords; at++) {
        native.open.add(native.landed(1, {'n': at}));
      }
      native.open.add(native.landed(1));
      // The long one is read by an isolate of its own, which takes real time.
      await all.future.timeout(const Duration(seconds: 20));
      await pumpEventQueue();
      expect(heard, [
        isA<TasksMissed>(),
        isA<TasksMissed>(),
        isA<TaskLanded>().having((word) => word.record, 'record', record),
      ]);
    });

    test('keep their order when a long record is read on another isolate and '
        'a short one after it in place', () async {
      final heard = <Object?>[];
      final all = Completer<void>();
      tasks.of(1).listen((TaskEvent word) {
        heard.add(word is TaskLanded ? word.record : 'missed');
        if (heard.length == 3) {
          all.complete();
        }
      });
      await pumpEventQueue();
      final long = {...record, 'result': 'x' * (replyInlineLimit + 1)};
      native.open
        ..add(native.landed(1, long))
        ..add(native.landed(1));
      // The long one is read by an isolate of its own, which takes real time.
      await all.future.timeout(const Duration(seconds: 20));
      expect(heard, ['missed', long, record]);
    });

    test('let a record being read go when the engine says tasks may have '
        'landed untold meanwhile: its TasksMissed stands for it', () async {
      final heard = <Object?>[];
      final all = Completer<void>();
      tasks.of(1).listen((TaskEvent word) {
        heard.add(word is TaskLanded ? word.record : 'missed');
        if (heard.length == 3) {
          all.complete();
        }
      });
      await pumpEventQueue();
      final long = {...record, 'result': 'x' * (replyInlineLimit + 1)};
      native.open
        ..add(native.landed(1, long))
        ..add(TaskEventMessage(handle: 1))
        ..add(native.landed(1));
      await all.future.timeout(const Duration(seconds: 20));
      await pumpEventQueue();
      expect(heard, ['missed', 'missed', record]);
    });

    test('tell a landing whose record is not JSON as the typed error in its '
        'place, and go on', () async {
      final heard = <Object>[];
      tasks.of(1).listen(heard.add, onError: heard.add);
      await pumpEventQueue();
      native.open
        ..add(
          TaskEventMessage(
            handle: 1,
            landed: Uint8List.fromList(utf8.encode('{')),
          ),
        )
        ..add(TaskEventMessage(handle: 1));
      await pumpEventQueue();
      expect(heard, [
        isA<TasksMissed>(),
        isA<InternalErrorException>().having(
          (InternalErrorException e) => e.message,
          'message',
          startsWith('the engine answered with text that is not JSON'),
        ),
        isA<TasksMissed>(),
      ]);
    });

    test('tell a message this version cannot read to every listener, as the '
        'typed error of a reply of the wrong shape, and go on', () async {
      final one = <Object>[];
      final other = <Object>[];
      tasks.of(1).listen(one.add, onError: one.add);
      tasks.of(2).listen(other.add, onError: other.add);
      await pumpEventQueue();
      native.open
        ..addError(TypeError())
        ..add(TaskEventMessage(handle: 1));
      await pumpEventQueue();
      final unread = isA<InternalErrorException>().having(
        (InternalErrorException e) => e.message,
        'message',
        startsWith(
          'the bridge told a task word in a way this version cannot read: ',
        ),
      );
      expect(one, [isA<TasksMissed>(), unread, isA<TasksMissed>()]);
      expect(other, [isA<TasksMissed>(), unread]);
    });

    test('tell what the native side refuses a listener with, and a refused '
        'bound, to every listener as its typed error', () async {
      final heard = <Object>[];
      tasks.of(1).listen(heard.add, onError: heard.add);
      await pumpEventQueue();
      native.open.addError(
        PlatformException(
          code: 'internal',
          message: 'refused',
          details: {'detail': 'refused'},
        ),
      );
      await pumpEventQueue();
      expect(
        heard.last,
        isA<InternalErrorException>()
            .having(
              (InternalErrorException e) => e.message,
              'message',
              'refused',
            )
            .having(
              (InternalErrorException e) => e.detail,
              'detail',
              'refused',
            ),
        reason:
            'the refusal crossed as its own typed error, in the native '
            'side\'s words, not as the core\'s own reading of a word it '
            'cannot read',
      );
      final bounded = NativeWords()
        ..refusal = const InvalidParamsException('no', message: 'no');
      final refused = <Object>[];
      Tasks(
        bounded.events,
        bounded.giveBound,
      ).of(1).listen(refused.add, onError: refused.add);
      await pumpEventQueue();
      expect(bounded.openings, isEmpty, reason: 'nothing listened unbounded');
      expect(refused, [isA<TasksMissed>(), isA<InvalidParamsException>()]);
    });
  });
}
