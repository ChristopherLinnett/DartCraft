// One gesture over a document: the calls it sends, at most one a frame and one at a time, as one
// burst of the document; the value it shows meanwhile; how it ends, a cancel taking its own step
// back; and the key that makes its calls one undo step. Every controller's drag is one of these.

import 'dart:async';
import 'dart:math';

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart';

import '../generated/edit_commands.dart';
import '../own_words.dart';
import '../state/document_life.dart';
import '../state/document_slice.dart' show tellListeners;
import '../state/effects_document.dart';
import '../state/json_value.dart';
import '../state/reply_parsers.dart';
import 'frame_pacer.dart';

/// What a gesture ends with when a change was made in its document beside it: a refusal this
/// package makes and no answer of the engine — the gesture's own check refuses its next send —
/// naming what stands beside it and what that means.
final CraftException _changeBesideIt = argumentRefusal(
  'another change was made in the document beside the gesture: it sent nothing more',
);

/// What a gesture ends with when its send callback breaks its contract: a refusal of the same
/// kind as the one beside it — this package's own, of a check its weighing no longer takes —
/// naming the contract and how this call missed it.
final CraftException _brokenSend = argumentRefusal(
  'a send callback hands the document\'s engine exactly one command before its '
  'first await: this call did not',
);

/// What a gesture ends with when its send callback breaks its contract and, while the gesture
/// waited for it, hands a change on after the refusal: that refusal again, naming the late
/// change too — the gesture's own to tell, and its own to take back when nothing stands beside
/// it.
final CraftException _brokenSendLate = argumentRefusal(
  'a send callback hands the document\'s engine exactly one command before its '
  'first await: this call did not, and it handed on a change after the refusal',
);

/// Where a gesture stands.
enum _Phase {
  /// It takes values and sends them.
  live,

  /// It takes no more values, and is ending: its last call is answered, a cancel takes its step
  /// back, its burst ends and the document reads again.
  closing,

  /// It has ended, and shows nothing more.
  ended,
}

/// One gesture over a document, such as a drag: many values in, at most one call to the engine a
/// frame, and one value to show meanwhile.
///
/// ```dart
/// final DocumentGesture<double> drag = timeline.beginMove(
///   composition: 1,
///   layers: <int>[4],
///   frameRate: 30,
/// );
/// drag.update(0.5); // on every event of the drag
/// await drag.end(); // on its last event; `drag.cancel()` when it is cancelled
/// ```
///
/// **At most one call a frame, and one at a time.** [update] only keeps the value. As the next
/// frame begins the gesture sends the latest value it was given, and nothing while its call
/// before is unanswered, so an engine slower than the frames is sent fewer calls, never a queue
/// of them. A value equal to the one last sent is not sent again. Between gestures nothing is
/// scheduled: a frame is asked for only while a value waits to be sent.
///
/// **It is one burst of the document.** The gesture opens a burst of its [EffectsDocument] as it
/// is made and ends it however it ends, so the slices of a big composition are read once, when
/// the gesture is over, and every other slice after every call.
///
/// **What to show meanwhile is [pending].** A slice lags a call by a read round, so a view that
/// follows a gesture shows [pending] while it holds a value and the slice otherwise. [pending]
/// holds a value from the first [update] until the gesture has ended and a round has read every
/// slice, the ones over the document's `heavyReadLength` among them, which waits for every other
/// burst of the document to end: once it is `null` again the slices are the truth.
///
/// **Whoever holds it ends it in one of three ways,** and each ends the burst:
///
/// - [end], on the last event: the last value is sent first, without waiting for a frame;
/// - [cancel]: the value not sent yet is dropped, and the gesture's own undo step is taken back,
///   so the document is as it was when the gesture began;
/// - [dispose], which the controller that made it calls when it is disposed of, and which the
///   gesture does itself when its document ends, by its dispose or by a shut down asked of its
///   engine: nothing more is sent and nothing is waited for, and what the engine took stays;
///   [callsAnswered] completes once what it had sent has been answered.
///
/// **A call the engine refuses ends the gesture too,** and its burst. [error] holds the typed
/// error from then on, and [end] and [cancel] throw it, so it reaches whoever ends the gesture.
///
/// **From the moment a gesture is made until it ends, the document is the gesture's.** What a
/// gesture sends is worked out from what the document held when the gesture began; a call that
/// can change the document made beside it, through the same document — the very calls [cancel]
/// counts — makes every value the gesture has not sent yet a writing-over of a change the
/// gesture did not make. So the gesture sends nothing more once such a change is made: its next
/// send, the first included, is not made, and the gesture ends with an [InvalidParamsException]
/// saying another change was made beside it — this package's own refusal of what its check no
/// longer takes, not an answer of an engine that was sent nothing. A [cancel] that meets such an
/// ending answers `false` and undoes nothing, as it answers a change it finds beside a live
/// gesture: the change stands, and the gesture has nothing of its own above it to take back.
/// This weighing is one step with the sending it weighs: Dart runs a send callback to its first
/// await, the door counts a change as it is handed on, and the gesture weighs what the document
/// holds the moment the callback has been called — nothing can land beside the gesture between a
/// hand and a weigh that have no await between them. A send callback therefore hands its one
/// command to the document's engine before its first await. A callback that awaits first breaks
/// that contract: the gesture is refused of it at once, with a refusal of the same kind naming
/// the contract, and the callback is still awaited — the gesture's ending waits for the
/// callback's own future to complete, and [callsAnswered] with it, so nothing waiting on the
/// gesture's end is told it has ended while its callback can still write. What such a callback
/// hands on after its refusal is the gesture's to tell: the refusal the gesture ends with names
/// it, and a [cancel] that reaches such an ending takes that change back as the gesture's own
/// step when nothing was made beside it in the wait — one undo takes such a change back alone —
/// and answers `false`, as for any ending beside a change, when something was.
///
/// **One undo step.** A gesture's calls carry one key, from [undoStepKey], which the engine folds
/// into one undo step: see there for what the engine keeps to it.
final class DocumentGesture<T extends Object> {
  /// A gesture over [document] that sends each value with [send], paced by [frames].
  ///
  /// [send] makes one call to the engine through [document]'s engine and completes when it is
  /// answered. It hands that call to the engine before its first await — Dart runs it to that
  /// await, and the gesture weighs its sending as one step with its handing on. A callback that
  /// awaits first breaks this contract: the gesture refuses it with a typed error naming it,
  /// still awaits it, and the refusal the gesture ends with names any change it hands on after
  /// its refusal.
  /// It is called with the latest value, never while a call of this gesture is
  /// unanswered, and it is handed nothing after a change is made in [document] beside the gesture:
  /// see the class doc's rule. It answers what the call was answered with to say: the engine's own
  /// words of a warning, or `null` when the call said nothing; what the gesture answers with at
  /// its end is [end]'s to say.
  ///
  /// [from], when given, is the value the gesture starts from, which the document holds already:
  /// a first value equal to it is not sent, and a cancel shows it while it ends. [fit], when
  /// given, makes the value to show and to send of each value [update] is given, as a drag of
  /// layers keeps to whole frames.
  ///
  /// A gesture made over a document that has ended is born ended.
  DocumentGesture(
    EffectsDocument document, {
    required this._send,
    this._frames = FramePacer.scheduler,
    T? from,
    this._fit,
  }) : _document = document,
       _from = from,
       _sent = from,
       _documentEnded = DocumentLife.hasEnded(document),
       _changesAtStart = DocumentLife.changesMade(document) {
    if (_documentEnded.value) {
      _phase = _Phase.ended;
      _burstEnd.complete();
      _settled.complete();
      _burst = _burstEnd.future;
      return;
    }
    _burst = document.burst<void>(() => _burstEnd.future);
    _documentEnded.addListener(dispose);
  }

  /// A key for the `merge` parameter of the calls one gesture sends, which no other gesture made
  /// by this run of the app has.
  ///
  /// The engine makes one undo step of consecutive changes that carry the same key, so one undo
  /// takes back a whole gesture. What it keeps to, as the engine at the pinned commit answers:
  ///
  /// - the key is text; a key that is not, `true` for one, is taken with no refusal and folds
  ///   nothing;
  /// - a read between two calls leaves the step open, a round of the document's among them;
  /// - any other change between two calls closes it, an undo too: the calls after it are a step
  ///   of their own;
  /// - a call that changes nothing makes no step, and a gesture whose calls end where they began
  ///   leaves a step that changes nothing.
  ///
  /// The key holds a number drawn once for this run, so a gesture made after a hot restart, which
  /// the engine outlives, never folds into one made before it.
  static String undoStepKey() => 'effects_dart.$_run.${++_keysMade}';

  static final String _run = Random().nextInt(0x100000000).toRadixString(16);
  static int _keysMade = 0;

  final EffectsDocument _document;
  final Future<String?> Function(T value) _send;
  final FramePacer _frames;
  final T Function(T value)? _fit;
  final ValueListenable<bool> _documentEnded;

  /// The value the gesture started from, when it was given one.
  final T? _from;

  final ValueNotifier<T?> _pending = ValueNotifier<T?>(null);
  final ValueNotifier<CraftException?> _error = ValueNotifier<CraftException?>(
    null,
  );

  /// What ends the burst the gesture holds open.
  final Completer<void> _burstEnd = Completer<void>();

  /// What completes when the gesture has ended.
  final Completer<void> _settled = Completer<void>();

  /// The burst, which has ended once the document was told so.
  late final Future<void> _burst;

  _Phase _phase = _Phase.live;

  /// Whether the gesture is ending by its [cancel].
  bool _cancelling = false;

  /// Whether a [cancel] left the document as it was when the gesture began.
  bool _restored = false;

  /// The value last handed to [_send], or the one the gesture started from.
  T? _sent;

  /// Whether [pending] holds a value [_send] was not handed yet.
  bool _unsent = false;

  /// Whether a call is unanswered.
  bool _inFlight = false;

  /// The last call made, which has completed once it was answered.
  Future<void>? _flight;

  /// The last call the gesture sent to change the document, a cancel's undo among them, which has
  /// completed once it was answered or refused.
  Future<void>? _lastCall;

  /// What takes back the frame that was asked for, or `null` when none is.
  void Function()? _takeBackFrame;

  /// The id of the history's state as the gesture's first call was made, or `null` while it has
  /// made none: what a cancel takes the history back to.
  String? _startedAt;

  /// How many calls that can change the document had been made through its engine when the
  /// gesture was made. A call made beside the gesture is one made from that moment on, before
  /// the first send or between sends: the gesture did not make it, and a cancel cannot take it
  /// back.
  final int _changesAtStart;

  /// How many calls the gesture has handed to [_send].
  int _sends = 0;

  int _answered = 0;

  /// What an [end] answers with: the words the last call that was answered was answered with to
  /// say, which the engine answers of a call it warns of and `null` answers of one it does not.
  /// A [cancel] or a [dispose] settles it to `null` for good, as it ends the gesture: an edit
  /// taken back, or one given up, has nothing to say at an end, and nothing answered later can
  /// put words back.
  String? _lastSaid;

  /// The value the gesture shows: the latest it was given, as its `fit` made it, from the first
  /// [update] until the gesture has ended and the document has read every slice, and `null`
  /// before and after, when the slices are the truth. A gesture that is cancelled shows the value
  /// it last sent while it ends, and the value it started from once its step is taken back.
  ValueListenable<T?> get pending => _pending;

  /// What a call of the gesture was refused with, or the refusal with which it stopped sending
  /// for a change made beside it, or `null` when neither: the engine's typed error, the
  /// transport's, or an [InternalErrorException] for a call that failed with anything else. A
  /// gesture that holds one has ended or is ending; [end] throws it, and so does [cancel] — its
  /// own refusals excepted: that of a change made beside the gesture, which [cancel] answers
  /// `false`, and that of a send whose callback broke its contract, which [cancel] answers
  /// `false` too — or `true` when the refused callback's late change stood alone and its undo
  /// left the document as it was.
  ValueListenable<CraftException?> get error => _error;

  /// Completes once every call the gesture has sent so far to change the document has been
  /// answered or refused, a cancel's undo among them, and at once while none is out. A gesture
  /// refused of a send callback that broke its contract waits here for that callback's own
  /// future too: a change it hands on after its refusal stands made before this completes. A gesture that
  /// has ended sends none after it, however it ended, so from its end on this is when nothing it
  /// sent is left with the engine: what an app waits for that keeps anything back until then, as an
  /// editor keeps its turn to change the document, after a [dispose] too, which waits for nothing
  /// itself.
  Future<void> get callsAnswered => _lastCall ?? Future<void>.value();

  /// Whether the gesture takes values: `true` from its making until [end], [cancel] or [dispose],
  /// a call the engine refuses, or a change made beside it, after which it sends nothing more.
  bool get isLive => _phase == _Phase.live;

  /// Whether the gesture has ended for good: its burst has ended, and it shows and sends nothing
  /// more.
  bool get hasEnded => _phase == _Phase.ended;

  /// How many calls of the gesture the engine has answered. While it is 0 the gesture has changed
  /// nothing; above 0 it has made one undo step, unless every call left the document as it was or
  /// a [cancel] took the step back.
  int get answered => _answered;

  /// Gives the gesture its latest [value], which [pending] shows at once and the next frame
  /// sends, unless a later one replaces it first. A gesture that is no longer live ignores it, so
  /// an event that arrives late does no harm.
  void update(T value) {
    if (_phase != _Phase.live) {
      return;
    }
    final T Function(T value)? fit = _fit;
    final T shown = fit == null ? value : fit(value);
    _unsent = !jsonEquals(shown, _sent);
    _show(shown);
    if (_phase != _Phase.live) {
      // A listener ended the gesture as it was shown the value.
      return;
    }
    if (_unsent) {
      _askForFrame();
    } else {
      _takeBackFrameAsk();
    }
  }

  /// Ends the gesture on its last event: the latest value is sent if it was not yet, without
  /// waiting for a frame, since an app that leaves the screen is given none; the burst ends; and
  /// the document reads again. It completes once [pending] is `null` again.
  ///
  /// Throws the [CraftException] the gesture ended with: one its calls were refused with, this
  /// last one or one before it, or the saying that another change was made beside it. The slices
  /// are true all the same: the round has read what the engine holds.
  ///
  /// It answers the last thing a call of the gesture was answered with to say: the engine's own
  /// words of it, or `null` when the last call that was answered said nothing. An end that
  /// follows a [cancel] or a [dispose] answers `null` however its calls were answered: the edit
  /// those words stood for was taken back or given up, and is this gesture's no longer.
  Future<String?> end() async {
    await _close(sendLast: true);
    return _lastSaid;
  }

  /// Ends the gesture and takes back what it changed: a value that was not sent yet is dropped,
  /// the call in flight is let be answered, and then the gesture's own undo step is taken back
  /// with one undo; the burst ends, and the document reads again. It completes once [pending] is
  /// `null` again, and answers whether the document is as it was when the gesture began.
  ///
  /// The engine says which step is the gesture's by its history, read before the gesture's first
  /// call and again now:
  ///
  /// - a gesture that sent nothing made no step, and nothing is read or undone: `true`;
  /// - a gesture whose calls all left the document as it was, with no call but its own made
  ///   through the document meanwhile, made no step, and nothing is undone: `true`;
  /// - a gesture whose step stands on the state it began from, with no call but its own made
  ///   through the document meanwhile, has that step undone: `true`;
  /// - a gesture beside which another call was made through the document's engine undoes nothing:
  ///   `false`, and the slices then hold what the engine holds. An undo could take back that
  ///   call's step instead of the gesture's or with it, and the engine gives a state's id again
  ///   once the state that held it is gone, so after such a call, one that opened a project among
  ///   them, the history may show the state the gesture began at with nothing of the gesture's
  ///   left. A change made some other way, through another holder of the engine or by a background
  ///   task that lands, is seen only when its step stands on the gesture's own; one that replaces
  ///   the history is not seen, and the gesture may take its step for its own.
  ///
  /// The step taken back stays in the engine's history as the one a redo brings back, and becomes
  /// a branch of it with the next change: the engine has no call that drops a step. A gesture that
  /// has already ended, by [end], by [dispose] or by a call the engine refused, is not taken back:
  /// `false`, or the refusal thrown. A gesture that ended for a change made beside it answers
  /// `false` too, and tells nothing: such an ending is what this answer weighs, not a refusal to
  /// throw back; its `error` says it was made. A gesture that is ending because a send callback
  /// broke its contract is weighed the same way once that callback has run: the change it handed
  /// on after its refusal is the gesture's own step when nothing was made beside it in the wait,
  /// and one undo takes such a change back alone — `true`; when something was made beside it,
  /// one undo could take that step instead, and the cancel answers `false` as it does beside
  /// any change.
  ///
  /// Throws the [CraftException] a call of the gesture was refused with, the reads and the undo
  /// of the cancel among them.
  Future<bool> cancel() async {
    if (_phase == _Phase.live ||
        (_phase == _Phase.closing &&
            (identical(_error.value, _brokenSend) ||
                identical(_error.value, _brokenSendLate)))) {
      // A cancel that finds the gesture refusing a send for its breach is the gesture's own
      // ending too: the refused callback's late change, should it come, is for this cancel to
      // weigh as the gesture's own step.
      _cancelling = true;
    }
    try {
      await _close(sendLast: false);
    } on CraftException catch (failure) {
      if (!identical(failure, _changeBesideIt) &&
          !identical(failure, _brokenSend) &&
          !identical(failure, _brokenSendLate)) {
        rethrow;
      }
      // The gesture stopped at a change made beside it, or at a send callback that awaited
      // before handing its one command on. All are refusals this package makes of what its
      // weighing no longer takes, and such an ending is what a cancel weighs when it is there
      // in time to answer for itself: the change beside it stands and the cancel answers
      // `false`, and where the refused callback handed its own change on with nothing beside
      // it, the cancel took that step back and answers `true`. Such an end is answered, not
      // thrown back at the ending.
    }
    return _restored;
  }

  /// Ends the gesture at once, for whoever cannot wait: nothing more is sent, what the engine has
  /// taken stays, the burst ends, [pending] turns `null` and no round is waited for. A call that
  /// is out then is still answered, which [callsAnswered] tells. The controller that made the
  /// gesture calls it when it is disposed of, and the gesture calls it itself when its document
  /// ends. A gesture that has ended ignores it.
  void dispose() {
    if (_phase == _Phase.ended) {
      return;
    }
    // Whatever a call was answered with stood for an edit this is giving up, not one it
    // ends: the gesture has nothing to say afterwards, and nothing answered later says it.
    _lastSaid = null;
    _takeBackFrameAsk();
    _finish();
  }

  Future<void> _close({required bool sendLast}) async {
    if (_phase == _Phase.live) {
      _phase = _Phase.closing;
      _takeBackFrameAsk();
      if (!sendLast) {
        _unsent = false;
        _show(_sent);
      }
      unawaited(_settle());
    }
    await _settled.future;
    final CraftException? failure = _error.value;
    if (failure != null) {
      throw failure;
    }
  }

  /// Brings a gesture that takes no more values to its end: the call in flight is answered, the
  /// value still unsent is sent, a cancel takes the gesture's step back, the burst ends, and a
  /// round that started after it has read every slice.
  Future<void> _settle() async {
    try {
      await _flight;
      if (_phase == _Phase.closing && _unsent && _error.value == null) {
        _sendLatest();
        await _flight;
      }
      if (_phase != _Phase.closing) {
        return;
      }
      if (_cancelling) {
        // The words a call was answered with stood for the edit this takes back, or one
        // lost beside it: an end that follows a cancel answers nothing, undo or no undo.
        _lastSaid = null;
        if (_error.value == null || identical(_error.value, _brokenSendLate)) {
          // Beside the refusal of a late-handed change, the take-back weighs that change as
          // the gesture's own: it undoes it when nothing stands beside it, and answers `false`
          // and takes nothing back when a change came beside it in the wait.
          _restored = await _takeBack();
          if (_phase != _Phase.closing) {
            return;
          }
          if (_restored && _from != null) {
            _show(_from);
          }
        }
      }
      _endBurst();
      // The burst has ended for the document only once this completes, and the round asked for
      // after it is one no burst of this gesture holds back.
      await _burst;
      if (_phase == _Phase.closing &&
          await _document.refresh() == RefreshOutcome.leftForBurst &&
          _phase == _Phase.closing) {
        // Another burst holds back the read of a slice over the budget, which may be one this
        // gesture changed: it is no truth until that burst has ended and a round has read it.
        await Future.any(<Future<void>>[
          DocumentLife.everythingRead(_document),
          _settled.future,
        ]);
      }
    } finally {
      if (_phase == _Phase.closing) {
        _finish();
      }
    }
  }

  /// Takes the gesture's own undo step back when the history shows it is the one on top and no
  /// call but the gesture's own was made meanwhile, and answers whether the document is as
  /// it was when the gesture began. Never throws: what it is refused with is the gesture's error.
  Future<bool> _takeBack() async {
    final String? startedAt = _startedAt;
    if (startedAt == null) {
      // Nothing was ever sent: there is no step to take back, and the document is as it was
      // unless some other call was made beside the gesture.
      return DocumentLife.changesMade(_document) == _changesAtStart;
    }
    try {
      final HistoryAnswer now = await DocumentLife.history(_document);
      if (_phase != _Phase.closing) {
        return false;
      }
      // Counted before either id is compared, and as the undo is handed on, with nothing in
      // between: a call made after the reading reaches the engine after the undo. The engine gives
      // a state's id again once the state that held it is gone, so after another call, one that
      // opened a project among them, the state on top may hold the id the gesture began at with
      // nothing of the gesture's left. Only the gesture's own calls keep every state the ids name.
      if (DocumentLife.changesMade(_document) != _changesAtStart + _sends) {
        return false;
      }
      if (now.current == startedAt) {
        // Every call left the document as it was, so the engine made no step to take back.
        return true;
      }
      if (now.previous != startedAt) {
        return false;
      }
      await _making(_document.engine.edit.undo());
      return true;
    } on CraftException catch (failure) {
      _fail(failure);
      return false;
    }
  }

  void _finish() {
    _phase = _Phase.ended;
    _documentEnded.removeListener(dispose);
    _endBurst();
    _show(null);
    _settled.complete();
  }

  void _endBurst() {
    if (!_burstEnd.isCompleted) {
      _burstEnd.complete();
    }
  }

  void _show(T? value) => tellListeners(() => _pending.value = value);

  void _askForFrame() {
    if (_takeBackFrame == null && !_inFlight) {
      _takeBackFrame = _frames.nextFrame(_onFrame);
    }
  }

  void _takeBackFrameAsk() {
    final void Function()? takeBack = _takeBackFrame;
    _takeBackFrame = null;
    if (takeBack != null) {
      takeBack();
    }
  }

  void _onFrame() {
    _takeBackFrame = null;
    // Nothing else needs asking of a frame that comes late or unasked: a gesture that was
    // cancelled or refused has no value waiting, and one that has ended holds none to send.
    if (_unsent && !_inFlight) {
      _sendLatest();
    }
  }

  void _sendLatest() {
    final T? value = _pending.value;
    _unsent = false;
    if (value != null) {
      final T? before = _sent;
      _sent = value;
      _inFlight = true;
      _flight = _making(_call(value, before));
    }
  }

  /// Keeps [call] as the last call the gesture made, which [callsAnswered] waits for, and answers
  /// it as it is.
  Future<R> _making<R>(Future<R> call) {
    // What the call answers, or is refused with, is its caller's: here it counts only that the
    // engine has answered it.
    _lastCall = call.then<void>((_) {}, onError: (Object _) {});
    return call;
  }

  /// Makes one call with [value], and never throws: what it is refused with ends the gesture.
  ///
  /// Before its first call the gesture reads where the history stands, which is what a cancel
  /// takes it back to. A gesture that was cancelled or disposed of while that read was answered
  /// sends nothing, and the value it last sent is [before] again. A gesture makes no call at all
  /// once a change has been made beside it: the class doc's rule.
  Future<void> _call(T value, T? before) async {
    try {
      if (_startedAt == null) {
        final String startedAt = (await DocumentLife.history(_document))
            .current;
        if (_cancelling || _phase == _Phase.ended) {
          _sent = before;
          if (_phase == _Phase.closing) {
            _show(before);
          }
          return;
        }
        _startedAt = startedAt;
      }
      if (DocumentLife.changesMade(_document) != _changesAtStart + _sends) {
        // A change was made beside the gesture — since its last send, or since it was made.
        // What it would send now was worked out from what the document held before that change,
        // and writing it would write over a change the gesture did not make. It sends nothing
        // more; see the class doc.
        _refused(_changeBesideIt);
        return;
      }
      _sends++;
      // A send callback hands its one command to the document's engine before its first
      // await; Dart runs a callback synchronously to that await, and the door counts a change
      // the moment it is handed on. So the same weighing stands here, where the call has been
      // made and returns: it is one step with the handing, since nothing can land between a
      // hand and a weigh with no await in between, and what the document holds is exactly what
      // this call has made of it. A callback that awaited before it handed anything on has
      // broken its contract — that await is the stretch a change beside the gesture could
      // otherwise be written over unseen, which is what the class doc's rule is for. The
      // gesture refuses it here and now, saying so, and awaits it still: its answer is no
      // one's to say and its failure no one's to hear, and its call is not counted among the
      // gesture's answered calls, but this call ends only when its future does, and behind
      // this call the gesture's settling waits, and callsAnswered with it — nothing waiting
      // on the gesture's end is told it has ended while this callback can still write. What
      // is handed on after the refusal is the gesture's to tell: a change that comes during
      // this wait is named in the refusal the gesture ends with.
      final Future<String?> saying = _send(value);
      if (DocumentLife.changesMade(_document) != _changesAtStart + _sends) {
        final int changesWhenRefused = DocumentLife.changesMade(_document);
        _refused(_brokenSend);
        await saying.then((String? _) {}, onError: (Object _) {});
        if (DocumentLife.changesMade(_document) != changesWhenRefused &&
            identical(_error.value, _brokenSend)) {
          tellListeners(() => _error.value = _brokenSendLate);
        }
        return;
      }
      final String? said = await saying;
      if (_phase != _Phase.ended) {
        // An ending has already said what the gesture answers with at its end; an
        // answer that lands after one belongs to no ending of this gesture.
        _lastSaid = said;
      }
      _answered++;
    } on CraftException catch (failure) {
      _refused(failure);
    } on Object catch (error) {
      // A transport answers with a CraftException and nothing else, so this is a fault of the
      // code that sends: it is typed all the same, so that no failure of a gesture reaches an
      // app untyped.
      _refused(failedUntyped('a gesture\'s call', error));
    } finally {
      _inFlight = false;
    }
    if (_phase == _Phase.live && _unsent) {
      _askForFrame();
    }
  }

  /// Keeps [failure] as the gesture's error, unless it holds one already.
  void _fail(CraftException failure) {
    if (_error.value == null) {
      tellListeners(() => _error.value = failure);
    }
  }

  void _refused(CraftException failure) {
    _fail(failure);
    if (_phase == _Phase.live) {
      _phase = _Phase.closing;
      _takeBackFrameAsk();
      _unsent = false;
      // The settling waits on the call the gesture last made, and a refusal told from inside
      // a call is told before that call has been made and stands as the gesture's last: the
      // ask lands one microtask on, by which time it stands, and the settling waits on it —
      // a callback refused for its breach is not through until its own future is.
      unawaited(Future<void>.microtask(_settle));
    }
  }
}
