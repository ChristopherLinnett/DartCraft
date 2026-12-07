// A gesture over a document: at most one call a frame and one at a time, inside one burst; what
// it shows meanwhile; and that it ends its burst and asks for no more frames however it ends.

import 'dart:async';
import 'dart:convert';
import 'dart:math' show max, min;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_door.dart';
import 'package:effects_dart/src/state/document_life.dart';
import 'package:effects_dart/src/state/reply_parsers.dart' show HistoryAnswer;
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/engine_life.dart';
import '../support/expectations.dart';
import '../support/manual_frames.dart';
import '../support/recorded_engine.dart';
import '../support/recording_transport.dart';
import '../support/reply_changes.dart';

/// The command a test's gesture sends each value with.
const String command = 'a.command';

/// The one call a test's gesture makes of [value]: [command] with the value, through
/// [document]'s engine, handed on before anything is awaited, and answered with nothing to say.
Future<String?> sendCommand(EffectsDocument document, double value) async {
  await document.engine.exec(
    command,
    params: <String, Object?>{'value': value},
  );
  return null;
}

/// What a gesture is refused with when its send callback hands nothing on before its first
/// await, in its own words.
final Matcher brokenSend = refusedArgument(
  'a send callback hands its one command to the document\'s engine before its first await: '
  'this call had handed none on by then',
);

/// What a gesture ends with when a change was made in its document beside it, in its own words.
final Matcher changeBeside = refusedArgument(
  'another change was made in the document beside the gesture: it sent nothing more',
);

/// A gesture over a stand-in document, with frames a test begins by hand.
final class Rig {
  /// A rig whose gesture starts from [from], weighs its values with [fit], is given [ready] and
  /// sends each value with [send], or with [sendCommand] when none is given.
  Rig({
    double? from,
    double Function(double value)? fit,
    Future<void> Function()? ready,
    int? heavyReadLength,
    FramePacer? pacer,
    Future<String?> Function(Rig rig, double value)? send,
  }) : h = Harness(heavyReadLength: heavyReadLength) {
    gesture = DocumentGesture<double>(
      h.document,
      frames: pacer ?? frames,
      from: from,
      fit: fit,
      ready: ready,
      send: send == null
          ? (double value) => sendCommand(h.document, value)
          : (double value) => send(this, value),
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

  /// The values the engine was sent, in order.
  List<Object?> get sent => <Object?>[
    for (final Map<String, Object?> params in commandParams(h.transport))
      params['value'],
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

    test('a value given back to the one last sent while a call waits to be '
        'handed on is not sent, and that call is not made', () async {
      final Rig rig = Rig(from: 0)..gesture.update(1);
      rig.h.transport.holdLines = true;
      await rig.frame();
      expect(historyReadsAlone(rig), 1, reason: 'the call waits for it');
      rig.gesture.update(0);
      rig.h.transport.holdLines = false;
      await rig.h.transport.answerAllHeld();
      expect(rig.frames.isAsked, isFalse);
      await rig.gesture.end();
      expect(rig.h.transport.requests, isEmpty);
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

    test('a fit is given the value the gesture was given, never one it made, '
        'so an answer sends nothing new', () async {
      final Rig rig = Rig(fit: (double value) => value * 2)..gesture.update(1);
      await rig.frame();
      expect(rig.sent, <Object?>[2.0]);
      expect(rig.gesture.pending.value, 2.0, reason: 'the 1 given, doubled');
      expect(rig.frames.isAsked, isFalse, reason: 'nothing waits to be sent');
      await rig.gesture.end();
      expect(rig.sent, <Object?>[2.0]);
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
      final DocumentGesture<double> other = DocumentGesture<double>(
        rig.h.document,
        frames: rig.frames,
        send: (double value) async {
          await rig.h.document.engine.exec(command);
          return null;
        },
      );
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
      final DocumentGesture<double> other = DocumentGesture<double>(
        rig.h.document,
        frames: rig.frames,
        send: (double value) async {
          await rig.h.document.engine.exec(command);
          return null;
        },
      );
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

    test('is weighed again as a call is answered, and a value a listener gives '
        'as it is told so is sent', () async {
      // What the fit weighs from moves with each answer, as a trim's stops move with the
      // frames the engine has taken: no value below the one last answered.
      double floor = 0;
      final Rig rig = Rig(
        fit: (double value) => max(value, floor),
        send: (Rig rig, double value) async {
          await sendCommand(rig.h.document, value);
          floor = value;
          return null;
        },
      )..gesture.update(1);
      rig.h.transport.holdRequests = true;
      await rig.frame();
      expect(rig.sent, <Object?>[1.0]);
      rig.gesture.update(0.5);
      expect(rig.gesture.pending.value, 0.5, reason: 'nothing answered yet');
      bool given = false;
      rig.gesture.pending.addListener(() {
        if (!given && rig.gesture.pending.value == 1.0) {
          given = true;
          rig.gesture.update(3);
        }
      });
      rig.h.transport.holdRequests = false;
      rig.h.transport.answerHeldRequest();
      await settle();
      expect(given, isTrue, reason: 'the 0.5 was weighed up to the answer');
      expect(rig.gesture.pending.value, 3.0);
      expect(rig.frames.isAsked, isTrue, reason: 'the 3 waits to be sent');
      await rig.gesture.end();
      expect(rig.sent, <Object?>[1.0, 3.0]);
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
        'ended, and calls no ready', () async {
      final Harness h = Harness();
      await h.document.dispose();
      final ManualFrames frames = ManualFrames();
      int readies = 0;
      final DocumentGesture<double> gesture = DocumentGesture<double>(
        h.document,
        frames: frames,
        send: (double value) async {
          await h.document.engine.exec(command);
          return null;
        },
        ready: () async => readies++,
      )..update(1);
      expect(gesture.hasEnded, isTrue);
      expect(frames.isAsked, isFalse);
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      await gesture.end();
      expect(h.transport.requests, isEmpty);
      expect(readies, 0);
    });
  });

  group('a gesture\'s ready', () {
    const NotFoundException refusal = NotFoundException(
      'no composition 9',
      message: 'no composition 9',
    );

    // A rig starting from 0 whose fit lets nothing above 0 through until its ready has been
    // answered by [answer], and up to 2 from then on: what the fit weighs from moves with the
    // ready's answer, as a trim's stops move with its read.
    Rig cappedUntil(Completer<void> answer) {
      double cap = 0;
      return Rig(
        from: 0,
        fit: (double value) => min(value, cap),
        ready: () async {
          await answer.future;
          cap = 2;
        },
      );
    }

    test('is called once, as the gesture is made, and its first call waits '
        'for its answer', () async {
      final Completer<void> answer = Completer<void>();
      int readies = 0;
      final Rig rig = Rig(
        ready: () {
          readies++;
          return answer.future;
        },
      );
      expect(readies, 1, reason: 'before any value');
      rig.gesture.update(1);
      await rig.frame();
      expect(historyReadsAlone(rig), 1);
      expect(rig.sent, isEmpty, reason: 'the call waits for the ready');
      answer.complete();
      await settle();
      expect(rig.sent, <Object?>[1.0]);
      rig.gesture.update(2);
      await rig.frame();
      await rig.gesture.end();
      expect(rig.sent, <Object?>[1.0, 2.0]);
      expect(readies, 1, reason: 'and never again');
    });

    test('is followed by the latest value weighed again, and a frame asked '
        'for when it now comes to something to send', () async {
      final Completer<void> answer = Completer<void>();
      final Rig rig = cappedUntil(answer)..gesture.update(1);
      expect(rig.gesture.pending.value, 0.0);
      expect(
        rig.frames.isAsked,
        isFalse,
        reason: 'it comes to the value the gesture started from',
      );
      answer.complete();
      await settle();
      expect(rig.gesture.pending.value, 1.0);
      expect(rig.frames.isAsked, isTrue);
      await rig.frame();
      expect(rig.sent, <Object?>[1.0]);
    });

    test('is waited for by an end, which sends what its answer weighs the '
        'last value to', () async {
      final Completer<void> answer = Completer<void>();
      final Rig rig = cappedUntil(answer)..gesture.update(1);
      bool ended = false;
      final Future<void> end = rig.gesture.end().then((_) => ended = true);
      await settle();
      expect(ended, isFalse, reason: 'the end waits for the ready');
      expect(rig.h.transport.requests, isEmpty);
      answer.complete();
      await end;
      expect(rig.sent, <Object?>[1.0]);
    });

    for (final (String what, Object failure, Matcher told)
        in <(String, Object, Matcher)>[
          ('a CraftException', refusal, same(refusal)),
          (
            'anything else',
            StateError('no such read'),
            internalError(
              'a gesture\'s ready failed with StateError, which is no '
              'CraftException: Bad state: no such read',
            ),
          ),
        ]) {
      test('that fails with $what ends a gesture that could still send with '
          'that failure, typed, and nothing is sent', () async {
        final Completer<void> answer = Completer<void>();
        final Rig rig = Rig(ready: () => answer.future)..gesture.update(1);
        await rig.frame();
        answer.completeError(failure);
        await settle();
        expect(rig.gesture.error.value, told);
        expect(rig.gesture.hasEnded, isTrue);
        expect(rig.door.isBurstOpen, isFalse);
        await expectLater(rig.gesture.end(), throwsA(told));
        expect(rig.h.transport.requests, isEmpty);
      });
    }

    for (final (String what, Never Function() raised, Matcher told)
        in <(String, Never Function(), Matcher)>[
          ('a CraftException', () => throw refusal, same(refusal)),
          (
            'anything else',
            () => throw StateError('no such stop'),
            internalError(
              'a gesture\'s fit after its readiness failed with StateError, '
              'which is no CraftException: Bad state: no such stop',
            ),
          ),
        ]) {
      test('a fit that fails on what the readiness read left ends a gesture '
          'that could still send with that $what failure, typed, and its end '
          'throws it', () async {
        bool read = false;
        final Completer<void> answer = Completer<void>();
        final Rig rig = Rig(
          ready: () async {
            await answer.future;
            read = true;
          },
          fit: (double value) {
            if (read) {
              raised();
            }
            return value;
          },
        )..gesture.update(1);
        await rig.frame();
        expect(rig.sent, isEmpty, reason: 'the readiness is still on its way');
        answer.complete();
        await settle();
        expect(rig.gesture.error.value, told);
        expect(rig.gesture.hasEnded, isTrue);
        expect(rig.door.isBurstOpen, isFalse);
        await expectLater(rig.gesture.end(), throwsA(told));
        expect(rig.h.transport.requests, isEmpty);
      });
    }

    test('that fails while an end waits for it is thrown from that end, and '
        'is nothing to a gesture cancelled meanwhile', () async {
      final Completer<void> ending = Completer<void>();
      final Rig ended = Rig(ready: () => ending.future)..gesture.update(1);
      await ended.frame();
      final Future<String?> end = ended.gesture.end();
      ending.completeError(refusal);
      await expectLater(end, throwsA(same(refusal)));
      expect(ended.h.transport.requests, isEmpty);
      final Completer<void> cancelling = Completer<void>();
      final Rig cancelled = Rig(ready: () => cancelling.future)
        ..gesture.update(1);
      final Future<bool> cancel = cancelled.gesture.cancel();
      cancelling.completeError(refusal);
      expect(await cancel, isTrue);
      expect(cancelled.gesture.error.value, isNull);
    });

    test(
      'that fails while an end that was offered no value is ending is told '
      'to nobody: the end completes without throwing, and nothing is sent',
      () async {
        // The readiness is still unanswered as the end begins, and fails while that ending is
        // on its way. The end has no value to send, so it waits for no readiness: what it
        // was not waiting for fails it not either, and a failure of a read it can make no
        // use of is told to nobody, as its answer would be.
        final Completer<void> ending = Completer<void>();
        final Rig rig = Rig(ready: () => ending.future);
        bool ended = false;
        final Future<String?> end = rig.gesture.end().then((String? said) {
          ended = true;
          return said;
        });
        ending.completeError(refusal);
        await settle();
        expect(
          ended,
          isTrue,
          reason: 'an end that was offered no value is held by no readiness, and is not failed by one',
        );
        expect(
          await end,
          isNull,
          reason: 'the end completes without throwing, with nothing said',
        );
        expect(
          rig.gesture.error.value,
          isNull,
          reason: 'a read whose answer the ending cannot use is told to nobody',
        );
        expect(rig.gesture.hasEnded, isTrue);
        expect(rig.door.isBurstOpen, isFalse);
        expect(rig.h.transport.requests, isEmpty, reason: 'nothing was sent');
      },
    );

    test('that waits for a slice the gesture\'s own burst holds back is waited '
        'for by nothing of a cancel that sent nothing: the cancel ends by '
        'itself, and the freed burst frees the read', () async {
      // The readiness is the document's own `everythingRead`, which no round can satisfy while
      // a burst holds the heavy slice back, and the only burst is the gesture's own: a
      // cancel that waits for such a readiness before it releases the burst waits for the
      // release only it can make, a cycle nothing but a dispose would break.
      final Harness h = Harness(heavyReadLength: 0);
      Calls(h.document.composition(1).layers);
      await settle(); // the first round reads the slice: from there its length is over the budget
      final ManualFrames frames = ManualFrames();
      final DocumentGesture<double> gesture = DocumentGesture<double>(
        h.document,
        frames: frames,
        ready: () => DocumentLife.everythingRead(h.document),
        send: (double value) => sendCommand(h.document, value),
      );
      gesture.update(1);
      frames.frame();
      await settle();
      expect(
        h.rounds.where((List<String> line) => listEquals(line, historyAlone)),
        hasLength(1),
        reason: 'the first send is in its preparation, waiting for the read',
      );
      expect(DocumentDoor.of(h.document).isBurstOpen, isTrue);
      bool restored = false;
      final Future<bool> cancel = gesture.cancel();
      unawaited(cancel.then((bool answer) => restored = answer));
      await settle();
      expect(
        restored,
        isTrue,
        reason:
            'the cancel ends by itself: the read waits for a round no burst of '
            'this gesture holds back, and only the cancel ends this one',
      );
      expect(await cancel, isTrue);
      expect(gesture.hasEnded, isTrue);
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      expect(
        <Object?>[
          for (final Map<String, Object?> params in commandParams(h.transport))
            params['value'],
        ],
        isEmpty,
        reason: 'nothing of the gesture reached the engine',
      );
    });

    test('that waits for a slice the gesture\'s own burst holds back is waited '
        'for by nothing of an end that was offered no value: the end ends by '
        'itself, and the freed burst frees the read', () async {
      // The readiness is the document's own `everythingRead`, which no round can satisfy while
      // a burst holds the heavy slice back, and the only burst is the gesture's own: an end
      // that was never offered a value has no value to send and so no send of its own to wait
      // the answer of, and it lets go of the burst at once — the release the read waits for.
      final Harness h = Harness(heavyReadLength: 0);
      Calls(h.document.composition(1).layers);
      await settle(); // the first round reads the slice: from there its length is over the budget
      final Future<void> read = DocumentLife.everythingRead(h.document);
      bool readFreed = false;
      unawaited(
        read.then((void _) {
          readFreed = true;
        }),
      );
      final DocumentGesture<double> gesture = DocumentGesture<double>(
        h.document,
        frames: ManualFrames(),
        ready: () => read,
        send: (double value) => sendCommand(h.document, value),
      );
      bool ended = false;
      final Future<String?> end = gesture.end().then((String? said) {
        ended = true;
        return said;
      });
      await settle();
      expect(
        ended,
        isTrue,
        reason:
            'the end has no value to send, so it waits for no readiness: '
            'the read waits for a round no burst of this gesture holds back, '
            'and only the end ends this one',
      );
      expect(await end, isNull, reason: 'nothing of the gesture was ever said');
      expect(gesture.hasEnded, isTrue);
      expect(gesture.pending.value, isNull);
      expect(DocumentDoor.of(h.document).isBurstOpen, isFalse);
      expect(readFreed, isTrue, reason: 'the freed burst freed the read');
      expect(
        h.transport.requests,
        isEmpty,
        reason: 'nothing of the gesture reached the engine',
      );
    });

    test('that is still waiting when the first send\'s read of the history '
        'is refused is waited for by nothing of that ending: the end throws '
        'the read\'s refusal at once, and the readiness that answers after '
        'it, with success or with failure, is told to nobody', () async {
      // A refusal is terminal: the ending it begins sends nothing, so it waits for no read —
      // not for the one whose refusal ended the gesture, and not for a readiness whose answer
      // no send of this ending will weigh either. The end is told the refusal the moment the
      // read fails, whatever the readiness is still holding; and what answers after belongs
      // to nobody, for the ending it would have served is already settled.
      for (final (String how, void Function(Completer<void>) later)
          in <(String, void Function(Completer<void>))>[
            ('its answer', (Completer<void> answer) => answer.complete()),
            (
              'its failure',
              (Completer<void> answer) => answer.completeError(refusal),
            ),
          ]) {
        final Completer<void> answer = Completer<void>();
        final Rig rig = Rig(ready: () => answer.future)..gesture.update(1);
        rig.h.transport.failure =
            refusal; // the first send's read of the history, refused
        await rig.frame();
        rig.h.transport.failure = null;
        expect(
          rig.gesture.error.value,
          same(refusal),
          reason:
              'the refused read ends the gesture with its own typed failure',
        );
        await settle();
        expect(
          rig.gesture.hasEnded,
          isTrue,
          reason:
              'the refused ending waits for no readiness: what it ends on is '
              'already in, and it lets go of the burst without waiting',
        );
        expect(rig.door.isBurstOpen, isFalse);
        await expectLater(
          rig.gesture.end(),
          throwsA(same(refusal)),
          reason: 'the refusal reaches the end at once, held readiness aside',
        );
        expect(rig.sent, isEmpty, reason: 'nothing of the gesture was made');
        later(answer);
        await settle();
        expect(
          rig.gesture.error.value,
          same(refusal),
          reason: '$how sets no second error: the ending it was for is settled',
        );
        expect(rig.gesture.hasEnded, isTrue);
        expect(rig.sent, isEmpty);
        expect(
          historyReadsAlone(rig),
          1,
          reason:
              'the refused read alone: the refused ending read nothing else',
        );
      }
    });

    test('that fails while the first send waits on a read of the history '
        'that answers nobody is told to the ending at once: the end throws '
        'the readiness\'s refusal with the read still waiting, and the read\'s '
        'late answer is told to nobody', () async {
      // The other order of the same terminal refusal: the readiness fails while the first
      // send waits, still unanswered, on its read of the history. The ending the refusal
      // begins has sent nothing and will send nothing: it waits neither for the readiness
      // that told of itself nor for the read it can make no use of, and the end is thrown
      // the readiness's refusal with the read still holding its answer back.
      final Completer<void> readiness = Completer<void>();
      final Rig rig = Rig(ready: () => readiness.future)..gesture.update(1);
      rig.h.transport.holdLines =
          true; // the history the first send reads answers nobody
      await rig.frame();
      expect(
        historyReadsAlone(rig),
        1,
        reason: 'the preparation is on its way, waiting on its read',
      );
      // From here the rounds the ending itself asks for are answered as they come; the held
      // read waits whoever answers, and releasing later would answer it too.
      rig.h.transport.holdLines = false;
      readiness.completeError(refusal);
      await settle();
      expect(rig.gesture.error.value, same(refusal));
      await settle();
      expect(
        rig.gesture.hasEnded,
        isTrue,
        reason:
            'the refused ending waits for the held read no more than the '
            'refused one, and nothing of it hangs on that answer',
      );
      await expectLater(
        rig.gesture.end(),
        throwsA(same(refusal)),
        reason: 'the refusal reaches the end at once, the held read aside',
      );
      expect(rig.sent, isEmpty);
      rig.h.transport
          .answerHeld(); // the late answer of the read the ending let go of
      await settle();
      expect(
        rig.gesture.error.value,
        same(refusal),
        reason: 'the late answer is told to nobody and sets no second error',
      );
      expect(rig.gesture.hasEnded, isTrue);
      expect(
        rig.sent,
        isEmpty,
        reason: 'and it sends nothing, late or otherwise',
      );
    });

    test('that fails after an end has begun, while the first send still '
        'waits on a read of the history that answers nobody, is waited for by '
        'nothing of that ending: the end throws the readiness\'s refusal with '
        'the read still held, and the read\'s late answer, with success or '
        'with failure, is told to nobody', () async {
      // The same terminal refusal in the one order an ending's waits cannot answer for at
      // their start: the end has begun, and its settling waits for the read and for the
      // readiness alike, for at its start nothing had refused yet. The refusal arrives
      // while it waits — and from that moment the ending can send nothing, so it keeps no
      // wait on either read: the end is thrown the readiness's refusal with the history
      // read still holding its answer, and what answers after belongs to nobody, for the
      // ending it would have served settled when the refusal said its sending was over.
      for (final (String how, void Function(Rig rig) later)
          in <(String, void Function(Rig rig))>[
            ('its answer', (Rig rig) => rig.h.transport.answerHeld()),
            (
              'its failure',
              (Rig rig) {
                rig.h.transport.failure = refusal;
                rig.h.transport.answerHeld();
                rig.h.transport.failure = null;
              },
            ),
          ]) {
        final Completer<void> readiness = Completer<void>();
        final Rig rig = Rig(ready: () => readiness.future)..gesture.update(1);
        rig.h.transport.holdLines = true;
        await rig.frame();
        expect(
          historyReadsAlone(rig),
          1,
          reason: 'the preparation is on its way, waiting on its read',
        );
        final Future<Object?> endAnswer = rig.gesture.end().then<Object?>(
          (String? said) => said,
          onError: (Object error) => error,
        ); // the refusal lands on the end mid-servicing: it is caught as it is made
        await settle();
        expect(
          rig.gesture.hasEnded,
          isFalse,
          reason:
              'the ending waits, as one that may still send, on both answers',
        );
        // From here the rounds the ending itself asks for are answered as they come; the
        // held read waits whoever answers, and releasing later would answer it too.
        rig.h.transport.holdLines = false;
        readiness.completeError(refusal);
        await settle();
        expect(
          rig.gesture.error.value,
          same(refusal),
          reason: 'the readiness failing is told to the ending waiting for it',
        );
        await settle();
        expect(
          rig.gesture.hasEnded,
          isTrue,
          reason:
              'the refusal is terminal while the ending waits: it ends that '
              'waiting too, and the ending lets go of the burst with the read '
              'still held',
        );
        expect(rig.door.isBurstOpen, isFalse);
        expect(
          await endAnswer,
          same(refusal),
          reason: 'the refusal reaches the end at once, the held read aside',
        );
        expect(rig.sent, isEmpty, reason: 'nothing of the gesture was made');
        later(rig); // the late answer of the read the ending let go of
        await settle();
        expect(
          rig.gesture.error.value,
          same(refusal),
          reason: '$how sets no second error: the ending it was for is settled',
        );
        expect(rig.gesture.hasEnded, isTrue);
        expect(rig.sent, isEmpty);
        expect(
          historyReadsAlone(rig),
          1,
          reason: 'the ending that sends nothing read nothing else',
        );
      }
    });

    test('that is still held when an end has begun and the first send\'s read '
        'of the history is refused is waited for by nothing of that ending: '
        'the end throws the read\'s refusal with the readiness still held, '
        'and its late answer, with success or with failure, is told to '
        'nobody', () async {
      // The other terminal arrival mid-wait: the end has begun and the settling waits, and
      // it is the read that fails this time. The readiness, still held, waits for nobody:
      // the refusal that ended the sending ended that wait with it, and the end is thrown
      // the read's refusal at once. What the readiness answers after, whether it answers
      // or fails, belongs to nobody.
      for (final (String how, void Function(Completer<void>) later)
          in <(String, void Function(Completer<void>))>[
            ('its answer', (Completer<void> answer) => answer.complete()),
            (
              'its failure',
              (Completer<void> answer) => answer.completeError(refusal),
            ),
          ]) {
        final Completer<void> readiness = Completer<void>();
        final Rig rig = Rig(ready: () => readiness.future)..gesture.update(1);
        rig.h.transport.holdLines = true;
        await rig.frame();
        expect(
          historyReadsAlone(rig),
          1,
          reason: 'the preparation is on its way, waiting on its read',
        );
        final Future<Object?> endAnswer = rig.gesture.end().then<Object?>(
          (String? said) => said,
          onError: (Object error) => error,
        ); // the refusal lands on the end mid-servicing: it is caught as it is made
        await settle();
        expect(
          rig.gesture.hasEnded,
          isFalse,
          reason:
              'the ending waits, as one that may still send, on both answers',
        );
        rig.h.transport.holdLines =
            false; // the ending's own rounds answer as they come
        rig.h.transport.failure =
            refusal; // the read the ending waits on, refused
        rig.h.transport.answerHeld();
        rig.h.transport.failure = null;
        await settle();
        expect(
          rig.gesture.error.value,
          same(refusal),
          reason: 'the refused read is told to the ending waiting for the send it would weigh',
        );
        await settle();
        expect(
          rig.gesture.hasEnded,
          isTrue,
          reason:
              'the refusal is terminal while the ending waits: the readiness '
              'no send of this ending will weigh is waited for no more',
        );
        expect(rig.door.isBurstOpen, isFalse);
        expect(
          await endAnswer,
          same(refusal),
          reason:
              'the refusal reaches the end at once, the held readiness aside',
        );
        expect(rig.sent, isEmpty, reason: 'nothing of the gesture was made');
        later(
          readiness,
        ); // the late answer of the readiness the ending let go of
        await settle();
        expect(
          rig.gesture.error.value,
          same(refusal),
          reason: '$how sets no second error: the ending it was for is settled',
        );
        expect(rig.gesture.hasEnded, isTrue);
        expect(rig.sent, isEmpty);
        expect(
          historyReadsAlone(rig),
          1,
          reason:
              'the refused read alone: the refused ending read nothing else',
        );
      }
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
        final int changes = DocumentLife.changesMade(rig.h.document);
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
        expect(
          DocumentLife.changesMade(rig.h.document),
          changes,
          reason: 'an end is no call that changes the document',
        );
      });

      test('by ${ended.how} while a call of the gesture is unanswered ends the '
          'gesture at once: the call\'s answer is the gesture\'s as any is, '
          'and sends nothing more, asks for no frame, reads nothing and undoes '
          'nothing', () async {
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
        final int lines = rig.h.transport.lines.length;
        rig.h.transport
          ..holdRequests = false
          ..answerHeldRequest();
        await settle();
        // The cancel waits for the answer the ended gesture's call was owed, which is the
        // gesture's as any is: an answered call leaves nothing to undo, and a refusal the
        // ended engine gave is thrown back as from any gesture refused while its call ran.
        final Future<bool> cancelled = rig.gesture.cancel().timeout(
          const Duration(seconds: 5),
        );
        if (ended.engineEnded) {
          await expectLater(cancelled, throwsA(same(shutDownAlready)));
        } else {
          expect(
            await cancelled,
            isFalse,
            reason: 'the call answered: nothing was changed to take back',
          );
        }
        await rig.release();
        expect(rig.frames.isAsked, isFalse, reason: 'the value that waited');
        await rig.frame();
        expect(rig.commands, <String>[
          command,
        ], reason: 'nothing more is sent, and nothing is undone');
        expect(rig.h.transport.lines, hasLength(lines), reason: 'no read');
        expect(told.count, 1);
        expect(rig.gesture.hasEnded, isTrue);
        // An engine that has ended refuses the call, which is the gesture's refusal as any is.
        expect(rig.gesture.answered, ended.engineEnded ? 0 : 1);
        expect(
          rig.gesture.error.value,
          ended.engineEnded ? same(shutDownAlready) : isNull,
        );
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
        send: (double value) async {
          await sendCommand(rig.h.document, value);
          return 'the engine warned of it';
        },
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
        send: (double value) async {
          await sendCommand(rig.h.document, value);
          return said.removeAt(0);
        },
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
          await sendCommand(rig.h.document, value);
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
        send: (double value) async {
          await sendCommand(rig.h.document, value);
          return 'the engine warned of it';
        },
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
        send: (double value) async {
          await sendCommand(rig.h.document, value);
          return answer.future;
        },
      )..update(1);
      await rig.frame();
      await settle();
      warned.dispose();
      final Future<String?> end = warned.end();
      answer.complete('the engine warned of it');
      expect(
        await end,
        isNull,
        reason:
            'the end waited for the call still out, and what a disposed '
            'gesture learns is no one\'s to say at an end',
      );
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
      await rig.h.transport.answerAllHeld();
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

    test(
      'what it sent is answered at once after a dispose during the first '
      'send\'s preparation, while its readiness is still unanswered',
      () async {
        final Completer<void> answer = Completer<void>();
        final Rig rig = Rig(ready: () => answer.future)..gesture.update(1);
        await rig.frame();
        expect(rig.sent, isEmpty, reason: 'the first send waits for the read');
        expect(historyReadsAlone(rig), 1, reason: 'the preparation has begun');
        rig.gesture.dispose();
        bool answered = false;
        unawaited(rig.gesture.callsAnswered.then((_) => answered = true));
        await settle();
        expect(
          answered,
          isTrue,
          reason:
              'the dispose leaves that preparation no send to be: it never '
              'reaches the engine, and what it waits for is waited for '
              'by nothing after the dispose',
        );
        expect(
          answer.isCompleted,
          isFalse,
          reason: 'the readiness is still unanswered, and waits for nothing',
        );
        expect(rig.sent, isEmpty, reason: 'nothing reached the engine');
      },
    );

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
      await rig.frame();
      // Every call is answered: what the end goes on to wait for is the round, which a
      // dispose answers past — an end is waited for on its calls, never on a read.
      rig.h.transport.holdLines = true;
      rig.gesture.update(2);
      final Future<void> end = rig.gesture.end();
      await settle();
      expect(rig.gesture.hasEnded, isFalse);
      rig.gesture.dispose();
      await end;
      expect(rig.gesture.hasEnded, isTrue);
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

    test('of a gesture that sent nothing after a change was made before it '
        'answers restored, and reads nothing', () async {
      final Harness h = Harness();
      await h.edit(); // a call that changed the document, before the gesture was made
      final DocumentGesture<double> gesture = DocumentGesture<double>(
        h.document,
        frames: ManualFrames(),
        send: (double value) => sendCommand(h.document, value),
      )..update(1);
      expect(
        await gesture.cancel(),
        isTrue,
        reason: 'the gesture sent nothing: the document stands where it did when the gesture was made',
      );
      expect(
        h.transport.requests,
        hasLength(1),
        reason: 'the call made before the gesture, and nothing from the cancel',
      );
      expect(
        h.rounds.where((List<String> line) => listEquals(line, historyAlone)),
        isEmpty,
      );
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
        'that step, once', () async {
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

    test('of a gesture another call was made beside keeps its step, though '
        'the history alone cannot tell the two apart', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      await rig.h.document.engine.exec('another.command');
      // One step on the state the gesture began from: the other call's, or the gesture's.
      rig.stepOnTop('sOneOfThem');
      expect(await rig.gesture.cancel(), isFalse);
      expect(rig.commands, <String>[command, 'another.command']);
      expect(rig.door.isBurstOpen, isFalse);
    });

    test('of a gesture another call was made beside before its first call '
        'sends nothing, answers that the document may not be as it was, and '
        'undoes nothing', () async {
      final Rig rig = Rig();
      await rig.h
          .edit(); // made after the gesture was made, before its first call
      rig.gesture.update(1);
      await rig.frame();
      expect(
        rig.commands,
        <String>[command],
        reason:
            'the call beside it, and nothing of the gesture\'s: the document '
            'being the gesture\'s, its first send is not made',
      );
      expect(
        rig.gesture.error.value,
        isA<InvalidParamsException>(),
        reason:
            'the gesture ends, as it stops, saying another change was made '
            'beside it',
      );
      expect(
        await rig.gesture.cancel(),
        isFalse,
        reason: 'the call beside it is not the gesture\'s to take back',
      );
      expect(
        rig.commands,
        <String>[command],
        reason:
            'such an ending is what a cancel answers false for, and nothing '
            'is undone',
      );
      expect(rig.door.isBurstOpen, isFalse);
    });

    test(
      'of a gesture another call was made beside undoes nothing and says '
      'so, even where the history is back at the id the gesture began at: '
      'the engine gives a state\'s id again once the state is gone',
      () async {
        final Rig rig = Rig()..gesture.update(1);
        await rig.frame();
        // The other call may have opened a project whose state on top took the id the gesture began
        // at, which the history answers as it did before the gesture's first call.
        await rig.h.document.engine.exec('another.command');
        expect(await rig.gesture.cancel(), isFalse);
        expect(historyReadsAlone(rig), 2);
        expect(rig.commands, <String>[command, 'another.command']);
        expect(rig.door.isBurstOpen, isFalse);
      },
    );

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
        await rig.h.transport.answerAllHeld();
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
      await rig.h.transport.answerAllHeld();
      expect(await cancelled, isTrue);
      expect(rig.h.transport.requests, isEmpty);
      expect(historyReadsAlone(rig), 1);
    });

    test('of a gesture cancelled while it reads the history before its first '
        'call completes while that read is still held: what it is refused '
        'with afterwards is told to nobody', () async {
      const NotFoundException refusal = NotFoundException(
        'no history',
        message: 'no history',
      );
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.holdLines = true;
      rig.frames.frame();
      await settle();
      expect(rig.sent, isEmpty, reason: 'the first call is in its preparation');
      expect(historyReadsAlone(rig), 1, reason: 'the read is what it waits on');
      bool restored = false;
      final Future<bool> cancelled = rig.gesture.cancel();
      unawaited(cancelled.then((bool answer) => restored = answer));
      await settle();
      // The ending has let go of its burst and read everything it waits on: answer what
      // it asks of the engine, and nothing waits but the read its ending can no longer use.
      while (rig.h.transport.held.any(
        (HeldLine waiting) => !listEquals(callsOf(waiting.line), historyAlone),
      )) {
        rig.h.transport.answerHeld(
          where: (String line) => !listEquals(callsOf(line), historyAlone),
        );
        await settle();
      }
      expect(
        restored,
        isTrue,
        reason:
            'a cancel that sends nothing is not held by a preparation that can '
            'no longer send: only the read it can no longer use is still held',
      );
      expect(
        rig.h.transport.held
            .map((HeldLine waiting) => waiting.line)
            .where((String line) => listEquals(callsOf(line), historyAlone)),
        hasLength(1),
        reason: 'the read of the history is still held',
      );
      expect(
        await cancelled,
        isTrue,
        reason: 'nothing was changed that this cancel had to take back',
      );
      expect(rig.commands, isEmpty, reason: 'nothing was sent');
      // The held read now fails. It answers no ending: this one sent nothing, and the
      // preparation that made the read was let go of when it sent nothing.
      rig.h.transport.failure = refusal;
      await rig.h.transport.answerAllHeld();
      expect(
        rig.gesture.error.value,
        isNull,
        reason:
            'a preparation that can no longer send is no call: what its read is '
            'refused with reaches no ending and sets no error',
      );
      expect(rig.gesture.hasEnded, isTrue);
    });

    test('of a gesture another call was made beside while the history was '
        'read before its first call keeps the step of that call and sends '
        'nothing itself', () async {
      final Rig rig = Rig()..gesture.update(1);
      rig.h.transport.holdLines = true;
      rig.frames.frame();
      await settle();
      expect(historyReadsAlone(rig), 1);
      // The other call is handed on after the read, so the engine makes its step on the state
      // the gesture began from. The gesture's own call now finds that change beside it and is
      // not made: the gesture keeps the step, where once it wrote over it.
      await rig.h.document.engine.exec('another.command');
      await rig.h.transport.answerAllHeld();
      rig.h.transport.holdLines = false;
      expect(await rig.gesture.cancel(), isFalse);
      expect(rig.commands, <String>['another.command']);
    });

    test('of a gesture cancelled while it reads the history before its first '
        'call, after a call was made beside it, sends nothing and says '
        'so', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.h.edit(); // made after the gesture was made, while nothing of it had gone
      rig.h.transport.holdLines = true;
      rig.frames.frame();
      await settle();
      expect(historyReadsAlone(rig), 1);
      final Future<bool> cancelled = rig.gesture.cancel();
      await rig.h.transport.answerAllHeld();
      expect(
        await cancelled,
        isFalse,
        reason: 'the call beside it was made during the gesture, whoever was being read',
      );
      expect(
        rig.commands,
        <String>[command],
        reason: 'the call beside it; the gesture\'s own was never sent, and nothing is undone',
      );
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

    test('of a gesture whose fit failed on the weighing after a call the '
        'engine answered takes the edit back when a listener of the failure '
        'cancels, and throws the fit\'s own failure, which is no refusal of '
        'the call it landed', () async {
      const NotFoundException fitFailure = NotFoundException(
        'no such stop',
        message: 'no such stop',
      );
      // A trim's fit that weighs its offers against the stops the engine's last answer left
      // the point, as the trim's own does — and, on the pass that follows the one answer this
      // drag gets, finds nothing to weigh by and fails. The engine had acknowledged the call
      // before that pass: the edit landed and is the gesture's own. A caller who hears the
      // failure cancels, to give the edit back; the failure ends the gesture and is what the
      // cancel throws, but it is no refusal of the edit, and the take-back runs its ownership
      // and history checks and undoes the step as it undoes any other answered edit.
      var acknowledged = false;
      final Rig rig = Rig(
        fit: (double value) {
          if (acknowledged) {
            throw fitFailure;
          }
          return value;
        },
        send: (Rig rig, double value) async {
          await sendCommand(rig.h.document, value);
          acknowledged = true;
          return null;
        },
      )..gesture.update(1);
      rig.h.transport.holdRequests = true;
      await rig.frame(); // the send is on its way: the read before the first call is answered
      expect(rig.commands, <String>[command]);
      rig.stepOnTop(
        'sGesture',
      ); // the engine made the step, on the state the gesture began from
      late final Future<Object> cancelAnswer;
      rig.gesture.error.addListener(() {
        if (rig.gesture.error.value == null) {
          return;
        }
        // What an app does where it hears the gesture failed: it gives the edit back.
        cancelAnswer = rig.gesture.cancel().then<Object>(
          (bool restored) => restored,
          onError: (Object error) => error,
        );
      });
      rig.h.transport.holdRequests = false;
      rig.h.transport.answerHeldRequest(); // the engine answers the call, and the fit fails
      await settle();
      expect(
        rig.commands,
        <String>[command, EngineCommandIds.editUndo],
        reason:
            'the edit the engine answered stands as a sent edit, whatever the '
            'fit failed with after: the cancel takes it back',
      );
      expect(
        await cancelAnswer,
        same(fitFailure),
        reason:
            'what the caller is handed from the cancel is the fit\'s own failure, '
            'the reads and the undo of the cancel among them',
      );
      expect(
        rig.gesture.error.value,
        same(fitFailure),
        reason: 'the caller is left with the fit\'s own failure, not a refusal of the call',
      );
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.door.isBurstOpen, isFalse);
    });

    test('of a gesture whose fit failed on the weighing after a call the '
        'engine answered, whose take-back the engine refuses, throws that '
        'refusal: the refused undo is the ask the cancel made itself, and the '
        'fit\'s failure stays the gesture\'s own error', () async {
      const NotFoundException fitFailure = NotFoundException(
        'no such stop',
        message: 'no such stop',
      );
      const NotFoundException undoRefusal = NotFoundException(
        'nothing to undo',
        message: 'nothing to undo',
      );
      // The fit failed after the answer the engine gave: what ended the gesture is the
      // fit's own failure, and a cancel heard with it takes the answered edit back. But
      // the cancel asks for that take-back itself — the reading of the history and the
      // one undo — and an engine that refuses the undo refuses the cancel's own ask: the
      // cancel is thrown that refusal, which says what the take-back met, and not the
      // fit's failure, which says nothing of it. The gesture's `error` stays the fit's
      // own, first as it came: how the gesture ended is one question, how the cancel
      // fared is another, and a refusal the take-back met is no second ending.
      var acknowledged = false;
      final Rig rig = Rig(
        fit: (double value) {
          if (acknowledged) {
            throw fitFailure;
          }
          return value;
        },
        send: (Rig rig, double value) async {
          await sendCommand(rig.h.document, value);
          acknowledged = true;
          return null;
        },
      )..gesture.update(1);
      rig.h.transport.holdRequests = true;
      await rig.frame(); // the send is on its way: the read before the first call is answered
      expect(rig.commands, <String>[command]);
      rig.stepOnTop(
        'sGesture',
      ); // the engine made the step, on the state the gesture began from
      late final Future<Object> cancelAnswer;
      rig.gesture.error.addListener(() {
        if (rig.gesture.error.value == null) {
          return;
        }
        // What an app does where it hears the failure: it gives the edit back. And the
        // engine refuses the undo as soon as the cancel asks for it.
        rig.h.transport.answerRequest =
            (String method, Map<String, Object?> _) {
              throw undoRefusal;
            };
        cancelAnswer = rig.gesture.cancel().then<Object>(
          (bool restored) => restored,
          onError: (Object error) => error,
        );
      });
      rig.h.transport.holdRequests = false;
      rig.h.transport.answerHeldRequest(); // the engine answers the call, and the fit fails
      await settle();
      expect(rig.commands, <String>[
        command,
        EngineCommandIds.editUndo,
      ], reason: 'the cancel asked the undo, and the engine refused it');
      expect(
        await cancelAnswer,
        same(undoRefusal),
        reason:
            'the cancel is thrown the refusal of its own take-back: the '
            'fit\'s failure says nothing of how the undo it asked for fared',
      );
      expect(
        rig.gesture.error.value,
        same(fitFailure),
        reason:
            'the gesture\'s own error stays the fit\'s failure: the first '
            'failure stands, and a take-back refused after it says nothing '
            'of what ended the gesture',
      );
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.door.isBurstOpen, isFalse);
    });

    test('whose document takes a change made through itself while its ending '
        'is reading the document again answers false, however the take-back '
        'stood when it was decided', () async {
      final Rig rig = Rig(from: 0)..gesture.update(1);
      await rig.frame();
      rig.stepOnTop('sGesture');
      // The undo stands answered and the document is as the gesture began, and then another
      // call goes through this very document while the ending is still reading it again: the
      // document is no longer as it was, and an ending that decided it was must not answer
      // true past that change. The gesture shows the value it started from the moment the
      // take-back is decided: that is where this change slips in beside the ending, at once
      // and by a call the ending will never see the answer of.
      var written = false;
      rig.gesture.pending.addListener(() {
        if (!written && rig.gesture.pending.value == 0.0) {
          written = true;
          unawaited(rig.h.document.engine.exec('another.command'));
        }
      });
      expect(
        await rig.gesture.cancel(),
        isFalse,
        reason:
            'the count the ending settles on is not the count its answer was '
            'made on: the document does not stand where the undo left it',
      );
      expect(rig.commands, <String>[
        command,
        EngineCommandIds.editUndo,
        'another.command',
      ]);
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.door.isBurstOpen, isFalse);
    });

    test('of a gesture whose undo\'s answer is out while another call goes '
        'through the document answers that the document may not be as it '
        'was, and shows the value it started from to nobody', () async {
      final Rig rig = Rig(from: 0)..gesture.update(1);
      await rig.frame();
      rig.stepOnTop('sGesture');
      // The take-back read the history, found the gesture's step standing on the state the
      // gesture began from, and handed its undo on: at that moment the gesture's own calls
      // and that undo were all that stood beside the count its answer was made on, and the
      // undo's own step is counted with them, as the gesture's. The undo's answer is still
      // out when another call goes through this very document: the door counts it the moment
      // it is handed on, long before any answer comes. The undo lands and the take-back
      // stands — and the document no longer stands where the answer was made: a call the
      // answer never weighed has changed it since. A count moved by such a call is told of
      // before the value the gesture started from is shown and before the ending is done:
      // the cancel answers that the document may not be as it was, and shows nobody a value
      // the engine no longer holds.
      // Every value of pending through the ending is recorded, not only the moment before the
      // undo answered and the settled end: whatever stands in between is on the record too.
      final List<double?> shown = <double?>[];
      rig.gesture.pending.addListener(
        () => shown.add(rig.gesture.pending.value),
      );
      rig.h.transport.holdRequests = true;
      final Future<bool> cancelled = rig.gesture.cancel();
      await settle();
      expect(
        rig.commands,
        <String>[command, EngineCommandIds.editUndo],
        reason:
            'the take-back decided what its answer stands on and handed its '
            'undo on; the answer waits with the transport',
      );
      unawaited(rig.h.document.engine.exec('another.command'));
      await settle();
      expect(
        rig.gesture.pending.value,
        isNot(0.0),
        reason:
            'the value the gesture started from is not shown while the undo '
            'is still out: its answer, and all the count says with it, is not in',
      );
      rig.h.transport
          .answerHeldRequest(); // the undo is answered: the take-back stands
      rig.h.transport.holdRequests = false;
      rig.h.transport.answerHeldRequest(); // and so is the call made beside it
      expect(
        await cancelled,
        isFalse,
        reason:
            'the count moved past the one the take-back made its answer on, '
            'while its reply was out: the document does not stand where the '
            'undo left it, and the answer the undo gives cannot say otherwise',
      );
      expect(
        rig.gesture.pending.value,
        isNull,
        reason:
            'the value the gesture started from is shown to nobody: a call it '
            'never weighed landed while its answer was out',
      );
      expect(
        shown,
        isNot(contains(0.0)),
        reason:
            'the record is every value pending held through the ending, not '
            'the two moments sampled above: the value the gesture started '
            'from is published at none of them, not even between the undo '
            'being answered and the ending learning of the call beside it',
      );
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.door.isBurstOpen, isFalse);
      expect(rig.commands, <String>[
        command,
        EngineCommandIds.editUndo,
        'another.command',
      ]);
    });

    test('of a gesture whose undo\'s request hands on another call through '
        'the document, from inside the request, answers that the document '
        'may not be as it was, and shows the value it started from to '
        'nobody', () async {
      final Rig rig = Rig(from: 0)..gesture.update(1);
      await rig.frame();
      rig.stepOnTop('sGesture');
      final List<double?> shown = <double?>[];
      rig.gesture.pending.addListener(
        () => shown.add(rig.gesture.pending.value),
      );
      // The door counts a call as it is handed on, before the transport sees it: a transport
      // whose own request sends another write through this very document, synchronously, from
      // inside the undo's request, has that write counted before the take-back takes its
      // answer's count at all. It is a call beside the ending, no less than one made while the
      // undo's answer is out — and a count read after the hand-off would take it for the
      // undo's own. The stand-in answers every request as the harness answers them, with the
      // empty reply, and hands this one write on from the undo's own request.
      rig.h.transport.answerRequest =
          (String method, Map<String, Object?> params) {
            if (params['command'] == EngineCommandIds.editUndo) {
              unawaited(rig.h.document.engine.exec('another.command'));
            }
            return <String, Object?>{};
          };
      expect(
        await rig.gesture.cancel(),
        isFalse,
        reason:
            'the undo\'s request wrote through the document beside the '
            'gesture as it was handed on: the document does not stand where '
            'the take-back said it would, and an answer counted after the '
            'hand-off would take that write for the undo\'s own',
      );
      expect(
        shown,
        isNot(contains(0.0)),
        reason:
            'the value the gesture started from is shown to nobody: the write '
            'made inside the undo\'s request stands in the document',
      );
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.door.isBurstOpen, isFalse);
      expect(rig.commands, <String>[
        command,
        EngineCommandIds.editUndo,
        'another.command',
      ]);
    });

    test('of a gesture whose undo\'s answer is out, with no call beside it, '
        'answers true when it comes, and gives back the value the gesture '
        'began from', () async {
      final Rig rig = Rig(from: 0)..gesture.update(1);
      await rig.frame();
      rig.stepOnTop('sGesture');
      // The same hold on the undo's answer, with nothing going through the document while
      // it is out: the gesture's own undo is the one change counted past the count the
      // answer was made on, and nothing moves beside it, so when the answer lands the
      // document stands where the take-back said it would, and the cancel answers true as
      // it does when an undo is answered at once.
      // Every value of pending through the ending is recorded, so the publishing between the
      // two moments this test weighs is on the record too.
      final List<double?> shown = <double?>[];
      rig.gesture.pending.addListener(
        () => shown.add(rig.gesture.pending.value),
      );
      rig.h.transport.holdRequests = true;
      final Future<bool> cancelled = rig.gesture.cancel();
      await settle();
      expect(
        rig.commands,
        <String>[command, EngineCommandIds.editUndo],
        reason:
            'the take-back decided what its answer stands on and handed its '
            'undo on; the answer waits with the transport',
      );
      rig.h.transport.answerHeldRequest(); // the undo is answered
      expect(
        await cancelled,
        isTrue,
        reason:
            'the gesture\'s own undo and nothing else moved beside the count '
            'the answer was made on: the document stands where it said it would',
      );
      expect(
        shown,
        <double?>[0.0, null],
        reason:
            'the record is every value pending held through the ending: the '
            'value the gesture started from is published once the undo '
            'answers, and only then gives way to the null that ends it',
      );
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.door.isBurstOpen, isFalse);
      expect(rig.commands, <String>[command, EngineCommandIds.editUndo]);
    });
  });

  group('a change made in the document beside a live gesture', () {
    test('is not written over: the gesture sends nothing more, and ends '
        'saying another change was made beside it', () async {
      final Rig rig = Rig()..gesture.update(1);
      await rig.frame();
      expect(rig.sent, <Object?>[1.0], reason: 'the first send stands');
      await rig.h.document.engine.exec('another.command');
      // The change stands beside the live gesture. What the gesture would send next was weighed
      // from what the document held before it, and would stand over a change the gesture did
      // not make: its next send is not made.
      rig.gesture.update(2);
      await rig.frame();
      expect(
        rig.commands,
        <String>[command, 'another.command'],
        reason:
            'the fake engine is sent the gesture\'s command no second time: '
            'the send is not made',
      );
      expect(
        rig.gesture.error.value,
        isA<InvalidParamsException>().having(
          (InvalidParamsException failure) => failure.message,
          'message',
          contains(
            'another change was made in the document beside the gesture',
          ),
        ),
        reason:
            'the gesture ends with a typed failure that says what stopped it',
      );
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.door.isBurstOpen, isFalse);
      expect(rig.gesture.pending.value, isNull);
      expect(
        await rig.gesture.cancel(),
        isFalse,
        reason:
            'a cancel answers such an ending as it answers a change beside '
            'a live gesture, and there is nothing to take back',
      );
      expect(rig.commands, <String>[
        command,
        'another.command',
      ], reason: 'and the undo of the cancel is not sent either');
    });

    // The door counts calls, not callers: a call handed on in the very step the callback hands
    // its own on is one more than the gesture makes, and the count cannot say which is whose.
    for (final (
          String how,
          void Function(double value) Function(Rig rig) beside,
        )
        in <(String, void Function(double value) Function(Rig rig))>[
          (
            'by a listener the callback tells',
            (Rig rig) {
              final ValueNotifier<double> shown = ValueNotifier<double>(0)
                ..addListener(
                  () =>
                      unawaited(rig.h.document.engine.exec('another.command')),
                );
              return (double value) => shown.value = value;
            },
          ),
          (
            'by a second command of the callback',
            (Rig rig) =>
                (double value) =>
                    unawaited(rig.h.document.engine.exec('another.command')),
          ),
        ]) {
      test('made as the callback hands its call on, $how, ends the gesture '
          'saying another change was made beside it, and its cancel undoes '
          'nothing', () async {
        late final void Function(double value) besideIt;
        final Rig rig = Rig(
          send: (Rig rig, double value) {
            besideIt(value);
            return sendCommand(rig.h.document, value);
          },
        );
        besideIt = beside(rig);
        rig.gesture.update(1);
        await rig.frame();
        expect(
          rig.gesture.error.value,
          changeBeside,
          reason:
              'two calls were handed on where the gesture makes one: one of '
              'them stands beside it, and it is no broken contract',
        );
        expect(rig.gesture.hasEnded, isTrue);
        expect(await rig.gesture.cancel(), isFalse);
        expect(rig.commands, <String>[
          'another.command',
          command,
        ], reason: 'both stand, and no undo is sent');
        expect(
          historyReadsAlone(rig),
          1,
          reason: 'the read before the first call alone: nothing is undone',
        );
      });
    }
  });

  group('a send callback that breaks its contract', () {
    /// A rig whose send callback keeps the contract for its first [kept] calls and, from then on,
    /// lets go until [held] completes before it hands its one call on, or, when [writes] is
    /// false, hands nothing on at all.
    Rig breaking(Completer<void> held, {int kept = 0, bool writes = true}) {
      int sends = 0;
      return Rig(
        send: (Rig rig, double value) async {
          if (sends++ >= kept) {
            await held.future;
            if (!writes) {
              return null;
            }
          }
          return sendCommand(rig.h.document, value);
        },
      );
    }

    test(
      'is refused by name once it has run, and waited for till then: the '
      'gesture ends, and a change made beside it in that wait stands',
      () async {
        final Completer<void> held = Completer<void>();
        final Rig rig = breaking(held)..gesture.update(1);
        await rig.frame();
        expect(
          rig.gesture.error.value,
          isNull,
          reason:
              'what the callback handed on in its first step is named once its '
              'future has completed: only then is it known whether it failed',
        );
        expect(
          rig.gesture.hasEnded,
          isFalse,
          reason: 'the callback is the call in flight: the gesture ends only when it has run',
        );
        expect(
          rig.door.isBurstOpen,
          isTrue,
          reason: 'the burst ends with the callback, not before it',
        );
        expect(
          rig.commands,
          isEmpty,
          reason: 'nothing of the gesture was made',
        );
        await rig.h.document.engine.exec('another.command');
        await settle();
        expect(
          rig.commands,
          <String>['another.command'],
          reason: 'the change beside it, in the stretch the callback waits through, stands',
        );
        held.complete();
        await settle();
        expect(rig.gesture.hasEnded, isTrue);
        expect(rig.door.isBurstOpen, isFalse);
        expect(
          rig.gesture.error.value,
          brokenSend,
          reason:
              'the gesture ends with the refusal of the contract, whatever '
              'the callback did after it',
        );
        expect(
          await rig.gesture.cancel(),
          isFalse,
          reason: 'such an ending is answered as one beside a change, and nothing is taken back',
        );
        expect(
          rig.commands,
          <String>['another.command', command],
          reason: 'the callback\'s late write stands as it was made, and nothing is undone',
        );
      },
    );

    test('is still waited for: what callsAnswered lets go is admitted only '
        'after its late write', () async {
      final Completer<void> held = Completer<void>();
      final Rig rig = breaking(held)..gesture.update(1);
      await rig.frame();
      // What an app keeps behind the gesture's calls: the next edit of its edit turn, let go
      // the moment callsAnswered completes.
      unawaited(
        rig.gesture.callsAnswered.then(
          (_) => rig.h.document.engine.exec('next.edit'),
        ),
      );
      await settle();
      expect(
        rig.commands,
        isEmpty,
        reason:
            'callsAnswered waits for the callback: what it frees admits '
            'nothing while the callback can still write',
      );
      held.complete();
      await settle();
      expect(
        rig.commands,
        <String>[command, 'next.edit'],
        reason: 'the late write stands, and what callsAnswered frees comes after it',
      );
      expect(rig.gesture.error.value, brokenSend);
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.door.isBurstOpen, isFalse);
    });

    test('in a call after the first is waited for too: the gesture settles on '
        'that call, not on the answered call before it', () async {
      final Completer<void> held = Completer<void>();
      final Rig rig = breaking(held, kept: 1)..gesture.update(1);
      await rig.frame();
      expect(
        rig.gesture.error.value,
        isNull,
        reason: 'the first call kept the contract',
      );
      rig.gesture.update(2);
      await rig.frame();
      expect(
        rig.gesture.error.value,
        isNull,
        reason:
            'the second call breaks it, and is named once its callback has run',
      );
      expect(
        rig.gesture.hasEnded,
        isFalse,
        reason:
            'the gesture waits for the call its callback broke the contract in',
      );
      held.complete();
      await settle();
      expect(rig.gesture.error.value, brokenSend);
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.commands, <String>[
        command,
        command,
      ], reason: 'the first call, and the refused callback\'s late write');
    });

    test('is told once its callback has run, while it is still the call in '
        'flight: a listener of the refusal that ends the gesture, or waits for '
        'its calls, is answered after it', () async {
      final Completer<void> held = Completer<void>();
      final Rig rig = breaking(held, kept: 1)..gesture.update(1);
      await rig.frame();
      Future<void>? ending;
      List<String>? commandsWhenTold;
      void toldOfRefusal() {
        if (rig.gesture.error.value == null || ending != null) {
          return;
        }
        commandsWhenTold = rig.commands;
        // What an app does as it is told the gesture failed: it ends the gesture, and gives
        // its edit turn back once the gesture's calls are answered.
        ending = expectLater(rig.gesture.end(), throwsA(brokenSend));
        unawaited(
          rig.gesture.callsAnswered.then(
            (_) => rig.h.document.engine.exec('next.edit'),
          ),
        );
      }

      rig.gesture.error.addListener(toldOfRefusal);
      rig.gesture.update(2);
      await rig.frame();
      expect(
        ending,
        isNull,
        reason: 'nothing is told while the callback can still write',
      );
      held.complete();
      await settle();
      expect(commandsWhenTold, <String>[
        command,
        command,
      ], reason: 'the listener was told once the callback had written');
      expect(
        rig.commands,
        <String>[command, command, 'next.edit'],
        reason:
            'the callsAnswered the listener read is that of the refused call, '
            'and what it frees comes after it',
      );
      expect(rig.gesture.hasEnded, isTrue);
      await ending;
    });

    // What a custom integration that cannot wait does with a failed gesture: it disposes of it
    // from its `error` listener, where it stands. That ends the gesture at once, for that is who
    // a dispose is for — but an end or a cancel awaited beside it must not be answered while the
    // refused callback can still write. The callback hands its one command on only when [held]
    // completes, which no step but the test's own lets through, and the refusal is told after.
    for (final (
          String how,
          Future<Object?> Function(Rig rig) refusedBy,
          Object? answersWith,
        )
        in <(String, Future<Object?> Function(Rig rig), Object?)>[
          ('end', (Rig rig) => rig.gesture.end(), brokenSend),
          (
            'cancel',
            (Rig rig) async {
              await rig.frame();
              return rig.gesture.cancel();
            },
            isFalse,
          ),
        ]) {
      test('a listener of the refusal that disposes of the gesture: its '
          '$how answers only once the refused callback has '
          'written', () async {
        final Completer<void> held = Completer<void>();
        final Rig rig = breaking(held, kept: 1)..gesture.update(1);
        await rig.frame();
        expect(
          rig.gesture.error.value,
          isNull,
          reason: 'the first call kept the contract',
        );
        void toldOfRefusal() {
          if (rig.gesture.error.value == null) {
            return;
          }
          // The integration gives up on the failed gesture where it stands.
          rig.gesture.dispose();
        }

        rig.gesture.error.addListener(toldOfRefusal);
        rig.gesture.update(2);
        // What [how] answers with — or is refused with — and what the gesture had been sent at
        // that moment: the callback is held back until the test lets it through.
        final Future<(Object?, List<String>)> told = refusedBy(rig)
            .then<(Object?, List<String>)>(
              (Object? answered) => (answered, rig.commands),
              onError: (Object failure) => (failure, rig.commands),
            );
        await settle();
        expect(
          rig.gesture.error.value,
          isNull,
          reason: 'nothing is told while the callback can still write',
        );
        expect(rig.commands, <String>[
          command,
        ], reason: 'the refused callback has not written: the test holds it');
        held.complete();
        await settle();
        expect(
          rig.gesture.hasEnded,
          isTrue,
          reason: 'the listener\'s dispose ended the gesture',
        );
        final (Object? answered, List<String> commandsWhenTold) = await told;
        expect(answered, answersWith);
        expect(
          commandsWhenTold,
          <String>[command, command],
          reason:
              'the refused callback had already handed its one command on when '
              '$how was answered: an edit turn given back on $how admits '
              'nothing while the callback can still write',
        );
      });
    }

    // The door counts calls, not callers: the callback's own late write and a change made beside
    // it while it hands nothing on are one change of one kind at one moment, with one history.
    for (final (String what, bool writes, String? beside)
        in <(String, bool, String?)>[
          ('its own late write', true, null),
          (
            'a change made beside it while it hands nothing on',
            false,
            'another.command',
          ),
        ]) {
      test('is weighed alike by a cancel whatever came in its wait, here '
          '$what: nothing is read or undone, and the cancel answers '
          'false', () async {
        final Completer<void> held = Completer<void>();
        final Rig rig = breaking(held, writes: writes)..gesture.update(1);
        await rig.frame();
        final Future<bool> cancelled = rig.gesture.cancel();
        if (beside != null) {
          await rig.h.document.engine.exec(beside);
        }
        await settle();
        // The history as the engine at the pin shows one lone change: its step alone on the state
        // the gesture began at, which one undo would take back.
        rig.stepOnTop('sInTheWait');
        held.complete();
        await settle();
        expect(rig.gesture.error.value, brokenSend);
        expect(
          await cancelled,
          isFalse,
          reason:
              'no count and no history can say whose the change is: it is '
              'no step of the gesture\'s, and the document may not be as it was',
        );
        expect(rig.commands, <String>[
          ?beside,
          if (writes) command,
        ], reason: 'the change stands, and no undo is sent');
        expect(
          historyReadsAlone(rig),
          1,
          reason:
              'the read before the first call alone: the cancel asks the '
              'engine nothing, so nothing of the engine\'s is left unsaid',
        );
        expect(rig.gesture.hasEnded, isTrue);
        expect(rig.door.isBurstOpen, isFalse);
      });
    }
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

    test('by its own check of the parameters, before the call is handed on, '
        'ends the gesture with that refusal, which names the parameter: its '
        'end and its cancel throw it', () async {
      final Rig rig = Rig(
        send: (Rig rig, double value) =>
            sendCommand(rig.h.document, double.nan),
      )..gesture.update(1);
      await rig.frame();
      final Matcher notJson = refusedArgument('params.value is not JSON: NaN');
      expect(
        rig.gesture.error.value,
        notJson,
        reason:
            'the callback handed its one call to the engine before its first '
            'await, and the engine refused it: no broken contract',
      );
      expect(rig.gesture.hasEnded, isTrue);
      expect(rig.commands, isEmpty, reason: 'nothing reached the transport');
      await expectLater(rig.gesture.end(), throwsA(notJson));
      await expectLater(rig.gesture.cancel(), throwsA(notJson));
    });
  });

  group('a refusal', () {
    const NotFoundException refusal = NotFoundException(
      'no layer 9',
      message: 'no layer 9',
    );

    for (final (
          String what,
          Future<void> Function(Rig rig) refuse,
          Matcher endsWith,
        )
        in <(String, Future<void> Function(Rig rig), Matcher)>[
          (
            'of a call by the engine',
            (Rig rig) async {
              rig.h.transport.failure = refusal;
              await rig.frame();
              rig.h.transport.failure = null;
            },
            same(refusal),
          ),
          (
            'at a change made beside the gesture',
            (Rig rig) async {
              await rig.h.document.engine.exec('another.command');
              await rig.frame();
            },
            changeBeside,
          ),
        ]) {
      test('$what is told once the gesture has stopped: a listener of it '
          'finds the gesture no longer live, and a value it gives is not '
          'taken', () async {
        final Rig rig = Rig()..gesture.update(1);
        await rig.frame();
        rig.gesture.update(2);
        ({bool live, double? shown})? told;
        rig.gesture.error.addListener(() {
          final bool live = rig.gesture.isLive;
          rig.gesture.update(9);
          told ??= (live: live, shown: rig.gesture.pending.value);
        });
        await refuse(rig);
        expect(rig.gesture.error.value, endsWith);
        expect(
          told,
          (live: false, shown: 2.0),
          reason:
              'the gesture had stopped taking values when its listeners were '
              'told: the value given then is ignored, as any late one is',
        );
        expect(rig.gesture.hasEnded, isTrue);
      });
    }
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
