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
///   [callsAnswered] completes once what it had sent has been answered, and [callsRead] once the
///   document has read what came of it.
///
/// **A call the engine refuses ends the gesture too,** and its burst. [error] holds the typed
/// error from then on, and [end] and [cancel] throw it, so it reaches whoever ends the gesture.
///
/// **One undo step.** A gesture's calls carry one key, from [undoStepKey], which the engine folds
/// into one undo step: see there for what the engine keeps to it.
final class DocumentGesture<T extends Object> {
  /// A gesture over [document] that sends each value with [send], paced by [frames].
  ///
  /// [send] makes one call to the engine through [document]'s engine and completes when it is
  /// answered. It is called with the latest value, never while a call of this gesture is
  /// unanswered. It answers what the call was answered with to say: the engine's own words of a
  /// warning, or `null` when the call said nothing; what the gesture answers with at its end is
  /// [end]'s to say.
  ///
  /// [from], when given, is the value the gesture starts from, which the document holds already:
  /// a first value equal to it is not sent, and a cancel shows it while it ends. [fit], when
  /// given, makes the value to show and to send of each value [update] is given, as a drag of
  /// layers keeps to whole frames.
  ///
  /// [held], when given, is the gesture's one read of what the engine holds of its value, for a
  /// gesture whose calls the engine can stop short of the value they send. The gesture reads it
  /// before its first call, beside the history a cancel goes back to, so a gesture cancelled or
  /// disposed of before both are answered sends nothing, and what that read fails with ends the
  /// gesture as a refused call does. It reads it again once each call is answered and counted,
  /// unless the gesture is cancelled or disposed of by then: [pending] shows what that read
  /// answers in place of the value the call sent, while that is the latest value given. That read
  /// says what the engine made of a call it took and is no part of the call, which stays answered
  /// whatever the read answers. What it fails with ends the gesture as a refused call does, unless
  /// the gesture was cancelled or disposed of by the time it fails: a cancel then takes the
  /// gesture's step back as any cancel does, and a gesture disposed of holds no error from it.
  ///
  /// A gesture made over a document that has ended is born ended.
  DocumentGesture(
    EffectsDocument document, {
    required this._send,
    this._frames = FramePacer.scheduler,
    T? from,
    this._fit,
    this._held,
  }) : _document = document,
       _from = from,
       _sent = from,
       _documentEnded = DocumentLife.hasEnded(document) {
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
  final Future<T> Function()? _held;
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

  /// Whether the gesture was cancelled, or has ended, as a dispose ends it while a call is out.
  bool get _cancelledOrDisposed => _cancelling || _phase == _Phase.ended;

  /// Whether a [cancel] left the document as it was when the gesture began.
  bool _restored = false;

  /// The value last handed to [_send], or the one the gesture started from.
  T? _sent;

  /// Whether [pending] holds a value [_send] was not handed yet.
  bool _unsent = false;

  /// What [_held] read once the call that sent [_sent] was answered, or `null` until it is.
  T? _heldAfterSent;

  /// Whether a call is unanswered.
  bool _inFlight = false;

  /// The last call made, which has completed once it was answered.
  Future<void>? _flight;

  /// The last call the gesture sent to change the document, a cancel's undo among them, which has
  /// completed once it was answered or refused.
  Future<void>? _lastCall;

  /// How many of the calls kept as [_lastCall] are unanswered: none once [callsAnswered] has
  /// completed, as long as the gesture makes no other call.
  int _unanswered = 0;

  /// The document's read of what came of the gesture's calls, once it was asked for.
  Future<void>? _read;

  /// What takes back the frame that was asked for, or `null` when none is.
  void Function()? _takeBackFrame;

  /// The id of the history's state as the gesture's first call was made, or `null` while it has
  /// made none: what a cancel takes the history back to.
  String? _startedAt;

  int _answered = 0;

  /// What an [end] answers with: the words the last call that was answered was answered with to
  /// say, which the engine answers of a call it warns of and `null` answers of one it does not.
  /// A [cancel] or a [dispose] settles it to `null` for good, as it ends the gesture: an edit
  /// taken back, or one given up, has nothing to say at an end, and nothing answered later can
  /// put words back.
  String? _lastSaid;

  /// The value the gesture shows: the latest it was given, as its `fit` made it, from the first
  /// [update] until the gesture has ended and the document has read every slice, and `null`
  /// before and after, when the slices are the truth. Once the call that sent the latest value is
  /// answered, a gesture given `held` shows what that reads the engine holds instead. A gesture
  /// that is cancelled shows the value it last sent while it ends, or what the engine held of it,
  /// and the value it started from once its step is taken back.
  ValueListenable<T?> get pending => _pending;

  /// What a call of the gesture was refused with, or a read of its `held` that ended it as
  /// [DocumentGesture.new] says, or `null` when none was: the engine's typed error, the
  /// transport's, or an [InternalErrorException] for one that failed with anything else. A gesture
  /// one was refused for has ended, and [end] and [cancel] throw the same error. A failure that
  /// lands after a [dispose] is not kept: the gesture has given its calls up.
  ValueListenable<CraftException?> get error => _error;

  /// Completes once every call the gesture has sent so far to change the document has been
  /// answered or refused, a cancel's undo among them, and at once while none is out. A gesture that
  /// has ended sends none after it, however it ended, so from its end on this is when nothing it
  /// sent is left with the engine, after a [dispose] too, which waits for nothing itself. What the
  /// document has read of those calls is [callsRead]'s to tell.
  Future<void> get callsAnswered => _lastCall ?? Future<void>.value();

  /// Completes once the document has read what came of every call the gesture sent: once the
  /// gesture has ended, however it ended, and [callsAnswered] has completed, a round asked for
  /// after that has read every slice that is listened to, the ones over the document's
  /// `heavyReadLength` among them, which waits for every other burst of the document to end; or
  /// the document has ended, after which nothing is read. Asked of a gesture that is live, it
  /// waits for the gesture's end too.
  ///
  /// The gesture asks for that round once: as it settles after [end], [cancel] or a call the
  /// engine refuses, or, where a [dispose] ended it before it had asked, when this is first asked
  /// for. However often this is asked, it answers that one read. [end] and [cancel] complete only
  /// once it has read, unless a [dispose] ends the gesture before then. It is what an app waits for
  /// that keeps anything back until the document shows what the gesture did, as an editor keeps its
  /// turn to change the document, after a [dispose] too.
  Future<void> get callsRead => _read ??= _readWhatCameOfIt();

  /// Whether the gesture takes values: `true` from its making until [end], [cancel] or [dispose],
  /// or a call the engine refuses.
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
    _show(_unsent ? shown : _heldAfterSent ?? shown);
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
  /// Throws the [CraftException] a call of the gesture was refused with, this last one or one
  /// before it. The slices are true all the same: the round has read what the engine holds.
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
  /// The engine's history says which step is the gesture's. It is read before the gesture's first
  /// call and again now, and the engine never gives a state's id to another state:
  ///
  /// - a gesture that sent nothing made no step, and nothing is read or undone: `true`;
  /// - a gesture whose history stands at the state it began at has nothing to take back, whether
  ///   its calls left the document as it was or its step was taken back meanwhile: `true`;
  /// - a gesture whose history stands one step on from the state it began at has that step undone:
  ///   `true`. The undo names the state this read found the history at, and the engine refuses it,
  ///   changing nothing, when the history has moved on from that state by the time the undo
  ///   reaches it: the cancel then throws that refusal;
  /// - a gesture whose history stands anywhere else undoes nothing: `false`, and the slices then
  ///   hold what the engine holds. Another step stands between the state the gesture began at and
  ///   the one the history stands at, or the history no longer holds that state.
  ///
  /// The history says where a step stands and not whose it is: where the gesture's calls made no
  /// step and another call made one on the state the gesture began at, that step is the one taken
  /// back.
  ///
  /// The step taken back stays in the engine's history as the one a redo brings back, and becomes
  /// a branch of it with the next change: the engine has no call that drops a step. A gesture that
  /// has already ended, by [end], by [dispose] or by a call the engine refused, is not taken back:
  /// `false`, or the refusal thrown.
  ///
  /// Throws the [CraftException] a call of the gesture was refused with, the reads and the undo
  /// of the cancel among them.
  Future<bool> cancel() async {
    if (_phase == _Phase.live) {
      _cancelling = true;
    }
    await _close(sendLast: false);
    return _restored;
  }

  /// Ends the gesture at once, for whoever cannot wait: nothing more is sent, what the engine has
  /// taken stays, the burst ends, [pending] turns `null` and no round is waited for. A call that
  /// is out then is still answered, which [callsAnswered] tells, and [callsRead] once the document
  /// has read what came of it. The controller that made the gesture calls it when it is disposed
  /// of, and the gesture calls it itself when its document ends. A gesture that has ended ignores
  /// it.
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
        _show(_heldAfterSent ?? _sent);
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
  /// value still unsent is sent, a cancel takes the gesture's step back, the burst ends, and the
  /// document reads what came of the calls ([callsRead]).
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
        if (_error.value == null) {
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
      await callsRead;
    } finally {
      if (_phase == _Phase.closing) {
        _finish();
      }
    }
  }

  /// Waits for the gesture's end and its calls' answers, asks the document for a round, and waits
  /// until a round has read every slice: the read [callsRead] answers. Never throws.
  Future<void> _readWhatCameOfIt() async {
    // The burst has ended for the document only once this completes, and a gesture that has ended
    // sends nothing more: the round asked for after it, and after the answer of every call, is
    // one no burst of this gesture holds back. Where every call is answered already, as when the
    // gesture settles, nothing is awaited between the two, so the round asked for joins the one
    // the burst's end asks for rather than making another after it.
    await _burst;
    if (_unanswered > 0) {
      await callsAnswered;
    }
    if (await _document.refresh() == RefreshOutcome.leftForBurst) {
      // Another burst holds back the read of a slice over the budget, which may be one this
      // gesture changed: it is no truth until that burst has ended and a round has read it.
      await DocumentLife.everythingRead(_document);
    }
  }

  /// Takes the gesture's own undo step back when the history shows it on top of the state the
  /// gesture began at, naming the state on top as the one the undo expects, and answers whether
  /// the document is as it was when the gesture began. Never throws: what it is refused with is
  /// the gesture's error.
  Future<bool> _takeBack() async {
    final String? startedAt = _startedAt;
    if (startedAt == null) {
      return true;
    }
    try {
      final HistoryAnswer now = await DocumentLife.history(_document);
      if (_phase != _Phase.closing) {
        return false;
      }
      if (now.current == startedAt) {
        // The document is in the state the gesture began at, which no other state shares an id
        // with: there is no step to take back.
        return true;
      }
      if (now.previous != startedAt) {
        return false;
      }
      // A call that reaches the engine between this read and the undo moves the history on from
      // the state the read found, and the engine then refuses the undo, changing nothing.
      await _making(_document.engine.edit.undo(expect: now.current));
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
      _heldAfterSent = null;
      _inFlight = true;
      _flight = _making(_call(value, before));
    }
  }

  /// Keeps [call] as the last call the gesture made, which [callsAnswered] waits for, and answers
  /// it as it is.
  Future<R> _making<R>(Future<R> call) {
    // What the call answers, or is refused with, is its caller's: here it counts only that the
    // engine has answered it.
    void answered(Object? _) => _unanswered--;
    _unanswered++;
    _lastCall = call.then<void>(answered, onError: answered);
    return call;
  }

  /// Makes one call with [value], and never throws: what it is refused with ends the gesture, and
  /// so does what a read of `held` fails with, where [DocumentGesture.new] says it does.
  ///
  /// Before its first call the gesture reads where the history stands, which is what a cancel
  /// takes it back to, and what `held` reads. A gesture that was cancelled or disposed of while
  /// those reads were answered sends nothing, and the value it last sent is [before] again. Once
  /// the call is answered and counted, `held` is read again by a gesture that is neither.
  Future<void> _call(T value, T? before) async {
    try {
      if (_startedAt == null) {
        final String startedAt = (await DocumentLife.history(_document))
            .current;
        await _held?.call();
        if (_cancelledOrDisposed) {
          _sent = before;
          if (_phase == _Phase.closing) {
            _show(before);
          }
          return;
        }
        _startedAt = startedAt;
      }
      final String? said = await _send(value);
      if (_phase != _Phase.ended) {
        // An ending has already said what the gesture answers with at its end; an
        // answer that lands after one belongs to no ending of this gesture.
        _lastSaid = said;
      }
      _answered++;
      if (_held case final Future<T> Function() held
          when !_cancelledOrDisposed) {
        // A gesture that is cancelled shows the value it started from once its step is taken
        // back, and one that is disposed of shows nothing, so neither has a use for the read.
        final T now;
        try {
          now = await held();
        } on Object {
          // The call landed, and the read only says what the engine made of it: a cancel or a
          // dispose that came while it was out has already said how the gesture ends, and a
          // failure of the read is no refusal of the call to change that.
          if (_cancelledOrDisposed) {
            return;
          }
          rethrow;
        }
        _heldAfterSent = now;
        if (!_unsent && _phase != _Phase.ended) {
          _show(now);
        }
      }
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

  /// Keeps [failure] as the gesture's error, unless it holds one already or the gesture has ended:
  /// a failure that lands after a [dispose] belongs to a gesture that gave its calls up, and an
  /// [end] after it answers `null`.
  void _fail(CraftException failure) {
    if (_error.value == null && _phase != _Phase.ended) {
      tellListeners(() => _error.value = failure);
    }
  }

  void _refused(CraftException failure) {
    _fail(failure);
    if (_phase == _Phase.live) {
      _phase = _Phase.closing;
      _takeBackFrameAsk();
      _unsent = false;
      unawaited(_settle());
    }
  }
}
