// The named changes a test builds a reply with, each from a recorded one, when the recordings lack
// the reply it needs.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'recorded_engine.dart';

/// What sits at [path] in [json]: each step a key of an object or a place in a list.
Object? at(Object? json, List<Object> path) {
  Object? value = json;
  for (final Object step in path) {
    value = switch ((value, step)) {
      (final Map<String, Object?> object, final String key) => object[key],
      (final List<Object?> list, final int index) => list[index],
      _ => throw TestFailure('nothing is at $path'),
    };
  }
  return value;
}

/// The reply line [line] with the field at [path] given another name, so that the field a read
/// looks for is not there.
String renamed(String line, List<Object> path) =>
    changed(line, (Map<String, Object?> json) {
      final Object? holder = at(json, path.sublist(0, path.length - 1));
      final String key = path.last as String;
      if (holder is! Map<String, Object?> || !holder.containsKey(key)) {
        throw TestFailure('no field is at $path');
      }
      holder['${key}Renamed'] = holder.remove(key);
    });

/// The reply line [line] with the field at [path] set to [value].
String withField(String line, List<Object> path, Object? value) =>
    changed(line, (Map<String, Object?> json) {
      final Object? holder = at(json, path.sublist(0, path.length - 1));
      switch ((holder, path.last)) {
        case (final Map<String, Object?> object, final String key):
          object[key] = value;
        case (final List<Object?> list, final int index):
          list[index] = value;
        default:
          throw TestFailure('nothing can be set at $path');
      }
    });

/// The reply line of a project, [line], saved at [path].
String savedAt(String line, String path) => withField(
  withField(line, <Object>['path'], path),
  <Object>['dirty'],
  false,
);

/// The reply line of a composition, [line], as that of the composition [id]: the same layers under
/// another composition's id.
String asComposition(String line, int id) =>
    withField(line, <Object>['id'], id);

/// The reply line of a composition, [line], as that of the composition after its layers [ids]
/// were taken out of it: what the engine answers a read of the composition made once those
/// layers are no longer part of it.
String withoutLayers(String line, Iterable<int> ids) =>
    changed(line, (Map<String, Object?> json) {
      final List<Object?> layers = json['layers']! as List<Object?>;
      layers.removeWhere(
        (Object? layer) => ids.contains((layer! as Map<String, Object?>)['id']),
      );
    });

/// The reply line of a composition, [line], with [count] layers: the recorded layers over and over,
/// each copy with an id, a place and a name of its own.
String withLayers(String line, int count) =>
    changed(line, (Map<String, Object?> json) {
      final List<Object?> recordedLayers = json['layers']! as List<Object?>;
      json['layers'] = <Object?>[
        for (int index = 0; index < count; index++)
          <String, Object?>{
            ...recordedLayers[index % recordedLayers.length]!
                as Map<String, Object?>,
            'id': 1000 + index,
            'index': index + 1,
            'name': 'Layer ${index + 1}',
          },
      ];
    });

/// The reply line of a layer's property tree, [line], as the engine answers it when asked for
/// [depth] groups: a group at that depth lists no children, and says `truncated` when it has some.
String truncatedAt(String line, int depth) =>
    changed(line, (Map<String, Object?> json) {
      void cut(Map<String, Object?> group, int level) {
        final List<Object?> children = group['children']! as List<Object?>;
        if (level >= depth) {
          if (children.isNotEmpty) {
            group['truncated'] = true;
          }
          group['children'] = <Object?>[];
          return;
        }
        for (final Object? child in children) {
          if (child case final Map<String, Object?> node
              when node.containsKey('children')) {
            cut(node, level + 1);
          }
        }
      }

      cut(json['properties']! as Map<String, Object?>, 0);
    });

/// The reply line of one call cut out of [batch], the reply line of a batch: its entry at [index].
String entryOf(String batch, int index) =>
    jsonEncode((jsonDecode(batch) as List<Object?>)[index]);

/// The reply line of a layer's property tree, [line], as that of the layer [id]: the same tree
/// under another layer's id.
String asLayer(String line, int id) => withField(line, <Object>['id'], id);

/// The reply line of a property, [line], as that of the same property of the layer [id].
String onLayer(String line, int id) => withField(line, <Object>['layer'], id);

/// The reply line of a property, [line], as the engine answers it for a property that has the
/// expression [text]: with what the expression gives, [evaluated], and, when it failed or the
/// engine could not read it, why, [error].
String withExpression(
  String line, {
  required String text,
  required Object? evaluated,
  String? error,
}) => changed(line, (Map<String, Object?> json) {
  json['expression'] = text;
  json['evaluated'] = evaluated;
  if (error != null) {
    json['expressionError'] = error;
  }
});

/// The children of the group at [path] under the root of the property tree [json] holds: `masks`
/// or `effects`.
List<Object?> _childrenOf(Map<String, Object?> json, String path) {
  final Object? root = json['properties'];
  if (root case {'children': final List<Object?> groups}) {
    for (final Object? group in groups) {
      if (group
          case {
            'path': final String found,
            'children': final List<Object?> children,
          }
          when found == path) {
        return children;
      }
    }
  }
  throw TestFailure('the tree holds no group at $path');
}

/// The reply line of a layer's property tree, [line], with a mask named [name] added to its
/// masks: the group the engine writes for a mask the tree was not read deep enough to open, with
/// the mode and the inversion a mask's group holds beside its properties.
String withMask(
  String line, {
  required String name,
  required String mode,
  required bool inverted,
  required int uid,
}) => changed(line, (Map<String, Object?> json) {
  final List<Object?> masks = _childrenOf(json, 'masks');
  masks.add(<String, Object?>{
    'children': <Object?>[],
    'enabled': true,
    'mask': <String, Object?>{'mode': mode, 'inverted': inverted},
    'match': 'mask',
    'name': name,
    // The engine names the first of its kind by its match id, and each one after by its number.
    'path': masks.isEmpty ? 'masks/mask' : 'masks/mask#${masks.length + 1}',
    'truncated': true,
    'uid': uid,
  });
});

/// The reply line of a layer's property tree, [line], with an instance named [name] of the
/// effect [effect] added to its effects: the group the engine writes for an effect the tree was
/// not read deep enough to open, with the effect's id a group of that kind holds.
String withEffect(
  String line, {
  required String effect,
  required String name,
  required int uid,
}) => changed(line, (Map<String, Object?> json) {
  final List<Object?> effects = _childrenOf(json, 'effects');
  effects.add(<String, Object?>{
    'children': <Object?>[],
    'effect': effect,
    'enabled': true,
    'match': effect,
    'name': name,
    // An effect's id holds a dot, so the engine names its group by its place.
    'path': 'effects/#${effects.length + 1}',
    'truncated': true,
    'uid': uid,
  });
});

/// The reply line of a history, [line], as the engine answers it after a call that made a step:
/// one more state, [id], labelled [label], made from the state the history stood at, and the one
/// it stands at now, as the engine lists a new state on the line.
String withStepOnTop(
  String line, {
  required String id,
  String label = 'Step',
}) => changed(line, (Map<String, Object?> json) {
  final List<Object?> states = json['states']! as List<Object?>;
  final Object? from = json['current'];
  for (final Object? state in states) {
    (state! as Map<String, Object?>)['current'] = false;
  }
  final int index = states.length;
  states.add(<String, Object?>{
    'current': true,
    'depth': 0,
    'future': false,
    'id': id,
    'index': index,
    'label': label,
    'line': true,
    'parent': from,
  });
  json['current'] = index;
});

/// The reply line of a state, [line], as the state of an editor with the composition [comp]
/// open: it stands active, and it is the only composition open.
String withActiveComposition(String line, int comp) =>
    changed(line, (Map<String, Object?> json) {
      final Map<String, Object?> state = json['state']! as Map<String, Object?>;
      state['active_comp'] = comp;
      state['open_comps'] = <Object?>[comp];
    });

/// The reply line of a state, [line], as the state with the playhead of the composition [comp]
/// standing at [ticks] engine ticks.
String withPlayhead(String line, {required int comp, required int ticks}) =>
    withField(line, <Object>['state', 'times', '$comp'], ticks);

/// The reply line of a project, [line], as one that holds one composition and holds it open:
/// the composition it records first is its only item, under the id [comp], [width] by [height]
/// pixels, [frameRate] frames a second and [duration] seconds long, and the active composition.
String asProjectWithOneOpen(
  String line, {
  required int comp,
  required int width,
  required int height,
  required double frameRate,
  required double duration,
}) => changed(line, (Map<String, Object?> json) {
  final Map<String, Object?> recorded = (json['items']! as List<Object?>)
      .cast<Map<String, Object?>>()
      .firstWhere((Map<String, Object?> item) => item['type'] == 'Composition');
  json['items'] = <Object?>[
    <String, Object?>{
      ...recorded,
      'id': comp,
      'size': <int>[width, height],
      'frameRate': frameRate,
      'duration': duration,
    },
  ];
  json['activeComp'] = comp;
});

/// The reply line of a project, [line], as one the engine has taken [steps] steps on: dirty
/// when it stands any steps from where it opened, clean at none.
String withStepsTaken(String line, int steps) =>
    withField(line, <Object>['dirty'], steps > 0);

/// The reply line of a composition, [line], as the composition of [width] by [height] pixels,
/// [frameRate] frames a second and [duration] seconds long.
String withFigures(
  String line, {
  required int width,
  required int height,
  required double frameRate,
  required double duration,
}) => changed(line, (Map<String, Object?> json) {
  json['width'] = width;
  json['height'] = height;
  json['frameRate'] = frameRate;
  json['duration'] = duration;
});
