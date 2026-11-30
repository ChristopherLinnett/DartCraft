// What the engine answered to the reads of a document's round for one layer that has an effect and
// keyframes, and for one that holds a property of every kind, and what a test of the inspector
// changes in it.

import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';

import 'stand_in_engine.dart';

/// The composition of the scene.
const int sceneComposition = 1;

/// The layer of the scene that is selected, a solid called Fill.
const int sceneLayer = 4;

/// The other layer, a text called Two: it has a property of each kind, groups deeper than a tree is
/// read at first, and an expression on its rotation.
const int kindsLayer = 31;

/// The path of the layer's opacity, which has two keyframes.
const String opacityPath = 'transform/opacity';

/// The path of the layer's position, which has none.
const String positionPath = 'transform/position';

/// The path of the layer's one effect's blurriness.
const String blurrinessPath = 'effects/#1/blurriness';

/// The most reads one test asks of a scene: many times what any of them does.
const int mostReads = 10000;

/// The engine's own replies to a round's reads (`test/fixtures/inspector_scene.json`, which holds
/// the commands that made them and the reads that were answered), as a stand-in answers them, and
/// the changes a call of the inspector makes to them, which a test applies as the engine would.
final class InspectorScene {
  /// The scene as the engine answered it.
  InspectorScene()
    : _replies = <String, Map<String, Object?>>{
        for (final Object? read
            in (jsonDecode(
                      File('test/fixtures/inspector_scene.json')
                          .readAsStringSync(),
                    )!
                    as Map<String, Object?>)['reads']!
                as List<Object?>)
          if (read case {
            'tool': final String tool,
            'arguments': final Map<String, Object?> arguments,
            'text': final String text,
          })
            _keyOf(tool, arguments): jsonDecode(text) as Map<String, Object?>,
      };

  final Map<String, Map<String, Object?>> _replies;

  /// The uid the next added effect takes. The engine gives out fresh uids, and never one it gave
  /// to an effect that went.
  int _nextEffectUid = 1000;

  /// What each read of a round asked for, as its tool and its arguments, in order.
  final List<String> asked = <String>[];

  static String _keyOf(String tool, Map<String, Object?> arguments) =>
      '$tool ${jsonEncode(Map<String, Object?>.fromEntries(arguments.entries.toList()..sort((MapEntry<String, Object?> a, MapEntry<String, Object?> b) => a.key.compareTo(b.key))))}';

  /// What the engine answers a read with, as the JSON it writes. A read the scene holds no answer
  /// for is refused.
  Object? read(String tool, Map<String, Object?> arguments) {
    asked.add('$tool ${jsonEncode(arguments)}');
    // Rounds that ask for each other would be answered for good, and no test would end.
    if (asked.length > mostReads) {
      throw StateError('the document has read $mostReads times');
    }
    return _replies[_keyOf(tool, arguments)] ??
        (throw StandInRefusal(
          'invalid parameters for `$tool`: no layer ${arguments['layer']}',
        ));
  }

  Map<String, Object?> get _state =>
      _replies[_keyOf(EngineTools.getState, <String, Object?>{})]!['state']!
          as Map<String, Object?>;

  static String _propertyKey(String path, int layer) => _keyOf(
    EngineTools.getProperty,
    <String, Object?>{'comp': sceneComposition, 'layer': layer, 'path': path},
  );

  Map<String, Object?> _property(String path, int layer) =>
      _replies[_propertyKey(path, layer)]!;

  /// The trees of [layer] the scene holds, one for each depth it was read at.
  List<Map<String, Object?>> _trees(int layer) => <Map<String, Object?>>[
    for (final MapEntry<String, Map<String, Object?>> reply in _replies.entries)
      if (reply.key.startsWith('${EngineTools.getLayer} ') &&
          reply.value['id'] == layer)
        reply.value,
  ];

  Iterable<Map<String, Object?>> _under(Map<String, Object?> node) sync* {
    yield node;
    for (final Object? child
        in (node['children'] as List<Object?>?) ?? <Object?>[]) {
      yield* _under(child! as Map<String, Object?>);
    }
  }

  /// The node at [path] in each of [layer]'s trees that reaches it.
  Iterable<Map<String, Object?>> _nodes(String path, int layer) => _trees(layer)
      .expand(
        (Map<String, Object?> tree) =>
            _under(tree['properties']! as Map<String, Object?>),
      )
      .where((Map<String, Object?> node) => node['path'] == path);

  /// Selects [layers] in the active composition.
  void select(List<int> layers) => _state['selected_layers'] = layers;

  /// Leaves no composition active, as a project that was just made is.
  void deactivate() => _state['active_comp'] = null;

  Map<String, Object?> get _history =>
      _replies[_keyOf(EngineTools.history, <String, Object?>{})]!;

  List<Map<String, Object?>> get _steps =>
      (_history['states']! as List<Object?>).cast<Map<String, Object?>>();

  void _stepsAre(List<Map<String, Object?>> steps) => _history
    ..['states'] = <Object?>[
      for (int at = 0; at < steps.length; at++)
        <String, Object?>{
          ...steps[at],
          'index': at,
          'current': at == steps.length - 1,
          'parent': at == 0 ? null : at - 1,
        },
    ]
    ..['current'] = steps.length - 1;

  /// The labels of the history's steps.
  List<String> get stepLabels => <String>[
    for (final Map<String, Object?> step in _steps) step['label']! as String,
  ];

  /// What the scene held before each step that [change] made, and the key of the calls folded in it.
  final List<({String before, Object? merge})> _made =
      <({String before, Object? merge})>[];

  int _ids = 0;

  /// Makes [change] as one step of the history that is called [label], or as part of the step
  /// before, when that was made with the same [merge].
  void step(String label, Object? merge, void Function() change) {
    if (merge == null || _made.isEmpty || _made.last.merge != merge) {
      _made.add((before: jsonEncode(_replies), merge: merge));
      _stepsAre(<Map<String, Object?>>[
        ..._steps,
        <String, Object?>{
          ..._steps.last,
          'id': 'made${_ids++}',
          'label': label,
        },
      ]);
    }
    change();
  }

  /// Takes the last step back, as `edit.undo` does.
  void undo() {
    final Map<String, Object?> before =
        jsonDecode(_made.removeLast().before) as Map<String, Object?>;
    final Map<String, Object?> state = _state;
    _replies
      ..clear()
      ..addAll(before.cast<String, Map<String, Object?>>());
    _replies[_keyOf(EngineTools.getState, <String, Object?>{})]!['state'] =
        state;
    // The composition stands where the live state leaves it, and every read the undo restored is
    // one the engine would now answer at that time.
    _retimeReads();
  }

  /// Leaves the history at its one first state, as `edit.purgeUndo` does.
  void purgeHistory() {
    _made.clear();
    _stepsAre(<Map<String, Object?>>[_steps.first]);
  }

  /// Moves the playhead of the composition to [seconds].
  void setPlayhead(double seconds) {
    (_state['times']! as Map<String, Object?>)['$sceneComposition'] =
        (seconds * EngineTicks.perSecond).round();
    _retimeReads();
  }

  /// Tells every tree and property read the time its composition now stands at: the engine answers
  /// each read at that time, whether the playhead moved or an undo left the composition there.
  void _retimeReads() {
    final Object? ticks =
        (_state['times']! as Map<String, Object?>)['$sceneComposition'];
    final double seconds = ticks is num
        ? EngineTicks.toSeconds(ticks.round())
        : 0.0;
    for (final MapEntry<String, Map<String, Object?>> reply
        in _replies.entries) {
      if (reply.key.startsWith('${EngineTools.getLayer} ') ||
          reply.key.startsWith('${EngineTools.getProperty} ')) {
        reply.value['time'] = seconds;
      }
    }
  }

  /// Gives the property at [path] of [layer] the value [value].
  void setValue(String path, Object? value, {int layer = sceneLayer}) {
    for (final Map<String, Object?> node in _nodes(path, layer)) {
      node['value'] = value;
    }
    _property(path, layer)['value'] = value;
  }

  /// The value of the property at [path] of [layer].
  Object? valueOf(String path, {int layer = sceneLayer}) =>
      _property(path, layer)['value'];

  /// Makes the expression of the property at [path] of [layer] fail with [words].
  void failExpression(String path, String words, {required int layer}) =>
      _property(path, layer)['expressionError'] = words;

  /// Answers [uid] as the uid of the root of [layer]'s tree, which is no uid unless it is a number.
  void rootUid(Object? uid, {required int layer}) {
    for (final Map<String, Object?> tree in _trees(layer)) {
      (tree['properties']! as Map<String, Object?>)['uid'] = uid;
    }
  }

  /// Holds no reply of [layer] any more: every read of it is refused, as the engine refuses a layer
  /// that is not there.
  void forget(int layer) => _replies.removeWhere(
    (String read, Map<String, Object?> reply) =>
        read.contains('"layer":$layer}') || read.contains('"layer":$layer,'),
  );

  /// Answers any reading of [layer]'s property tree deeper than [depth] with a reply of the wrong
  /// shape, which is refused as every reply is that is not what it said it was. The tree as read to
  /// that depth stands all the same.
  void refuseTreePast(int layer, int depth) {
    for (final MapEntry<String, Map<String, Object?>> reply
        in _replies.entries) {
      if (!reply.key.startsWith('${EngineTools.getLayer} ')) {
        continue;
      }
      final Map<String, Object?> arguments = jsonDecode(
        reply.key.substring(reply.key.indexOf(' ') + 1),
      ) as Map<String, Object?>;
      if (arguments['layer'] == layer && (arguments['depth']! as int) > depth) {
        reply.value['properties'] = 'no list for it';
      }
    }
  }

  /// Gives the property at [path] a keyframe at [time] seconds that holds [value].
  void addKey(String path, double time, Object? value) {
    final List<Object?> keys = _keys(path)
      ..add(<String, Object?>{
        'compTime': time,
        'in': 'Linear',
        'layerTime': time,
        'out': 'Linear',
        'time': time,
        'value': value,
      });
    keys.sort(
      (Object? a, Object? b) => ((a! as Map<String, Object?>)['time']! as num)
          .compareTo((b! as Map<String, Object?>)['time']! as num),
    );
    _keysChanged(path);
  }

  /// Moves the keyframe of the property at [path] from [from] to [to] seconds.
  void moveKey(String path, double from, double to) {
    for (final Object? key in _keys(path)) {
      final Map<String, Object?> moved = key! as Map<String, Object?>;
      if (moved['time'] == from) {
        moved['time'] = to;
        moved['compTime'] = to;
        moved['layerTime'] = to;
      }
    }
    _keysChanged(path);
  }

  /// Removes the keyframe of the property at [path] at [time] seconds.
  void removeKey(String path, double time) {
    _keys(path).removeWhere(
      (Object? key) => (key! as Map<String, Object?>)['time'] == time,
    );
    _keysChanged(path);
  }

  /// The times of the keyframes of the property at [path], in seconds, as the property says.
  List<double> keyTimes(String path) => <double>[
    for (final Object? key in _keys(path))
      ((key! as Map<String, Object?>)['time']! as num).toDouble(),
  ];

  List<Object?> _keys(String path) =>
      (_property(path, sceneLayer)['keys'] as List<Object?>?) ?? <Object?>[];

  void _keysChanged(String path) {
    final List<Object?> keys = _keys(path);
    final Map<String, Object?> property = _property(path, sceneLayer);
    property['keys'] = keys;
    property['animated'] = keys.isNotEmpty;
    for (final Map<String, Object?> node in _nodes(path, sceneLayer)) {
      node['keys'] = <Object?>[
        for (final Map<String, Object?> key
            in keys.cast<Map<String, Object?>>())
          <String, Object?>{
            'in': key['in'],
            'out': key['out'],
            'time': key['time'],
            'value': key['value'],
          },
      ];
    }
  }

  List<Object?> get _effects =>
      _nodes('effects', sceneLayer).single['children']! as List<Object?>;

  /// Adds an instance of the effect [effect] called [name], and answers its uid and its path.
  ({int uid, String path}) addEffect(String effect, String name) {
    // The engine gives every effect it adds a uid of its own, however many came and went.
    final int uid = ++_nextEffectUid;
    final String path = 'effects/#${_effects.length + 1}';
    _effects.add(<String, Object?>{
      'children': <Object?>[],
      'effect': effect,
      'enabled': true,
      'match': effect,
      'name': name,
      'path': path,
      'uid': uid,
    });
    return (uid: uid, path: path);
  }

  /// The uids of the layer's effects, from the top.
  List<int> get effectUids => <int>[
    for (final Object? effect in _effects)
      (effect! as Map<String, Object?>)['uid']! as int,
  ];

  /// Moves the effect [uid] to the place [index], counted from 1 at the top.
  void reorderEffect(int uid, int index) {
    final Object effect = _effects.firstWhere(
      (Object? e) => (e! as Map<String, Object?>)['uid'] == uid,
    )!;
    _effects
      ..remove(effect)
      ..insert((index - 1).clamp(0, _effects.length), effect);
    _renumberEffects();
  }

  /// Removes the effect [uid].
  void removeEffect(int uid) {
    final Map<String, Object?> removed = _effects
        .cast<Map<String, Object?>>()
        .firstWhere((Map<String, Object?> effect) => effect['uid'] == uid);
    _effects.remove(removed);
    for (final Map<String, Object?> node in _under(removed)) {
      _replies.remove(_propertyKey(node['path']! as String, sceneLayer));
    }
    _renumberEffects();
  }

  // The engine answers a property by its path, so what it answers moves with the effect.
  void _renumberEffects() {
    final Map<String, Map<String, Object?>> moved =
        <String, Map<String, Object?>>{};
    for (int at = 0; at < _effects.length; at++) {
      final Map<String, Object?> effect = _effects[at]! as Map<String, Object?>;
      final String old = effect['path']! as String;
      for (final Map<String, Object?> node in _under(effect)) {
        final String before = node['path']! as String;
        final String after = before.replaceFirst(old, 'effects/#${at + 1}');
        node['path'] = after;
        if (_replies.remove(_propertyKey(before, sceneLayer))
            case final Map<String, Object?> reply) {
          moved[_propertyKey(after, sceneLayer)] = reply;
        }
      }
    }
    _replies.addAll(moved);
  }
}
