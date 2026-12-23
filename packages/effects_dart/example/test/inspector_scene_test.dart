// The scene that stands in for the engine under the inspector, held to the engine: each call the
// session recorded is made again, and has to be answered, refused, kept in the history and read as
// the engine answered it.

import 'dart:convert';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/recorded_session.dart' as support;
import '../../test/support/sent_params.dart';
import '../integration_test/recorded_commands.dart' show Refusal;
import '../integration_test/refusal_kind.dart';
import 'inspector_scene.dart';
import 'inspector_session.dart';

/// [value] as the engine writes it in its JSON: unchanged, to the last figure, except for the
/// value a property gives with the playhead between two of its keyframes — the one value the
/// scene works out rather than holds, and held to within what two ways of counting a line
/// differ by. Times the engine counts in ticks of a second and writes as seconds: a double
/// equal to the one the recorded reply prints is one and the same tick, so every other number
/// is held to exactly.
Matcher asTheEngineHolds(Object? value) => switch (value) {
  final List<Object?> list => equals(<Object?>[
    for (final Object? item in list) asTheEngineHolds(item),
  ]),
  final Map<String, Object?> object => equals(<String, Object?>{
    for (final MapEntry<String, Object?>(:String key, :Object? value)
        in object.entries)
      key: key == 'value' && _givesBetween(object)
          ? _asComputed(value)
          : asTheEngineHolds(value),
  }),
  _ => equals(value),
};

/// Whether the property or tree node [object] gives its value with the playhead between two of
/// its keyframes, neither of them holding: the only case where its value is computed.
bool _givesBetween(Map<String, Object?> object) {
  final Object? keys = object['keys'];
  final Object? playhead = object['time'];
  if (keys is! List<Object?> || keys.length < 2 || playhead is! num) {
    return false;
  }
  for (int place = 1; place < keys.length; place++) {
    final EngineJson from = keys[place - 1]! as EngineJson;
    final EngineJson to = keys[place]! as EngineJson;
    if (playhead > (from['time']! as num) &&
        playhead < (to['time']! as num) &&
        from['out'] != 'Hold') {
      return true;
    }
  }
  return false;
}

/// A value computed between two keyframes: every number of it, near.
Object? _asComputed(Object? value) => switch (value) {
  final num number => closeTo(number, 1e-9),
  final List<Object?> list => equals(<Object?>[
    for (final Object? part in list) _asComputed(part),
  ]),
  _ => equals(value),
};

/// What the engine counts a [seconds] in: whole ticks of its second.
int _ticks(Object? seconds) =>
    ((seconds! as num).toDouble() * EngineTicks.perSecond).round();

void main() {
  final List<RecordedCall> calls = InspectorSession().calls;
  final List<support.SessionLine> lines = support.RecordedSession(
    inspectorSession,
  ).everyLine;

  test('the scene makes of each call what the engine made of it', () {
    final InspectorScene scene = InspectorScene();
    // Each effect's uid and path, and its properties' uids, paths and values, of a reply that
    // answers a read of the layer.
    List<Object?> effectsOf(Object? layerReply) {
      final EngineJson layer = layerReply! as EngineJson;
      List<EngineJson> under(Object? node) =>
          ((node! as EngineJson)['children']! as List<Object?>)
              .cast<EngineJson>();
      return <Object?>[
        for (final EngineJson group in under(layer['properties']))
          if (group['path'] == 'effects')
            for (final EngineJson effect in under(group))
              <Object?>[
                effect['uid'],
                effect['path'],
                <Object?>[
                  for (final EngineJson property in under(effect))
                    <Object?>[
                      property['uid'],
                      property['path'],
                      property['value'],
                    ],
                ],
              ],
      ];
    }

    for (int at = 0; at < calls.length; at++) {
      final RecordedCall recorded = calls[at];
      final String command = recorded.call.command!;
      final SentParams params = recorded.call.commandParams;
      final String named = 'call $at: $command ${jsonEncode(params)}';
      if (command == EngineCommandIds.timeSet) {
        // The playhead is the editor's own state, which a test sets with no call.
        scene.setPlayhead((params[TimeSetKeys.time]! as num).toDouble());
      } else if (recorded.call.refused) {
        // As the SDKs refuse the call: the kind and the sentence the parent's host command line
        // gave the line.
        final Refusal refusal = lines[recorded.call.number - 1].refusal!;
        expect(
          () => scene.command(command, params),
          throwsA(
            isA<CraftException>()
                .having(refusalKind, 'its kind', refusal.kind)
                .having(
                  (CraftException refused) => refused.message,
                  'its words',
                  refusal.message,
                ),
          ),
          reason: named,
        );
      } else {
        expect(
          scene.command(command, params),
          asTheEngineHolds(jsonDecode(recorded.call.text)),
          reason: named,
        );
      }
      // The steps the engine's history held after the call, its first state aside.
      final EngineJson history =
          jsonDecode(recorded.reads.first.text)! as EngineJson;
      final int current = history['current']! as int;
      expect(scene.steps, <String>[
        for (final EngineJson state
            in (history['states']! as List<Object?>).cast<EngineJson>())
          if ((state['index']! as int) > 0 &&
              (state['index']! as int) <= current)
            state['label']! as String,
      ], reason: named);
      for (final SessionLine read in recorded.reads.skip(1)) {
        final bool ofTheLayer = read.tool == EngineTools.getLayer;
        final Object? told = ofTheLayer
            ? effectsOf(scene.read(read.tool, read.arguments))
            : scene.read(read.tool, read.arguments);
        final Object? holds = ofTheLayer
            ? effectsOf(jsonDecode(read.text))
            : jsonDecode(read.text);
        final String path = (read.arguments['path'] as String?) ?? 'effects';
        expect(told, asTheEngineHolds(holds), reason: '$named, then $path');
        if (told case {'keys': final List<Object?> keys}) {
          // The engine never keeps two keyframes of one property at one time; what one holds
          // at next stands at a later tick than the tick before it holds at.
          for (int place = 1; place < keys.length; place++) {
            expect(
              _ticks((keys[place]! as EngineJson)['time']),
              greaterThan(_ticks((keys[place - 1]! as EngineJson)['time'])),
              reason: '$named, then $path, key $place',
            );
          }
        }
      }
    }
  });

  test(
    'what a read answers is never the scene itself, to be changed there',
    () {
      final InspectorScene scene = InspectorScene();
      EngineJson? node(Object? place, String path) {
        final EngineJson tree = place! as EngineJson;
        if (tree['path'] == path) return tree;
        for (final Object? child
            in (tree['children'] as List<Object?>?) ?? const <Object?>[]) {
          if (node(child, path) case final EngineJson found) return found;
        }
        return null;
      }

      // A misread rewrites one coordinate of the position the tree hands it, where it stands:
      // a tree hands out the scene's own value for a property that is keyless.
      scene.misread = (String tool, EngineJson arguments, EngineJson reply) {
        if (tool != EngineTools.getLayer) return;
        if (node(reply['properties'], positionPath)
            case final EngineJson place) {
          (place['value']! as List<Object?>)[0] = 999.0;
        }
      };
      final EngineJson tree =
          scene.read(EngineTools.getLayer, <String, Object?>{
                'comp': sceneComposition,
                'layer': const ItemReference.id(sceneLayer),
                'depth': 3,
              })!
              as EngineJson;
      expect(
        (node(tree['properties'], positionPath)!['value']! as List<Object?>)[0],
        999.0,
      );
      scene.misread = null;
      // The next clean reads are of the property as the scene holds it, none of them holding
      // what the misread left behind.
      expect(scene.valueOf(positionPath), <Object?>[320.0, 180.0, 0.0]);
      expect(
        (scene.read(EngineTools.getProperty, <String, Object?>{
              'comp': sceneComposition,
              'layer': const ItemReference.id(sceneLayer),
              'path': positionPath,
            })!
            as EngineJson)['value'],
        <Object?>[320.0, 180.0, 0.0],
      );
    },
  );

  test('a batch opens its composition as the engine does, and a refused one opens nothing', () {
    final InspectorScene scene = InspectorScene()..deactivate();
    Object? active() =>
        ((scene.read(EngineTools.getState, <String, Object?>{})!
                as EngineJson)['state']!
            as EngineJson)['active_comp'];
    SentParams batch(String path, Object? time) => SentParams(<String, Object?>{
      EngineBatchKeys.label: 'Delete Keyframes',
      EngineBatchKeys.steps: <Object?>[
        <String, Object?>{
          'command': EngineCommandIds.compOpen,
          'params': SentParams(<String, Object?>{
            CompOpenKeys.comp: sceneComposition,
          }),
        },
        <String, Object?>{
          'command': EngineCommandIds.keysSelect,
          'params': SentParams(<String, Object?>{
            // The model types the keyframes a selection names as JSON, so their fields are
            // written as the engine's description of the key spells them.
            KeysSelectKeys.keys: <Object?>[
              <String, Object?>{
                'layer': const ItemReference.id(sceneLayer),
                'path': path,
                'time': time,
              },
            ],
            KeysSelectKeys.timeBase: KeysSelectTimeBase.comp.word,
          }),
        },
        <String, Object?>{
          'command': EngineCommandIds.keysDelete,
          'params': const SentParams(<String, Object?>{}),
        },
      ],
    });

    expect(active(), isNull);
    expect(scene.keyTimes(opacityPath), <double>[1, 2]);
    scene.command(EngineCommandIds.engineBatch, batch(opacityPath, 2));
    expect(scene.keyTimes(opacityPath), <double>[1]);
    expect(active(), sceneComposition);
    // The step is undone and made again; the opening holds through the undo, as the engine's
    // does: which composition is active is no state of the history.
    scene.command(
      EngineCommandIds.editUndo,
      const SentParams(<String, Object?>{}),
    );
    expect(scene.keyTimes(opacityPath), <double>[1, 2]);
    expect(active(), sceneComposition);
    scene.command(
      EngineCommandIds.editRedo,
      const SentParams(<String, Object?>{}),
    );
    expect(scene.keyTimes(opacityPath), <double>[1]);
    expect(active(), sceneComposition);
    // A batch that is refused leaves everything as it was, the composition it had opened
    // among it: nothing is active again, no step was made, nothing changed.
    scene.deactivate();
    final List<String> stepsBefore = scene.steps;
    expect(
      () => scene.command(EngineCommandIds.engineBatch, batch(positionPath, 1)),
      throwsA(isA<CraftException>()),
    );
    expect(active(), isNull);
    expect(scene.steps, stepsBefore);
    expect(scene.keyTimes(opacityPath), <double>[1]);
  });
}
