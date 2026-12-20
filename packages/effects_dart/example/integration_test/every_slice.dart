// Every slice of a document held to what the engine answers when it is asked another way: the
// engine's answers, asked past the document's door; the slices a test listens to; and the two
// compared field by field. `state_engine_test.dart` holds its recorded scene to it. Beside that, what
// the engine answers once an undo or a redo has taken it back to a moment is held to what it
// answered then (`expectSameDocument`). Nothing here asks which platform it runs on.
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
//   asking makes no round, and nothing here asks the document to refresh. What a slice shows after
//   a call is what the round that call was followed by read, or the slice is found stale and the
//   test fails;
// - what it closes: a slice of a composition, a layer or a property the engine no longer holds, or
//   of a path that has come to name another property than the one its slice was first found to
//   show, is closed, and every other one is open. Each thing held is known by all of what names
//   it, so two depths of one layer's tree are two things.

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/core_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_waits/waits.dart';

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
const String position = 'transform/position';
const String rotation = 'transform/rotation';
const String scale = 'transform/scale';

/// The field of the editor's state that holds the layers selected in the active composition.
const String stateSelectedLayers = 'selected_layers';

/// The field of the editor's state that holds the properties selected in the active composition.
const String stateSelectedProperties = 'selected_props';

/// The field of the editor's state that holds the keyframes selected in the active composition.
const String stateSelectedKeys = 'selected_keys';

/// The field of the editor's state that holds the mask vertices selected in the active composition.
const String stateSelectedVertices = 'selected_vertices';

/// The field of the editor's state that holds the selection of each composition but the active one.
const String stateOtherSelections = 'comp_selections';

/// The field of the editor's state that holds the items selected in the project.
const String stateProjectSelection = 'project_selection';

/// The field of the project's summary that holds the layers selected in the active composition.
const String summarySelectedLayers = 'selectedLayers';

/// Every field of the editor's state and of the project's summary that holds a selection.
const Set<String> selectionFields = <String>{
  stateSelectedLayers,
  stateSelectedProperties,
  stateSelectedKeys,
  stateSelectedVertices,
  stateOtherSelections,
  stateProjectSelection,
  summarySelectedLayers,
};

/// A layer's row the test holds a slice of.
typedef HeldRow = ({int comp, int layer});

/// A property tree the test holds a slice of.
typedef HeldTree = ({int comp, int layer, int depth});

/// A property the test holds a slice of.
typedef HeldProperty = ({int comp, int layer, String path});

/// The name a failure gives the row, the tree or the property [held]: all of what names it, so
/// that no two held things share one.
String nameOf(Object held) => switch (held) {
  final HeldRow row => 'row of ${row.layer} in ${row.comp}',
  final HeldTree tree =>
    'tree of ${tree.layer} in ${tree.comp}, ${tree.depth} deep',
  final HeldProperty property =>
    '${property.path} of ${property.layer} in ${property.comp}',
  _ => throw ArgumentError.value(held, 'held'),
};

/// What a test holds slices of besides the document's own: compositions, by their ids, layers'
/// rows, property trees and properties.
final class Held {
  const Held({
    this.compositions = const <int>{},
    this.rows = const <HeldRow>{},
    this.trees = const <HeldTree>{},
    this.properties = const <HeldProperty>{},
  });

  final Set<int> compositions;
  final Set<HeldRow> rows;
  final Set<HeldTree> trees;
  final Set<HeldProperty> properties;

  /// Every composition a held slice is of.
  Set<int> get compositionsNamed => <int>{
    ...compositions,
    for (final HeldRow row in rows) row.comp,
    for (final HeldTree tree in trees) tree.comp,
    for (final HeldProperty property in properties) property.comp,
  };
}

/// How a test holds everything the engine lists: each layer's tree, [depth] groups deep, and each
/// property of that tree whose path [holds] takes.
typedef Listing = ({int depth, bool Function(String path) holds});

/// The core's engine [core] as an engine of no document: what it is asked goes past the document's
/// door, so asking is followed by no round.
EffectsEngine pastTheDoor(CraftEngine core) =>
    EffectsEngine(CoreTransport(core));

/// What the engine answers about the document, each in a call of its own, none of them the
/// document's round. What the engine no longer holds has no answer: a composition the project
/// does not list, a row or a tree of a layer its composition does not list, and a property of such
/// a layer or one the engine answers it does not hold.
final class EngineAnswers {
  EngineAnswers({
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

  /// Each layer of each composition answered, as its composition lists it.
  late final Map<HeldRow, Map<String, Object?>> rows = _rowsOf(comps);

  /// Each layer of each of [comps], the answers of compositions, as its composition lists it.
  static Map<HeldRow, Map<String, Object?>> _rowsOf(
    Map<int, Map<String, Object?>> comps,
  ) => <HeldRow, Map<String, Object?>>{
    for (final MapEntry<int, Map<String, Object?>> comp in comps.entries)
      for (final Object? row in asList(comp.value['layers']))
        (comp: comp.key, layer: asInt(asMap(row)['id'])): asMap(row),
  };

  /// What the engine answers of [held], and with [everything] of whatever else it lists too.
  static Future<EngineAnswers> ask(
    CraftEngine core,
    Held held, {
    Listing? everything,
  }) async {
    final EffectsEngine engine = pastTheDoor(core);
    Future<Map<String, Object?>> asked(
      Future<Object?> reply,
      String what,
    ) async => asMap(await answered(reply, '$what, asked of the engine'));
    // The jobs first, as a round reads them: the read that first lists a finished task applies it,
    // so every read after it sees what the task made.
    final Map<String, Object?> jobs = await asked(
      engine.jobs.list(),
      'the jobs',
    );
    final Map<String, Object?> state = await asked(
      engine.editor.state(),
      'the editor\'s state',
    );
    final Map<String, Object?> history = await asked(
      engine.edit.history.list(),
      'the history',
    );
    final Map<String, Object?> project = await asked(
      engine.project.summary(),
      'the project',
    );
    final Set<int> listed = <int>{
      for (final Object? item in asList(project['items']))
        if (asMap(item)['type'] == 'Composition') asInt(asMap(item)['id']),
    };
    final Map<int, Map<String, Object?>> comps = <int, Map<String, Object?>>{
      for (final int comp in <int>{
        ...held.compositionsNamed,
        if (everything != null) ...listed,
      })
        if (listed.contains(comp))
          comp: await asked(
            engine.comp.info(comp: ItemReference.id(comp)),
            'composition $comp',
          ),
    };
    final Set<HeldRow> rows = _rowsOf(comps).keys.toSet();
    // Each tree at its own composition's playhead, as the engine's own times say it, whichever
    // composition is active: what the slice must show.
    final Map<String, Object?> times = asMap(state['times']);
    double playheadOf(int comp) =>
        asInt(times['$comp'] ?? 0) * 3 / ticksInThreeSeconds;
    final Map<HeldTree, Map<String, Object?>> trees =
        <HeldTree, Map<String, Object?>>{
          for (final HeldTree tree in <HeldTree>{
            ...held.trees,
            if (everything != null)
              for (final HeldRow row in rows)
                (comp: row.comp, layer: row.layer, depth: everything.depth),
          })
            if (rows.contains((comp: tree.comp, layer: tree.layer)))
              tree: await asked(
                engine.props(
                  layer: ItemReference.id(tree.layer),
                  comp: ItemReference.id(tree.comp),
                  depth: tree.depth,
                  time: playheadOf(tree.comp),
                ),
                nameOf(tree),
              ),
        };
    // Each property the listing holds, of each tree read at the listing's depth.
    final Set<HeldProperty> leaves = <HeldProperty>{};
    trees.forEach((HeldTree tree, Map<String, Object?> answer) {
      void walk(Map<String, Object?> node) {
        if (node['path'] case final String path
            when node['type'] != null &&
                everything != null &&
                tree.depth == everything.depth &&
                everything.holds(path)) {
          leaves.add((comp: tree.comp, layer: tree.layer, path: path));
        }
        for (final Object? child
            in (node['children'] as List<Object?>?) ?? const <Object?>[]) {
          walk(asMap(child));
        }
      }

      walk(asMap(answer['properties']));
    });
    // A property is asked for itself, of a layer its composition lists, whichever trees are read:
    // one the engine answers it does not hold is not there, and any other failure fails the ask.
    final Map<HeldProperty, Map<String, Object?>> properties =
        <HeldProperty, Map<String, Object?>>{};
    for (final HeldProperty property in <HeldProperty>{
      ...held.properties,
      ...leaves,
    }) {
      if (rows.contains((comp: property.comp, layer: property.layer))) {
        try {
          properties[property] = await asked(
            engine.get(
              path: property.path,
              layer: ItemReference.id(property.layer),
              comp: ItemReference.id(property.comp),
            ),
            nameOf(property),
          );
        } on NotFoundException {
          // The engine's own answer that the layer holds no property at the path.
        }
      }
    }
    return EngineAnswers(
      state: state,
      history: history,
      project: project,
      jobs: jobs,
      comps: comps,
      trees: trees,
      properties: properties,
    );
  }
}

/// A slice the test holds: the name a failure gives it, what it holds (a composition's id, a row, a
/// tree or a property, or `null` for one of the document's own), and the slice.
typedef HeldSlice = ({
  String name,
  Object? holding,
  DocumentSlice<Object> slice,
});

/// Every slice the test holds a listener to, which a round reads. Each is held under what it holds,
/// so no two held things take each other's place, and the name a failure gives it is made from
/// that.
final class Slices {
  /// The document's own slices, and those of [held].
  Slices(this.document, [Held held = const Held()])
    : _own = <String, DocumentSlice<Object>>{
        'project': document.project,
        'compositions': document.compositions,
        'active composition': document.activeComposition,
        'selection': document.selection,
        'playhead': document.playhead,
        'history': document.history,
        'jobs': document.jobs,
      } {
    for (final DocumentSlice<Object> slice in _own.values) {
      slice.addListener(_listened);
    }
    hold(held);
  }

  final EffectsDocument document;
  final Map<int, DocumentSlice<CompositionState>> settings =
      <int, DocumentSlice<CompositionState>>{};
  final Map<int, DocumentSlice<CompositionLayers>> layers =
      <int, DocumentSlice<CompositionLayers>>{};
  final Map<int, DocumentSlice<WorkArea>> workAreas =
      <int, DocumentSlice<WorkArea>>{};
  final Map<HeldRow, DocumentSlice<LayerState>> rows =
      <HeldRow, DocumentSlice<LayerState>>{};
  final Map<HeldTree, DocumentSlice<LayerPropertiesState>> trees =
      <HeldTree, DocumentSlice<LayerPropertiesState>>{};
  final Map<HeldProperty, DocumentSlice<PropertyState>> properties =
      <HeldProperty, DocumentSlice<PropertyState>>{};

  /// The document's own slices, by their names.
  final Map<String, DocumentSlice<Object>> _own;

  /// The uid of each tree and property in the first answer the comparison found its slice to agree
  /// with: what tells the property a slice was asked for from another that its path, or its
  /// layer's id given out again, has come to name. It is taken from no earlier answer, since the
  /// slice may first be read after its path has come to name another.
  final Map<Object, int> _uids = <Object, int>{};

  /// Every slice the test holds: the document's own, and those that hold an id.
  Iterable<HeldSlice> get all => <HeldSlice>[
    for (final MapEntry<String, DocumentSlice<Object>> own in _own.entries)
      (name: own.key, holding: null, slice: own.value),
    ...holdingAnId,
  ];

  /// The slices that hold an id: a composition's three, and each row, tree and property held. A
  /// round that finds the project replaced closes every one of them.
  Iterable<HeldSlice> get holdingAnId => <HeldSlice>[
    for (final int comp in settings.keys) ...<HeldSlice>[
      (name: 'settings of $comp', holding: comp, slice: settings[comp]!),
      (name: 'layers of $comp', holding: comp, slice: layers[comp]!),
      (name: 'work area of $comp', holding: comp, slice: workAreas[comp]!),
    ],
    for (final MapEntry<Object, DocumentSlice<Object>> held
        in <MapEntry<Object, DocumentSlice<Object>>>[
          ...rows.entries,
          ...trees.entries,
          ...properties.entries,
        ])
      (name: nameOf(held.key), holding: held.key, slice: held.value),
  ];

  /// What the test holds slices of besides the document's own.
  Held get held => Held(
    compositions: settings.keys.toSet(),
    rows: rows.keys.toSet(),
    trees: trees.keys.toSet(),
    properties: properties.keys.toSet(),
  );

  /// Holds a slice of each of [held] that none holds yet, and answers whether there was one.
  bool hold(Held held) {
    bool more = false;
    S listened<S extends DocumentSlice<Object>>(S slice) {
      slice.addListener(_listened);
      more = true;
      return slice;
    }

    for (final int comp in held.compositions.difference(
      settings.keys.toSet(),
    )) {
      final CompositionSlices slices = document.composition(comp);
      settings[comp] = listened(slices.settings);
      layers[comp] = listened(slices.layers);
      workAreas[comp] = listened(slices.workArea);
    }
    for (final HeldRow row in held.rows.difference(rows.keys.toSet())) {
      rows[row] = listened(document.composition(row.comp).layer(row.layer).row);
    }
    for (final HeldTree tree in held.trees.difference(trees.keys.toSet())) {
      trees[tree] = listened(
        document
            .composition(tree.comp)
            .layer(tree.layer)
            .properties(depth: tree.depth),
      );
    }
    for (final HeldProperty property in held.properties.difference(
      properties.keys.toSet(),
    )) {
      properties[property] = listened(
        document
            .composition(property.comp)
            .layer(property.layer)
            .property(property.path),
      );
    }
    return more;
  }

  /// Whether what the slice that holds [holding] holds is gone from [answers]: no answer, or one
  /// of another uid than the first answer the comparison found the slice to agree with.
  bool isGone(Object holding, EngineAnswers answers) {
    switch (holding) {
      case final int comp:
        return !answers.comps.containsKey(comp);
      case final HeldRow row:
        return !answers.rows.containsKey(row);
      default:
        final int? uid = _uidIn(holding, answers);
        return uid == null || (_uids[holding] ?? uid) != uid;
    }
  }

  /// The uid [answers] give the tree or the property [holding], or `null` when they hold none.
  static int? _uidIn(Object holding, EngineAnswers answers) =>
      switch (holding) {
        final HeldTree tree => switch (answers.trees[tree]) {
          final Map<String, Object?> answer => asInt(
            asMap(answer['properties'])['uid'],
          ),
          null => null,
        },
        final HeldProperty property => switch (answers.properties[property]) {
          final Map<String, Object?> answer => asInt(answer['uid']),
          null => null,
        },
        _ => throw ArgumentError.value(holding, 'holding'),
      };

  /// Keeps the uid [answers] give each tree and property whose slice is open, where none is kept
  /// yet: [answers] were just found to agree with every slice, so an open one shows what they give.
  void _recordUids(EngineAnswers answers) {
    for (final MapEntry<Object, DocumentSlice<Object>> held
        in <MapEntry<Object, DocumentSlice<Object>>>[
          ...trees.entries,
          ...properties.entries,
        ]) {
      if (!held.value.isClosed) {
        if (_uidIn(held.key, answers) case final int uid) {
          _uids.putIfAbsent(held.key, () => uid);
        }
      }
    }
  }

  /// Takes [answers], which every slice was just found to agree with: lets go of each slice of
  /// what they no longer hold, which is closed, keeps the uid each other tree and property was
  /// answered with, and holds a slice of everything else they hold, whose uid is kept once a
  /// comparison finds it agreeing. Answers whether it holds a slice it did not before.
  bool holdEverything(EngineAnswers answers) {
    for (final (name: _, :Object? holding, :DocumentSlice<Object> slice)
        in holdingAnId) {
      if (holding != null && slice.isClosed) {
        _letGo(holding);
      }
    }
    _recordUids(answers);
    return hold(
      Held(
        compositions: answers.comps.keys.toSet(),
        rows: answers.rows.keys.toSet(),
        trees: answers.trees.keys.toSet(),
        properties: answers.properties.keys.toSet(),
      ),
    );
  }

  /// Lets go of every slice that holds [holding], and of the uid it was known by.
  void _letGo(Object holding) {
    final List<DocumentSlice<Object>?> held = switch (holding) {
      final int comp => <DocumentSlice<Object>?>[
        settings.remove(comp),
        layers.remove(comp),
        workAreas.remove(comp),
      ],
      final HeldRow row => <DocumentSlice<Object>?>[rows.remove(row)],
      final HeldTree tree => <DocumentSlice<Object>?>[trees.remove(tree)],
      final HeldProperty property => <DocumentSlice<Object>?>[
        properties.remove(property),
      ],
      _ => throw ArgumentError.value(holding, 'holding'),
    };
    for (final DocumentSlice<Object>? slice in held) {
      slice?.removeListener(_listened);
    }
    _uids.remove(holding);
  }

  static void _listened() {}
}

/// Fails unless each slice holds what [answers] say, field by field, naming [moment] and the slice,
/// and each slice of what they no longer hold is closed: every slice that holds an id, when
/// [anotherDocument] says the step replaced the project, as an open does and a save does not. Once
/// they agree, keeps the uid [answers] give each open tree and property held, where none is kept
/// yet, by which a later comparison tells that its path or its layer has come to name another.
void expectEverySliceEquals(
  Slices slices,
  EngineAnswers answers,
  String moment, {
  bool anotherDocument = false,
}) {
  final EffectsDocument document = slices.document;
  void expectThat(Object? actual, Object? expected, String what) =>
      expect(actual, expected, reason: '$moment: $what');
  bool isGone(Object holding) =>
      anotherDocument || slices.isGone(holding, answers);

  for (final (:String name, :Object? holding, :DocumentSlice<Object> slice)
      in slices.all) {
    if (holding != null && isGone(holding)) {
      expect(slice.isClosed, isTrue, reason: '$moment: $name is open');
      continue;
    }
    expect(slice.error.value, isNull, reason: '$moment: $name failed');
    expect(slice.isClosed, isFalse, reason: '$moment: $name is closed');
    expect(slice.value, isNotNull, reason: '$moment: $name has no value');
  }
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
      stateSelectedLayers,
      stateSelectedProperties,
      stateSelectedKeys,
      stateSelectedVertices,
    ),
    'selection of the active composition',
  );
  expectThat(selection.others, <int, CompositionSelection>{
    for (final MapEntry<String, Object?> other in asMap(
      state[stateOtherSelections],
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
    asInts(state[stateProjectSelection]),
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
  // The tick: the engine's count of the active composition's playhead is the project's seconds
  // at 762,048,000,000 for 3 seconds, written here and not read from the library, and the slice
  // makes the same seconds of it.
  if (state['active_comp'] case final int activeComp) {
    expectThat(
      (asDouble(answers.project['time']) * ticksInThreeSeconds / 3).round(),
      asInt(asMap(state['times'])['$activeComp'] ?? 0),
      'the tick: the project\'s seconds are the same moment',
    );
    expectThat(
      playhead.secondsOf(activeComp),
      asDouble(answers.project['time']),
      'playhead seconds',
    );
  }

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

  void expectLayer(LayerState held, Map<String, Object?> row, String where) {
    final Map<String, Object?> switches = asMap(row['switches']);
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

  // Each composition: its figures, its work area and its layers.
  for (final int id in slices.settings.keys) {
    if (isGone(id)) {
      continue;
    }
    final Map<String, Object?> comp = answers.comps[id]!;
    final String of = 'composition $id (${comp['name']})';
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
      expectLayer(
        layers.layers[index],
        row,
        '$of layers[$index] (${row['name']})',
      );
    }
  }

  // Each layer's row, as its composition lists it.
  slices.rows.forEach((HeldRow held, DocumentSlice<LayerState> row) {
    if (!isGone(held)) {
      final Map<String, Object?> line = answers.rows[held]!;
      expectLayer(row.value!, line, '${nameOf(held)} (${line['name']})');
    }
  });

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

  slices.trees.forEach((
    HeldTree tree,
    DocumentSlice<LayerPropertiesState> slice,
  ) {
    if (isGone(tree)) {
      return;
    }
    final String of = nameOf(tree);
    final LayerPropertiesState held = slice.value!;
    final Map<String, Object?> answer = answers.trees[tree]!;
    expectThat(held.time, asDouble(answer['time']), '$of time');
    expectNode(held.root, asMap(answer['properties']), of);
  });

  // The properties.
  slices.properties.forEach((
    HeldProperty heldProperty,
    DocumentSlice<PropertyState> slice,
  ) {
    if (isGone(heldProperty)) {
      return;
    }
    final String name = nameOf(heldProperty);
    final PropertyState held = slice.value!;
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
  });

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

  slices._recordUids(answers);
}

/// Fails unless [after], what the engine answered once a step was taken back by an undo or given
/// again by a redo, is what it answered in [before], at the moment that undo or redo was to bring it
/// back to, naming [moment] and where the two differ. Every answer is held whole, field by field,
/// but for two parts that the engine's history does not hold:
///
/// - the selection, every field of [selectionFields], which an undo and a redo leave as they find
///   it: an undone split leaves none of the layers it made selected and selects again none that
///   were, and its redo selects none of the layers it makes again;
/// - the history's steps ahead of the one it is at, to which an undo adds the step it took back, so
///   the history is held by the step it is at and by its line up to that step.
void expectSameDocument(
  EngineAnswers before,
  EngineAnswers after,
  String moment,
) {
  Map<String, Object?> unselected(Map<String, Object?> answer) =>
      <String, Object?>{
        for (final MapEntry<String, Object?> field in answer.entries)
          if (!selectionFields.contains(field.key)) field.key: field.value,
      };
  List<Object?> lineUpToCurrent(Map<String, Object?> history) => <Object?>[
    for (final Object? state in asList(history['states']))
      if (asMap(state) case {'line': true, 'future': false}) state,
  ];

  expect(
    unselected(after.state),
    unselected(before.state),
    reason: '$moment: the editor\'s state',
  );
  expect(
    unselected(after.project),
    unselected(before.project),
    reason: '$moment: the project',
  );
  expect(after.comps, before.comps, reason: '$moment: the compositions');
  expect(after.trees, before.trees, reason: '$moment: the property trees');
  expect(
    after.properties,
    before.properties,
    reason: '$moment: the properties',
  );
  expect(after.jobs, before.jobs, reason: '$moment: the jobs');
  expect(
    after.history['current'],
    before.history['current'],
    reason: '$moment: the step the history is at',
  );
  expect(
    lineUpToCurrent(after.history),
    lineUpToCurrent(before.history),
    reason: '$moment: the history up to the step it is at',
  );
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

/// Waits until every slice of [slices] equals what the engine, [core], answers of what they hold,
/// and of everything else it lists with [everything], as [expectEverySliceEquals] holds them with
/// [anotherDocument], and answers those answers. Fails naming [moment] once [roundPatience] is up.
Future<EngineAnswers> agreeing(
  Slices slices,
  CraftEngine core,
  String moment, {
  Listing? everything,
  bool anotherDocument = false,
}) async {
  late EngineAnswers answers;
  await eventually(() async {
    answers = await EngineAnswers.ask(
      core,
      slices.held,
      everything: everything,
    );
    expectEverySliceEquals(
      slices,
      answers,
      moment,
      anotherDocument: anotherDocument,
    );
  });
  return answers;
}
