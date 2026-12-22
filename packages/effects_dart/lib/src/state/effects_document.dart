// The document's state, as an app holds it.

import 'dart:async';

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart';

import '../core_transport.dart';
import '../effects_engine.dart';
import '../engine_job.dart';
import '../engine_transport.dart';
import '../generated/facade.dart';
import '../own_words.dart';
import 'composition_values.dart';
import 'document_core.dart';
import 'document_found.dart';
import 'document_slice.dart';
import 'editor_values.dart';
import 'history_values.dart';
import 'jobs_values.dart';
import 'project_values.dart';
import 'property_values.dart';
import 'reply_parsers.dart' show HistoryAnswer;
import 'reply_value.dart';

/// What a [EffectsDocument.refresh] answers: how the round it asked for ended, which says what the
/// slices hold now.
enum RefreshOutcome {
  /// The round made the read of every slice that is listened to. Each that was answered is at
  /// least as new as the ask, and [EffectsDocument.error] says whether one was not.
  readEverything,

  /// A [EffectsDocument.burst] is open, and the round left the slices over
  /// [EffectsDocument.heavyReadLength] for its end: they are as they were last read, and their
  /// listeners are told when the burst has ended. Every other slice is at least as new as the ask.
  ///
  /// An app that means no burst to be open and is answered this has one it never ended.
  leftForBurst,

  /// The document ended before a round answered the ask, by its dispose or by a shut down of its
  /// engine: nothing was read for it, and nothing is read any more.
  disposed,
}

/// The state of the document an engine holds, kept as the engine last answered it, and the one
/// door for every call that can change it.
///
/// ```dart
/// final EffectsDocument document = await EffectsDocument.start();
/// final DocumentSlice<CompositionsState> compositions = document.compositions;
/// compositions.addListener(() => print(compositions.value?.compositions));
/// await document.engine.exec('a.command');
/// await document.dispose();
/// ```
///
/// **A document starts its engine, and ends it.** [start] starts an engine natively and answers
/// the document that holds it: the engine is reached through [engine] alone, so no call an app
/// makes of it goes unseen. A restart of the Dart code leaves the engine running, and [running]
/// answers a document of it again, which holds it as the one that started it did. [dispose] ends
/// the document and that engine, and so does `shutDown` of [engine]: either ends the document's
/// state as it is asked. A dispose asks the engine to end
/// only when no shut down through the document has ended it or is ending it, so a dispose after
/// either, or after another dispose, asks for nothing more; after one that failed it asks again,
/// and the engine, which that failure ended all the same, answers with nothing. A call made
/// through [engine] once the document has ended is answered as the engine answers it, and is
/// followed by no round: an ended engine answers every call with a [CraftException] but two, a
/// second `shutDown`, which succeeds and ends nothing, and [EffectsEngine.recovery], which answers
/// what it answered before the end. An app's own tests, and a UI library built on this package,
/// make a document over a transport of their own instead, with no engine:
/// `EffectsDocument(transport)`, whose [dispose] ends the document alone.
///
/// `dart_craft`'s `CraftEngine`, which this package exports, reaches the same native engines with
/// no document in front of them: what is done through one of those is read by no round until
/// [refresh] is asked for.
///
/// **Every call goes through [engine].** The document reads again after every call an app makes
/// that can change it, whether the call succeeded or failed. A call of the engine's method table,
/// the start of an export among them, and a line of the MCP transport can change it unless the
/// engine's own surface marks the method, or every tool the line calls, as changing nothing, as it
/// marks its reads; a line that calls anything but tools, or that is longer than a line the core
/// decodes on the UI isolate, is taken to change it. An export is followed by one more read when it ends. A
/// frame of a composition, a preview and `recovery`, which only tells back what the engine's start
/// did, change nothing and are followed by no read; a template's frame changes it. The one change
/// no call brings is a background task that lands, which the engine applies by itself and tells
/// of: each such word of a `TaskTellingTransport`'s is followed by a read too, the word that tasks
/// may have landed untold among them. An app that changes the document some other way calls
/// [refresh].
///
/// **A read is one round, and rounds never pile up.** A round is one line to the engine that reads
/// the jobs, the editor's state and the history, and then each slice that has a listener. One round
/// runs at a time and exactly one more waits behind it, however many calls are answered meanwhile,
/// so a burst of calls ends with one round that reads once for all of them. There is no timer:
/// nothing is read between a call and its round, nor while a task runs and nothing is called.
///
/// **State is slices.** Each is a [DocumentSlice]: a `ValueListenable` of an immutable value,
/// read only while it is listened to, whose listeners are called only when its value changed.
/// [project], [compositions], [activeComposition], [selection], [playhead], [history] and [jobs]
/// are the document's own. [composition] answers the slices of one composition, by its id, and through it those of a
/// layer and of a property. A slice that holds an id closes when a round does not find what it
/// holds, and is never revived: see [DocumentSlice] for how its listeners are told and how they
/// take what replaces it.
///
/// **A slice that holds an id is kept only while it is read.** When a round starts and nobody
/// listens to anything of a composition, a layer's property tree or a property that was read
/// before, the document lets go of it and closes it, because no round vouches for its id any more.
/// The next ask for it answers a new slice. So a slice is asked of the document where it is
/// listened to, as a widget's `build` does, and is not kept across a time with no listener: one
/// kept so may be closed when its listener comes back, with nobody told. A listener that leaves
/// and one that comes with no round started in between, as when a widget is rebuilt, keep it.
///
/// **A big composition during a burst.** A round holds back every other call to the engine while
/// it is answered, a frame of the preview included, and what a composition's read costs grows with
/// its layers. So a slice of a composition, a layer or a property whose last reply was longer than
/// [heavyReadLength] is read only by a round that is the last for now: one with no round waiting
/// behind it, and with no call made through [engine], and no [burst], that has not ended yet,
/// which would ask for another. Such a round reads the slice in a second line, after everything
/// else, so the other slices are told first and the engine is free between the two. During a
/// burst of calls the other slices stay current, round by round, and the burst still ends with
/// every slice read. The project's read is never left out, however long its reply: it lists the
/// ids the others hold. A burst is calls that overlap: calls made one frame apart, each answered
/// and read before the next is made, are not one, and each is followed by the big read, unless
/// they are made inside [burst], which makes one of them.
///
/// **Nothing here waits for what may never come.** A [refresh] waits for a round, which the engine
/// answers, and for a call that is unanswered, which it answers too. It does not wait for a burst
/// to end: that is the app's own to bring about.
///
/// **A round's line is decoded by the transport.** The document hands it over as JSON, with its
/// own reader of the replies as the second parse ([EngineTransport.mcpJson]), so a line's two
/// parses run wherever the transport decodes it, which for a long line and `dart_craft`'s engine
/// is another isolate.
final class EffectsDocument {
  /// The document of the engine behind [transport].
  ///
  /// [heavyReadLength] is the length of a reply's text above which the slices it backs are read
  /// only by a round that is the last for now; left out, it is [defaultHeavyReadLength]. A length
  /// no reply reaches has every round read every slice, and 0 leaves every slice of a composition,
  /// a layer or a property that was read before to the last round. The length is the document's
  /// for good: one that is to read by another is made again.
  ///
  /// Throws an [InvalidParamsException] that names [heavyReadLength] when it is below 0, which is
  /// no length.
  ///
  /// The engine behind [transport] is whoever made the transport's to end: [dispose] ends the
  /// document alone, and `shutDown` of [engine] ends both.
  EffectsDocument(
    EngineTransport transport, {
    int heavyReadLength = defaultHeavyReadLength,
  }) : this._(
         DocumentCore(
           transport,
           heavyReadLength: _notBelowZero(
             'heavyReadLength',
             heavyReadLength,
             'a length',
           ),
         ),
       );

  EffectsDocument._(this._core) {
    DocumentCore.bind(this, _core);
  }

  /// The length of a reply's text above which the slices it backs are read only by a round that is
  /// the last for now, with none waiting behind it and no call unanswered, unless a document is
  /// given another: 119,250, the reply of a composition of 250 layers.
  ///
  /// The figures it rests on were measured on the acceptance phones, an iPhone 12 Pro and a
  /// Xiaomi 17 Pro Max, the slower of the two setting it:
  ///
  /// - A composition's reply grows by 477 bytes a layer, and its read by about 11 microseconds a
  ///   layer on the Xiaomi and 6 on the iPhone.
  /// - An edit and the round after it took 2.56 to 2.60 ms at 250 layers on the Xiaomi, under the
  ///   quarter of a 60 Hz frame (4.2 ms) a round may hold the engine for. At 500 layers they took
  ///   4.92 to 5.99 ms, over it, and at 1,000 layers 13.58 to 20.69 ms, most of a frame to more
  ///   than one. So 250 layers is the largest size measured that keeps to the quarter.
  /// - The line a round is answered with is parsed twice, and `dart_craft`'s engine decodes it on
  ///   the UI isolate only up to 22,000 bytes, so every round that reads a composition of more
  ///   than about 15 layers is decoded off it, where it stalled no frame at any size measured.
  ///   What a long line costs instead is time before the state arrives: 6.7 ms for a line of
  ///   79,644 bytes, the longest measured.
  ///
  /// The length is counted in the characters of the reply's text, which for the engine's replies
  /// is its bytes but for the characters outside ASCII a name may hold.
  static const int defaultHeavyReadLength = DocumentCore.defaultHeavyReadLength;

  /// Starts an EffectCraft engine natively, and answers the document it holds.
  ///
  /// The engine starts as `EffectsEngine.start` starts one: in [folders], or in the folders the
  /// platform gives the app when there are none, asking for a GPU as [gpu] says, with a document of
  /// its own that it keeps in memory. [heavyReadLength] is the document's, as the constructor
  /// takes it.
  ///
  /// The engine is reached through [engine] alone, so every call an app makes that can change the
  /// document is followed by a read. The document is the engine's one holder: [dispose] ends both,
  /// and so does `shutDown` of [engine]. Short of that the engine runs until the Flutter engine
  /// that started it detaches. A restart of the Dart code does not end it: [running] answers a
  /// document of it again afterwards.
  ///
  /// Throws a [CraftException] for whatever refuses the start, as `EffectsEngine.start` does, and
  /// an [InvalidParamsException] that names [heavyReadLength] when it is below 0: no engine is
  /// started then.
  static Future<EffectsDocument> start({
    Folders? folders,
    GpuChoice gpu = GpuChoice.preferred,
    int heavyReadLength = defaultHeavyReadLength,
  }) async {
    // Refused before an engine is started for it: a start that fails must leave none running.
    _notBelowZero('heavyReadLength', heavyReadLength, 'a length');
    final Completer<void> settled = Completer<void>();
    _starting.add(settled.future);
    try {
      final CoreTransport transport = await CoreTransport.start(
        folders: folders,
        gpu: gpu,
      );
      return _holding(
        transport.handle,
        transport,
        heavyReadLength: heavyReadLength,
      );
    } finally {
      _starting.remove(settled.future);
      settled.complete();
    }
  }

  /// The documents of the EffectCraft engines this Flutter engine started that are still running,
  /// in the order those engines started.
  ///
  /// A hot restart takes the app's Dart code away and leaves its engines running. An app calls
  /// this as it starts, and takes up where it was rather than start a second engine:
  ///
  /// ```dart
  /// final List<EffectsDocument> found = await EffectsDocument.running();
  /// final EffectsDocument document = found.isNotEmpty
  ///     ? found.first
  ///     : await EffectsDocument.start();
  /// ```
  ///
  /// An app that runs one engine for each of its documents takes up each one this answers.
  ///
  /// **What a found document shows.** Its first round reads the whole state, as any round does.
  /// An export its engine is rendering is in [jobs] from the moment the document is answered, with
  /// its progress from then on and its end, and one that ended while no Dart code was there shows
  /// that end. The engine answers no other call until the export it renders has ended, so until
  /// then [jobs] holds the exports with no task of the engine's, every other slice holds nothing
  /// yet, and a [refresh] waits. The round that follows the export's end reads everything, its
  /// history step included. Nothing else is asked of a found engine, and nothing is replayed.
  ///
  /// **Who holds the engine.** A found document is its engine's one holder, as one made by [start]
  /// is, whichever way the engine was started, `EffectsEngine.start` among them: [dispose] ends
  /// the document and the engine, and so does `shutDown` of [engine]. An export running then is
  /// stopped with the engine, as a cancel stops it, and the document tells nothing more of it.
  ///
  /// **One document for one engine, within an isolate.** An engine whose document has not ended
  /// is answered with that document, the one [start] made among them, however often and however
  /// many calls at once ask. A start still under way is waited for, so its engine is answered with
  /// the document that start makes. An engine whose document has ended is not answered while its
  /// end is under way, and that document is never answered again. A shut down that failed has
  /// ended its engine all the same, so such an engine is answered no more either.
  ///
  /// [heavyReadLength] is that of each document made here, as the constructor takes it: a document
  /// answered again keeps its own.
  ///
  /// Throws an [UnsupportedException] that names the platform, as a start does, where the package
  /// registers no engine, an [InvalidParamsException] that names [heavyReadLength] when it is below
  /// 0, and a [CraftException] when the engines or their jobs cannot be listed: no document is
  /// made then. An engine that ends after it was listed leaves a document whose rounds fail as
  /// those of any document over an ended engine do, with typed failures in [error].
  static Future<List<EffectsDocument>> running({
    int heavyReadLength = defaultHeavyReadLength,
  }) async {
    _notBelowZero('heavyReadLength', heavyReadLength, 'a length');
    // An ended document's engine may still be listed, by this listing or one already on its way,
    // until its shut down has been answered: such an engine has no holder to make.
    final Set<int> ending = <int>{
      for (final MapEntry<int, EffectsDocument> held in _holders.entries)
        if (held.value._core.hasEnded.value) held.key,
    };
    _findings.add(ending);
    try {
      final List<FoundEngine> engines = await DocumentFound.finding();
      // The listing can hold an engine whose start has not answered yet: that start's document is
      // the one that holds it.
      while (_starting.isNotEmpty) {
        await Future.wait(_starting.toList());
      }
      return <EffectsDocument>[
        for (final FoundEngine engine in engines)
          if (!ending.contains(engine.identity))
            _holding(
              engine.identity,
              engine.transport,
              heavyReadLength: heavyReadLength,
              foundJobs: engine.jobs,
            ),
      ];
    } finally {
      _findings.remove(ending);
    }
  }

  /// The document that holds each engine alone, by the number the engine is known by, from when
  /// it is made until its engine's shut down has been answered. A static is one per isolate, and
  /// so per Flutter engine, whose engines are its own.
  static final Map<int, EffectsDocument> _holders = <int, EffectsDocument>{};

  /// One set for each [running] under way, gathering the engines whose document ended meanwhile.
  static final Set<Set<int>> _findings = Set<Set<int>>.identity();

  /// The starts under way, each completing once its document is among [_holders] or it failed.
  static final Set<Future<void>> _starting = <Future<void>>{};

  /// The document holding engine [identity] alone behind [transport]: the one way a started
  /// document is made, by [start] over an engine it started and by [running] over one it found,
  /// with the [foundJobs] that engine lists. An engine that has a holder is answered with it.
  static EffectsDocument _holding(
    int identity,
    EngineTransport transport, {
    int heavyReadLength = defaultHeavyReadLength,
    List<EngineJob> foundJobs = const <EngineJob>[],
  }) {
    final EffectsDocument? held = _holders[identity];
    if (held != null) {
      return held;
    }
    late final EffectsDocument document;
    document = EffectsDocument._(
      DocumentCore(
        transport,
        heavyReadLength: heavyReadLength,
        endsEngine: true,
        foundJobs: foundJobs,
        onEngineEnded: () {
          // A later shut down of an ended document must not take a newer document's place away.
          if (identical(_holders[identity], document)) {
            _holders.remove(identity);
          }
        },
      ),
    );
    _holders[identity] = document;
    final ValueListenable<bool> hasEnded = document._core.hasEnded;
    void ended() {
      hasEnded.removeListener(ended);
      for (final Set<int> finding in _findings) {
        finding.add(identity);
      }
    }

    hasEnded.addListener(ended);
    return document;
  }

  final DocumentCore _core;

  /// The length of a reply's text above which this document reads the slices it backs only in a
  /// round that is the last for now: what it was made with, [defaultHeavyReadLength] unless it was
  /// given another. It never changes.
  int get heavyReadLength => _core.heavyReadLength;

  /// The engine an app calls: an [EffectsEngine] whose every call the document sees, and reads
  /// again after when it can have changed the document. Its `shutDown` ends the engine, and the
  /// document as it is asked.
  EffectsEngine get engine => _core.engine;

  /// Asks for a round, and completes when a round that started after the ask has ended, with how
  /// it ended.
  ///
  /// It is for an app that changed the document some other way than through [engine], or that
  /// waits for fresh state. It completes whether or not the round's reads were answered: [error]
  /// says.
  ///
  /// - [RefreshOutcome.readEverything]: every slice that is listened to was read. While calls
  ///   made through [engine] are unanswered in a document with a slice over [heavyReadLength],
  ///   that is when the last of them has been answered and read: the engine answers each, so the
  ///   wait ends.
  /// - [RefreshOutcome.leftForBurst]: a [burst] is open, and the slices over [heavyReadLength] are
  ///   left for its end. A refresh does not wait for a burst, since its end is the app's own to
  ///   bring about: code inside a burst may await one.
  /// - [RefreshOutcome.disposed]: the document ended, by [dispose] or by `shutDown` of [engine],
  ///   before the ask or while it waited, and nothing was read for it.
  Future<RefreshOutcome> refresh() => _core.refresh();

  /// Makes everything [calls] does one burst, and answers what it answers.
  ///
  /// Until the future [calls] returns has completed, with a value or with an error, no round is
  /// the last for now: every round still reads the other slices, and none reads a slice over
  /// [heavyReadLength]. When it has completed the document reads again, and that round, or the last
  /// of those that follow it, reads every slice.
  ///
  /// It is for calls that are paced rather than overlapping, which the document cannot tell from
  /// calls that have nothing to do with each other: a drag that makes one call a frame in a big
  /// composition holds the engine for the big read after every one of them, and inside a burst for
  /// one read when the drag ends.
  ///
  /// ```dart
  /// final Completer<void> dragEnded = Completer<void>();
  /// unawaited(document.burst(() => dragEnded.future));
  /// // On every frame of the drag:
  /// await document.engine.set(path: path, layer: layer, value: value);
  /// // When the drag ends or is cancelled, and when whatever runs it is disposed of:
  /// dragEnded.complete();
  /// ```
  ///
  /// A burst ends when the future of [calls] completes, with an error too: code that throws
  /// inside [calls] ends its burst, and the document reads again. A burst held open from outside,
  /// as the drag above holds its own, ends only when it is completed, so it is completed however
  /// the gesture ends. Bursts may overlap and be made inside one another: no round is the last for
  /// now until every one of them has ended.
  ///
  /// Nothing waits for a burst to end. A [refresh] asked for while one is open completes with the
  /// round it asks for, and answers [RefreshOutcome.leftForBurst] when a slice over
  /// [heavyReadLength] was left for the burst's end. So [calls] may await one.
  ///
  /// A burst that is never ended costs one thing, and nothing bounds it, since the document times
  /// nothing but the gap between two reads of the jobs: a slice over [heavyReadLength] stays as it
  /// was last read until the burst ends or
  /// the document ends. Every other slice is read after every call all the same, and no
  /// call waits. It shows: a [refresh] that answers [RefreshOutcome.leftForBurst] while the app
  /// means no burst to be open says that one was never ended.
  Future<T> burst<T>(Future<T> Function() calls) => _core.door.burst(calls);

  /// What the last round failed with, or `null` when every read of it was answered: the failure
  /// of the round as a whole, when its line was not answered or cannot be read, or else that of
  /// its first read that failed. Each slice has its own [DocumentSlice.error] too.
  ValueListenable<CraftException?> get error => _core.error;

  /// The project: where it is saved, whether it has unsaved changes, and its items.
  DocumentSlice<ProjectState> get project => _core.project;

  /// The project's compositions, each with the id that asks [composition] for its slices.
  DocumentSlice<CompositionsState> get compositions => _core.compositions;

  /// Which composition is active, and which are open.
  DocumentSlice<ActiveCompositionState> get activeComposition =>
      _core.activeComposition;

  /// What is selected: layers, properties, keyframes and mask vertices in the active composition
  /// and in each other one that keeps a selection, and the items of the Project panel.
  DocumentSlice<SelectionState> get selection => _core.selection;

  /// Where the playhead is: the active composition's current time, and each other composition's.
  DocumentSlice<PlayheadState> get playhead => _core.playhead;

  /// The undo history: the states the engine lists with their labels, which one the document is in,
  /// and whether an undo and a redo can take a step. Each round makes it new and whole; nothing here
  /// holds an index or an id of a state from one round to another.
  DocumentSlice<HistoryState> get history => _core.history;

  /// The engine's background work: its own tasks, such as an import that runs with no call from the
  /// app, and the exports started through [engine] or found running by [running].
  ///
  /// A task that ends lands in the engine's document by itself, with no call of the app, and the
  /// engine then tells the document, over a transport that tells it (a `TaskTellingTransport`, as
  /// the one [start] makes is): the word asks for one round, which reads the jobs, listing the task
  /// as finished, and every slice that shows what it made. A word that tasks may have landed untold
  /// asks for the same one round. Between the landing and that round this slice can still show the
  /// task running. Nothing is read while a task runs and nothing is called: the document holds no
  /// timer, and never waits for the tasks, which would block the engine. A document over a
  /// transport that tells of no task shows a landing from the next round its calls ask for, or a
  /// [refresh].
  ///
  /// An export is a job of the bridge, not a task of the engine, and its progress is pushed by the
  /// engine: the slice shows it from the moment `engine.export` answers its job, or [running]
  /// answers a document whose engine is rendering it, through every report, to its end, and a
  /// cancelled one as such. The engine answers no read while it renders, so an export can show
  /// before the first listing of the engine's tasks, with none listed. The engine renders one export at a time, so
  /// one started while another runs is shown running with no progress until the engine begins it.
  /// Of two started together the engine may begin either first, so the one it has not begun is the one
  /// shown with no progress, whichever it is.
  /// A round follows each end, and the history then shows the export's own step, which the engine
  /// makes for every export it has begun, a cancelled one too.
  ///
  /// When the document ends, what it shows of an export is told to nobody any more. A document that
  /// holds its engine ends the engine, which stops a running export as a cancel does: the job's
  /// result says how the export ended, and `EffectsEngine.export`'s docs what stands at its
  /// output. A document made over a transport leaves its exports running, each to its job.
  DocumentSlice<JobsState> get jobs => _core.jobs;

  /// Takes the last step of the history back, as the engine's `edit.undo` does, and answers the
  /// label of the step it took back. Every slice is read again after it, as after every call.
  ///
  /// Whether an undo can be made is [history]'s `canUndo`, which a button shows: the engine decides
  /// when this is asked, and an undo in the first state is refused with the engine's own failure,
  /// which says that there is nothing to undo.
  ///
  /// Throws a [CraftException] with whatever the engine refuses the call with.
  Future<String> undo() async => _stepTaken(
    EngineCommandIds.editUndo,
    'undone',
    await _core.engine.edit.undo(),
  );

  /// Takes the step an undo took back, as the engine's `edit.redo` does, and answers its label.
  /// Every slice is read again after it, as after every call.
  ///
  /// [history]'s `canRedo` says whether one lies ahead. A redo with none, such as one after an edit
  /// that began a branch, is refused with the engine's own failure.
  ///
  /// Throws a [CraftException] with whatever the engine refuses the call with.
  Future<String> redo() async => _stepTaken(
    EngineCommandIds.editRedo,
    'redone',
    await _core.engine.edit.redo(),
  );

  /// Takes the document to [step], one of the states [history] lists, as the engine's
  /// `edit.history.goto` does, and answers the label of the state the engine reached: what a
  /// history panel's click on a state does. Every slice is read again after it, as after every
  /// call.
  ///
  /// [step] is a step of [history]'s value as it stands. The jump names [step]'s state, and the
  /// state that value shows the document in as the one it expects the history to stand at, both
  /// by the ids the engine gave them in the last round that read the history. The engine refuses
  /// it, changing nothing, when the history no longer stands at that state, so a click on a list
  /// the history has moved on from takes the document to no other state. A jump to a state on a
  /// branch makes that branch the working line, as the engine has it.
  ///
  /// Throws an [InvalidParamsException] that says so, and sends nothing, for a step that is not of
  /// [history]'s value as it stands, one of a value an earlier round made among them; and a
  /// [CraftException] with whatever the engine refuses the call with, a [CommandFailedException]
  /// in its own words where the history has moved on from that value or no longer holds [step]'s
  /// state.
  Future<String> goTo(HistoryStep step) async {
    final int place =
        history.value?.steps.indexWhere(
          (HistoryStep each) => identical(each, step),
        ) ??
        -1;
    final HistoryAnswer? read = _core.lastHistory;
    if (read == null || place < 0) {
      throw argumentRefusal(
        '$step is no step of the history as the document holds it now',
      );
    }
    return _stepTaken(
      EngineCommandIds.editHistoryGoto,
      'label',
      await _core.engine.edit.history.goto(
        id: read.ids[place],
        expect: read.current,
      ),
    );
  }

  /// The label of the step [reply], the answer of the command [command], names under [field].
  static String _stepTaken(String command, String field, Object? reply) =>
      ReplyValue(command, reply)[field].text;

  /// The slices of the composition whose id is [id], as [compositions] lists it.
  CompositionSlices composition(int id) => CompositionSlices._(_core, id);

  /// Ends the document: no round starts any more, no slice tells its listeners anything more, and
  /// a [refresh] that waits completes, answering [RefreshOutcome.disposed]. Called by a listener
  /// as it is told, it lets the slice that is telling reach the rest of its own listeners, and no
  /// other slice tells anyone. All of that is done when this returns.
  ///
  /// A document that holds its engine ([start], [running]) ends the engine too, as `shutDown` of
  /// [engine] does, and the future completes once the engine has ended, or fails with the engine's
  /// typed failure when its end failed, which has ended it all the same. The engine is asked to end
  /// once: a dispose after `shutDown` of [engine], or after another dispose, asks nothing more and
  /// answers as that end does, unless that end failed, when it asks again, and the ended engine
  /// answers that with nothing. An export that runs then ends with the
  /// engine, as [jobs] says. A document made over a transport leaves the engine behind it running,
  /// its exports among what runs, and completes at once.
  Future<void> dispose() => _core.end();
}

/// The slices of one composition, held by its id.
///
/// Each closes when a round does not find the composition among the project's any more, or when
/// the engine answers another project's identity than the round before: the engine gives an id
/// out again whenever it replaces the project, which opening a file, starting or closing a
/// project and reverting do, even to the project that was already open. A save, a save under
/// another name, an undo and a redo keep the project's identity, so no slice closes for them.
///
/// That is the round that follows the open, which has not ended when the call that made it
/// answers. A slice asked for in between holds an id of the document as it was, so that round
/// closes it too: an app that opens a project and then asks for slices awaits
/// [EffectsDocument.refresh] first, or takes a closed slice's replacement as any other.
final class CompositionSlices {
  const CompositionSlices._(this._core, this.id);

  final DocumentCore _core;

  /// The composition's id.
  final int id;

  /// The composition's own figures: its size, frame rate, duration, background and resolution.
  DocumentSlice<CompositionState> get settings => _core.settingsOf(id);

  /// The composition's layers, from the top one down: the rows of a timeline. Its listeners are
  /// called when any layer changed; [layer] answers one row alone.
  DocumentSlice<CompositionLayers> get layers => _core.layersOf(id);

  /// The composition's work area.
  DocumentSlice<WorkArea> get workArea => _core.workAreaOf(id);

  /// The slices of the layer whose id is [id], as [layers] lists it.
  LayerSlices layer(int id) => LayerSlices._(_core, this.id, id);
}

/// The slices of one layer, held by its composition's id and its own.
///
/// Each closes when its composition's do, and when a round does not find the layer any more.
final class LayerSlices {
  const LayerSlices._(this._core, this.composition, this.id);

  final DocumentCore _core;

  /// The id of the layer's composition.
  final int composition;

  /// The layer's id.
  final int id;

  /// The layer as its composition lists it: one row of a timeline, whose listeners are called
  /// when this layer changed and not when another did.
  DocumentSlice<LayerState> get row => _core.rowOf(composition, id);

  /// The layer's property tree, [depth] groups deep: 1 lists the layer's groups without what is in
  /// them, each that holds something marked as truncated, and a greater depth opens them. 0 is the
  /// layer's own group alone, marked as truncated.
  ///
  /// The values are those at the playhead of the layer's own composition, whichever composition is
  /// active, and the value's `time` says which time that was.
  ///
  /// The slice closes too when the engine answers that there is no such layer, when it answers
  /// for another layer, and when the tree comes to be another layer's than the one first read. The
  /// engine takes a number that is no layer's id for a layer's place in its composition, so a
  /// slice asked for with an id no layer has is answered with another layer's tree: it closes at
  /// that read, and never shows it.
  ///
  /// Throws an [InvalidParamsException] that names [depth] when it is below 0, which is no depth:
  /// the engine would take it for the whole tree.
  DocumentSlice<LayerPropertiesState> properties({int depth = 1}) =>
      _core.treeOf(composition, id, _notBelowZero('depth', depth, 'a depth'));

  /// The property at [path], as a node of [properties] gives it, with its value at the playhead of
  /// the layer's own composition and its keyframes.
  ///
  /// The slice closes too when the engine answers that there is no such property or no such
  /// layer, when it answers for another layer, as it does for a number that is no layer's id, and
  /// when the path comes to name another property than the one first read.
  DocumentSlice<PropertyState> property(String path) =>
      _core.propertyOf(composition, id, path);
}

/// [value], the argument [name], which counts something and so is 0 or more.
///
/// Throws an [InvalidParamsException] that names the argument and says [what] it is when it is
/// below 0: a wrong argument is refused by its name, as a call's parameter that is not JSON is,
/// and never taken for another.
int _notBelowZero(String name, int value, String what) {
  if (value >= 0) {
    return value;
  }
  throw argumentRefusal('$name is $value: $what is 0 or more');
}
