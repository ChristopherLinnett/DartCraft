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
  FakeLayer(this.id, this.name, {this.inPoint = 0, this.outPoint = 10})
    : start = inPoint;

  final int id;
  final String name;
  double inPoint;
  double outPoint;
  double start;

  FakeLayer copy() =>
      FakeLayer(id, name, inPoint: inPoint, outPoint: outPoint)..start = start;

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

/// One composition, 30 frames a second and ten seconds long unless a test says otherwise, that
/// answers the commands a timeline sends and the reads of a round.
final class FakeComposition {
  FakeComposition(this.layers);

  /// A composition of layers called [names], the first one at the top, ids 4, 28, 52, ...
  FakeComposition.named(List<String> names)
    : layers = <FakeLayer>[
        for (int place = 0; place < names.length; place++)
          FakeLayer(_firstLayer + _layerStep * place, names[place]),
      ];

  static const int id = 1;

  // How the engine numbers the layers it makes.
  static const int _firstLayer = 4;
  static const int _layerStep = 24;

  double frameRate = 30;
  double duration = 10;

  /// The composition's resolution, which no row shows.
  String resolution = 'Auto';

  /// Where the project is saved.
  String? path;

  /// Whether a read of the composition fails.
  bool failing = false;

  /// The layers from the top one down.
  List<FakeLayer> layers;

  /// The ids of the selected layers.
  List<int> selected = <int>[];

  /// The playhead, in seconds, as the engine keeps it: nowhere until it is put somewhere, which is
  /// the start.
  double? timeSet;

  /// Where the playhead is, in seconds.
  double get time => timeSet ?? 0;

  /// The id of the next layer made: the number before a solid's is its item's in the project, which
  /// a half that is split off has none of.
  late int nextLayer = _firstLayer + _layerStep * layers.length - 1;

  /// The commands the engine took, by their ids, in order.
  final List<String> commands = <String>[];

  /// Everything the engine was asked for, its commands and the tools a round reads with alike, in
  /// the order it came.
  final List<String> asked = <String>[];

  /// The `merge` key of each `layer.timing` the engine took, in order.
  final List<Object?> merges = <Object?>[];

  /// What a command is refused with, by the command's id.
  final Map<String, CraftException> refusing = <String, CraftException>{};

  /// What a command waits for before the engine takes it, by the command's id.
  final Map<String, Future<void>> slow = <String, Future<void>>{};

  /// How many undo steps the history holds.
  int get steps => _current;

  /// The states the history holds, each as the layers it had, with the step's label and the key
  /// that folds later changes into it.
  final List<(String label, String? merge, List<FakeLayer> layers)> _states =
      <(String, String?, List<FakeLayer>)>[('Original', null, <FakeLayer>[])];
  int _current = 0;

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

  List<FakeLayer> _snapshot() => <FakeLayer>[
    for (final FakeLayer layer in layers) layer.copy(),
  ];

  /// Whether a step is being made, which what a batch runs is part of.
  bool _making = false;

  /// Records the change made as a step called [label], folded into the one before when both carry
  /// [merge].
  void _step(String label, String? merge, void Function() change) {
    if (_making) return change();
    final List<FakeLayer> before = _snapshot();
    _making = true;
    try {
      change();
    } finally {
      _making = false;
    }
    if (_describe(before) == _describe(layers)) return;
    if (_current == 0) _states[0] = ('Original', null, before);
    if (merge != null &&
        _current == _states.length - 1 &&
        _states[_current].$2 == merge) {
      _states[_current] = (label, merge, _snapshot());
      return;
    }
    _states
      ..removeRange(_current + 1, _states.length)
      ..add((label, merge, _snapshot()));
    _current++;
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

  /// What the engine answers [command] with.
  Object? run(String command, Map<String, Object?> arguments) {
    commands.add(command);
    asked.add(command);
    if (refusing[command] case final CraftException refusal) throw refusal;
    return switch (command) {
      EngineCommandIds.fileNewProject || EngineCommandIds.fileSaveAs => null,
      EngineCommandIds.layerTiming => _timing(arguments),
      EngineCommandIds.layerArrange => _arrange(arguments),
      EngineCommandIds.layerSelect => selected = _layersOf(arguments),
      EngineCommandIds.timeSet => _setTime(
        (arguments['time']! as num).toDouble(),
      ),
      EngineCommandIds.editUndo => _undo(),
      EngineCommandIds.engineBatch => _batch(arguments),
      EngineCommandIds.compOpen => <String, Object?>{'comp': id},
      EngineCommandIds.editSplitLayer => _split(arguments),
      _ => throw StateError('the stand-in engine has no command $command'),
    };
  }

  static List<int> _layersOf(Map<String, Object?> arguments) =>
      (arguments['layers']! as List<Object?>).cast<int>();

  double _frame(double seconds) => (seconds * frameRate).round() / frameRate;

  Object? _timing(Map<String, Object?> arguments) {
    double? seconds(String key) => (arguments[key] as num?)?.toDouble();
    final double frame = 1 / frameRate;
    merges.add(arguments['merge']);
    _step('Layer Timing', arguments['merge'] as String?, () {
      for (final FakeLayer layer in _layersOf(arguments).map(this.layer)) {
        final double? to = seconds('start');
        final double by =
            seconds('delta') ?? (to == null ? 0 : to - layer.start);
        layer
          ..inPoint = _frame(layer.inPoint + by)
          ..outPoint = _frame(layer.outPoint + by)
          ..start = _frame(layer.start + by);
        // A point moved by an amount stops at the composition's start or end, unless it lay beyond
        // it already, and whichever way it is trimmed a layer is left a frame.
        if (seconds('in') ?? seconds('inDelta') case final double moved) {
          final double to = arguments.containsKey('in')
              ? moved
              : max(layer.inPoint + moved, min(layer.inPoint, 0));
          layer.inPoint = min(_frame(to), _frame(layer.outPoint - frame));
        }
        if (seconds('out') ?? seconds('outDelta') case final double moved) {
          final double to = arguments.containsKey('out')
              ? moved
              : min(layer.outPoint + moved, max(layer.outPoint, duration));
          layer.outPoint = max(_frame(to), _frame(layer.inPoint + frame));
        }
      }
    });
    return null;
  }

  Object? _arrange(Map<String, Object?> arguments) {
    _step('Arrange Layers', null, () {
      final List<FakeLayer> block = <FakeLayer>[
        for (final FakeLayer layer in layers)
          if (_layersOf(arguments).contains(layer.id)) layer,
      ];
      layers.removeWhere(block.contains);
      final int place = switch (arguments) {
        {'index': final int index} => index - 1,
        {'to': 'back'} => layers.length,
        _ => 0,
      };
      layers.insertAll(place.clamp(0, layers.length), block);
    });
    return null;
  }

  Object? _setTime(double seconds) {
    final double at = _frame(seconds.clamp(0, duration - 1 / frameRate));
    return <String, Object?>{'time': timeSet = at};
  }

  Object? _undo() {
    // The engine refuses the undo of the first state and makes no step of it, so a caller hears the
    // same refusal here as it does from the engine.
    if (_current == 0) {
      throw _refusal(
        'command `edit.undo` is not available right now: nothing to undo',
      );
    }
    _current--;
    layers = <FakeLayer>[
      for (final FakeLayer l in _states[_current].$3) l.copy(),
    ];
    selected = <int>[
      for (final int id in selected)
        if (layers.any((FakeLayer layer) => layer.id == id)) id,
    ];
    return <String, Object?>{'undone': _states[_current + 1].$1};
  }

  Object? _batch(Map<String, Object?> arguments) {
    final List<Object?> results = <Object?>[];
    // A step that refuses takes the whole batch back: the engine keeps nothing of the steps before
    // it, and makes no undo step of any of it.
    final List<FakeLayer> asTheyWere = _snapshot();
    final List<int> chosen = <int>[...selected];
    try {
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
    } on CraftException {
      layers = asTheyWere;
      selected = chosen;
      rethrow;
    }
    return <String, Object?>{'results': results, 'steps': results.length};
  }

  Object? _split(Map<String, Object?> arguments) {
    final List<int> made = <int>[];
    _step('Split Layer', null, () {
      for (final int target in _layersOf(arguments)) {
        final FakeLayer layer = this.layer(target);
        if (time <= layer.inPoint || time >= layer.outPoint) continue;
        final FakeLayer later = FakeLayer(nextLayer, layer.name)
          ..inPoint = time
          ..outPoint = layer.outPoint
          ..start = layer.start;
        nextLayer += _layerStep;
        layer.outPoint = time;
        layers.insert(layers.indexOf(layer), later);
        made.add(later.id);
      }
      if (made.isNotEmpty) selected = made;
    });
    return made;
  }

  /// What the engine answers [tool] of a round with, counted among what it was asked.
  Object? read(String tool, Map<String, Object?> arguments) {
    asked.add(tool);
    return _read(tool, arguments);
  }

  Object? _read(String tool, Map<String, Object?> arguments) => switch (tool) {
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
          if (timeSet case final double seconds)
            '$id': (seconds * EngineTicks.perSecond).round(),
        },
      },
    },
    EngineTools.history => <String, Object?>{
      'branches': 0,
      'current': _current,
      'states': <Object?>[
        for (int at = 0; at < _states.length; at++)
          <String, Object?>{
            'current': at == _current,
            'depth': 0,
            'future': at > _current,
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
      'dirty': _current > 0,
      'path': path,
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
      'resolution': resolution,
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
