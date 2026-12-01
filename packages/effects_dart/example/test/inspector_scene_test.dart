// The scene that stands in for the engine under the inspector, held to the engine: each call the
// engine was sent is made again, and has to be answered, refused, kept in the history and read as
// the engine did.

import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'inspector_scene.dart';

/// [value] as JSON holds it, with every number that is no whole one within what two ways to count it
/// differ by.
Matcher asTheEngineHolds(Object? value) => switch (value) {
  final double number => closeTo(number, 1e-9),
  final List<Object?> list => equals(<Object?>[
    for (final Object? item in list) asTheEngineHolds(item),
  ]),
  final Map<String, Object?> object => equals(<String, Object?>{
    for (final MapEntry<String, Object?>(:String key, :Object? value)
        in object.entries)
      key: asTheEngineHolds(value),
  }),
  _ => equals(value),
};

void main() {
  final EngineJson fixture =
      jsonDecode(File('test/fixtures/inspector_scene.json').readAsStringSync())!
          as EngineJson;
  final List<EngineJson> calls = (fixture['calls']! as List<Object?>)
      .cast<EngineJson>();

  test('the scene makes of each call what the engine made of it', () {
    final InspectorScene scene = InspectorScene();
    EngineJson property(String path) =>
        scene.read(EngineTools.getProperty, <String, Object?>{
              'comp': sceneComposition,
              'layer': sceneLayer,
              'path': path,
            })!
            as EngineJson;
    // Each effect's uid and path, and its properties' uids, paths and values.
    List<Object?> effects() {
      final EngineJson layer =
          scene.read(EngineTools.getLayer, <String, Object?>{
                'comp': sceneComposition,
                'layer': sceneLayer,
                'depth': 3,
              })!
              as EngineJson;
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
      final EngineJson call = calls[at];
      final String command = call['command']! as String;
      final EngineJson params = call['params']! as EngineJson;
      final String named = 'call $at: $command ${jsonEncode(params)}';
      if (command == EngineCommandIds.timeSet) {
        // The playhead is the editor's own state, which a test sets with no call.
        scene.setPlayhead((params['time']! as num).toDouble());
      } else if (call case {'refused': final String words}) {
        expect(
          () => scene.command(command, params),
          throwsA(
            isA<CraftException>().having(
              (CraftException refused) => refused.message,
              'its words',
              endsWith(words),
            ),
          ),
          reason: named,
        );
      } else {
        expect(
          scene.command(command, params),
          asTheEngineHolds(call['answer']),
          reason: named,
        );
      }
      expect(scene.steps, call['steps'], reason: named);
      for (final MapEntry<String, Object?>(key: String path, :Object? value)
          in (call['reads']! as EngineJson).entries) {
        expect(
          path == 'effects' ? effects() : property(path),
          asTheEngineHolds(value),
          reason: '$named, then $path',
        );
      }
    }
  });
}
