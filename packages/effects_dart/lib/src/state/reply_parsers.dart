// What the document's values are made of, of each read's reply. The parent's surface describes every
// field read here, and each is read through the reply's generated view, so one the surface comes to
// name another way no longer compiles here. A test reads every one from a reply the engine really
// gave.

import 'dart:convert';

import 'package:dart_craft/dart_craft.dart';

import '../generated/read_replies.dart';
import '../reply_shape.dart';
import 'composition_values.dart';
import 'editor_values.dart';
import 'history_values.dart';
import 'jobs_values.dart';
import 'project_values.dart';
import 'property_values.dart';
import 'reply_value.dart';
import 'reply_views.dart';

/// The engine's word for the type of an item that is a composition.
const String _compositionType = 'Composition';

/// What a read of the jobs holds: which tasks run, and which have finished and been applied.
final class JobsAnswer {
  /// The jobs with [running] under way and [finished] done.
  const JobsAnswer({required this.running, required this.finished});

  /// The tasks that run.
  final List<EngineTask> running;

  /// The tasks that have finished, each landed in the engine's document by the time it was listed.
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
    required this.ids,
  });

  /// The history as the document's `history` slice holds it: one parse of the engine's reply
  /// serves the slice and whoever reads where the history stands.
  final HistoryState state;

  /// The engine's id of each state, in the order of [state]'s steps: what the engine's jump to a
  /// state names it by.
  final List<String> ids;

  /// How many states the history lists.
  final int states;

  /// The id of the state the document is in: what a call names as the state it expects the history
  /// to stand at.
  ///
  /// The engine gives a state a new id when a call folds into it, and never gives an id to another
  /// state, so two reads that answer one id found the document in the one state.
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
JobsAnswer readJobs(JobsListReply reply) => JobsAnswer(
  running: reply.running.each(
    (JobsListReplyRunningItem task) => EngineTask(
      id: task.id,
      kind: task.kind,
      label: task.label,
      done: task.done.integer,
      total: task.total.integer,
      fraction: task.fraction?.number,
      cancellable: task.cancellable,
      message: task.message,
    ),
  ),
  finished: reply.finished.each(
    (JobsListReplyFinishedItem task) => FinishedTask(
      id: task.id,
      kind: task.kind,
      label: task.label,
      status: task.status,
      message: task.message,
      seconds: task.seconds.number,
      result: task.result.json,
    ),
  ),
);

/// The identity of the project a read of the state answered.
///
/// The engine's host answers it beside every read of the state, and without it no id can be told
/// to belong to one project, so a reply that holds none is refused in words that say whose part it
/// is: a transport an app stands in must pass on what the engine answered.
int _projectEpoch(ReplyNumber epoch) {
  if (!epoch.reply.isAbsent) {
    return epoch.integer;
  }
  final InternalErrorException missing = answeredBadly(
    epoch.reply.read,
    epoch.reply.value,
    'a whole number',
    field: epoch.reply.path,
  );
  final String words =
      '${missing.message}; a transport must pass on the engine\'s project '
      'identity, which it answers with every read of the state';
  throw InternalErrorException(words, message: words);
}

/// Reads the reply of the editor's state.
StateAnswer readState(GetStateReply reply) {
  final GetStateReplyState state = reply.state;
  final int? active = state.activeComp?.integer;
  return StateAnswer(
    active: ActiveCompositionState(
      active: active,
      open: state.openComps.each(_whole),
      recent: state.recentComps.each(_whole),
    ),
    selection: SelectionState(
      active: _selection(
        layers: state.selectedLayers.each(_whole),
        properties: state.selectedProps,
        keys: state.selectedKeys.each(
          (GetStateReplyStateSelectedKeysItem key) =>
              _keyReference(key.layer, key.prop, key.time),
        ),
        vertices: state.selectedVertices.each(
          (GetStateReplyStateSelectedVerticesItem vertex) =>
              _vertexReference(vertex.layer, vertex.mask, vertex.index),
        ),
      ),
      others: state.compSelections.byId(
        (GetStateReplyStateCompSelectionsEntry selection) => _selection(
          layers: selection.layers.each(_whole),
          properties: selection.props,
          keys: selection.keys.each(
            (GetStateReplyStateCompSelectionsEntryKeysItem key) =>
                _keyReference(key.layer, key.prop, key.time),
          ),
          vertices: selection.vertices.each(
            (GetStateReplyStateCompSelectionsEntryVerticesItem vertex) =>
                _vertexReference(vertex.layer, vertex.mask, vertex.index),
          ),
        ),
      ),
      projectItems: state.projectSelection.each(_whole),
    ),
    playhead: PlayheadState(
      composition: active,
      times: state.times.byId(_whole),
    ),
    projectEpoch: _projectEpoch(reply.projectEpoch),
  );
}

/// Reads the reply of the history.
///
/// A state is named by its `index` among the states the reply lists, as `current` and each
/// state's `parent` name one.
HistoryAnswer readHistory(HistoryReply reply) {
  final List<HistoryReplyStatesItem> states = reply.states.each(
    (HistoryReplyStatesItem state) => state,
  );
  HistoryReplyStatesItem stateAt(ReplyNumber index) {
    final int wanted = index.integer;
    for (final HistoryReplyStatesItem state in states) {
      if (state.index.integer == wanted) {
        return state;
      }
    }
    throw answeredBadly(
      index.reply.read,
      index.reply.value,
      'the index of a state the history lists',
      field: index.reply.path,
    );
  }

  final HistoryReplyStatesItem current = stateAt(reply.current);
  final ReplyNumber? parent = current.parent;
  return HistoryAnswer(
    states: states.length,
    current: current.id,
    previous: parent == null ? null : stateAt(parent).id,
    state: HistoryState(
      steps: List<HistoryStep>.unmodifiable(<HistoryStep>[
        for (final HistoryReplyStatesItem state in states)
          HistoryStep(
            label: state.label,
            depth: state.depth.integer,
            isCurrent: state.current,
            isFuture: state.future,
          ),
      ]),
      current: states.indexOf(current),
      branches: reply.branches.integer,
    ),
    ids: List<String>.unmodifiable(<String>[
      for (final HistoryReplyStatesItem state in states) state.id,
    ]),
  );
}

/// Reads the reply of the project.
ProjectAnswer readProject(GetProjectReply reply) {
  final List<_Item> items = reply.items.each(_item);
  return ProjectAnswer(
    project: ProjectState(
      path: reply.path,
      dirty: reply.dirty,
      bitDepth: reply.bitDepth,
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
    projectEpoch: _projectEpoch(reply.projectEpoch),
  );
}

/// Reads the reply of a composition.
CompositionAnswer readComposition(GetCompReply reply) => CompositionAnswer(
  id: reply.id.integer,
  settings: CompositionState(
    width: reply.width.integer,
    height: reply.height.integer,
    frameRate: reply.frameRate.number,
    duration: reply.duration.number,
    background: _colour(reply.background),
    resolution: reply.resolution,
  ),
  layers: CompositionLayers(reply.layers.each(_layer)),
  workArea: _workArea(reply.workArea),
);

/// Reads the reply of a layer's property tree.
LayerPropertiesState readLayerProperties(GetLayerReply reply) =>
    LayerPropertiesState(_node(reply.properties), time: reply.time.number);

/// Reads the reply of a property.
PropertyState readProperty(GetPropertyReply reply) {
  final String type = reply.type_;
  return PropertyState(
    uid: reply.uid.integer,
    type: type,
    value: _valueOfType(reply.value, type),
    animated: reply.animated,
    keys: reply.keys.each(
      (GetPropertyReplyKeysItem key) => PropertyKeyframe(
        time: key.time.number,
        value: _valueOfType(key.value, type),
        inInterpolation: key.in_,
        outInterpolation: key.out,
        compTime: key.compTime.number,
        layerTime: key.layerTime.number,
        warning: key.warning.orNull,
      ),
    ),
    expression: reply.expression,
    time: reply.time.number,
    // The engine answers what an expression gives only for a property that has one, and why it
    // failed only when it did. What it gives is of the property's own type, which the surface
    // describes from the numbers its corpus came to, so any JSON is taken.
    evaluated: reply.evaluated.orNull?.json,
    expressionError: reply.expressionError.orNull,
  );
}

/// The advice [advised], the `warning` of what the engine answers a call on one keyframe, says about
/// it: the engine's own words when it answers the advice in words; `null` when it says none, holding
/// the key back or holding it as JSON's `null`; and, for a warning of any other shape, this
/// package's own words naming the value as it came.
///
/// The warning is advice about a call the engine completed, not that call's own answer: what the
/// engine did is read to its shape as ever, and an advice of a shape this package does not read
/// turns none of it into a refusal. It is told, never dropped silently, so the caller always
/// knows what the engine gave.
String? readKeyframeWarning(ReplyValue? advised) {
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
  if (value.isAbsent) {
    return value.json;
  }
  return switch (type) {
    'vec2' => value.exactly(2, _numberAsWritten, 'a list of two numbers'),
    'vec3' => value.exactly(3, _numberAsWritten, 'a list of three numbers'),
    'color' => value.exactly(4, _numberAsWritten, 'a list of four numbers'),
    _ => value.json,
  };
}

/// The number [value] must be, as the reply writes it.
Object? _numberAsWritten(ReplyValue value) {
  value.number;
  return value.json;
}

int _whole(ReplyNumber value) => value.integer;

double _number(ReplyNumber value) => value.number;

/// One composition's selection, of its [layers] and the three lists beside them: the active
/// composition's lie in the state itself, and each other composition's in an object of its own.
CompositionSelection _selection({
  required List<int> layers,
  required ReplyList<ReplyList<ReplyNumber>> properties,
  required List<KeyReference> keys,
  required List<VertexReference> vertices,
}) => CompositionSelection(
  layers: layers,
  properties: properties.each((ReplyList<ReplyNumber> pair) {
    final List<int> ids = pair.exactly(
      2,
      _whole,
      'a layer id and a property uid',
    );
    return PropertyReference(layer: ids[0], uid: ids[1]);
  }),
  keys: keys,
  vertices: vertices,
);

KeyReference _keyReference(
  ReplyNumber layer,
  ReplyNumber property,
  ReplyNumber ticks,
) => KeyReference(
  layer: layer.integer,
  property: property.integer,
  ticks: ticks.integer,
);

VertexReference _vertexReference(
  ReplyNumber layer,
  ReplyNumber mask,
  ReplyNumber index,
) => VertexReference(
  layer: layer.integer,
  mask: mask.integer,
  index: index.integer,
);

/// An item of the project, with the reply it was read from.
typedef _Item = ({ProjectItem item, GetProjectReplyItemsItem reply});

_Item _item(GetProjectReplyItemsItem item) => (
  item: ProjectItem(
    id: item.id.integer,
    name: item.name,
    type: item.type_,
    label: item.label,
    missing: item.missing,
    parent: item.parent?.integer,
    size: switch (item.size.orNull) {
      null => null,
      final ReplyList<ReplyNumber> size => _size(size),
    },
    duration: item.duration.orNull?.number,
    frameRate: item.frameRate.orNull?.number,
    layerCount: item.layers.orNull?.integer,
  ),
  reply: item,
);

/// A composition as the project lists it, which holds every figure an item may leave out.
CompositionSummary _composition(GetProjectReplyItemsItem item) =>
    CompositionSummary(
      id: item.id.integer,
      name: item.name,
      size: _size(item.size.orRefused),
      duration: item.duration.orRefused.number,
      frameRate: item.frameRate.orRefused.number,
      layerCount: item.layers.orRefused.integer,
    );

ItemSize _size(ReplyList<ReplyNumber> size) {
  final List<int> sides = size.exactly(2, _whole, 'a width and a height');
  return ItemSize(sides[0], sides[1]);
}

RgbColor _colour(ReplyList<ReplyNumber> colour) {
  final List<double> channels = colour.exactly(
    3,
    _number,
    'a red, a green and a blue',
  );
  return RgbColor(channels[0], channels[1], channels[2]);
}

WorkArea _workArea(ReplyList<ReplyNumber> workArea) {
  final List<double> ends = workArea.exactly(2, _number, 'a start and an end');
  return WorkArea(start: ends[0], end: ends[1]);
}

LayerState _layer(GetCompReplyLayersItem layer) {
  final GetCompReplyLayersItemSwitches switches = layer.switches;
  final GetCompReplyLayersItemTrackMatte? matte = layer.trackMatte;
  return LayerState(
    id: layer.id.integer,
    index: layer.index.integer,
    name: layer.name,
    type: layer.type_,
    label: layer.label,
    inPoint: layer.in_.number,
    outPoint: layer.out.number,
    start: layer.start.number,
    stretch: layer.stretch.number,
    blendMode: layer.blendMode,
    parent: layer.parent?.integer,
    trackMatte: matte == null
        ? null
        : TrackMatte(layer: matte.layer.integer, kind: matte.kind),
    switches: LayerSwitches(
      video: switches.video,
      audio: switches.audio,
      solo: switches.solo,
      locked: switches.locked,
      shy: switches.shy,
      collapse: switches.collapse,
      quality: switches.quality,
      sampling: switches.sampling,
      effects: switches.effects,
      frameBlend: switches.frameBlend,
      motionBlur: switches.motionBlur,
      adjustment: switches.adjustment,
      threeD: switches.threeD,
      guide: switches.guide,
    ),
  );
}

/// One node of a property tree: a group when it lists children, a property otherwise.
PropertyNode _node(GetLayerReplyProperties node) {
  final ReplyList<GetLayerReplyProperties>? children = node.children.orNull;
  final bool group = children != null;
  final String? type = group ? null : node.type_.orRefused;
  return PropertyNode(
    path: node.path,
    name: node.name,
    match: node.match,
    uid: node.uid.integer,
    type: type,
    value: group ? null : _valueOfType(node.value.orRefused, type),
    keys:
        node.keys.orNull?.each(
          (GetLayerReplyPropertiesKeysItem key) => PropertyKey(
            time: key.time.number,
            value: _valueOfType(key.value, type),
            inInterpolation: key.in_,
            outInterpolation: key.out,
          ),
        ) ??
        const <PropertyKey>[],
    options:
        node.options.orNull?.each(
          (GetLayerReplyPropertiesOptionsItem option) =>
              PropertyOption(value: option.value.json, label: option.label),
        ) ??
        const <PropertyOption>[],
    expression: node.expression.orNull,
    children: children?.each(_node),
    enabled: group ? node.enabled.orRefused : null,
    mask: switch (node.mask.orNull) {
      null => null,
      final GetLayerReplyPropertiesMask mask => PropertyMask(
        mode: mask.mode,
        inverted: mask.inverted,
      ),
    },
    effect: node.effect.orNull,
    truncated: node.truncated.orNull ?? false,
  );
}
