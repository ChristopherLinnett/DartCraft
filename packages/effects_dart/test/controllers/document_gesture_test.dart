// A gesture over a document: at most one call a frame and one at a time, inside one burst; what
// it shows meanwhile; and that it ends its burst and asks for no more frames however it ends.

import 'dart:async';
import 'dart:convert';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_door.dart';
import 'package:effects_dart/src/state/document_life.dart';
import 'package:effects_dart/src/state/reply_parsers.dart' show HistoryAnswer;
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/expectations.dart';
import '../support/manual_frames.dart';
import '../support/recorded_engine.dart';
import '../support/recording_transport.dart';
import '../support/reply_changes.dart';
import '../support/sent_params.dart';

/// The command a test's gesture sends each value with.
const String command = 'a.command';

/// The key [command] takes its value by: of the test's own making, as the command is, and no key
/// of any command of the engine's.
const String valueKey = 'v';

/// A gesture over a stand-in document, with frames a test begins by hand.
final class Rig {
  /// A rig whose gesture starts from [from], makes its values with [fit] and is told what the
  /// engine holds by [held].
  Rig({
    double? from,
    double Function(double value)? fit,
    Future<double> Function()? held,
    int? heavyReadLength,
    FramePacer? pacer,
  }) : h = Harness(heavyReadLength: heavyReadLength) {
    gesture = DocumentGesture<double>(
      h.document,
      frames: pacer ?? frames,
      from: from,
      fit: fit,
      held: held,
      send: (double value) async {
        await h.document.engine.exec(
          command,
          params: <String, Object?>{valueKey: value},
        );
        return null;
      },
    );
  }

  /// The document and its stand-in engine.
  final Harness h;

  /// The frames of the gesture.
  final ManualFrames frames = ManualFrames();

  /// The gesture under test.
  late final DocumentGesture<double> gesture;

  /// What holds a shut down of the document's engine in flight, until a test calls [release].
  final Completer<void> _shutDownMayEnd = Completer<void>();

  /// Lets a shut down that [documentEnds] holds on its way end, and lets what follows run.
  Future<void> release() async {
    if (!_shutDownMayEnd.isCompleted) {
      _shutDownMayEnd.complete();
    }
    await settle();
  }

  /// The door of the document, which says whether a burst is open.
  DocumentDoor get door => DocumentDoor.of(h.document);

  /// The values the engine was sent, in order. They are read off the requests as JSON, as the
  /// commands are below: [command] is the test's own, and [valueKey] no key of the engine's, which
  /// what a command of the engine's was sent ([SentParams]) takes alone.
  List<Object?> get sent => <Object?>[
    for (final Sent request in h.transport.requests)
      switch (jsonDecode(request.json)) {
        {'params': final Map<String, Object?> params} => params[valueKey],
        final Object? other => throw TestFailure(
          'this request runs no command: $other',
        ),
      },
  ];

  /// Begins one frame and lets what it started run.
  Future<void> frame() async {
    frames.frame();
    await settle();
  }

  /// The commands the engine was sent, in order.
  List<String> get commands => <String>[
    for (final Sent request in h.transport.requests)
      (jsonDecode(request.json) as Map<String, Object?>)['command']! as String,
  ];

  /// Makes the stand-in's history answer as the engine's does after a call that made a step, the
  /// state [id].
  void stepOnTop(String id) =>
      h.engine.history(withStepOnTop(recorded(harnessHistory), id: id));

  /// Another gesture over the same document, whose burst, open until it ends, keeps a round from
  /// reading the slices over the document's budget.
  DocumentGesture<double> another() => DocumentGesture<double>(
    h.document,
    frames: frames,
    send: (double value) async {
      await h.document.engine.exec(command);
      return null;
    },
  );
}

/// One way a document ends while a gesture of it is open.
typedef DocumentEnd = ({
  String how,
  // Whether the document's engine has ended when [end] has returned.
  bool engineEnded,
  Future<void> Function(Rig rig) end,
});

/// The ways a document ends, which every gesture ends its burst for alike: its dispose, a shut down
/// through its engine that the engine has answered, and one the engine has not answered yet.
final List<DocumentEnd> documentEnds = <DocumentEnd>[
  (
    how: 'the dispose of its document',
    engineEnded: false,
    end: (Rig rig) => rig.h.document.dispose(),
  ),
  (
    how: 'a shut down of its document\'s engine',
    engineEnded: true,
    end: (Rig rig) => rig.h.document.engine.shutDown(),
  ),
  (
    how: 'a shut down of its document\'s engine that is still on its way',
    engineEnded: false,
    end: (Rig rig) async {
      rig.h.transport.life.endsWhen = rig._shutDownMayEnd.future;
      unawaited(rig.h.document.engine.shutDown());
      await settle();
    },
  ),
];

/// The history the harness's stand-in answers with.
const String harnessHistory = 'facts.fields.3.history';

/// The line a gesture reads the history with alone, outside any round.
const List<String> historyAlone = <String>['history {}'];

/// How many lines read the history alone.
int historyReadsAlone(Rig rig) => rig.h.rounds
    .where((List<String> line) => listEquals(line, historyAlone))
    .length;

/// A pacer that does not keep to what it is asked: it calls back whoever ever asked, whenever a
/// test says, also those who took their ask back.
final class LooseFrames implements FramePacer {
  final List<void Function()> _everAsked = <void Function()>[];

  @override
  void Function() nextFrame(void Function() onFrame) {
    _everAsked.add(onFrame);
    return () {};
  }

  /// Calls back everyone who ever asked.
  void callEveryone() {
    for (final void Function() callback in _everAsked.toList()) {
      callback();
    }
  }
}

/// A controller of an app's own, which makes its gestures as [DocumentController] says, through
/// an override of [DocumentController.beginGesture] written as the class declares it.
final class AppController extends DocumentController {
  /// A controller of [document], whose gestures are paced by [frames].
  AppController(super.document, {super.frames});

  /// How many gestures the override began.
  int begun = 0;

  @override
  DocumentGesture<T> beginGesture<T extends Object>({
    required Future<String?> Function(T value) send,
    T? from,
    T Function(T value)? fit,
  }) {
    begun++;
    return super.beginGesture<T>(send: send, from: from, fit: fit);
  }

  /// Begins a gesture whose calls ask nothing of the engine.
  DocumentGesture<double> drag() =>
      beginGesture<double>(send: (double value) async => null);
}

void main() {
  group('a gesture sends at most one call a frame', () {
    test('many values given in one frame are one call, with the latest of '
        'them', () async {
      final Rig rig = Rig();
      rig.gesture
        ..update(1)
        ..update(2)
        ..update(3);
      expect(rig.sent, isEmpty, reason: 'nothing is sent before a frame');
      expect(rig.frames.asked, hasLength(1), reason: 'one ask for them all');
      await rig.frame();
      expect(rig.sent, <Object?>[3.0]);
      expect(rig.gesture.answered, 1);
    });

    test('each frame sends the value given since the frame before, and a frame '
        'with nothing new sends nothing', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      rig.gesture.update(2);
      await rig.frame();
      expect(rig.sent, <Object?>[1.0, 2.0]);
      expect(rig.frames.isAsked, isFalse);
      await rig.frame();
      expect(rig.sent, <Object?>[1.0, 2.0]);
    });

    test('no frame is asked for while no value waits to be sent', () async {
      final Rig rig = Rig();
      expect(rig.frames.isAsked, isFalse, reason: 'a gesture just made');
      rig.gesture.update(1);
      expect(rig.frames.isAsked, isTrue);
      await rig.frame();
      expect(rig.frames.isAsked, isFalse, reason: 'its value was sent');
      expect(rig.frames.asks, 1);
    });

    test('a value equal to the one last sent is not sent again, and takes '
        'back the frame asked for the value it replaces', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      rig.gesture.update(2);
      expect(rig.frames.isAsked, isTrue);
      rig.gesture.update(1);
      expect(rig.frames.isAsked, isFalse);
      await rig.frame();
      expect(rig.sent, <Object?>[1.0]);
    });

    test('the value a gesture starts from is not sent', () async {
      final Rig rig = Rig(from: 4)..gesture.update(4);
      expect(rig.frames.isAsked, isFalse);
      expect(rig.gesture.pending.value, 4.0, reason: 'it is shown');
      rig.gesture.update(5);
      await rig.frame();
      expect(rig.sent, <Object?>[5.0]);
    });

    test('a value is shown and sent as its fit makes it', () async {
      final Rig rig = Rig(fit: (double value) => value.roundToDouble());
      rig.gesture.update(1.4);
      expect(rig.gesture.pending.value, 1.0);
      await rig.frame();
      rig.gesture.update(0.6);
      expect(rig.frames.isAsked, isFalse, reason: 'it fits the value sent');
      expect(rig.sent, <Object?>[1.0]);
    });
  });

  group('a gesture sends one call at a time', () {
    test('while a call is unanswered no frame is asked for and none sends, and '
        'its answer asks for the frame that sends the latest value', () async {
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.holdRequests = true;
      await rig.frame();
      expect(rig.sent, <Object?>[1.0]);
      rig.gesture
        ..update(2)
        ..update(3);
      expect(rig.frames.isAsked, isFalse, reason: 'a call is unanswered');
      await rig.frame();
      expect(rig.sent, <Object?>[1.0], reason: 'a frame sends nothing more');
      expect(rig.gesture.answered, 0);
      rig.h.transport.answerHeldRequest();
      await settle();
      expect(rig.gesture.answered, 1);
      expect(rig.sent, <Object?>[1.0], reason: 'the answer sends nothing');
      expect(rig.frames.isAsked, isTrue);
      await rig.frame();
      expect(rig.sent, <Object?>[1.0, 3.0]);
    });
  });

  group('a frame nobody asked for', () {
    test('sends no second call while one is unanswered, no value that was '
        'sent already, and nothing once the gesture has ended', () async {
      final LooseFrames loose = LooseFrames();
      final Rig rig = Rig(pacer: loose)..gesture.update(1);
      rig.h.transport.holdRequests = true;
      loose.callEveryone();
      await settle();
      expect(rig.sent, <Object?>[1.0]);
      rig.gesture.update(2);
      loose.callEveryone();
      await settle();
      expect(rig.sent, <Object?>[1.0], reason: 'a call is unanswered');
      rig.h.transport.holdRequests = false;
      rig.h.transport.answerHeldRequest();
      await settle();
      loose.callEveryone();
      await settle();
      expect(rig.sent, <Object?>[1.0, 2.0]);
      loose.callEveryone();
      await settle();
      expect(rig.sent, <Object?>[1.0, 2.0], reason: 'nothing new to send');
      rig.gesture.update(3);
      await rig.gesture.cancel();
      loose.callEveryone();
      await settle();
      expect(rig.sent, <Object?>[1.0, 2.0], reason: 'the gesture has ended');
    });

    test('sends nothing for a gesture a call was refused for while a value '
        'waited', () async {
      final LooseFrames loose = LooseFrames();
      final Rig rig = Rig(pacer: loose)..gesture.update(1);
      rig.h.transport.holdRequests = true;
      loose.callEveryone();
      await settle();
      rig.gesture.update(2);
      rig.h.transport
        ..failure = const GpuException('d', message: 'm')
        ..answerHeldRequest()
        ..failure = null
        ..holdRequests = false;
      // The refusal is known, and the round that ends the gesture is not read yet.
      await Future<void>.value();
      await Future<void>.value();
      loose.callEveryone();
      await settle();
      expect(rig.gesture.error.value, isA<GpuException>());
      expect(rig.sent, <Object?>[1.0]);
    });

    test('sends nothing for a gesture that was disposed of with a value '
        'waiting', () async {
      final LooseFrames loose = LooseFrames();
      final Rig rig = Rig(pacer: loose);
      rig.gesture
        ..update(1)
        ..dispose();
      loose.callEveryone();
      await settle();
      expect(rig.sent, isEmpty);
    });
  });

  group('what a gesture shows', () {
    test('is nothing before its first value, and each value at once', () {
      final Rig rig = Rig();
      final Calls shown = Calls(rig.gesture.pending);
      expect(rig.gesture.pending.value, isNull);
      rig.gesture.update(1);
      expect(rig.gesture.pending.value, 1.0, reason: 'before any frame');
      rig.gesture.update(2);
      expect(rig.gesture.pending.value, 2.0);
      expect(shown.count, 2);
    });

    test('stays until the gesture has ended and a round has read what it '
        'changed, and is nothing from then on', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      rig.h.transport.holdLines = true;
      bool ended = false;
      final Future<void> end = rig.gesture.end().then((_) => ended = true);
      await settle();
      expect(rig.door.isBurstOpen, isFalse, reason: 'the burst has ended');
      expect(rig.h.transport.held, hasLength(1), reason: 'the round after it');
      expect(rig.gesture.pending.value, 1.0, reason: 'the round is not read');
      expect(ended, isFalse);
      expect(rig.gesture.isLive, isFalse);
      expect(rig.gesture.hasEnded, isFalse);
      rig.h.transport.answerHeld();
      await end;
      expect(rig.gesture.pending.value, isNull);
      expect(rig.gesture.hasEnded, isTrue);
    });

    test('stays, once the gesture has ended, until a round has read the '
        'slices another gesture\'s burst held back', () async {
      final Rig rig = Rig(heavyReadLength: 0);
      Calls(rig.h.document.composition(1).layers);
      await settle();
      final DocumentGesture<double> other = rig.another();
      rig.gesture.update(1);
      await rig.frame();
      final int lines = rig.h.rounds.length;
      bool ended = false;
      final Future<void> end = rig.gesture.end().then((_) => ended = true);
      await settle();
      expect(
        rig.h.rounds.skip(lines).expand((List<String> line) => line),
        isNot(contains(readComposition)),
      );
      expect(rig.gesture.pending.value, 1.0, reason: 'the slice is not read');
      expect(
        (ended, rig.gesture.isLive, rig.door.isBurstOpen),
        (false, false, true),
      );
      await other.end();
      await end;
      expect(rig.h.rounds.last, <String>[readComposition]);
      expect(rig.gesture.pending.value, isNull);
      expect(rig.gesture.hasEnded, isTrue);
    });

    test('is nothing at once when the gesture is disposed of while it waits '
        'for the slices another gesture\'s burst held back', () async {
      final Rig rig = Rig(heavyReadLength: 0);
      Calls(rig.h.document.composition(1).layers);
      await settle();
      final DocumentGesture<double> other = rig.another();
      rig.gesture.update(1);
      await rig.frame();
      final Future<void> end = rig.gesture.end();
      await settle();
      rig.gesture.dispose();
      await end;
      expect(rig.gesture.pending.value, isNull);
      expect(rig.door.isBurstOpen, isTrue, reason: 'the other gesture is open');
      other.dispose();
    });

    test('is what a listener that ends the gesture as it is shown a value was '
        'shown, sent once, with no frame left asked for', () async {
      final Rig rig = Rig();
      Future<void>? end;
      rig.gesture.pending.addListener(() => end ??= rig.gesture.end());
      rig.gesture.update(1);
      expect(rig.frames.isAsked, isFalse);
      await end;
      expect(rig.sent, <Object?>[1.0]);
    });
  });

  group('what a gesture told what the engine holds shows', () {
    test('is what the engine holds once the call that sent the latest value '
        'is answered, and stays while that value is given again', () async {
      final Rig rig = Rig(held: () async => 0.5)..gesture.update(1);
      expect(rig.gesture.pending.value, 1.0, reason: 'nothing is answered');
      await rig.frame();
      expect(rig.gesture.pending.value, 0.5);
      rig.gesture.update(1);
      expect(rig.gesture.pending.value, 0.5, reason: 'the value sent');
      rig.gesture.update(2);
      expect(rig.gesture.pending.value, 2.0, reason: 'a value to send');
      expect(rig.sent, <Object?>[1.0]);
    });

    test('is the value sent while its call is out, never what the engine '
        'held of a call before it', () async {
      final Rig rig = Rig(held: () async => 0.5)..gesture.update(1);
      await rig.frame();
      rig.gesture.update(2);
      rig.h.transport.holdRequests = true;
      await rig.frame();
      rig.gesture.update(2);
      expect(rig.gesture.pending.value, 2.0);
      rig.h.transport.answerHeldRequest();
      await settle();
      expect(rig.gesture.pending.value, 0.5);
    });

    test('is a later value that waits to be sent, not what the engine holds '
        'once the call before it is answered', () async {
      final Rig rig = Rig(held: () async => 0.5)..gesture.update(1);
      rig.h.transport.holdRequests = true;
      await rig.frame();
      rig.gesture.update(3);
      rig.h.transport.answerHeldRequest();
      await settle();
      expect(rig.gesture.pending.value, 3.0);
    });

    test('is what the engine held while a cancel ends the gesture, and the '
        'value it started from once its step is undone', () async {
      final Rig rig = Rig(from: 0, held: () async => 0.5)..gesture.update(1);
      await rig.frame();
      rig.gesture.update(2);
      final List<double?> shown = <double?>[];
      rig.gesture.pending.addListener(
        () => shown.add(rig.gesture.pending.value),
      );
      rig.stepOnTop('sGesture');
      expect(await rig.gesture.cancel(), isTrue);
      expect(shown, <double?>[0.5, 0.0, null]);
    });

    test('is nothing once the gesture is disposed of, whatever is answered '
        'after, and is not read again', () async {
      int reads = 0;
      final Rig rig = Rig(
        held: () async {
          reads++;
          return 0.5;
        },
      )..gesture.update(1);
      rig.h.transport.holdRequests = true;
      await rig.frame();
      expect(reads, 1, reason: 'read before the first call');
      rig.gesture.dispose();
      rig.h.transport.answerHeldRequest();
      await settle();
      expect(rig.gesture.answered, 1);
      expect(rig.gesture.pending.value, isNull);
      expect(reads, 1);
    });
  });

  group('a gesture is one burst of its document', () {
    test('which is open from its making and ended by its end, and no round '
        'reads a slice over the budget until then', () async {
      final Rig rig = Rig(heavyReadLength: 0);
      final Harness h = rig.h;
      Calls(h.document.composition(1).layers);
      await settle();
      expect(rig.door.isBurstOpen, isTrue);
      rig.gesture.update(1);
      await rig.frame();
      expect(await h.document.refresh(), RefreshOutcome.leftForBurst);
      expect(
        h.rounds.skip(1).expand((List<String> round) => round),
        isNot(contains(readComposition)),
        reason: 'no round of the burst reads the composition',
      );
      await rig.gesture.end();
      expect(rig.door.isBurstOpen, isFalse);
      expect(h.rounds.last, <String>[readComposition]);
      expect(await h.document.refresh(), RefreshOutcome.readEverything);
      h.expectAllAnswered();
    });

    for (final (String how, Future<void> Function(Rig rig) end)
        in <(String, Future<void> Function(Rig rig))>[
          ('its end', (Rig rig) => rig.gesture.end()),
          ('its cancel', (Rig rig) => rig.gesture.cancel()),
          ('its dispose', (Rig rig) async => rig.gesture.dispose()),
          for (final DocumentEnd ended in documentEnds) (ended.how, ended.end),
        ]) {
      test('$how ends the burst and leaves no frame asked for, with a value '
          'waiting or with none', () async {
        for (final bool waiting in <bool>[true, false]) {
          final Rig rig = Rig()..gesture.update(1);
          if (!waiting) {
            await rig.frame();
          }
          expect(rig.door.isBurstOpen, isTrue);
          expect(rig.frames.isAsked, waiting);
          await end(rig);
          await settle();
          expect(rig.door.isBurstOpen, isFalse, reason: 'waiting: $waiting');
          expect(rig.frames.isAsked, isFalse, reason: 'waiting: $waiting');
          expect(rig.gesture.hasEnded, isTrue);
          expect(rig.gesture.pending.value, isNull);
          rig.gesture.update(9);
          expect(rig.frames.isAsked, isFalse, reason: 'a late value');
          expect(rig.gesture.pending.value, isNull);
          await rig.release();
        }
      });
    }

    test('a gesture made over a document that was disposed of is born '
        'ended', () async {
      final Harness h = Harness();
      await h.document.dispose();
      final ManualFrames frames = ManualFrames();
      final DocumentGesture<double> gesture = DocumentGesture<double>(
        h.document,
        frames: frames,
        send: (double value) async {
          await h.document.engine.exec(command);
          return null;
        },
      )..update(1);
      expect(gesture.hasEnded, isTrue);
      expect(frames.isAsked, isFalse);
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      await gesture.end();
      expect(h.transport.requests, isEmpty);
    });
  });

  group('a document that ends while a gesture of it is open', () {
    for (final DocumentEnd ended in documentEnds) {
      test('by ${ended.how} says so once, ends the gesture and its burst, and '
          'a cancel after it undoes nothing and does not hang', () async {
        final Rig rig = Rig()..gesture.update(1);
        await rig.frame();
        rig.gesture.update(2);
        rig.stepOnTop('sGesture');
        final Calls told = Calls(DocumentLife.hasEnded(rig.h.document));
        await ended.end(rig);
        await settle();
        expect(told.count, 1);
        expect(DocumentLife.hasEnded(rig.h.document).value, isTrue);
        expect(rig.gesture.hasEnded, isTrue);
        expect(rig.gesture.pending.value, isNull);
        expect(rig.door.isBurstOpen, isFalse);
        expect(rig.frames.isAsked, isFalse);
        await rig.release();
        await rig.h.document.dispose();
        await rig.h.document.engine.shutDown().then<void>(
          (_) {},
          onError: (Object _) {},
        );
        expect(told.count, 1, reason: 'a second end tells nobody');
        final List<String> before = rig.commands;
        expect(
          await rig.gesture.cancel().timeout(const Duration(seconds: 5)),
          isFalse,
        );
        expect(
          rig.commands,
          before,
          reason: 'a cancel after it undoes nothing',
        );
        expect(rig.sent, <Object?>[
          1.0,
        ], reason: 'the waiting value is dropped');
      });

      test('by ${ended.how} while a call of the gesture is unanswered ends the '
          'gesture at once: the call\'s answer is counted, but a refusal of it '
          'is no error of the gesture, and nothing more is sent, no frame is '
          'asked for, nothing is read and nothing is undone', () async {
        final Rig rig = Rig()..gesture.update(1);
        rig.h.transport.holdRequests = true;
        await rig.frame();
        expect(rig.sent, <Object?>[1.0], reason: 'the call in flight');
        rig.gesture.update(2);
        rig.stepOnTop('sGesture');
        final Calls told = Calls(DocumentLife.hasEnded(rig.h.document));
        await ended.end(rig);
        await settle();
        expect(told.count, 1);
        expect(rig.gesture.hasEnded, isTrue, reason: 'before the answer');
        expect(rig.gesture.pending.value, isNull);
        expect(rig.door.isBurstOpen, isFalse);
        expect(
          await rig.gesture.cancel().timeout(const Duration(seconds: 5)),
          isFalse,
        );
        final int lines = rig.h.transport.lines.length;
        rig.h.transport
          ..holdRequests = false
          ..answerHeldRequest();
        await rig.release();
        expect(rig.frames.isAsked, isFalse, reason: 'the value that waited');
        await rig.frame();
        expect(rig.commands, <String>[
          command,
        ], reason: 'nothing more is sent, and nothing is undone');
        expect(rig.h.transport.lines, hasLength(lines), reason: 'no read');
        expect(told.count, 1);
        expect(rig.gesture.hasEnded, isTrue);
        // An engine that has ended refuses the call, and a gesture that has ended keeps no failure.
        expect(rig.gesture.answered, ended.engineEnded ? 0 : 1);
        expect(rig.gesture.error.value, isNull);
      });

      test('by ${ended.how} leaves what the gesture sent read once its call '
          'is answered, with nothing read for it', () async {
        final Rig rig = Rig()..gesture.update(1);
        rig.h.transport.holdRequests = true;
        await rig.frame();
        await ended.end(rig);
        await settle();
        bool read = false;
        unawaited(rig.gesture.callsRead.then((_) => read = true));
        await settle();
        expect(read, isFalse, reason: 'its call is out');
        final int lines = rig.h.transport.lines.length;
        rig.h.transport
          ..holdRequests = false
          ..answerHeldRequest();
        await rig.release();
        expect(read, isTrue);
        expect(rig.h.transport.lines, hasLength(lines), reason: 'no read');
      });

      test('by ${ended.how} leaves the history to be read alone: answered '
          'while the engine runs, refused with its typed error once it has '
          'ended', () async {
        final Rig rig = Rig()..gesture.update(1);
        await ended.end(rig);
        await settle();
        final Future<HistoryAnswer> read = DocumentLife.history(rig.h.document);
        if (ended.engineEnded) {
          await expectLater(read, throwsA(isA<InternalErrorException>()));
        } else {
          expect((await read).states, isPositive);
        }
        await rig.release();
      });
    }
  });

  group('how a gesture ends', () {
    test('its end sends the value that waits without a frame, and completes '
        'once', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      rig.gesture.update(2);
      final Future<void> first = rig.gesture.end();
      final Future<void> second = rig.gesture.end();
      await first;
      await second;
      expect(rig.sent, <Object?>[1.0, 2.0], reason: 'no frame was begun');
      expect(rig.gesture.answered, 2);
    });

    test('its end answers the last thing a call was answered with, and a '
        'later call that answered nothing says nothing', () async {
      final Rig rig = Rig();
      final DocumentGesture<double> warned = DocumentGesture<double>(
        rig.h.document,
        frames: rig.frames,
        send: (double value) async => 'the engine warned of it',
      )..update(1);
      await rig.frame();
      await settle();
      expect(
        await warned.end(),
        'the engine warned of it',
        reason: 'the end says what the answer said',
      );
      final List<String?> said = <String?>['the engine warned of it', null];
      final DocumentGesture<double> cleared = DocumentGesture<double>(
        rig.h.document,
        frames: rig.frames,
        send: (double value) async => said.removeAt(0),
      )..update(1);
      await rig.frame();
      await settle();
      cleared.update(2);
      await rig.frame();
      await settle();
      expect(
        await cleared.end(),
        isNull,
        reason: 'the last call was answered with nothing to say',
      );
    });

    test('its end after a cancel answers nothing: the cancel took back the '
        'edit the last answer stood for', () async {
      final Rig rig = Rig();
      final DocumentGesture<double> warned = DocumentGesture<double>(
        rig.h.document,
        frames: rig.frames,
        send: (double value) async {
          await rig.h.document.engine.exec(
            command,
            params: <String, Object?>{valueKey: value},
          );
          return 'the engine warned of it';
        },
      )..update(1);
      await rig.frame();
      await settle();
      rig.stepOnTop('sGesture');
      expect(
        await warned.cancel(),
        isTrue,
        reason: 'the step it takes back is the gesture\'s own',
      );
      expect(
        await warned.end(),
        isNull,
        reason: 'the edit the warning was said of is no more',
      );
    });

    test('its end after a dispose answers nothing: the dispose gave up the '
        'edit the last answer stood for', () async {
      final Rig rig = Rig();
      final DocumentGesture<double> warned = DocumentGesture<double>(
        rig.h.document,
        frames: rig.frames,
        send: (double value) async => 'the engine warned of it',
      )..update(1);
      await rig.frame();
      await settle();
      warned.dispose();
      expect(
        await warned.end(),
        isNull,
        reason: 'a gesture that gave its edit up has nothing to say for it',
      );
    });

    test('its end answers nothing when only a call answered after its '
        'dispose had something to say', () async {
      final Completer<String> answer = Completer<String>();
      final Rig rig = Rig();
      final DocumentGesture<double> warned = DocumentGesture<double>(
        rig.h.document,
        frames: rig.frames,
        send: (double value) => answer.future,
      )..update(1);
      await rig.frame();
      await settle();
      warned.dispose();
      expect(await warned.end(), isNull, reason: 'the call is still out');
      answer.complete('the engine warned of it');
      await settle();
      expect(
        await warned.end(),
        isNull,
        reason: 'what a disposed gesture learns is no one\'s to say at an end',
      );
    });

    test('its end lets the call in flight be answered before it sends the '
        'last value', () async {
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.holdRequests = true;
      await rig.frame();
      rig.gesture.update(2);
      final Future<void> end = rig.gesture.end();
      await settle();
      expect(rig.sent, <Object?>[1.0], reason: 'one call at a time');
      expect(rig.door.isBurstOpen, isTrue, reason: 'the gesture is not over');
      rig.h.transport.holdRequests = false;
      rig.h.transport.answerHeldRequest();
      await end;
      expect(rig.sent, <Object?>[1.0, 2.0]);
    });

    test('its cancel drops the value that waits, and shows the value last '
        'sent while it ends', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      rig.gesture.update(2);
      rig.h.transport.holdLines = true;
      final Future<void> cancel = rig.gesture.cancel();
      await settle();
      expect(rig.gesture.pending.value, 1.0);
      while (rig.h.transport.held.isNotEmpty) {
        rig.h.transport.answerHeld();
        await settle();
      }
      await cancel;
      expect(rig.sent, <Object?>[1.0]);
      expect(rig.gesture.answered, 1);
      expect(rig.gesture.pending.value, isNull);
    });

    test('its dispose sends nothing more and waits for nothing', () async {
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.holdRequests = true;
      await rig.frame();
      rig.gesture
        ..update(2)
        ..dispose();
      expect(rig.gesture.hasEnded, isTrue, reason: 'at once');
      rig.h.expectRunning();
      expect(rig.gesture.pending.value, isNull);
      rig.h.transport.holdRequests = false;
      rig.h.transport.answerHeldRequest();
      await settle();
      expect(rig.sent, <Object?>[1.0]);
      await rig.gesture.end();
      await rig.gesture.cancel();
    });

    test('what it sent is answered once its calls are, after a dispose too, '
        'and at once when it sent nothing', () async {
      final Rig rig = Rig();
      bool answered = false;
      await rig.gesture.callsAnswered;
      rig.gesture.update(1);
      rig.h.transport.holdRequests = true;
      await rig.frame();
      rig.gesture
        ..update(2)
        ..dispose();
      unawaited(rig.gesture.callsAnswered.then((_) => answered = true));
      await settle();
      expect(answered, isFalse, reason: 'its call is out');
      rig.h.transport.holdRequests = false;
      rig.h.transport.answerHeldRequest();
      await settle();
      expect(answered, isTrue);
      expect(rig.sent, <Object?>[1.0], reason: 'nothing more was sent');
    });

    test('what it sent is answered once a cancel\'s undo is, and once a call '
        'the engine refuses is', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      rig.stepOnTop('sGesture');
      rig.h.transport.holdRequests = true;
      final Future<bool> cancel = rig.gesture.cancel();
      await settle();
      expect(rig.commands, <String>[command, EngineCommandIds.editUndo]);
      rig.gesture.dispose();
      bool answered = false;
      unawaited(rig.gesture.callsAnswered.then((_) => answered = true));
      await settle();
      expect(answered, isFalse, reason: 'the undo is out');
      rig.h.transport
        ..holdRequests = false
        ..failure = const CommandFailedException(
          EngineCommandIds.editUndo,
          'nothing to undo',
          message: 'nothing to undo',
        )
        ..answerHeldRequest();
      await settle();
      expect(answered, isTrue, reason: 'a refusal is an answer');
      expect(await cancel, isFalse, reason: 'the dispose cut it short');
    });

    test('a gesture that is disposed of while it ends does not wait for the '
        'round', () async {
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.holdLines = true;
      final Future<void> end = rig.gesture.end();
      await settle();
      expect(rig.gesture.hasEnded, isFalse);
      rig.gesture.dispose();
      await end;
      expect(rig.gesture.hasEnded, isTrue);
    });

    test('what it sent is read once its calls are answered and a round asked '
        'for after them has read what they did, after a dispose too', () async {
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.holdRequests = true;
      await rig.frame();
      rig.gesture
        ..update(2)
        ..dispose();
      bool read = false;
      unawaited(rig.gesture.callsRead.then((_) => read = true));
      await settle();
      expect(read, isFalse, reason: 'its call is out');
      final int lines = rig.h.transport.lines.length;
      rig.h.transport
        ..holdLines = true
        ..holdRequests = false
        ..answerHeldRequest();
      await settle();
      expect(
        rig.h.transport.lines.length,
        greaterThan(lines),
        reason: 'a round after the answer is on its way',
      );
      expect(read, isFalse, reason: 'the round after the answer is not read');
      rig.h.transport.holdLines = false;
      while (rig.h.transport.held.isNotEmpty) {
        rig.h.transport.answerHeld();
        await settle();
      }
      expect(read, isTrue);
      expect(rig.sent, <Object?>[1.0], reason: 'nothing more was sent');
    });

    test('what it sent is read once the slices another gesture\'s burst held '
        'back are, after a dispose too', () async {
      final Rig rig = Rig(heavyReadLength: 0);
      Calls(rig.h.document.composition(1).layers);
      await settle();
      final DocumentGesture<double> other = rig.another();
      rig.gesture.update(1);
      await rig.frame();
      final int lines = rig.h.rounds.length;
      rig.gesture.dispose();
      bool read = false;
      unawaited(rig.gesture.callsRead.then((_) => read = true));
      await settle();
      expect(
        rig.h.rounds.skip(lines).expand((List<String> line) => line),
        isNot(contains(readComposition)),
      );
      expect(read, isFalse, reason: 'the slice is not read');
      await other.end();
      await settle();
      expect(rig.h.rounds.last, <String>[readComposition]);
      expect(read, isTrue);
    });

    test('what a gesture that is live sent is read only once it has '
        'ended', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      bool read = false;
      unawaited(rig.gesture.callsRead.then((_) => read = true));
      await settle();
      expect(read, isFalse, reason: 'the gesture is live');
      await rig.gesture.end();
      await settle();
      expect(read, isTrue);
    });

    test('what it sent is read once: by its end, or by the first ask after a '
        'dispose, however often it is asked', () async {
      final Rig ended = Rig()..gesture.update(1);
      await ended.gesture.end();
      final int endedLines = ended.h.transport.lines.length;
      await ended.gesture.callsRead;
      await ended.gesture.callsRead;
      await settle();
      expect(
        ended.h.transport.lines,
        hasLength(endedLines),
        reason: 'the end read it',
      );
      final Rig disposed = Rig()..gesture.update(1);
      await disposed.frame();
      disposed.gesture.dispose();
      await settle();
      final int disposedLines = disposed.h.transport.lines.length;
      await disposed.gesture.callsRead;
      await disposed.gesture.callsRead;
      await settle();
      expect(
        disposed.h.transport.lines,
        hasLength(disposedLines + 1),
        reason: 'the first ask asked for one round',
      );
    });
  });

  group('a cancel takes the gesture back to where the document was when it '
      'began', () {
    test('of a gesture that sent nothing reads nothing and undoes '
        'nothing', () async {
      final Rig rig = Rig()..gesture.update(1);
      expect(await rig.gesture.cancel(), isTrue);
      expect(rig.h.transport.requests, isEmpty);
      expect(historyReadsAlone(rig), 0);
      expect(rig.door.isBurstOpen, isFalse);
    });

    test('of a gesture whose calls left the history where it stood undoes '
        'nothing', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      expect(historyReadsAlone(rig), 1, reason: 'before the first call');
      expect(await rig.gesture.cancel(), isTrue);
      expect(rig.commands, <String>[command]);
      expect(historyReadsAlone(rig), 2);
    });

    test('of a gesture whose step stands on the state it began from undoes '
        'that step, once, naming it as the state the undo expects', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      rig.gesture.update(2);
      await rig.frame();
      rig.stepOnTop('sGesture');
      final Future<bool> first = rig.gesture.cancel();
      final Future<bool> second = rig.gesture.cancel();
      expect((await first, await second), (true, true));
      expect(rig.commands, <String>[
        command,
        command,
        EngineCommandIds.editUndo,
      ]);
      expect(commandParams(rig.h.transport).last, <String, Object?>{
        EditUndoKeys.expect: 'sGesture',
      });
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.door.isBurstOpen, isFalse);
      expect(rig.gesture.pending.value, isNull);
    });

    test('of a gesture whose call is unanswered lets the call be answered, '
        'and then undoes its step', () async {
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.holdRequests = true;
      await rig.frame();
      rig.gesture.update(2);
      bool? restored;
      final Future<void> cancelled = rig.gesture.cancel().then(
        (bool answer) => restored = answer,
      );
      await settle();
      expect(restored, isNull);
      expect(rig.commands, <String>[command], reason: 'one call at a time');
      expect(historyReadsAlone(rig), 1);
      rig.stepOnTop('sGesture');
      rig.h.transport.holdRequests = false;
      rig.h.transport.answerHeldRequest();
      await cancelled;
      expect(restored, isTrue);
      expect(rig.commands, <String>[command, EngineCommandIds.editUndo]);
      expect(rig.sent.first, 1.0, reason: 'the value waiting was dropped');
    });

    test('of a gesture whose calls made no step takes back the one step '
        'another call made on the state it began from: the history says where '
        'a step stands, and not whose it is', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      await rig.h.document.engine.exec('another.command');
      rig.stepOnTop('sAnother');
      expect(await rig.gesture.cancel(), isTrue);
      expect(rig.commands, <String>[
        command,
        'another.command',
        EngineCommandIds.editUndo,
      ]);
      expect(commandParams(rig.h.transport).last, <String, Object?>{
        EditUndoKeys.expect: 'sAnother',
      });
      expect(rig.door.isBurstOpen, isFalse);
    });

    test('of a gesture whose history stands at the state it began at undoes '
        'nothing and says the document is as it was, whatever call was made '
        'through the document beside it', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      await rig.h.document.engine.exec('another.command');
      expect(await rig.gesture.cancel(), isTrue);
      expect(historyReadsAlone(rig), 2);
      expect(rig.commands, <String>[command, 'another.command']);
      expect(rig.door.isBurstOpen, isFalse);
    });

    test('of a gesture whose step another stands on keeps it', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      rig.h.engine.history(
        withStepOnTop(
          withStepOnTop(recorded(harnessHistory), id: 'sGesture'),
          id: 'sAnother',
        ),
      );
      expect(await rig.gesture.cancel(), isFalse);
      expect(rig.commands, <String>[command]);
    });

    test('shows the value last sent while it ends, and the value the gesture '
        'started from once its step is undone', () async {
      final Rig rig = Rig(from: 0)..gesture.update(1);
      await rig.frame();
      rig.gesture.update(2);
      final List<double?> shown = <double?>[];
      rig.gesture.pending.addListener(
        () => shown.add(rig.gesture.pending.value),
      );
      rig.stepOnTop('sGesture');
      expect(await rig.gesture.cancel(), isTrue);
      expect(shown, <double?>[1.0, 0.0, null]);
    });

    for (final (String how, Future<void> Function(Rig rig) stop)
        in <(String, Future<void> Function(Rig rig))>[
          ('the gesture\'s dispose', (Rig rig) async => rig.gesture.dispose()),
          for (final DocumentEnd ended in documentEnds) (ended.how, ended.end),
        ]) {
      test('that $how cuts short sends no undo', () async {
        final Rig rig = Rig()..gesture.update(1);
        await rig.frame();
        rig.stepOnTop('sGesture');
        rig.h.transport.holdLines = true;
        final Future<bool> cancelled = rig.gesture.cancel();
        await settle();
        expect(historyReadsAlone(rig), 2, reason: 'the cancel reads');
        await stop(rig);
        expect(await cancelled, isFalse);
        while (rig.h.transport.held.isNotEmpty) {
          rig.h.transport.answerHeld();
          await settle();
        }
        expect(rig.commands, <String>[command]);
        expect(rig.door.isBurstOpen, isFalse);
        await rig.release();
      });
    }

    test(
      'of a gesture that has ended another way takes nothing back',
      () async {
        final Rig rig = Rig()..gesture.update(1);
        await rig.frame();
        rig.stepOnTop('sGesture');
        await rig.gesture.end();
        expect(await rig.gesture.cancel(), isFalse);
        final Rig disposed = Rig()..gesture.update(1);
        await disposed.frame();
        disposed.gesture.dispose();
        expect(await disposed.gesture.cancel(), isFalse);
        expect(
          <String>[...rig.commands, ...disposed.commands],
          <String>[command, command],
        );
      },
    );

    test('of a gesture cancelled while it reads the history before its first '
        'call sends nothing, and undoes nothing', () async {
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.holdLines = true;
      rig.frames.frame();
      await settle();
      expect(historyReadsAlone(rig), 1);
      final Future<bool> cancelled = rig.gesture.cancel();
      while (rig.h.transport.held.isNotEmpty) {
        rig.h.transport.answerHeld();
        await settle();
      }
      expect(await cancelled, isTrue);
      expect(rig.h.transport.requests, isEmpty);
      expect(historyReadsAlone(rig), 1);
    });

    test('of a gesture another call was made beside while the history was '
        'read before its first call keeps its step, which stands on that '
        'call\'s', () async {
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.holdLines = true;
      rig.frames.frame();
      await settle();
      expect(historyReadsAlone(rig), 1);
      // The other call is handed on after the read, so the engine makes its step on the state the
      // gesture began from, and the gesture's own on top of that one.
      await rig.h.document.engine.exec('another.command');
      while (rig.h.transport.held.isNotEmpty) {
        rig.h.transport.answerHeld();
        await settle();
      }
      rig.h.transport.holdLines = false;
      rig.h.engine.history(
        withStepOnTop(
          withStepOnTop(recorded(harnessHistory), id: 'sAnother'),
          id: 'sGesture',
        ),
      );
      expect(await rig.gesture.cancel(), isFalse);
      expect(rig.commands, <String>['another.command', command]);
    });

    test('whose read of the history is refused throws what it was refused '
        'with, undoes nothing, and has ended the gesture', () async {
      const NotFoundException refusal = NotFoundException(
        'no history',
        message: 'no history',
      );
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      rig.stepOnTop('sGesture');
      rig.h.transport.failure = refusal;
      await expectLater(rig.gesture.cancel(), throwsA(same(refusal)));
      rig.h.transport.failure = null;
      expect(rig.gesture.error.value, same(refusal));
      await expectLater(rig.gesture.cancel(), throwsA(same(refusal)));
      expect(rig.commands, <String>[command], reason: 'no undo');
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.door.isBurstOpen, isFalse);
      expect(rig.gesture.pending.value, isNull);
    });

    test('whose undo is refused throws what it was refused with, and has '
        'ended the gesture', () async {
      const NotFoundException refusal = NotFoundException(
        'nothing to undo',
        message: 'nothing to undo',
      );
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      rig.stepOnTop('sGesture');
      rig.h.transport.answerRequest = (String method, Map<String, Object?> _) {
        throw refusal;
      };
      await expectLater(rig.gesture.cancel(), throwsA(same(refusal)));
      expect(rig.commands, <String>[command, EngineCommandIds.editUndo]);
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.door.isBurstOpen, isFalse);
    });
  });

  group('a call the engine refuses', () {
    const NotFoundException refusal = NotFoundException(
      'no layer 9',
      message: 'no layer 9',
    );

    test('ends the gesture, which holds the typed error and throws it from '
        'its end and from its cancel', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      final Calls told = Calls(rig.gesture.error);
      rig.gesture.update(2);
      rig.h.transport.failure = refusal;
      await rig.frame();
      rig.h.transport.failure = null;
      expect(rig.gesture.error.value, same(refusal));
      expect(told.count, 1);
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.gesture.answered, 1);
      expect(rig.door.isBurstOpen, isFalse);
      expect(rig.gesture.pending.value, isNull);
      rig.gesture.update(3);
      expect(rig.frames.isAsked, isFalse);
      await expectLater(rig.gesture.end(), throwsA(same(refusal)));
      await expectLater(rig.gesture.cancel(), throwsA(same(refusal)));
      expect(rig.sent, <Object?>[1.0, 2.0], reason: 'nothing after it');
      expect(
        historyReadsAlone(rig),
        1,
        reason: 'a gesture a call was refused for is not taken back',
      );
    });

    test('for the last value, as the gesture ends, is thrown from its '
        'end', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      rig.gesture.update(2);
      rig.h.transport.failure = refusal;
      await expectLater(rig.gesture.end(), throwsA(same(refusal)));
      expect(rig.sent, <Object?>[1.0, 2.0]);
      expect(rig.door.isBurstOpen, isFalse);
      expect(rig.gesture.hasEnded, isTrue);
    });

    test('the read of the history before the first call ends the gesture '
        'with what it is refused with, and nothing is sent', () async {
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.failure = refusal;
      await rig.frame();
      rig.h.transport.failure = null;
      expect(rig.gesture.error.value, same(refusal));
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.h.transport.requests, isEmpty);
      await expectLater(rig.gesture.cancel(), throwsA(same(refusal)));
    });

    test('with anything that is no CraftException is typed, in words that '
        'name what it was', () async {
      final Harness h = Harness();
      final ManualFrames frames = ManualFrames();
      final DocumentGesture<double> gesture = DocumentGesture<double>(
        h.document,
        frames: frames,
        send: (double value) => throw StateError('no such thing'),
      )..update(1);
      frames.frame();
      await settle();
      expect(
        gesture.error.value,
        internalError(
          'a gesture\'s call failed with StateError, which is no '
          'CraftException: Bad state: no such thing',
        ),
      );
      expect(gesture.hasEnded, isTrue);
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      expect(frames.isAsked, isFalse);
    });
  });

  group('a failure that lands after the gesture was disposed of', () {
    const NotFoundException refusal = NotFoundException(
      'no layer 9',
      message: 'no layer 9',
    );

    test('is not kept when it refuses the read of the history before the '
        'first call', () async {
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.holdLines = true;
      rig.frames.frame();
      await settle();
      expect(historyReadsAlone(rig), 1, reason: 'the read is out');
      final Calls told = Calls(rig.gesture.error);
      rig.gesture.dispose();
      rig.h.transport.failure = refusal;
      while (rig.h.transport.held.isNotEmpty) {
        rig.h.transport.answerHeld();
        await settle();
      }
      rig.h.transport.failure = null;
      expect(rig.gesture.error.value, isNull);
      expect(told.count, 0);
      expect(await rig.gesture.end(), isNull);
      expect(rig.h.transport.requests, isEmpty, reason: 'no call was sent');
    });

    test('is not kept when the engine refuses the call that was out', () async {
      final Completer<String?> answer = Completer<String?>();
      final Rig rig = Rig();
      final DocumentGesture<double> gesture = DocumentGesture<double>(
        rig.h.document,
        frames: rig.frames,
        send: (double value) => answer.future,
      )..update(1);
      await rig.frame();
      final Calls told = Calls(gesture.error);
      gesture.dispose();
      answer.completeError(refusal);
      await settle();
      expect(gesture.error.value, isNull);
      expect(told.count, 0);
      expect(await gesture.end(), isNull);
    });

    test('is kept when the gesture was not disposed of, and its end throws '
        'it', () async {
      final Completer<String?> answer = Completer<String?>();
      final Rig rig = Rig();
      final DocumentGesture<double> gesture = DocumentGesture<double>(
        rig.h.document,
        frames: rig.frames,
        send: (double value) => answer.future,
      )..update(1);
      await rig.frame();
      answer.completeError(refusal);
      await settle();
      expect(gesture.error.value, same(refusal));
      await expectLater(gesture.end(), throwsA(same(refusal)));
    });
  });

  group('a controller of an app\'s own', () {
    test('makes its gestures through its override of beginGesture, written as '
        'the class declares it, and they end with it', () async {
      final ManualFrames frames = ManualFrames();
      final AppController controller = AppController(
        Harness().document,
        frames: frames,
      );
      final DocumentGesture<double> drag = controller.drag()..update(1);
      expect(frames.isAsked, isTrue);
      controller.dispose();
      expect(drag.hasEnded, isTrue);
      expect(frames.isAsked, isFalse);
      expect(controller.drag().hasEnded, isTrue, reason: 'born ended');
      expect(controller.begun, 2);
    });
  });

  group('the key of a gesture\'s undo step', () {
    test('is text no other gesture of the run has', () {
      final List<String> keys = <String>[
        for (int made = 0; made < 50; made++) DocumentGesture.undoStepKey(),
      ];
      expect(keys.toSet(), hasLength(50));
      final RegExp shape = RegExp(r'^effects_dart\.[0-9a-f]+\.\d+$');
      expect(keys.every(shape.hasMatch), isTrue, reason: '$keys');
      expect(
        keys.map((String key) => key.split('.')[1]).toSet(),
        hasLength(1),
        reason: 'one number drawn for the run',
      );
    });
  });

  group('the scheduler\'s frames, which an app\'s gestures are paced by', () {
    testWidgets('send one call for the values of one frame, and leave no '
        'callback and no frame scheduled when the gesture is over', (
      WidgetTester tester,
    ) async {
      final SchedulerBinding binding = tester.binding;
      await tester.runAsync(() async {
        final Rig rig = Rig(pacer: FramePacer.scheduler);
        expect(binding.transientCallbackCount, 0);
        rig.gesture
          ..update(1)
          ..update(2);
        expect(binding.transientCallbackCount, 1);
        expect(binding.hasScheduledFrame, isTrue);
        await tester.pump();
        await settle();
        expect(rig.sent, <Object?>[2.0]);
        expect(binding.transientCallbackCount, 0);
        expect(binding.hasScheduledFrame, isFalse);
        rig.gesture.update(3);
        expect(binding.transientCallbackCount, 1);
        await rig.gesture.cancel();
        expect(binding.transientCallbackCount, 0, reason: 'taken back');
        await tester.pump();
        await settle();
        expect(rig.sent, <Object?>[2.0]);
        expect(binding.hasScheduledFrame, isFalse);
      });
    });
  });
}
