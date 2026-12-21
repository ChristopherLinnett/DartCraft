// The state layer's own machinery: what a round reads, what its replies change, which slices
// close, and who is told. `EffectsDocument` is its public face.

import 'dart:async';

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart';

import '../effects_engine.dart';
import '../engine_job.dart';
import '../engine_methods.dart';
import '../engine_transport.dart';
import '../export_ending.dart';
import '../own_words.dart';
import '../reply_shape.dart';
import 'composition_values.dart';
import 'document_door.dart';
import 'document_reads.dart';
import 'document_slice.dart';
import 'editor_values.dart';
import 'effects_document.dart' show RefreshOutcome;
import 'history_values.dart';
import 'jobs_values.dart';
import 'project_values.dart';
import 'property_values.dart';
import 'reply_parsers.dart';
import 'round_line.dart';
import 'round_scheduler.dart';

/// What one round's replies changed, gathered while they are taken in and acted on once every
/// value is in place, so that a listener never sees half a round.
final class _Changes {
  /// What a round changed in a document that has ended when [_hasEnded] says so.
  _Changes(this._hasEnded);

  /// Whether the document has ended, which a listener may bring about as it is told.
  final bool Function() _hasEnded;

  /// The slices whose value changed, or that closed, in the order they did.
  final Set<StateSlice<Object>> toAnnounce = <StateSlice<Object>>{};

  /// What each slice's read failed with, `null` for a read that was answered.
  final Map<StateSlice<Object>, CraftException?> failures =
      <StateSlice<Object>, CraftException?>{};

  /// The first failure among the reads.
  CraftException? firstFailure;

  /// Whether a read answered another project identity than the one the document last read: the
  /// engine replaced the project, so every id a slice holds may name something else.
  bool projectReplaced = false;

  /// Notes that [slices] were read with [failure], `null` when they were answered.
  void read(Iterable<StateSlice<Object>> slices, CraftException? failure) {
    firstFailure ??= failure;
    for (final StateSlice<Object> slice in slices) {
      failures[slice] = failure;
    }
  }

  /// Closes [slices], for their listeners to be told.
  void close(Iterable<StateSlice<Object>> slices) {
    for (final StateSlice<Object> slice in slices) {
      if (slice.close()) {
        toAnnounce.add(slice);
      }
      failures[slice] = null;
    }
  }

  /// Gives [value] to [slice], for its listeners to be told when that changed it.
  void give<T extends Object>(StateSlice<T>? slice, T value) {
    if (slice != null && slice.take(value)) {
      toAnnounce.add(slice);
    }
  }

  /// Tells everyone: the failures first, then each changed slice once. A listener that disposes
  /// of the document ends the telling: no other slice tells anyone after it.
  void announce() {
    for (final MapEntry<StateSlice<Object>, CraftException?> read
        in failures.entries) {
      if (_hasEnded()) {
        return;
      }
      read.key.fail(read.value);
    }
    for (final StateSlice<Object> slice in toAnnounce) {
      if (_hasEnded()) {
        return;
      }
      slice.announce();
    }
  }
}

/// The identity of the project the engine last answered, which is all the document holds of it:
/// the engine gives every project one, and another one whenever it replaces the project.
final class _ProjectIdentity {
  int? _last;

  /// Takes in [epoch], which a read just answered, and says whether it is another than the last
  /// one answered. The first answer is no replacement: nothing was held before it.
  bool replacedBy(int epoch) {
    final bool replaced = _last != null && _last != epoch;
    _last = epoch;
    return replaced;
  }
}

/// What one read feeds: the slices it backs, and what it was last answered with.
sealed class _Source<R extends Object> {
  _Source(this.read);

  /// The read. A source whose read depends on what an earlier read of the round found says so by
  /// setting it again before the round's line is made.
  DocumentRead<R> read;

  /// The text of the read's last good reply, which a reply is compared with before it is parsed.
  String? lastText;

  /// What the read last answered. It is held only while every round makes the read.
  R? last;

  /// The read as a line makes it.
  RoundRead get asked => RoundRead(read, lastText: lastText);

  /// The slices the read backs.
  Iterable<StateSlice<Object>> get slices;

  /// Whether anyone listens to a slice the read backs.
  bool get isListened =>
      slices.any((StateSlice<Object> slice) => slice.isListened);

  /// Whether [value] is what the read answers: a round's replies come back through a transport,
  /// which an app may have written, so nothing says they are before this does.
  bool accepts(Object value) => value is R;

  /// Takes in [value], which the read was just answered with.
  void answered(R value, _Changes changes);

  /// Lets go of what the read last answered, when a round does not make it any more.
  void forget() {
    lastText = null;
    last = null;
  }
}

final class _JobsSource extends _Source<JobsAnswer> {
  _JobsSource(void Function() ask)
    : jobs = StateSlice<JobsState>(ask),
      super(const ReadJobs());

  /// The slice of the jobs: what [exports] gives, and what the last read listed.
  final StateSlice<JobsState> jobs;

  /// The exports the document follows, the oldest first.
  final List<_Export> exports = <_Export>[];

  @override
  Iterable<StateSlice<Object>> get slices => <StateSlice<Object>>[jobs];

  /// The state of the jobs with [answer] as the engine's tasks, and the exports as they stand. An
  /// export is told before the engine has answered any listing, which it does only once the
  /// export it renders has ended: until then, with no [answer], no task is known.
  JobsState stateOf(JobsAnswer? answer) => JobsState(
    tasks: answer?.running ?? const <EngineTask>[],
    finished: answer?.finished ?? const <FinishedTask>[],
    exports: List<ExportState>.unmodifiable(
      exports.map((_Export export) => export.state),
    ),
  );

  @override
  void answered(JobsAnswer value, _Changes changes) =>
      changes.give(jobs, stateOf(value));
}

/// One export the document follows, and how it stands.
final class _Export {
  _Export(this.job)
    : state = ExportState(id: job.id, phase: ExportPhase.running);

  final EngineJob job;

  /// How the export stands now.
  ExportState state;

  StreamSubscription<Progress>? progress;
}

final class _StateSource extends _Source<StateAnswer> {
  _StateSource(void Function() ask, this._identity)
    : active = StateSlice<ActiveCompositionState>(ask),
      selection = StateSlice<SelectionState>(ask),
      playhead = StateSlice<PlayheadState>(ask),
      super(const ReadState());

  final StateSlice<ActiveCompositionState> active;
  final StateSlice<SelectionState> selection;
  final StateSlice<PlayheadState> playhead;
  final _ProjectIdentity _identity;

  @override
  Iterable<StateSlice<Object>> get slices => <StateSlice<Object>>[
    active,
    selection,
    playhead,
  ];

  @override
  void answered(StateAnswer value, _Changes changes) {
    changes.projectReplaced |= _identity.replacedBy(value.projectEpoch);
    changes
      ..give(active, value.active)
      ..give(selection, value.selection)
      ..give(playhead, value.playhead);
  }
}

final class _HistorySource extends _Source<HistoryAnswer> {
  _HistorySource(void Function() ask)
    : history = StateSlice<HistoryState>(ask),
      super(const ReadHistory());

  /// The slice of the history.
  final StateSlice<HistoryState> history;

  @override
  Iterable<StateSlice<Object>> get slices => <StateSlice<Object>>[history];

  @override
  void answered(HistoryAnswer value, _Changes changes) =>
      changes.give(history, value.state);
}

final class _ProjectSource extends _Source<ProjectAnswer> {
  _ProjectSource(void Function() ask, this._identity)
    : project = StateSlice<ProjectState>(ask),
      compositions = StateSlice<CompositionsState>(ask),
      super(const ReadProject());

  final StateSlice<ProjectState> project;
  final StateSlice<CompositionsState> compositions;
  final _ProjectIdentity _identity;

  @override
  Iterable<StateSlice<Object>> get slices => <StateSlice<Object>>[
    project,
    compositions,
  ];

  /// The ids of the compositions the project last listed, or `null` when it is not being read.
  Set<int>? get listed => last == null
      ? null
      : <int>{
          for (final CompositionSummary composition
              in last!.compositions.compositions)
            composition.id,
        };

  @override
  void answered(ProjectAnswer value, _Changes changes) {
    changes.projectReplaced |= _identity.replacedBy(value.projectEpoch);
    changes
      ..give(project, value.project)
      ..give(compositions, value.compositions);
  }

  @override
  void forget() {
    super.forget();
    project.take(null);
    compositions.take(null);
  }
}

/// A source that holds an id: what it backs is of one composition, and closes when a round does
/// not find it any more.
sealed class _IdSource<R extends Object> extends _Source<R> {
  _IdSource(super.read);

  /// The id of the composition.
  int get comp;
}

final class _CompositionSource extends _IdSource<CompositionAnswer> {
  _CompositionSource(this.comp, this._ask) : super(ReadComposition(comp));

  @override
  final int comp;
  final void Function() _ask;

  StateSlice<CompositionState>? _settings;
  StateSlice<CompositionLayers>? _layers;
  StateSlice<WorkArea>? _workArea;
  final Map<int, StateSlice<LayerState>> _rows =
      <int, StateSlice<LayerState>>{};

  /// The layers the composition last listed, by id.
  Map<int, LayerState> _byId = const <int, LayerState>{};

  /// A slice that starts with [value], which is what the last round read when there is one.
  StateSlice<T> _seeded<T extends Object>(T? value) =>
      StateSlice<T>(_ask)..take(value);

  StateSlice<CompositionState> get settings =>
      _settings ??= _seeded(last?.settings);

  StateSlice<CompositionLayers> get layers => _layers ??= _seeded(last?.layers);

  StateSlice<WorkArea> get workArea => _workArea ??= _seeded(last?.workArea);

  StateSlice<LayerState> row(int layer) =>
      _rows[layer] ??= _seeded(_byId[layer]);

  /// Whether the composition was read and does not list [layer].
  bool lacks(int layer, {Set<int>? listed}) => listed != null
      ? !listed.contains(layer)
      : last != null && !_byId.containsKey(layer);

  @override
  Iterable<StateSlice<Object>> get slices => <StateSlice<Object>>[
    ?_settings,
    ?_layers,
    ?_workArea,
    ..._rows.values,
  ];

  @override
  void answered(CompositionAnswer value, _Changes changes) {
    _byId = <int, LayerState>{
      for (final LayerState layer in value.layers.layers) layer.id: layer,
    };
    changes
      ..give(_settings, value.settings)
      ..give(_layers, value.layers)
      ..give(_workArea, value.workArea);
    for (final MapEntry<int, StateSlice<LayerState>> row in _rows.entries) {
      final LayerState? layer = _byId[row.key];
      if (layer != null) {
        changes.give(row.value, layer);
      }
    }
  }

  /// Closes the rows of the layers the composition does not list, as [listed] when it is given
  /// and as the last answer taken in otherwise, and forgets the value held of each, so that the
  /// seed of a row asked for later is never a retired layer's. This composition's row store is the
  /// only one: trees and properties start empty.
  void closeUnlistedRows(_Changes changes, {Set<int>? listed}) {
    if (listed != null) {
      // A listing no value was taken in from still says which layers are gone, and what is held
      // of a layer that is gone seeds nothing: a row asked for next starts empty and reads.
      _byId = <int, LayerState>{
        for (final MapEntry<int, LayerState> held in _byId.entries)
          if (listed.contains(held.key)) held.key: held.value,
      };
    }
    _rows.removeWhere((int layer, StateSlice<LayerState> row) {
      if (!lacks(layer, listed: listed)) {
        return false;
      }
      changes.close(<StateSlice<Object>>[row]);
      return true;
    });
  }

  @override
  void forget() {
    super.forget();
    _byId = const <int, LayerState>{};
  }
}

/// A source that holds one layer of one composition, which has one slice and one uid to know what
/// it reads by.
sealed class _LayerHeldSource<R extends Object> extends _IdSource<R> {
  _LayerHeldSource(super.read, this.comp, this.layer, void Function() ask)
    : slice = StateSlice<R>(ask);

  @override
  final int comp;
  final int layer;
  final StateSlice<R> slice;

  /// The uid the first reply answered, which every later one must answer too: a path or an id
  /// that comes to name something else is not what the slice was asked for.
  int? uid;

  /// The uid [value] answers.
  int uidOf(R value);

  @override
  Iterable<StateSlice<Object>> get slices => <StateSlice<Object>>[slice];

  /// Whether [value] is of something else than the first reply was.
  bool isOfAnother(R value) => (uid ??= uidOf(value)) != uidOf(value);

  /// Whether [value] is of something else than a reply already taken in was: a first reply that
  /// nothing vouches for yet settles nothing.
  bool isKnownOfAnother(R value) {
    final int? known = uid;
    return known != null && known != uidOf(value);
  }

  @override
  void answered(R value, _Changes changes) => changes.give(slice, value);
}

final class _TreeSource extends _LayerHeldSource<LayerPropertiesState> {
  _TreeSource(int comp, int layer, this.depth, void Function() ask)
    : super(ReadLayerProperties(comp, layer, depth), comp, layer, ask);

  final int depth;

  /// Sets what the next read asks for, for the playhead [playhead] says the layer's composition
  /// has: the engine reads a tree at the playhead of the composition that is active, so a layer of
  /// another composition is asked for that composition's own time. Before any playhead is known the
  /// engine's own choice stands, and the tree's own `time` says what it was.
  void aim(PlayheadState? playhead) {
    read = ReadLayerProperties(
      comp,
      layer,
      depth,
      time: playhead == null || playhead.composition == comp
          ? null
          : playhead.secondsOf(comp),
    );
  }

  /// Whether [outcome], what a line answered this read with, holds the tree at another time than
  /// the one [playhead], read in the same line, gives the layer's composition: the line was made
  /// before its own read of the playhead was answered, so the round reads the tree again rather
  /// than show it at a time that is not its composition's.
  bool isAtAnotherTime(ReadOutcome outcome, PlayheadState? playhead) {
    final LayerPropertiesState? tree = switch (outcome) {
      ReadAnswered(:final Object value) =>
        value is LayerPropertiesState ? value : null,
      ReadUnchanged() => last,
      ReadFailed() => null,
    };
    return playhead != null &&
        tree != null &&
        (tree.time * EngineTicks.perSecond).round() != playhead.ticksOf(comp);
  }

  @override
  int uidOf(LayerPropertiesState value) => value.root.uid;
}

final class _PropertySource extends _LayerHeldSource<PropertyState> {
  _PropertySource(int comp, int layer, this.path, void Function() ask)
    : super(ReadProperty(comp, layer, path), comp, layer, ask);

  final String path;

  @override
  int uidOf(PropertyState value) => value.uid;
}

/// The state layer of one document: it runs the rounds, keeps what they read and tells the slices'
/// listeners what changed.
final class DocumentCore {
  /// The state layer of the engine behind [transport], which reads a slice whose last reply was
  /// longer than [heavyReadLength] only in a round that is the last for now, and whose [end] ends
  /// that engine too when [endsEngine] says the document holds it alone. The exports among
  /// [foundJobs], the jobs of an engine found still running after a restart of the Dart code, join
  /// the exports the way one started through the door does. [onEngineEnded] is called each time a
  /// shut down asked through the document has been answered, whether it ended the engine or failed.
  DocumentCore(
    EngineTransport transport, {
    this.heavyReadLength = defaultHeavyReadLength,
    this.endsEngine = false,
    List<EngineJob> foundJobs = const <EngineJob>[],
    void Function() onEngineEnded = _nobodyToTell,
  }) : _transport = transport {
    // What a refresh is told is said here, once. A round that answers its waiters leaves reads
    // for later only when a burst is open, and the scheduler is stopped only when the document
    // ends. A round of a document that has ended says that it left reads too, to nobody: the
    // scheduler has told every waiter of the end by then. And the scheduler says it of a round
    // that throws, which this one does not: what a read fails with is caught and kept as the
    // read's.
    _scheduler = RoundScheduler<RefreshOutcome>(
      _roundThatTells,
      readEverything: RefreshOutcome.readEverything,
      leftForLater: RefreshOutcome.leftForBurst,
      stopped: RefreshOutcome.disposed,
    );
    door = DocumentDoor(
      transport,
      _askForRound,
      dispose,
      onEngineEnded,
      _followExport,
    );
    engine = EffectsEngine(door);
    _jobs = _JobsSource(_askForRound);
    _state = _StateSource(_askForRound, _identity);
    _history = _HistorySource(_askForRound);
    _project = _ProjectSource(_askForRound, _identity);
    // The exports a found engine lists join the slice as one started in this isolate does: each
    // shows through every progress report still to come and the end its result carries, and each
    // end asks for the round that reads what it left. A job of another method is none of them.
    // The slice holds a value from here on, so no first listener asks for the first round: it is
    // asked for here, and the engine answers it once the export it is rendering has ended.
    final List<EngineJob> exports = <EngineJob>[
      for (final EngineJob job in foundJobs)
        if (job.method == EngineMethods.export) job,
    ];
    exports.forEach(_followExport);
    if (exports.isNotEmpty) {
      _askForRound();
    }
  }

  static void _nobodyToTell() {}

  /// The length of a reply's text above which the slices it backs are read only by a round that is
  /// the last for now, unless a document is given another: the reply of a composition of 250
  /// layers, at the 477 bytes a layer the engine answers.
  static const int defaultHeavyReadLength = 250 * 477;

  /// The length of a reply's text above which this document reads the slices it backs only in a
  /// round that is the last for now: what it was made with, and never another.
  final int heavyReadLength;

  /// Whether the document holds its engine alone, which it then ends when it ends: an engine
  /// nobody else holds. The one that started it holds it alone, and so does one found over an
  /// engine that outlived a restart of the Dart code. One made over a transport leaves the
  /// engine to whoever made the transport.
  final bool endsEngine;

  static final Expando<DocumentCore> _cores = Expando<DocumentCore>(
    'the state layer of a document',
  );

  /// Makes [core] the state layer of [document], which [of] then answers.
  static void bind(Object document, DocumentCore core) =>
      _cores[document] = core;

  /// The state layer of [document], for the libraries of this package an app does not see.
  static DocumentCore of(Object document) =>
      _cores[document] ??
      (throw StateError('$document is no document of this package'));

  final EngineTransport _transport;
  late final RoundScheduler<RefreshOutcome> _scheduler;

  /// The door every call of the document's engine goes through.
  late final DocumentDoor door;

  /// The engine whose calls the document sees.
  late final EffectsEngine engine;

  final _ProjectIdentity _identity = _ProjectIdentity();

  /// Whether the round that runs has read the project's identity, which an answer that carries
  /// ids is taken in only after: an id names an object of one project, and an answer read
  /// without knowing which project it was read in may belong to a replacement that reuses the id.
  bool _identityRead = false;

  /// What the round's reads of the identity failed with, `null` when they did not, for the slices
  /// whose answers the round withholds.
  CraftException? _identityFailure;

  /// The slices a round leaves for a later read, which a round that reads no identity gives its
  /// error as it does the slices it reads.
  List<_IdSource<Object>> _deferred = const <_IdSource<Object>>[];
  late final _JobsSource _jobs;
  late final _StateSource _state;
  late final _HistorySource _history;
  late final _ProjectSource _project;
  final Map<int, _CompositionSource> _compositions =
      <int, _CompositionSource>{};
  final Map<(int, int, int), _TreeSource> _trees =
      <(int, int, int), _TreeSource>{};
  final Map<(int, int, String), _PropertySource> _properties =
      <(int, int, String), _PropertySource>{};

  final ValueNotifier<CraftException?> _error = ValueNotifier<CraftException?>(
    null,
  );

  final ValueNotifier<bool> _ended = ValueNotifier<bool>(false);

  /// Whether the document has ended, by [dispose] or by a shut down asked of its engine. It turns
  /// `true` once, as the document ends, and whoever holds something open for the document, as a
  /// gesture holds its burst, lets go of it then.
  ValueListenable<bool> get hasEnded => _ended;

  bool get _disposed => _ended.value;

  /// What the last round failed with, or `null` when every read of it was answered.
  ValueListenable<CraftException?> get error => _error;

  /// The slice of the project.
  StateSlice<ProjectState> get project => _project.project;

  /// The slice of the project's compositions.
  StateSlice<CompositionsState> get compositions => _project.compositions;

  /// The slice of the active composition.
  StateSlice<ActiveCompositionState> get activeComposition => _state.active;

  /// The slice of the selection.
  StateSlice<SelectionState> get selection => _state.selection;

  /// The slice of the playhead.
  StateSlice<PlayheadState> get playhead => _state.playhead;

  /// The slice of the undo history.
  StateSlice<HistoryState> get history => _history.history;

  /// The slice of the engine's background work.
  StateSlice<JobsState> get jobs => _jobs.jobs;

  _CompositionSource _composition(int comp) =>
      _compositions[comp] ??= _CompositionSource(comp, _askForRound);

  /// The slice of the own figures of the composition [comp].
  StateSlice<CompositionState> settingsOf(int comp) =>
      _composition(comp).settings;

  /// The slice of the layers of the composition [comp].
  StateSlice<CompositionLayers> layersOf(int comp) => _composition(comp).layers;

  /// The slice of the work area of the composition [comp].
  StateSlice<WorkArea> workAreaOf(int comp) => _composition(comp).workArea;

  /// The slice of the layer [layer] of the composition [comp], as its composition lists it.
  StateSlice<LayerState> rowOf(int comp, int layer) =>
      _composition(comp).row(layer);

  /// The slice of the property tree of [layer] in [comp], [depth] groups deep.
  StateSlice<LayerPropertiesState> treeOf(int comp, int layer, int depth) =>
      (_trees[(comp, layer, depth)] ??= _TreeSource(
        comp,
        layer,
        depth,
        _askForRound,
      )).slice;

  /// The slice of the property at [path] of [layer] in [comp].
  StateSlice<PropertyState> propertyOf(int comp, int layer, String path) =>
      (_properties[(comp, layer, path)] ??= _PropertySource(
        comp,
        layer,
        path,
        _askForRound,
      )).slice;

  /// Asks for a round, and answers when a round that started after the ask has ended, with how
  /// it ended: it read every slice that is listened to, or a burst that is open kept the slices
  /// over [heavyReadLength] for its end. Once the document has ended, the answer is that.
  Future<RefreshOutcome> refresh() => _scheduler.request();

  void _askForRound() => unawaited(_scheduler.request());

  /// What the last read of the jobs answered, or `null` before the first.
  JobsAnswer? get lastJobs => _jobs.last;

  /// What the last round that read the history answered, or `null` before the first: [history]'s
  /// value is its `state`, or a value equal to it, and its ids are the engine's for that value's
  /// steps.
  HistoryAnswer? get lastHistory => _history.last;

  /// How long after a read of the jobs was answered the next one is sent, while a task runs.
  static const Duration jobsPollGap = Duration(milliseconds: 100);

  /// Whether the jobs are being followed: one read of them alone is in flight, or waits out
  /// [jobsPollGap].
  bool _following = false;

  /// How many reads of the jobs were answered, a round's and one made alone: the gap before the
  /// next read alone is counted from the last of them.
  int _jobsReads = 0;

  /// The read of the jobs alone that is in flight, which completes once its answer was taken in,
  /// or `null` when none is.
  Future<void>? _jobsAlone;

  /// How the document waits out [jobsPollGap]: a timer that fires once, started only when the read
  /// before was answered, and cancelled when the document ends, so that nothing is left scheduled
  /// by a document that has ended. A library the package does not export can set another, which is
  /// how a test holds the time.
  late Future<void> Function(Duration gap) _pause = _waitOut;

  /// The timer of the gap being waited out, and what it completes when it fires.
  Timer? _gap;
  Completer<void>? _gapPassed;

  Future<void> _waitOut(Duration gap) {
    final Completer<void> passed = _gapPassed = Completer<void>();
    _gap = Timer(gap, _endGap);
    return passed.future;
  }

  /// Ends the gap being waited out, by its timer or by the document's end.
  void _endGap() {
    _gap?.cancel();
    _gap = null;
    final Completer<void>? passed = _gapPassed;
    _gapPassed = null;
    passed?.complete();
  }

  /// Waits out [jobsPollGap] with [pause] from now on.
  void pauseJobsPollWith(Future<void> Function(Duration gap) pause) =>
      _pause = pause;

  /// Reads the jobs alone, outside any round, and asks for a round when the read lists a finished
  /// task the read before it did not: that task has landed in the engine's document since the read
  /// before, by itself or as this read was answered, so the other slices are behind the engine.
  ///
  /// A read alone and a round's line are never in flight together, nor two reads alone. One asked
  /// for while a round runs or is about to start is that round's, which reads the jobs before
  /// anything else, and is not sent; one asked for while another is in flight waits for that one,
  /// and is not sent either; and a round that starts while one is in flight sends its line once it
  /// was answered. A long line is decoded off the UI isolate and a short one on it, so two lines in
  /// flight together could be taken in in the other order than the engine answered them, the older
  /// jobs last.
  ///
  /// Throws a [CraftException] when the read fails, to the one that sent it.
  Future<void> readJobsAlone() async {
    final Future<void>? inFlight = _jobsAlone;
    if (inFlight != null) {
      return inFlight;
    }
    if (_scheduler.isBusy) {
      return;
    }
    final Completer<void> takenIn = Completer<void>();
    _jobsAlone = takenIn.future;
    try {
      final Set<String> before = <String>{...?_jobs.last?.finishedIds};
      final ReadOutcome outcome = (await _send(<RoundRead>[_jobs.asked]))
          .single;
      _jobsReads++;
      switch (outcome) {
        case ReadUnchanged():
          return;
        case ReadFailed(:final CraftException failure):
          throw failure;
        case ReadAnswered(:final String text, :final Object value):
          if (value is! JobsAnswer) {
            throw _misread(_jobs.read.tool);
          }
          _jobs
            ..lastText = text
            ..last = value;
          _publishJobs();
          if (!_disposed && !before.containsAll(value.finishedIds)) {
            _askForRound();
          }
      }
    } finally {
      _jobsAlone = null;
      takenIn.complete();
    }
  }

  /// Tells whoever listens to the jobs what they are now: the engine's last listing and the
  /// exports as they stand. With neither a listing nor an export there is nothing to tell.
  void _publishJobs() {
    final JobsAnswer? answer = _jobs.last;
    if (_disposed || (answer == null && _jobs.exports.isEmpty)) {
      return;
    }
    (_Changes(
      () => _disposed,
    )..give(_jobs.jobs, _jobs.stateOf(answer))).announce();
  }

  /// Follows the jobs while a task runs: reads them alone, one read at a time, each sent
  /// [jobsPollGap] after the last read of the jobs was answered, and stops when no task runs, when
  /// a read fails, or when the document ends. Nothing sends a read while the one before is
  /// unanswered, a round's among them, and nothing here waits for the tasks: the engine's own
  /// `jobs.wait` blocks it. A round reads the jobs first, so one that runs while a task does is
  /// the read the gap after it is counted from.
  ///
  /// A read that fails is the round's failure as [error] says, and the next round that lists a
  /// running task follows them again.
  void _followJobs() {
    final JobsAnswer? answer = _jobs.last;
    if (_following || _disposed || answer == null || answer.running.isEmpty) {
      return;
    }
    _following = true;
    unawaited(_pollJobs());
  }

  Future<void> _pollJobs() async {
    try {
      while (!_disposed && (_jobs.last?.running.isNotEmpty ?? false)) {
        final int readsBefore = _jobsReads;
        await _pause(jobsPollGap);
        if (_disposed) {
          return;
        }
        if (_jobsReads == readsBefore) {
          await readJobsAlone();
        }
      }
    } on CraftException catch (failure) {
      _report(failure);
    } finally {
      _following = false;
    }
  }

  /// Takes in an export started through the door or found running: the slice of the jobs shows it from
  /// now on, through every report of its progress, to its end, and the document reads again when
  /// it ends, since the engine applied what the export changed only then.
  void _followExport(EngineJob job) {
    if (_disposed) {
      return;
    }
    final _Export export = _Export(job);
    _jobs.exports.add(export);
    export.progress = job.progress.listen((Progress progress) {
      if (export.state.isRunning) {
        _setExport(export, progress: progress);
      }
    });
    unawaited(
      job.result.then<void>(
        (Object? _) => _endExport(export, ExportPhase.succeeded),
        onError: (Object failure) {
          final (ExportPhase phase, CraftException? why) = exportEnding(
            failure,
          );
          _endExport(export, phase, failure: why);
        },
      ),
    );
    _publishJobs();
  }

  void _setExport(
    _Export export, {
    ExportPhase? phase,
    Progress? progress,
    CraftException? failure,
  }) {
    final ExportState was = export.state;
    export.state = ExportState(
      id: was.id,
      phase: phase ?? was.phase,
      progress: progress ?? was.progress,
      failure: failure == null ? was.failure : failure.message,
    );
    // Before anyone is told, so that nobody is shown more ended exports than are kept.
    if (!export.state.isRunning) {
      _dropEndedExports();
    }
    _publishJobs();
  }

  void _endExport(
    _Export export,
    ExportPhase phase, {
    CraftException? failure,
  }) {
    // The job closed its progress as its answer arrived, which ended the subscription.
    if (_disposed) {
      return;
    }
    _setExport(export, phase: phase, failure: failure);
    // The history shows the export's own step only once the export has ended, and a read made
    // while it ran waited behind it: one more round reads what it left.
    door.changeAnswered();
  }

  /// Lets go of the oldest exports that ended, beyond [JobsState.keptExports].
  void _dropEndedExports() {
    final List<_Export> ended = <_Export>[
      for (final _Export export in _jobs.exports)
        if (!export.state.isRunning) export,
    ];
    for (final _Export export in ended.take(
      ended.length - JobsState.keptExports > 0
          ? ended.length - JobsState.keptExports
          : 0,
    )) {
      _jobs.exports.remove(export);
    }
  }

  /// Makes [read] alone, outside any round, and answers what it holds.
  ///
  /// The read asks for no round, and is no round's: what a round compares its own reads with stays
  /// what the last round read.
  ///
  /// Throws a [CraftException] when the read fails.
  Future<R> readAlone<R extends Object>(DocumentRead<R> read) async {
    final ReadOutcome outcome = (await _send(<RoundRead>[RoundRead(read)]))
        .single;
    return switch (outcome) {
      ReadAnswered(:final R value) => value,
      ReadFailed(:final CraftException failure) => throw failure,
      ReadAnswered() || ReadUnchanged() => throw _misread(read.tool),
    };
  }

  /// Who waits for a round that reads every slice that is listened to.
  List<Completer<void>> _waitingForEverything = <Completer<void>>[];

  /// Completes when a round that ends from now on has read every slice that is listened to, the
  /// slices over [heavyReadLength] among them, or when the document ends: at once once it has.
  ///
  /// While a burst is open no round does, so this waits for every burst to end. It is for whoever
  /// must not take a slice for the truth before it is read, as a gesture whose round left the
  /// heavy reads to another's burst.
  Future<void> everythingRead() {
    if (_disposed) {
      return Future<void>.value();
    }
    final Completer<void> read = Completer<void>();
    _waitingForEverything.add(read);
    return read.future;
  }

  void _tellEverythingRead() {
    final List<Completer<void>> waiting = _waitingForEverything;
    _waitingForEverything = <Completer<void>>[];
    for (final Completer<void> read in waiting) {
      read.complete();
    }
  }

  /// Ends the state layer: no round starts any more, and no listener of a slice is told anything
  /// more. Whoever listens to [hasEnded] is told, the first time only, and finds the document
  /// ended already, and whoever waits in [everythingRead] waits no more.
  void dispose() {
    tellListeners(() => _ended.value = true);
    _endGap();
    for (final _Export export in _jobs.exports) {
      unawaited(export.progress?.cancel());
      export.progress = null;
    }
    _scheduler.stop();
    _tellEverythingRead();
  }

  /// Ends the document: the state layer at once, as [dispose] does, and the engine too when the
  /// document holds it alone ([endsEngine]), unless a shut down through [engine] ended it or is
  /// ending it, which this answers instead. Completes when the engine has ended, and fails as its
  /// shut down fails; a document over a transport's engine completes at once.
  Future<void> end() {
    dispose();
    return endsEngine ? door.endEngine() : Future<void>.value();
  }

  /// Every source that holds an id.
  List<_IdSource<Object>> get _idSources => <_IdSource<Object>>[
    ..._compositions.values,
    ..._trees.values,
    ..._properties.values,
  ];

  /// The source that stands in the tables where [source] would: [source] itself, unless it was
  /// closed.
  _IdSource<Object>? _held(_IdSource<Object> source) => switch (source) {
    _CompositionSource() => _compositions[source.comp],
    _TreeSource() => _trees[(source.comp, source.layer, source.depth)],
    _PropertySource() => _properties[(source.comp, source.layer, source.path)],
  };

  /// Whether [source] is still in its table: whether nothing closed it.
  bool _isOpen(_IdSource<Object> source) => identical(_held(source), source);

  /// Closes [source] and everything it backs, and takes it out of its table, so that the next
  /// ask for what it backed makes a new one.
  void _close(_IdSource<Object> source, _Changes changes) {
    changes.close(source.slices);
    switch (source) {
      case _CompositionSource():
        _compositions.remove(source.comp);
      case _TreeSource():
        _trees.remove((source.comp, source.layer, source.depth));
      case _PropertySource():
        _properties.remove((source.comp, source.layer, source.path));
    }
  }

  /// What a round that starts now reads: in its first line everything but the heavy reads, and
  /// those in a second line.
  ({List<_Source<Object>> first, List<_IdSource<Object>> heavy}) _plan() {
    final _Changes dropped = _Changes(() => _disposed);
    final List<_IdSource<Object>> listened = <_IdSource<Object>>[];
    for (final _IdSource<Object> source in _idSources) {
      if (source.isListened) {
        listened.add(source);
      } else if (source.last != null) {
        // The rounds stop reading it here, so no round vouches for its id any more: it must not
        // come back to life when someone listens again.
        _close(source, dropped);
      }
    }
    // Nobody listens to their values, but someone may to their errors, which closing clears.
    dropped.announce();
    final bool readProject = _project.isListened || listened.isNotEmpty;
    if (!readProject) {
      _project.forget();
    }
    final List<_Source<Object>> first = <_Source<Object>>[
      _jobs,
      _state,
      _history,
      if (readProject) _project,
    ];
    final List<_IdSource<Object>> heavy = <_IdSource<Object>>[];
    for (final _IdSource<Object> source in listened) {
      ((source.lastText?.length ?? 0) > heavyReadLength ? heavy : first).add(
        source,
      );
    }
    _aimTrees(first);
    return (first: first, heavy: heavy);
  }

  /// Points the reads of the property trees among [sources] at the playheads the last round found.
  void _aimTrees(Iterable<_Source<Object>> sources) {
    final PlayheadState? playhead = _state.last?.playhead;
    for (final _Source<Object> source in sources) {
      if (source is _TreeSource) {
        source.aim(playhead);
      }
    }
  }

  /// [_round], which then tells whoever waits in [everythingRead] when it read everything.
  Future<RoundEnd> _roundThatTells(bool Function() isAnotherQueued) async {
    final RoundEnd end = await _round(isAnotherQueued);
    if (end == RoundEnd.readEverything) {
      _tellEverythingRead();
    }
    return end;
  }

  /// One round: the first line, and then the heavy reads when no round waits behind this one and
  /// none is to come. Answers how it ended: whether it read everything that is listened to, and
  /// when it did not, whether whoever waits for it waits on for the round that will.
  Future<RoundEnd> _round(bool Function() isAnotherQueued) async {
    if (_disposed) {
      return RoundEnd.leftForLater;
    }
    // A read of the jobs alone in flight is answered and taken in before the round's line is sent,
    // as [readJobsAlone] says why.
    final Future<void>? jobsAlone = _jobsAlone;
    if (jobsAlone != null) {
      await jobsAlone;
      if (_disposed) {
        return RoundEnd.leftForLater;
      }
    }
    _identityRead = false;
    _identityFailure = null;
    final ({List<_Source<Object>> first, List<_IdSource<Object>> heavy}) plan =
        _plan();
    _deferred = plan.heavy;
    if (_disposed) {
      // A listener the plan told of a slice it let go of disposed of the document.
      return RoundEnd.leftForLater;
    }
    final List<_TreeSource> restale = <_TreeSource>[];
    CraftException? firstFailure = await _exchange(
      plan.first,
      closesByListing: true,
      atAnotherTime: restale,
    );
    if (_disposed) {
      return RoundEnd.leftForLater;
    }
    restale.retainWhere(_isOpen);
    if (restale.isNotEmpty) {
      // The playhead moved since the round before: a second line reads those trees at the new one,
      // so that every slice of the round ends at the same time, and none is shown at another.
      _aimTrees(restale);
      firstFailure ??= await _exchange(restale, closesByListing: false);
      if (_disposed) {
        return RoundEnd.leftForLater;
      }
    }
    final List<_IdSource<Object>> heavy = plan.heavy.where(_isOpen).toList();
    if (heavy.isEmpty) {
      _report(firstFailure);
      return RoundEnd.readEverything;
    }
    // A burst is open, and asks for a round when it ends, which is its app's to bring about and
    // may be far off: whoever waits for this round, the burst's own code among them, is answered
    // now rather than made to wait for that. No round before that end reads more than this one
    // did, so waiting for one that is queued would gain nothing.
    if (door.isBurstOpen) {
      _report(firstFailure);
      return RoundEnd.leftForLater;
    }
    // A round waits behind this one, or will at once: a call that can change the document is
    // unanswered, and asks for one when the engine answers it.
    if (isAnotherQueued() || door.isChangeUnanswered) {
      _report(firstFailure);
      return RoundEnd.leftToTheNextRound;
    }
    // Read whatever the first line met: the heavy slices are owed this read by every round that
    // left them out.
    _aimTrees(heavy);
    final CraftException? heavyFailure = await _exchange(
      heavy,
      closesByListing: false,
    );
    _report(firstFailure ?? heavyFailure);
    return RoundEnd.readEverything;
  }

  void _report(CraftException? failure) {
    if (!_disposed) {
      tellListeners(() => _error.value = failure);
    }
  }

  /// The failure of a transport that answered something else than what the second parse of a
  /// round's line made of [read].
  InternalErrorException _misread(String read) {
    final String words =
        '`$read`: the transport did not answer what the second parse of a round\'s line made';
    return InternalErrorException(words, message: words);
  }

  /// Sends one line that makes [reads] and answers what each was answered with.
  ///
  /// The line is handed to the transport as JSON, with the round's own parser as its second parse:
  /// the transport decodes the reply and runs the parser where it decodes, which for a long reply
  /// is another isolate.
  ///
  /// Throws a [CraftException] when the line as a whole was not answered or cannot be read:
  /// whatever the transport throws that is none becomes an [InternalErrorException], so that no
  /// failure of a round ever reaches an app untyped.
  Future<List<ReadOutcome>> _send(List<RoundRead> reads) async {
    try {
      final Object? outcomes = await _transport.mcpJson(
        roundMessage(<ToolCall>[
          for (final RoundRead read in reads) read.read.call,
        ]),
        thenParse: roundParser(reads),
      );
      if (outcomes == null) {
        // The transport answers `null` for a message that needs no reply, and a round's needs one.
        throw answeredBadly(EngineMethods.mcp, outcomes, 'a line');
      }
      if (outcomes is List<ReadOutcome> && outcomes.length == reads.length) {
        return outcomes;
      }
      throw _misread(EngineMethods.mcp);
    } on CraftException {
      rethrow;
    } on Object catch (error) {
      throw failedUntyped('`${EngineMethods.mcp}`: a round', error);
    }
  }

  /// Gives [failure] to the slices a round that could not fill them leaves as they were: those of
  /// [sources], and every open id slice the round left for a later read, which no line of this
  /// round holds. Every way a round fails goes through here, so that no path keeps a list of its
  /// own; [onlyIds] leaves the slices of reads that hold no id to the failures of their own reads.
  void _fail(
    List<_Source<Object>> sources,
    CraftException failure,
    _Changes changes, {
    bool onlyIds = false,
  }) {
    for (final _Source<Object> source in <_Source<Object>>[
      ...sources,
      ..._deferred,
    ]) {
      if (source is _IdSource<Object>) {
        if (_isOpen(source)) {
          changes.read(source.slices, failure);
        }
      } else if (!onlyIds) {
        changes.read(source.slices, failure);
      }
    }
  }

  /// Makes the reads of [sources] in one line and takes in what they answered: values, failures
  /// and closed slices, and then tells the listeners. Answers the first failure, or `null`.
  ///
  /// [closesByListing] is whether the line holds the reads that list ids, so that a slice whose id
  /// they do not list is closed. A line that reads the playhead and a tree takes in no tree it
  /// answered at another time than the playhead it answered gives the tree's composition: each such
  /// tree is added to [atAnotherTime], for the round to read again, and its slice is told nothing.
  Future<CraftException?> _exchange(
    List<_Source<Object>> sources, {
    required bool closesByListing,
    List<_TreeSource>? atAnotherTime,
  }) async {
    final _Changes changes = _Changes(() => _disposed);
    List<ReadOutcome>? outcomes;
    try {
      outcomes = await _send(<RoundRead>[
        for (final _Source<Object> source in sources) source.asked,
      ]);
    } on CraftException catch (failure) {
      _identityFailure ??= failure;
      _fail(sources, failure, changes);
    }
    if (_disposed) {
      return null;
    }
    if (outcomes != null) {
      final Map<_Source<Object>, ReadOutcome> answers =
          <_Source<Object>, ReadOutcome>{
            for (int index = 0; index < sources.length; index++)
              sources[index]: outcomes[index],
          };
      // The reads that hold no id first: among them are the ones that say which ids still name
      // what they named. A listing closes by what this round read: one whose read was left out or
      // failed is the listing of an earlier round, which never held what was made since.
      bool projectAnswered = false;
      for (final _Source<Object> source in sources) {
        if (source is! _IdSource<Object>) {
          final bool answered = _settle(source, answers[source]!, changes);
          projectAnswered |= answered && identical(source, _project);
          if (identical(source, _state) || identical(source, _project)) {
            _identityRead |= answered;
            _identityFailure ??= changes.failures[source.slices.first];
          }
        }
      }
      if (!_identityRead) {
        // Two decisions, taken apart. What a successful read shows to be gone is retired whichever
        // project it was read in, since an object that is not there is not there; and a value is
        // taken in only with the identity of the project it was read in, which this round did not
        // read: each slice that holds an id keeps what it had and shows why.
        _retire(sources, answers, changes);
        _fail(
          sources,
          _identityFailure ?? _misread(_state.read.tool),
          changes,
          onlyIds: true,
        );
      } else {
        if (closesByListing) {
          _closeUnlisted(projectAnswered ? _project.listed : null, changes);
        }
        // A composition before what is held of its layers, which it lists.
        for (final _Source<Object> source in sources) {
          if (source is _CompositionSource &&
              _isOpen(source) &&
              _settle(source, answers[source]!, changes)) {
            _closeLayersUnlistedBy(source, changes);
          }
        }
        final PlayheadState? playhead = sources.contains(_state)
            ? _state.last?.playhead
            : null;
        for (final _Source<Object> source in sources) {
          if (source is _LayerHeldSource<Object> && _isOpen(source)) {
            if (atAnotherTime != null &&
                source is _TreeSource &&
                source.isAtAnotherTime(answers[source]!, playhead)) {
              atAnotherTime.add(source);
              continue;
            }
            _settle(source, answers[source]!, changes);
          }
        }
      }
      if (sources.contains(_jobs)) {
        _jobsReads++;
        _followJobs();
      }
    }
    changes.announce();
    return changes.firstFailure;
  }

  /// Takes in what [source] was answered with, and answers whether the read was answered: whether
  /// what the source holds now is what this round read.
  bool _settle(_Source<Object> source, ReadOutcome outcome, _Changes changes) {
    switch (outcome) {
      case ReadUnchanged():
        changes.read(source.slices, null);
        return true;
      case ReadFailed(:final CraftException failure, :final bool gone):
        if (gone && source is _LayerHeldSource<Object>) {
          // The engine itself says there is no such layer or property, in words or by answering
          // for another layer: the round no longer lists what the slice holds.
          _close(source, changes);
        } else {
          changes.read(source.slices, failure);
        }
        return false;
      case ReadAnswered(:final String text, :final Object value):
        if (!source.accepts(value)) {
          changes.read(source.slices, _misread(source.read.tool));
          return false;
        }
        if (source is _LayerHeldSource<Object> && source.isOfAnother(value)) {
          _close(source, changes);
          return false;
        }
        source.answered(value, changes);
        source
          ..lastText = text
          ..last = value;
        changes.read(source.slices, null);
        return true;
    }
  }

  /// Closes the slices whose id the round just read no longer lists: all of them when the engine
  /// answered another project's identity, and otherwise those of a composition that is not among
  /// [listed], the compositions the project lists, when the round read them.
  void _closeUnlisted(Set<int>? listed, _Changes changes) {
    for (final _IdSource<Object> source in _idSources) {
      if (changes.projectReplaced ||
          (listed != null && !listed.contains(source.comp))) {
        _close(source, changes);
      }
    }
  }

  /// Closes the slices that [answers], read in a round that knows no identity, show to be gone:
  /// what a composition's listing no longer holds, and what the engine says there is no such layer
  /// or property of, or answers another layer's for. Nothing is taken in, and nothing is kept of
  /// what was read, so that the round that does read an identity reads it all again.
  void _retire(
    List<_Source<Object>> sources,
    Map<_Source<Object>, ReadOutcome> answers,
    _Changes changes,
  ) {
    for (final _Source<Object> source in sources) {
      if (source is! _CompositionSource || !_isOpen(source)) {
        continue;
      }
      final ReadOutcome outcome = answers[source]!;
      if (outcome is ReadAnswered && source.accepts(outcome.value)) {
        _closeLayersUnlistedBy(
          source,
          changes,
          listed: <int>{
            for (final LayerState layer
                in (outcome.value as CompositionAnswer).layers.layers)
              layer.id,
          },
        );
      }
    }
    for (final _Source<Object> source in sources) {
      if (source is! _LayerHeldSource<Object> || !_isOpen(source)) {
        continue;
      }
      final bool gone = switch (answers[source]!) {
        ReadFailed(:final bool gone) => gone,
        ReadAnswered(:final Object value) =>
          source.accepts(value) && source.isKnownOfAnother(value),
        ReadUnchanged() => false,
      };
      if (gone) {
        _close(source, changes);
      }
    }
  }

  /// Closes what is held of the layers [composition] was read not to list: their rows, their
  /// property trees and their properties.
  void _closeLayersUnlistedBy(
    _CompositionSource composition,
    _Changes changes, {
    Set<int>? listed,
  }) {
    composition.closeUnlistedRows(changes, listed: listed);
    for (final _IdSource<Object> source in _idSources) {
      if (source is _LayerHeldSource<Object> &&
          source.comp == composition.comp &&
          composition.lacks(source.layer, listed: listed)) {
        _close(source, changes);
      }
    }
  }
}
