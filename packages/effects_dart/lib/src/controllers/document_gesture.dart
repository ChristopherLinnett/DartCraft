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
/// package makes and no answer of the engine — the gesture's own count of the calls handed on
/// refuses it — naming what stands beside it and what that means.
final CraftException _changeBesideIt = argumentRefusal(
  'another change was made in the document beside the gesture: it sent nothing more',
);

/// What a gesture ends with when its send callback had handed nothing on by its first await, and
/// its future did not fail: a refusal of the same kind as the one beside it — this package's own,
/// of a check its weighing no longer takes — naming the contract and how this call missed it.
final CraftException _brokenSend = argumentRefusal(
  'a send callback hands its one command to the document\'s engine before its '
  'first await: this call had handed none on by then',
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
///
/// **A send callback hands its one command to the document's engine before its first await.**
/// The gesture tells its own calls by the document's count of the calls handed on through its
/// engine, which counts calls, not callers: Dart runs a callback to its first await, the document
/// counts a call as it is handed on, and the gesture reads the count the moment the callback has
/// been called. It names how the send ended once the callback's own future has completed — the
/// call in flight until then, which [end], [cancel] and [callsAnswered] wait for as for any call —
/// so nothing is told of a send before its callback's future has completed:
///
/// - the future failed: the gesture ends with that failure, as with any call refused, whatever
///   the count says;
/// - one call was handed on: it is the gesture's;
/// - none was: the callback broke its contract, and the gesture ends with a refusal of the same
///   kind naming it. What the callback hands on later is no call of the gesture's: the count
///   cannot tell it from a change made beside the gesture meanwhile, so a [cancel] answers it as
///   it answers that change, `false`, and undoes nothing;
/// - more than one was, by the callback or by code its hand-on ran, a listener the callback told
///   among it: the gesture ends saying another change was made beside it, for the count cannot
///   say which call is its own.
///
/// A callback that hands nothing on while code it runs hands one call on is taken for one that
/// kept its contract, for the same reason.
///
/// **One undo step.** A gesture's calls carry one key, from [undoStepKey], which the engine folds
/// into one undo step: see there for what the engine keeps to it.
final class DocumentGesture<T extends Object> {
  /// A gesture over [document] that sends each value with [send], paced by [frames].
  ///
  /// [send] makes one call to the engine through [document]'s engine and completes when it is
  /// answered. It hands that call to the engine before its first await: the class doc's rule says
  /// how a send that does not ends the gesture. It is called with the latest value, never while a
  /// call of this gesture is unanswered, and it is handed nothing after a change is made in
  /// [document] beside the gesture. It answers what the call was answered with to say: the
  /// engine's own words of a warning, or `null` when the call said nothing; what the gesture
  /// answers with at its end is [end]'s to say.
  ///
  /// [from], when given, is the value the gesture starts from, which the document holds already:
  /// a first value equal to it is not sent, and a cancel shows it while it ends. [fit], when
  /// given, weighs the latest value [update] was given into the value to show and to send, as a
  /// drag of layers keeps to whole frames and to its stops. It is handed that value as it was
  /// given, never one it made, and weighs it again each time what it weighs from may have moved:
  /// at each [update], as each call of the gesture is answered while the gesture can still send,
  /// and once [ready] has answered. A [fit] that fails on the weighing after [ready] has
  /// answered ends the gesture as a failing [ready] itself would. A [fit] that fails on the
  /// weighing after a call the engine answered ends the gesture too; what that call was answered
  /// with stood before the weighing ran, and the edit it made is not refused by the failure:
  /// what the caller learns is the failure, and a [cancel] heard where it is heard takes the
  /// answered edit back — the failure is the [fit]'s own and says nothing of whether the edit
  /// landed.
  ///
  /// [ready], when given, is called once, as the gesture is made: a read of what the gesture
  /// weighs from, made before anything is sent. One condition says whose endings wait for its
  /// answer and whose are told of its failure: whether the gesture may still send through the
  /// ending — that it is live; or that it has sent, or is an [end] offered a value, and has met
  /// no refusal. A refusal is terminal: the ending it begins sends nothing and waits for no
  /// read at all — neither the one whose refusal ended the gesture, nor one the refusal left
  /// waiting, nor a readiness whose answer no send of that ending will weigh — and what answers
  /// after it is told to nobody, whether it succeeds or fails. It is terminal the same way
  /// when it arrives while an ending is already waiting: an ending waits on a read only while
  /// its answer can still reach one of that ending's sends, so the refusal that ends the
  /// sending ends the waiting with it, at the moment it arrives, with the read or the
  /// readiness still holding its answer. The live gesture's first call waits for it, and so
  /// does every ending the condition names:
  /// a [cancel] after a send, and an [end]'s last value — an end's value even when the first
  /// weighing of it left nothing to send, because the answer can make that value sendable.
  /// Endings the condition does not name — a [cancel] that has sent nothing, and an [end] of a
  /// gesture that was given no value — wait for nothing and are told nothing: they have no send
  /// of their own for the answer to weigh, and a read may wait on what only their release of
  /// the burst frees, as a round does while a burst holds a heavy slice back, so waiting for
  /// the one while holding the other is waiting for itself; they let go of the burst first,
  /// and end. The one condition holds the first call in its preparation too, the read of where
  /// the history stands: an ending the condition names waits for that read as it waits for the
  /// call, and one it does not name lets the preparation go with itself, so the read answers
  /// nobody after such an ending, whether it succeeds or fails. A [ready] must not wait on
  /// what the gesture's own burst leaves for its end: a heavy slice of [document], which a
  /// round leaves unread while the burst is open. Every send waits for the readiness while the
  /// burst is still open, and a [ready] that waits on what the burst leaves waits for the
  /// gesture's own end to release it, which nothing but a [dispose] then brings about. Once it
  /// answers, the latest value is weighed again, and a frame is asked for when that value now
  /// differs from the one last sent. That weighing belongs to the waiting: a [fit] that fails
  /// on what [ready] left ends the gesture as a failing [ready] itself would. A failure of
  /// either ends the endings the one condition names, typed as a call's failure is (`error`
  /// says how); it is nothing to an ending it does not name.
  ///
  /// A gesture made over a document that has ended is born ended, and calls no [ready].
  DocumentGesture(
    EffectsDocument document, {
    required this._send,
    this._frames = FramePacer.scheduler,
    T? from,
    this._fit,
    Future<void> Function()? ready,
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
    if (ready != null) {
      _ready = _readied(ready);
    }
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

  /// What completes once the gesture keeps a failure — the first refusal of one of its calls
  /// or reads, or a `fit`'s own failure at a weighing: the one moment its ending can send
  /// nothing more, whatever answers afterwards. A wait an ending has taken on a read its own
  /// sends would weigh ends with this, the same way [_endingMaySend] would have refused the
  /// wait had the failure come first: an answer no send of the ending can weigh any more
  /// waits for nobody.
  final Completer<void> _failed = Completer<void>();

  /// The burst, which has ended once the document was told so.
  late final Future<void> _burst;

  _Phase _phase = _Phase.live;

  /// Whether the gesture is ending by its [cancel].
  bool _cancelling = false;

  /// Whether a [cancel] left the document as it was when the gesture began.
  bool _restored = false;

  /// Whether a `fit` failed on the weighing after a call of the gesture: the answer had been
  /// recorded before that weighing ran, so the edit the call made stands answered, and this
  /// tells that failure apart from an engine's refusal of a call — a [cancel] heard where the
  /// failure is heard may take the answered edit back, and the failure, which the gesture ends
  /// with, says nothing of whether the edit landed. The first failure stands, so while this is
  /// true the gesture's error is the weighing's own.
  bool _fitFailedAfterAnswer = false;

  /// What a [cancel]'s take-back was refused with at the engine, if it was refused at all:
  /// the reading of the history it made or the undo it asked. How the gesture ended stands in
  /// its error whatever the take-back met — the first failure holds there — but a refusal of
  /// the take-back is the cancel's own ask refused, and is what the cancel is thrown back
  /// with; see [cancel].
  CraftException? _takeBackRefusal;

  /// The latest value [update] was given, as it was given, or `null` before the first: what
  /// [_weigh] weighs through the fit whenever what the fit weighs from may have moved.
  T? _offer;

  /// The value last handed to [_send], or the one the gesture started from.
  T? _sent;

  /// Whether [pending] holds a value [_send] was not handed yet.
  bool _unsent = false;

  /// What completes once the gesture's `ready` has answered, and at once when it was given none.
  /// It never fails: a `ready` that fails is told of by the ending's one condition, which ends
  /// the endings it names and tells nothing to the rest.
  Future<void>? _ready;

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

  /// How many calls that can change the document the document's door had counted when a
  /// [cancel]'s take-back decided that the document is as it was: the gesture's own calls,
  /// and its own undo step among them once that is handed on, and nothing else — the count
  /// is taken at the decision itself, and where an undo follows it is the count the
  /// take-back's check weighed with the undo's own added, never a count read afresh after
  /// the handing on: the transport sees the undo before the hand gives back, so a fresh
  /// read would already hold whatever a transport wrote beside the gesture from inside the
  /// undo's own request. A count that has
  /// moved past this by the time the ending is done was moved by a call the answer did not
  /// weigh: the document no longer stands where the take-back left it, and a [cancel] that
  /// decided true answers false.
  int _changesAtRestore = 0;

  /// How many calls the gesture has handed to [_send].
  int _sends = 0;

  int _answered = 0;

  /// What an [end] answers with: the words the last call that was answered was answered with to
  /// say, which the engine answers of a call it warns of and `null` answers of one it does not.
  /// A [cancel] or a [dispose] settles it to `null` for good, as it ends the gesture: an edit
  /// taken back, or one given up, has nothing to say at an end, and nothing answered later can
  /// put words back.
  String? _lastSaid;

  /// The value the gesture shows: the latest it was given, as its `fit` weighs it now, from the
  /// first [update] until the gesture has ended and the document has read every slice, and
  /// `null` before and after, when the slices are the truth. It is weighed again at each moment
  /// the constructor names for `fit`, and the value the gesture sends next is the one it shows,
  /// so neither is ever a fitting an answer or the `ready` has left behind. A gesture that is
  /// cancelled shows the value it last sent while it ends, and the value it started from once
  /// its step is taken back.
  ValueListenable<T?> get pending => _pending;

  /// What a call of the gesture was refused with, or its `ready` or its `fit` failed with
  /// where the constructor says a failure of theirs is told of, or `null` when neither was:
  /// the engine's typed error, the transport's, an [InternalErrorException] for a
  /// call, a `ready` or a `fit` that failed with anything else, or this package's own
  /// [InvalidParamsException] when the gesture stopped sending, for a change made beside it or
  /// for a send callback that broke its contract (the class doc's rule). The first failure
  /// stands: what a `fit` left behind a call the engine answered is this gesture's error and is
  /// no refusal of that call, which a [cancel] heard with it takes back.
  /// A gesture that holds one has ended or is ending, and has stopped taking values before its
  /// listeners are told; [end] throws it, and so does [cancel] — but for those two of the
  /// package's own, which it answers `false`, and but where the take-back was itself refused,
  /// when [cancel] throws that refusal of its own ask while this stands as how the gesture
  /// ended.
  ValueListenable<CraftException?> get error => _error;

  /// Completes once every call the gesture has sent so far to change the document has been
  /// answered or refused, a cancel's undo among them, and at once while none is out. A call is
  /// out until its send callback's own future has completed, whatever the callback handed on.
  /// A first call an ending finds in its preparation belongs to that ending: an ending that may
  /// still send waits for it as it waits for any send, and one that sends nothing lets it go
  /// with itself — the read it was making then answers nobody, whether it succeeds or fails. A
  /// gesture
  /// that has ended sends none after it, however it ended, so from its end on this is when
  /// nothing it sent is left with the engine: what an app waits for that keeps anything back
  /// until then, as an editor keeps its turn to change the document, after a [dispose] too,
  /// which waits for nothing itself.
  Future<void> get callsAnswered => _lastCall ?? Future<void>.value();

  /// Whether the gesture takes values: `true` from its making until [end], [cancel] or [dispose],
  /// or until a call is refused or one of the endings the class doc's rule names, after which it
  /// sends nothing more.
  bool get isLive => _phase == _Phase.live;

  /// Whether the gesture has ended for good: its burst has ended, and it shows and sends nothing
  /// more.
  bool get hasEnded => _phase == _Phase.ended;

  /// How many calls of the gesture the engine has answered, which counts none the class doc's rule
  /// cannot tell for the gesture's own. While it is 0 the gesture has changed nothing, unless it
  /// ended at one of that rule's endings; above 0 it has made one undo step, unless every call
  /// left the document as it was or a [cancel] took the step back.
  int get answered => _answered;

  /// Gives the gesture its latest [value], which [pending] shows at once, as the gesture's `fit`
  /// weighs it, and the next frame sends, unless a later one replaces it first. A gesture that is
  /// no longer live ignores it, so an event that arrives late does no harm.
  void update(T value) {
    if (_phase != _Phase.live) {
      return;
    }
    _offer = value;
    _weigh();
    if (_phase == _Phase.live) {
      // Unless a listener ended the gesture as it was shown the value.
      _pace();
    }
  }

  /// Ends the gesture on its last event: the latest value is sent if it was not yet, without
  /// waiting for a frame, since an app that leaves the screen is given none; the burst ends; and
  /// the document reads again. It completes once [pending] is `null` again and no call of the
  /// gesture is out any more: awaited beside a [dispose], it is answered when [callsAnswered] is,
  /// not when the dispose is.
  ///
  /// Throws the [CraftException] the gesture ended with: one its calls were refused with, this
  /// last one or one before it, a `fit`'s own failure from the weighing after a call the
  /// engine answered, or one of the package's own the class doc's rule names. The
  /// slices are true all the same: the round has read what the engine holds.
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
  /// `null` again and no call of the gesture is out any more, as [end] does, and answers whether
  /// the document is as it was when the gesture began.
  ///
  /// The engine says which step is the gesture's by its history, read before the gesture's first
  /// call and again now:
  ///
  /// - a gesture that sent nothing, with no call made through the document beside it, made no
  ///   step, and nothing is read or undone: `true`;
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
  /// `false`, or the failure it ended with thrown. A gesture the `fit` failed on while it weighed
  /// after a call the engine answered is taken back the same as one cancelled while it was live:
  /// that call's answer stood before the weighing ran, its edit is the gesture's own, and what
  /// the cancel throws is the `fit`'s failure, not a refusal of the call — unless the take-back
  /// is itself refused at the engine, in its reading of the history or in its undo: that refusal
  /// is the cancel's own ask refused and is what the cancel throws, while the `fit`'s failure
  /// stays the gesture's `error`. A gesture that stopped sending for a change made beside it,
  /// or for a send callback that broke its contract, answers `false` too, undoes nothing and
  /// tells nothing: such an ending is what this answer weighs, not a refusal to throw back; its
  /// `error` says which it was.
  ///
  /// Throws the [CraftException] a call of the gesture was refused with, the reads and the undo
  /// of the cancel among them: where the take-back was refused and the gesture had already ended
  /// with a failure of its own, the refusal of the take-back is what this throws, for it is the
  /// refusal the cancel met.
  Future<bool> cancel() async {
    if (_phase == _Phase.live ||
        (_phase == _Phase.closing && _fitFailedAfterAnswer)) {
      // A gesture the `fit` failed on, after a call the engine answered, has stopped sending
      // without refusing anything: a cancel heard with that failure, as its `error` is heard,
      // is the gesture's cancel too, and takes the answered edit back.
      _cancelling = true;
    }
    try {
      await _close(sendLast: false);
    } on CraftException catch (failure) {
      if (identical(failure, _changeBesideIt) ||
          identical(failure, _brokenSend)) {
        // The gesture stopped sending at a change made beside it, or at a send callback that
        // broke its contract: this package's own refusals, of what its weighing no longer takes,
        // after which the document is not known to be as it was. That is what this answer says,
        // so such an end is answered, not thrown back.
      } else {
        // Where the take-back was refused at the engine the cancel is thrown that refusal —
        // the reading of the history or the undo it asked for itself — which says how the
        // cancel fared, whatever the gesture had ended with before it. Where the refusal of
        // the take-back is what ended the gesture too, the two are one and the same failure.
        throw _takeBackRefusal ?? failure;
      }
    }
    return _restored;
  }

  /// Ends the gesture at once, for whoever cannot wait: nothing more is sent, what the engine has
  /// taken stays, the burst ends, [pending] turns `null` and no round is waited for. A call that
  /// is out then is still answered, which [callsAnswered] tells; it is the dispose itself only
  /// that answers at once, not an [end] or [cancel] awaited beside it. The controller that made
  /// the gesture calls it when it is disposed of, and the gesture calls it itself when its
  /// document ends. A gesture that has ended ignores it.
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
    // A dispose settles at once, for whoever cannot wait, while a call of the gesture may still
    // be out: an end or a cancel awaited beside it is answered only once that call is. That is
    // what callsAnswered counts, so this waits on it, and on nothing of its own.
    await callsAnswered;
    final CraftException? failure = _error.value;
    if (failure != null) {
      throw failure;
    }
  }

  /// Brings a gesture that takes no more values to its end: it waits for the call in flight and
  /// the `ready` exactly where [_endingMaySend] says its ending may still send, sends the value
  /// still unsent, a cancel takes the gesture's step back, the burst ends, and a round that
  /// started after it has read every slice.
  Future<void> _settle() async {
    try {
      // What an ending waits for is the one condition: an ending that may still send waits
      // for the call in flight and for the readiness, because the last value it sends is
      // weighed for good only once their answers are in — an end made before the readiness
      // answers sends its value as that answer weighs it, which may leave something to send
      // where the weighing before it left nothing. An ending that sends nothing waits for
      // neither and lets go of its burst at once: the read it would wait on may itself wait
      // on this gesture's burst, which only this ending can release, and waiting for the one
      // while holding the other would be a cycle no ending but a dispose breaks. Each wait
      // ends the moment a failure arrives, if that comes first: the refusal that ends an
      // ending's sending ends its waiting with it, whatever the ending had begun to wait on
      // before it; see [_failed].
      if (_endingMaySend) {
        await _endingWait(_flight);
        await _endingWait(_ready);
      }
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
        // A `fit`'s own failure on the weighing after an answered call is no refusal of that
        // call: the answer was recorded before the weighing ran, and the take-back weighs the
        // edit as the answered call it is; see [_fitFailedAfterAnswer].
        if (_error.value == null || _fitFailedAfterAnswer) {
          _restored = await _takeBack();
          if (_phase != _Phase.closing) {
            return;
          }
          if (_restored &&
              _from != null &&
              DocumentLife.changesMade(_document) == _changesAtRestore) {
            // The value the gesture started from is shown while the count stands where the
            // take-back made its answer: a call handed on through the document while the
            // undo's reply was out is one that answer never weighed, and the value the
            // gesture began from is no longer the one the engine holds.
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
      if (_restored &&
          DocumentLife.changesMade(_document) != _changesAtRestore) {
        // A call went through this document while the ending read it again, after the count
        // was taken for the answer — one this ending will not see the answer of, and no read
        // of the ending's was abandoned to learn it: the count moved from the one the answer
        // was made on. However the take-back stood when it was decided, the document no
        // longer stands where it left the document.
        _restored = false;
      }
    } finally {
      if (_phase == _Phase.closing) {
        _finish();
      }
    }
  }

  /// Takes the gesture's own undo step back when the history shows it is the one on top and no
  /// call but the gesture's own was made meanwhile, and answers whether the document is as
  /// it was when the gesture began. The count this answer weighs is recorded with the decision,
  /// in [_changesAtRestore]: the gesture's own calls as its check finds them, and where an undo
  /// follows, that undo with them — the handing on itself adds the one step, and every other
  /// call, one a transport hands on from inside the undo's own request among them, is one this
  /// answer does not weigh. Never throws: what it is refused with is kept as the gesture's error
  /// and as what [cancel] is thrown back with; see [_takeBackRefusal].
  Future<bool> _takeBack() async {
    final String? startedAt = _startedAt;
    if (startedAt == null) {
      // Nothing was ever sent: there is no step to take back, and the document is as it was
      // unless some other call was made beside the gesture.
      _changesAtRestore = _changesAtStart;
      return DocumentLife.changesMade(_document) == _changesAtStart;
    }
    try {
      final HistoryAnswer now = await DocumentLife.history(_document);
      if (_phase != _Phase.closing) {
        return false;
      }
      // Counted before either id is compared: a call made after the reading reaches the
      // engine after the undo. The engine gives a state's id again once the state that held it
      // is gone, so after another call, one that opened a project among them, the state on top
      // may hold the id the gesture began at with nothing of the gesture's left. Only the
      // gesture's own calls keep every state the ids name.
      final int ownCalls = _changesAtStart + _sends;
      if (DocumentLife.changesMade(_document) != ownCalls) {
        return false;
      }
      if (now.current == startedAt) {
        // Every call left the document as it was, so the engine made no step to take back.
        // The count the check above weighed stands at the decision: the gesture's own calls
        // and nothing else.
        _changesAtRestore = ownCalls;
        return true;
      }
      if (now.previous != startedAt) {
        return false;
      }
      final Future<void> undoing = _making(_document.engine.edit.undo());
      // The count the check weighed, with the undo itself: never a count read afresh after the
      // handing on. The door counts a call as it is handed, before the transport sees it, and
      // the transport sees this one before the hand gives back: a transport that hands another
      // write on from inside the undo's own request has it counted by a fresh read already,
      // before this answer could be made — and such a write is a call beside the ending, no
      // less than one made while the answer is out. Nothing runs between the check and the
      // handing on: the one step the count may honestly gain here is the undo's own — the
      // gesture's step, counted with its calls, and it is the one this line adds by right.
      _changesAtRestore = ownCalls + 1;
      await undoing;
      return true;
    } on CraftException catch (failure) {
      // The refusal of the cancel's own ask: its read or its undo. How the gesture ended is
      // one question, and how the take-back fared another; see [_takeBackRefusal].
      _takeBackRefusal = failure;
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

  /// Whether the gesture may still send: it is live, or ending by its [end] with no error.
  bool get _maySend =>
      _phase == _Phase.live ||
      (_phase == _Phase.closing && !_cancelling && _error.value == null);

  /// Whether a read's answer is still wanted: whether the gesture may still send through this
  /// ending — that it is live; or that it has sent, or is an [end] offered a value, and no
  /// refusal has ended it. A refusal is terminal: the ending it begins sends nothing, so it
  /// waits for no read — neither the one whose refusal ended the gesture nor one that refusal
  /// left waiting nor a readiness whose answer no send of that ending will weigh. Every wait
  /// an ending waits, and every failure it is told of, goes through this one condition: a read
  /// whose answer the ending cannot use is told to nobody, whether it succeeds or fails. An
  /// ending finds the gesture closing, so for an ending on its way this is exactly that no
  /// refusal has ended it, and that it has sent or an [end] was offered a value.
  bool get _endingMaySend =>
      _phase == _Phase.live ||
      (_phase == _Phase.closing &&
          _error.value == null &&
          (_sends > 0 || (!_cancelling && _offer != null)));

  /// Waits for [read] as an ending's wait on it: until it answers, or until the gesture keeps
  /// a failure [_failed], whichever comes first. [read] is a call in flight or a readiness —
  /// what only an ending's own sends would weigh an answer of — and `null` is no wait at all.
  /// A refusal is terminal at the moment it arrives: an ending that had begun to wait on such
  /// a read is released from that waiting by it, with the read still holding its answer, and
  /// what answers after, with success or with failure, is told to nobody.
  Future<void> _endingWait(Future<void>? read) => read == null
      ? Future<void>.value()
      : Future.any(<Future<void>>[read, _failed.future]);

  /// Weighs the latest value the gesture was given through its fit, as what the fit weighs from
  /// stands now, and shows it. Whether it waits to be sent is set before any listener is told,
  /// so a listener that gives the gesture a newer value leaves that value's weighing standing.
  void _weigh() {
    final T? offer = _offer;
    if (offer == null) {
      return;
    }
    final T Function(T value)? fit = _fit;
    final T weighed = fit == null ? offer : fit(offer);
    _unsent = !jsonEquals(weighed, _sent);
    _show(weighed);
  }

  /// Asks for the frame that sends the value that waits, or takes back the one asked for when
  /// none waits.
  void _pace() {
    if (_unsent) {
      _askForFrame();
    } else {
      _takeBackFrameAsk();
    }
  }

  /// Waits for [ready] and weighs the latest value again once it has answered. Never throws:
  /// whether what it fails with ends the gesture goes through the one condition an ending's
  /// waits go through, and a failure of a read no ending can use is told to nobody. The
  /// weighing belongs to the waiting: a `fit` that fails on what the read left ends the
  /// gesture as a failing read itself would, in words that say which of the two failed.
  Future<void> _readied(Future<void> Function() ready) async {
    var atTheWeighing = false;
    try {
      await ready();
      atTheWeighing = true;
      if (_maySend) {
        _weigh();
      }
    } on CraftException catch (failure) {
      if (_endingMaySend) {
        _refused(failure);
      }
      return;
    } on Object catch (error) {
      if (_endingMaySend) {
        _refused(
          failedUntyped(
            atTheWeighing
                ? 'a gesture\'s fit after its readiness'
                : 'a gesture\'s ready',
            error,
          ),
        );
      }
      return;
    }
    if (_maySend && _phase == _Phase.live) {
      _pace();
    }
  }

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
    _inFlight = true;
    // The call is the one in flight before any of it runs: a refusal it tells its listeners as
    // it runs is told of this call, and whoever ends the gesture or waits for its calls then
    // waits for this one, and not for the call before it, which was answered.
    final Completer<void> call = Completer<void>();
    _flight = _making(call.future);
    call.complete(_call());
  }

  /// Keeps [call] as the last call the gesture made, which [callsAnswered] waits for, and answers
  /// it as it is.
  Future<R> _making<R>(Future<R> call) {
    // What the call answers, or is refused with, is its caller's: here it counts only that the
    // engine has answered it.
    _lastCall = call.then<void>((_) {}, onError: (Object _) {});
    return call;
  }

  /// Makes one call with the value [pending] shows as it is handed on, the latest value as the
  /// fit weighs it then, and never throws: what it is refused with ends the gesture.
  ///
  /// Before its first call the gesture reads where the history stands, which is what a cancel
  /// takes it back to, and waits for its `ready`; an ending that sends nothing lets that
  /// preparation go with itself, its answer and its refusal alike. A gesture that can no
  /// longer send by then, or
  /// whose latest value has come to the one last sent, makes no call. A gesture makes no call
  /// at all once a change has been made beside it: the class doc's rule.
  Future<void> _call() async {
    try {
      String? startedAt = _startedAt;
      if (startedAt == null) {
        final Future<HistoryAnswer> history = DocumentLife.history(_document);
        // A preparation that can no longer send is no call: an ending that sends nothing is
        // not held by this read, and its answer, with success or with failure, is told to
        // nobody — the ending can make no use of what the send it dropped would have
        // weighed. So this wake comes from the read or from the end, whichever comes first;
        // the check below leaves the read along with the send it was preparing, and what the
        // catch below tells of a refusal goes through the one condition, as every ending's
        // failures do. Where an ending may still send through itself, this waits for the read
        // as it has always waited: that send will weigh itself from what the read answers.
        try {
          await Future.any(<Future<void>>[history, _settled.future]);
          if (!_maySend) {
            return;
          }
          startedAt = (await history).current;
        } on CraftException catch (failure) {
          if (_endingMaySend) {
            _refused(failure);
          }
          return;
        } on Object catch (error) {
          if (_endingMaySend) {
            _refused(failedUntyped('a gesture\'s read of the history', error));
          }
          return;
        }
        // Only this send waits for the readiness: it is the send the read weighs from, and
        // an ending that sends nothing has no send of any kind to wait an answer of. So this
        // wake comes from the answer or from the end, whichever comes first; the check below
        // drops the send when the ending has nothing to send.
        final Future<void> readiness = _ready ?? Future<void>.value();
        await Future.any(<Future<void>>[readiness, _settled.future]);
      }
      final T? value = _pending.value;
      if (!_maySend || !_unsent || value == null) {
        return;
      }
      if (DocumentLife.changesMade(_document) != _changesAtStart + _sends) {
        // A change was made beside the gesture — since its last send, or since it was made.
        // What it would send now was worked out from what the document held before that change,
        // and writing it would write over a change the gesture did not make. It sends nothing
        // more; see the class doc.
        _refused(_changeBesideIt);
        return;
      }
      _startedAt = startedAt;
      _sent = value;
      _unsent = false;
      _sends++;
      // Dart runs the callback to its first await, and the door counts a call the moment it is
      // handed on, so the count read here is what the callback's first step handed on. What it
      // means is named once the callback's future has completed, for only then is it known
      // whether the callback failed, which ends the gesture as it came whatever the count says:
      // the class doc's rule.
      final Future<String?> saying = _send(value);
      final int counted = DocumentLife.changesMade(_document);
      final String? said = await saying;
      final int ownCall = _changesAtStart + _sends;
      if (counted != ownCall) {
        _refused(counted < ownCall ? _brokenSend : _changeBesideIt);
        return;
      }
      if (_phase != _Phase.ended) {
        // An ending has already said what the gesture answers with at its end; an
        // answer that lands after one belongs to no ending of this gesture.
        _lastSaid = said;
      }
      _answered++;
      if (_maySend) {
        // The answer may have moved what the fit weighs from: the latest value is weighed
        // again, an end's last value among them, so what is shown and sent next is never a
        // fitting this answer has left behind. A fit that fails here fails with the answer
        // already recorded: unlike one that fails on what the readiness left, it refuses no
        // call — the edit landed — and a cancel heard with the failure takes it back; see
        // [_fitFailedAfterAnswer].
        try {
          _weigh();
        } on CraftException catch (failure) {
          _fitFailedAfterAnswer = true;
          _refused(failure);
        } on Object catch (error) {
          _fitFailedAfterAnswer = true;
          _refused(failedUntyped('a gesture\'s fit after its call', error));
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
    if (_phase == _Phase.live) {
      _pace();
    }
  }

  /// Keeps [failure] as the gesture's error, unless it holds one already, and completes the
  /// one signal that an ending holds a failure: every wait an ending took on a read that only
  /// its own sends would weigh ends with this, whether it was taken before the failure came
  /// or is taken after.
  void _fail(CraftException failure) {
    if (_error.value == null) {
      _failed.complete();
      tellListeners(() => _error.value = failure);
    }
  }

  /// Ends the gesture with [failure], a refusal of a call of it, the failure of its `ready` or
  /// of a weighing after a call the engine answered: it stops taking values and keeps the
  /// failure before it settles, so the ending's one condition finds it unable to send and an
  /// ending a refusal begins waits for no read; the settling is waited for as any ending by
  /// [callsAnswered], which is what waits on a call that has handed its write on. Listeners
  /// are told of a gesture that has already stopped taking values, by this or by any ending.
  void _refused(CraftException failure) {
    if (_phase == _Phase.live) {
      _phase = _Phase.closing;
      _takeBackFrameAsk();
      _unsent = false;
      _fail(failure);
      unawaited(_settle());
      return;
    }
    _fail(failure);
  }
}
