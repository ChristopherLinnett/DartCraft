// What the stand-in engine of the timeline's tests answers with: one composition whose layers a
// few commands change, as the engine answers them, and the reads of the document's rounds.
// `timeline_fake_test.dart` holds it to what the engine itself answered.

import 'dart:async';
import 'dart:math';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'stand_in_engine.dart';

/// A layer of [FakeComposition].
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
  double inPoint;
  double outPoint;
  double start;

  FakeLayer copy() => FakeLayer._(id, name, inPoint, outPoint, start: start);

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

/// What a state of the history holds.
typedef _Document = ({List<FakeLayer> layers, int nextLayer});

List<FakeLayer> _copies(List<FakeLayer> layers) => <FakeLayer>[
  for (final FakeLayer layer in layers) layer.copy(),
];

/// Everything the engine holds of a project. Each part is one that making it asks for, so a [copy]
/// leaves none out, one that is added later included.
final class _Held {
  _Held({
    required this.frameRate,
    required this.duration,
    required this.resolution,
    required this.path,
    required this.layers,
    required this.nextLayer,
    required this.selected,
    required this.timeSet,
    required this.states,
    required this.current,
  });

  double frameRate;
  double duration;
  String resolution;
  String? path;
  List<FakeLayer> layers;
  int nextLayer;
  List<int> selected;
  double? timeSet;

  /// The states the history holds, each with its step's label and the key that folds later changes
  /// into it. The first is what it was before the first step, and holds it from then on.
  final List<(String label, String? merge, _Document document)> states;
  int current;

  _Held copy() => _Held(
    frameRate: frameRate,
    duration: duration,
    resolution: resolution,
    path: path,
    layers: _copies(layers),
    nextLayer: nextLayer,
    selected: <int>[...selected],
    timeSet: timeSet,
    states: <(String, String?, _Document)>[...states],
    current: current,
  );
}

/// One composition, 30 frames a second and ten seconds long unless a test says otherwise, that
/// answers the commands a timeline sends and the reads of a round.
final class FakeComposition {
  FakeComposition(List<FakeLayer> layers)
    : _held = _Held(
        frameRate: 30,
        duration: 10,
        resolution: 'Auto',
        path: null,
        layers: _copies(layers),
        // The number before a solid's is its item's in the project, which a half that is split off
        // has none of.
        nextLayer: _firstLayer + _layerStep * layers.length - 1,
        selected: <int>[],
        timeSet: null,
        states: <(String, String?, _Document)>[
          (
            'Original',
            null,
            (layers: const <FakeLayer>[], nextLayer: _firstLayer),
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

  double get frameRate => _held.frameRate;

  double get duration => _held.duration;
  set duration(double seconds) => _held.duration = seconds;

  /// The composition's resolution, which no row shows.
  set resolution(String name) => _held.resolution = name;

  /// Where the project is saved.
  set path(String path) => _held.path = path;

  /// The layers from the top one down.
  ///
  /// The fake holds its own layers throughout: what a test hands it, at the start or by this
  /// setter, it takes a copy of, and what its getters give out are the fake's own. So a test
  /// moves a layer of the fake through the fake, as the engine moves its own, and nothing a
  /// test kept of what it handed in moves anything behind the fake.
  List<FakeLayer> get layers => _held.layers;
  set layers(List<FakeLayer> layers) => _held.layers = _copies(layers);

  /// The ids of the selected layers.
  List<int> get selected => _held.selected;
  set selected(List<int> ids) => _held.selected = ids;

  /// Where the playhead is, in seconds.
  double get time => _held.timeSet ?? 0;

  /// Puts the playhead at [seconds]. The engine has it nowhere until it is put somewhere, which is
  /// the start.
  set time(double seconds) => _held.timeSet = seconds;

  /// The id of the next layer made.
  int get nextLayer => _held.nextLayer;
  set nextLayer(int id) => _held.nextLayer = id;

  /// How many undo steps the history holds.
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

  /// What a command waits for before the engine takes it, by the command's id.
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

  _Document get _document => (layers: _copies(layers), nextLayer: nextLayer);

  /// Whether a step is being made, which what a batch runs is part of.
  bool _making = false;

  /// Records the change made as a step called [label], folded into the one before when both carry
  /// [merge].
  void _step(String label, String? merge, void Function() change) {
    if (_making) return change();
    final _Document before = _document;
    _making = true;
    try {
      change();
    } finally {
      _making = false;
    }
    if (_describe(before.layers) == _describe(layers)) return;
    final _Held held = _held;
    if (held.current == 0) held.states[0] = ('Original', null, before);
    if (merge != null &&
        held.current == held.states.length - 1 &&
        held.states[held.current].$2 == merge) {
      held.states[held.current] = (label, merge, _document);
      return;
    }
    held.states
      ..removeRange(held.current + 1, held.states.length)
      ..add((label, merge, _document));
    held.current++;
  }

  static String _describe(List<FakeLayer> layers) => <String>[
    for (final FakeLayer l in layers)
      '${l.id} ${l.inPoint} ${l.outPoint} ${l.start}',
  ].join(';');

  FutureOr<Object?> _run(String method, Map<String, Object?> params) {
    final String command = params['command']! as String;
    final Map<String, Object?> arguments =
        params['params']! as Map<String, Object?>;
    final Future<void>? wait = slow[command];
    return wait == null
        ? run(command, arguments)
        : wait.then((_) => run(command, arguments));
  }

  /// What the engine answers [command] with. One it refuses changes nothing, a batch's steps before
  /// the one that was refused included.
  Object? run(String command, Map<String, Object?> arguments) {
    commands.add(command);
    asked.add(command);
    if (refusing[command] case final CraftException refusal) throw refusal;
    final _Held before = _held.copy();
    try {
      return _answer(command, arguments);
    } on Object {
      _held = before;
      rethrow;
    }
  }

  /// The keys a command takes here, beside the composition's, which every command takes. The engine
  /// refuses a key it does not know, and this one it does not, so a step that spells one otherwise
  /// is never answered as made.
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

  Object? _answer(String command, Map<String, Object?> arguments) {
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
    if (arguments['comp'] case final Object comp when comp != id) {
      throw _refusal(
        command == EngineCommandIds.compOpen
            ? 'no active composition'
            : 'no composition $comp',
      );
    }
    return switch (command) {
      EngineCommandIds.fileSaveAs => _held.path = arguments['path']! as String,
      EngineCommandIds.layerTiming => _timing(arguments),
      EngineCommandIds.layerArrange => _arrange(arguments),
      EngineCommandIds.layerSelect => selected = <int>[
        for (final int id in _layersOf(arguments))
          if (layers.any((FakeLayer layer) => layer.id == id)) id,
      ],
      EngineCommandIds.timeSet => _setTime(
        (arguments['time']! as num).toDouble(),
      ),
      EngineCommandIds.editUndo => _undo(),
      EngineCommandIds.engineBatch => _batch(arguments),
      EngineCommandIds.compOpen => <String, Object?>{'comp': id},
      EngineCommandIds.editSplitLayer => _split(arguments),
      _ => null,
    };
  }

  static List<int> _layersOf(Map<String, Object?> arguments) =>
      (arguments['layers']! as List<Object?>).cast<int>();

  double _frame(double seconds) => (seconds * frameRate).round() / frameRate;

  Object? _timing(Map<String, Object?> arguments) {
    double? seconds(String key) => (arguments[key] as num?)?.toDouble();
    // The engine takes a timing that moves nothing and changes nothing. A timeline means none, and
    // this answers none as made.
    if (!arguments.keys.any(_times.contains)) {
      throw StateError('a timing that moves nothing: $arguments');
    }
    final double frame = 1 / frameRate;
    merges.add(arguments['merge']);
    _step('Layer Timing', arguments['merge'] as String?, () {
      for (final FakeLayer layer in _layersOf(arguments).map(this.layer)) {
        final double? to = seconds('start');
        final double by = to == null ? seconds('delta') ?? 0 : to - layer.start;
        layer
          ..inPoint = _frame(layer.inPoint + by)
          ..outPoint = _frame(layer.outPoint + by)
          ..start = _frame(layer.start + by);
        // A point moved by an amount stops at the composition's start or end, unless it lay beyond
        // it already, and whichever way it is trimmed a layer is left a frame.
        void trimIn(double to) =>
            layer.inPoint = min(_frame(to), _frame(layer.outPoint - frame));
        void trimOut(double to) =>
            layer.outPoint = max(_frame(to), _frame(layer.inPoint + frame));
        if (seconds('in') case final double to) trimIn(to);
        if (seconds('inDelta') case final double by) {
          trimIn(max(layer.inPoint + by, min(layer.inPoint, 0)));
        }
        if (seconds('out') case final double to) trimOut(to);
        if (seconds('outDelta') case final double by) {
          trimOut(min(layer.outPoint + by, max(layer.outPoint, duration)));
        }
      }
    });
    return null;
  }

  Object? _arrange(Map<String, Object?> arguments) {
    _step('Arrange Layers', null, () {
      final Set<FakeLayer> moved = _layersOf(arguments).map(layer).toSet();
      final List<FakeLayer> block = layers.where(moved.contains).toList();
      layers.removeWhere(moved.contains);
      final int place = switch (arguments) {
        {'index': final int index} => index - 1,
        {'to': 'back'} => layers.length,
        _ => 0,
      };
      layers.insertAll(place.clamp(0, layers.length), block);
    });
    return null;
  }

  Object? _setTime(double seconds) => <String, Object?>{
    'time': time = _frame(seconds.clamp(0, duration - 1 / frameRate)),
  };

  Object? _undo() {
    // The engine refuses the undo of the first state and makes no step of it, so a caller hears the
    // same refusal here as it does from the engine.
    final _Held held = _held;
    if (held.current == 0) {
      throw _refusal(
        'command `edit.undo` is not available right now: nothing to undo',
      );
    }
    final String undone = held.states[held.current].$1;
    final _Document before = held.states[--held.current].$3;
    held
      ..layers = _copies(before.layers)
      ..nextLayer = before.nextLayer
      ..selected = <int>[
        for (final int id in selected)
          if (before.layers.any((FakeLayer layer) => layer.id == id)) id,
      ];
    return <String, Object?>{'undone': undone};
  }

  Object? _batch(Map<String, Object?> arguments) {
    final List<Object?> results = <Object?>[];
    _step(arguments['label']! as String, null, () {
      for (final Object? step in arguments['steps']! as List<Object?>) {
        final Map<String, Object?> one = (step! as RunStep).toJson();
        final String command = one['command']! as String;
        try {
          results.add(run(command, one['params']! as Map<String, Object?>));
        } on CraftException catch (refusal) {
          throw _refusal(
            'step ${results.length + 1} ($command): ${refusal.message}; the '
            'batch was rolled back (nothing changed)',
          );
        }
      }
    });
    return <String, Object?>{'results': results, 'steps': results.length};
  }

  Object? _split(Map<String, Object?> arguments) {
    final List<int> made = <int>[];
    _step('Split Layer', null, () {
      for (final FakeLayer layer in _layersOf(arguments).map(this.layer)) {
        if (time <= layer.inPoint || time >= layer.outPoint) continue;
        // No live layer is left holding an id the half is about to take. An id whose layer has
        // gone is given again, an undo's step back included — as the engine was measured to.
        while (layers.any((FakeLayer live) => live.id == nextLayer)) {
          nextLayer += _layerStep;
        }
        final FakeLayer later = FakeLayer._(
          nextLayer,
          layer.name,
          time,
          layer.outPoint,
          start: layer.start,
        );
        nextLayer += _layerStep;
        layer.outPoint = time;
        layers.insert(layers.indexOf(layer), later);
        made.add(later.id);
      }
    });
    // What it made is selected, which is nothing where it made nothing.
    return selected = made;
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
        'selected_layers': selected,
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
        for (int at = 0; at < _held.states.length; at++)
          <String, Object?>{
            'current': at == steps,
            'depth': 0,
            'future': at > steps,
            'id': 's$at',
            'index': at,
            'label': _held.states[at].$1,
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
          'layers': layers.length,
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
        for (int at = 0; at < layers.length; at++) layers[at].toJson(at + 1),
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
String refusalOf(void Function() call) {
  try {
    call();
  } on CraftException catch (refusal) {
    return refusal.message;
  }
  throw TestFailure('the model refused nothing');
}

/// Fails unless every figure [given] says is the one [engine] says: the model leaves out what no
/// timeline reads.
void expectSaid(Object? given, Object? engine, String reason) {
  switch ((given, engine)) {
    case (final Map<String, Object?> some, final Map<String, Object?> all):
      some.forEach((String key, Object? value) {
        // A figure the model gives that the engine's answer does not name is no agreement, however
        // it reads beside a figure the engine leaves out.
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
