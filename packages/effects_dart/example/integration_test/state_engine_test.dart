// The state layer against a real engine, on a device: every slice of a document that started its
// engine through the plugin equals what the engine answers when it is asked another way, after an
// edit, an undo, a redo, a save and a reopen; every field a read of the state layer reads is in the
// replies of the engine at the pin, as the recordings the gate's stand-ins answer with hold it;
// the bridge's own reads change nothing; and the engine refuses, changing nothing, a jump and a
// cancel's undo that name a state its history has moved on from. Nothing in this file asks which
// platform it runs on, so it is, with `engine_test.dart` and `state_jobs_test.dart`, the test of
// every platform the package starts an engine on.
//
// What the comparison can and cannot tell. The engine's MCP tools are its commands under another
// name (`get_state` is `editor.state`, `get_project` is `project.summary`, `get_comp` is
// `comp.info`, `history` is `edit.history.list`), and the bridge's `props` and `get` call the tools
// `get_layer` and `get_property` themselves, so no second source of the truth exists to ask. What
// is independent here is everything of the document's own:
//
// - its parse: every value the slices are held to is read from the engine's JSON by the code of
//   this file, field by field, and no parser of the library makes one;
// - its choice of what to read: each answer is asked with the composition, the layer and the time
//   the slice should show, a tree at its own composition's playhead whichever is active;
// - its rounds: the answers come straight from the core's engine, past the document's door, so
//   asking makes no round, and no test here asks the document to refresh. What a slice shows after
//   a call is what the round that call was followed by read, or the slice is found stale and the
//   test fails.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show Size;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/core_transport.dart';
import 'package:effects_dart/src/engine_methods.dart';
import 'package:effects_dart/src/engine_platforms.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/reply_value.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'engine_questions.dart';
import 'generated/recorded_reads.dart';
import 'reply_shapes.dart';
import 'support.dart';

/// The ticks the engine counts three seconds in: written here as a number, and not read from the
/// library, so that the library's own constant is held to the engine's.
const int ticksInThreeSeconds = 762048000000;

Map<String, Object?> asMap(Object? json) => json! as Map<String, Object?>;

List<Object?> asList(Object? json) => json! as List<Object?>;

double asDouble(Object? json) => (json! as num).toDouble();

int asInt(Object? json) => (json! as num).toInt();

List<int> asInts(Object? json) => <int>[
  for (final Object? item in asList(json)) asInt(item),
];

const String opacity = 'transform/opacity';
const String rotation = 'transform/rotation';
const String scale = 'transform/scale';

/// The depth the tree of the scene's edited layer is read at, which reaches inside its mask and
/// its effect.
const int deepTree = 3;

/// The depth of the tree of the layer of the other composition.
const int shallowTree = 2;

/// A property tree the test holds a slice of.
typedef HeldTree = ({int comp, int layer, int depth});

/// A property the test holds a slice of.
typedef HeldProperty = ({int comp, int layer, String path});

/// The ids of what the recorded scene made, read back from the engine by name.
final class Scene {
  const Scene({
    required this.alpha,
    required this.beta,
    required this.front,
    required this.betaFill,
  });

  /// The composition that is active.
  final int alpha;

  /// The other composition, nested in [alpha] at another time, so with a playhead of its own.
  final int beta;

  /// The layer of [alpha] that holds a parent, a matte, a mask, an effect and expressions.
  final int front;

  /// The layer of [beta].
  final int betaFill;

  List<int> get compositions => <int>[alpha, beta];

  List<HeldTree> get trees => <HeldTree>[
    (comp: alpha, layer: front, depth: deepTree),
    (comp: beta, layer: betaFill, depth: shallowTree),
  ];

  List<HeldProperty> get properties => <HeldProperty>[
    (comp: alpha, layer: front, path: opacity),
    (comp: alpha, layer: front, path: rotation),
    (comp: alpha, layer: front, path: scale),
    (comp: beta, layer: betaFill, path: opacity),
  ];

  /// What the engine's project and compositions call the scene's parts, by their names.
  static Future<Scene> read(CraftEngine core) async {
    final List<Object?> items = asList(
      asMap(await command(core, EngineCommandIds.projectSummary))['items'],
    );
    int item(String name) => asInt(
      asMap(items.singleWhere((Object? i) => asMap(i)['name'] == name))['id'],
    );
    Future<int> layer(int comp, String name) async {
      final List<Object?> layers = asList(
        asMap(
          await command(core, EngineCommandIds.compInfo, <String, Object?>{
            'comp': comp,
          }),
        )['layers'],
      );
      return asInt(
        asMap(
          layers.singleWhere((Object? l) => asMap(l)['name'] == name),
        )['id'],
      );
    }

    final int alpha = item('Alpha');
    final int beta = item('Beta');
    return Scene(
      alpha: alpha,
      beta: beta,
      front: await layer(alpha, 'Front'),
      betaFill: await layer(beta, 'Beta fill'),
    );
  }
}

/// The reply of the command [id], asked of the core's engine: past the document's door, so that
/// asking is followed by no round.
Future<Object?> command(
  CraftEngine core,
  String id, [
  Map<String, Object?> params = const <String, Object?>{},
]) => answered(
  core.request(EngineMethods.exec, RunStep(id, params: params).toJson()),
  'command $id, asked of the engine',
);

/// The engine's history as the test reads its listing, [reply], an answer of
/// `edit.history.list`: the id of each state in its order, the one the document is in, and the one
/// that was made from, `null` for the first.
({List<String> ids, String current, String? previous}) historyOf(
  Object? reply,
) {
  final Map<String, Object?> listing = asMap(reply);
  final List<Object?> states = asList(listing['states']);
  final List<String> ids = <String>[
    for (final Object? state in states) asMap(state)['id']! as String,
  ];
  final Map<String, Object?> current = asMap(states[asInt(listing['current'])]);
  final Object? parent = current['parent'];
  return (
    ids: ids,
    current: current['id']! as String,
    previous: parent == null ? null : ids[asInt(parent)],
  );
}

/// The engine's transport, which hands on everything as it is but the first undo it is sent:
/// before that it makes [_another] past the document, as another holder of the engine whose call
/// lands between a read of the history and the undo does.
final class _MovesBeforeUndo implements EngineTransport {
  _MovesBeforeUndo(this._core, this._another) : _engine = CoreTransport(_core);

  final CraftEngine _core;
  final CoreTransport _engine;
  final RunStep _another;
  bool _moved = false;

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    if (!_moved &&
        method == EngineMethods.exec &&
        params['command'] == EngineCommandIds.editUndo) {
      _moved = true;
      await command(_core, _another.command, _another.params);
    }
    return _engine.request(method, params);
  }

  @override
  Future<String?> mcp(String line) => _engine.mcp(line);

  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) => _engine.mcpJson(message, thenParse: thenParse);

  @override
  Future<EngineJob> startJob(String method, Map<String, Object?> params) =>
      _engine.startJob(method, params);

  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      _engine.frame(params, layout);

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      _engine.frameImage(params);

  @override
  Future<Recovery> recovery() => _engine.recovery();

  @override
  Future<void> shutDown() => _engine.shutDown();
}

/// What the engine answers about the document, each in a call of its own, none of them the
/// document's round.
final class EngineAnswers {
  const EngineAnswers({
    required this.state,
    required this.history,
    required this.project,
    required this.jobs,
    required this.comps,
    required this.trees,
    required this.properties,
  });

  final Map<String, Object?> state;
  final Map<String, Object?> history;
  final Map<String, Object?> project;
  final Map<String, Object?> jobs;
  final Map<int, Map<String, Object?>> comps;
  final Map<HeldTree, Map<String, Object?>> trees;
  final Map<HeldProperty, Map<String, Object?>> properties;

  static Future<EngineAnswers> ask(CraftEngine core, Scene scene) async {
    final Map<String, Object?> state = asMap(
      await command(core, EngineCommandIds.editorState),
    );
    // Each tree at its own composition's playhead, as the engine's own times say it, whichever
    // composition is active: what the slice must show.
    final Map<String, Object?> times = asMap(state['times']);
    double playheadOf(int comp) =>
        asInt(times['$comp'] ?? 0) * 3 / ticksInThreeSeconds;
    return EngineAnswers(
      state: state,
      history: asMap(await command(core, EngineCommandIds.editHistoryList)),
      project: asMap(await command(core, EngineCommandIds.projectSummary)),
      jobs: asMap(await command(core, EngineCommandIds.jobsList)),
      comps: <int, Map<String, Object?>>{
        for (final int comp in scene.compositions)
          comp: asMap(
            await command(core, EngineCommandIds.compInfo, <String, Object?>{
              'comp': comp,
            }),
          ),
      },
      trees: <HeldTree, Map<String, Object?>>{
        for (final HeldTree tree in scene.trees)
          tree: asMap(
            await answered(
              core.request(EngineMethods.props, <String, Object?>{
                'comp': tree.comp,
                'layer': tree.layer,
                'depth': tree.depth,
                'time': playheadOf(tree.comp),
              }),
              'the layer tree',
            ),
          ),
      },
      properties: <HeldProperty, Map<String, Object?>>{
        for (final HeldProperty property in scene.properties)
          property: asMap(
            await answered(
              core.request(EngineMethods.get, <String, Object?>{
                'comp': property.comp,
                'layer': property.layer,
                'path': property.path,
              }),
              'the property read',
            ),
          ),
      },
    );
  }
}

/// Every slice the test holds a listener to, which a round reads.
final class Slices {
  Slices(this.document, this.scene) {
    for (final int comp in scene.compositions) {
      final CompositionSlices slices = document.composition(comp);
      _holdId('settings of $comp', settings[comp] = slices.settings);
      _holdId('layers of $comp', layers[comp] = slices.layers);
      _holdId('work area of $comp', workAreas[comp] = slices.workArea);
    }
    _holdId(
      'row of ${scene.front}',
      row = document.composition(scene.alpha).layer(scene.front).row,
    );
    for (final HeldTree tree in scene.trees) {
      _holdId(
        'tree of ${tree.layer}',
        trees[tree] = document
            .composition(tree.comp)
            .layer(tree.layer)
            .properties(depth: tree.depth),
      );
    }
    for (final HeldProperty property in scene.properties) {
      _holdId(
        '${property.path} of ${property.layer}',
        properties[property] = document
            .composition(property.comp)
            .layer(property.layer)
            .property(property.path),
      );
    }
    <String, DocumentSlice<Object>>{
      'project': document.project,
      'compositions': document.compositions,
      'active composition': document.activeComposition,
      'selection': document.selection,
      'playhead': document.playhead,
      'history': document.history,
      'jobs': document.jobs,
    }.forEach(_hold);
  }

  final EffectsDocument document;
  final Scene scene;
  final Map<int, DocumentSlice<CompositionState>> settings =
      <int, DocumentSlice<CompositionState>>{};
  final Map<int, DocumentSlice<CompositionLayers>> layers =
      <int, DocumentSlice<CompositionLayers>>{};
  final Map<int, DocumentSlice<WorkArea>> workAreas =
      <int, DocumentSlice<WorkArea>>{};
  late final DocumentSlice<LayerState> row;
  final Map<HeldTree, DocumentSlice<LayerPropertiesState>> trees =
      <HeldTree, DocumentSlice<LayerPropertiesState>>{};
  final Map<HeldProperty, DocumentSlice<PropertyState>> properties =
      <HeldProperty, DocumentSlice<PropertyState>>{};

  /// Every slice by a name a failure can give, the ones that hold an id and the document's own.
  final Map<String, DocumentSlice<Object>> all =
      <String, DocumentSlice<Object>>{};

  /// The names of the slices that hold an id, which a round that finds another document closes.
  final Set<String> holdingAnId = <String>{};

  void _hold(String name, DocumentSlice<Object> slice) {
    slice.addListener(() {});
    all[name] = slice;
  }

  void _holdId(String name, DocumentSlice<Object> slice) {
    _hold(name, slice);
    holdingAnId.add(name);
  }
}

/// Fails unless each slice holds what [answers] say, field by field, naming [moment] and the slice.
void expectEverySliceEquals(
  Slices slices,
  EngineAnswers answers,
  String moment,
) {
  final EffectsDocument document = slices.document;
  final Scene scene = slices.scene;
  void expectThat(Object? actual, Object? expected, String what) =>
      expect(actual, expected, reason: '$moment: $what');

  slices.all.forEach((String name, DocumentSlice<Object> slice) {
    expect(slice.error.value, isNull, reason: '$moment: $name failed');
    expect(slice.isClosed, isFalse, reason: '$moment: $name is closed');
    expect(slice.value, isNotNull, reason: '$moment: $name has no value');
  });
  expect(document.error.value, isNull, reason: moment);

  // The project.
  final ProjectState project = document.project.value!;
  final List<Object?> items = asList(answers.project['items']);
  expectThat(project.path, answers.project['path'], 'project.path');
  expectThat(project.dirty, answers.project['dirty'], 'project.dirty');
  expectThat(project.bitDepth, answers.project['bitDepth'], 'project.bitDepth');
  expectThat(project.items, hasLength(items.length), 'project.items');
  for (int index = 0; index < items.length; index++) {
    final Map<String, Object?> item = asMap(items[index]);
    final ProjectItem held = project.items[index];
    final String where = 'project.items[$index] (${item['name']})';
    expectThat(held.id, item['id'], '$where id');
    expectThat(held.name, item['name'], '$where name');
    expectThat(held.type, item['type'], '$where type');
    expectThat(held.label, item['label'], '$where label');
    expectThat(held.missing, item['missing'], '$where missing');
    expectThat(held.parent, item['parent'], '$where parent');
    expectThat(
      held.size,
      item['size'] == null
          ? null
          : ItemSize(asInts(item['size'])[0], asInts(item['size'])[1]),
      '$where size',
    );
    expectThat(
      held.duration,
      item.containsKey('duration') ? asDouble(item['duration']) : null,
      '$where duration',
    );
    expectThat(
      held.frameRate,
      item.containsKey('frameRate') ? asDouble(item['frameRate']) : null,
      '$where frameRate',
    );
    expectThat(
      held.layerCount,
      item.containsKey('layers') ? asInt(item['layers']) : null,
      '$where layers',
    );
  }

  // The compositions, which the engine lists among the items.
  expectThat(document.compositions.value!.compositions, <CompositionSummary>[
    for (final Object? item in items)
      if (asMap(item)['type'] == 'Composition')
        CompositionSummary(
          id: asInt(asMap(item)['id']),
          name: asMap(item)['name']! as String,
          size: ItemSize(
            asInts(asMap(item)['size'])[0],
            asInts(asMap(item)['size'])[1],
          ),
          duration: asDouble(asMap(item)['duration']),
          frameRate: asDouble(asMap(item)['frameRate']),
          layerCount: asInt(asMap(item)['layers']),
        ),
  ], 'compositions');

  // The editor's state: the active composition, the selection and the playhead.
  final Map<String, Object?> state = answers.state;
  final ActiveCompositionState active = document.activeComposition.value!;
  expectThat(active.active, state['active_comp'], 'active composition');
  expectThat(active.open, asInts(state['open_comps']), 'open compositions');
  expectThat(
    active.recent,
    asInts(state['recent_comps']),
    'recent compositions',
  );

  CompositionSelection selectionOf(
    Map<String, Object?> from,
    String layers,
    String props,
    String keys,
    String vertices,
  ) => CompositionSelection(
    layers: asInts(from[layers]),
    properties: <PropertyReference>[
      for (final Object? pair in asList(from[props]))
        PropertyReference(layer: asInts(pair)[0], uid: asInts(pair)[1]),
    ],
    keys: <KeyReference>[
      for (final Object? key in asList(from[keys]))
        KeyReference(
          layer: asInt(asMap(key)['layer']),
          property: asInt(asMap(key)['prop']),
          ticks: asInt(asMap(key)['time']),
        ),
    ],
    vertices: <VertexReference>[
      for (final Object? vertex in asList(from[vertices]))
        VertexReference(
          layer: asInt(asMap(vertex)['layer']),
          mask: asInt(asMap(vertex)['mask']),
          index: asInt(asMap(vertex)['index']),
        ),
    ],
  );

  final SelectionState selection = document.selection.value!;
  expectThat(
    selection.active,
    selectionOf(
      state,
      'selected_layers',
      'selected_props',
      'selected_keys',
      'selected_vertices',
    ),
    'selection of the active composition',
  );
  expectThat(selection.others, <int, CompositionSelection>{
    for (final MapEntry<String, Object?> other in asMap(
      state['comp_selections'],
    ).entries)
      int.parse(other.key): selectionOf(
        asMap(other.value),
        'layers',
        'props',
        'keys',
        'vertices',
      ),
  }, 'selection of the other compositions');
  expectThat(
    selection.projectItems,
    asInts(state['project_selection']),
    'project selection',
  );

  final PlayheadState playhead = document.playhead.value!;
  expectThat(
    playhead.composition,
    state['active_comp'],
    'playhead composition',
  );
  expectThat(playhead.times, <int, int>{
    for (final MapEntry<String, Object?> time in asMap(state['times']).entries)
      int.parse(time.key): asInt(time.value),
  }, 'playhead times');
  // The tick: the playhead of 3 seconds is the engine's count of 762,048,000,000, written here and
  // not read from the library, and the same moment as the project's seconds.
  expectThat(
    playhead.times[scene.alpha],
    ticksInThreeSeconds,
    'the tick: ticks of 3 s',
  );
  expectThat(
    (asDouble(answers.project['time']) * ticksInThreeSeconds / 3).round(),
    ticksInThreeSeconds,
    'the tick: the project\'s seconds are the same moment',
  );
  expectThat(
    playhead.secondsOf(scene.alpha),
    asDouble(answers.project['time']),
    'playhead seconds',
  );

  // The history.
  final HistoryState history = document.history.value!;
  final List<Object?> states = asList(answers.history['states']);
  expectThat(history.steps, hasLength(states.length), 'history steps');
  for (int index = 0; index < states.length; index++) {
    final Map<String, Object?> step = asMap(states[index]);
    final HistoryStep held = history.steps[index];
    expectThat(held.label, step['label'], 'history[$index] label');
    expectThat(held.depth, step['depth'], 'history[$index] depth');
    expectThat(held.isCurrent, step['current'], 'history[$index] current');
    expectThat(held.isFuture, step['future'], 'history[$index] future');
  }
  expectThat(
    history.current,
    states.indexWhere(
      (Object? step) => asMap(step)['index'] == answers.history['current'],
    ),
    'history current',
  );
  expectThat(history.branches, answers.history['branches'], 'history branches');

  // Each composition: its figures, its work area and its layers.
  for (final int id in scene.compositions) {
    final Map<String, Object?> comp = answers.comps[id]!;
    final String of = 'composition ${comp['name']}';
    final CompositionState settings = slices.settings[id]!.value!;
    expectThat(settings.width, comp['width'], '$of width');
    expectThat(settings.height, comp['height'], '$of height');
    expectThat(settings.frameRate, asDouble(comp['frameRate']), '$of rate');
    expectThat(settings.duration, asDouble(comp['duration']), '$of duration');
    expectThat(
      settings.background,
      RgbColor(
        asDouble(asList(comp['background'])[0]),
        asDouble(asList(comp['background'])[1]),
        asDouble(asList(comp['background'])[2]),
      ),
      '$of background',
    );
    expectThat(settings.resolution, comp['resolution'], '$of resolution');
    final WorkArea workArea = slices.workAreas[id]!.value!;
    expectThat(
      workArea.start,
      asDouble(asList(comp['workArea'])[0]),
      '$of work area start',
    );
    expectThat(
      workArea.end,
      asDouble(asList(comp['workArea'])[1]),
      '$of work area end',
    );

    final CompositionLayers layers = slices.layers[id]!.value!;
    final List<Object?> rows = asList(comp['layers']);
    expectThat(layers.layers, hasLength(rows.length), '$of layers');
    for (int index = 0; index < rows.length; index++) {
      final Map<String, Object?> row = asMap(rows[index]);
      final Map<String, Object?> switches = asMap(row['switches']);
      final LayerState held = layers.layers[index];
      final String where = '$of layers[$index] (${row['name']})';
      expectThat(held.id, row['id'], '$where id');
      expectThat(held.index, row['index'], '$where index');
      expectThat(held.name, row['name'], '$where name');
      expectThat(held.type, row['type'], '$where type');
      expectThat(held.label, row['label'], '$where label');
      expectThat(held.inPoint, asDouble(row['in']), '$where in');
      expectThat(held.outPoint, asDouble(row['out']), '$where out');
      expectThat(held.start, asDouble(row['start']), '$where start');
      expectThat(held.stretch, asDouble(row['stretch']), '$where stretch');
      expectThat(held.blendMode, row['blendMode'], '$where blendMode');
      expectThat(held.parent, row['parent'], '$where parent');
      expectThat(
        held.trackMatte,
        row['trackMatte'] == null
            ? null
            : TrackMatte(
                layer: asInt(asMap(row['trackMatte'])['layer']),
                kind: asMap(row['trackMatte'])['kind']! as String,
              ),
        '$where trackMatte',
      );
      expectThat(
        held.switches,
        LayerSwitches(
          video: switches['video']! as bool,
          audio: switches['audio']! as bool,
          solo: switches['solo']! as bool,
          locked: switches['locked']! as bool,
          shy: switches['shy']! as bool,
          collapse: switches['collapse']! as bool,
          quality: switches['quality']! as String,
          sampling: switches['sampling']! as String,
          effects: switches['effects']! as bool,
          frameBlend: switches['frame_blend']! as String,
          motionBlur: switches['motion_blur']! as bool,
          adjustment: switches['adjustment']! as bool,
          threeD: switches['three_d']! as bool,
          guide: switches['guide']! as bool,
        ),
        '$where switches',
      );
    }
  }
  expectThat(
    slices.row.value,
    slices.layers[scene.alpha]!.value!.layers.singleWhere(
      (LayerState layer) => layer.id == scene.front,
    ),
    'the layer\'s row is its line of the composition',
  );

  // The property trees, each at its own composition's time.
  void expectNode(PropertyNode held, Map<String, Object?> node, String where) {
    expectThat(held.path, node['path'], '$where path');
    expectThat(held.name, node['name'], '$where name');
    expectThat(held.match, node['match'], '$where match');
    expectThat(held.uid, node['uid'], '$where uid');
    final List<Object?>? children = node['children'] as List<Object?>?;
    if (children == null) {
      expectThat(held.type, node['type'], '$where type');
      expectThat(held.value, node['value'], '$where value');
      expectThat(held.children, isNull, '$where children');
      expectThat(held.enabled, isNull, '$where enabled');
    } else {
      expectThat(held.type, isNull, '$where type');
      expectThat(held.value, isNull, '$where value');
      expectThat(held.enabled, node['enabled'], '$where enabled');
      expectThat(held.children, hasLength(children.length), '$where children');
      for (int index = 0; index < children.length; index++) {
        expectNode(
          held.children![index],
          asMap(children[index]),
          '$where/${asMap(children[index])['path']}',
        );
      }
    }
    expectThat(held.truncated, node['truncated'] ?? false, '$where truncated');
    expectThat(held.expression, node['expression'], '$where expression');
    expectThat(held.effect, node['effect'], '$where effect');
    expectThat(
      held.mask,
      node['mask'] == null
          ? null
          : PropertyMask(
              mode: asMap(node['mask'])['mode']! as String,
              inverted: asMap(node['mask'])['inverted']! as bool,
            ),
      '$where mask',
    );
    final List<Object?> options =
        (node['options'] as List<Object?>?) ?? const <Object?>[];
    expectThat(held.options, hasLength(options.length), '$where options');
    for (int index = 0; index < options.length; index++) {
      final Map<String, Object?> option = asMap(options[index]);
      expectThat(
        held.options[index].value,
        option['value'],
        '$where option $index value',
      );
      expectThat(
        held.options[index].label,
        option['label'],
        '$where option $index label',
      );
    }
    final List<Object?> keys =
        (node['keys'] as List<Object?>?) ?? const <Object?>[];
    expectThat(held.keys, hasLength(keys.length), '$where keys');
    for (int index = 0; index < keys.length; index++) {
      final Map<String, Object?> key = asMap(keys[index]);
      final PropertyKey heldKey = held.keys[index];
      expectThat(heldKey.time, asDouble(key['time']), '$where key $index time');
      expectThat(heldKey.value, key['value'], '$where key $index value');
      expectThat(heldKey.inInterpolation, key['in'], '$where key $index in');
      expectThat(heldKey.outInterpolation, key['out'], '$where key $index out');
    }
  }

  for (final HeldTree tree in scene.trees) {
    final String of = 'tree of layer ${tree.layer}';
    final LayerPropertiesState held = slices.trees[tree]!.value!;
    final Map<String, Object?> answer = answers.trees[tree]!;
    expectThat(held.time, asDouble(answer['time']), '$of time');
    expectNode(held.root, asMap(answer['properties']), of);
  }

  // The properties.
  for (final HeldProperty heldProperty in scene.properties) {
    final String name = '${heldProperty.layer} ${heldProperty.path}';
    final PropertyState held = slices.properties[heldProperty]!.value!;
    final Map<String, Object?> property = answers.properties[heldProperty]!;
    expectThat(held.uid, property['uid'], '$name uid');
    expectThat(held.type, property['type'], '$name type');
    expectThat(held.value, property['value'], '$name value');
    expectThat(held.animated, property['animated'], '$name animated');
    expectThat(held.time, asDouble(property['time']), '$name time');
    expectThat(held.expression, property['expression'], '$name expression');
    expectThat(held.evaluated, property['evaluated'], '$name evaluated');
    expectThat(
      held.expressionError,
      property['expressionError'],
      '$name expressionError',
    );
    final List<Object?> keys = asList(property['keys']);
    expectThat(held.keys, hasLength(keys.length), '$name keys');
    for (int index = 0; index < keys.length; index++) {
      final Map<String, Object?> key = asMap(keys[index]);
      final PropertyKeyframe heldKey = held.keys[index];
      expectThat(heldKey.time, asDouble(key['time']), '$name key $index time');
      expectThat(heldKey.value, key['value'], '$name key $index value');
      expectThat(heldKey.inInterpolation, key['in'], '$name key $index in');
      expectThat(heldKey.outInterpolation, key['out'], '$name key $index out');
      expectThat(
        heldKey.compTime,
        asDouble(key['compTime']),
        '$name key $index compTime',
      );
      expectThat(
        heldKey.layerTime,
        asDouble(key['layerTime']),
        '$name key $index layerTime',
      );
    }
  }

  // The jobs: every field of each task the engine lists. A device's exports are no part of this
  // reply: `state_jobs_test.dart` holds them.
  final JobsState jobs = document.jobs.value!;
  final List<Object?> running = asList(answers.jobs['running']);
  expectThat(jobs.tasks, hasLength(running.length), 'jobs running');
  for (int index = 0; index < running.length; index++) {
    final Map<String, Object?> task = asMap(running[index]);
    final EngineTask held = jobs.tasks[index];
    final String where = 'running job $index';
    expectThat(held.id, task['id'], '$where id');
    expectThat(held.kind, task['kind'], '$where kind');
    expectThat(held.label, task['label'], '$where label');
    expectThat(held.done, task['done'], '$where done');
    expectThat(held.total, task['total'], '$where total');
    expectThat(held.fraction, task['fraction'], '$where fraction');
    expectThat(held.cancellable, task['cancellable'], '$where cancellable');
    expectThat(held.message, task['message'], '$where message');
  }
  final List<Object?> finished = asList(answers.jobs['finished']);
  expectThat(jobs.finished, hasLength(finished.length), 'jobs finished');
  for (int index = 0; index < finished.length; index++) {
    final Map<String, Object?> task = asMap(finished[index]);
    final FinishedTask held = jobs.finished[index];
    final String where = 'finished job $index';
    expectThat(held.id, task['id'], '$where id');
    expectThat(held.kind, task['kind'], '$where kind');
    expectThat(held.label, task['label'], '$where label');
    expectThat(held.status, task['status'], '$where status');
    expectThat(held.message, task['message'], '$where message');
    expectThat(held.seconds, asDouble(task['seconds']), '$where seconds');
    expectThat(held.result, task['result'], '$where result');
  }
}

/// How long a moment waits for the document's own round to bring a slice to the engine's answer.
/// Well inside the suite's own limit, so that a slice that stays wrong fails by its name
/// and not as a test that timed out.
const Duration roundPatience = Duration(seconds: 10);

/// Runs [check] until it stops failing, and fails with its last failure once [roundPatience] is up:
/// the document's own round follows a call a moment later, and nothing here asks for one. A test
/// whose own time runs out under the pause between two asks fails with that last failure too,
/// which names the wait that was running, and not with the pause's.
Future<void> eventually(Future<void> Function() check) async {
  final DateTime end = DateTime.now().add(roundPatience);
  while (true) {
    try {
      await check();
      return;
    } on TestFailure catch (failed, stack) {
      if (DateTime.now().isAfter(end)) {
        rethrow;
      }
      try {
        await spend(
          const Duration(milliseconds: 20),
          'another ask of the round that did not pass',
        );
      } on TestFailure {
        Error.throwWithStackTrace(failed, stack);
      }
    }
  }
}

/// Sends the recorded scene's lines to [engine], through the document's door as an app's calls go,
/// and fails on a line the engine refuses.
Future<void> makeScene(EffectsEngine engine) async {
  for (final String line in const LineSplitter().convert(sceneStepsText)) {
    final Object? reply = jsonDecode(
      (await answered(engine.mcp(line), 'the mcp line reply'))!,
    );
    if (reply case {'result': {'isError': true}} || {'error': Object()}) {
      fail('the engine refused a line of the scene: $line\n$reply');
    }
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  boundedTest('every slice of a document equals what the engine answers when it is '
      'asked another way, after an edit, an undo, a redo, a save and a '
      'reopen, and every field the state layer reads is in the engine\'s '
      'replies, as the recordings hold it', () async {
    final Directory scratch = Directory.systemTemp.createTempSync('st4-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final String container = '${scratch.path}/container';
    final EffectsDocument document = await made(
      EffectsDocument.start(folders: foldersIn(container)),
      'the started document',
      end: (held) => held.dispose(),
    );
    final EffectsEngine engine = document.engine;
    final CraftEngine core = (await answered(
      CraftEngine.running(noun: effectsNoun),
      'the running engines',
    )).single;

    await makeScene(engine);
    // A background task that ends, so that the jobs list a finished one.
    await answered(
      engine.file.import_(
        paths: <String>['$container/missing.png'],
        background: true,
      ),
      'the imported file',
    );
    await eventually(() async {
      expect(
        asList(
          asMap(await command(core, EngineCommandIds.jobsList))['finished'],
        ),
        isNotEmpty,
      );
    });

    final Scene scene = await Scene.read(core);
    final Map<String, Map<String, ReadField>> recorded = parseReadFields(
      recordedReadsText,
    );
    final Map<String, Set<String>> seen = <String, Set<String>>{};

    // Every field a read reads is in a reply of the engine, as the recordings hold it, and each
    // read's own parser reads the reply: a field the engine renamed is refused by its name.
    Future<void> everyReplyIsAsRecorded(String moment) async {
      for (final DocumentRead<Object> read in <DocumentRead<Object>>[
        ...everyRead(
          comp: scene.alpha,
          layer: scene.front,
          depth: deepTree,
          properties: <String>[opacity, rotation, scale],
        ),
        ...everyRead(
          comp: scene.beta,
          layer: scene.betaFill,
          depth: shallowTree,
          properties: <String>[opacity],
        ),
      ]) {
        final String name = readName(read);
        final Object? reply = await askTool(
          core.mcp,
          read.tool,
          read.arguments,
        );
        final ReplyValue value = ReplyValue(read.tool, reply);
        expect(
          read.answersAnotherLayer(value),
          isFalse,
          reason: '$moment: $name answered for another layer',
        );
        expect(
          () => read.parse(value),
          returnsNormally,
          reason: '$moment: $name',
        );
        final Map<String, Set<String>> shape = shapeOf(reply);
        seen.putIfAbsent(name, () => <String>{}).addAll(shape.keys);
        expect(
          shapeDifferences(shape, recorded[name]!),
          isEmpty,
          reason:
              '$moment: the engine\'s reply to $name differs from the recordings',
        );
      }
    }

    Future<void> slicesEqualTheEngine(Slices slices, String moment) async {
      await eventually(() async {
        expectEverySliceEquals(
          slices,
          await EngineAnswers.ask(core, scene),
          moment,
        );
      });
      await everyReplyIsAsRecorded(moment);
    }

    // The engine replaces the project when it opens a file, and the round that finds the new
    // identity closes every slice that holds an id: the slices of what follows are asked for once
    // that round has closed the ones before.
    Future<Slices> slicesAfterReplacement(Slices before) async {
      await eventually(() async {
        expect(
          before.holdingAnId.where(
            (String name) => !before.all[name]!.isClosed,
          ),
          isEmpty,
          reason: 'a round found another project and left these open',
        );
      });
      return Slices(document, scene);
    }

    // After an edit: the whole scene, every selection and a keyframe, a mask and expressions.
    Slices slices = Slices(document, scene);
    await slicesEqualTheEngine(slices, 'after an edit');
    expect(
      slices.document.selection.value!.active.vertices.single.mask,
      asInt(
        _maskUid(
          asMap(
            (await EngineAnswers.ask(core, scene)).trees[scene.trees.first],
          ),
        ),
      ),
      reason: 'the recipe names the mask by a uid this engine gave another',
    );

    // After an undo of the last step, and after its redo, on the slices already held.
    await answered(document.undo(), 'the undo');
    await slicesEqualTheEngine(slices, 'after an undo');
    await answered(document.redo(), 'the redo');
    await slicesEqualTheEngine(slices, 'after a redo');

    // After a save, which names the document, and after it is opened again.
    final String file = '$container/Alpha.ecproj';
    await answered(engine.file.saveAs(path: file), 'the saved document');
    await answered(document.refresh(), 'the round after the save');
    // A save is the same project under a name, so the engine keeps its identity and no id changed.
    expect(
      slices.holdingAnId.where((String name) => slices.all[name]!.isClosed),
      isEmpty,
      reason: 'a save closed slices of the project it saved',
    );
    await slicesEqualTheEngine(slices, 'after a save');
    await answered(engine.file.open(path: file), 'the opened document');
    slices = await slicesAfterReplacement(slices);
    await slicesEqualTheEngine(slices, 'after a reopen');

    expect(
      seen.keys.toSet(),
      recorded.keys.toSet(),
      reason: 'a read the recordings hold that no moment above made, or the reverse',
    );
    recorded.forEach((String read, Map<String, ReadField> fields) {
      expect(
        sceneFieldsNotSeen(seen[read]!, fields),
        isEmpty,
        reason:
            '$read: the recording of the scene holds these fields, and no '
            'reply of this engine to the same lines did',
      );
    });
  }, timeout: testLimit);

  boundedTest(
    'the engine tells a replaced project by the identity it answers: opening '
    'the project that is open, in a row, closes every slice that holds an id, '
    'and a save under another name closes none',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync('lr13-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final EffectsDocument document = await made(
        EffectsDocument.start(folders: foldersIn(container)),
        'the started document',
        end: (held) => held.dispose(),
      );
      final EffectsEngine engine = document.engine;
      Future<int> makeComposition(String what) async => asInt(
        asMap(
          await answered(
            engine.comp.new_(
              name: 'Held',
              width: 640,
              height: 360,
              frameRate: 30,
              duration: 2,
            ),
            what,
          ),
        )['comp'],
      );
      int comp = await makeComposition('the made composition');

      /// The slice of the composition's figures, listened to and read once.
      Future<DocumentSlice<CompositionState>> held() async {
        final DocumentSlice<CompositionState> slice = document
            .composition(comp)
            .settings;
        slice.addListener(() {});
        await answered(document.refresh(), 'the round that reads the slice');
        expect(slice.isClosed, isFalse);
        expect(slice.value, isNotNull);
        return slice;
      }

      DocumentSlice<CompositionState> slice = await held();
      final String file = '$container/Held.ecproj';
      await answered(engine.file.saveAs(path: file), 'the saved project');
      await answered(document.refresh(), 'the round after the save');
      expect(slice.isClosed, isFalse, reason: 'a save keeps the identity');
      await answered(
        engine.file.saveAs(path: '$container/Renamed.ecproj'),
        'the project saved under another name',
      );
      await answered(document.refresh(), 'the round after the second save');
      expect(
        slice.isClosed,
        isFalse,
        reason: 'so does a save under another name',
      );

      // The same file opened again and again: each opening is a new project, whose history, path
      // and compositions are the last one's.
      for (int opening = 1; opening <= 2; opening++) {
        await answered(engine.file.open(path: file), 'the opening $opening');
        await answered(document.refresh(), 'the round after opening $opening');
        expect(slice.isClosed, isTrue, reason: 'opening $opening replaced it');
        slice = await held();
      }
      for (int starting = 1; starting <= 2; starting++) {
        await answered(engine.file.newProject(), 'the new project $starting');
        await answered(
          document.refresh(),
          'the round after new project $starting',
        );
        expect(slice.isClosed, isTrue, reason: 'new project $starting');
        comp = await makeComposition(
          'the composition of new project $starting',
        );
        slice = await held();
      }

      // Two new projects in a row, with nothing made in either: the engine alone tells them
      // apart, by the identity it answers, and not a composition that is gone.
      final CraftEngine core = (await answered(
        CraftEngine.running(noun: effectsNoun),
        'the running engines',
      )).single;
      Future<int> epoch() async => asInt(
        asMap(await askTool(core.mcp, EngineTools.getState))['projectEpoch'],
      );
      final List<int> epochs = <int>[await epoch()];
      for (int starting = 1; starting <= 2; starting++) {
        await answered(engine.file.newProject(), 'the empty project $starting');
        epochs.add(await epoch());
      }
      expect(epochs.toSet(), hasLength(3), reason: 'epochs $epochs');
      await answered(
        engine.file.saveAs(path: '$container/Empty.ecproj'),
        'a save',
      );
      expect(await epoch(), epochs.last, reason: 'a save keeps the identity');
    },
    timeout: testLimit,
  );

  boundedTest(
    'the bridge\'s own reads, props, get, frame, timings, commands and '
    'recovery, a preview shown, resized, refused, played and disposed of as it '
    'draws, and the end of one, each leave the history and the editor\'s state '
    'as they were',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync('st4-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final EffectsDocument document = await made(
        EffectsDocument.start(folders: foldersIn('${scratch.path}/container')),
        'the started document',
        end: (held) => held.dispose(),
      );
      final EffectsEngine engine = document.engine;
      final ItemReference previewed = await makeSolidComposition(
        engine,
        2,
        name: 'Previewed',
        width: 1080,
        height: 1920,
      );
      final int comp = asInt(
        asMap(
          await answered(
            engine.comp.new_(
              name: 'Read',
              width: 640,
              height: 360,
              frameRate: 30,
              duration: 2,
            ),
            'the made composition',
          ),
        )['comp'],
      );
      final int layer = asInt(
        asMap(
          await answered(
            engine.layer.newSolid(name: 'Fill'),
            'the added solid layer',
          ),
        )['layer'],
      );
      await answered(
        engine.set(path: opacity, layer: ItemReference.id(layer), value: 50),
        'the value set',
      );
      await answered(engine.time.set_(time: 1), 'the time set');
      // A slice is read while it is listened to: what a play takes of the composition is the document's.
      final DocumentSlice<CompositionState> figures = document
          .composition(previewed.toJson() as int)
          .settings;
      void listener() {}
      figures.addListener(listener);
      addTearDown(() => figures.removeListener(listener));
      await answered(document.refresh(), 'the refreshed document');

      // The core's own engine, the one the document started: the reads below that the effects
      // engine has no call for are the core's.
      final CraftEngine core = (await answered(
        CraftEngine.running(noun: effectsNoun),
        'the running engines',
      )).single;

      PreviewController? preview;
      final disposePreview = endsOnce(
        (PreviewController late) => late.dispose(),
      );
      addTearDown(() async {
        if (preview case final controller?) {
          await answered(controller.dispose(), 'the preview, left to close');
        }
      });
      await expectReadsChangeNothing(
        reads: <String, Future<void> Function()>{
          'props': () async {
            final Map<String, Object?> tree = await answered(
              engine.props(
                layer: ItemReference.id(layer),
                comp: ItemReference.id(comp),
              ),
              'the layer tree',
            );
            expect(tree['properties'], isA<Map<String, Object?>>());
          },
          'get': () async {
            final Map<String, Object?> property = await answered(
              engine.get(
                path: opacity,
                layer: ItemReference.id(layer),
                comp: ItemReference.id(comp),
              ),
              'the property read',
            );
            expect(property['value'], 50);
          },
          'timings': () async {
            expect(
              await answered(
                engine.timings(comp: ItemReference.id(comp), runs: 1),
                'the timings',
              ),
              isNotEmpty,
            );
          },
          'commands': () async {
            expect(
              await answered(
                core.request('commands', <String, Object?>{}),
                'the command list',
              ),
              isNotEmpty,
            );
          },
          'frame': () async {
            final FrameData frame = await answered(
              core.frameBytes(<String, Object?>{'comp': comp, 'maxSide': 64}),
              'the rendered frame',
            );
            expect(frame.width, greaterThan(0));
            expect(frame.height, greaterThan(0));
            expect(frame.bytes, isNotEmpty);
          },
          // Every preview below is at a time that is not a playhead, and all but one of a composition that is not the
          // active one: a preview that opened what it draws, or moved a playhead to it, would show in the state.
          'preview': () async {
            preview = await made<PreviewController>(
              engine.startPreview(pixelSize: const Size(64, 36)),
              'the started preview',
              end: disposePreview,
            );
            final PreviewShown? shown = await answered(
              preview!.showComp(comp: previewed, seconds: 0.5),
              'the frame shown of the previewed composition',
            );
            expect(shown?.seconds, 0.5);
          },
          'a preview of the active composition': () async {
            expect(
              (await answered(
                preview!.showComp(seconds: 0.5),
                'the frame shown of the active composition',
              ))?.seconds,
              0.5,
            );
          },
          'a preview resized': () async {
            await answered(
              preview!.setPixelSize(const Size(128, 72)),
              'the resized preview',
            );
            expect(
              (await answered(
                preview!.showComp(comp: previewed, seconds: 0.5),
                'the frame shown at the new size',
              ))?.seconds,
              0.5,
            );
            expect(preview!.handle.pixelSize.value, const Size(128, 72));
          },
          'a preview that fails': () async {
            await expectLater(
              answered(
                preview!.showComp(
                  comp: const ItemReference.id(9999),
                  seconds: 0.5,
                ),
                'a preview of no composition',
              ),
              throwsA(isA<NotFoundException>()),
            );
          },
          'a preview played and stopped': () async {
            final Future<void> told = nextChangeOf(
              preview!.handle.shown,
              what: 'the preview\'s shown frame, told next',
            );
            // Joined at once: a shown frame that fails to arrive while the
            // play is under way fails this await, not the zone beside it.
            await Future.wait(<Future<Object?>>[
              told.then((_) => null),
              answered(
                preview!.playComp(
                  figures.value!,
                  comp: previewed,
                  from: 0.5,
                  loop: true,
                ),
                'the play started',
              ).then((_) => null),
            ]);
            expect(
              await answered(preview!.stop(), 'the stopped preview'),
              isNotNull,
            );
          },
          'a preview disposed in the middle of a draw': () async {
            final dispose = endsOnce(
              (PreviewController late) => late.dispose(),
            );
            final PreviewController drawing = await made(
              engine.startPreview(pixelSize: const Size(1080, 1920)),
              'the started preview',
              end: dispose,
            );
            // The draw is asked first and the dispose while it draws, both joined as they are
            // made: a failure of either reaches this await.
            final List<Object?> shownAndEnded = await Future.wait(
              <Future<Object?>>[
                answered(
                  drawing.showComp(comp: previewed, seconds: 0.5),
                  'the preview, shown while it is ended',
                ),
                answered(
                  dispose(drawing),
                  'the deallocation of the preview disposed mid-draw',
                ),
              ],
            );
            expect(shownAndEnded.first, isNull);
          },
          'endPreview': () async {
            await answered(
              disposePreview(preview!),
              'the deallocation of the preview',
            );
            expect(preview!.handle.status.value.state, PreviewState.disposed);
          },
          'recovery': () async {
            expect(
              await answered(engine.recovery(), 'the recovery'),
              isA<Recovery>(),
            );
          },
        },
        history: () => askTool(core.mcp, EngineTools.history),
        state: () => askTool(core.mcp, EngineTools.getState),
      );
    },
    timeout: testLimit,
  );

  group('the engine refuses, changing nothing, a call that names a state its '
      'history has moved on from', () {
    /// A started document, which ends its engine as the test ends, the core's own engine, the one
    /// the document started, and the made composition's id with its one layer's.
    Future<({EffectsDocument document, CraftEngine core, int comp, int layer})>
    started() async {
      final Directory scratch = Directory.systemTemp.createTempSync('moved-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final EffectsDocument document = await made(
        EffectsDocument.start(folders: foldersIn('${scratch.path}/container')),
        'the started document',
        end: (held) => held.dispose(),
      );
      final CraftEngine core = (await answered(
        CraftEngine.running(noun: effectsNoun),
        'the running engines',
      )).single;
      final int comp = asInt(
        asMap(
          await command(core, EngineCommandIds.compNew, <String, Object?>{
            'name': 'Moved',
            'width': 640,
            'height': 360,
            'frameRate': 30,
            'duration': 4,
          }),
        )['comp'],
      );
      final int layer = asInt(
        asMap(
          await command(core, EngineCommandIds.layerNewSolid, <String, Object?>{
            'name': 'Fill',
          }),
        )['layer'],
      );
      return (document: document, core: core, comp: comp, layer: layer);
    }

    /// An edit made past the document, which no round of it reads.
    const RunStep another = RunStep(
      EngineCommandIds.layerNewSolid,
      params: <String, Object?>{'name': 'Past the document'},
    );

    boundedTest('a jump to a step of the history slice\'s value, after an edit '
        'no round read', () async {
      final (:document, :core, comp: _, layer: _) = await started();
      final DocumentSlice<HistoryState> history = document.history;
      void listener() {}
      history.addListener(listener);
      addTearDown(() => history.removeListener(listener));
      await answered(document.refresh(), 'the refreshed document');
      final HistoryState shown = history.value!;
      final ({List<String> ids, String current, String? previous}) read =
          historyOf(await command(core, EngineCommandIds.editHistoryList));
      expect(read.ids, hasLength(shown.steps.length));

      await command(core, another.command, another.params);
      final Object? moved = await command(
        core,
        EngineCommandIds.editHistoryList,
      );
      expect(history.value, same(shown), reason: 'no round read the edit');

      final CommandFailedException refusal =
          await refusalOf<CommandFailedException>(
            document.goTo(shown.steps.first),
            'the jump to the first state',
          );
      expect(refusal.command, EngineCommandIds.editHistoryGoto);
      // The engine's own words for a jump to that state that expects the one the value shows.
      expect(
        refusal.message,
        (await refusalOf<CommandFailedException>(
          command(core, EngineCommandIds.editHistoryGoto, <String, Object?>{
            'id': read.ids.first,
            'expect': read.current,
          }),
          'the same jump, asked of the engine',
        )).message,
      );
      expect(
        await command(core, EngineCommandIds.editHistoryList),
        moved,
        reason: 'the refused jump changed nothing',
      );
    }, timeout: testLimit);

    boundedTestWidgets('a cancel\'s undo of a drag\'s step, after an edit '
        'that reached the engine between the cancel\'s read of the history '
        'and its undo', (WidgetTester tester) async {
      final (document: _, :core, :comp, :layer) = await started();
      final EffectsDocument moving = EffectsDocument(
        _MovesBeforeUndo(core, another),
      );
      addTearDown(
        () => answered(moving.dispose(), 'the document over the hook, ended'),
      );
      final TimelineController timeline = TimelineController(moving);
      addTearDown(timeline.dispose);
      final DocumentGesture<double> drag = timeline.beginMove(
        composition: comp,
        layers: <int>[layer],
        frameRate: 30,
      )..update(1);
      await pumpUntil(
        tester,
        () => drag.answered == 1,
        'the drag\'s call, answered',
      );
      final ({List<String> ids, String current, String? previous}) dragged =
          historyOf(await command(core, EngineCommandIds.editHistoryList));

      final CommandFailedException refusal =
          await refusalOf<CommandFailedException>(
            drag.cancel(),
            'the cancel of the drag',
          );
      expect(refusal.command, EngineCommandIds.editUndo);
      expect(drag.error.value, same(refusal));
      // The engine's own words for the undo that expects the state the drag's step made.
      expect(
        refusal.message,
        (await refusalOf<CommandFailedException>(
          command(core, EngineCommandIds.editUndo, <String, Object?>{
            'expect': dragged.current,
          }),
          'the same undo, asked of the engine',
        )).message,
      );
      // The drag's step stands, and the edit made past the document on it: nothing was undone.
      final ({List<String> ids, String current, String? previous}) after =
          historyOf(await command(core, EngineCommandIds.editHistoryList));
      expect(after.previous, dragged.current);
      expect(after.ids, hasLength(dragged.ids.length + 1));
    }, timeout: testLimit);
  });
}

/// The uid of the mask in the property tree of [answer]: the one group the engine marks as a mask.
Object? _maskUid(Map<String, Object?> answer) {
  Object? found(Map<String, Object?> node) {
    if (node['mask'] != null) {
      return node['uid'];
    }
    for (final Object? child
        in (node['children'] as List<Object?>?) ?? const <Object?>[]) {
      final Object? uid = found(asMap(child));
      if (uid != null) {
        return uid;
      }
    }
    return null;
  }

  return found(asMap(answer['properties']));
}
