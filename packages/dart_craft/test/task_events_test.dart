// What an engine tells of its background tasks, as Dart hears it: each word handed to the engine it
// names, in the order the native side told them, a landing's record read as JSON.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft/src/tasks.dart';
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/declared_number.dart';

const _kotlin =
    'android/src/main/kotlin/io/github/christopherlinnett/dartcraft/'
    'TaskEventSender.kt';
const _swift = 'ios/dart_craft/Sources/dart_craft/TaskEventSender.swift';

/// A landing's record, as the engine writes the one it keeps of a task that has ended.
const Map<String, Object?> record = {
  'id': 'task:1',
  'kind': 'import',
  'status': 'done',
};

/// [record] as the UTF-8 JSON it crosses as.
Uint8List crossed(Object? record) =>
    Uint8List.fromList(utf8.encode(jsonEncode(record)));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  group('the backlog of an engine\'s words is one bound on each side', () {
    test('Kotlin and Swift hold the words Dart does', () {
      expect(
        declaredNumber(
          File(_kotlin).readAsStringSync(),
          'const val MAX_TASK_BACKLOG_WORDS',
        ),
        maxTaskBacklogWords,
      );
      expect(
        declaredNumber(
          File(_swift).readAsStringSync(),
          'let maxTaskBacklogWords',
        ),
        maxTaskBacklogWords,
      );
    });

    test('Kotlin and Swift hold the bytes Dart does', () {
      expect(
        declaredNumber(
          File(_kotlin).readAsStringSync(),
          'const val MAX_TASK_BACKLOG_BYTES',
        ),
        maxTaskBacklogBytes,
      );
      expect(
        declaredNumber(
          File(_swift).readAsStringSync(),
          'let maxTaskBacklogBytes',
        ),
        maxTaskBacklogBytes,
      );
    });
  });

  group('an engine over the stand-in host', () {
    late StandInHost host;

    setUp(() {
      host = StandInHost()
        ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
      var handle = 6;
      host.onStart((_) => ++handle);
    });

    tearDown(() => host.uninstall());

    test('hears each word of its own, in order: a landing with its record, '
        'and the word that tasks may have landed untold', () async {
      final engine = await CraftEngine.start('myapp');
      final heard = <TaskEvent>[];
      engine.tasks.listen(heard.add);
      await host.reportTask(engine.handle, const TasksMissed());
      await host.reportTask(engine.handle, const TaskLanded(record));
      await pumpEventQueue();
      expect(heard, [isA<TasksMissed>(), isA<TaskLanded>()]);
      expect((heard.last as TaskLanded).record, record);
    });

    test('hears no other engine\'s word', () async {
      final one = await CraftEngine.start('myapp');
      final other = await CraftEngine.start('myapp');
      final heard = <TaskEvent>[];
      one.tasks.listen(heard.add);
      await host.reportTask(other.handle, const TaskLanded(record));
      await pumpEventQueue();
      expect(heard, isEmpty);
    });

    test('with any number of listeners, each hears every word from when it '
        'listens on', () async {
      final engine = await CraftEngine.start('myapp');
      final first = <TaskEvent>[];
      final second = <TaskEvent>[];
      engine.tasks.listen(first.add);
      await host.reportTask(engine.handle, const TasksMissed());
      await pumpEventQueue();
      engine.tasks.listen(second.add);
      await host.reportTask(engine.handle, const TaskLanded(record));
      await pumpEventQueue();
      expect(first, hasLength(2));
      expect(second.single, isA<TaskLanded>());
    });

    test('a word told while nothing listens is dropped, as the native side '
        'drops it', () async {
      final engine = await CraftEngine.start('myapp');
      await host.reportTask(engine.handle, const TaskLanded(record));
      final heard = <TaskEvent>[];
      engine.tasks.listen(heard.add);
      await pumpEventQueue();
      expect(heard, isEmpty);
    });
  });

  group('the words of one bridge', () {
    late StreamController<TaskEventMessage> native;
    late Tasks tasks;

    setUp(() {
      native = StreamController<TaskEventMessage>();
      tasks = Tasks(() => native.stream);
    });

    test('are listened to once, for every engine and every listener', () async {
      final heard = <TaskEvent>[];
      tasks.of(1).listen(heard.add);
      tasks.of(2).listen(heard.add);
      tasks.of(1).listen(heard.add);
      native
        ..add(TaskEventMessage(handle: 1, landed: crossed(record)))
        ..add(TaskEventMessage(handle: 2));
      await pumpEventQueue();
      expect(heard, hasLength(3));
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
      final long = {...record, 'result': 'x' * (replyInlineLimit + 1)};
      native
        ..add(TaskEventMessage(handle: 1, landed: crossed(long)))
        ..add(TaskEventMessage(handle: 1))
        ..add(TaskEventMessage(handle: 1, landed: crossed(record)));
      // The long one is read by an isolate of its own, which takes real time.
      await all.future.timeout(const Duration(seconds: 20));
      expect(heard, [long, 'missed', record]);
    });

    test('tell a landing whose record is not JSON as the typed error in its '
        'place, and go on', () async {
      final heard = <Object>[];
      tasks.of(1).listen(heard.add, onError: heard.add);
      native
        ..add(
          TaskEventMessage(
            handle: 1,
            landed: Uint8List.fromList(utf8.encode('{')),
          ),
        )
        ..add(TaskEventMessage(handle: 1));
      await pumpEventQueue();
      expect(heard, [
        isA<InternalErrorException>().having(
          (InternalErrorException e) => e.message,
          'message',
          startsWith('the engine answered with text that is not JSON'),
        ),
        isA<TasksMissed>(),
      ]);
    });

    test('drop a failure of the native side\'s stream, which names no engine, '
        'and go on', () async {
      final heard = <Object>[];
      tasks.of(1).listen(heard.add, onError: heard.add);
      native
        ..addError(TypeError())
        ..add(TaskEventMessage(handle: 1));
      await pumpEventQueue();
      expect(heard, [isA<TasksMissed>()]);
    });
  });
}
