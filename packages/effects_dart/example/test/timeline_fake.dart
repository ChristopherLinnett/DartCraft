// What the stand-in engine of the timeline's tests answers with: one composition whose layers a
// few commands change, as the engine answers them, and the reads of the document's rounds. All the
// stand-in holds is one value, the layers and the history with its cursor among it: a command maps
// one value to the next, published only once the answer is whole, so a refusal leaves everything as
// it was — the steps ahead of the history too, and what a test kept from before. It answers only
// what the timeline sends; `timeline_fake_test.dart` holds it to what the engine itself answered.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/engine_frames.dart';
import '../../test/support/sent_params.dart';
import '../integration_test/recorded_refusals.dart' show recordedRefusal;
import 'stand_in_engine.dart';

/// [layers] as the timeline names them in a command: each by its id alone, which is the one way
/// [FakeComposition] reads a layer.
List<ItemReference> byIds(List<int> layers) =>
    layers.map(ItemReference.id).toList();

/// A layer of [FakeComposition]: a value, equal to another of the same figures. Nothing read of
/// the fake can be changed in place, by a test or by the fake's own command, so what a test kept of
/// the state stands as it was however the command ends.
@immutable
final class FakeLayer {
  const FakeLayer(
    int id,
    String name, {
    double inPoint = 0,
    double outPoint = 10,
  }) : this._(id, name, inPoint, outPoint, start: inPoint);

  const FakeLayer._(
    this.id,
    this.name,
    this.inPoint,
    this.outPoint, {
    required this.start,
  });

  final int id;
  final String name;
  final double inPoint;
  final double outPoint;
  final double start;

  /// This layer with its in point at [seconds].
  FakeLayer withInPoint(double seconds) =>
      FakeLayer._(id, name, seconds, outPoint, start: start);

  /// This layer with its out point at [seconds].
  FakeLayer withOutPoint(double seconds) =>
      FakeLayer._(id, name, inPoint, seconds, start: start);

  @override
  bool operator ==(Object other) =>
      other is FakeLayer &&
      other.id == id &&
      other.name == name &&
      other.inPoint == inPoint &&
      other.outPoint == outPoint &&
      other.start == start;

  @override
  int get hashCode => Object.hash(id, name, inPoint, outPoint, start);

  Map<String, Object?> toJson(int index) => <String, Object?>{
    'id': id,
    'index': index,
    'name': name,
    'type': 'Solid',
    'label': 'Red',
    'in': inPoint,
    'out': outPoint,
    'start': start,
    'stretch': 100.0,
    'blendMode': 'Normal',
    'parent': null,
    'trackMatte': null,
    'switches': <String, Object?>{
      'video': true,
      'audio': true,
      'solo': false,
      'locked': false,
      'shy': false,
      'collapse': false,
      'quality': 'Best',
      'sampling': 'Bilinear',
      'effects': true,
      'frame_blend': 'Off',
      'motion_blur': false,
      'adjustment': false,
      'three_d': false,
      'guide': false,
    },
  };
}

/// A state of the history: its id, the name of the step that made it, the key that folds the next
/// call into it, and the layers it holds. The layers are values, so a state shares them with the
/// one the next step changed without either moving.
typedef _Step = ({
  String id,
  String label,
  String? merge,
  List<FakeLayer> layers,
  int nextLayer,
});

/// The id of the state an engine makes [number]th, counted from its start at 0, as the engine
/// writes one.
String _stateId(int number) => 's${number.toRadixString(16)}';

/// Everything the engine holds of a project, one value: its one composition, which is the active
/// one throughout, its layers, the selection, the playhead, and the history with the steps ahead of
/// its cursor. Each part is one that making it asks for, so a command answers a new [_again] of its
/// own and a part added later is in none by accident.
final class _Held {
  _Held({
    required this.frameRate,
    required this.duration,
    required this.resolution,
    required this.path,
    required List<FakeLayer> layers,
    required this.nextLayer,
    required List<int> selected,
    required this.timeSet,
    required List<_Step> history,
    required this.current,
  }) : layers = List<FakeLayer>.unmodifiable(layers),
       selected = List<int>.unmodifiable(selected),
       history = List<_Step>.unmodifiable(history);

  final double frameRate;
  final double duration;
  final String resolution;
  final String? path;
  final List<FakeLayer> layers;
  final int nextLayer;
  final List<int> selected;
  final double? timeSet;
  final List<_Step> history;

  /// The state of [history] the project is in: the steps after it are the ones a redo brings back.
  final int current;

  _Held _again({
    List<FakeLayer>? layers,
    int? nextLayer,
    List<int>? selected,
    double? timeSet,
    String? path,
    double? duration,
    String? resolution,
    List<_Step>? history,
    int? current,
  }) => _Held(
    frameRate: frameRate,
    duration: duration ?? this.duration,
    resolution: resolution ?? this.resolution,
    path: path ?? this.path,
    layers: layers ?? this.layers,
    nextLayer: nextLayer ?? this.nextLayer,
    selected: selected ?? this.selected,
    timeSet: timeSet ?? this.timeSet,
    history: history ?? this.history,
    current: current ?? this.current,
  );
}

/// What one command answered: what the engine said, and the whole state the answer makes, which
/// is the engine's from the answer on.
typedef _Answer = ({Object? said, _Held held});

/// What the timeline sends of one command: the keys it is sent with, beside the composition's, and
/// those of them it is never sent without.
typedef _Sent = ({Set<String> takes, Set<String> needs});

/// One composition, 30 frames a second and ten seconds long unless a test says otherwise, that
/// answers the commands a timeline sends and the reads of a round. A command is answered over a
/// state of its own and published in one step; there is nothing to roll back, and nothing mutable
/// to keep hold of.
final class FakeComposition {
  FakeComposition(List<FakeLayer> layers)
    : _held = _Held(
        frameRate: 30,
        duration: 10,
        resolution: 'Auto',
        path: null,
        layers: layers,
        // The number before a solid's is its item's in the project, which a half that is split
        // off has none of.
        nextLayer: _firstLayer + _layerStep * layers.length - 1,
        selected: const <int>[],
        timeSet: null,
        history: <_Step>[
          (
            id: _stateId(0),
            label: 'Original',
            merge: null,
            layers: const <FakeLayer>[],
            nextLayer: _firstLayer,
          ),
        ],
        current: 0,
      );

  /// A composition of layers called [names], the first one at the top, ids 4, 28, 52, ...
  FakeComposition.named(List<String> names)
    : this(<FakeLayer>[
        for (int place = 0; place < names.length; place++)
          FakeLayer(_firstLayer + _layerStep * place, names[place]),
      ]);

  static const int id = 1;

  // How the engine numbers the layers it makes.
  static const int _firstLayer = 4;
  static const int _layerStep = 24;

  _Held _held;

  /// How many states the engine has made, the first among them: it counts their ids up from its
  /// start, gives none twice, and gives a state a new one when a call folds into it.
  int _statesMade = 1;

  double get frameRate => _held.frameRate;

  double get duration => _held.duration;
  set duration(double seconds) => _held = _held._again(duration: seconds);

  /// The composition's resolution, which no row shows.
  set resolution(String name) => _held = _held._again(resolution: name);

  /// Where the project is saved: the same project, saved under another name.
  set path(String path) => _held = _held._again(path: path);

  int _projectEpoch = 1;

  /// Replaces the project as the engine does when it opens a file, starts or closes a project or
  /// reverts: the reads of the state answer another identity from now on.
  void replaceProject() => _projectEpoch++;

  /// The layers from the top one down, a list no one can change in place.
  ///
  /// A test changes them through the fake alone — by this setter with a list of its own, or by
  /// [replace] with one layer changed — which is how the engine's own layers are changed too:
  /// in new values, heard of as one whole.
  List<FakeLayer> get layers => _held.layers;
  set layers(List<FakeLayer> layers) => _held = _held._again(layers: layers);

  /// The one way a test gives one live layer a new value: through the fake, whole, as a command
  /// does.
  void replace(FakeLayer layer) => _held = _held._again(
    layers: <FakeLayer>[
      for (final FakeLayer live in _held.layers)
        if (live.id == layer.id) layer else live,
    ],
  );

  /// The ids of the selected layers, a list no one can change in place.
  List<int> get selected => _held.selected;
  set selected(List<int> ids) => _held = _held._again(selected: ids);

  /// Where the playhead is, in seconds.
  double get time => _held.timeSet ?? 0;

  /// Puts the playhead at [seconds]. The engine has it nowhere until it is put somewhere, which
  /// is the start.
  set time(double seconds) => _held = _held._again(timeSet: seconds);

  /// The id of the next layer made.
  int get nextLayer => _held.nextLayer;
  set nextLayer(int id) => _held = _held._again(nextLayer: id);

  /// How many steps of the history the project stands after: the cursor, which an undo moves
  /// back and a step forward. The steps ahead of it are in the history's read.
  int get steps => _held.current;

  /// Whether a read of the composition fails.
  bool failing = false;

  /// The commands the engine was sent, by their ids, in order.
  final List<String> commands = <String>[];

  /// Everything the engine was asked for, its commands and the tools a round reads with alike, in
  /// the order it came.
  final List<String> asked = <String>[];

  /// The `merge` key of each `layer.timing` the engine was sent, in order.
  final List<Object?> merges = <Object?>[];

  /// What a command is refused with, by the command's id.
  final Map<String, CraftException> refusing = <String, CraftException>{};

  /// What a command waits for before the engine answers it, by the command's id.
  final Map<String, Future<void>> slow = <String, Future<void>>{};

  /// What a read of the composition waits for before the engine answers it.
  Future<void>? slowRead;

  /// The engine this answers as.
  StandInEngine engine() => StandInEngine(_run, tools: read);

  FakeLayer layer(int id) => layers.singleWhere(
    (FakeLayer layer) => layer.id == id,
    orElse: () => throw TestFailure('the fake holds no layer $id'),
  );

  /// A refusal of the command being answered, in the engine's own words, which [_take] throws as
  /// the SDKs refuse that command in those words ([recordedRefusal]).
  static _Refused _refusal(String words) => _Refused(words);

  /// What the stand-in answers a call of a shape no timeline sends: a failure of the test that sent
  /// it, and no refusal, since no answer the engine was heard to give is imitated, and none is
  /// answered as made.
  static TestFailure _unsent(String what) => TestFailure(
    'no part of what the stand-in stands in for: $what, which no timeline '
    'sends',
  );

  /// Takes note that the engine was sent [command] with [arguments]: asked when the call came, not
  /// when it was answered, so a test holds that a call stands asked while its reply waits.
  void _heard(String command, SentParams arguments) {
    commands.add(command);
    asked.add(command);
    if (command == EngineCommandIds.layerTiming) {
      merges.add(arguments[LayerTimingKeys.merge]);
    }
  }

  FutureOr<Object?> _run(String method, Map<String, Object?> params) {
    final String command = params['command']! as String;
    final SentParams arguments = SentParams(
      params['params']! as Map<String, Object?>,
    );
    _heard(command, arguments);
    final Future<void>? wait = slow[command];
    return wait == null
        ? _take(command, arguments)
        : wait.then((_) => _take(command, arguments));
  }

  /// What the engine answers [command] with. One it refuses changes nothing, a batch's steps
  /// before the one that was refused included: a command's state is published only once the
  /// answer is whole.
  Object? run(String command, SentParams arguments) {
    _heard(command, arguments);
    return _take(command, arguments);
  }

  Object? _take(String command, SentParams arguments) {
    if (refusing[command] case final CraftException refusal) throw refusal;
    final _Answer answer;
    try {
      answer = _answer(command, arguments);
    } on _Refused catch (refused) {
      throw recordedRefusal(command, refused.words);
    }
    _held = answer.held;
    return answer.said;
  }

  /// What the engine makes of [command], or the [_Refused] it refuses it with.
  _Answer _answer(String command, SentParams arguments) {
    _screen(command, arguments);
    return switch (command) {
      EngineCommandIds.editUndo => _undo(_held, arguments[EditUndoKeys.expect]),
      EngineCommandIds.engineBatch => _batch(_held, arguments),
      // A command that changes no layer makes no step, whatever it would be named. Of what the
      // timeline sends, `layer.timing` alone carries a key to fold by: [_screen] refuses it with
      // any other.
      _ => _stepped(
        _held,
        _change(_held, command, arguments),
        _stepNames[command] ?? command,
        merge: command == EngineCommandIds.layerTiming
            ? arguments[LayerTimingKeys.merge] as String?
            : null,
      ),
    };
  }

  /// What the timeline sends, and so all this stands in for: the library's calls and the editor's.
  /// `TimelineController` sends `layer.timing`, `layer.arrange` and one batch, a split's
  /// `[comp.open, edit.splitLayer]`, and its gestures a lone `edit.undo`, naming the state it
  /// expects, to take a drag back; the
  /// timeline itself sends `layer.select` and `time.set`, and the editor's opening of a project
  /// `file.newProject` and `file.saveAs`.
  static const Map<String, _Sent> _sent = <String, _Sent>{
    EngineCommandIds.fileNewProject: (takes: <String>{}, needs: <String>{}),
    EngineCommandIds.fileSaveAs: (
      takes: <String>{FileSaveAsKeys.path},
      needs: <String>{FileSaveAsKeys.path},
    ),
    EngineCommandIds.layerTiming: (
      takes: <String>{LayerTimingKeys.layers, LayerTimingKeys.merge, ..._times},
      needs: <String>{LayerTimingKeys.layers},
    ),
    EngineCommandIds.layerArrange: (
      takes: <String>{
        LayerArrangeKeys.layers,
        LayerArrangeKeys.to,
        LayerArrangeKeys.index,
      },
      needs: <String>{LayerArrangeKeys.layers},
    ),
    EngineCommandIds.layerSelect: (
      takes: <String>{LayerSelectKeys.layers},
      needs: <String>{LayerSelectKeys.layers},
    ),
    // Without a time the engine refuses the call in words of its own, which `_setTime` gives.
    EngineCommandIds.timeSet: (
      takes: <String>{TimeSetKeys.time},
      needs: <String>{},
    ),
    EngineCommandIds.editUndo: (
      takes: <String>{EditUndoKeys.expect},
      needs: <String>{},
    ),
    EngineCommandIds.engineBatch: (
      takes: <String>{EngineBatchKeys.steps, EngineBatchKeys.label},
      needs: <String>{EngineBatchKeys.steps, EngineBatchKeys.label},
    ),
    EngineCommandIds.compOpen: (takes: <String>{}, needs: <String>{}),
    EngineCommandIds.editSplitLayer: (
      takes: <String>{EditSplitLayerKeys.layers},
      needs: <String>{EditSplitLayerKeys.layers},
    ),
  };

  /// What `layer.timing` moves a layer's times by.
  static const Set<String> _times = <String>{
    LayerTimingKeys.start,
    LayerTimingKeys.delta,
    LayerTimingKeys.in_,
    LayerTimingKeys.inDelta,
    LayerTimingKeys.out,
    LayerTimingKeys.outDelta,
  };

  /// The name the engine gives the undo step of each command that changes the layers.
  static const Map<String, String> _stepNames = <String, String>{
    EngineCommandIds.layerTiming: 'Layer Timing',
    EngineCommandIds.layerArrange: 'Arrange Layers',
    EngineCommandIds.editSplitLayer: TimelineController.splitStepName,
  };

  /// Refuses [command] before anything of it is answered: as no part of what the stand-in stands
  /// in for when it is none the timeline sends, holds a key or a kind of value the timeline never
  /// sends it with, or lacks a key it always does; and in the engine's words for a composition that
  /// is none. So no command moves a layer of its state and then hears its own parameters were none.
  static void _screen(String command, SentParams arguments) {
    final _Sent? sent = _sent[command];
    if (sent == null) throw _unsent('the command `$command`');
    final Set<String> unknown = arguments.keys
        .toSet()
        .difference(sent.takes)
        .difference(const <String>{EffectsEngine.compositionKey});
    // A key no timeline sends, one the engine does not know or one it knows, as `layer.arrange`'s
    // `above`, is never answered as made. The engine's refusal of a key it does not know lists
    // every key the command takes, with its documentation, which the stand-in does not hold.
    if (unknown.isNotEmpty) {
      throw _unsent(
        '`$command` with ${unknown.map((String key) => '`$key`').join(', ')}',
      );
    }
    // An app's `exec` writes a whole number whole, so `comp: 1.0` reaches an engine as `1`: the
    // engine's own refusal of it, as no composition, is its command line's, which no timeline meets.
    if (arguments.namesComposition) {
      if (arguments.composition case final double comp
          when comp == comp.truncateToDouble()) {
        throw _unsent(
          'a composition named by $comp, a whole number written as a real',
        );
      }
      if (arguments.composition case final Object? comp
          when comp is! int || comp != id) {
        throw _refusal(
          command == EngineCommandIds.compOpen
              ? 'no active composition'
              : 'no composition $comp',
        );
      }
    }
    if (sent.needs.difference(arguments.keys.toSet())
        case final Set<String> missing when missing.isNotEmpty) {
      throw _unsent('`$command` without ${missing.join(', ')}');
    }
    if (command == EngineCommandIds.layerTiming &&
        !arguments.keys.any(_times.contains)) {
      throw _unsent('a `layer.timing` that names no time');
    }
    // A timeline sends a `merge` as text and a place as an `int`, and nothing else: what the engine
    // cannot read of either it refuses.
    if (arguments[LayerTimingKeys.merge] case final Object merge
        when merge is! String) {
      throw _unsent('a `merge` given as $merge');
    }
    if (arguments[LayerArrangeKeys.index] case final Object index
        when index is! int) {
      throw _unsent('a place given as $index');
    }
  }

  /// What [command] changes of [held], with no step of the history: a lone command's step is made
  /// by [_take], and a batch's steps are one step, which the batch makes.
  _Answer _change(_Held held, String command, SentParams arguments) =>
      switch (command) {
        EngineCommandIds.fileSaveAs => switch (arguments[FileSaveAsKeys.path]) {
          final String path => (said: path, held: held._again(path: path)),
          _ => throw _unsent('a `file.saveAs` whose path is no text'),
        },
        EngineCommandIds.layerTiming => _timing(held, arguments),
        EngineCommandIds.layerArrange => _arrange(held, arguments),
        EngineCommandIds.layerSelect => _select(held, arguments),
        EngineCommandIds.timeSet => _setTime(held, arguments),
        EngineCommandIds.compOpen => (
          said: <String, Object?>{'comp': id},
          held: held,
        ),
        EngineCommandIds.editSplitLayer => _split(held, arguments),
        EngineCommandIds.fileNewProject => (said: null, held: held),
        // An undo and a batch are no change a step of a batch makes: `_take` answers each alone.
        _ => throw _unsent('`$command` as a step of a batch'),
      };

  /// [answer], whose state [before] was, with the history one step further when the layers
  /// changed: named [label], and folded into the step before when both carry [merge] and no step
  /// stands ahead of it. A step made with steps ahead of it takes their place, as the engine's line
  /// does (it keeps them as a branch, which no timeline reads).
  _Answer _stepped(
    _Held before,
    _Answer answer,
    String label, {
    String? merge,
  }) {
    final _Held after = answer.held;
    if (listEquals(before.layers, after.layers)) return answer;
    final _Step made = (
      id: _stateId(_statesMade++),
      label: label,
      merge: merge,
      layers: after.layers,
      nextLayer: after.nextLayer,
    );
    final List<_Step> line = <_Step>[
      // The state a project starts in is the one the first step is made over.
      if (before.current == 0)
        (
          id: before.history.first.id,
          label: 'Original',
          merge: null,
          layers: before.layers,
          nextLayer: before.nextLayer,
        )
      else
        ...before.history.take(before.current + 1),
    ];
    final bool folds =
        merge != null &&
        before.current == before.history.length - 1 &&
        line.last.merge == merge;
    if (folds) line.removeLast();
    return (
      said: answer.said,
      held: after._again(history: <_Step>[...line, made], current: line.length),
    );
  }

  _Answer _select(_Held held, SentParams arguments) {
    // A selection names its layers by their ids alone, as every call of the timeline does, and the
    // engine refuses one that names no layer of the composition in words of its own, measured.
    final List<int> ids = <int>[
      for (final FakeLayer layer in _ids(
        held,
        arguments[LayerSelectKeys.layers],
        why: 'an "@n" reference must name the id of a layer of the comp',
      ))
        layer.id,
    ];
    return (said: ids, held: held._again(selected: ids));
  }

  /// The ids [named], what a command names its layers by, holds: a lone id reads as the
  /// one-element list the engine was measured to read it as, and a typed call's reference as the
  /// JSON it sends.
  static List<Object?> _idsOf(Object? named) => switch (named) {
    final List<Object?> ones => <Object?>[
      for (final Object? one in ones) plain(one),
    ],
    final Object? one => <Object?>[plain(one)],
  };

  /// The layers a command names by [named], each by its id alone, as [ItemReference.id] writes it,
  /// which is how the timeline names every layer: anything that is no layer's of the composition
  /// so written is refused in the engine's words, which give it as it was sent and say [why]. A
  /// layer named by a number, which the engine reads as an id or else a place, is none the timeline
  /// sends.
  List<FakeLayer> _ids(
    _Held held,
    Object? named, {
    String why = 'use a layer id, "@id", "#n" or a name from comp.info',
  }) => <FakeLayer>[
    for (final Object? one in _idsOf(named))
      if (one is num)
        throw _unsent('a layer named by the number $one')
      else
        switch (namedAmong(one, <int>[
          for (final FakeLayer layer in held.layers) layer.id,
        ])) {
          final int id => held.layers.firstWhere(
            (FakeLayer layer) => layer.id == id,
          ),
          null => throw _refusal('no layer ${jsonEncode(one)} ($why)'),
        },
  ];

  double _frame(double seconds) => nearestFrame(seconds, frameRate: frameRate);

  _Answer _timing(_Held held, SentParams arguments) {
    double? seconds(Object? given) => (given as num?)?.toDouble();
    final double frame = 1 / held.frameRate;
    final List<FakeLayer> moved = <FakeLayer>[
      for (final FakeLayer layer in _ids(
        held,
        arguments[LayerTimingKeys.layers],
      ))
        () {
          final double? to = seconds(arguments[LayerTimingKeys.start]);
          final double by = to == null
              ? seconds(arguments[LayerTimingKeys.delta]) ?? 0
              : to - layer.start;
          FakeLayer each = FakeLayer._(
            layer.id,
            layer.name,
            _frame(layer.inPoint + by),
            _frame(layer.outPoint + by),
            start: _frame(layer.start + by),
          );
          // A point moved by an amount stops at the composition's start or end, unless it lay
          // beyond it already, and whichever way it is trimmed a layer is left a frame.
          void trimIn(double to) => each = each.withInPoint(
            min(_frame(to), _frame(each.outPoint - frame)),
          );
          void trimOut(double to) => each = each.withOutPoint(
            max(_frame(to), _frame(each.inPoint + frame)),
          );
          if (seconds(arguments[LayerTimingKeys.in_]) case final double to) {
            trimIn(to);
          }
          if (seconds(arguments[LayerTimingKeys.inDelta])
              case final double by) {
            trimIn(max(each.inPoint + by, min(each.inPoint, 0)));
          }
          if (seconds(arguments[LayerTimingKeys.out]) case final double to) {
            trimOut(to);
          }
          if (seconds(arguments[LayerTimingKeys.outDelta])
              case final double by) {
            trimOut(min(each.outPoint + by, max(each.outPoint, held.duration)));
          }
          return each;
        }(),
    ];
    return (
      said: null,
      held: held._again(
        layers: <FakeLayer>[
          for (final FakeLayer layer in held.layers)
            moved.firstWhere(
              (FakeLayer one) => one.id == layer.id,
              orElse: () => layer,
            ),
        ],
      ),
    );
  }

  _Answer _arrange(_Held held, SentParams arguments) {
    final Set<FakeLayer> moved = _ids(
      held,
      arguments[LayerArrangeKeys.layers],
    ).toSet();
    final List<FakeLayer> block = <FakeLayer>[
      for (final FakeLayer layer in held.layers)
        if (moved.contains(layer)) layer,
    ];
    final List<FakeLayer> rest = <FakeLayer>[
      for (final FakeLayer layer in held.layers)
        if (!moved.contains(layer)) layer,
    ];
    // The engine reads a place as a whole index, counted from the top of what its answer lists,
    // and a `to` of no word it knows as no place, which is the front, measured.
    final int place = switch (arguments) {
      {LayerArrangeKeys.index: final int index} => index - 1,
      {LayerArrangeKeys.to: 'back'} => rest.length,
      _ => 0,
    };
    return (
      said: null,
      held: held._again(
        layers: <FakeLayer>[...rest]
          ..insertAll(place.clamp(0, rest.length), block),
      ),
    );
  }

  _Answer _setTime(_Held held, SentParams arguments) {
    // A time is any number to the engine, zero among them; one missing, `null`, or written
    // otherwise is as no time at all, which the engine refuses in these words, measured. It puts
    // the playhead on a frame of the composition and answers it there: a time written between
    // frames comes back as the frame nearest it, in the answer and in every reading after.
    final num time = switch (arguments[TimeSetKeys.time]) {
      final num time => time,
      _ => throw _refusal(
        'invalid parameters for `time.set`: need `time`, `frame` or '
        '`timecode`',
      ),
    };
    final double seconds = playheadPutAt(
      time.toDouble(),
      frameRate: held.frameRate,
      duration: held.duration,
    );
    return (
      said: <String, Object?>{'time': seconds},
      held: held._again(timeSet: seconds),
    );
  }

  static _Answer _undo(_Held held, Object? expected) {
    // The engine weighs the state the undo names first, and refuses, changing nothing, when the
    // history stands elsewhere.
    final String now = held.history[held.current].id;
    if (expected != null && expected != now) {
      throw _refusal(
        'invalid parameters for `${EngineCommandIds.editUndo}`: '
        '${StandInHistory.elsewhere(expected, now)}',
      );
    }
    // The engine refuses the undo of the first state and makes no step of it, so a caller hears
    // the same refusal here as it does from the engine.
    if (held.current == 0) {
      throw _refusal(
        'command `edit.undo` is not available right now: nothing to undo',
      );
    }
    final _Step before = held.history[held.current - 1];
    return (
      said: <String, Object?>{
        'steps': 1,
        'undone': held.history[held.current].label,
      },
      held: held._again(
        layers: before.layers,
        nextLayer: before.nextLayer,
        // A selection of a layer the undone step made stands for nothing now.
        selected: <int>[
          for (final int id in held.selected)
            if (before.layers.any((FakeLayer layer) => layer.id == id)) id,
        ],
        current: held.current - 1,
      ),
    );
  }

  /// A batch: its steps folded over a state of their own, which is the engine's only once every
  /// step has been taken, and then one step of the history named as the batch says.
  _Answer _batch(_Held held, SentParams arguments) {
    final (List<Object?> steps, String label) = switch (arguments) {
      {
        EngineBatchKeys.steps: final List<Object?> steps,
        EngineBatchKeys.label: final String label,
      } =>
        (steps, label),
      _ => throw _unsent('a batch whose steps or label are of another kind'),
    };
    final List<Object?> results = <Object?>[];
    _Held candidate = held;
    for (final Object? step in steps) {
      if (step is! RunStep) throw _unsent('a step of a batch that is none');
      final Map<String, Object?> one = asSent(step)! as Map<String, Object?>;
      final String command = one['command']! as String;
      final SentParams params = SentParams(
        one['params']! as Map<String, Object?>,
      );
      _heard(command, params);
      try {
        if (refusing[command] case final CraftException refusal) {
          throw refusal;
        }
        _screen(command, params);
        final _Answer answer = _change(candidate, command, params);
        candidate = answer.held;
        results.add(answer.said);
      } on _Refused catch (refused) {
        throw _refusal(
          'step ${results.length + 1} ($command): ${refused.words}; the '
          'batch was rolled back (nothing changed)',
        );
      }
    }
    return _stepped(held, (
      said: <String, Object?>{'results': results, 'steps': results.length},
      held: candidate,
    ), label);
  }

  _Answer _split(_Held held, SentParams arguments) {
    final List<FakeLayer> ordered = <FakeLayer>[...held.layers];
    int nextLayer = held.nextLayer;
    // The playhead this splits at is the one of the state answered over, which a step before
    // this one in the same batch may have moved.
    final double cutAt = held.timeSet ?? 0;
    final List<int> made = <int>[];
    for (final FakeLayer cut in _ids(
      held,
      arguments[EditSplitLayerKeys.layers],
    )) {
      if (cutAt <= cut.inPoint || cutAt >= cut.outPoint) continue;
      // No live layer is left holding an id the half is about to take. An id whose layer has
      // gone is given again, an undo's step back included — as the engine was measured to.
      while (ordered.any((FakeLayer live) => live.id == nextLayer)) {
        nextLayer += _layerStep;
      }
      final FakeLayer later = FakeLayer._(
        nextLayer,
        cut.name,
        cutAt,
        cut.outPoint,
        start: cut.start,
      );
      nextLayer += _layerStep;
      final int at = ordered.indexWhere(
        (FakeLayer layer) => layer.id == cut.id,
      );
      ordered[at] = cut.withOutPoint(cutAt);
      ordered.insert(at, later);
      made.add(later.id);
    }
    return (
      said: made,
      held: held._again(
        layers: ordered,
        nextLayer: nextLayer,
        // What it made is selected, which is nothing where it made nothing.
        selected: made,
      ),
    );
  }

  /// What the engine answers [tool] of a round with, counted among what it was asked.
  FutureOr<Object?> read(String tool, Map<String, Object?> arguments) {
    asked.add(tool);
    final Future<void>? wait = tool == EngineTools.getComp ? slowRead : null;
    return wait == null ? _read(tool) : wait.then((_) => _read(tool));
  }

  Object? _read(String tool) => switch (tool) {
    EngineTools.getState => <String, Object?>{
      'projectEpoch': _projectEpoch,
      'state': <String, Object?>{
        'active_comp': id,
        'open_comps': <int>[id],
        'recent_comps': <int>[],
        'comp_selections': <String, Object?>{},
        'project_selection': <int>[],
        'selected_layers': _held.selected,
        'selected_props': <Object?>[],
        'selected_keys': <Object?>[],
        'selected_vertices': <Object?>[],
        'times': <String, Object?>{
          if (_held.timeSet case final double seconds)
            '$id': (seconds * EngineTicks.perSecond).round(),
        },
      },
    },
    EngineTools.history => <String, Object?>{
      'branches': 0,
      'current': _held.current,
      'states': <Object?>[
        for (int at = 0; at < _held.history.length; at++)
          <String, Object?>{
            'current': at == _held.current,
            'depth': 0,
            'future': at > _held.current,
            'id': _held.history[at].id,
            'index': at,
            'label': _held.history[at].label,
            'line': true,
            'parent': at == 0 ? null : at - 1,
          },
      ],
    },
    EngineTools.getProject => <String, Object?>{
      'projectEpoch': _projectEpoch,
      'activeComp': id,
      'bitDepth': '8 bpc',
      'dirty': steps > 0,
      'path': _held.path,
      'items': <Object?>[
        <String, Object?>{
          'id': id,
          'label': 'Sandstone',
          'missing': false,
          'name': 'Main',
          'parent': null,
          'type': 'Composition',
          'size': <int>[640, 360],
          'duration': duration,
          'frameRate': frameRate,
          'layers': _held.layers.length,
        },
      ],
    },
    EngineTools.getComp when failing => throw StateError('the read failed'),
    EngineTools.getComp => <String, Object?>{
      'id': id,
      'name': 'Main',
      'width': 640,
      'height': 360,
      'frameRate': frameRate,
      'duration': duration,
      'background': <double>[0, 0, 0],
      'resolution': _held.resolution,
      'workArea': <double>[0, duration],
      'layers': <Object?>[
        for (int at = 0; at < _held.layers.length; at++)
          _held.layers[at].toJson(at + 1),
      ],
    },
    // The only command a round runs is the jobs' listing.
    EngineTools.commandRun => <String, Object?>{
      'finished': <Object?>[],
      'running': <Object?>[],
    },
    _ => throw StateError('the stand-in engine has no tool $tool'),
  };
}

/// Lets the document's rounds and the frames they ask for end.
Future<void> settle(WidgetTester tester) async {
  for (int turn = 0; turn < 5; turn++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// What [call], a command of a [FakeComposition], is refused with.
CraftException refusalOf(void Function() call) {
  try {
    call();
  } on CraftException catch (refusal) {
    return refusal;
  }
  throw TestFailure('the model refused nothing');
}

/// Fails unless every figure [given] says is the one [engine] says: the model leaves out what no
/// timeline reads. A map the model answers empty agrees with an empty one alone — a figure it
/// answers with nothing is a figure it says the engine holds empty, not one it says nothing of.
void expectSaid(Object? given, Object? engine, String reason) {
  switch ((given, engine)) {
    case (final Map<String, Object?> some, final Map<String, Object?> all)
        when some.isEmpty:
      expect(all, <String, Object?>{}, reason: reason);
    case (final Map<String, Object?> some, final Map<String, Object?> all):
      some.forEach((String key, Object? value) {
        // A figure the model gives that the engine's answer does not name is no agreement,
        // however it reads beside a figure the engine leaves out.
        expect(
          all.containsKey(key),
          isTrue,
          reason: '$reason: the engine says no $key',
        );
        expectSaid(value, all[key], '$reason, $key');
      });
    case (final List<Object?> some, final List<Object?> all):
      expect(some.length, all.length, reason: reason);
      for (int at = 0; at < some.length; at++) {
        expectSaid(some[at], all[at], '$reason, $at');
      }
    case (final double some, final num all):
      expect(some, closeTo(all, 1e-9), reason: reason);
    default:
      expect(given, engine, reason: reason);
  }
}

/// Whether the model's reading of the state, [given], agrees with the engine's [engine]: the
/// figures a timeline reads are compared as it reads them, and the composition the engine holds
/// active has its time compared whole — its presence on each side with its value, so a model
/// answering no time where the engine answered one, or the other way about, is a difference.
/// The recording's other compositions stand aside by name: their entries in [engine] name those
/// compositions and no comparison is made of them.
void sayState(Object? given, Object? engine, String where) {
  final Map<String, Object?> model = given! as Map<String, Object?>;
  final Map<String, Object?> state =
      (engine! as Map<String, Object?>)['state']! as Map<String, Object?>;
  expectSaid(
    <String, Object?>{
      for (final String figure in const <String>[
        'active_comp',
        'selected_layers',
      ])
        figure: model[figure],
    },
    state,
    where,
  );
  final Map<String, Object?> engineTimes =
      (state['times'] ?? const <String, Object?>{}) as Map<String, Object?>;
  final Map<String, Object?> modelTimes =
      (model['times'] ?? const <String, Object?>{}) as Map<String, Object?>;
  final String active = '${state['active_comp']}';
  expect(
    <String, Object?>{
      for (final MapEntry<String, Object?> time in modelTimes.entries)
        if (time.key == active) time.key: time.value,
    },
    <String, Object?>{
      if (engineTimes.containsKey(active)) active: engineTimes[active],
    },
    reason: where,
  );
}

/// A refusal the model makes in the engine's own words, before it is thrown as the SDKs refuse it.
final class _Refused implements Exception {
  const _Refused(this.words);

  /// The engine's own words for the refusal.
  final String words;
}
