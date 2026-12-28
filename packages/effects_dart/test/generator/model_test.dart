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
      for (final Object? version in <Object?>[2, 3, 4, 5, 7, null, '6']) {
        expect(
          refusal(modelJson(<Map<String, Object?>>[], schemaVersion: version)),
          'the facade model has schemaVersion $version, which this generator '
          'does not know (it reads 6)',
        );
      }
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

    test('reads the aliases of an enum\'s words in their order, each with the '
        'word it stands for, and none where the model gives none', () {
      final FacadeModel model = FacadeModel.fromJson(
        modelJson(<Map<String, Object?>>[
          namespaceJson(
            'a',
            enums: <Map<String, Object?>>[
              enumJson(
                'Mode',
                'a.x',
                'mode',
                <String>['on', 'off'],
                aliases: <(String, String)>[('stop', 'off'), ('go', 'on')],
              ),
              enumJson('How', 'a.x', 'how', <String>['up']),
            ],
          ),
        ]),
      );
      final [EnumModel mode, EnumModel how] = model.namespaces.single.enums;
      expect(
        <(String, String)>[
          for (final AliasModel alias in mode.aliases) (alias.name, alias.of),
        ],
        <(String, String)>[('stop', 'off'), ('go', 'on')],
      );
      expect(how.aliases, isEmpty);
    });

    test('refuses aliases of a shape it cannot rely on, naming where', () {
      Map<String, Object?> withAliases(Object? aliases) =>
          modelJson(<Map<String, Object?>>[
            namespaceJson(
              'a',
              enums: <Map<String, Object?>>[
                <String, Object?>{
                  ...enumJson('Mode', 'a.x', 'mode', <String>['on']),
                  'aliases': aliases,
                },
              ],
            ),
          ]);
      const String where = 'the facade model: `namespaces`[0]: `enums`[0]';
      expect(refusal(withAliases(null)), '$where: `aliases` is not a list');
      expect(
        refusal(
          withAliases(<Object?>[
            <String, Object?>{'name': 'go', 'of': 'on'},
            <String, Object?>{'name': 'run'},
          ]),
        ),
        '$where: `aliases`[1]: `of` is not text',
      );
      expect(
        refusal(
          withAliases(<Object?>[
            <String, Object?>{'name': 7, 'of': 'on'},
          ]),
        ),
        '$where: `aliases`[0]: `name` is not text',
      );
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
                for (final RequestKeyModel key in method.keys)
                  (key.key, key.doc),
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

    test('reads the doors: each door\'s name, the call it is a request of, '
        'its keys in their order with their sentences, and its mark', () {
      final FacadeModel model = FacadeModel.fromJson(
        modelJson(
          <Map<String, Object?>>[],
          doors: <Map<String, Object?>>[
            doorJson('look', keys: <String>['b', 'a'], changesDocument: false),
            doorJson('make.look', call: 'look'),
          ],
        ),
      );
      expect(
        <List<Object?>>[
          for (final DoorModel door in model.doors)
            <Object?>[
              door.name,
              door.call,
              <(String, String)>[
                for (final RequestKeyModel key in door.keys) (key.key, key.doc),
              ],
              door.changesDocument,
            ],
        ],
        <List<Object?>>[
          <Object?>[
            'look',
            'look',
            <(String, String)>[('b', 'The key b.'), ('a', 'The key a.')],
            false,
          ],
          <Object?>['make.look', 'look', <(String, String)>[], true],
        ],
      );
    });

    test('refuses doors of a shape it cannot rely on, naming where', () {
      expect(
        refusal(modelJson(<Map<String, Object?>>[])..remove('doors')),
        'the facade model: `doors` is not a list',
      );
      for (final (String key, Object? value, String words)
          in <(String, Object?, String)>[
            ('name', 2, '`name` is not text'),
            ('call', null, '`call` is not text'),
            ('changesDocument', 'no', '`changesDocument` is not true or false'),
            ('keys', null, '`keys` is not a list'),
          ]) {
        expect(
          refusal(
            modelJson(
              <Map<String, Object?>>[],
              doors: <Map<String, Object?>>[
                doorJson('a'),
                <String, Object?>{...doorJson('b'), key: value},
              ],
            ),
          ),
          'the facade model: `doors`[1]: $words',
        );
      }
    });
  });

  group('reading the forms of reference', () {
    Map<String, Object?> withForms(List<Map<String, Object?>> forms) =>
        modelJson(<Map<String, Object?>>[], referenceForms: forms);

    test('reads each form in its order: its name, its doc, its writings with '
        'their shapes in theirs, and how each kind of item reads it', () {
      final FacadeModel model = FacadeModel.fromJson(
        withForms(<Map<String, Object?>>[
          referenceFormJson('number', 'number', 'the id'),
          <String, Object?>{
            ...referenceFormJson(
              'place',
              'string',
              '"#" followed by the place',
              more: <Map<String, Object?>>[
                <String, Object?>{'shape': 'number', 'text': 'the place alone'},
              ],
            ),
            'readings': <Map<String, Object?>>[
              <String, Object?>{
                'item': 'layer',
                'reads': 'name',
                'otherwise': 'number',
                'shadowedBy': <String>['place', 'id'],
              },
              <String, Object?>{'item': 'mask', 'reads': 'name'},
            ],
          },
        ]),
      );
      // A record compares a list it holds by identity, so each form is a list of its parts.
      expect(
        <List<Object?>>[
          for (final ReferenceFormModel form in model.referenceForms)
            <Object?>[
              form.form,
              form.doc,
              <(WritingShape, String)>[
                for (final WritingModel writing in form.writings)
                  (writing.shape, writing.text),
              ],
              <List<Object?>>[
                for (final ReadingModel reading in form.readings)
                  <Object?>[
                    reading.item,
                    reading.reads,
                    reading.otherwise,
                    reading.shadowedBy,
                  ],
              ],
            ],
        ],
        <List<Object?>>[
          <Object?>[
            'number',
            'The form `number`.',
            <(WritingShape, String)>[(WritingShape.number, 'the id')],
            <List<Object?>>[
              <Object?>['layer', 'id', null, <String>[]],
            ],
          ],
          <Object?>[
            'place',
            'The form `place`.',
            <(WritingShape, String)>[
              (WritingShape.string, '"#" followed by the place'),
              (WritingShape.number, 'the place alone'),
            ],
            <List<Object?>>[
              <Object?>[
                'layer',
                'name',
                'number',
                <String>['place', 'id'],
              ],
              <Object?>['mask', 'name', null, <String>[]],
            ],
          ],
        ],
      );
    });

    test('refuses a writing of a shape it does not know, naming the form', () {
      expect(
        refusal(
          withForms(<Map<String, Object?>>[
            referenceFormJson('id', 'object', '"@" followed by the id'),
          ]),
        ),
        'the reference form `id` is written in the shape `object`, which this '
        'generator does not know',
      );
    });

    test('refuses a form with no writing, which has none to write first', () {
      expect(
        refusal(
          withForms(<Map<String, Object?>>[
            <String, Object?>{
              ...referenceFormJson('id', 'string', '"@" followed by the id'),
              'writings': <Object?>[],
            },
          ]),
        ),
        'the reference form `id` has no writing',
      );
    });

    test('refuses forms of a shape it cannot rely on, naming where', () {
      expect(
        refusal(<String, Object?>{
          ...modelJson(<Map<String, Object?>>[]),
          'referenceForms': null,
        }),
        'the facade model: `referenceForms` is not a list',
      );
      Map<String, Object?> withReading(Map<String, Object?> reading) =>
          withForms(<Map<String, Object?>>[
            <String, Object?>{
              ...referenceFormJson('name', 'string', "the name's text"),
              'readings': <Object?>[reading],
            },
          ]);
      expect(
        refusal(
          withReading(<String, Object?>{
            'item': 'layer',
            'reads': 'name',
            'shadowedBy': <Object?>['place', 2],
          }),
        ),
        'the facade model: `referenceForms`[0]: `readings`[0]: `shadowedBy` '
        'is not a list of text',
      );
      expect(
        refusal(
          withReading(<String, Object?>{
            'item': 'layer',
            'reads': 'name',
            'otherwise': null,
          }),
        ),
        'the facade model: `referenceForms`[0]: `readings`[0]: `otherwise` '
        'is not text',
      );
      expect(
        refusal(withReading(<String, Object?>{'item': 'layer'})),
        'the facade model: `referenceForms`[0]: `readings`[0]: `reads` is not '
        'text',
      );
      expect(
        refusal(
          withForms(<Map<String, Object?>>[
            <String, Object?>{
              ...referenceFormJson('id', 'string', '"@" followed by the id'),
              'writings': <Object?>[
                <String, Object?>{'shape': 'string'},
              ],
            },
          ]),
        ),
        'the facade model: `referenceForms`[0]: `writings`[0]: `text` is not '
        'text',
      );
    });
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

    test('reads the reply of a tool and of a command, each in the form no '
        'argument picks, and the engine\'s tick', () {
      final Surface surface = Surface.fromJson(
        surfaceJson(
          <String>[],
          refused: <String>['things.list'],
          tools: <String>['get_thing', 'set_thing'],
          replies: <String, Object?>{
            'get_thing': shapeJson(
              <String>['object'],
              fields: <String, Object?>{
                'size': shapeJson(<String>['null', 'number'], optional: true),
              },
            ),
            'things.list': shapeJson(<String>['object']),
          },
        ),
      );
      expect(
        <String>[
          for (final DescribedReply reply in surface.replies) reply.name,
        ],
        <String>['get_thing', 'things.list'],
      );
      final ReplyShape size = surface.replies.first.shape.fields['size']!;
      expect(size.types, <JsonType>{JsonType.null_, JsonType.number});
      expect(size.optional, isTrue);
      expect(surface.replies.first.shape.optional, isFalse);
      expect(surface.ticksPerSecond, 600);
    });

    test('refuses a tick that is no whole number above zero, a type and a key '
        'of a description it does not know, and a recursive value described '
        'by anything else, naming each', () {
      Map<String, Object?> describing(Map<String, Object?> field) =>
          surfaceJson(
            <String>[],
            tools: <String>['get_thing'],
            replies: <String, Object?>{
              'get_thing': shapeJson(
                <String>['object'],
                fields: <String, Object?>{'size': field},
              ),
            },
          );
      for (final Object? tick in <Object?>[null, 0, 1.5, '600']) {
        expect(
          surfaceRefusal(surfaceJson(<String>[])..['ticksPerSecond'] = tick),
          'the engine surface: `ticksPerSecond` is not a whole number above '
          'zero',
        );
      }
      const String where =
          'the engine surface: `tools`[0]: `replies`[0]: `shape`: `fields`: '
          '`size`';
      expect(
        surfaceRefusal(describing(shapeJson(<String>['integer']))),
        '$where: the JSON type `integer` is not one this generator knows',
      );
      expect(
        surfaceRefusal(describing(<String, Object?>{'format': 'date'})),
        '$where: a description holds `format`, which this generator does not '
        'know',
      );
      for (final MapEntry<String, Object?> beside in <String, Object?>{
        'types': <String>['null', 'object'],
        'optional': true,
        'words': <String>['A'],
        'fields': <String, Object?>{},
        'entries': <String, Object?>{},
        'items': <String, Object?>{},
      }.entries) {
        expect(
          surfaceRefusal(
            describing(<String, Object?>{
              'recursive': true,
              beside.key: beside.value,
            }),
          ),
          '$where: a recursive value is described by `${beside.key}` as well, '
          'which this generator does not know',
        );
      }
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
