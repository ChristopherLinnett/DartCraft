// A long call of an engine as a job: its progress as a stream, its answer as a future, and a way to stop it.
//
// The answer of a job is the answer of the one call that runs it, never an event, because a reply overtakes the
// events sent just before it: of a hundred, forty to ninety-five arrived after the reply on the phones. So a
// job's stream is closed the moment its answer arrives, and a report that turns up for it afterwards is dropped.

import 'dart:async';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'craft_exception.dart';
import 'generated/bridge.g.dart';
import 'heard_future.dart';
import 'own_words.dart';
import 'progress.dart';
import 'replies.dart';

/// A call of an engine that runs for a while and tells how far it has got, such as an export. It is under way
/// from the moment an app holds it.
///
/// - [progress] reports how far it has got, while it runs.
/// - [result] is its answer: what the engine replied, or the [CraftException] it failed with.
/// - [cancel] asks the engine to stop it, from anywhere; a job it stops has no answer, and its [result] fails
///   with a [CancelledException].
/// - [systemHeld] and [systemHeldNoLonger] say whether a task of the system holds the app for it, which lets it go
///   on once an iOS app has left the foreground.
///
/// The native side runs the job, not this object, so a job outlives the Dart code that started it: after a hot
/// restart `CraftEngine.jobs` finds the jobs still running, each with its [progress], its [result] and its
/// [cancel] as before, and the jobs that ended while the code restarted, each with its [result].
final class CraftJob {
  CraftJob._(
    this.id,
    this.method,
    this._stop,
    this._saySystemHeld,
    this._onHeard,
  );

  /// The number the native side holds this job under. It names the job for as long as it runs, even across a
  /// restart of the Dart code, and is not used again afterwards.
  final int id;

  /// The method of the engine this job is, as it was asked for.
  final String method;

  final Future<void> Function(int id) _stop;
  final Future<void> Function(int id, {required bool held}) _saySystemHeld;

  /// Completes once the last word of the job's hold has crossed, or failed to. The next one waits for it: the native
  /// side runs each call on its own, so of two on their way together either could be told last and stand.
  Future<void> _said = Future.value();

  /// What is told, by this job's id, that its answer has reached a listener: only a job a listing found has one. The
  /// answer of a job this code started is heard as it arrives, whoever listens.
  final void Function(int id)? _onHeard;

  /// Synchronous, so a report has reached every listener by the time the native side's message that carried it
  /// has been handled: nothing of it is left on its way when the job's answer closes the stream.
  final StreamController<Progress> _progress =
      StreamController<Progress>.broadcast(sync: true);
  final Completer<Object?> _result = Completer<Object?>();

  /// How far the job has got, as the engine reports it: at most one report every 16 ms, the newest one, however
  /// often the engine reports.
  ///
  /// The stream is closed when the job's answer arrives, and never reports afterwards: the answer overtakes the
  /// reports sent just before it, so the last of them may never be heard, and the answer is how an app knows the
  /// job is done. Any number of listeners may listen, at any time: one that starts late hears the reports from
  /// then on, and one that starts after the job has ended hears only that it is done. It never carries an error;
  /// how the job ended is [result].
  Stream<Progress> get progress => _progress.stream;

  /// The job's answer as a JSON value, when the engine has answered it.
  ///
  /// Fails with the [CraftException] the engine refused the job with, among them a [CancelledException] for a job
  /// that was stopped, and an [InternalErrorException] whose message begins `not-started` for an engine that has
  /// been shut down. A failure nobody listens for is not reported anywhere else.
  ///
  /// The answer of a job that `CraftEngine.jobs` found stays to be found until something has heard it: until it has
  /// reached a listener of this future, a listing answers the job again, as this same object, with its answer ready.
  /// A wait that gave up before the answer came has heard nothing: a `timeout` that passed, or a subscription of
  /// `asStream` that was cancelled.
  Future<Object?> get result => _answer;

  late final Future<Object?> _answer = switch (_onHeard) {
    null => _result.future,
    final onHeard => HeardFuture(_result.future, () => onHeard(id)),
  };

  /// Asks the engine to stop the job. The engine stops at its next report of progress, or before its first, and
  /// winds the job down, deleting what an export had half written.
  ///
  /// How a cancelled job ends is said once, here, in the order of time. A job is *held* natively from its start
  /// until Dart has heard its answer; *runs* says the parent's call doing the engine's work:
  ///
  /// - Before the job's own call reaches the host there is a reservation to cancel, and the bridge refuses the
  ///   job itself: no engine heard of it, and [result] fails with a [CancelledException].
  /// - While the parent's call runs the call ends as cancelled even where the engine had finished the work and
  ///   answered it: each parent's call looks for the cancel once more as it ends and throws a finished answer
  ///   away. Where the engine had failed the job before that, its failure stands and is the app's answer, as a
  ///   [CraftException]: on Android the parent ends the call as a cancellation whose cause is that failure and
  ///   the host crosses the failure over it; on iOS the parent throws the failure itself.
  /// - In the instant in which the engine's answer is on its way to the call the call ends as cancelled all the
  ///   same, and before it ends the parent deletes the files the finished work wrote, those alone, but for what
  ///   the engine keeps of a job it stops on its way too, such as the files of a render queue's finished items and
  ///   a finished file that took an earlier one's place, since the earlier one does not come back. A file the
  ///   parent cannot delete fails the job with an [IoException] that names it. What the work changed in the
  ///   engine's document stays.
  /// - After the call has answered a cancel changes nothing, also where the host has not recorded the answer yet:
  ///   the job keeps its answer.
  ///
  /// So an app awaits [result] to learn which ending it was.
  ///
  /// Cancelling is safe at any time and any number of times. The future completes when the native side has been
  /// told, which is before the job has stopped.
  ///
  /// Throws a [CraftException] when the native side could not be told.
  Future<void> cancel() => _stop(id);

  /// Says that a task of the system holds the app for this job from here on, until [systemHeldNoLonger].
  ///
  /// It is the word that lets a long job, such as an export of minutes, go on once an iOS app has left the
  /// foreground. The engine asks the system for time of its own for every job, which is seconds, and stops the job
  /// when that time runs out in the background, since the app would be suspended in the middle of its work. From iOS
  /// 26 on an app can ask for a continued processing task, which keeps it running for minutes. While a job is said to
  /// be held by such a task, the end of the engine's own time stops nothing.
  ///
  /// What the word means is said once, here, for a job of any kind and for `CraftEngine.startJob`'s `systemHeld`:
  ///
  /// - **It asks the system for nothing.** The app asks for the task, tells it how far the job has got from
  ///   [progress], since the system takes back one that stands still, and ends it with the job. This package takes
  ///   the app's word and keeps no record of it. A job that nothing holds, whatever the app says, is suspended with
  ///   the app, and the system may end the app for it.
  /// - **A job started under the task is started held,** with `systemHeld: true`. This word holds only from where it
  ///   is said, and the app can leave the foreground between the start and that line.
  /// - **When the system takes its task back** the app calls [cancel], and then [systemHeldNoLonger] once that has
  ///   answered, so the job winds down in the time the engine asks for. An app that only says the second lets the job
  ///   go on for that time, and the job is cancelled when the time runs out, or at once where the system grants none.
  ///   The system can take the task back at any moment, so what hears of it is in place before the job is started.
  /// - **The words of one job are told in the order they are said,** each once, whether or not the app waits for them.
  /// - **A word outlives the Dart code that said it,** as the job does: a job that `CraftEngine.jobs` found after a
  ///   hot restart stands as it was said to, and takes both words. An app whose task ended with the earlier code
  ///   says [systemHeldNoLonger] of the jobs it finds.
  /// - **Where there is nothing to say it to, the call answers and changes nothing:** for a job that has ended, for
  ///   an engine whose plugin hands no such word on, and on Android, where no engine stops a job as the app leaves
  ///   the foreground and an app keeps its process running with a foreground service of its own. So an app says the
  ///   words on both platforms alike.
  ///
  /// The future completes when the native side has been told.
  ///
  /// Throws a [CraftException] when the native side could not be told.
  Future<void> systemHeld() => _say(held: true);

  /// Takes back the word that a task of the system holds the app for this job, which [systemHeld] or the job's start
  /// gave: the job is again the engine's to stop when its own time runs out. [systemHeld] says what it changes, and
  /// what an app does when the system takes its task back.
  ///
  /// The future completes when the native side has been told.
  ///
  /// Throws a [CraftException] when the native side could not be told.
  Future<void> systemHeldNoLonger() => _say(held: false);

  Future<void> _say({required bool held}) async {
    final before = _said;
    final said = Completer<void>();
    _said = said.future;
    await before;
    try {
      await _saySystemHeld(id, held: held);
    } finally {
      said.complete();
    }
  }

  @override
  String toString() => 'CraftJob($method, id: $id)';
}

/// How a call across the bridge is made so that whatever it fails with is a [CraftException].
typedef Crossing = Future<T> Function<T>(Future<T> Function() call);

/// The jobs of one bridge: the one place that listens to the native side's job events, hands each to its job by
/// id, and ends a job when the call that runs it answers.
///
/// An app never makes one: the engine's own calls go through the shared bridge's.
@internal
final class Jobs {
  /// The jobs that cross through [api] by [crossing], whose answers [replies] decodes and come to the session
  /// [session] answers, and that hear the native side's reports from [events], which is listened to once.
  Jobs({
    required this._api,
    required this._crossing,
    required this._replies,
    required this._events,
    required this._session,
  });

  final CraftBridgeApi _api;
  final Crossing _crossing;
  final Replies _replies;
  final Stream<JobEventMessage> Function() _events;
  final int Function() _session;

  /// The jobs whose answer has not arrived, by id. A report for an id that is not here is dropped.
  final Map<int, CraftJob> _running = {};

  /// The joined jobs whose answer has arrived here and which nothing has heard yet, by id, for the next listing to
  /// answer: whoever asked for the listing that joined one may never have been given it, since an app that lists
  /// the jobs of several engines is given none of them when one listing fails. The native side still holds each, and
  /// a listing that finds it holds one no longer drops it from here too.
  final Map<int, CraftJob> _unheard = {};

  StreamSubscription<JobEventMessage>? _listening;

  /// The jobs whose answer has arrived and which the native side is being told so, by id: it holds a job until it
  /// has been told, and may list one of these meanwhile.
  final Set<int> _telling = {};

  /// One set for each listing under way, gathering the jobs whose answer arrives while it is.
  final Set<Set<int>> _listings = Set.identity();

  /// Starts [method] on the engine under [handle] with [params], which are UTF-8 JSON, and answers its job, which is
  /// held by a task of the system from its start where [systemHeld] says so.
  Future<CraftJob> start(
    int handle,
    String method,
    Uint8List params, {
    required bool systemHeld,
  }) async {
    // A platform with no `free` refuses before anything is started that its answer could not be given back from.
    _replies.ready();
    // The id comes first, so the job is known here before the native side can report anything about it.
    final id = await _crossing(_api.reserveJob);
    final job = _open(id, method);
    _follow(
      job,
      () => _api.runJob(_session(), handle, id, method, params, systemHeld),
    );
    return job;
  }

  /// The jobs the native side holds for the engine under [handle], in the order they started: those still
  /// running, and those that ended with no Dart to hear their answer. A job this isolate already holds is answered
  /// as the object it holds; one it does not know, which a Dart before a restart started, is joined.
  ///
  /// A job whose answer this isolate has is none of them, though the native side lists it until it has been told
  /// so: neither one answered before the listing was asked for and still being told of, nor one answered while the
  /// listing was on its way. Only a joined job whose answer nothing has heard is one of them still.
  Future<List<CraftJob>> running(int handle) async {
    _replies.ready();
    final answered = {..._telling};
    final unheard = {..._unheard.keys};
    _listings.add(answered);
    final List<HeldJobMessage> listed;
    try {
      listed = await _crossing(
        () => readReply(
          'the bridge answered the jobs it holds in a way this version cannot '
          'read',
          // The listing crosses as a view checked element by element as it is read, after the read
          // is over: read it to its elements here, where a wrong element is this reply's wrong shape.
          () async => (await _api.listJobs()).toList(growable: false),
        ),
      );
    } finally {
      _listings.remove(answered);
    }
    // Only the jobs that were here before the listing was asked for: it may have been made before the native side
    // held one that came here while it was on its way.
    unheard
        .difference({for (final held in listed) held.job})
        .forEach(_unheard.remove);
    return [
      for (final held in listed)
        if (held.handle == handle)
          if (_running[held.job] ?? _unheard[held.job] case final CraftJob job)
            job
          else if (!answered.contains(held.job))
            _join(held.job, held.method),
    ];
  }

  CraftJob _join(int id, String method) {
    final job = _open(id, method, onHeard: _joinedHeard);
    _follow(job, () => _api.awaitJob(_session(), id));
    return job;
  }

  CraftJob _open(int id, String method, {void Function(int id)? onHeard}) {
    _listening ??= _events().listen(
      _report,
      // A report that cannot be read names no job, so there is nobody to hand it to, and a job's answer never
      // depends on a report.
      onError: (Object error) {},
    );
    return _running[id] = CraftJob._(
      id,
      method,
      _cancel,
      _saySystemHeld,
      onHeard,
    );
  }

  Future<void> _cancel(int id) => _crossing(() => _api.cancelJob(id));

  Future<void> _saySystemHeld(int id, {required bool held}) =>
      _crossing(() => _api.sayJobSystemHeld(id, held));

  /// Tells the native side that the answer of the job [id] has been heard here, so that it keeps it no longer.
  void _heard(int id) {
    for (final listing in _listings) {
      listing.add(id);
    }
    _telling.add(id);
    unawaited(
      _crossing(() => _api.forgetJob(id))
          .then<void>(
            (_) {},
            // A native side that could not be told keeps the answer until others push it out: nothing here
            // waits on it.
            onError: (Object _) {},
          )
          .whenComplete(() => _telling.remove(id)),
    );
  }

  /// The answer of the joined job [id] has reached a listener, which is told of once, however many listen.
  void _joinedHeard(int id) {
    if (_unheard.remove(id) != null) _heard(id);
  }

  void _report(JobEventMessage event) {
    _running[event.job]?._progress.add(
      Progress(
        done: event.done,
        total: event.total,
        secondsLeft: event.secondsLeft,
      ),
    );
  }

  /// Ends [job] with what [call], the one call whose answer is the job's, answers.
  void _follow(CraftJob job, Future<ReplyMessage> Function() call) {
    Future<Object?> answer() async {
      final ReplyMessage reply;
      try {
        reply = await _crossing(call);
      } finally {
        // The answer has arrived: the stream closes now, before the answer is decoded, and a report still on its
        // way finds no job to go to.
        _running.remove(job.id);
        unawaited(job._progress.close());
        // The answer of a job this code started is heard as it arrives, and a joined one once it reaches a listener.
        if (job._onHeard == null) {
          _heard(job.id);
        } else {
          _unheard[job.id] = job;
        }
      }
      return _replies.decoded(reply);
    }

    unawaited(
      answer().then(
        job._result.complete,
        onError: (Object error, StackTrace stack) {
          job._result.completeError(
            error is CraftException
                ? error
                : ownWords(
                    'the bridge answered a job in a way this version cannot '
                    'read: $error',
                  ),
            stack,
          );
        },
      ),
    );
    // An app that never asks for the answer must not be failed by it: a failure reaches whoever awaits the
    // result, and nobody else.
    job._result.future.ignore();
  }
}
