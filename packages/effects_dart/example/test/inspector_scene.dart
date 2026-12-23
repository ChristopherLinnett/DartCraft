// An engine that stands in for the real one under the inspector: the document of one composition
// with two layers, as the engine answered the reads of a round for it, and what the engine makes of
// the calls an inspector sends.

import 'dart:convert';
import 'dart:math';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';

import '../../test/support/sent_params.dart';
import '../integration_test/recorded_refusals.dart';
import 'inspector_session.dart';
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

/// The frames of the scene's composition in a second, and how many it has.
const int _frameRate = 30;
const int _frames = 300;

/// An object as the engine writes it: a reply, a node of a property tree, a property, a keyframe.
typedef EngineJson = Map<String, Object?>;

/// The scene: the recorded session `test/fixtures/ed.inspector.*` holds the commands that made it,
/// the reads the engine was asked and what it answered, and the effects the engine offers.
///
/// What the engine makes of a call was learned from the engine itself, its command line at the pin:
/// what each call answers and is refused with, the name of its step, where a keyframe lands and
/// what a property with keyframes holds. The session holds the calls it was learned from, and
/// `inspector_scene_test.dart` holds the scene to them. Of what the engine keeps a value within, only
/// an opacity's range is here.
final class InspectorScene {
  /// The scene as the engine answered it, with its history as the session's purge leaves one: what
  /// the document was before the scene stood was never read.
  InspectorScene() {
    for (final SessionLine read in InspectorSession().reads) {
      if (read.tool == EngineTools.getState) {
        _editor = jsonDecode(read.text)! as EngineJson;
      } else if (read.command == EngineCommandIds.effectList) {
        _catalog = (jsonDecode(read.text)! as List<Object?>).cast<EngineJson>();
      } else {
        _document[_key(read.tool, read.arguments)] =
            jsonDecode(read.text)! as EngineJson;
      }
    }
    _document[_ids] = <String, Object?>{'last': _highestId()};
    _states = <String>[jsonEncode(_document)];
  }

  /// What an undo takes back: the engine's replies, by the read each answers, and the last id that
  /// was given out.
  final Map<String, EngineJson> _document = <String, EngineJson>{};

  /// What no undo takes back: the editor's own state, its playhead and selection among it.
  late final EngineJson _editor;

  /// The effects the engine offers, as its list holds them.
  late final List<EngineJson> _catalog;

  StandInHistory _history = StandInHistory(<String>['Original']);

  /// The document in each of the history's states.
  late List<String> _states;

  /// The key of the calls that fold into the step that was made last, or `null` when none does.
  Object? _folding;

  /// What each read of a round asked for, as its tool and its arguments, in order.
  final List<String> asked = <String>[];

  /// Spoils the reply to a read before it is answered, or refuses it as the engine would with a
  /// [StandInRefusal]: a fault of what is read, which changes nothing of the document.
  void Function(String tool, EngineJson arguments, EngineJson reply)? misread;

  static const String _ids = 'ids';

  static String _key(String tool, EngineJson arguments) =>
      '$tool ${jsonEncode(<String, Object?>{for (final String name in arguments.keys.toList()..sort()) name: arguments[name]})}';

  static String _propertyKey(int layer, String path) =>
      _key(EngineTools.getProperty, <String, Object?>{
        'comp': sceneComposition,
        'layer': ItemReference.id(layer).toJson(),
        'path': path,
      });

  // -- What is read ---------------------------------------------------------------------------

  /// What the engine answers a read with, as the JSON it writes: each property's value is what it
  /// gives where the playhead stands now.
  Object? read(String tool, EngineJson arguments) {
    asked.add('$tool ${jsonEncode(arguments)}');
    // Rounds that ask for each other would be answered for good, and no test would end.
    if (asked.length > mostReads) {
      throw StateError('the document has read $mostReads times');
    }
    final EngineJson reply = switch (tool) {
      EngineTools.history => _history.listing,
      EngineTools.getState => _editor,
      _ => _document[_key(tool, arguments)] ?? (throw _unread(tool, arguments)),
    };
    // The two reads that show what a property gives where the playhead stands work on a copy:
    // they lay values of the scene's own over the reply, and nothing of that may land on the
    // scene. What is answered, of every read, is one deep copy made in this one place once the
    // reply is complete: what a reader holds is never a part of the scene for it to change,
    // and a misread spoils its copy while the scene stands as it was.
    final EngineJson working = jsonDecode(jsonEncode(reply))! as EngineJson;
    switch (tool) {
      case EngineTools.getProperty:
        _readNow(working);
      case EngineTools.getLayer:
        working['time'] = _seconds;
        for (final EngineJson node in _under(
          working['properties']! as EngineJson,
        )) {
          if (_document[_propertyKey(working['id']! as int, '${node['path']}')]
              case final EngineJson property) {
            node['value'] = _valueAt(property, _seconds);
            node.remove('keys');
            if (_keysOf(property) case final List<EngineJson> keys
                when keys.isNotEmpty) {
              node['keys'] = <Object?>[
                for (final EngineJson key in keys)
                  <String, Object?>{
                    for (final String part in const <String>[
                      'in',
                      'out',
                      'time',
                      'value',
                    ])
                      part: key[part],
                  },
              ];
            }
          }
        }
    }
    final EngineJson answer = jsonDecode(jsonEncode(working))! as EngineJson;
    misread?.call(tool, arguments, answer);
    return answer;
  }

  StandInRefusal _unread(String tool, EngineJson arguments) {
    final int? layer = _layerNamed(arguments['layer']);
    final bool hasLayer = layer != null && _trees(layer).isNotEmpty;
    final String command = switch (tool) {
      EngineTools.getLayer => EngineCommandIds.layerTree,
      EngineTools.getProperty => EngineCommandIds.propGet,
      _ => throw StateError('the scene reads no $tool that could be unread'),
    };
    return StandInRefusal(
      'invalid parameters for `$command`: '
      '${hasLayer ? 'no property `${arguments['path']}`' : 'no layer ${jsonEncode(arguments['layer'])}'}',
    );
  }

  void _readNow(EngineJson property) {
    property['value'] = _valueAt(property, _seconds);
    property['animated'] = _keysOf(property).isNotEmpty;
    property['time'] = _seconds;
    for (final EngineJson key in _keysOf(property)) {
      key.addAll(_warned(property['layer']! as int, _timeOf(key)));
    }
  }

  /// What [property] gives at [seconds]: the value it has, or what its keyframes give, between two
  /// of them on the line from the one to the other unless the first holds, and beyond the last one
  /// of them what that one has.
  Object? _valueAt(EngineJson property, double seconds) {
    final List<EngineJson> keys = _keysOf(property);
    if (keys.isEmpty) return property['value'];
    final int after = keys.indexWhere(
      (EngineJson key) => _timeOf(key) > seconds,
    );
    if (after == 0) return keys.first['value'];
    if (after < 0) return keys.last['value'];
    final EngineJson from = keys[after - 1];
    if (from['out'] == 'Hold') return from['value'];
    final double part =
        (seconds - _timeOf(from)) / (_timeOf(keys[after]) - _timeOf(from));
    Object? between(Object? a, Object? b) => switch ((a, b)) {
      (final num a, final num b) => a + (b - a) * part,
      (final List<Object?> a, final List<Object?> b) => <Object?>[
        for (int at = 0; at < a.length; at++) between(a[at], b[at]),
      ],
      _ => a,
    };
    return between(from['value'], keys[after]['value']);
  }

  static List<EngineJson> _keysOf(EngineJson property) =>
      (property['keys']! as List<Object?>).cast<EngineJson>();

  static double _timeOf(EngineJson key) => (key['time']! as num).toDouble();

  Iterable<EngineJson> _under(EngineJson node) sync* {
    yield node;
    for (final Object? child
        in (node['children'] as List<Object?>?) ?? const <Object?>[]) {
      yield* _under(child! as EngineJson);
    }
  }

  /// The trees of [layer], one for each depth it was read at.
  List<EngineJson> _trees(int layer) => <EngineJson>[
    for (final MapEntry<String, EngineJson>(:String key, :EngineJson value)
        in _document.entries)
      if (key.startsWith('${EngineTools.getLayer} ') && value['id'] == layer)
        value,
  ];

  /// The layer [named] names, by its id alone as [ItemReference.id] writes it, which is how the
  /// inspector and the document's reads name every layer; `null` where it names no layer of the
  /// composition.
  int? _layerNamed(Object? named) => namedAmong(named, <int>[
    for (final Object? row in _composition['layers']! as List<Object?>)
      (row! as EngineJson)['id']! as int,
  ]);

  /// The layer [named] names, in a call the scene makes no refusal of a layer for: no test sends
  /// such a call naming a layer the scene does not hold.
  int _layerIn(Object? named) =>
      _layerNamed(named) ??
      (throw StateError('a call names no layer of the scene: $named'));

  EngineJson get _composition =>
      _document[_key(EngineTools.getComp, <String, Object?>{
        'comp': sceneComposition,
      })]!;

  int _highestId() {
    int highest = 0;
    for (final Object? row in _composition['layers']! as List<Object?>) {
      final int layer = (row! as EngineJson)['id']! as int;
      for (final EngineJson tree in _trees(layer)) {
        for (final EngineJson node in _under(
          tree['properties']! as EngineJson,
        )) {
          highest = max(highest, node['uid']! as int);
        }
      }
    }
    return highest;
  }

  // -- The editor's own state, which is no step of the history ---------------------------------

  EngineJson get _state => _editor['state']! as EngineJson;

  /// Selects [layers] in the active composition.
  void select(List<int> layers) => _state['selected_layers'] = layers;

  /// Leaves no composition active, as a project that was just made is.
  void deactivate() => _state['active_comp'] = null;

  /// Moves the playhead of the composition to the frame at [seconds], or the last one.
  void setPlayhead(double seconds) =>
      (_state['times']! as EngineJson)['$sceneComposition'] = _ticksOfFrame(
        min((seconds * _frameRate).round(), _frames - 1),
      );

  /// Where the playhead of the composition is, in seconds.
  double get _seconds => EngineTicks.toSeconds(
    ((_state['times']! as EngineJson)['$sceneComposition'] as int?) ?? 0,
  );

  // -- What is called --------------------------------------------------------------------------

  /// Sets the property at [path] of [layer] to [value], as another holder of the engine does.
  void set(String path, Object? value, {int layer = sceneLayer}) => command(
    EngineCommandIds.propSet,
    SentParams(<String, Object?>{
      PropSetKeys.path: path,
      PropSetKeys.value: value,
      PropSetKeys.layer: ItemReference.id(layer),
      EffectsEngine.compositionKey: sceneComposition,
    }),
  );

  /// Gives the property at [path] of [layer] a keyframe at [time] seconds that holds [value].
  void addKey(
    String path,
    double time,
    Object? value, {
    int layer = sceneLayer,
  }) => command(
    EngineCommandIds.propAddKey,
    SentParams(<String, Object?>{
      PropAddKeyKeys.path: path,
      PropAddKeyKeys.time: time,
      PropAddKeyKeys.value: value,
      PropAddKeyKeys.layer: ItemReference.id(layer),
      PropAddKeyKeys.comp: sceneComposition,
    }),
  );

  /// Adds the effect called [name] to the layer, after those it has, and answers its uid.
  int addEffect(String name) {
    final EngineJson added =
        command(
              EngineCommandIds.effectApply,
              SentParams(<String, Object?>{
                EffectApplyKeys.effect: name,
                EffectApplyKeys.layers: <Object?>[ItemReference.id(sceneLayer)],
                EffectsEngine.compositionKey: sceneComposition,
              }),
            )!
            as EngineJson;
    return (added['effects']! as List<Object?>).single! as int;
  }

  /// Moves the effect [uid] of the layer to the [place]th, counted from 1.
  void moveEffect(int uid, int place) => command(
    EngineCommandIds.effectReorder,
    SentParams(<String, Object?>{
      EffectReorderKeys.effect: ItemReference.id(uid),
      EffectReorderKeys.index: place,
      EffectReorderKeys.layer: ItemReference.id(sceneLayer),
      EffectsEngine.compositionKey: sceneComposition,
    }),
  );

  /// Ends the layer at [seconds].
  void endLayer(double seconds) => command(
    EngineCommandIds.layerTiming,
    SentParams(<String, Object?>{
      LayerTimingKeys.layers: <Object?>[ItemReference.id(sceneLayer)],
      LayerTimingKeys.out: seconds,
    }),
  );

  /// What the property at [path] of [layer] gives where the playhead is.
  Object? valueOf(String path, {int layer = sceneLayer}) =>
      _valueAt(_document[_propertyKey(layer, path)]!, _seconds);

  /// The times of the keyframes of the property at [path] of [layer], in seconds.
  List<double> keyTimes(String path, {int layer = sceneLayer}) =>
      _keysOf(_document[_propertyKey(layer, path)]!).map(_timeOf).toList();

  /// What the engine answers a call of [command] with, and the change the call makes. A command the
  /// scene does not know changes nothing and answers nothing.
  Object? command(String command, SentParams params) => switch (command) {
    EngineCommandIds.editUndo ||
    EngineCommandIds.editRedo => _travel(command, params),
    EngineCommandIds.propSet => _step(
      'Change Property',
      params[PropSetKeys.merge],
      () => _set(
        _propertyOf(
          command,
          comp: params.composition,
          layer: params[PropSetKeys.layer],
          path: params[PropSetKeys.path],
        ),
        params[PropSetKeys.value],
      ),
    ),
    EngineCommandIds.propAddKey => _step(
      'Add Keyframe',
      null,
      () => _addKey(
        _propertyOf(
          command,
          comp: params.composition,
          layer: params[PropAddKeyKeys.layer],
          path: params[PropAddKeyKeys.path],
        ),
        layer: params[PropAddKeyKeys.layer],
        time: params[PropAddKeyKeys.time],
        value: params[PropAddKeyKeys.value],
      ),
    ),
    EngineCommandIds.keysSet => _step(
      'Edit Keyframe',
      params[KeysSetKeys.merge],
      () => _moveKey(
        _propertyOf(
          command,
          comp: params.composition,
          layer: params[KeysSetKeys.layer],
          path: params[KeysSetKeys.path],
        ),
        layer: params[KeysSetKeys.layer],
        time: params[KeysSetKeys.time],
        newTime: params[KeysSetKeys.newTime],
      ),
    ),
    EngineCommandIds.engineBatch => _step(
      '${params[EngineBatchKeys.label]}',
      null,
      () => _batch(params[EngineBatchKeys.steps]! as List<Object?>),
    ),
    EngineCommandIds.effectList => _listed(
      '${params[EffectListKeys.filter] ?? ''}',
    ),
    EngineCommandIds.effectApply => _apply(params),
    EngineCommandIds.effectReorder => _step(
      'Reorder Effect',
      null,
      () => _reorder(params),
    ),
    EngineCommandIds.effectRemove => _step(
      'Remove Effect',
      null,
      () => _remove(params),
    ),
    EngineCommandIds.layerTiming => _step(
      'Layer Timing',
      params[LayerTimingKeys.merge],
      () => _trim(params),
    ),
    _ => null,
  };

  /// Makes [change], the one way anything here changes the document: it is a step of the history
  /// called [label] only once it has succeeded, and only when it changed something. It is part of
  /// the step before when that one's call carried the same [merge], the key its command folds its
  /// step by. A change that fails leaves the document whole.
  T _step<T>(String label, Object? merge, T Function() change) {
    final String before = jsonEncode(_document);
    // Which composition is active is no state of the history: a batch that opens one leaves it
    // the active one even once its step is undone, as the engine at the pin answers. A step
    // that fails leaves everything as it was, the editor's own state among it.
    final Object? activeBefore = _state['active_comp'];
    final T answer;
    try {
      answer = change();
    } on Object {
      _restore(before);
      _state['active_comp'] = activeBefore;
      rethrow;
    }
    final String after = jsonEncode(_document);
    if (after == before) return answer;
    if (merge != null && merge == _folding) {
      _states.last = after;
    } else {
      _states = <String>[..._states.take(_history.current + 1), after];
      _history.edit(label);
    }
    _folding = merge;
    return answer;
  }

  /// Takes a step back, or makes it again. The step it was last is closed: a call that would have
  /// been part of it is a step of its own.
  Object? _travel(String command, SentParams params) {
    final Object? answer = _history.command(command, params);
    _restore(_states[_history.current]);
    _folding = null;
    return answer;
  }

  void _restore(String document) => _document
    ..clear()
    ..addAll((jsonDecode(document)! as EngineJson).cast<String, EngineJson>());

  /// Leaves the history at its one first state, as `edit.purgeUndo` does.
  void purgeHistory() {
    _history = StandInHistory(<String>['Original']);
    _states = <String>[jsonEncode(_document)];
    _folding = null;
  }

  /// The names of the steps that were made and not taken back.
  List<String> get steps => <String>[
    for (final Object? state in _history.listing['states']! as List<Object?>)
      if (state case {'index': final int index, 'label': final String label}
          when index > 0 && index <= _history.current)
        label,
  ];

  /// The refusal of [command], for what is wrong with its parameters ([parameterWords]), as the
  /// SDKs refuse it in those words ([recordedRefusal]).
  static CraftException refusal(String command, String why) =>
      recordedRefusal(command, parameterWords(command, why));

  /// The engine's own words for a refusal of [command]'s parameters, for what is wrong with them.
  static String parameterWords(String command, String why) =>
      'invalid parameters for `$command`: $why';

  /// The property a call of [command] names, by the composition [comp], the [layer] and the
  /// [path] it was sent.
  EngineJson _propertyOf(
    String command, {
    required Object? comp,
    required Object? layer,
    required Object? path,
  }) {
    _inTheComposition(comp);
    final int? id = _layerNamed(layer);
    if (id == null || _trees(id).isEmpty) {
      throw refusal(command, 'no layer ${jsonEncode(layer)}');
    }
    return _document[_propertyKey(id, '$path')] ??
        (throw refusal(command, 'no property `$path`'));
  }

  /// Fails the test of a call that names a composition other than the scene's by [comp].
  static void _inTheComposition(Object? comp) {
    if (comp != sceneComposition) {
      throw StateError('a call names another composition: $comp');
    }
  }

  Object? _set(EngineJson property, Object? value) {
    final Object? held = _held(property, value);
    final List<EngineJson> keys = _keysOf(property);
    if (keys.isEmpty) {
      property['value'] = held;
    } else {
      _putKey(keys, _ticks(_seconds), held);
    }
    return held;
  }

  /// What [property] holds once it is given [value], which the engine refuses when the property's
  /// type has no such value.
  Object? _held(EngineJson property, Object? value) {
    final int? parts = switch (property['type']) {
      'vec2' => 2,
      'vec3' => 3,
      'color' => 4,
      _ => null,
    };
    switch ((property['type'], value)) {
      case ('scalar', final num number):
        return property['match'] == 'opacity'
            ? number.clamp(0, 100).toDouble()
            : number.toDouble();
      case (_, final List<Object?> list)
          when parts != null && list.every((Object? part) => part is num):
        // A list that is too short is filled up, and what is too much of one is left.
        return <double>[
          for (int at = 0; at < parts; at++)
            at < list.length ? (list[at]! as num).toDouble() : 0,
        ];
      case ('scalar', _):
      case _ when parts != null:
        // The engine names the value as it was sent, which is as the bridge writes it, a whole
        // number whole.
        throw refusal(
          EngineCommandIds.propSet,
          'can\'t use ${utf8.decode(encodeJson(value))} for a '
          '${property['type']} property',
        );
      default:
        return value;
    }
  }

  static int _ticks(double seconds) =>
      (seconds * EngineTicks.perSecond).round();

  static int _ticksOfFrame(int frame) =>
      frame * (EngineTicks.perSecond ~/ _frameRate);

  /// The ticks of the frame nearest to [seconds], which is where the engine puts a keyframe.
  static int _frameAt(Object? seconds) =>
      _ticksOfFrame(((seconds! as num) * _frameRate).round());

  static void _timeKey(EngineJson key, int ticks) {
    // The layer starts where the composition does, so its time is the composition's.
    for (final String clock in const <String>[
      'time',
      'compTime',
      'layerTime',
    ]) {
      key[clock] = EngineTicks.toSeconds(ticks);
    }
  }

  static void _putKey(List<EngineJson> keys, int ticks, Object? value) {
    final EngineJson? there = keys
        .where((EngineJson key) => _ticks(_timeOf(key)) == ticks)
        .firstOrNull;
    if (there != null) {
      there['value'] = value;
      return;
    }
    final EngineJson key = <String, Object?>{
      'in': 'Linear',
      'out': 'Linear',
      'value': value,
    };
    _timeKey(key, ticks);
    keys
      ..add(key)
      ..sort((EngineJson a, EngineJson b) => _timeOf(a).compareTo(_timeOf(b)));
  }

  EngineJson _addKey(
    EngineJson property, {
    required Object? layer,
    required Object? time,
    required Object? value,
  }) {
    final int ticks = _frameAt(time);
    final double seconds = EngineTicks.toSeconds(ticks);
    final List<EngineJson> keys = _keysOf(property);
    _putKey(
      keys,
      ticks,
      value == null ? _valueAt(property, seconds) : _held(property, value),
    );
    return <String, Object?>{
      'compTime': seconds,
      'count': keys.length,
      'layerTime': seconds,
      'time': seconds,
      ..._warned(_layerIn(layer), seconds),
    };
  }

  /// What the engine warns of when a keyframe at [time] is where [layer] is not.
  EngineJson _warned(int layer, double time) {
    final EngineJson tree = _trees(layer).first;
    final num start = tree['in']! as num;
    final num end = tree['out']! as num;
    String words(num seconds) =>
        seconds == seconds.round() ? '${seconds.round()}' : '$seconds';
    return time >= start && time <= end
        ? const <String, Object?>{}
        : <String, Object?>{
            'warning':
                'Keyframe at comp time ${words(time)} s is outside the '
                'layer\'s active range [${words(start)} s, ${words(end)} s).',
          };
  }

  /// The keyframe of [keys] nearest to [time], which is the one the engine takes.
  static int _nearest(List<EngineJson> keys, Object? time) {
    int nearest = 0;
    for (int at = 1; at < keys.length; at++) {
      if ((_timeOf(keys[at]) - (time! as num)).abs() <
          (_timeOf(keys[nearest]) - (time as num)).abs()) {
        nearest = at;
      }
    }
    return nearest;
  }

  EngineJson _moveKey(
    EngineJson property, {
    required Object? layer,
    required Object? time,
    required Object? newTime,
  }) {
    final List<EngineJson> keys = _keysOf(property);
    if (keys.isEmpty) {
      throw refusal(EngineCommandIds.keysSet, 'the property has no keyframes');
    }
    final int at = _nearest(keys, time);
    int ticks = _frameAt(newTime);
    // It stops one tick short of its neighbours, and never changes places with one.
    if (at + 1 < keys.length) {
      ticks = min(ticks, _ticks(_timeOf(keys[at + 1])) - 1);
    }
    if (at > 0) ticks = max(ticks, _ticks(_timeOf(keys[at - 1])) + 1);
    _timeKey(keys[at], ticks);
    final double seconds = EngineTicks.toSeconds(ticks);
    return <String, Object?>{
      'compTime': seconds,
      'layerTime': seconds,
      'time': seconds,
      ..._warned(_layerIn(layer), seconds),
    };
  }

  /// Runs the steps of a batch, each as the engine runs it: a step that is refused undoes them all.
  EngineJson _batch(List<Object?> steps) {
    final List<Object?> results = <Object?>[];
    EngineJson? selected;
    EngineJson? of;
    for (final Object? step in steps) {
      if (step case {
        'command': final String command,
        'params': final EngineJson sent,
      }) {
        final SentParams params = SentParams(sent);
        switch (command) {
          case EngineCommandIds.compOpen:
            _inTheComposition(params[CompOpenKeys.comp]);
            // The engine answers getState with the opened composition as the active one, and
            // stays so after the step's undo: the opening holds through, and it is the one
            // wrapper of the step that puts this state straight — a refused batch gives it
            // back with everything else.
            _state['active_comp'] = sceneComposition;
            results.add(<String, Object?>{'comp': sceneComposition});
          case EngineCommandIds.keysSelect:
            // The model types the keyframes a selection names as JSON, so the fields of the one
            // named here are read as the engine's description of the key spells them.
            final EngineJson named =
                (params[KeysSelectKeys.keys]! as List<Object?>).single!
                    as EngineJson;
            of = _propertyOf(
              command,
              comp: sceneComposition,
              layer: named['layer'],
              path: named['path'],
            );
            final List<EngineJson> keys = _keysOf(of);
            if (keys.isEmpty) {
              throw recordedRefusal(
                EngineCommandIds.engineBatch,
                'step ${results.length + 1} ($command): '
                '${parameterWords(command, '`${of['name']}` has no keyframes')}; '
                'the batch was rolled back (nothing changed)',
              );
            }
            selected = keys[_nearest(keys, named['time'])];
            final EngineJson warned = _warned(
              _layerIn(named['layer']),
              _timeOf(selected),
            );
            results.add(<String, Object?>{
              'count': 1,
              'keys': <Object?>[
                <String, Object?>{
                  'compTime': selected['compTime'],
                  'layer': _layerIn(named['layer']),
                  'layerTime': selected['layerTime'],
                  'prop': of['uid'],
                  'time': selected['time'],
                  ...warned,
                },
              ],
              ...warned,
            });
          case EngineCommandIds.keysDelete:
            if (of == null || selected == null) {
              throw StateError('no keyframe is selected to be deleted');
            }
            // What is left of the last keyframe is the value it had.
            of['value'] = _valueAt(of, _seconds);
            _keysOf(of).remove(selected);
            results.add(1);
          default:
            throw StateError('the scene runs no $command in a batch');
        }
      }
    }
    return <String, Object?>{'results': results, 'steps': steps.length};
  }

  List<EngineJson> _listed(String filter) => <EngineJson>[
    for (final EngineJson effect in _catalog)
      if (<Object?>[effect['name'], effect['id'], effect['category']].any(
        (Object? text) => '$text'.toLowerCase().contains(filter.toLowerCase()),
      ))
        effect,
  ];

  int _nextId() {
    final EngineJson ids = _document[_ids]!;
    return ids['last'] = (ids['last']! as int) + 1;
  }

  /// The effects of [layer], as each of its trees lists them.
  Iterable<List<Object?>> _effects(int layer) => _trees(layer).map(
    (EngineJson tree) =>
        _under(tree['properties']! as EngineJson).firstWhere(
              (EngineJson node) => node['path'] == 'effects',
            )['children']!
            as List<Object?>,
  );

  Object? _apply(SentParams params) {
    _inTheComposition(params.composition);
    final Object? named = params[EffectApplyKeys.effect];
    final EngineJson? effect = _catalog
        .where((EngineJson e) => e['id'] == named || e['name'] == named)
        .firstOrNull;
    if (effect == null) {
      throw refusal(EngineCommandIds.effectApply, 'unknown effect `$named`');
    }
    return _step('Apply ${effect['name']}', null, () {
      final int layer = _layerIn(
        (params[EffectApplyKeys.layers]! as List<Object?>).single,
      );
      final int place = _effects(layer).first.length + 1;
      final String path = 'effects/#$place';
      final int uid = _nextId();
      final List<EngineJson> children = <EngineJson>[
        for (final Object? param in effect['params']! as List<Object?>)
          if (param case {
            'id': final String id,
            'name': final String name,
            'type': final String type,
            'default': final Object? value,
          })
            <String, Object?>{
              'match': id,
              'name': name,
              if (param case {'options': final Object? options})
                'options': options,
              'path': '$path/$id',
              'type': type,
              'uid': _nextId(),
              'value': value,
            },
      ];
      for (final EngineJson child in children) {
        _document[_propertyKey(layer, '${child['path']}')] = <String, Object?>{
          'animated': false,
          'expression': null,
          'keys': <Object?>[],
          'layer': layer,
          'match': child['match'],
          'name': child['name'],
          'time': 0.0,
          'type': child['type'],
          'uid': child['uid'],
          'value': child['value'],
        };
      }
      for (final List<Object?> effects in _effects(layer)) {
        effects.add(<String, Object?>{
          'children': jsonDecode(jsonEncode(children)),
          'effect': effect['id'],
          'enabled': true,
          'match': effect['id'],
          'name': effect['name'],
          'path': path,
          'uid': uid,
        });
      }
      return <String, Object?>{
        'effect': effect['id'],
        'effects': <Object?>[uid],
        'paths': <Object?>[path],
      };
    });
  }

  /// The uids of [layer]'s effects, from the top.
  List<int> effectUids({int layer = sceneLayer}) => <int>[
    for (final Object? effect in _effects(layer).first)
      (effect! as EngineJson)['uid']! as int,
  ];

  /// The uid of the effect a call of [command] names by [effect], an effect of [layer] in the
  /// composition [comp], by its uid alone as [ItemReference.id] writes it, which is how the
  /// inspector names every effect: one that names no effect of the layer is refused.
  int _effectOf(
    String command, {
    required Object? comp,
    required Object? layer,
    required Object? effect,
  }) {
    _inTheComposition(comp);
    return namedAmong(effect, effectUids(layer: _layerIn(layer))) ??
        (throw refusal(command, 'no such effect ${jsonEncode(effect)}'));
  }

  Object? _reorder(SentParams params) {
    final int uid = _effectOf(
      EngineCommandIds.effectReorder,
      comp: params.composition,
      layer: params[EffectReorderKeys.layer],
      effect: params[EffectReorderKeys.effect],
    );
    final int layer = _layerIn(params[EffectReorderKeys.layer]);
    final int place = (params[EffectReorderKeys.index]! as num).toInt();
    _arrange(layer, (List<Object?> effects) {
      final int from = effects.indexWhere(
        (Object? effect) => (effect! as EngineJson)['uid'] == uid,
      );
      final Object? moved = effects.removeAt(from);
      effects.insert((place - 1).clamp(0, effects.length), moved);
    });
    return null;
  }

  Object? _remove(SentParams params) {
    final int uid = _effectOf(
      EngineCommandIds.effectRemove,
      comp: params.composition,
      layer: params[EffectRemoveKeys.layer],
      effect: params[EffectRemoveKeys.effect],
    );
    _arrange(
      _layerIn(params[EffectRemoveKeys.layer]),
      (List<Object?> effects) => effects.removeWhere(
        (Object? effect) => (effect! as EngineJson)['uid'] == uid,
      ),
    );
    return 1;
  }

  /// Arranges the effects of [layer] by [arrange]. A property's path tells the place of its effect,
  /// so the paths change with the places, and what the engine answers to each with them.
  void _arrange(int layer, void Function(List<Object?> effects) arrange) {
    final List<int> before = effectUids(layer: layer);
    _effects(layer).forEach(arrange);
    final List<int> after = effectUids(layer: layer);
    // The path now of what was at [path], or `null` for what went with its effect.
    String? placed(String path) {
      final Match? effect = RegExp(r'^effects/#(\d+)(?=/|$)').firstMatch(path);
      if (effect == null) return path;
      final int to = after.indexOf(before[int.parse(effect[1]!) - 1]) + 1;
      return to == 0 ? null : path.replaceRange(0, effect.end, 'effects/#$to');
    }

    for (final EngineJson tree in _trees(layer)) {
      for (final EngineJson node in _under(tree['properties']! as EngineJson)) {
        node['path'] = placed('${node['path']}');
      }
    }
    final Map<String, EngineJson> arranged = <String, EngineJson>{};
    for (final MapEntry<String, EngineJson>(:String key, :EngineJson value)
        in _document.entries) {
      if (!key.startsWith('${EngineTools.getProperty} ')) {
        arranged[key] = value;
        continue;
      }
      final EngineJson named =
          jsonDecode(key.substring(EngineTools.getProperty.length))!
              as EngineJson;
      final int held = _layerIn(named['layer']);
      final String? path = held == layer
          ? placed('${named['path']}')
          : '${named['path']}';
      if (path != null) {
        arranged[_propertyKey(held, path)] = value;
      }
    }
    _document
      ..clear()
      ..addAll(arranged);
  }

  Object? _trim(SentParams params) {
    for (final Object? named
        in params[LayerTimingKeys.layers]! as List<Object?>) {
      final int layer = _layerIn(named);
      for (final EngineJson timed in <EngineJson>[
        ..._trees(layer),
        for (final Object? row in _composition['layers']! as List<Object?>)
          if ((row! as EngineJson)['id'] == layer) row as EngineJson,
      ]) {
        // A layer's tree and its row answer its ends as `in` and `out`.
        if (params[LayerTimingKeys.in_] case final num seconds) {
          timed['in'] = seconds.toDouble();
        }
        if (params[LayerTimingKeys.out] case final num seconds) {
          timed['out'] = seconds.toDouble();
        }
      }
    }
    return null;
  }
}
