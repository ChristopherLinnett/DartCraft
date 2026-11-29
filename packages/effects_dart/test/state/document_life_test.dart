// What a library of this package that holds something open for a document is told of it: its end,
// where its history stands, when every slice has been read, and how many calls were made.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_life.dart';
import 'package:effects_dart/src/state/reply_parsers.dart' show HistoryAnswer;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/exported_names.dart';
import '../support/recorded_engine.dart';

void main() {
  historyAndReads();

  test(
    'what a library of this package is told of a document is no public name: '
    'the seam, the history answer and the door stay inside the package',
    () async {
      final Set<String> exported = (await exportedNames()).keys.toSet();
      expect(
        exported.intersection(<String>{
          'DocumentLife',
          'DocumentCore',
          'DocumentDoor',
          'HistoryAnswer',
          'EngineMethods',
        }),
        isEmpty,
      );
      expect(
        exported,
        containsAll(<String>['EffectsDocument', 'DocumentGesture']),
      );
    },
  );

  test('a document says that it has ended once, as it is disposed of, and to a '
      'listener that finds it ended already', () async {
    final Harness h = Harness();
    final ValueListenable<bool> ended = DocumentLife.hasEnded(h.document);
    final Calls told = Calls(ended);
    final List<bool> found = <bool>[];
    ended.addListener(() => found.add(ended.value));
    expect(ended.value, isFalse);
    await h.edit();
    expect((ended.value, told.count), (false, 0));
    await h.document.dispose();
    expect((ended.value, told.count), (true, 1));
    expect(found, <bool>[true]);
    await h.document.dispose();
    expect(told.count, 1, reason: 'a second dispose tells nobody');
  });

  test('a listener that throws as it is told does not keep the document from '
      'ending: what it threw reaches the zone, and no round starts any '
      'more', () async {
    final Harness h = Harness();
    final Calls project = Calls(h.document.project);
    await settle();
    final int lines = h.transport.lines.length;
    final List<Object> uncaught = <Object>[];
    late final RefreshOutcome outcome;
    await runZonedGuarded(() async {
      DocumentLife.hasEnded(h.document)
          .addListener(() => throw StateError('a listener'));
      await h.document.dispose();
      await h.document.engine.exec('a.command');
      await settle();
      outcome = await h.document.refresh();
    }, (Object error, StackTrace stack) => uncaught.add(error));
    expect(uncaught.single, isA<StateError>());
    expect(DocumentLife.hasEnded(h.document).value, isTrue);
    expect(outcome, RefreshOutcome.disposed);
    expect(h.transport.lines, hasLength(lines), reason: 'no round any more');
    expect(project.count, 1);
  });
}

void historyAndReads() {
  group('where the history stands, read alone', () {
    test('is the engine\'s answer, read in a line of its own that asks for no '
        'round', () async {
      final Harness h = Harness();
      Calls(h.document.project);
      await settle();
      final int lines = h.transport.lines.length;
      final HistoryAnswer now = await DocumentLife.history(h.document);
      expect((
        now.current,
        now.previous,
      ), historyStates(recorded('facts.fields.3.history')));
      await settle();
      expect(h.rounds.skip(lines), <List<String>>[
        <String>['history {}'],
      ]);
    });

    test('leaves the history a round compares its own with as the last round '
        'read it, so a history found back at its first state still closes '
        'what holds an id', () async {
      final Harness h = Harness();
      final DocumentSlice<CompositionLayers> layers = h.document
          .composition(1)
          .layers;
      Calls(layers);
      await settle();
      expect(layers.value, isNotNull);
      h.engine.history(recorded('facts.reopen.4.history'));
      expect((await DocumentLife.history(h.document)).previous, isNull);
      await h.edit();
      expect(layers.isClosed, isTrue);
    });

    test('throws what the read failed with', () async {
      final Harness h = Harness();
      const GpuException failure = GpuException('d', message: 'm');
      h.transport.failure = failure;
      await expectLater(
        DocumentLife.history(h.document),
        throwsA(same(failure)),
      );
    });
  });

  group('a round that reads every slice', () {
    test('is waited for while a burst holds back a slice over the budget, and '
        'ends the wait once the burst has ended', () async {
      final Harness h = Harness(heavyReadLength: 0);
      Calls(h.document.composition(1).layers);
      await settle();
      final Completer<void> dragEnded = Completer<void>();
      final Future<void> burst = h.document.burst(() => dragEnded.future);
      bool read = false;
      final Future<void> everything = DocumentLife.everythingRead(h.document)
          .then((_) => read = true);
      await h.edit();
      expect(read, isFalse, reason: 'the burst held the composition back');
      dragEnded.complete();
      await burst;
      await everything;
      expect(h.rounds.last, <String>[readComposition]);
    });

    test('is waited for no more once the document ends, and not at all once '
        'it has', () async {
      final Harness h = Harness(heavyReadLength: 0);
      Calls(h.document.composition(1).layers);
      await settle();
      final Completer<void> dragEnded = Completer<void>();
      unawaited(h.document.burst(() => dragEnded.future));
      final Future<void> everything = DocumentLife.everythingRead(h.document);
      await settle();
      await h.document.dispose();
      await everything;
      await DocumentLife.everythingRead(h.document);
    });
  });

  test('the calls that can change a document are counted as each is handed '
      'on, before it is answered, and a read is not', () async {
    final Harness h = Harness();
    Calls(h.document.project);
    await settle();
    expect(DocumentLife.changesMade(h.document), 0, reason: 'rounds');
    h.transport.holdRequests = true;
    final Future<Object?> held = h.document.engine.exec('a.command');
    expect(DocumentLife.changesMade(h.document), 1);
    h.transport.holdRequests = false;
    h.transport.answerHeldRequest();
    await held;
    await h.document.engine.props(layer: const ItemReference.id(1));
    await DocumentLife.history(h.document);
    expect(DocumentLife.changesMade(h.document), 1);
    await h.document.engine.mcp(undoLine);
    expect(DocumentLife.changesMade(h.document), 2);
  });
}
