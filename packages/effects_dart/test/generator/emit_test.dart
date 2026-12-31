import 'dart:convert';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:code_builder/code_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pub_semver/pub_semver.dart';

import '../../tool/generator/emit.dart';
import '../../tool/generator/key_types.dart';
import '../../tool/generator/model.dart';
import '../../tool/generator/plan.dart';
import '../../tool/generator/refusal.dart';
import '../support/declared_constants.dart';
import '../support/hand_written_keys.dart' show keysDeclared;
import '../support/model_builder.dart';
import '../support/workbench.dart';

/// A model with one method of every key type, the words Dart reserves, text no literal may break on, an
/// enum with aliases, two of one word and one of a name Dart reserves among them, a namespace below another, a method that is the call of one, a namespace the engine holds and two
/// parameters named as types a key takes, and a command the batch refuses as a step.
List<Map<String, Object?>> everything() => <Map<String, Object?>>[
  namespaceJson(
    'k',
    methods: <Map<String, Object?>>[
      methodJson(
        'k.everything',
        params: <Map<String, Object?>>[
          paramJson('flag', 'bool', required: true),
          paramJson('count', 'number'),
          paramJson('text', 'string'),
          paramJson('mode', 'enum', enumName: 'EverythingMode'),
          paramJson('pos', 'vec2'),
          paramJson('size3', 'vec3'),
          paramJson('tint', 'color'),
          paramJson('target', 'ref'),
          paramJson('targets', 'refList'),
          paramJson('anything', 'json'),
          paramJson('need', 'json', required: true),
          paramJson('in', 'json'),
          paramJson('type', 'string'),
          paramJson('engine', 'string'),
          paramJson('a"b\$c', 'string', name: 'odd'),
        ],
      ),
      methodJson('k.we"ird\$id\\', name: 'weird'),
      methodJson(
        'k.child',
        params: <Map<String, Object?>>[
          paramJson('how', 'enum', enumName: 'ChildHow'),
        ],
      ),
    ],
    enums: <Map<String, Object?>>[
      enumJson(
        'EverythingMode',
        'k.everything',
        'mode',
        <String>['ellipse', 'it\'s "x" \$y \\ z', 'default', 'new'],
        names: <String>['ellipse', 'odd', 'default', 'new'],
        aliases: <(String, String)>[
          ('oval', 'ellipse'),
          ('strange', 'it\'s "x" \$y \\ z'),
          ('in', 'default'),
          ('round', 'ellipse'),
        ],
      ),
      enumJson('ChildHow', 'k.child', 'how', <String>['up', 'down']),
    ],
  ),
  namespaceJson(
    'k.child',
    methods: <Map<String, Object?>>[methodJson('k.child.deep')],
  ),
  namespaceJson('empty'),
  namespaceJson(
    'num',
    methods: <Map<String, Object?>>[
      methodJson(
        'num.round',
        params: <Map<String, Object?>>[
          paramJson('num', 'number'),
          paramJson('bool', 'bool'),
          paramJson('places', 'number'),
        ],
      ),
      methodJson('num.solo', inBatch: false, summary: 'Run alone.'),
    ],
  ),
];

/// The types the class [name] of [unit] is written with that a member of a class could be named as: those
/// that begin with a lower-case letter.
Set<String> memberLikeTypesOf(CompilationUnit unit, String name) {
  final _NamedTypes types = _NamedTypes();
  unit.declarations
      .whereType<ClassDeclaration>()
      .singleWhere(
        (ClassDeclaration each) => each.namePart.typeName.lexeme == name,
      )
      .accept(types);
  return memberLike(types.found);
}

/// Each getter of each extension type of the Dart [source], as the type's name, a dot and the
/// getter's, with the type it answers and the source of what it answers.
Map<String, String> gettersOf(String source) => <String, String>{
  for (final ExtensionTypeDeclaration each in parseString(
    content: source,
  ).unit.declarations.whereType<ExtensionTypeDeclaration>())
    for (final MethodDeclaration getter
        in each.body.members.whereType<MethodDeclaration>())
      '${each.namePart.typeName.lexeme}.${getter.name.lexeme}':
          '${getter.returnType!.toSource()} '
          '${(getter.body as ExpressionFunctionBody).expression.toSource()}',
};

/// The doc comment of the member [name] of a class of the Dart [source], line by line.
List<String> docOf(String source, String name) {
  for (final ClassDeclaration each in parseString(
    content: source,
  ).unit.declarations.whereType<ClassDeclaration>()) {
    for (final ClassMember member in each.body.members) {
      if (member is MethodDeclaration && member.name.lexeme == name) {
        return <String>[
          for (final Token token in member.documentationComment!.tokens)
            token.lexeme,
        ];
      }
    }
  }
  fail('no member $name');
}

/// The doc comment of the constructor [name] of a class of the Dart [source], line by line.
List<String> docOfConstructor(String source, String name) {
  for (final ClassDeclaration each in parseString(
    content: source,
  ).unit.declarations.whereType<ClassDeclaration>()) {
    for (final ClassMember member in each.body.members) {
      if (member is ConstructorDeclaration && member.name?.lexeme == name) {
        return <String>[
          for (final Token token in member.documentationComment!.tokens)
            token.lexeme,
        ];
      }
    }
  }
  fail('no constructor $name');
}

/// Those of [names] that begin as a member's name does.
Set<String> memberLike(Iterable<String> names) => <String>{
  for (final String name in names)
    if (RegExp('^[a-z]').hasMatch(name)) name,
};

final class _NamedTypes extends RecursiveAstVisitor<void> {
  final Set<String> found = <String>{};

  @override
  void visitNamedType(NamedType node) {
    found.add(node.name.lexeme);
    super.visitNamedType(node);
  }
}

/// The keys each method of [source] hands the generated entry, by the method's name, each as the
/// expression it is written as.
Map<String, List<String>> keysWrittenBy(String source) =>
    <String, List<String>>{
      for (final ClassDeclaration each in parseString(
        content: source,
      ).unit.declarations.whereType<ClassDeclaration>())
        for (final ClassMember member in each.body.members)
          if (member case MethodDeclaration(
            body: ExpressionFunctionBody(
              expression: MethodInvocation(
                target: SimpleIdentifier(name: 'GeneratedCommandEntry'),
                :final ArgumentList argumentList,
              ),
            ),
          ))
            member.name.lexeme: <String>[
              for (final SetOrMapLiteral keys
                  in argumentList.arguments
                      .map((Argument argument) => argument.argumentExpression)
                      .whereType<SetOrMapLiteral>())
                for (final CollectionElement entry in keys.elements)
                  (entry as MapLiteralEntry).key.toSource(),
            ],
    };

/// The forms of reference of the facade written from [everything]: the package's own, which its
/// sources make, and one whose text before its argument a Dart string literal has to escape, read
/// otherwise and shadowed by two forms, and written in more ways than one.
List<Map<String, Object?>> everyForm() => <Map<String, Object?>>[
  ...packageReferenceFormsJson(),
  <String, Object?>{
    ...referenceFormJson(
      'odd',
      'string',
      r'''"a'$\\" followed by the id''',
      more: <Map<String, Object?>>[
        <String, Object?>{'shape': 'number', 'text': 'the id alone'},
      ],
    ),
    'readings': <Map<String, Object?>>[
      <String, Object?>{
        'item': 'layer',
        'reads': 'id',
        'otherwise': 'place',
        'shadowedBy': <String>['place', 'id'],
      },
      <String, Object?>{'item': 'mask', 'reads': 'name'},
    ],
  },
];

/// The replies of the facade written from [everything]: one that holds a value of every kind Dart
/// reads, each kind a reply may leave out or answer `null` among them, and a tree.
Map<String, Object?> everyReply() {
  Map<String, Object?> number({bool optional = false}) =>
      shapeJson(<String>['number'], optional: optional);
  return <String, Object?>{
    'get_thing': shapeJson(
      <String>['object'],
      fields: <String, Object?>{
        'active_comp': shapeJson(<String>['null', 'number']),
        'in': shapeJson(<String>['string']),
        'dirty': shapeJson(<String>['boolean'], optional: true),
        'path': shapeJson(<String>['null', 'string'], optional: true),
        'any': shapeJson(<String>['array', 'number'], items: number()),
        'matte': shapeJson(<String>['null']),
        'keys': shapeJson(<String>['array'], items: <String, Object?>{}),
        'sizes': shapeJson(<String>[
          'array',
        ], items: shapeJson(<String>['array'], items: number())),
        'times': shapeJson(<String>['object'], entries: number()),
        'others': shapeJson(<String>['object']),
        'tree': shapeJson(
          <String>['null', 'object'],
          fields: <String, Object?>{
            'children': shapeJson(
              <String>['array'],
              optional: true,
              items: <String, Object?>{'recursive': true},
            ),
          },
        ),
      },
    ),
  };
}

/// The program that calls the facade written from [everything]. The workbench runs it from its
/// `test/` folder, so it names the package's files by their paths from there.
const String driver = r'''
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';

import '../lib/src/effects_engine.dart';
import '../lib/src/engine_job.dart';
import '../lib/src/engine_transport.dart';
import '../lib/src/generated/command_keys.dart';
import '../lib/src/generated/facade.dart';
import '../lib/src/run_step.dart';

final class Recording implements EngineTransport {
  final List<Object?> sent = <Object?>[];

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    sent.add(jsonDecode(jsonEncode(<String, Object?>{'method': method, 'params': params})));
    return null;
  }

  @override
  Future<String?> mcp(String line) async => null;

  // This stand-in answers no line, so it has none to decode. It is compiled in a package of its
  // own, which the helper the other stand-ins answer through is no part of.
  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) async => null;

  // A command of the facade is a request: nothing here asks for a job, a frame or an end.
  @override
  Future<EngineJob> startJob(
    String method,
    Map<String, Object?> params, {
    bool systemHeld = false,
  }) =>
      throw UnimplementedError();

  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      throw UnimplementedError();

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      throw UnimplementedError();

  @override
  Future<Recovery> recovery() => throw UnimplementedError();

  @override
  Future<void> shutDown() => throw UnimplementedError();
}

Future<void> main() async {
  final Recording transport = Recording();
  final EffectsEngine engine = EffectsEngine(transport);
  await engine.k.everything(flag: true, need: 1);
  await engine.k.everything(flag: false, need: 'x', count: 3, text: 'hi');
  await engine.k.everything(flag: true, need: 1, mode: KEverythingMode.ellipse);
  await engine.k.everything(flag: true, need: 1, mode: const KEverythingMode('another'));
  await engine.k.everything(flag: true, need: 1, mode: KEverythingMode.default_);
  await engine.k.everything(flag: true, need: 1, pos: const Vec2(1, 2));
  await engine.k.everything(flag: true, need: 1, size3: const Vec3(1, 2, 3));
  await engine.k.everything(flag: true, need: 1, tint: const RgbColor(1, 0, 0));
  await engine.k.everything(flag: true, need: 1, tint: const HexColor('#ff8800'));
  await engine.k.everything(flag: true, need: 1, target: const ItemReference.number(3));
  await engine.k.everything(flag: true, need: 1, target: const ItemReference.name('Title'));
  await engine.k.everything(flag: true, need: 1, target: const ItemReference.place(2));
  await engine.k.everything(flag: true, need: 1, anything: <String, Object?>{'a': <Object?>[1, null, 'b']});
  await engine.k.everything(flag: true, need: const Vec2(4, 5));
  await engine.k.everything(flag: true, need: 1, in_: 'in', type_: 'type', engine: 'engine', odd: 'odd');
  await engine.k.everything(flag: true, need: 1, extra: <String, Object?>{'flag': false, 'more': 1});
  await engine.k.weird();
  await engine.k.child(how: KChildHow.up);
  await engine.k.child.deep();
  const int held = 4;
  await engine.k.everything(flag: true, need: 1, count: held);
  await engine.k.everything(flag: true, need: 1, count: 2.5);
  await engine.num.round(num: 7, bool: false);
  await engine.k.everything(
    flag: true,
    need: 1,
    targets: const <ItemReference>[ItemReference.number(3), ItemReference.name('Title'), ItemReference.place(2)],
  );
  await engine.k.everything(flag: true, need: 1, targets: const <ItemReference>[]);
  await engine.k.everything(flag: true, need: 1, target: const ItemReference.id(5));
  await engine.k.everything(flag: true, need: 1, target: const ItemReference.odd(7));
  await engine.k.everything(
    flag: true,
    need: 1,
    targets: const <ItemReference>[ItemReference.id(5), ItemReference.odd(7)],
  );
  await engine.k.everything(flag: true, need: 1, mode: KEverythingMode.round);
  await engine.k.everything(flag: true, need: 1, mode: const KEverythingMode('strange'));
  print(jsonEncode(transport.sent));

  // Each command's call and its step, given the same arguments. A step needs no engine.
  final Recording calls = Recording();
  final EffectsEngine called = EffectsEngine(calls);
  final List<(Future<Object?> Function(), RunStep)> cases = <(Future<Object?> Function(), RunStep)>[
    (
      () => called.k.everything(flag: true, need: 1),
      KCommands.everythingStep(flag: true, need: 1),
    ),
    (
      () => called.k.everything(
        flag: false,
        need: const Vec2(4, 5),
        count: 2.5,
        text: 'hi',
        mode: const KEverythingMode('another'),
        pos: const Vec2(1, 2),
        size3: const Vec3(1, 2, 3),
        tint: const HexColor('#ff8800'),
        target: const ItemReference.place(2),
        targets: const <ItemReference>[ItemReference.name('Title')],
        anything: <String, Object?>{'a': <Object?>[1, null, 'b']},
      ),
      KCommands.everythingStep(
        flag: false,
        need: const Vec2(4, 5),
        count: 2.5,
        text: 'hi',
        mode: const KEverythingMode('another'),
        pos: const Vec2(1, 2),
        size3: const Vec3(1, 2, 3),
        tint: const HexColor('#ff8800'),
        target: const ItemReference.place(2),
        targets: const <ItemReference>[ItemReference.name('Title')],
        anything: <String, Object?>{'a': <Object?>[1, null, 'b']},
      ),
    ),
    (
      () => called.k.everything(flag: true, need: 1, in_: 'in', type_: 'type', engine: 'engine', odd: 'odd'),
      KCommands.everythingStep(flag: true, need: 1, in_: 'in', type_: 'type', engine: 'engine', odd: 'odd'),
    ),
    (
      () => called.k.everything(flag: true, need: 1, extra: <String, Object?>{'flag': false, 'more': 1}),
      KCommands.everythingStep(flag: true, need: 1, extra: <String, Object?>{'flag': false, 'more': 1}),
    ),
    (called.k.weird, KCommands.weirdStep()),
    (() => called.k.child(how: KChildHow.up), KCommands.childStep(how: KChildHow.up)),
    (called.k.child.deep, KChildCommands.deepStep()),
    (() => called.num.round(num: 7, bool: false), NumCommands.roundStep(num: 7, bool: false)),
    (called.num.solo, NumCommands.soloStep()),
  ];
  for (final (Future<Object?> Function() call, _) in cases) {
    await call();
  }
  print(jsonEncode(<RunStep>[for (final (_, RunStep step) in cases) step]));
  print(jsonEncode(calls.sent));

  // The constants of the keys, those whose names Dart spells otherwise than the engine among them.
  print(jsonEncode(<String>[
    KEverythingKeys.flag,
    KEverythingKeys.in_,
    KEverythingKeys.type_,
    KEverythingKeys.engine,
    KEverythingKeys.odd,
    KChildKeys.how,
    NumRoundKeys.num,
    NumRoundKeys.bool,
  ]));

  // Each alias: whether its constant is the word's, whether a value made from its text is equal to
  // that constant, and what each of the two is sent as.
  print(jsonEncode(<Object?>[
    for (final (String text, KEverythingMode alias, KEverythingMode word) in const <(String, KEverythingMode, KEverythingMode)>[
      ('oval', KEverythingMode.oval, KEverythingMode.ellipse),
      ('round', KEverythingMode.round, KEverythingMode.ellipse),
      ('strange', KEverythingMode.strange, KEverythingMode.odd),
      ('in', KEverythingMode.in_, KEverythingMode.default_),
    ])
      <Object?>[identical(alias, word), KEverythingMode(text) == alias, alias, KEverythingMode(text)],
  ]));
}
''';

void main() {
  test(
    'a string literal reads back as exactly the string, whatever it holds',
    () {
      final List<String> texts = <String>[
        '',
        'layer.addMask',
        r"a\b $c ${d} 'e' "
            '"f"',
        'line\nbreak\r\ttab',
        <String>[
          for (int unit = 0; unit < 0x20; unit++) String.fromCharCode(unit),
        ].join(),
        '\x7F\u2028\u2029 é → 😀',
        r'\$\\$',
      ];
      for (final String text in texts) {
        final String source =
            'final x = ${stringLiteral(text).accept(DartEmitter())};';
        final CompilationUnit unit = parseString(content: source).unit;
        final TopLevelVariableDeclaration declaration =
            unit.declarations.single as TopLevelVariableDeclaration;
        final SimpleStringLiteral literal =
            declaration.variables.variables.single.initializer!
                as SimpleStringLiteral;
        expect(literal.value, text);
      }
    },
  );

  group('the facade written from a model', () {
    late Map<String, String> files;
    late Workbench bench;
    late List<Object?> sent;
    late List<Object?> steps;
    late List<Object?> stepsCalled;
    late List<Object?> keysRead;
    late List<Object?> aliasesRead;
    late (int, String) analysis;

    setUpAll(() async {
      final GenerationScope scope = await readRepositoryScope();
      files = writeFacade(
        planOf(
          everything(),
          scope,
          tools: <String>['get_thing'],
          referenceForms: everyForm(),
          replies: everyReply(),
        ),
        generator: 'test-facade',
        language: Version(3, 14, 0),
      );
      bench = Workbench.create(files);
      analysis = await bench.analyze();
      final (int code, String output, List<String> printed) = await bench.run(
        driver,
      );
      expect(code, 0, reason: output);
      expect(printed, hasLength(5), reason: output);
      sent = jsonDecode(printed[0]) as List<Object?>;
      steps = jsonDecode(printed[1]) as List<Object?>;
      stepsCalled = jsonDecode(printed[2]) as List<Object?>;
      keysRead = jsonDecode(printed[3]) as List<Object?>;
      aliasesRead = jsonDecode(printed[4]) as List<Object?>;
    });

    tearDownAll(() => bench.dispose());

    Map<String, Object?> params(int call) =>
        ((sent[call]! as Map<String, Object?>)['params']!
                as Map<String, Object?>)['params']!
            as Map<String, Object?>;

    String command(int call) =>
        ((sent[call]! as Map<String, Object?>)['params']!
                as Map<String, Object?>)['command']!
            as String;

    test('passes the analyzer under the repository\'s rules, infos included, '
        'with no ignore anywhere', () {
      expect(analysis.$2, contains('No issues found!'));
      expect(analysis.$1, 0);
      for (final MapEntry<String, String> file in files.entries) {
        expect(file.value, isNot(contains('ignore')), reason: file.key);
      }
    });

    test('is deterministic: a second writing is the same bytes', () async {
      final GenerationScope scope = await readRepositoryScope();
      expect(
        writeFacade(
          planOf(
            everything(),
            scope,
            tools: <String>['get_thing'],
            referenceForms: everyForm(),
            replies: everyReply(),
          ),
          generator: 'test-facade',
          language: Version(3, 14, 0),
        ),
        files,
      );
    });

    test('holds no engine in a namespace that has nothing to call it with', () {
      final String text = files['empty_commands.dart']!;
      expect(text, contains('const EmptyCommands(EffectsEngine _);'));
      expect(text, isNot(contains('EffectsEngine _engine')));
    });

    test(
      'gives only a namespace with calls written beside it a member for '
      'them, marked for the analyzer and left out of the documentation',
      () async {
        final GenerationScope plain = await readRepositoryScope();
        final Map<String, String> written = writeFacade(
          planOf(
            everything(),
            GenerationScope(
              engineMembers: plain.engineMembers,
              objectMembers: plain.objectMembers,
              importedNames: plain.importedNames,
              writtenCalls: const <String, Set<String>>{
                'KChildCommands': <String>{'beside'},
              },
            ),
          ),
          generator: 'test-generator',
          language: Version(3, 14, 0),
        );
        final String extended = written['kchild_commands.dart']!;
        expect(
          extended,
          contains("import 'package:flutter/foundation.dart' show internal;"),
        );
        expect(
          extended,
          contains(
            '  /// @nodoc\n'
            '  @internal\n'
            '  EffectsEngine get engine => _engine;',
          ),
        );
        for (final MapEntry<String, String> file in written.entries) {
          if (file.key == 'kchild_commands.dart') continue;
          expect(file.value, isNot(contains('@internal')), reason: file.key);
          expect(file.value, isNot(contains('get engine')), reason: file.key);
        }
      },
    );

    test('names the generator on every first line', () {
      for (final MapEntry<String, String> file in files.entries) {
        expect(
          file.value.split('\n').first,
          '// @generated by test-facade: do not edit by hand.',
          reason: file.key,
        );
      }
    });

    test('writes a view of each object of a described reply, with a getter '
        'for each field that answers it as it is described', () {
      expect(gettersOf(files[repliesFile]!), <String, String>{
        'GetThingReply.activeComp':
            "ReplyNumber? _reply['active_comp'].nullOr((ReplyValue value) => "
            'ReplyNumber(value))',
        'GetThingReply.in_': "String _reply['in'].text",
        'GetThingReply.dirty':
            "ReplyOptional<bool> ReplyOptional<bool>(_reply['dirty'], "
            '(ReplyValue value) => value.flag)',
        'GetThingReply.path':
            "ReplyOptional<String?> ReplyOptional<String?>(_reply['path'], "
            '(ReplyValue value) => value.nullOr((ReplyValue value) => '
            'value.text))',
        'GetThingReply.any': "ReplyValue _reply['any']",
        'GetThingReply.matte': "ReplyValue _reply['matte']",
        'GetThingReply.keys': "ReplyValue _reply['keys']",
        'GetThingReply.sizes':
            'ReplyList<ReplyList<ReplyNumber>> '
            "ReplyList<ReplyList<ReplyNumber>>(_reply['sizes'], "
            '(ReplyValue value) => ReplyList<ReplyNumber>(value, '
            '(ReplyValue value) => ReplyNumber(value)))',
        'GetThingReply.times':
            "ReplyEntries<ReplyNumber> ReplyEntries<ReplyNumber>(_reply['times'], "
            '(ReplyValue value) => ReplyNumber(value))',
        'GetThingReply.others': "ReplyValue _reply['others']",
        'GetThingReply.tree':
            "GetThingReplyTree? _reply['tree'].nullOr((ReplyValue value) => "
            'GetThingReplyTree(value))',
        'GetThingReplyTree.children':
            'ReplyOptional<ReplyList<GetThingReplyTree?>> '
            "ReplyOptional<ReplyList<GetThingReplyTree?>>(_reply['children'], "
            '(ReplyValue value) => ReplyList<GetThingReplyTree?>(value, '
            '(ReplyValue value) => value.nullOr((ReplyValue value) => '
            'GetThingReplyTree(value))))',
      });
      final String source = files[repliesFile]!;
      for (final String doc in <String>[
        '/// What `get_thing` answers, under `tree`.',
        '/// The field `active_comp`: a number, or `null`.',
        '/// The field `dirty`: true or false, which a reply may leave out.',
        '/// The field `sizes`: a list, each item a list, each item a number.',
        '/// The field `times`: an object keyed by ids, each entry a number.',
        '/// The field `any`: a value the surface describes no one shape of.',
      ]) {
        expect(source, contains('$doc\n'));
      }
    });

    test('writes a file for each namespace, the barrel, and the constants', () {
      expect(files.keys.toSet(), <String>{
        'kcommands.dart',
        'kchild_commands.dart',
        'empty_commands.dart',
        'num_commands.dart',
        barrelFile,
        toolsFile,
        commandIdsFile,
        countsFile,
        doorsFile,
        keysFile,
        methodsFile,
        referenceFile,
        repliesFile,
      });
      expect(files[barrelFile], contains("export '$referenceFile';"));
      expect(files[barrelFile], isNot(contains(countsFile)));
      expect(files[barrelFile], isNot(contains(doorsFile)));
      expect(files[barrelFile], isNot(contains(keysFile)));
      expect(files[barrelFile], isNot(contains(methodsFile)));
      expect(files[barrelFile], isNot(contains(repliesFile)));
      expect(files[barrelFile], contains("export 'kcommands.dart';"));
    });

    test(
      'writes the keys of each command that takes one as the constants of '
      'a class named after it, each the key as the engine spells it, in the '
      'order of the parameters, and no class for a command that takes none',
      () {
        expect(keysDeclared(files[keysFile]!), <String, List<(String, String)>>{
          'KEverythingKeys': <(String, String)>[
            ('flag', 'flag'),
            ('count', 'count'),
            ('text', 'text'),
            ('mode', 'mode'),
            ('pos', 'pos'),
            ('size3', 'size3'),
            ('tint', 'tint'),
            ('target', 'target'),
            ('targets', 'targets'),
            ('anything', 'anything'),
            ('need', 'need'),
            ('in_', 'in'),
            ('type_', 'type'),
            ('engine', 'engine'),
            ('odd', 'a"b\$c'),
          ],
          'KChildKeys': <(String, String)>[('how', 'how')],
          'NumRoundKeys': <(String, String)>[
            ('num', 'num'),
            ('bool', 'bool'),
            ('places', 'places'),
          ],
        });
        // What a program reads of the constants is the key, whatever Dart spelled its name.
        expect(keysRead, <String>[
          'flag',
          'in',
          'type',
          'engine',
          'a"b\$c',
          'how',
          'num',
          'bool',
        ]);
      },
    );

    test('writes the keys\' type once, at the head of their file: a String '
        'of its own that only that file makes, and every constant of the keys '
        'of that type', () {
      final String source = files[keysFile]!;
      const String declared =
          'extension type const $keyType._(String _spelled) implements String {}';
      expect(declared.allMatches(source), hasLength(1));
      final CompilationUnit unit = parseString(content: source).unit;
      expect(unit.declarations.first, isA<ExtensionTypeDeclaration>());
      expect(
        unit.declarations.whereType<ExtensionTypeDeclaration>(),
        hasLength(1),
      );
      expect(
        <String?>{
          for (final ClassDeclaration each
              in unit.declarations.whereType<ClassDeclaration>())
            for (final ClassMember member in each.body.members)
              if (member is FieldDeclaration) member.fields.type?.toSource(),
        },
        <String>{keyType},
      );
    });

    test('writes each key of a call and of a step through the constant of '
        'its command\'s keys, the call of a namespace below among them, and '
        'imports the keys where a method writes one', () {
      const List<String> everything = <String>[
        'KEverythingKeys.flag',
        'KEverythingKeys.count',
        'KEverythingKeys.text',
        'KEverythingKeys.mode',
        'KEverythingKeys.pos',
        'KEverythingKeys.size3',
        'KEverythingKeys.tint',
        'KEverythingKeys.target',
        'KEverythingKeys.targets',
        'KEverythingKeys.anything',
        'KEverythingKeys.need',
        'KEverythingKeys.in_',
        'KEverythingKeys.type_',
        'KEverythingKeys.engine',
        'KEverythingKeys.odd',
      ];
      expect(keysWrittenBy(files['kcommands.dart']!), <String, List<String>>{
        'everything': everything,
        'everythingStep': everything,
        'weird': <String>[],
        'weirdStep': <String>[],
        'childStep': <String>['KChildKeys.how'],
      });
      expect(
        keysWrittenBy(files['kchild_commands.dart']!),
        <String, List<String>>{
          'call': <String>['KChildKeys.how'],
          'deep': <String>[],
          'deepStep': <String>[],
        },
      );
      expect(keysWrittenBy(files['num_commands.dart']!), <String, List<String>>{
        'round': <String>[
          'NumRoundKeys.num',
          'NumRoundKeys.bool',
          'NumRoundKeys.places',
        ],
        'roundStep': <String>[
          'NumRoundKeys.num',
          'NumRoundKeys.bool',
          'NumRoundKeys.places',
        ],
        'solo': <String>[],
        'soloStep': <String>[],
      });
      for (final String file in <String>[
        'kcommands.dart',
        'kchild_commands.dart',
        'num_commands.dart',
      ]) {
        expect(files[file], contains("import '$keysFile';"), reason: file);
      }
      expect(files['empty_commands.dart'], isNot(contains(keysFile)));
    });

    test('keeps the engine in a private field and reaches it through the '
        'entry alone', () {
      final String text = files['kcommands.dart']!;
      expect(text, contains('final EffectsEngine _engine;'));
      expect(
        text,
        contains('const KCommands(EffectsEngine engine) : _engine = engine;'),
      );
      expect(
        RegExp(r'GeneratedCommandEntry\.command\(\s*_engine,').allMatches(text),
        hasLength(2),
      );
      expect(text, isNot(contains('.exec(')));
      expect(text, isNot(contains('engine.exec')));
    });

    test('hands a top-level namespace out of the engine by an extension, and '
        'one below another from its holder', () {
      expect(
        files['kcommands.dart'],
        contains('KCommands get k => KCommands(this);'),
      );
      expect(
        files['kcommands.dart'],
        contains('KChildCommands get child => KChildCommands(_engine);'),
      );
      expect(
        files['kchild_commands.dart'],
        isNot(contains('on EffectsEngine')),
      );
    });

    test('takes a required key as a required named parameter and an optional '
        'one as a nullable', () {
      final String text = files['kcommands.dart']!;
      expect(text, contains('required bool flag,'));
      expect(text, contains('required Object need,'));
      expect(text, contains('num? count,'));
      expect(text, contains('Object? anything,'));
      expect(
        text,
        contains('Map<String, Object?> extra = const <String, Object?>{},'),
      );
    });

    test('takes a namespace the engine holds and a parameter named as a type '
        'a key takes: neither stands in for the type', () {
      expect(command(21), 'num.round');
      expect(params(21), <String, Object?>{'num': 7, 'bool': false});
    });

    test('is written with no type a member of the same class could be named '
        'as, but those the plan refuses such a member for', () async {
      final GenerationScope scope = await readRepositoryScope();
      String refusal(List<Map<String, Object?>> namespaces) {
        try {
          planOf(namespaces, scope);
        } on Refusal catch (refusal) {
          return refusal.message;
        }
        fail('the model was planned');
      }

      final CompilationUnit unit = parseString(
        content: files['kcommands.dart']!,
      ).unit;
      // The namespace holds a key of every type, so its class is written with every type of the table.
      final Map<String, String> keyTypes = <String, String>{
        for (final KeyType type in KeyType.values)
          if (dartTypeOf(type) case final DartType dart) dart.name: type.word,
      };
      final Set<String> ofNamespace = memberLikeTypesOf(unit, 'KCommands');
      expect(ofNamespace, isNotEmpty);
      expect(ofNamespace, memberLike(keyTypes.keys));
      for (final String type in ofNamespace) {
        expect(
          refusal(<Map<String, Object?>>[
            namespaceJson(
              'a',
              methods: <Map<String, Object?>>[methodJson('a.$type')],
            ),
          ]),
          'the type `$type` a `${keyTypes[type]}` key takes and command '
          '`a.$type` take the same name `$type` in `a`',
        );
        expect(
          refusal(<Map<String, Object?>>[
            namespaceJson('a'),
            namespaceJson('a.$type'),
          ]),
          'the type `$type` a `${keyTypes[type]}` key takes and namespace '
          '`a.$type` take the same name `$type` in `a`',
        );
      }
      expect(memberLikeTypesOf(unit, 'KEverythingMode'), enumTypes);
    });

    test('bool: sends the key as true or false', () {
      expect(params(1)['flag'], false);
      expect(params(0)['flag'], true);
    });

    test('number: sends a whole number an app holds as an `int` whole, as '
        'the engine reads a count, and a fraction as it is', () {
      expect(jsonEncode(sent[1]), contains('"count":3,'));
      expect(jsonEncode(sent[19]), contains('"count":4,'));
      expect(jsonEncode(sent[20]), contains('"count":2.5,'));
    });

    test('string: sends the text', () => expect(params(1)['text'], 'hi'));

    test('enum: sends the word, of a listed case or of any other', () {
      expect(params(2)['mode'], 'ellipse');
      expect(params(3)['mode'], 'another');
      expect(params(4)['mode'], 'default');
    });

    test('enum: names each alias beside the word it stands for, as that '
        'word\'s value, and says which word it is and what its text makes', () {
      final String text = files['kcommands.dart']!;
      expect(
        <(String, String)>[
          for (final MapEntry<String, String> constant in constantsOf(
            text,
          ).entries)
            if (constant.key.startsWith('KEverythingMode.'))
              (constant.key.split('.').last, constant.value),
        ],
        <(String, String)>[
          ('ellipse', "KEverythingMode('ellipse')"),
          ('oval', 'ellipse'),
          ('round', 'ellipse'),
          ('odd', r"""KEverythingMode('it\'s "x" \$y \\ z')"""),
          ('strange', 'odd'),
          ('default_', "KEverythingMode('default')"),
          ('in_', 'default_'),
          ('new_', "KEverythingMode('new')"),
        ],
      );
      expect(
        text,
        contains(
          '  /// The alias `in` of the word `default`: the same value, sent as '
          'that word. A value made from the text of the alias, '
          "`KEverythingMode('in')`, is sent as written and is not equal to "
          'this one.\n'
          '  static const KEverythingMode in_ = default_;\n',
        ),
      );
    });

    test('enum: an alias\'s constant is its word\'s value and is sent as that '
        'word, and a value made from its text is another and is sent as '
        'written', () {
      expect(aliasesRead, <Object?>[
        <Object?>[true, false, 'ellipse', 'oval'],
        <Object?>[true, false, 'ellipse', 'round'],
        <Object?>[true, false, 'it\'s "x" \$y \\ z', 'strange'],
        <Object?>[true, false, 'default', 'in'],
      ]);
      expect(params(27)['mode'], 'ellipse');
      expect(params(28)['mode'], 'strange');
    });

    test('vec2: sends [x, y]', () => expect(params(5)['pos'], <Object?>[1, 2]));

    test('vec3: sends [x, y, z]', () {
      expect(params(6)['size3'], <Object?>[1, 2, 3]);
    });

    test('color: sends the channels or the hexadecimal text', () {
      expect(params(7)['tint'], <Object?>[1, 0, 0]);
      expect(params(8)['tint'], '#ff8800');
    });

    test('ref: sends each form as its first writing says: a number as it '
        'is, a name as its text, and a place or an id after the text the '
        'model quotes, however a Dart literal has to spell that text', () {
      expect(params(9)['target'], 3);
      expect(params(10)['target'], 'Title');
      expect(params(11)['target'], '#2');
      expect(params(24)['target'], '@5');
      expect(params(25)['target'], r"a'$\7");
    });

    test('ref: documents each form with the model\'s words: its doc, its '
        'first writing, every other writing, and how each kind of item reads '
        'it', () {
      expect(docOfConstructor(files[referenceFile]!, 'odd'), <String>[
        '/// The form `odd`.',
        '///',
        r'''/// Written as "a'$\\\\" followed by the id.''',
        '///',
        '/// The engine also reads it written as:',
        '/// - the id alone',
        '///',
        '/// How each kind of item reads it:',
        '/// - layer: reads `id`, otherwise `place`, shadowed by `place` and '
            '`id`',
        '/// - mask: reads `name`',
      ]);
    });

    test('refList: sends a JSON array of the references in their order, '
        'each as a ref sends it, and an empty list as an empty array', () {
      expect(params(22)['targets'], <Object?>[3, 'Title', '#2']);
      expect(params(23)['targets'], <Object?>[]);
      expect(params(26)['targets'], <Object?>['@5', r"a'$\7"]);
    });

    test('json: sends the value as it is, a typed value as its JSON', () {
      expect(params(12)['anything'], <String, Object?>{
        'a': <Object?>[1, null, 'b'],
      });
      expect(params(13)['need'], <Object?>[4, 5]);
    });

    test('leaves out an optional key nobody gave, and never sends null', () {
      expect(params(0), <String, Object?>{'flag': true, 'need': 1});
      for (int call = 0; call < sent.length; call++) {
        // The one value that holds a null is a JSON value a caller gave.
        if (call != 12) expect(jsonEncode(sent[call]), isNot(contains('null')));
      }
    }, skip: false);

    test('sends a key under the engine\'s spelling of it, whatever Dart '
        'spelled the parameter', () {
      expect(params(14), <String, Object?>{
        'flag': true,
        'need': 1,
        'in': 'in',
        'type': 'type',
        'engine': 'engine',
        'a"b\$c': 'odd',
      });
    });

    test('passes extra through, a typed key replacing one in it', () {
      expect(params(15), <String, Object?>{'flag': true, 'need': 1, 'more': 1});
    });

    test('sends the command id whatever characters it holds', () {
      expect(command(16), 'k.we"ird\$id\\');
    });

    test('makes each command\'s step from the keys its call sends for the '
        'same arguments, every key type, the spelling of a key and the extra '
        'keys among them, with no engine', () {
      expect(steps, hasLength(stepsCalled.length));
      for (int at = 0; at < steps.length; at++) {
        final Map<String, Object?> call =
            stepsCalled[at]! as Map<String, Object?>;
        expect(call['method'], 'exec');
        expect(steps[at], call['params'], reason: 'step $at');
      }
      expect((steps[3]! as Map<String, Object?>)['params'], <String, Object?>{
        'flag': true,
        'need': 1,
        'more': 1,
      });
      expect(steps[4], <String, Object?>{
        'command': 'k.we"ird\$id\\',
        'params': <String, Object?>{},
      });
    });

    test('writes a step as a static member of its command\'s namespace, '
        'through the entry and with no engine', () {
      final String text = files['kcommands.dart']!;
      expect(text, contains('static RunStep everythingStep({'));
      expect(text, contains("import '../run_step.dart';"));
      expect(
        RegExp(r"GeneratedCommandEntry\.step\(\s*'").allMatches(text),
        hasLength(3),
      );
      expect(files['empty_commands.dart'], isNot(contains('run_step.dart')));
    });

    test('keeps the step of a command the namespace below answers in the '
        'namespace that lists the command', () {
      expect(steps[5], <String, Object?>{
        'command': 'k.child',
        'params': <String, Object?>{'how': 'up'},
      });
      expect(files['kcommands.dart'], contains('static RunStep childStep({'));
      expect(files['kchild_commands.dart'], isNot(contains('childStep')));
      expect(steps[6], <String, Object?>{
        'command': 'k.child.deep',
        'params': <String, Object?>{},
      });
    });

    test('documents a step as the model does: the summary and the step\'s '
        'sentence, the keys, what it answers, and no failure, since it makes '
        'no call; a step the batch refuses answers one for a run alone', () {
      final List<String> round = docOf(
        files['num_commands.dart']!,
        'roundStep',
      );
      expect(round.first, '/// A command. $stepDoc');
      expect(round, contains('/// - [places]: A key.'));
      expect(round.last, '/// - Returns: $stepReturnsDoc');
      expect(round.where((String line) => line.contains('Throws')), isEmpty);
      final List<String> solo = docOf(files['num_commands.dart']!, 'soloStep');
      expect(solo.first, '/// Run alone. $stepDoc');
      expect(solo.last, '/// - Returns: $runOnlyStepReturnsDoc');
      expect(
        docOf(files['num_commands.dart']!, 'solo').last,
        '/// - Throws: $throwsDoc',
      );
    });

    test('answers a method of the name of the namespace below it as a call '
        'of that namespace, and both ids stay', () {
      expect(command(17), 'k.child');
      expect(params(17), <String, Object?>{'how': 'up'});
      expect(command(18), 'k.child.deep');
    });
  });

  group('the method table and the doors written from a model', () {
    late Map<String, String> written;

    setUpAll(() async {
      written = writeFacade(
        planOf(
          <Map<String, Object?>>[],
          await readRepositoryScope(),
          tools: <String>['get_thing', 'set_thing'],
          reading: <String>['get_thing'],
          table: <Map<String, Object?>>[
            tableMethodJson(
              'a.read',
              keys: <String>['in', 'b'],
              changesDocument: false,
            ),
            tableMethodJson('job', progress: true),
          ],
          doors: <Map<String, Object?>>[
            doorJson('look', keys: <String>['in', 'b'], changesDocument: false),
            doorJson('make.look', call: 'look'),
          ],
        ),
        generator: 'test-facade',
        language: Version(3, 14, 0),
      );
    });

    test('holds a constant for each method, the list of them, the keys each '
        'takes through the class of its keys, and the two sets of the '
        'marks, and imports nothing', () {
      final String source = written[methodsFile]!;
      expect(
        parseString(content: source).unit.directives,
        isEmpty,
        reason: 'a program of the plain Dart VM imports the file',
      );
      expect(constantsOf(source), <String, String>{
        'EngineMethods.aRead': "'a.read'",
        'EngineMethods.job': "'job'",
        'EngineMethods.all': '<String>[aRead, job]',
        'EngineMethods.keysOf':
            '<String, List<String>>{aRead : <String>[AReadMethodKeys.in_, '
            'AReadMethodKeys.b], job : <String>[]}',
        'EngineMethods.changingNothing': '<String>{aRead}',
        'EngineMethods.reportingProgress': '<String>{job}',
        'AReadMethodKeys.in_': "'in'",
        'AReadMethodKeys.b': "'b'",
      });
    });

    test('documents each method by its name and its marks, and each key by '
        'the model\'s sentence', () {
      final String source = written[methodsFile]!;
      expect(
        source,
        contains(
          '/// The method `a.read`, which changes nothing in the document.\n',
        ),
      );
      expect(
        source,
        contains(
          '/// The method `job`, which can change the document and reports '
          'progress.\n',
        ),
      );
      expect(source, contains('/// The key `in`: The key in.\n'));
    });

    test('holds a constant for each door, the list of them, the keys each '
        'takes through the class of its keys, and the set of the mark, and '
        'imports nothing', () {
      final String source = written[doorsFile]!;
      expect(
        parseString(content: source).unit.directives,
        isEmpty,
        reason: 'a program of the plain Dart VM imports the file',
      );
      expect(constantsOf(source), <String, String>{
        'EngineDoors.look': "'look'",
        'EngineDoors.makeLook': "'make.look'",
        'EngineDoors.all': '<String>[look, makeLook]',
        'EngineDoors.keysOf':
            '<String, List<String>>{look : <String>[LookDoorKeys.in_, '
            'LookDoorKeys.b], makeLook : <String>[]}',
        'EngineDoors.changingNothing': '<String>{look}',
        'LookDoorKeys.in_': "'in'",
        'LookDoorKeys.b': "'b'",
      });
    });

    test('documents each door by its name, the call it asks and '
        'its mark, and each key by the model\'s sentence', () {
      final String source = written[doorsFile]!;
      for (final String doc in <String>[
        '/// The door `look`, which asks the engine\'s call `look` by its own '
            'keys and changes nothing in the document.\n',
        '/// The door `make.look`, which asks the engine\'s call `look` by its '
            'own keys and can change the document.\n',
        '/// The keys of the door `look`, each as the engine spells it.\n',
        '/// The key `in`: The key in.\n',
      ]) {
        expect(source, contains(doc));
      }
    });

    test('marks the tools the surface marks as changing nothing in a set of '
        'the class of the tools', () {
      expect(
        constantsOf(written[toolsFile]!)['EngineTools.changingNothing'],
        '<String>{getThing}',
      );
    });

    test('holds the engine\'s tick, and no view where the surface describes '
        'no reply', () {
      expect(
        constantsOf(written[countsFile]!)['FacadeCounts.ticksPerSecond'],
        '600',
      );
      final CompilationUnit replies = parseString(
        content: written[repliesFile]!,
      ).unit;
      expect(replies.declarations, isEmpty);
      expect(replies.directives, isEmpty);
    });

    test('counts the methods and the doors it names', () {
      final Map<String, String> counts = constantsOf(written[countsFile]!);
      expect(counts['FacadeCounts.tableMethods'], '2');
      expect(counts['FacadeCounts.doors'], '2');
    });
  });
}
