// What each read's reply holds, field by field. The parent's surface carries no reply shapes, so
// the fields are named here by hand, each once, and a test reads every one of them from a reply
// the engine really gave.

import 'dart:convert';

import 'package:dart_craft/dart_craft.dart';

import '../reply_shape.dart';
import 'composition_values.dart';
import 'editor_values.dart';
import 'history_values.dart';
import 'jobs_values.dart';
import 'project_values.dart';
import 'property_values.dart';
import 'reply_value.dart';

/// The engine's word for the type of an item that is a composition.
const String _compositionType = 'Composition';

/// What a read of the jobs holds: which tasks run, and which have finished and been applied.
final class JobsAnswer {
  /// The jobs with [running] under way and [finished] done.
  const JobsAnswer({required this.running, required this.finished});

  /// The tasks that run.
  final List<EngineTask> running;

  /// The tasks that have finished, which the read that lists one has applied to the document.
  final List<FinishedTask> finished;

  /// The ids of the tasks that run.
  List<String> get runningIds => <String>[
    for (final EngineTask task in running) task.id,
  ];

  /// The ids of the tasks that have finished.
  List<String> get finishedIds => <String>[
    for (final FinishedTask task in finished) task.id,
  ];
}

/// What a read of the editor's state holds: one value for each slice it backs.
final class StateAnswer {
  /// The state of [active], [selection] and [playhead].
  const StateAnswer({
    required this.active,
    required this.selection,
    required this.playhead,
    required this.projectEpoch,
  });

  /// The active composition and the open ones.
  final ActiveCompositionState active;

  /// What is selected.
  final SelectionState selection;

  /// Where the playhead is.
  final PlayheadState playhead;

  /// The identity of the project the reply describes, which the engine's host answers with every
  /// read of the state and which takes a new value each time the project is replaced.
  final int projectEpoch;
}

/// What a read of the history holds, as far as the document reads it.
final class HistoryAnswer {
  /// The history of [states] states, which stands at the state [current], made from [previous],
  /// and which the document's `history` slice holds as [state].
  const HistoryAnswer({
    required this.states,
    required this.current,
    required this.previous,
    required this.state,
    required this.indexes,
  });

  /// The history as the document's `history` slice holds it: one parse of the engine's reply
  /// serves the slice and whoever reads where the history stands.
  final HistoryState state;

  /// The engine's index of each state, in the order of [state]'s steps: what the engine's jump to
  /// a state names it by. An index names a state only as the read that answered it found the
  /// history, so it is used for the call made right after that read, and never kept.
  final List<int> indexes;

  /// How many states the history lists.
  final int states;

  /// The id of the state the document is in.
  ///
  /// The engine gives a state a new id when a call folds into it, and may give an id to another
  /// state once the state that held it is gone, so an id names a state only while that state is in
  /// the history.
  final String current;

  /// The id of the state [current] was made from, which one undo goes back to, or `null` when
  /// [current] is the history's first.
  final String? previous;
}

/// What a read of the project holds: one value for each slice it backs.
final class ProjectAnswer {
  /// The project with its [compositions].
  const ProjectAnswer({
    required this.project,
    required this.compositions,
    required this.projectEpoch,
  });

  /// The project and its items.
  final ProjectState project;

  /// The project's compositions.
  final CompositionsState compositions;

  /// The identity of the project the reply describes, as [StateAnswer.projectEpoch] says.
  final int projectEpoch;
}

/// What a read of a composition holds: its id, and one value for each slice it backs.
final class CompositionAnswer {
  /// The composition [id] of [settings], [layers] and [workArea].
  const CompositionAnswer({
    required this.id,
    required this.settings,
    required this.layers,
    required this.workArea,
  });

  /// The composition's id.
  final int id;

  /// The composition's own figures.
  final CompositionState settings;

  /// The composition's layers.
  final CompositionLayers layers;

  /// The composition's work area.
  final WorkArea workArea;
}

/// Reads the reply of the jobs listing.
JobsAnswer readJobs(ReplyValue reply) => JobsAnswer(
  running: reply['running'].each(
    (ReplyValue task) => EngineTask(
      id: task['id'].text,
      kind: task['kind'].text,
      label: task['label'].text,
      done: task['done'].integer,
      total: task['total'].integer,
      fraction: task['fraction'].isNull ? null : task['fraction'].number,
      cancellable: task['cancellable'].flag,
      message: task['message'].text,
    ),
  ),
  finished: reply['finished'].each(
    (ReplyValue task) => FinishedTask(
      id: task['id'].text,
      kind: task['kind'].text,
      label: task['label'].text,
      status: task['status'].text,
      message: task['message'].text,
      seconds: task['seconds'].number,
      result: task['result'].json,
    ),
  ),
);

/// The identity of the project a read of the state answered.
///
/// The engine's host answers it beside every read of the state, and without it no id can be told
/// to belong to one project, so a reply that holds none is refused in words that say whose part it
/// is: a transport an app stands in must pass on what the engine answered.
int _projectEpoch(ReplyValue reply) {
  final ReplyValue? epoch = reply.optional('projectEpoch');
  if (epoch != null) {
    return epoch.integer;
  }
  final InternalErrorException missing = answeredBadly(
    reply.read,
    absentFromReply,
    'a whole number',
    field: 'projectEpoch',
  );
  final String words =
      '${missing.message}; a transport must pass on the engine\'s project '
      'identity, which it answers with every read of the state';
  throw InternalErrorException(words, message: words);
}

/// Reads the reply of the editor's state.
StateAnswer readState(ReplyValue reply) {
  final ReplyValue state = reply['state'];
  final int? active = state['active_comp'].integerOrNull;
  return StateAnswer(
    active: ActiveCompositionState(
      active: active,
      open: state['open_comps'].each(_integer),
      recent: state['recent_comps'].each(_integer),
    ),
    selection: SelectionState(
      active: _selection(
        state,
        layers: 'selected_layers',
        properties: 'selected_props',
        keys: 'selected_keys',
        vertices: 'selected_vertices',
      ),
      others: state['comp_selections'].byId(
        (ReplyValue selection) => _selection(
          selection,
          layers: 'layers',
          properties: 'props',
          keys: 'keys',
          vertices: 'vertices',
        ),
      ),
      projectItems: state['project_selection'].each(_integer),
    ),
    playhead: PlayheadState(
      composition: active,
      times: state['times'].byId(_integer),
    ),
    projectEpoch: _projectEpoch(reply),
  );
}

/// Reads the reply of the history.
///
/// A state is named by its `index` among the states the reply lists, as `current` and each
/// state's `parent` name one.
HistoryAnswer readHistory(ReplyValue reply) {
  final List<ReplyValue> states = reply['states'].each(
    (ReplyValue state) => state,
  );
  ReplyValue stateAt(ReplyValue index) {
    final int wanted = index.integer;
    for (final ReplyValue state in states) {
      if (state['index'].integer == wanted) {
        return state;
      }
    }
    throw answeredBadly(
      index.read,
      index.value,
      'the index of a state the history lists',
      field: index.path,
    );
  }

  final ReplyValue current = stateAt(reply['current']);
  final ReplyValue parent = current['parent'];
  return HistoryAnswer(
    states: states.length,
    current: current['id'].text,
    previous: parent.isNull ? null : stateAt(parent)['id'].text,
    state: HistoryState(
      steps: List<HistoryStep>.unmodifiable(<HistoryStep>[
        for (final ReplyValue state in states)
          HistoryStep(
            label: state['label'].text,
            depth: state['depth'].integer,
            isCurrent: state['current'].flag,
            isFuture: state['future'].flag,
          ),
      ]),
      current: states.indexOf(current),
      branches: reply['branches'].integer,
    ),
    indexes: List<int>.unmodifiable(<int>[
      for (final ReplyValue state in states) state['index'].integer,
    ]),
  );
}

/// Reads the reply of the project.
ProjectAnswer readProject(ReplyValue reply) {
  final List<_Item> items = reply['items'].each(_item);
  return ProjectAnswer(
    project: ProjectState(
      path: reply['path'].textOrNull,
      dirty: reply['dirty'].flag,
      bitDepth: reply['bitDepth'].text,
      items: List<ProjectItem>.unmodifiable(
        items.map((_Item item) => item.item),
      ),
    ),
    compositions: CompositionsState(
      List<CompositionSummary>.unmodifiable(<CompositionSummary>[
        for (final _Item item in items)
          if (item.item.type == _compositionType) _composition(item.reply),
      ]),
    ),
    projectEpoch: _projectEpoch(reply),
  );
}

/// Reads the reply of a composition.
CompositionAnswer readComposition(ReplyValue reply) => CompositionAnswer(
  id: reply['id'].integer,
  settings: CompositionState(
    width: reply['width'].integer,
    height: reply['height'].integer,
    frameRate: reply['frameRate'].number,
    duration: reply['duration'].number,
    background: _colour(reply['background']),
    resolution: reply['resolution'].text,
  ),
  layers: CompositionLayers(reply['layers'].each(_layer)),
  workArea: _workArea(reply['workArea']),
);

/// Reads the reply of a layer's property tree.
LayerPropertiesState readLayerProperties(ReplyValue reply) =>
    LayerPropertiesState(
      _node(reply['properties']),
      time: reply['time'].number,
    );

/// Reads the reply of a property.
PropertyState readProperty(ReplyValue reply) {
  final String type = reply['type'].text;
  return PropertyState(
    uid: reply['uid'].integer,
    type: type,
    value: _valueOfType(reply['value'], type),
    animated: reply['animated'].flag,
    keys: reply['keys'].each(
      (ReplyValue key) => PropertyKeyframe(
        time: key['time'].number,
        value: _valueOfType(key['value'], type),
        inInterpolation: key['in'].text,
        outInterpolation: key['out'].text,
        compTime: key['compTime'].number,
        layerTime: key['layerTime'].number,
        warning: readKeyframeWarning(key),
      ),
    ),
    expression: reply['expression'].textOrNull,
    time: reply['time'].number,
    // The engine answers what an expression gives only for a property that has one, and why it
    // failed only when it did.
    evaluated: reply.optional('evaluated')?.json,
    expressionError: reply.optional('expressionError')?.text,
  );
}

/// The advice [keyframe]'s reply, an account of one keyframe, says about it: the engine's own
/// words when it answers the advice in words; `null` when it says none, holding the key back or
/// holding it as JSON's `null`; and, for a warning of any other shape, this package's own words
/// naming the value as it came.
///
/// The warning is advice about a call the engine completed, not that call's own answer: what the
/// engine did is read to its shape as ever, and an advice of a shape this package does not read
/// turns none of it into a refusal. It is told, never dropped silently, so the caller always
/// knows what the engine gave.
String? readKeyframeWarning(ReplyValue keyframe) {
  final ReplyValue? advised = keyframe.optional('warning');
  if (advised == null || advised.isNull) {
    return null;
  }
  return switch (advised.value) {
    final String words => words,
    final Object? came =>
      'The engine gave a warning this package does not read: ${_asItCame(came)}',
  };
}

/// [came] as JSON where JSON can say it, and as Dart writes it where it cannot (a number that is
/// not finite, anywhere in it): telling the advice must never fail the call it is about.
String _asItCame(Object? came) {
  try {
    return jsonEncode(came);
  } on JsonUnsupportedObjectError {
    return '$came';
  }
}

/// The value of a property the engine calls [type], which is `null` for a group's: a vector or a
/// colour is a list of as many numbers as it has parts, and any other value is the JSON it is.
Object? _valueOfType(ReplyValue value, String? type) {
  // A field that is not there is refused as absent, before it is weighed against any type.
  if (identical(value.value, absentFromReply)) {
    return value.json;
  }
  return switch (type) {
    'vec2' => _exactly(value, 2, _numberAsWritten, 'a list of two numbers'),
    'vec3' => _exactly(value, 3, _numberAsWritten, 'a list of three numbers'),
    'color' => _exactly(value, 4, _numberAsWritten, 'a list of four numbers'),
    _ => value.json,
  };
}

/// The number [value] must be, as the reply writes it.
Object? _numberAsWritten(ReplyValue value) {
  value.number;
  return value.json;
}

int _integer(ReplyValue value) => value.integer;

double _number(ReplyValue value) => value.number;

/// The [count] numbers [value] must list, or the refusal of a list of any other length.
List<T> _exactly<T>(
  ReplyValue value,
  int count,
  T Function(ReplyValue item) item,
  String expected,
) {
  final List<T> items = value.each(item);
  return items.length == count
      ? items
      : throw answeredBadly(
          value.read,
          value.value,
          expected,
          field: value.path,
        );
}

/// One composition's selection, read from the fields of [holder] that have the given names: the
/// active composition's lie in the state itself, and each other composition's in an object of its
/// own.
CompositionSelection _selection(
  ReplyValue holder, {
  required String layers,
  required String properties,
  required String keys,
  required String vertices,
}) => CompositionSelection(
  layers: holder[layers].each(_integer),
  properties: holder[properties].each((ReplyValue pair) {
    final List<int> ids = _exactly(
      pair,
      2,
      _integer,
      'a layer id and a property uid',
    );
    return PropertyReference(layer: ids[0], uid: ids[1]);
  }),
  keys: holder[keys].each(
    (ReplyValue key) => KeyReference(
      layer: key['layer'].integer,
      property: key['prop'].integer,
      ticks: key['time'].integer,
    ),
  ),
  vertices: holder[vertices].each(
    (ReplyValue vertex) => VertexReference(
      layer: vertex['layer'].integer,
      mask: vertex['mask'].integer,
      index: vertex['index'].integer,
    ),
  ),
);

/// An item of the project, with the reply it was read from.
typedef _Item = ({ProjectItem item, ReplyValue reply});

_Item _item(ReplyValue item) => (
  item: ProjectItem(
    id: item['id'].integer,
    name: item['name'].text,
    type: item['type'].text,
    label: item['label'].text,
    missing: item['missing'].flag,
    parent: item['parent'].integerOrNull,
    size: switch (item.optional('size')) {
      null => null,
      final ReplyValue size => _size(size),
    },
    duration: item.optional('duration')?.number,
    frameRate: item.optional('frameRate')?.number,
    layerCount: item.optional('layers')?.integer,
  ),
  reply: item,
);

/// A composition as the project lists it, which holds every figure an item may leave out.
CompositionSummary _composition(ReplyValue item) => CompositionSummary(
  id: item['id'].integer,
  name: item['name'].text,
  size: _size(item['size']),
  duration: item['duration'].number,
  frameRate: item['frameRate'].number,
  layerCount: item['layers'].integer,
);

ItemSize _size(ReplyValue size) {
  final List<int> sides = _exactly(size, 2, _integer, 'a width and a height');
  return ItemSize(sides[0], sides[1]);
}

RgbColor _colour(ReplyValue colour) {
  final List<double> channels = _exactly(
    colour,
    3,
    _number,
    'a red, a green and a blue',
  );
  return RgbColor(channels[0], channels[1], channels[2]);
}

WorkArea _workArea(ReplyValue workArea) {
  final List<double> ends = _exactly(
    workArea,
    2,
    _number,
    'a start and an end',
  );
  return WorkArea(start: ends[0], end: ends[1]);
}

LayerState _layer(ReplyValue layer) {
  final ReplyValue switches = layer['switches'];
  final ReplyValue matte = layer['trackMatte'];
  return LayerState(
    id: layer['id'].integer,
    index: layer['index'].integer,
    name: layer['name'].text,
    type: layer['type'].text,
    label: layer['label'].text,
    inPoint: layer['in'].number,
    outPoint: layer['out'].number,
    start: layer['start'].number,
    stretch: layer['stretch'].number,
    blendMode: layer['blendMode'].text,
    parent: layer['parent'].integerOrNull,
    trackMatte: matte.isNull
        ? null
        : TrackMatte(layer: matte['layer'].integer, kind: matte['kind'].text),
    switches: LayerSwitches(
      video: switches['video'].flag,
      audio: switches['audio'].flag,
      solo: switches['solo'].flag,
      locked: switches['locked'].flag,
      shy: switches['shy'].flag,
      collapse: switches['collapse'].flag,
      quality: switches['quality'].text,
      sampling: switches['sampling'].text,
      effects: switches['effects'].flag,
      frameBlend: switches['frame_blend'].text,
      motionBlur: switches['motion_blur'].flag,
      adjustment: switches['adjustment'].flag,
      threeD: switches['three_d'].flag,
      guide: switches['guide'].flag,
    ),
  );
}

/// One node of a property tree: a group when it lists children, a property otherwise.
PropertyNode _node(ReplyValue node) {
  final ReplyValue? children = node.optional('children');
  final bool group = children != null;
  final String? type = group ? null : node['type'].text;
  return PropertyNode(
    path: node['path'].text,
    name: node['name'].text,
    match: node['match'].text,
    uid: node['uid'].integer,
    type: type,
    value: group ? null : _valueOfType(node['value'], type),
    keys:
        node
            .optional('keys')
            ?.each(
              (ReplyValue key) => PropertyKey(
                time: key['time'].number,
                value: _valueOfType(key['value'], type),
                inInterpolation: key['in'].text,
                outInterpolation: key['out'].text,
              ),
            ) ??
        const <PropertyKey>[],
    options:
        node
            .optional('options')
            ?.each(
              (ReplyValue option) => PropertyOption(
                value: option['value'].json,
                label: option['label'].text,
              ),
            ) ??
        const <PropertyOption>[],
    expression: node.optional('expression')?.text,
    children: children?.each(_node),
    enabled: group ? node['enabled'].flag : null,
    mask: switch (node.optional('mask')) {
      null => null,
      final ReplyValue mask => PropertyMask(
        mode: mask['mode'].text,
        inverted: mask['inverted'].flag,
      ),
    },
    effect: node.optional('effect')?.text,
    truncated: node.optional('truncated')?.flag ?? false,
  );
}
