// What the stand-in engine of the timeline's tests answers with: one composition whose layers a
// few commands change, as the answers them, and the reads of the document's rounds. The state a
// command is answered over is a value: what a command makes is a new one, published only once the
// answer is whole, so a refusal leaves nothing moved — not what a test reads again, and not what
// it kept from before. `timeline_fake_test.dart` holds it to what the engine itself answered.

import 'dart:async';
import 'dart:math';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'stand_in_engine.dart';

/// A layer of [FakeComposition]: a value. Nothing read of the fake can be changed in place, by a
/// test or by the fake's own command, so what a test kept of the state stands as it was however
/// the command ends.
final class FakeLayer {
  FakeLayer(int id, String name, {double inPoint = 0, double outPoint = 10})
    : this._(id, name, inPoint, outPoint, start: inPoint);

  FakeLayer._(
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

/// What a state of the history holds. The layers are values, so a state shares them with the
/// state the next step changed without either moving.
typedef _Document = ({List<FakeLayer> layers, int nextLayer});

/// Everything the engine holds of a project, one value: each part is one that making it asks
/// for, so a command answers a new [with] of its own and a part added later is in none by
/// accident.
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
  }) : layers = List<FakeLayer>.unmodifiable(layers),
       selected = List<int>.unmodifiable(selected);

  final double frameRate;
  final double duration;
  final String resolution;
  final String? path;
  final List<FakeLayer> layers;
  final int nextLayer;
  final List<int> selected;
  final double? timeSet;

  _Held _again({
    List<FakeLayer>? layers,
    int? nextLayer,
    List<int>? selected,
    double? timeSet,
    String? path,
    double? duration,
    String? resolution,
  }) => _Held(
    frameRate: frameRate,
    duration: duration ?? this.duration,
    resolution: resolution ?? this.resolution,
    path: path ?? this.path,
    layers: layers ?? this.layers,
    nextLayer: nextLayer ?? this.nextLayer,
    selected: selected ?? this.selected,
    timeSet: timeSet ?? this.timeSet,
  );

  _Held withLayers(List<FakeLayer> moved) => _again(layers: moved);

  _Held withNextLayer(int id) => _again(nextLayer: id);

  _Held withSelected(List<int> ids) => _again(selected: ids);

  _Held withTimeSet(double? seconds) => _again(timeSet: seconds);

  _Held withPath(String path) => _again(path: path);

  _Held withDuration(double seconds) => _again(duration: seconds);

  _Held withResolution(String name) => _again(resolution: name);
}

/// The layers a command names and what each is for, read beside [FakeComposition._keys].
enum _Kind {
  /// The composition's id: the engine reads only a whole number of the composition it holds,
  /// measured at its command line.
  comp,

  /// A layer id, or a list of them: a whole number of a layer that stands, in each command's
  /// own reading of what an id it cannot read is worth.
  ids,

  /// The time to put the playhead at: any number to the engine, and one written otherwise is
  /// as no time at all.
  time,

  /// A place to move layers to: a whole index, or none — the engine reads an index written
  /// with a decimal point as no place, measured, and a `to` of no known word likewise.
  place,

  /// Text the engine takes as it is given: shown back, or folding nothing when it is none.
  text,
}

/// One composition, 30 frames a second and ten seconds long unless a test says otherwise, that
/// answers the commands a timeline sends and the reads of a round. A command is answered over a
/// state of its own, made whole below, and published in one step; there is nothing to roll back,
/// and nothing mutable to keep hold of.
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
      ),
      _states = <(String, String?, _Document)>[
        (
          'Original',
          null,
          (layers: const <FakeLayer>[], nextLayer: _firstLayer),
        ),
      ];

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

  double get frameRate => _held.frameRate;

  double get duration => _held.duration;
  set duration(double seconds) => _held = _held.withDuration(seconds);

  /// The composition's resolution, which no row shows.
  set resolution(String name) => _held = _held.withResolution(name);

  /// Where the project is saved.
  set path(String path) => _held = _held.withPath(path);

  /// The layers from the top one down, a list no one can change in place.
  ///
  /// A test changes them through the fake alone — by this setter with a list of its own, or by
  /// [replace] with one layer changed — which is how the engine's own layers are changed too:
  /// in new values, heard of as one whole.
  List<FakeLayer> get layers => _held.layers;
  set layers(List<FakeLayer> layers) => _held = _held.withLayers(layers);

  /// The one way a test gives one live layer a new value: through the fake, whole, as a command
  /// does.
  void replace(FakeLayer layer) => _held = _held.withLayers(<FakeLayer>[
    for (final FakeLayer live in _held.layers)
      if (live.id == layer.id) layer else live,
  ]);

  /// The ids of the selected layers, a list no one can change in place.
  List<int> get selected => _held.selected;
  set selected(List<int> ids) => _held = _held.withSelected(ids);

  /// Where the playhead is, in seconds.
  double get time => _held.timeSet ?? 0;

  /// Puts the playhead at [seconds]. The engine has it nowhere until it is put somewhere, which
  /// is the start.
  set time(double seconds) => _held = _held.withTimeSet(seconds);

  /// The id of the next layer made.
  int get nextLayer => _held.nextLayer;
  set nextLayer(int id) => _held = _held.withNextLayer(id);

  /// How many undo steps the history holds.
  int get steps => _current;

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
    orElse: () => throw _refusal(
      'no layer $id (use a layer id, "#n" or a name from comp.info)',
    ),
  );

  static CraftException _refusal(String words) =>
      CommandFailedException('command', words, message: words);

  final List<(String label, String? merge, _Document document)> _states;
  int _current = 0;

  /// The history one step for [after], what stood before being [before], folded into the step
  /// before when both carry [merge]. A step of a batch is no step of its own; the batch's one
  /// label stands for them all.
  void _stepped(_Held before, _Held after, String label, String? merge) {
    if (_describe(before.layers) == _describe(after.layers)) return;
    final _Document was = (layers: before.layers, nextLayer: before.nextLayer);
    if (_current == 0) _states[0] = ('Original', null, was);
    if (merge != null &&
        _current == _states.length - 1 &&
        _states[_current].$2 == merge) {
      _states[_current] = (
        label,
        merge,
        (layers: after.layers, nextLayer: after.nextLayer),
      );
      return;
    }
    _states
      ..removeRange(_current + 1, _states.length)
      ..add((label, merge, (layers: after.layers, nextLayer: after.nextLayer)));
    _current++;
  }

  /// Whether the command answered now is a step of a batch, which makes no step of its own.
  bool _making = false;

  static String _describe(List<FakeLayer> layers) => <String>[
    for (final FakeLayer l in layers)
      '${l.id} ${l.inPoint} ${l.outPoint} ${l.start}',
  ].join(';');

  FutureOr<Object?> _run(String method, Map<String, Object?> params) {
    final String command = params['command']! as String;
    final Map<String, Object?> arguments =
        params['params']! as Map<String, Object?>;
    // The engine was asked when the call came, not when it answered: a test holds that a call
    // stands asked while its reply waits.
    commands.add(command);
    asked.add(command);
    final Future<void>? wait = slow[command];
    return wait == null
        ? _take(command, arguments)
        : wait.then((_) => _take(command, arguments));
  }

  /// What the engine answers [command] with. One it refuses changes nothing, a batch's steps
  /// before the one that was refused included: a command's state is published only once the
  /// answer is whole.
  Object? run(String command, Map<String, Object?> arguments) {
    commands.add(command);
    asked.add(command);
    return _take(command, arguments);
  }

  Object? _take(String command, Map<String, Object?> arguments) {
    if (refusing[command] case final CraftException refusal) throw refusal;
    final _Answer answer = _answer(_held, command, arguments);
    _held = answer.held;
    return answer.said;
  }

  /// The keys a command takes here, beside the composition's, which every command takes. The
  /// engine refuses a key it does not know, and this one it does not, so a step that spells one
  /// otherwise is never answered as made.
  static const Map<String, Set<String>> _keys = <String, Set<String>>{
    EngineCommandIds.fileNewProject: <String>{},
    EngineCommandIds.fileSaveAs: <String>{'path'},
    EngineCommandIds.layerTiming: <String>{'layers', 'merge', ..._times},
    EngineCommandIds.layerArrange: <String>{'layers', 'to', 'index'},
    EngineCommandIds.layerSelect: <String>{'layers'},
    EngineCommandIds.timeSet: <String>{'time'},
    EngineCommandIds.editUndo: <String>{},
    EngineCommandIds.engineBatch: <String>{'steps', 'label'},
    EngineCommandIds.compOpen: <String>{},
    EngineCommandIds.editSplitLayer: <String>{'layers'},
  };

  /// What `layer.timing` moves a layer's times by.
  static const Set<String> _times = <String>{
    'start',
    'delta',
    'in',
    'inDelta',
    'out',
    'outDelta',
  };

  /// What each key of a command takes, measured on the engine's own command line at the pin:
  /// the words the refusals below give are the engine's.
  static const Map<String, _Kind> _kinds = <String, _Kind>{
    'comp': _Kind.comp,
    'layers': _Kind.ids,
    'index': _Kind.place,
    'to': _Kind.place,
    'time': _Kind.time,
    'merge': _Kind.text,
    'path': _Kind.text,
    'label': _Kind.text,
  };

  _Answer _answer(_Held held, String command, Map<String, Object?> arguments) {
    final Set<String>? keys = _keys[command];
    if (keys == null) {
      throw StateError('the stand-in engine has no command $command');
    }
    final Set<String> unknown = arguments.keys
        .toSet()
        .difference(keys)
        .difference(const <String>{'comp'});
    if (unknown.isNotEmpty) {
      throw _refusal(
        'invalid parameters for `$command`: unknown parameter(s) '
        '${unknown.map((String key) => '`$key`').join(', ')}',
      );
    }
    // Read by kind before anything is dispatched, so no command moves a layer of its state and
    // then hears its own parameters were none. The engine reads a composition's id only as a
    // whole number: `comp: 1.0`, which compares equal to its `1`, is refused as no composition,
    // in its words. A time written otherwise is as no time at all, which is what the engine
    // says it needs. A layer id and a place are read below, where it is known whether the
    // command has the engine's strictness for what it cannot read — `layer.select` drops it and
    // the others are refused — and a place written with a decimal point is no place, which the
    // engine measured to answer made, the default taking the layer to the front.
    for (final String key in arguments.keys) {
      switch ((_kinds[key], arguments[key])) {
        case (_Kind.comp, final Object comp) when comp is! int || comp != id:
          throw _refusal(
            command == EngineCommandIds.compOpen
                ? 'no active composition'
                : 'no composition $comp',
          );
        case (_Kind.time, final Object value) when value is! num:
          throw _refusal(
            'invalid parameters for `$command`: need `time`, `frame` or '
            '`timecode`',
          );
        default:
          break;
      }
    }
    return switch (command) {
      EngineCommandIds.fileSaveAs => (
        said: held.withPath(arguments['path']! as String).path,
        held: held.withPath(arguments['path']! as String),
      ),
      EngineCommandIds.layerTiming => _timing(held, arguments),
      EngineCommandIds.layerArrange => _arrange(held, arguments),
      EngineCommandIds.layerSelect => _select(held, arguments),
      EngineCommandIds.timeSet => _setTime(held, arguments),
      EngineCommandIds.editUndo => _undo(held),
      EngineCommandIds.engineBatch => _batch(held, arguments),
      EngineCommandIds.compOpen => (
        said: <String, Object?>{'comp': id},
        held: held,
      ),
      EngineCommandIds.editSplitLayer => _split(held, arguments),
      _ => (said: null, held: held),
    };
  }

  _Answer _select(_Held held, Map<String, Object?> arguments) {
    // The engine selects what it can read and drops the rest, measured: an id written
    // otherwise, or of no layer, names no layer to select.
    final List<int> ids = <int>[
      for (final Object? one in _idsOf(arguments))
        if (one is int && held.layers.any((FakeLayer layer) => layer.id == one))
          one,
    ];
    return (said: ids, held: held.withSelected(ids));
  }

  /// The ids a command names, as given: a lone id reads as the one-element list the engine was
  /// measured to read it as.
  static List<Object?> _idsOf(Map<String, Object?> arguments) =>
      switch (arguments['layers']) {
        final List<Object?> ones => ones,
        final Object? one => <Object?>[one],
      };

  /// The layers a strict command names, each id read whole as the engine reads one: anything it
  /// cannot read, an id written with a decimal point among it, is refused in its words, however
  /// the id is spelled.
  List<FakeLayer> _ids(_Held held, Map<String, Object?> arguments) =>
      <FakeLayer>[
        for (final Object? one in _idsOf(arguments))
          switch (one) {
            final int id
                when held.layers.any((FakeLayer layer) => layer.id == id) =>
              held.layers.firstWhere((FakeLayer layer) => layer.id == id),
            final Object? none => throw _refusal(
              'no layer $none (use a layer id, "#n" or a name from comp.info)',
            ),
          },
      ];

  double _frame(double seconds) => (seconds * frameRate).round() / frameRate;

  _Answer _timing(_Held held, Map<String, Object?> arguments) {
    double? seconds(String key) => (arguments[key] as num?)?.toDouble();
    // The engine takes a timing that moves nothing and changes nothing. A timeline means none,
    // and this answers none as made.
    if (!arguments.keys.any(_times.contains)) {
      throw StateError('a timing that moves nothing: $arguments');
    }
    final double frame = 1 / held.frameRate;
    merges.add(arguments['merge']);
    final List<FakeLayer> moved = <FakeLayer>[
      for (final FakeLayer layer in _ids(held, arguments))
        () {
          final double? to = seconds('start');
          final double by = to == null
              ? seconds('delta') ?? 0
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
          if (seconds('in') case final double to) trimIn(to);
          if (seconds('inDelta') case final double by) {
            trimIn(max(each.inPoint + by, min(each.inPoint, 0)));
          }
          if (seconds('out') case final double to) trimOut(to);
          if (seconds('outDelta') case final double by) {
            trimOut(min(each.outPoint + by, max(each.outPoint, held.duration)));
          }
          return each;
        }(),
    ];
    final _Held next = held.withLayers(<FakeLayer>[
      for (final FakeLayer layer in held.layers)
        moved.firstWhere(
          (FakeLayer one) => one.id == layer.id,
          orElse: () => layer,
        ),
    ]);
    if (!_making) {
      _stepped(held, next, 'Layer Timing', arguments['merge'] as String?);
    }
    return (said: null, held: next);
  }

  _Answer _arrange(_Held held, Map<String, Object?> arguments) {
    final Set<FakeLayer> moved = _ids(held, arguments).toSet();
    final List<FakeLayer> block = <FakeLayer>[
      for (final FakeLayer layer in held.layers)
        if (moved.contains(layer)) layer,
    ];
    final List<FakeLayer> rest = <FakeLayer>[
      for (final FakeLayer layer in held.layers)
        if (!moved.contains(layer)) layer,
    ];
    // The engine reads a place as a whole index, counted from the top of what its answer lists;
    // an index written with a decimal point, and a `to` of no word it knows, are read as no
    // place, which is the front, measured.
    final int place = switch (arguments) {
      {'index': final int index} => index - 1,
      {'to': 'back'} => rest.length,
      _ => 0,
    };
    final _Held next = held.withLayers(
      <FakeLayer>[...rest]..insertAll(place.clamp(0, rest.length), block),
    );
    if (!_making) _stepped(held, next, 'Arrange Layers', null);
    return (said: null, held: next);
  }

  _Answer _setTime(_Held held, Map<String, Object?> arguments) {
    // The engine puts the playhead on a frame of the composition and answers it there: a time
    // written between frames comes back as the frame nearest it, in the answer and in every
    // reading after. Measured on the engine's command line.
    final double seconds = _frame(
      (arguments['time']! as num)
          .toDouble()
          .clamp(0, held.duration - 1 / held.frameRate)
          .toDouble(),
    );
    return (
      said: <String, Object?>{'time': seconds},
      held: held.withTimeSet(seconds),
    );
  }

  _Answer _undo(_Held held) {
    // The engine refuses the undo of the first state and makes no step of it, so a caller hears
    // the same refusal here as it does from the engine.
    if (_current == 0) {
      throw _refusal(
        'command `edit.undo` is not available right now: nothing to undo',
      );
    }
    final String undone = _states[_current].$1;
    final _Document before = _states[--_current].$3;
    return (
      said: <String, Object?>{'undone': undone},
      held: held
          .withLayers(before.layers)
          .withNextLayer(before.nextLayer)
          // A selection of a layer the undone step made stands for nothing now.
          .withSelected(<int>[
            for (final int id in held.selected)
              if (before.layers.any((FakeLayer layer) => layer.id == id)) id,
          ]),
    );
  }

  _Answer _batch(_Held held, Map<String, Object?> arguments) {
    final List<Object?> results = <Object?>[];
    _Answer answer = (said: null, held: held);
    _making = true;
    try {
      for (final Object? step in arguments['steps']! as List<Object?>) {
        final Map<String, Object?> one = (step! as RunStep).toJson();
        final String command = one['command']! as String;
        final Map<String, Object?> params =
            one['params']! as Map<String, Object?>;
        commands.add(command);
        asked.add(command);
        try {
          if (refusing[command] case final CraftException refusal) {
            throw refusal;
          }
          answer = _answer(answer.held, command, params);
          results.add(answer.said);
        } on CraftException catch (refusal) {
          throw _refusal(
            'step ${results.length + 1} ($command): ${refusal.message}; the '
            'batch was rolled back (nothing changed)',
          );
        }
      }
    } finally {
      _making = false;
    }
    _stepped(held, answer.held, arguments['label']! as String, null);
    return (
      said: <String, Object?>{'results': results, 'steps': results.length},
      held: answer.held,
    );
  }

  _Answer _split(_Held held, Map<String, Object?> arguments) {
    final List<FakeLayer> ordered = <FakeLayer>[...held.layers];
    int nextLayer = held.nextLayer;
    // The playhead this splits at is the one of the state answered over, which a step before
    // this one in the same batch may have moved.
    final double cutAt = held.timeSet ?? 0;
    final List<int> made = <int>[];
    for (final FakeLayer cut in _ids(held, arguments)) {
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
    final _Held next = held
        .withLayers(ordered)
        .withNextLayer(nextLayer)
        // What it made is selected, which is nothing where it made nothing.
        .withSelected(made);
    if (!_making) _stepped(held, next, 'Split Layer', null);
    return (said: made, held: next);
  }

  /// What the engine answers [tool] of a round with, counted among what it was asked.
  FutureOr<Object?> read(String tool, Map<String, Object?> arguments) {
    asked.add(tool);
    final Future<void>? wait = tool == EngineTools.getComp ? slowRead : null;
    return wait == null ? _read(tool) : wait.then((_) => _read(tool));
  }

  Object? _read(String tool) => switch (tool) {
    EngineTools.getState => <String, Object?>{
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
      'current': steps,
      'states': <Object?>[
        for (int at = 0; at < _states.length; at++)
          <String, Object?>{
            'current': at == steps,
            'depth': 0,
            'future': at > steps,
            'id': 's$at',
            'index': at,
            'label': _states[at].$1,
            'line': true,
            'parent': at == 0 ? null : at - 1,
          },
      ],
    },
    EngineTools.getProject => <String, Object?>{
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

/// What one command answered: what the engine said, and the whole state the answer makes, which
/// is the engine's from the answer on.
typedef _Answer = ({Object? said, _Held held});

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
String refusalOf(void Function() call) {
  try {
    call();
  } on CraftException catch (refusal) {
    return refusal.message;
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
