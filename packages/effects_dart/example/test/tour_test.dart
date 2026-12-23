import 'dart:convert';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/tour.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/sent_params.dart';
import 'stand_in_engine.dart';

/// The sentence the stand-in refuses `layer.addMask` with for a layer that is
/// not there: the command, then words as an engine's own.
const String noSuchLayer = 'layer.addMask: no layer $absentLayer';

/// What the engine the tour walks answers to [params]: the replies the tour
/// reads, with the ids an engine counts in a new document. It refuses a
/// command on the layer the tour never makes, as an engine refuses one.
Object? answerTour(
  String method,
  Map<String, Object?> params,
) => switch (params) {
  {'command': EngineCommandIds.layerAddMask, 'params': final Object? sent}
      when plain(
            SentParams(sent! as Map<String, Object?>)[LayerAddMaskKeys.layer],
          ) ==
          absentLayer =>
    throw const NotFoundException(noSuchLayer, message: noSuchLayer),
  {'command': EngineCommandIds.compNew} => <String, Object?>{'comp': 1},
  {'command': EngineCommandIds.layerNewSolid} => <String, Object?>{'layer': 4},
  {'command': EngineCommandIds.compInfo} => <String, Object?>{
    'name': 'Title card',
    'width': 1920,
    'height': 1080,
    'layers': <Object?>[
      <String, Object?>{'id': 4},
    ],
  },
  {'command': EngineCommandIds.layerMaskInvert} => <String, Object?>{
    'masks': 1,
  },
  {'command': EngineCommandIds.editHistory} => <String, Object?>{
    'redo': <Object?>['New Mask', 'Mask Inverted'],
  },
  _ => <String, Object?>{'mask': 27},
};

/// Each request [engine] was sent, as its method and the JSON its parameters were written as, in
/// order.
List<Object?> sentAsJson(StandInEngine engine) => <Object?>[
  for (final String line in engine.sent)
    <Object?>[
      line.substring(0, line.indexOf(' ')),
      jsonDecode(line.substring(line.indexOf(' ') + 1)),
    ],
];

/// The request of an `exec` of [command] with [params], as [sentAsJson] answers one.
List<Object?> exec(String command, SentParams params) => <Object?>[
  'exec',
  <String, Object?>{'command': command, 'params': params},
];

void main() {
  // pub.dev shows the example as the package's first use, so the tour is held
  // here, with no engine and no device, to what its comments say each call
  // sends. The integration tests hold what it says against a running engine.
  test('the tour sends what it says it does, and says what it read', () async {
    final StandInEngine engine = StandInEngine(answerTour);
    final List<String> said = <String>[];
    await tour(EffectsEngine(engine), said.add);
    expect(sentAsJson(engine), <Object?>[
      exec(
        EngineCommandIds.compNew,
        SentParams(<String, Object?>{
          CompNewKeys.name: 'Title card',
          CompNewKeys.width: 1920,
          CompNewKeys.height: 1080,
          CompNewKeys.duration: 10,
        }),
      ),
      exec(
        EngineCommandIds.layerNewSolid,
        SentParams(<String, Object?>{
          LayerNewSolidKeys.name: 'Backdrop',
          LayerNewSolidKeys.color: '#102030',
        }),
      ),
      exec(
        EngineCommandIds.compInfo,
        SentParams(<String, Object?>{CompInfoKeys.comp: 1}),
      ),
      exec(
        EngineCommandIds.layerAddMask,
        SentParams(<String, Object?>{
          LayerAddMaskKeys.layer: 4,
          LayerAddMaskKeys.shape: LayerAddMaskShape.ellipse.word,
        }),
      ),
      exec(
        EngineCommandIds.layerMaskInvert,
        SentParams(<String, Object?>{
          LayerMaskInvertKeys.layer: 4,
          LayerMaskInvertKeys.value: true,
        }),
      ),
      exec(
        EngineCommandIds.editHistory,
        SentParams(<String, Object?>{EditHistoryKeys.steps: 2}),
      ),
      exec(
        EngineCommandIds.layerAddMask,
        SentParams(<String, Object?>{
          LayerAddMaskKeys.layer: 4,
          LayerAddMaskKeys.comp: 1,
        }),
      ),
      exec(
        EngineCommandIds.layerAddMask,
        SentParams(<String, Object?>{LayerAddMaskKeys.layer: absentLayer}),
      ),
    ]);
    expect(said, <String>[
      'made the composition "Title card", 1920 by 1080, with 1 layer in it',
      'a word the list does not hold is still a value: '
          'LayerAddMaskShape(heart)',
      'inverted 1 mask of the layer',
      'took back 2 steps: the mask and its inversion',
      'masked the layer again, naming its composition',
      'make the layer first: $noSuchLayer',
    ]);
  });

  // An example is copied, so what its reader of a reply does with a reply of
  // another shape is held as well: the tour only ever hands it the replies it
  // expects.
  test('the example reads a value only from a reply that holds one of the '
      'type under the key, and refuses any other naming the reply, the type '
      'and the key', () {
    expect(valueIn<int>(jsonDecode('{"layer":4}'), 'layer'), 4);
    expect(
      valueIn<String>(jsonDecode('{"name":"Backdrop"}'), 'name'),
      'Backdrop',
    );
    expect(
      valueIn<List<Object?>>(jsonDecode('{"layers":[1,2]}'), 'layers'),
      <Object?>[1, 2],
    );
    for (final String other in <String>[
      '{"comp":1}',
      '{"layer":"4"}',
      '{"layer":4.5}',
      '{"layer":null}',
      '[4]',
      '4',
      'null',
    ]) {
      final Object? reply = jsonDecode(other);
      expect(
        () => valueIn<int>(reply, 'layer'),
        throwsA(
          isA<StateError>().having(
            (StateError refusal) => refusal.message,
            'message',
            'the reply $reply holds no int under layer',
          ),
        ),
        reason: other,
      );
    }
  });
}
