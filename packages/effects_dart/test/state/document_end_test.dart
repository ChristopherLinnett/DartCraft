// What ends what: a document that started its engine ends it when it is disposed of, and an
// engine shut down through its document ends the document as it is asked, in either order and
// either of them twice; a document made over a transport leaves the transport's engine running
// when it is disposed of; and a call through a document that has ended is the engine's typed
// failure, never a wait. What the engine's start did is told back through the document as through
// the engine, and changes nothing.

import 'dart:async';

import 'package:dart_craft/testing.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/engine_life.dart';
import '../support/expectations.dart';

void main() {
  late Harness h;

  setUp(() => h = Harness());

  group('what the engine\'s start did, asked through a document', () {
    test(
      'is the transport\'s own report, and is followed by no round',
      () async {
        const Recovery report = Recovery(
          removed: <String>['/c/out.mp4'],
          untouched: <String>[],
          refused: <RecoveryNote>[],
          failed: <RecoveryNote>[],
          journal: <String>[],
        );
        h.transport.life.recovered = report;
        expect(await h.document.engine.recovery(), same(report));
        await settle();
        expect(h.transport.life.recoveries, 1);
        expect(h.transport.lines, isEmpty);
        expect(h.transport.requests, isEmpty);
      },
    );

    test(
      'fails as the transport fails it, and is followed by no round',
      () async {
        const IoException failure = IoException('d', message: 'm');
        h.transport.failure = failure;
        await expectLater(h.document.engine.recovery(), throwsA(same(failure)));
        await settle();
        expect(h.transport.lines, isEmpty);
      },
    );
  });

  group('shutting the engine down through its document', () {
    test('ends the engine, and the document as a dispose does: no round '
        'follows, every slice keeps what it last read and tells nobody '
        'anything more, and a refresh is answered that it was disposed '
        'of', () async {
      final Calls compositions = Calls(h.document.compositions);
      final Calls errors = Calls(h.document.error);
      expect(await h.document.refresh(), RefreshOutcome.readEverything);
      final CompositionsState? read = h.document.compositions.value;
      expect(read, isNotNull);
      final int lines = h.transport.lines.length;

      await h.document.engine.shutDown();
      await settle();
      expect(h.transport.life.shutDowns, 1);
      expect(h.transport.life.hasEnded, isTrue);
      expect(h.transport.lines, hasLength(lines));
      expect(h.document.compositions.value, same(read));
      expect(h.document.error.value, isNull);
      expect(compositions.count, 1);
      expect(errors.count, 0);
      expect(await h.document.refresh(), RefreshOutcome.disposed);
      expect(h.transport.lines, hasLength(lines));
    });

    test('answers a refresh that waited that the document was disposed '
        'of', () async {
      h.transport.holdLines = true;
      final List<RefreshOutcome> ended = <RefreshOutcome>[];
      unawaited(h.document.refresh().then(ended.add));
      await settle();
      expect(h.transport.held, hasLength(1), reason: 'its round is in flight');
      await h.document.engine.shutDown();
      await settle();
      expect(ended, <RefreshOutcome>[RefreshOutcome.disposed]);
    });

    test('leaves every other call through the document the engine\'s own '
        'typed failure, at once and with no round after it, while a second '
        'shut down succeeds and ends nothing and what the start did is '
        'answered as before', () async {
      await h.document.engine.shutDown();
      final int lines = h.transport.lines.length;
      final Map<String, Future<Object?> Function(EffectsEngine)> calls =
          <String, Future<Object?> Function(EffectsEngine)>{
            'exec': (EffectsEngine e) => e.exec('a.command'),
            'get': (EffectsEngine e) =>
                e.get(path: 'p', layer: const ItemReference.number(1)),
            'mcp': (EffectsEngine e) => e.mcp(setOpacityLine),
            'mcpJson': (EffectsEngine e) => e.mcpJson(<String, Object?>{}),
          };
      for (final MapEntry<String, Future<Object?> Function(EffectsEngine)> call
          in calls.entries) {
        await expectLater(
          call.value(h.document.engine),
          throwsA(same(shutDownAlready)),
          reason: call.key,
        );
      }
      await settle();
      // Each line the app sent reached the transport, which refused it, and no round followed any.
      expect(
        h.transport.lines.skip(lines),
        everyElement(isNot(contains('get_state'))),
      );
      // The two the parent's own engine answers after its end: recovery tells the start's
      // report back again, and a second shut down succeeds and ends nothing.
      expect(
        await h.document.engine.recovery(),
        same(h.transport.life.recovered),
      );
      await h.document.engine.shutDown();
      expect(h.transport.life.shutDowns, 2);
      expect(h.transport.life.hasEnded, isTrue);
    });

    test('and disposing of the document afterwards changes nothing', () async {
      await h.document.engine.shutDown();
      await h.document.dispose();
      await h.document.dispose();
      expect(await h.document.refresh(), RefreshOutcome.disposed);
      expect(h.transport.life.shutDowns, 1);
    });

    test('ends the document as it is asked, before the engine has ended: a '
        'round in flight then tells nobody what it is answered, the ending '
        'engine\'s refusal among them, and a refresh asked meanwhile sends no '
        'line', () async {
      const InternalErrorException ending = InternalErrorException(
        'not-started: the engine is ending',
        message: 'not-started: the engine is ending',
      );
      final Calls compositions = Calls(h.document.compositions);
      final Calls errors = Calls(h.document.error);
      expect(await h.document.refresh(), RefreshOutcome.readEverything);
      h.transport.holdLines = true;
      final List<RefreshOutcome> waited = <RefreshOutcome>[];
      unawaited(h.document.refresh().then(waited.add));
      await settle();
      expect(h.transport.held, hasLength(1), reason: 'a round is in flight');
      final int lines = h.transport.lines.length;

      final Completer<void> ends = Completer<void>();
      h.transport.life.endsWhen = ends.future;
      final Future<void> shutDown = h.document.engine.shutDown();
      final Future<RefreshOutcome> asked = h.document.refresh();
      h.transport
        ..failure = ending
        ..answerHeld();
      await settle();
      expect(h.transport.life.hasEnded, isFalse, reason: 'still ending');
      ends.complete();
      h.transport.failure = null;
      await shutDown;

      expect(await asked, RefreshOutcome.disposed);
      expect(waited, <RefreshOutcome>[RefreshOutcome.disposed]);
      expect(h.transport.lines, hasLength(lines));
      expect(h.document.error.value, isNull);
      expect(h.document.compositions.error.value, isNull);
      expect(errors.count, 0);
      expect(compositions.count, 1);
    });

    test('that fails has ended the document and the engine all the same: the '
        'failure is the caller\'s, no round follows it, and the next shut '
        'down asks the engine again, which answers it with nothing', () async {
      const InternalErrorException failure = InternalErrorException(
        'd',
        message: 'the engine did not end cleanly',
      );
      final Calls compositions = Calls(h.document.compositions);
      await h.document.refresh();
      final int lines = h.transport.lines.length;

      h.transport.failure = failure;
      await expectLater(h.document.engine.shutDown(), throwsA(same(failure)));
      await settle();
      expect(h.transport.life.hasEnded, isTrue);
      expect(h.transport.lines, hasLength(lines), reason: 'no round');
      expect(await h.document.refresh(), RefreshOutcome.disposed);
      expect(h.document.error.value, isNull);
      expect(compositions.count, 1);

      await h.document.engine.shutDown();
      expect(h.transport.life.shutDowns, 2);
    });
  });

  group('disposing of a document made over a transport', () {
    test('leaves the engine running: a call through the document still '
        'reaches it and is answered, with no round after it, and a shut down '
        'through the document still ends it', () async {
      await h.document.refresh();
      final int lines = h.transport.lines.length;
      await h.document.dispose();
      expect(h.transport.life.shutDowns, 0);

      h.transport.reply = <String, Object?>{'ok': true};
      expect(await h.document.engine.exec('a.command'), <String, Object?>{
        'ok': true,
      });
      await settle();
      expect(h.transport.requests, hasLength(1));
      expect(h.transport.lines, hasLength(lines));
      expect(h.transport.life.hasEnded, isFalse);

      await h.document.engine.shutDown();
      expect(h.transport.life.shutDowns, 1);
      expect(h.transport.life.hasEnded, isTrue);
      await expectLater(
        h.document.engine.exec('a.command'),
        throwsA(same(shutDownAlready)),
      );
    });
  });

  // A document that started its engine is its engine's one holder. Its start needs a native side,
  // which a test on this machine has not, so its state layer is made here as the start makes it.
  group('a document that started its engine', () {
    late DocumentCore started;

    setUp(() => started = DocumentCore(h.transport, endsEngine: true));

    test('ends it when it is disposed of: the state at once, and the engine '
        'once, answering when the engine has ended', () async {
      final Calls compositions = Calls(started.compositions);
      expect(await started.refresh(), RefreshOutcome.readEverything);
      final int lines = h.transport.lines.length;
      final Completer<void> ends = Completer<void>();
      h.transport.life.endsWhen = ends.future;

      bool answered = false;
      final Future<void> disposed = started.end().then((_) => answered = true);
      expect(await started.refresh(), RefreshOutcome.disposed);
      await settle();
      expect(h.transport.life.shutDowns, 1);
      expect(answered, isFalse, reason: 'the engine has not ended yet');
      ends.complete();
      await disposed;
      expect(h.transport.life.hasEnded, isTrue);
      expect(h.transport.lines, hasLength(lines));
      expect(compositions.count, 1);
      await expectLater(
        started.engine.exec('a.command'),
        throwsA(same(shutDownAlready)),
      );
    });

    test('asks the engine to end once, however often it is disposed of: '
        'while that end is under way, and after it', () async {
      final Completer<void> ends = Completer<void>();
      h.transport.life.endsWhen = ends.future;
      final Future<void> first = started.end();
      final Future<void> second = started.end();
      ends.complete();
      await Future.wait(<Future<void>>[first, second]);
      await started.end();
      expect(h.transport.life.shutDowns, 1);
      expect(h.transport.life.hasEnded, isTrue);
    });

    test('after a shut down through its engine, under way or answered, a '
        'dispose asks nothing more', () async {
      final Completer<void> ends = Completer<void>();
      h.transport.life.endsWhen = ends.future;
      final Future<void> shutDown = started.engine.shutDown();
      final Future<void> disposed = started.end();
      ends.complete();
      await Future.wait(<Future<void>>[shutDown, disposed]);
      await started.end();
      expect(h.transport.life.shutDowns, 1);
    });

    test('a shut down through its engine after the dispose reaches the '
        'engine, and is answered as the engine answers a second one: it '
        'succeeds and ends nothing', () async {
      await started.end();
      await started.engine.shutDown();
      expect(h.transport.life.shutDowns, 2);
      expect(h.transport.life.hasEnded, isTrue);
    });

    test('a dispose whose shut down fails fails with it: the state and the '
        'engine have ended all the same, and the next dispose asks the engine '
        'again, which answers it with nothing', () async {
      const InternalErrorException failure = InternalErrorException(
        'd',
        message: 'the engine did not end cleanly',
      );
      h.transport.failure = failure;
      await expectLater(started.end(), throwsA(same(failure)));
      expect(h.transport.life.hasEnded, isTrue);
      expect(await started.refresh(), RefreshOutcome.disposed);

      await started.end();
      expect(h.transport.life.shutDowns, 2);
    });

    test(
      'a shut down through its engine that failed leaves the next dispose '
      'to ask again, and one that a later shut down answered does not',
      () async {
        const InternalErrorException failure = InternalErrorException(
          'd',
          message: 'the engine did not end cleanly',
        );
        h.transport.failure = failure;
        await expectLater(started.engine.shutDown(), throwsA(same(failure)));
        await started.end();
        expect(h.transport.life.hasEnded, isTrue);
        // The engine has ended: the later shut down answers as the parent's own does, with
        // nothing, and leaves the document's end, which already succeeded, as it was.
        await started.engine.shutDown();
        await started.end();
        expect(h.transport.life.shutDowns, 3);
      },
    );
  });

  group('a document\'s own start', () {
    test('refuses a length below 0 by name before it starts an engine: the '
        'refusal is the argument\'s, where a start that nothing answers '
        'would fail as the bridge fails it', () async {
      final StandInHost host = StandInHost()
        ..install(
          TestWidgetsFlutterBinding.ensureInitialized()
              .defaultBinaryMessenger
              .setMockMessageHandler,
        );
      addTearDown(host.uninstall);
      await expectLater(
        EffectsDocument.start(heavyReadLength: -1),
        throwsA(
          refusedArgument('heavyReadLength is -1: a length is 0 or more'),
        ),
      );
      expect(host.starts, isEmpty);
      await expectLater(
        EffectsDocument.start(heavyReadLength: 0),
        throwsA(
          isA<InternalErrorException>().having(
            (InternalErrorException e) => e.message,
            'message',
            startsWith('channel-error: '),
          ),
        ),
      );
      expect(host.starts, hasLength(1));
    });
  });
}
