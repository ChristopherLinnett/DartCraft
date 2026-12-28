import 'package:flutter_test/flutter_test.dart';

import '../../tool/generator/model.dart';
import '../../tool/generator/plan.dart';
import '../../tool/generator/refusal.dart';
import '../support/model_builder.dart';
import '../support/workbench.dart';

/// What is planned of [request] beside its marks: its name, its constant, the class of its keys, and
/// each key with its constant. A record compares a list it holds by identity, so it is a list.
List<Object?> partsOf(PlannedRequest<RequestModel> request) => <Object?>[
  request.model.name,
  request.constant,
  request.keysClass,
  <(String, String)>[
    for (final PlannedRequestKey key in request.keys) (key.key, key.constant),
  ],
];

void main() {
  late GenerationScope scope;

  setUpAll(() async {
    scope = await readRepositoryScope();
  });

  /// The words [planOf] refuses [namespaces] with, beside [tools], the method table [table], the
  /// doors [doors] and the forms of reference [referenceForms].
  String refusal(
    List<Map<String, Object?>> namespaces, {
    Iterable<String> tools = const <String>[],
    List<Map<String, Object?>>? table,
    List<Map<String, Object?>>? doors,
    List<Map<String, Object?>>? referenceForms,
    Map<String, Object?> replies = const <String, Object?>{},
  }) {
    try {
      planOf(
        namespaces,
        scope,
        tools: tools,
        table: table,
        doors: doors,
        referenceForms: referenceForms,
        replies: replies,
      );
    } on Refusal catch (refusal) {
      return refusal.message;
    }
    fail('the model was planned');
  }

  Map<String, Object?> one(
    String path,
    List<Map<String, Object?>> methods, {
    List<Map<String, Object?>> enums = const <Map<String, Object?>>[],
  }) => namespaceJson(path, methods: methods, enums: enums);

  group('names Dart would merge are refused, naming both', () {
    test('two methods of a namespace', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[
            methodJson('a.go'),
            methodJson('a.go2', name: 'go'),
          ]),
        ]),
        'command `a.go` and command `a.go2` take the same name `go` in `a`',
      );
    });

    test('a name that ends in the escape suffix is refused, so a spelled '
        'reserved word never merges with a name of the model', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[
            methodJson('a.in'),
            methodJson('a.in_'),
          ]),
        ]),
        "the name of command `a.in_`, `in_`, is not a member's name as the "
        'model writes one: letters and digits, the first a lower-case letter',
      );
    });

    test('a method and a member every object has', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.hashCode')]),
        ]),
        'the member `hashCode` of every object and command `a.hashCode` take '
        'the same name `hashCode` in `a`',
      );
    });

    test('two parameters of a method', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[
            methodJson(
              'a.go',
              params: <Map<String, Object?>>[
                paramJson('on', 'bool', name: 'on'),
                paramJson('other', 'bool', name: 'on'),
              ],
            ),
          ]),
        ]),
        'key `on` and key `other` take the same name `on` in command `a.go`',
      );
    });

    test('a parameter named as the parameter that passes the extra keys', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[
            methodJson(
              'a.go',
              params: <Map<String, Object?>>[paramJson('extra', 'json')],
            ),
          ]),
        ]),
        'the parameter that passes the extra keys and key `extra` take the '
        'same name `extra` in command `a.go`',
      );
    });

    test('a parameter named as a type the method\'s body writes is no '
        'member\'s name, so none stands in for one', () {
      for (final String used in <String>[
        'String',
        'Object',
        'GeneratedCommandEntry',
      ]) {
        expect(
          refusal(<Map<String, Object?>>[
            one('a', <Map<String, Object?>>[
              methodJson(
                'a.go',
                params: <Map<String, Object?>>[paramJson(used, 'json')],
              ),
            ]),
          ]),
          "the name of key `$used` of command `a.go`, `$used`, is not a "
          "member's name as the model writes one: letters and digits, the "
          'first a lower-case letter',
          reason: used,
        );
      }
    });

    test(
      'a command or a value named as its own class is no member\'s name',
      () {
        expect(
          refusal(<Map<String, Object?>>[
            one('a', <Map<String, Object?>>[
              methodJson('a.ACommands', name: 'ACommands'),
            ]),
          ]),
          "the name of command `a.ACommands`, `ACommands`, is not a member's "
          'name as the model writes one: letters and digits, the first a '
          'lower-case letter',
        );
        expect(
          refusal(<Map<String, Object?>>[
            one(
              'a',
              <Map<String, Object?>>[
                methodJson(
                  'a.go',
                  params: <Map<String, Object?>>[
                    paramJson('mode', 'enum', enumName: 'GoMode'),
                  ],
                ),
              ],
              enums: <Map<String, Object?>>[
                enumJson(
                  'GoMode',
                  'a.go',
                  'mode',
                  <String>['x'],
                  names: <String>['AGoMode'],
                ),
              ],
            ),
          ]),
          "the value `x` of command `a.go` key `mode`, `AGoMode`, is not a "
          "member's name as the model writes one: letters and digits, the "
          'first a lower-case letter',
        );
      },
    );

    test('a type named as a member is no type\'s name', () {
      expect(
        refusal(<Map<String, Object?>>[
          namespaceJson('a', typeName: 'aCommands'),
        ]),
        "the type of namespace `a`, `aCommands`, is not a type's name as the "
        'model writes one: letters and digits, the first a capital',
      );
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'a',
            <Map<String, Object?>>[
              methodJson(
                'a.go',
                params: <Map<String, Object?>>[
                  paramJson('mode', 'enum', enumName: 'goMode'),
                ],
              ),
            ],
            enums: <Map<String, Object?>>[
              enumJson('goMode', 'a.go', 'mode', <String>['x']),
            ],
          ),
        ]),
        "the enum of command `a.go` key `mode`, `goMode`, is not a type's "
        'name as the model writes one: letters and digits, the first a '
        'capital',
      );
    });

    test('a command or a namespace below named as a type a key takes, which '
        'it would stand in for inside the class', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.num')]),
        ]),
        'the type `num` a `number` key takes and command `a.num` take the '
        'same name `num` in `a`',
      );
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[]),
          one('a.bool', <Map<String, Object?>>[]),
        ]),
        'the type `bool` a `bool` key takes and namespace `a.bool` take the '
        'same name `bool` in `a`',
      );
    });

    test('a value named as a type every enum type is written with', () {
      for (final String type in <String>['bool', 'int']) {
        expect(
          refusal(<Map<String, Object?>>[
            one(
              'a',
              <Map<String, Object?>>[
                methodJson(
                  'a.go',
                  params: <Map<String, Object?>>[
                    paramJson('mode', 'enum', enumName: 'GoMode'),
                  ],
                ),
              ],
              enums: <Map<String, Object?>>[
                enumJson('GoMode', 'a.go', 'mode', <String>[type]),
              ],
            ),
          ]),
          'the type `$type` every enum type is written with and the value '
          '`$type` take the same name `$type` in command `a.go` key `mode`',
          reason: type,
        );
      }
    });

    test('a parameter, or a namespace the engine holds, named as a type a '
        'key takes stands in for nothing, and is no clash', () {
      final FacadePlan plan = planOf(<Map<String, Object?>>[
        one('bool', <Map<String, Object?>>[
          methodJson(
            'bool.go',
            params: <Map<String, Object?>>[
              paramJson('num', 'number'),
              paramJson('bool', 'bool'),
              paramJson('count', 'number'),
            ],
          ),
        ]),
      ], scope);
      expect(plan.namespaces.single.getterName, 'bool');
      expect(
        <String>[
          for (final PlannedParam p
              in plan.namespaces.single.methods.single.params)
            p.name,
        ],
        <String>['num', 'bool', 'count'],
      );
    });

    test('a parameter named like the engine, which the private field leaves '
        'alone, is no clash', () {
      final FacadePlan plan = planOf(<Map<String, Object?>>[
        one('a', <Map<String, Object?>>[
          methodJson(
            'a.go',
            params: <Map<String, Object?>>[paramJson('engine', 'json')],
          ),
        ]),
      ], scope);
      expect(
        plan.namespaces.single.methods.single.params.single.name,
        'engine',
      );
    });

    test('two cases of an enum', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'a',
            <Map<String, Object?>>[
              methodJson(
                'a.go',
                params: <Map<String, Object?>>[
                  paramJson('mode', 'enum', enumName: 'GoMode'),
                ],
              ),
            ],
            enums: <Map<String, Object?>>[
              enumJson(
                'GoMode',
                'a.go',
                'mode',
                <String>['one', 'two'],
                names: <String>['same', 'same'],
              ),
            ],
          ),
        ]),
        'the value `one` and the value `two` take the same name `same` in '
        'command `a.go` key `mode`',
      );
    });

    test('a case named as a member every enum type has', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'a',
            <Map<String, Object?>>[
              methodJson(
                'a.go',
                params: <Map<String, Object?>>[
                  paramJson('mode', 'enum', enumName: 'GoMode'),
                ],
              ),
            ],
            enums: <Map<String, Object?>>[
              enumJson('GoMode', 'a.go', 'mode', <String>['word']),
            ],
          ),
        ]),
        'the member `word` every enum type has and the value `word` take the '
        'same name `word` in command `a.go` key `mode`',
      );
    });

    test('a case named as a member every object has', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'a',
            <Map<String, Object?>>[
              methodJson(
                'a.go',
                params: <Map<String, Object?>>[
                  paramJson('mode', 'enum', enumName: 'GoMode'),
                ],
              ),
            ],
            enums: <Map<String, Object?>>[
              enumJson('GoMode', 'a.go', 'mode', <String>['hashCode']),
            ],
          ),
        ]),
        'the member `hashCode` of every object and the value `hashCode` take '
        'the same name `hashCode` in command `a.go` key `mode`',
      );
    });

    test('two enums of the library', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'a',
            <Map<String, Object?>>[
              methodJson(
                'a.go',
                params: <Map<String, Object?>>[
                  paramJson('mode', 'enum', enumName: 'GoMode'),
                ],
              ),
            ],
            enums: <Map<String, Object?>>[
              enumJson('GoMode', 'a.go', 'mode', <String>['x']),
              enumJson('GoMode', 'a.go', 'other', <String>['y']),
            ],
          ),
        ]),
        'an enum of namespace `a` and an enum of namespace `a` take the same '
        'name `AGoMode`',
      );
    });

    test('an enum and a namespace class of the library', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'a',
            <Map<String, Object?>>[methodJson('a.go')],
            enums: <Map<String, Object?>>[
              enumJson('BCommands', 'a.go', 'mode', <String>['x']),
            ],
          ),
          one('aB', <Map<String, Object?>>[]),
        ]),
        'an enum of namespace `a` and namespace `aB` take the same name '
        '`ABCommands`',
      );
    });

    test('an enum and a type the generated files import', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'generated',
            <Map<String, Object?>>[methodJson('generated.go')],
            enums: <Map<String, Object?>>[
              enumJson('CommandEntry', 'generated.go', 'mode', <String>['x']),
            ],
          ),
        ]),
        'the name `GeneratedCommandEntry` the generated files import and an '
        'enum of namespace `generated` take the same name '
        '`GeneratedCommandEntry`',
      );
    });

    test('an enum and the generated class of the tools', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'engine',
            <Map<String, Object?>>[methodJson('engine.go')],
            enums: <Map<String, Object?>>[
              enumJson('Tools', 'engine.go', 'mode', <String>['x']),
            ],
          ),
        ]),
        'the class of the tools and an enum of namespace `engine` take the '
        'same name `EngineTools`',
      );
    });

    test('two namespaces of one type', () {
      expect(
        refusal(<Map<String, Object?>>[
          namespaceJson('x', typeName: 'XCommands'),
          namespaceJson('z', typeName: 'XCommands'),
        ]),
        'namespaces `x` and `z` take the same type name `XCommands`',
      );
    });

    test('two namespaces of one file', () {
      expect(
        refusal(<Map<String, Object?>>[
          namespaceJson('a', typeName: 'ABcCommands'),
          namespaceJson('b', typeName: 'AbcCommands'),
        ]),
        'namespaces `a` and `b` take the same file `abc_commands.dart`',
      );
    });

    test('a namespace and a member of EffectsEngine, whatever the engine '
        'declares', () {
      for (final String member in <String>[
        'exec',
        'run',
        'props',
        'timings',
        'replay',
        'mcp',
        'frameBytes',
        'frameRgba',
        'framePng',
        'frameImage',
        'frame',
        'hashCode',
        'toString',
        'runtimeType',
        'noSuchMethod',
      ]) {
        expect(
          refusal(<Map<String, Object?>>[namespaceJson(member)]),
          'the member `$member` of `EffectsEngine` and namespace `$member` '
          'take the same name `$member` in the engine',
          reason: member,
        );
      }
    });

    test('a namespace named as a built-in member of the engine is spelled '
        'apart from it', () {
      final FacadePlan plan = planOf(<Map<String, Object?>>[
        namespaceJson('get'),
        namespaceJson('set'),
      ], scope);
      expect(
        <String>[
          for (final PlannedNamespace n in plan.namespaces) n.getterName,
        ],
        <String>['get_', 'set_'],
      );
    });

    test('two namespaces below one parent', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[]),
          namespaceJson('a.x', typeName: 'AXCommands', parent: 'ACommands'),
          namespaceJson(
            'a.y',
            typeName: 'AYCommands',
            name: 'x',
            parent: 'ACommands',
          ),
        ]),
        'namespace `a.x` and namespace `a.y` take the same name `x` in `a`',
      );
    });

    test('a namespace below another and a member every object has', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[]),
          one('a.hashCode', <Map<String, Object?>>[]),
        ]),
        'the member `hashCode` of every object and namespace `a.hashCode` '
        'take the same name `hashCode` in `a`',
      );
    });

    test('a command or a namespace of the name of a call written beside the '
        'namespace, or of the engine those calls reach', () {
      final GenerationScope written = GenerationScope(
        engineMembers: scope.engineMembers,
        objectMembers: scope.objectMembers,
        importedNames: scope.importedNames,
        writtenCalls: const <String, Set<String>>{
          'ACommands': <String>{'open'},
        },
      );
      String refused(List<Map<String, Object?>> namespaces) {
        try {
          planOf(namespaces, written);
        } on Refusal catch (refusal) {
          return refusal.message;
        }
        return 'no refusal';
      }

      expect(
        refused(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.open')]),
        ]),
        'the call `open` written by hand beside the namespace and command '
        '`a.open` take the same name `open` in `a`',
      );
      expect(
        refused(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[]),
          one('a.open', <Map<String, Object?>>[]),
        ]),
        'the call `open` written by hand beside the namespace and namespace '
        '`a.open` take the same name `open` in `a`',
      );
      expect(
        refused(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.engine')]),
        ]),
        'the engine the calls written beside the namespace reach and command '
        '`a.engine` take the same name `engine` in `a`',
      );
      expect(
        () => planOf(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.engine')]),
        ], scope),
        returnsNormally,
        reason: 'a namespace with no call beside it keeps the word',
      );
    });

    test('a key named as a member every object has, which the class of its '
        'command\'s keys cannot declare', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[
            methodJson(
              'a.go',
              params: <Map<String, Object?>>[paramJson('hashCode', 'json')],
            ),
          ]),
        ]),
        'the member `hashCode` of every object and key `hashCode` take the '
        'same name `hashCode` in `AGoKeys`',
      );
    });

    test('the type of the commands\' keys and an enum of the library', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'command',
            <Map<String, Object?>>[
              methodJson(
                'command.go',
                params: <Map<String, Object?>>[
                  paramJson('how', 'enum', enumName: 'Key'),
                ],
              ),
            ],
            enums: <Map<String, Object?>>[
              enumJson('Key', 'command.go', 'how', <String>['up']),
            ],
          ),
        ]),
        'the type of the commands\' keys and an enum of namespace `command` '
        'take the same name `CommandKey`',
      );
    });

    test('the type of a reference to an item and an enum of the library', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'item',
            <Map<String, Object?>>[
              methodJson(
                'item.go',
                params: <Map<String, Object?>>[
                  paramJson('how', 'enum', enumName: 'Reference'),
                ],
              ),
            ],
            enums: <Map<String, Object?>>[
              enumJson('Reference', 'item.go', 'how', <String>['up']),
            ],
          ),
        ]),
        'the type of a reference to an item and an enum of namespace `item` '
        'take the same name `ItemReference`',
      );
    });

    test('a type the generator writes and a type of that name the generated '
        'files import, as a reference written by hand beside the generated '
        'one', () {
      for (final (String name, String what) in <(String, String)>[
        ('ItemReference', 'the type of a reference to an item'),
        ('EngineTools', 'the class of the tools'),
      ]) {
        expect(
          () => planOf(
            <Map<String, Object?>>[],
            GenerationScope(
              engineMembers: scope.engineMembers,
              objectMembers: scope.objectMembers,
              importedNames: <String>{...scope.importedNames, name},
              writtenCalls: scope.writtenCalls,
            ),
          ),
          throwsA(
            isA<Refusal>().having(
              (Refusal refusal) => refusal.message,
              'message',
              'the name `$name` the generated files import and $what take '
                  'the same name `$name`',
            ),
          ),
        );
      }
    });

    test('the class of a command\'s keys and an enum of the library', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'a',
            <Map<String, Object?>>[
              methodJson(
                'a.go',
                params: <Map<String, Object?>>[
                  paramJson('how', 'enum', enumName: 'GoKeys'),
                ],
              ),
            ],
            enums: <Map<String, Object?>>[
              enumJson('GoKeys', 'a.go', 'how', <String>['up']),
            ],
          ),
        ]),
        'the class of the keys of command `a.go` and an enum of namespace `a` '
        'take the same name `AGoKeys`',
      );
    });

    test('a namespace below one whose parent is no namespace', () {
      expect(
        refusal(<Map<String, Object?>>[
          namespaceJson('a.x', parent: 'NothingCommands'),
        ]),
        'namespace `a.x`: its parent `NothingCommands` is no namespace of the '
        'model',
      );
    });

    test('two tools and two command ids', () {
      expect(
        refusal(
          <Map<String, Object?>>[],
          tools: <String>['get_thing', 'get_thing'],
        ),
        'tool `get_thing` and tool `get_thing` take the same name `getThing` '
        'in `EngineTools`',
      );
      expect(
        refusal(<Map<String, Object?>>[], tools: <String>['all']),
        'the list of every tool and tool `all` take the same name `all` in '
        '`EngineTools`',
      );
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.goB', name: 'goB')]),
          one('aGo', <Map<String, Object?>>[methodJson('aGo.b', name: 'b')]),
        ]),
        'command `a.goB` and command `aGo.b` take the same name `aGoB` in '
        '`EngineCommandIds`',
      );
    });

    test('a tool or a command id whose constant is named as a member every '
        'object has, which no class can declare a constant as', () {
      // Each member's name as a tool spells it, and as a namespace and its command do.
      final Iterable<String> members = scope.objectMembers.where(
        RegExp(r'^[a-z][A-Za-z]*$').hasMatch,
      );
      expect(members, isNotEmpty);
      for (final String member in members) {
        final String tool = member.replaceAllMapped(
          RegExp('[A-Z]'),
          (Match capital) => '_${capital[0]!.toLowerCase()}',
        );
        expect(
          refusal(<Map<String, Object?>>[], tools: <String>[tool]),
          'the member `$member` of every object and tool `$tool` take the '
          'same name `$member` in `EngineTools`',
        );
        final int capital = member.indexOf(RegExp('[A-Z]'));
        final String namespace = member.substring(0, capital);
        final String command =
            '${member[capital].toLowerCase()}${member.substring(capital + 1)}';
        expect(
          refusal(<Map<String, Object?>>[
            one(namespace, <Map<String, Object?>>[
              methodJson('$namespace.$command'),
            ]),
          ]),
          'the member `$member` of every object and command '
          '`$namespace.$command` take the same name `$member` in '
          '`EngineCommandIds`',
        );
      }
    });

    test('a step and a command of its namespace, whichever comes first', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[
            methodJson('a.go'),
            methodJson('a.goStep'),
          ]),
        ]),
        'the step of command `a.go` and command `a.goStep` take the same name '
        '`goStep` in `a`',
      );
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[
            methodJson('a.goStep'),
            methodJson('a.go'),
          ]),
        ]),
        'command `a.goStep` and the step of command `a.go` take the same name '
        '`goStep` in `a`',
      );
    });

    test('two steps of a namespace', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[
            methodJson('a.x', step: 'same'),
            methodJson('a.y', step: 'same'),
          ]),
        ]),
        'the step of command `a.x` and the step of command `a.y` take the '
        'same name `same` in `a`',
      );
    });

    test('a step and a namespace below, a member every object has, a type a '
        'key takes, or a call written beside the namespace: a static member '
        'and an instance member of one name cannot be declared together', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.x', step: 'y')]),
          one('a.y', <Map<String, Object?>>[]),
        ]),
        'namespace `a.y` and the step of command `a.x` take the same name `y` '
        'in `a`',
      );
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.x', step: 'toString')]),
        ]),
        'the member `toString` of every object and the step of command `a.x` '
        'take the same name `toString` in `a`',
      );
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.x', step: 'bool')]),
        ]),
        'the type `bool` a `bool` key takes and the step of command `a.x` '
        'take the same name `bool` in `a`',
      );
      expect(
        () => planOf(
          <Map<String, Object?>>[
            one('a', <Map<String, Object?>>[methodJson('a.x', step: 'open')]),
          ],
          GenerationScope(
            engineMembers: scope.engineMembers,
            objectMembers: scope.objectMembers,
            importedNames: scope.importedNames,
            writtenCalls: const <String, Set<String>>{
              'ACommands': <String>{'open'},
            },
          ),
        ),
        throwsA(
          isA<Refusal>().having(
            (Refusal refusal) => refusal.message,
            'message',
            'the call `open` written by hand beside the namespace and the '
                'step of command `a.x` take the same name `open` in `a`',
          ),
        ),
      );
    });

    test('a name that is no identifier', () {
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.x', name: 'x y')]),
        ]),
        "the name of command `a.x`, `x y`, is not a member's name as the "
        'model writes one: letters and digits, the first a lower-case letter',
      );
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.x', name: '_x')]),
        ]),
        "the name of command `a.x`, `_x`, is not a member's name as the "
        'model writes one: letters and digits, the first a lower-case letter',
      );
      expect(
        refusal(<Map<String, Object?>>[
          one('a', <Map<String, Object?>>[methodJson('a.x', step: 'X')]),
        ]),
        "the step of command `a.x`, `X`, is not a member's name as the model "
        'writes one: letters and digits, the first a lower-case letter',
      );
    });

    test('a tool whose name is no words joined by underscores', () {
      expect(
        refusal(<Map<String, Object?>>[], tools: <String>['Get-State']),
        'tool `Get-State`: its name is not words of letters and digits joined '
        'by underscores',
      );
    });
  });

  group('the engine\'s method table', () {
    test('names each method by its words joined, each after the first with a '
        'capital, and a word Dart sets apart escaped; the class of its keys '
        'by that name with a capital, and each key as it is, or escaped', () {
      final FacadePlan plan = planOf(
        <Map<String, Object?>>[],
        scope,
        table: <Map<String, Object?>>[
          tableMethodJson('template.open', keys: <String>['template', 'in']),
          tableMethodJson('get', keys: <String>['layer']),
          tableMethodJson('new'),
          tableMethodJson('a.bC.d', keys: <String>['eF']),
        ],
      );
      expect(
        <List<Object?>>[
          for (final PlannedRequest<TableMethodModel> method in plan.table)
            partsOf(method),
        ],
        <List<Object?>>[
          <Object?>[
            'template.open',
            'templateOpen',
            'TemplateOpenMethodKeys',
            <(String, String)>[('template', 'template'), ('in', 'in_')],
          ],
          <Object?>[
            'get',
            'get_',
            'GetMethodKeys',
            <(String, String)>[('layer', 'layer')],
          ],
          <Object?>['new', 'new_', 'NewMethodKeys', <(String, String)>[]],
          <Object?>[
            'a.bC.d',
            'aBCD',
            'ABCDMethodKeys',
            <(String, String)>[('eF', 'eF')],
          ],
        ],
      );
    });

    test('keeps the marks of each method and of each tool as the model and '
        'the surface give them', () {
      final FacadePlan plan = planOf(
        <Map<String, Object?>>[],
        scope,
        tools: <String>['get_thing', 'set_thing'],
        reading: <String>['get_thing'],
        table: <Map<String, Object?>>[
          tableMethodJson('read', changesDocument: false),
          tableMethodJson('change'),
          tableMethodJson('long', progress: true),
        ],
      );
      expect(
        <(String, bool, bool)>[
          for (final TableMethodModel method in plan.table.map(
            (PlannedRequest<TableMethodModel> each) => each.model,
          ))
            (method.name, method.changesDocument, method.reportsProgress),
        ],
        <(String, bool, bool)>[
          ('read', false, false),
          ('change', true, false),
          ('long', true, true),
        ],
      );
      expect(
        <(String, bool)>[
          for (final PlannedTool tool in plan.tools)
            (tool.name, tool.changesDocument),
        ],
        <(String, bool)>[('get_thing', false), ('set_thing', true)],
      );
    });

    test('refuses a method whose name is no words joined by dots, each '
        'beginning with a lower-case letter', () {
      for (final String name in <String>[
        'Get',
        'a..b',
        'a.B',
        'a-b',
        'a.',
        '',
      ]) {
        expect(
          refusal(
            <Map<String, Object?>>[],
            table: <Map<String, Object?>>[tableMethodJson(name)],
          ),
          'method `$name`: its name is not words of letters and digits, each '
          'beginning with a lower-case letter, joined by dots',
          reason: name,
        );
      }
    });

    test('refuses two methods of one constant, naming both', () {
      expect(
        refusal(
          <Map<String, Object?>>[],
          table: <Map<String, Object?>>[
            tableMethodJson('template.open'),
            tableMethodJson('templateOpen'),
          ],
        ),
        'method `template.open` and method `templateOpen` take the same name '
        '`templateOpen` in `EngineMethods`',
      );
    });

    test('refuses a method named as a member the class of the methods holds '
        'beside them, or as a member every object has', () {
      for (final (String name, String member) in <(String, String)>[
        ('all', 'the list of every method'),
        ('keysOf', 'the map of each method\'s keys'),
        ('changingNothing', 'the set of the methods that change nothing'),
        ('reportingProgress', 'the set of the methods that report progress'),
        ('hashCode', 'the member `hashCode` of every object'),
      ]) {
        expect(
          refusal(
            <Map<String, Object?>>[],
            table: <Map<String, Object?>>[tableMethodJson(name)],
          ),
          '$member and method `$name` take the same name `$name` in '
          '`EngineMethods`',
        );
      }
    });

    test('refuses a key that is no member\'s name, two keys of one name, and '
        'a key named as a member every object has, naming the method', () {
      expect(
        refusal(
          <Map<String, Object?>>[],
          table: <Map<String, Object?>>[
            tableMethodJson('m', keys: <String>['Bad']),
          ],
        ),
        "a key of method `m`, `Bad`, is not a member's name as the model "
        'writes one: letters and digits, the first a lower-case letter',
      );
      expect(
        refusal(
          <Map<String, Object?>>[],
          table: <Map<String, Object?>>[
            tableMethodJson('m', keys: <String>['a', 'a']),
          ],
        ),
        'key `a` and key `a` take the same name `a` in `MMethodKeys`',
      );
      expect(
        refusal(
          <Map<String, Object?>>[],
          table: <Map<String, Object?>>[
            tableMethodJson('m', keys: <String>['hashCode']),
          ],
        ),
        'the member `hashCode` of every object and key `hashCode` take the '
        'same name `hashCode` in `MMethodKeys`',
      );
    });

    test('refuses the class of a method\'s keys named as another top-level '
        'name the facade writes, and passes a method that takes no key, which '
        'has no class to name', () {
      expect(
        refusal(
          <Map<String, Object?>>[
            one('a', <Map<String, Object?>>[
              methodJson(
                'a.bMethod',
                params: <Map<String, Object?>>[paramJson('k', 'json')],
              ),
            ]),
          ],
          table: <Map<String, Object?>>[
            tableMethodJson('a.b', keys: <String>['k']),
          ],
        ),
        'the class of the keys of command `a.bMethod` and the class of the '
        'keys of method `a.b` take the same name `ABMethodKeys`',
      );
      expect(
        planOf(
          <Map<String, Object?>>[
            one('a', <Map<String, Object?>>[
              methodJson(
                'a.bMethod',
                params: <Map<String, Object?>>[paramJson('k', 'json')],
              ),
            ]),
          ],
          scope,
          table: <Map<String, Object?>>[tableMethodJson('a.b')],
        ).table.single.keys,
        isEmpty,
      );
    });

    test('refuses a tool named as the set of the tools that change nothing', () {
      expect(
        refusal(<Map<String, Object?>>[], tools: <String>['changing_nothing']),
        'the set of the tools that change nothing and tool `changing_nothing` '
        'take the same name `changingNothing` in `EngineTools`',
      );
    });

    test('refuses an enum named as the class of the methods', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'engine',
            <Map<String, Object?>>[methodJson('engine.go')],
            enums: <Map<String, Object?>>[
              enumJson('Methods', 'engine.go', 'mode', <String>['x']),
            ],
          ),
        ]),
        'the class of the engine\'s methods and an enum of namespace `engine` '
        'take the same name `EngineMethods`',
      );
    });
  });

  group('the engine\'s doors', () {
    test('are named as the methods of the table are, in a class of their own, '
        'each with the class of its keys named after it', () {
      final FacadePlan plan = planOf(
        <Map<String, Object?>>[],
        scope,
        // A method of a door's own name: neither takes the other's names.
        table: <Map<String, Object?>>[
          tableMethodJson('look', keys: <String>['at']),
        ],
        doors: <Map<String, Object?>>[
          doorJson('look', keys: <String>['at', 'in'], changesDocument: false),
          doorJson('make.look', call: 'look'),
        ],
      );
      expect(plan.doors.map(partsOf), <List<Object?>>[
        <Object?>[
          'look',
          'look',
          'LookDoorKeys',
          <(String, String)>[('at', 'at'), ('in', 'in_')],
        ],
        <Object?>[
          'make.look',
          'makeLook',
          'MakeLookDoorKeys',
          <(String, String)>[],
        ],
      ]);
      expect(
        <(String, bool)>[
          for (final PlannedRequest<DoorModel> door in plan.doors)
            (door.model.call, door.model.changesDocument),
        ],
        <(String, bool)>[('look', false), ('look', true)],
      );
    });

    test('are refused by name where a door\'s name is no words, or is taken by '
        'another door or by a member the class of the doors holds beside '
        'them, and where a door\'s key is no member\'s name', () {
      for (final (List<Map<String, Object?>> doors, String words)
          in <(List<Map<String, Object?>>, String)>[
            (
              <Map<String, Object?>>[doorJson('a-b')],
              'door `a-b`: its name is not words of letters and digits, each '
                  'beginning with a lower-case letter, joined by dots',
            ),
            (
              <Map<String, Object?>>[doorJson('a.b'), doorJson('aB')],
              'door `a.b` and door `aB` take the same name `aB` in '
                  '`EngineDoors`',
            ),
            for (final (String member, String what) in <(String, String)>[
              ('all', 'the list of every door'),
              ('keysOf', 'the map of each door\'s keys'),
              ('changingNothing', 'the set of the doors that change nothing'),
            ])
              (
                <Map<String, Object?>>[doorJson(member)],
                '$what and door `$member` take the same name `$member` in '
                    '`EngineDoors`',
              ),
            (
              <Map<String, Object?>>[
                doorJson('d', keys: <String>['Bad']),
              ],
              "a key of door `d`, `Bad`, is not a member's name as the model "
                  'writes one: letters and digits, the first a lower-case '
                  'letter',
            ),
          ]) {
        expect(refusal(<Map<String, Object?>>[], doors: doors), words);
      }
    });

    test('are refused where another top-level name the facade writes is that '
        'of the class of the doors, or of a door\'s keys', () {
      expect(
        refusal(<Map<String, Object?>>[
          one(
            'engine',
            <Map<String, Object?>>[methodJson('engine.go')],
            enums: <Map<String, Object?>>[
              enumJson('Doors', 'engine.go', 'mode', <String>['x']),
            ],
          ),
        ]),
        'the class of the engine\'s doors and an enum of namespace `engine` '
        'take the same name `EngineDoors`',
      );
      expect(
        refusal(
          <Map<String, Object?>>[
            one('a', <Map<String, Object?>>[
              methodJson(
                'a.bDoor',
                params: <Map<String, Object?>>[paramJson('k', 'json')],
              ),
            ]),
          ],
          doors: <Map<String, Object?>>[
            doorJson('a.b', keys: <String>['k']),
          ],
        ),
        'the class of the keys of command `a.bDoor` and the class of the keys '
        'of door `a.b` take the same name `ABDoorKeys`',
      );
    });
  });

  group('a method of the name of the namespace below it keeps both ids', () {
    final List<Map<String, Object?>> namespaces = <Map<String, Object?>>[
      one('a', <Map<String, Object?>>[
        methodJson(
          'a.b',
          params: <Map<String, Object?>>[paramJson('v', 'bool')],
        ),
        methodJson('a.c'),
      ]),
      one('a.b', <Map<String, Object?>>[methodJson('a.b.d')]),
    ];

    test('the namespace is called with the method', () {
      final FacadePlan plan = planOf(namespaces, scope);
      final PlannedNamespace outer = plan.namespaces.first;
      final PlannedNamespace inner = plan.namespaces.last;
      expect(
        <String>[for (final PlannedMethod m in outer.methods) m.name],
        <String>['c'],
      );
      expect(
        <String>[for (final PlannedChild c in outer.children) c.name],
        <String>['b'],
      );
      expect(inner.callMethod?.id, 'a.b');
      expect(inner.callMethod?.name, callName);
      expect(
        <String>[for (final PlannedMethod m in inner.methods) m.name],
        <String>['d'],
      );
    });

    test('the method\'s step stays in the namespace that lists it, beside '
        'the steps of its other commands, and takes the method\'s keys', () {
      final FacadePlan plan = planOf(namespaces, scope);
      final PlannedNamespace outer = plan.namespaces.first;
      final PlannedNamespace inner = plan.namespaces.last;
      expect(
        <(String, String)>[
          for (final PlannedStep step in outer.steps)
            (step.name, step.method.id),
        ],
        <(String, String)>[('bStep', 'a.b'), ('cStep', 'a.c')],
      );
      expect(
        <String>[
          for (final PlannedParam param in outer.steps.first.method.params)
            param.key,
        ],
        <String>['v'],
      );
      expect(
        <String>[for (final PlannedStep step in inner.steps) step.name],
        <String>['dStep'],
      );
    });

    test('a command of the namespace named `call` is refused, naming both', () {
      expect(
        refusal(<Map<String, Object?>>[
          namespaces.first,
          one('a.b', <Map<String, Object?>>[methodJson('a.b.call')]),
        ]),
        'the call that answers command `a.b` and command `a.b.call` take the '
        'same name `call` in `a.b`',
      );
    });

    test('a namespace below it named `call` is refused, naming both', () {
      expect(
        refusal(<Map<String, Object?>>[
          ...namespaces,
          one('a.b.call', <Map<String, Object?>>[methodJson('a.b.call.e')]),
        ]),
        'the call that answers command `a.b` and namespace `a.b.call` take '
        'the same name `call` in `a.b`',
      );
    });

    test('a command named `call` where no call is answered is a method like '
        'any other', () {
      final FacadePlan plan = planOf(<Map<String, Object?>>[
        one('a', <Map<String, Object?>>[methodJson('a.call')]),
      ], scope);
      expect(plan.namespaces.single.callMethod, isNull);
      expect(plan.namespaces.single.methods.single.name, callName);
    });
  });

  group('the methods are the surface\'s callable commands', () {
    final List<Map<String, Object?>> namespaces = <Map<String, Object?>>[
      one('a', <Map<String, Object?>>[methodJson('a.x'), methodJson('a.y')]),
    ];

    test('a command with no method is refused by name', () {
      expect(
        () => planFacade(
          FacadeModel.fromJson(modelJson(namespaces)),
          Surface.fromJson(surfaceJson(<String>['a.x', 'a.y', 'a.z'])),
          scope,
        ),
        throwsA(
          isA<Refusal>().having(
            (Refusal r) => r.message,
            'message',
            'the methods of the model are not the surface\'s callable '
                'commands: 2 methods and 3 callable commands; no method for '
                '`a.z`',
          ),
        ),
      );
    });

    test('a method of a command that is not callable is refused by name', () {
      expect(
        () => planFacade(
          FacadeModel.fromJson(modelJson(namespaces)),
          Surface.fromJson(
            surfaceJson(<String>['a.x'], refused: <String>['a.y']),
          ),
          scope,
        ),
        throwsA(
          isA<Refusal>().having(
            (Refusal r) => r.message,
            'message',
            'the methods of the model are not the surface\'s callable '
                'commands: 2 methods and 1 callable commands; no callable '
                'command for `a.y`',
          ),
        ),
      );
    });

    test('a model and a surface of two engines are refused', () {
      final Map<String, Object?> surface = surfaceJson(<String>['a.x', 'a.y'])
        ..['pin'] = 'ffffffff';
      expect(
        () => planFacade(
          FacadeModel.fromJson(modelJson(namespaces)),
          Surface.fromJson(surface),
          scope,
        ),
        throwsA(
          isA<Refusal>().having(
            (Refusal r) => r.message,
            'message',
            'the facade model is of the engine 1.2.3 at abc12345 but the '
                'surface is of 1.2.3 at ffffffff',
          ),
        ),
      );
    });
  });

  group('a described reply', () {
    Map<String, Object?> object(Map<String, Object?> fields) =>
        shapeJson(<String>['object'], fields: fields);
    final Map<String, Object?> number = shapeJson(<String>['number']);

    String refusedReply(Object? shape) => refusal(
      <Map<String, Object?>>[],
      tools: <String>['get_thing'],
      replies: <String, Object?>{'get_thing': shape},
    );

    test('is refused where a field\'s name is no words, or is taken by '
        'another field or by a member every view has, naming both', () {
      for (final (List<String> fields, String words) in <(List<String>, String)>[
        (
          <String>['3d'],
          'field `3d` of `GetThingReply`: its name is not words of letters '
              'and digits, the first beginning with a lower-case letter, '
              'joined by dots or underscores',
        ),
        (
          <String>['a_b', 'aB'],
          'field `a_b` of `GetThingReply` and field `aB` of `GetThingReply` '
              'take the same name `aB`',
        ),
        (
          <String>['hashCode'],
          'the member `hashCode` of every object and field `hashCode` of '
              '`GetThingReply` take the same name `hashCode`',
        ),
        (
          <String>['json'],
          'the member `json` of every view and field `json` of '
              '`GetThingReply` take the same name `json`',
        ),
        (
          <String>['bool'],
          'the type `bool` a described value is read as and field `bool` of '
              '`GetThingReply` take the same name `bool`',
        ),
      ]) {
        expect(
          refusedReply(
            object(<String, Object?>{
              for (final String field in fields) field: number,
            }),
          ),
          words,
        );
      }
    });

    test('is refused where it is no object of named fields, or holds itself '
        'under no field', () {
      for (final Object? shape in <Object?>[
        number,
        shapeJson(<String>['object']),
        shapeJson(
          <String>['null', 'object'],
          fields: <String, Object?>{'a': number},
        ),
      ]) {
        expect(
          refusedReply(shape),
          'the reply of `get_thing` is not described as an object of named '
          'fields',
        );
      }
      expect(
        refusedReply(<String, Object?>{'recursive': true}),
        'What `get_thing` answers: a recursive value lies under no field',
      );
    });

    test('is read, at a recursive node, as the object that holds the node\'s '
        'field is, which may be null', () {
      for (final List<String> types in <List<String>>[
        <String>['object'],
        <String>['null', 'object'],
      ]) {
        final FacadePlan plan = planOf(
          <Map<String, Object?>>[],
          scope,
          tools: <String>['get_thing'],
          replies: <String, Object?>{
            'get_thing': object(<String, Object?>{
              'tree': shapeJson(
                types,
                fields: <String, Object?>{
                  'children': shapeJson(
                    <String>['array'],
                    items: <String, Object?>{'recursive': true},
                  ),
                },
              ),
            }),
          },
        );
        final PlannedReading tree = plan.views.first.fields.single.reading;
        final PlannedReading node = plan.views.last.fields.single.reading.each!;
        for (final PlannedReading each in <PlannedReading>[tree, node]) {
          expect(
            (each.kind, each.view, each.nullable),
            (ReadingKind.object, 'GetThingReplyTree', types.contains('null')),
          );
        }
      }
    });

    test('is refused where two of its views take one name, naming both', () {
      final Map<String, Object?> inner = object(<String, Object?>{'a': number});
      expect(
        refusedReply(
          object(<String, Object?>{
            'list': shapeJson(<String>['array'], items: inner),
            'listItem': inner,
          }),
        ),
        'a view (What `get_thing` answers, under `list`, each item.) and a '
        'view (What `get_thing` answers, under `listItem`.) take the same '
        'name `GetThingReplyListItem`',
      );
    });
  });

  test('a namespace of a type that does not end in `Commands` is refused', () {
    expect(
      refusal(<Map<String, Object?>>[namespaceJson('a', typeName: 'AThing')]),
      'namespace `a`: its type `AThing` does not end in `Commands`, so its '
      'enums have no prefix to be named after',
    );
  });

  test('an enum key whose enum the namespace does not declare is refused', () {
    expect(
      refusal(<Map<String, Object?>>[
        one('a', <Map<String, Object?>>[
          methodJson(
            'a.go',
            params: <Map<String, Object?>>[
              paramJson('mode', 'enum', enumName: 'Missing'),
            ],
          ),
        ]),
      ]),
      'command `a.go` key `mode`: its enum `Missing` is no enum of `a`',
    );
  });

  group('an alias of an enum\'s word', () {
    List<Map<String, Object?>> withAliases(
      List<(String, String)> aliases, {
      List<String> words = const <String>['on', 'off'],
      List<String>? names,
    }) => <Map<String, Object?>>[
      one(
        'a',
        <Map<String, Object?>>[
          methodJson(
            'a.go',
            params: <Map<String, Object?>>[
              paramJson('mode', 'enum', enumName: 'GoMode'),
            ],
          ),
        ],
        enums: <Map<String, Object?>>[
          enumJson(
            'GoMode',
            'a.go',
            'mode',
            words,
            names: names,
            aliases: aliases,
          ),
        ],
      ),
    ];

    test('is planned beside the word it stands for, in the model\'s order, '
        'under its own name as Dart spells it', () {
      final PlannedEnum planned = planOf(
        withAliases(
          <(String, String)>[('stop', 'Off!'), ('in', 'on'), ('go', 'on')],
          words: <String>['on', 'Off!'],
          names: <String>['on', 'off'],
        ),
        scope,
      ).namespaces.single.enums.single;
      List<(String, String)> of(PlannedCase one) => <(String, String)>[
        for (final PlannedAlias alias in one.aliases) (alias.name, alias.word),
      ];
      final [PlannedCase on, PlannedCase off] = planned.cases;
      expect(of(on), <(String, String)>[('in_', 'in'), ('go', 'go')]);
      expect(of(off), <(String, String)>[('stop', 'stop')]);
    });

    test('is refused where it stands for no word of the key, another alias '
        'among them', () {
      expect(
        refusal(withAliases(<(String, String)>[('go', 'forward')])),
        'command `a.go` key `mode`: the alias `go` stands for `forward`, '
        'which is no value of the key',
      );
      expect(
        refusal(withAliases(<(String, String)>[('go', 'on'), ('run', 'go')])),
        'command `a.go` key `mode`: the alias `run` stands for `go`, which is '
        'no value of the key',
      );
    });

    test('that is a word of the key itself is refused only where its name is '
        'that word\'s constant', () {
      expect(
        refusal(withAliases(<(String, String)>[('off', 'on')])),
        'the value `off` and the alias `off` of `on` take the same name `off` '
        'in command `a.go` key `mode`',
      );
      final PlannedEnum planned = planOf(
        withAliases(
          <(String, String)>[('off', 'on')],
          names: <String>['on', 'stopped'],
        ),
        scope,
      ).namespaces.single.enums.single;
      expect(planned.cases.first.aliases.single.name, 'off');
      expect(planned.cases.last.name, 'stopped');
    });

    test('is refused where it is no member\'s name', () {
      expect(
        refusal(withAliases(<(String, String)>[('turn-on', 'on')])),
        "an alias of `on` of command `a.go` key `mode`, `turn-on`, is not a "
        "member's name as the model writes one: letters and digits, the "
        'first a lower-case letter',
      );
    });

    test('is refused where its name is taken: by a word\'s constant, another '
        'alias, or a member or a type every enum type has', () {
      expect(
        refusal(
          withAliases(
            <(String, String)>[('stopped', 'on')],
            names: <String>['on', 'stopped'],
          ),
        ),
        'the value `off` and the alias `stopped` of `on` take the same name '
        '`stopped` in command `a.go` key `mode`',
      );
      expect(
        refusal(withAliases(<(String, String)>[('go', 'on'), ('go', 'off')])),
        'the alias `go` of `on` and the alias `go` of `off` take the same '
        'name `go` in command `a.go` key `mode`',
      );
      for (final (String name, String taken) in <(String, String)>[
        ('word', 'the member `word` every enum type has'),
        ('hashCode', 'the member `hashCode` of every object'),
        ('bool', 'the type `bool` every enum type is written with'),
      ]) {
        expect(
          refusal(withAliases(<(String, String)>[(name, 'on')])),
          '$taken and the alias `$name` of `on` take the same name `$name` in '
          'command `a.go` key `mode`',
        );
      }
    });
  });

  test('every key type takes the one Dart type, an enum its own class', () {
    final FacadePlan plan = planOf(<Map<String, Object?>>[
      one(
        'a',
        <Map<String, Object?>>[
          methodJson(
            'a.go',
            params: <Map<String, Object?>>[
              for (final String type in <String>[
                'bool',
                'number',
                'string',
                'vec2',
                'vec3',
                'color',
                'ref',
                'refList',
                'json',
              ])
                paramJson(type, type),
              paramJson('mode', 'enum', enumName: 'GoMode'),
            ],
          ),
        ],
        enums: <Map<String, Object?>>[
          enumJson('GoMode', 'a.go', 'mode', <String>['x']),
        ],
      ),
    ], scope);
    expect(
      <String, String>{
        for (final PlannedParam p
            in plan.namespaces.single.methods.single.params)
          p.key: p.type,
      },
      <String, String>{
        'bool': 'bool',
        'number': 'num',
        'string': 'String',
        'vec2': 'Vec2',
        'vec3': 'Vec3',
        'color': 'CraftColor',
        'ref': 'ItemReference',
        'refList': 'List<ItemReference>',
        'json': 'Object',
        'mode': 'AGoMode',
      },
    );
    expect(
      <String, String?>{
        for (final PlannedParam p
            in plan.namespaces.single.methods.single.params)
          p.key: p.library,
      },
      <String, String?>{
        'bool': null,
        'number': null,
        'string': null,
        'vec2': 'package:dart_craft/dart_craft.dart',
        'vec3': 'package:dart_craft/dart_craft.dart',
        'color': 'package:dart_craft/dart_craft.dart',
        'ref': 'item_reference.dart',
        'refList': 'item_reference.dart',
        'json': null,
        'mode': null,
      },
    );
  });

  group('the item reference is planned from the forms of reference', () {
    /// The words a plan refuses [forms] with.
    String formsRefusal(List<Map<String, Object?>> forms) =>
        refusal(<Map<String, Object?>>[], referenceForms: forms);

    test('each form is a constructor of its name, taking and writing what '
        'its first writing says, in the model\'s order', () {
      final FacadePlan plan = planOf(
        <Map<String, Object?>>[],
        scope,
        referenceForms: <Map<String, Object?>>[
          ...packageReferenceFormsJson(),
          referenceFormJson('in', 'string', r'"\"$" followed by the id'),
        ],
      );
      expect(
        <(String, String, String, String?)>[
          for (final PlannedForm form in plan.references)
            (form.form.form, form.name, form.argument, form.prefix),
        ],
        <(String, String, String, String?)>[
          ('number', 'number', 'int', null),
          ('place', 'place', 'int', '#'),
          ('name', 'name', 'String', null),
          ('id', 'id', 'int', '@'),
          ('in', 'in_', 'int', r'"$'),
        ],
      );
    });

    test('words of a first writing it cannot write are refused, naming the '
        'form and the words', () {
      for (final (String shape, String words) in <(String, String)>[
        ('number', 'the place alone, which the number form reads as an id'),
        ('number', '"@" followed by the id'),
        ('string', 'the id'),
        ('string', '"@" and then the id'),
        ('string', '"" followed by the id'),
        ('string', r'"\q" followed by the id'),
        ('string', '"@" followed by the id with leading zeros'),
      ]) {
        expect(
          formsRefusal(<Map<String, Object?>>[
            referenceFormJson('id', shape, words),
          ]),
          'the reference form `id` is written first as a $shape, "$words", '
          'which this generator cannot write',
        );
      }
    });

    test('a form named as a member the type has, two forms of one name, a '
        'form that is no member\'s name and no form at all are refused', () {
      expect(
        formsRefusal(<Map<String, Object?>>[
          referenceFormJson('toJson', 'number', 'the id'),
        ]),
        'the reference as the engine takes it and the reference form `toJson` '
        'take the same name `toJson` in `ItemReference`',
      );
      expect(
        formsRefusal(<Map<String, Object?>>[
          referenceFormJson('hashCode', 'number', 'the id'),
        ]),
        'the member `hashCode` of every object and the reference form '
        '`hashCode` take the same name `hashCode` in `ItemReference`',
      );
      expect(
        formsRefusal(<Map<String, Object?>>[
          referenceFormJson('id', 'number', 'the id'),
          referenceFormJson('id', 'string', '"@" followed by the id'),
        ]),
        'the reference form `id` and the reference form `id` take the same '
        'name `id` in `ItemReference`',
      );
      expect(
        formsRefusal(<Map<String, Object?>>[
          referenceFormJson('Id', 'number', 'the id'),
        ]),
        "a reference form, `Id`, is not a member's name as the model writes "
        'one: letters and digits, the first a lower-case letter',
      );
      expect(
        formsRefusal(<Map<String, Object?>>[]),
        'the facade model lists no form of reference, which every reference '
        'key is written in',
      );
    });
  });

  test('every command has a step, of the call\'s keys, and the plan keeps '
      'which of them the batch refuses', () {
    final FacadePlan plan = planOf(<Map<String, Object?>>[
      one('a', <Map<String, Object?>>[
        methodJson(
          'a.x',
          params: <Map<String, Object?>>[paramJson('k', 'number')],
        ),
        methodJson('a.y', inBatch: false),
      ]),
    ], scope);
    final PlannedNamespace namespace = plan.namespaces.single;
    expect(
      <(String, bool)>[
        for (final PlannedStep step in namespace.steps)
          (step.method.id, step.inBatch),
      ],
      <(String, bool)>[('a.x', true), ('a.y', false)],
    );
    expect(namespace.steps.first.method, same(namespace.methods.first));
  });
}
