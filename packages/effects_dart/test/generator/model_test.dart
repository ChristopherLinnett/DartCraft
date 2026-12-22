import 'package:effects_dart/effects_dart.dart' show RunStep;
import 'package:flutter_test/flutter_test.dart';

import '../../tool/generator/model.dart';
import '../../tool/generator/refusal.dart';
import '../support/model_builder.dart';

void main() {
  String refusal(Map<String, Object?> json) {
    try {
      FacadeModel.fromJson(json);
    } on Refusal catch (refusal) {
      return refusal.message;
    }
    fail('the model was read');
  }

  group('reading the facade model', () {
    test('reads a model of the schema version it knows', () {
      final FacadeModel model = FacadeModel.fromJson(
        modelJson(<Map<String, Object?>>[
          namespaceJson(
            'a',
            methods: <Map<String, Object?>>[methodJson('a.x')],
          ),
        ]),
      );
      expect(model.namespaces.single.methods.single.id, 'a.x');
      expect(model.engineVersion, '1.2.3');
    });

    test('reads each command\'s typed step and the sentences of steps', () {
      final FacadeModel model = FacadeModel.fromJson(
        modelJson(<Map<String, Object?>>[
          namespaceJson(
            'a',
            methods: <Map<String, Object?>>[
              methodJson('a.x', step: 'stepOfX'),
              methodJson('a.y', inBatch: false),
            ],
          ),
        ]),
      );
      final List<MethodModel> methods = model.namespaces.single.methods;
      expect(
        <(String, bool)>[
          for (final MethodModel method in methods)
            (method.step, method.inBatch),
        ],
        <(String, bool)>[('stepOfX', true), ('yStep', false)],
      );
      expect(
        <String>[
          model.stepDoc,
          model.stepReturnsDoc,
          model.runOnlyStepReturnsDoc,
        ],
        <String>[stepDoc, stepReturnsDoc, runOnlyStepReturnsDoc],
      );
    });

    test(
      'knows the step type as the class the package declares for a step',
      () => expect(knownStepType, '$RunStep'),
    );

    test('refuses a step type it does not know, by name', () {
      expect(
        refusal(modelJson(<Map<String, Object?>>[], stepType: 'Step')),
        'the facade model names the step type `Step`, which this generator '
        'does not know (it writes `RunStep`)',
      );
      expect(
        refusal(modelJson(<Map<String, Object?>>[], stepType: null)),
        'the facade model: `stepType` is not text',
      );
    });

    test('refuses a schema version it does not know, by name', () {
      expect(
        refusal(modelJson(<Map<String, Object?>>[], schemaVersion: 2)),
        'the facade model has schemaVersion 2, which this generator does not '
        'know (it reads 5)',
      );
      expect(
        refusal(modelJson(<Map<String, Object?>>[], schemaVersion: 3)),
        'the facade model has schemaVersion 3, which this generator does not '
        'know (it reads 5)',
      );
      expect(
        refusal(modelJson(<Map<String, Object?>>[], schemaVersion: 4)),
        'the facade model has schemaVersion 4, which this generator does not '
        'know (it reads 5)',
      );
      expect(
        refusal(modelJson(<Map<String, Object?>>[], schemaVersion: 6)),
        'the facade model has schemaVersion 6, which this generator does not '
        'know (it reads 5)',
      );
      expect(
        refusal(modelJson(<Map<String, Object?>>[], schemaVersion: null)),
        'the facade model has schemaVersion null, which this generator does '
        'not know (it reads 5)',
      );
      expect(
        refusal(modelJson(<Map<String, Object?>>[], schemaVersion: '5')),
        'the facade model has schemaVersion 5, which this generator does not '
        'know (it reads 5)',
      );
    });

    test('refuses a key type it does not know, naming the command and key', () {
      expect(
        refusal(
          modelJson(<Map<String, Object?>>[
            namespaceJson(
              'a',
              methods: <Map<String, Object?>>[
                methodJson(
                  'a.x',
                  params: <Map<String, Object?>>[paramJson('k', 'matrix')],
                ),
              ],
            ),
          ]),
        ),
        'command `a.x` key `k`: the key type `matrix` is not one this '
        'generator knows',
      );
    });

    test('refuses an SDK type it does not know, by name', () {
      expect(
        refusal(
          modelJson(
            <Map<String, Object?>>[],
            sdkTypes: <String, Object?>{'vec2': 'Vec2', 'quat': 'Quat'},
          ),
        ),
        'the facade model names the SDK type `quat`, which this generator '
        'does not know',
      );
    });

    test('refuses an enum key that names no enum', () {
      expect(
        refusal(
          modelJson(<Map<String, Object?>>[
            namespaceJson(
              'a',
              methods: <Map<String, Object?>>[
                methodJson(
                  'a.x',
                  params: <Map<String, Object?>>[paramJson('k', 'enum')],
                ),
              ],
            ),
          ]),
        ),
        'command `a.x` key `k`: an enum key names no enum',
      );
    });

    test('refuses a shape it cannot rely on, naming where', () {
      expect(
        refusal(<String, Object?>{
          ...modelJson(<Map<String, Object?>>[]),
          'pin': 3,
        }),
        'the facade model: `pin` is not text',
      );
      expect(
        refusal(<String, Object?>{
          ...modelJson(<Map<String, Object?>>[]),
          'namespaces': 'x',
        }),
        'the facade model: `namespaces` is not a list',
      );
      expect(
        refusal(
          modelJson(<Map<String, Object?>>[
            namespaceJson(
              'a',
              methods: <Map<String, Object?>>[
                <String, Object?>{
                  ...methodJson('a.x'),
                  'params': <Object?>[7],
                },
              ],
            ),
          ]),
        ),
        'the facade model: `namespaces`[0]: `methods`[0]: `params`[0] is not a '
        'JSON object',
      );
      Map<String, Object?> withMethod(Map<String, Object?> method) =>
          modelJson(<Map<String, Object?>>[
            namespaceJson('a', methods: <Map<String, Object?>>[method]),
          ]);
      expect(
        refusal(withMethod(<String, Object?>{...methodJson('a.x'), 'step': 1})),
        'the facade model: `namespaces`[0]: `methods`[0]: `step` is not text',
      );
      expect(
        refusal(
          withMethod(<String, Object?>{...methodJson('a.x'), 'inBatch': null}),
        ),
        'the facade model: `namespaces`[0]: `methods`[0]: `inBatch` is not '
        'true or false',
      );
      expect(
        refusal(<String, Object?>{
          ...modelJson(<Map<String, Object?>>[]),
          'runOnlyStepReturnsDoc': false,
        }),
        'the facade model: `runOnlyStepReturnsDoc` is not text',
      );
      expect(() => FacadeModel.fromJson(<Object?>[]), throwsA(isA<Refusal>()));
    });

    test('reads the method table: each method\'s name, its keys in their '
        'order with their sentences, and its two marks', () {
      final FacadeModel model = FacadeModel.fromJson(
        modelJson(
          <Map<String, Object?>>[],
          table: <Map<String, Object?>>[
            tableMethodJson(
              'a.read',
              keys: <String>['b', 'a'],
              changesDocument: false,
            ),
            tableMethodJson('job', progress: true),
          ],
        ),
      );
      // A record compares a list it holds by identity, so each method is a list of its parts.
      expect(
        <List<Object?>>[
          for (final TableMethodModel method in model.table)
            <Object?>[
              method.name,
              <(String, String)>[
                for (final TableKeyModel key in method.keys) (key.key, key.doc),
              ],
              method.changesDocument,
              method.reportsProgress,
            ],
        ],
        <List<Object?>>[
          <Object?>[
            'a.read',
            <(String, String)>[('b', 'The key b.'), ('a', 'The key a.')],
            false,
            false,
          ],
          <Object?>['job', <(String, String)>[], true, true],
        ],
      );
    });

    test(
      'refuses a method table of a shape it cannot rely on, naming where',
      () {
        expect(
          refusal(<String, Object?>{
            ...modelJson(<Map<String, Object?>>[]),
            'methods': null,
          }),
          'the facade model: `methods` is not a list',
        );
        Map<String, Object?> withTableMethod(Map<String, Object?> method) =>
            modelJson(
              <Map<String, Object?>>[],
              table: <Map<String, Object?>>[tableMethodJson('a'), method],
            );
        expect(
          refusal(
            withTableMethod(<String, Object?>{
              ...tableMethodJson('b'),
              'name': 2,
            }),
          ),
          'the facade model: `methods`[1]: `name` is not text',
        );
        expect(
          refusal(
            withTableMethod(<String, Object?>{
              ...tableMethodJson('b'),
              'changesDocument': 'no',
            }),
          ),
          'the facade model: `methods`[1]: `changesDocument` is not true or '
          'false',
        );
        expect(
          refusal(
            withTableMethod(
              <String, Object?>{...tableMethodJson('b')}..remove('progress'),
            ),
          ),
          'the facade model: `methods`[1]: `progress` is not true or false',
        );
        expect(
          refusal(
            withTableMethod(<String, Object?>{
              ...tableMethodJson('b'),
              'keys': <Object?>[
                <String, Object?>{'name': 'k'},
              ],
            }),
          ),
          'the facade model: `methods`[1]: `keys`[0]: `doc` is not text',
        );
      },
    );
  });

  group('reading the surface', () {
    String surfaceRefusal(Map<String, Object?> json) {
      try {
        Surface.fromJson(json);
      } on Refusal catch (refusal) {
        return refusal.message;
      }
      fail('the surface was read');
    }

    test('reads whether each tool can change the document', () {
      final Surface surface = Surface.fromJson(
        surfaceJson(
          <String>[],
          tools: <String>['get_thing', 'set_thing'],
          reading: <String>['get_thing'],
        ),
      );
      expect(
        <(String, bool)>[
          for (final SurfaceTool tool in surface.tools)
            (tool.name, tool.changesDocument),
        ],
        <(String, bool)>[('get_thing', false), ('set_thing', true)],
      );
    });

    test('refuses a tool with no mark, naming it', () {
      final Map<String, Object?> json = surfaceJson(
        <String>[],
        tools: <String>['a_tool'],
      );
      ((json['tools']! as List<Object?>).single! as Map<String, Object?>)
          .remove('changesDocument');
      expect(
        surfaceRefusal(json),
        'the engine surface: `tools`[0]: `changesDocument` is not true or '
        'false',
      );
    });
  });
}
