// What the generated facade really declares, weighed against what the generator says it wrote and against
// the hand-written Dart beside it. Nothing here reads the parent, so the hosted run holds it too.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:effects_dart/effects_dart.dart'
    show
        CameraDollyMode,
        CameraOrbitMode,
        CameraPanMode,
        JsonRepresentable,
        RunStep;
import 'package:effects_dart/src/generated/engine_command_ids.dart';
import 'package:effects_dart/src/generated/engine_doors.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:effects_dart/src/generated/engine_tools.dart';
import 'package:effects_dart/src/generated/facade_counts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../tool/generator/emit.dart'
    show
        barrelFile,
        commandIdsFile,
        countsFile,
        doorsFile,
        keysFile,
        methodsFile,
        repliesFile,
        toolsFile;
import '../tool/generator/key_types.dart' show referenceFile;
import 'support/hand_written_keys.dart' show keysDeclared;
import 'support/hand_written_names.dart';
import 'support/workbench.dart';

/// The files of the generated folder that are no namespace's.
const Set<String> constantFiles = <String>{
  barrelFile,
  toolsFile,
  commandIdsFile,
  countsFile,
  doorsFile,
  keysFile,
  methodsFile,
  referenceFile,
  repliesFile,
};

/// The classes of the commands' keys the generated folder declares, each with its constants.
Map<String, List<(String, String)>> keyClasses() => keysDeclared(
  File(p.join(generatedFolder.path, keysFile)).readAsStringSync(),
);

Directory get generatedFolder =>
    Directory(p.join(repositoryRoot.path, 'lib', 'src', 'generated'));

/// Every namespace file of the generated folder, parsed.
Map<String, CompilationUnit> namespaceFiles() => <String, CompilationUnit>{
  for (final FileSystemEntity entity in generatedFolder.listSync())
    if (entity is File &&
        entity.path.endsWith('.dart') &&
        !constantFiles.contains(p.basename(entity.path)))
      p.basename(entity.path): parseString(content: entity.readAsStringSync())
          .unit,
};

/// The call of the generated entry's [entry] that [member]'s body is, which a method of the facade,
/// and a step, is written as alone.
MethodInvocation entryCall(MethodDeclaration member, String entry) {
  final FunctionBody body = member.body;
  expect(body, isA<ExpressionFunctionBody>(), reason: member.name.lexeme);
  final Expression call = (body as ExpressionFunctionBody).expression;
  expect(call, isA<MethodInvocation>(), reason: member.name.lexeme);
  final MethodInvocation invocation = call as MethodInvocation;
  expect(invocation.target.toString(), 'GeneratedCommandEntry');
  expect(invocation.methodName.name, entry, reason: member.name.lexeme);
  return invocation;
}

/// The command id [invocation], a call of the generated entry, hands on: the argument after the
/// engine for a call, and the first for a step, which takes no engine.
Argument commandIdOf(MethodInvocation invocation) =>
    invocation.argumentList.arguments[invocation.methodName.name == 'step'
        ? 0
        : 1];

bool isEnum(ClassDeclaration declaration) =>
    declaration.implementsClause?.interfaces.any(
      (NamedType type) => type.name.lexeme == 'JsonRepresentable',
    ) ??
    false;

Iterable<ClassDeclaration> classesOf(CompilationUnit unit) =>
    unit.declarations.whereType<ClassDeclaration>();

void main() {
  final Map<String, CompilationUnit> files = namespaceFiles();
  final List<ClassDeclaration> namespaces = <ClassDeclaration>[
    for (final CompilationUnit unit in files.values)
      for (final ClassDeclaration each in classesOf(unit))
        if (!isEnum(each)) each,
  ];
  final List<MethodDeclaration> methods = <MethodDeclaration>[
    for (final ClassDeclaration each in namespaces)
      for (final ClassMember member in each.body.members)
        if (member is MethodDeclaration && !member.isGetter && !member.isStatic)
          member,
  ];
  final List<MethodDeclaration> steps = <MethodDeclaration>[
    for (final ClassDeclaration each in namespaces)
      for (final ClassMember member in each.body.members)
        if (member is MethodDeclaration && member.isStatic) member,
  ];

  group('what the facade declares is what the generator says it wrote', () {
    test('namespaces', () {
      expect(namespaces, hasLength(FacadeCounts.namespaces));
      expect(files, hasLength(FacadeCounts.namespaces));
    });

    test('methods', () => expect(methods, hasLength(FacadeCounts.methods)));

    test('steps, one for each command', () {
      expect(steps, hasLength(FacadeCounts.methods));
    });

    test('parameters, those of every method but its extra keys', () {
      int count = 0;
      for (final MethodDeclaration method in methods) {
        count += method.parameters!.parameters.length - 1;
      }
      expect(count, FacadeCounts.parameters);
    });

    test('enums', () {
      expect(<ClassDeclaration>[
        for (final CompilationUnit unit in files.values)
          for (final ClassDeclaration each in classesOf(unit))
            if (isEnum(each)) each,
      ], hasLength(FacadeCounts.enums));
    });

    test('tools', () {
      expect(EngineTools.all, hasLength(FacadeCounts.tools));
      expect(EngineTools.all.toSet(), hasLength(FacadeCounts.tools));
    });

    test('the methods of the engine\'s method table, each with its keys', () {
      expect(EngineMethods.all, hasLength(FacadeCounts.tableMethods));
      expect(EngineMethods.all.toSet(), hasLength(FacadeCounts.tableMethods));
      expect(EngineMethods.keysOf.keys, EngineMethods.all);
      expect(EngineMethods.all, containsAll(EngineMethods.changingNothing));
      expect(EngineMethods.all, containsAll(EngineMethods.reportingProgress));
      expect(EngineTools.all, containsAll(EngineTools.changingNothing));
    });

    test('the engine\'s doors, each with its keys', () {
      expect(EngineDoors.all, hasLength(FacadeCounts.doors));
      expect(EngineDoors.all.toSet(), hasLength(FacadeCounts.doors));
      expect(EngineDoors.keysOf.keys, EngineDoors.all);
      expect(EngineDoors.all, containsAll(EngineDoors.changingNothing));
    });

    test('the command ids are the ids the methods call, and the ids the '
        'steps make', () {
      for (final (List<MethodDeclaration> members, String entry)
          in <(List<MethodDeclaration>, String)>[
            (methods, 'command'),
            (steps, 'step'),
          ]) {
        final Set<String> called = <String>{};
        for (final MethodDeclaration member in members) {
          final MethodInvocation invocation = entryCall(member, entry);
          final Argument id = commandIdOf(invocation);
          expect(id, isA<SimpleStringLiteral>(), reason: member.name.lexeme);
          expect(
            called.add((id as SimpleStringLiteral).value),
            isTrue,
            reason: id.value,
          );
        }
        expect(called, EngineCommandIds.all.toSet(), reason: entry);
      }
      expect(EngineCommandIds.all, hasLength(FacadeCounts.methods));
    });

    test('each step takes the parameters its call takes and hands them to '
        'the entry as its call does, so a step and a call given the same '
        'arguments carry the same keys', () {
      final Map<String, MethodDeclaration> callOf = <String, MethodDeclaration>{
        for (final MethodDeclaration method in methods)
          (commandIdOf(
            entryCall(method, 'command'),
          ) as SimpleStringLiteral).value: method,
      };
      for (final MethodDeclaration step in steps) {
        final String id =
            (commandIdOf(entryCall(step, 'step')) as SimpleStringLiteral).value;
        final MethodDeclaration call = callOf[id]!;
        expect(step.returnType?.toSource(), '$RunStep', reason: id);
        expect(
          step.parameters!.toSource(),
          call.parameters!.toSource(),
          reason: id,
        );
        final List<Argument> handed = entryCall(
          step,
          'step',
        ).argumentList.arguments;
        expect(
          <String>[for (final Argument argument in handed) '$argument'],
          <String>[
            for (final Argument argument in entryCall(
              call,
              'command',
            ).argumentList.arguments.skip(1))
              '$argument',
          ],
          reason: id,
        );
      }
    });

    // The generator writes a method's keys in the order of its parameters, and its extra keys
    // last, so a parameter left out, given twice, handed to another key's place or turned into
    // something else is told apart from the one it should be by its place alone.
    test('no method turns a value of its own: each parameter is handed on as '
        'it is, once and in its own place, and the extra keys last, so '
        'jsonNull is written once, by the entry', () {
      for (final MethodDeclaration method in methods) {
        final String name = method.name.lexeme;
        final List<Argument> arguments =
            ((method.body as ExpressionFunctionBody).expression
                    as MethodInvocation)
                .argumentList
                .arguments;
        expect(arguments, hasLength(4), reason: name);
        final List<String> parameters = <String>[
          for (final FormalParameter parameter in method.parameters!.parameters)
            parameter.name!.lexeme,
        ];
        final Argument keys = arguments[2];
        expect(keys, isA<SetOrMapLiteral>(), reason: name);
        expect(
          <String>[
            for (final CollectionElement element
                in (keys as SetOrMapLiteral).elements)
              switch (element) {
                MapLiteralEntry(
                  value: SimpleIdentifier(name: final String parameter),
                ) =>
                  parameter,
                _ => '$element',
              },
          ],
          parameters.sublist(0, parameters.length - 1),
          reason: name,
        );
        expect('${arguments[3]}', 'extra: ${parameters.last}', reason: name);
      }
    });

    test('the keys: a class of them for each command that takes one, holding '
        'a constant for each key the facade types', () {
      final Map<String, List<(String, String)>> keys = keyClasses();
      expect(keys, hasLength(FacadeCounts.keyClasses));
      expect(<(String, String)>[
        for (final List<(String, String)> constants in keys.values)
          ...constants,
      ], hasLength(FacadeCounts.parameters));
    });

    test('each call and each step writes every key through a constant of '
        'the class of its command\'s keys, named as the parameter that sends '
        'it: one class for a command\'s call and its step, and none for two '
        'commands', () {
      final Map<String, Set<String>> declared = <String, Set<String>>{
        for (final MapEntry<String, List<(String, String)>> each
            in keyClasses().entries)
          each.key: <String>{for (final (String name, _) in each.value) name},
      };
      final Map<String, String> classOf = <String, String>{};
      for (final (List<MethodDeclaration> members, String entry)
          in <(List<MethodDeclaration>, String)>[
            (methods, 'command'),
            (steps, 'step'),
          ]) {
        for (final MethodDeclaration member in members) {
          final MethodInvocation invocation = entryCall(member, entry);
          final String id =
              (commandIdOf(invocation) as SimpleStringLiteral).value;
          final SetOrMapLiteral keys =
              invocation
                      .argumentList
                      .arguments[entry == 'step' ? 1 : 2]
                      .argumentExpression
                  as SetOrMapLiteral;
          for (final CollectionElement element in keys.elements) {
            final MapLiteralEntry written = element as MapLiteralEntry;
            expect(written.key, isA<PrefixedIdentifier>(), reason: id);
            final PrefixedIdentifier constant =
                written.key as PrefixedIdentifier;
            final String holder = constant.prefix.name;
            expect(
              constant.identifier.name,
              (written.value as SimpleIdentifier).name,
              reason: '$id: a key is the constant named as its parameter',
            );
            expect(
              declared[holder],
              contains(constant.identifier.name),
              reason: id,
            );
            expect(classOf.putIfAbsent(id, () => holder), holder, reason: id);
          }
        }
      }
      expect(
        classOf.values.toSet(),
        hasLength(classOf.length),
        reason: 'two commands write their keys through one class',
      );
      expect(classOf.values.toSet(), declared.keys.toSet());
    });

    test('the engine version and pin are the engine\'s own spelling of '
        'them, and the schema the one this generator reads', () {
      expect(FacadeCounts.engineVersion, matches(RegExp(r'^\d+\.\d+\.\d+')));
      // The model's contract lets the parent write a pin of eight characters or more.
      expect(FacadeCounts.pin, matches(RegExp(r'^[0-9a-f]{8,40}$')));
      expect(FacadeCounts.schemaVersion, 6);
    });
  });

  test('the facade names the three aliases the engine states of a camera '
      'mode: each constant is the value of its word, and a value made from an '
      'alias\'s text is not equal to it and is sent as written', () {
    for (final (
          String alias,
          JsonRepresentable named,
          JsonRepresentable word,
          JsonRepresentable Function(String word) make,
        )
        in <
          (
            String,
            JsonRepresentable,
            JsonRepresentable,
            JsonRepresentable Function(String),
          )
        >[
          (
            'toCameraTarget',
            CameraDollyMode.toCameraTarget,
            CameraDollyMode.toCameraPoi,
            CameraDollyMode.new,
          ),
          (
            'aroundCameraTarget',
            CameraOrbitMode.aroundCameraTarget,
            CameraOrbitMode.aroundCameraPoi,
            CameraOrbitMode.new,
          ),
          (
            'toCameraTarget',
            CameraPanMode.toCameraTarget,
            CameraPanMode.cameraPoi,
            CameraPanMode.new,
          ),
        ]) {
      expect(named, same(word));
      expect(make(alias), isNot(named));
      expect(make(alias).toJson(), alias);
    }
  });

  group('every doc comment of the facade', () {
    test('holds no reference but to the parameter of its own method', () {
      for (final MapEntry<String, CompilationUnit> file in files.entries) {
        for (final ClassDeclaration each in classesOf(file.value)) {
          expect(
            each.documentationComment?.references ?? const <CommentReference>[],
            isEmpty,
            reason: '${file.key}: ${each.namePart.typeName.lexeme}',
          );
          for (final ClassMember member in each.body.members) {
            final Comment? comment = member.documentationComment;
            if (comment == null) continue;
            final Set<String> allowed = <String>{
              if (member is MethodDeclaration)
                for (final FormalParameter parameter
                    in member.parameters?.parameters ??
                        const <FormalParameter>[])
                  parameter.name!.lexeme,
            };
            for (final CommentReference reference in comment.references) {
              expect(
                allowed,
                contains(reference.expression.toSource()),
                reason: '${file.key}: ${each.namePart.typeName.lexeme}',
              );
            }
          }
        }
      }
    });
  });

  group('hand-written Dart names no engine command, no tool, no method of the '
      'method table and no door', () {
    // A tool, a method or a door whose name is one plain word is no part of this list: a string equal to it
    // may be a reply's key as well, so review holds that such a name is written through its constant.
    final Set<String> names = unmistakableNames(<String>[
      ...EngineCommandIds.all,
      ...EngineTools.all,
      ...EngineMethods.all,
      ...EngineDoors.all,
    ]);

    test('under lib/, outside the generated folder', () {
      final Map<String, Set<String>> found = <String, Set<String>>{};
      for (final FileSystemEntity entity in Directory(
        p.join(repositoryRoot.path, 'lib'),
      ).listSync(recursive: true)) {
        if (entity is! File ||
            !entity.path.endsWith('.dart') ||
            p.isWithin(generatedFolder.path, entity.path)) {
          continue;
        }
        final Set<String> named = literalsIn(entity.readAsStringSync())
            .intersection(names);
        if (named.isNotEmpty) {
          found[p.relative(entity.path, from: repositoryRoot.path)] = named;
        }
      }
      expect(found, isEmpty);
    });

    test('is read from string literals of every form', () {
      const String source = r'''
const a = 'layer.addMask';
const b = "undo";
const c = 'x' 'y';
const d = r'raw.text';
const e = 'a ${1} layer.align b';
const f = ['get_state', <String, Object?>{'k': 'v'}];
const g = 'comp.' 'open';
const h = 'edit.' r'history' ".list";
''';
      final Set<String> literals = literalsIn(source);
      expect(
        literals,
        containsAll(<String>[
          'layer.addMask',
          'undo',
          'x',
          'y',
          'raw.text',
          'get_state',
          'k',
          'v',
          'comp.open',
          'edit.history.list',
        ]),
      );
      expect(
        literals.intersection(<String>{'layer.addMask', 'undo', 'get_state'}),
        hasLength(3),
      );
    });

    test('holds a name only when a string equal to it can be nothing else: a '
        'name that is one plain word is left to review', () {
      // Names of this test's own making, in each shape the engine writes one and in shapes it does not.
      expect(
        unmistakableNames(<String>[
          'made.up',
          'made.up.deeper',
          'two_words',
          'three_word_name',
          'word',
          'word2',
          'camelWord',
          'Word',
          'kebab-word',
          'two words',
        ]),
        <String>{
          'made.up',
          'made.up.deeper',
          'two_words',
          'three_word_name',
          'camelWord',
          'Word',
          'kebab-word',
          'two words',
        },
      );
      // Honest code that reads a reply by a key spelled as a plain-word tool names no tool; the same
      // code naming a tool of two words, or a command, does.
      const String source = r'''
final a = reply['word'];
final b = reply['word2'] ?? 'two_words';
final c = <String>['made.up'];
''';
      expect(
        literalsIn(source).intersection(
          unmistakableNames(<String>['word', 'word2', 'two_words', 'made.up']),
        ),
        <String>{'two_words', 'made.up'},
      );
    });

    test(
      'holds every command id, none being a plain word, every tool of '
      'more than one word, and every method and door of more than one word',
      () {
        expect(EngineCommandIds.all.where(isPlainWord), isEmpty);
        expect(names, containsAll(EngineCommandIds.all));
        for (final String tool in EngineTools.all) {
          expect(names.contains(tool), tool.contains('_'), reason: tool);
        }
        for (final String asked in <String>[
          ...EngineMethods.all,
          ...EngineDoors.all,
        ]) {
          expect(names.contains(asked), !isPlainWord(asked), reason: asked);
        }
        expect(
          names,
          containsAll(<String>[
            EngineMethods.templateOpen,
            EngineMethods.saveAs,
            EngineMethods.previewRequest,
            EngineDoors.templateFrame,
          ]),
        );
      },
    );

    test('has a list to read: the tools and the command ids are not empty', () {
      expect(names, isNotEmpty);
      expect(EngineTools.all, contains('get_state'));
      expect(EngineCommandIds.layerAddMask, 'layer.addMask');
    });
  });
}
