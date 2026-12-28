// The generator run on the command line the gate hands it, the folder of a built parent before the place
// to write: on folders that hold no model it can read, and on the model of the pinned parent.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:craft_gate/craft_gate.dart';
import 'package:effects_dart/src/generated/engine_doors.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:effects_dart/src/generated/engine_tools.dart';
import 'package:effects_dart/src/generated/facade_counts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/generate.dart' show facadeModelFile, surfaceFile;
import '../../tool/generator/dart_words.dart';
import '../../tool/generator/docs.dart';
import '../../tool/generator/emit.dart' show keysFile;
import '../../tool/generator/key_types.dart' show referenceFile, referenceType;
import '../../tool/generator/model.dart';
import '../../tool/generator/plan.dart' show fileNameOf, keysClassOf, prefixOf;
import '../support/doc_checks.dart';
import '../support/built_parent.dart';
import '../support/declared_constants.dart';
import '../support/hand_written_keys.dart' show keysDeclared;
import '../support/model_builder.dart';
import '../support/workbench.dart';

/// How long the one compiling of the generator may take before it is taken for hung.
const Duration compileBound = Duration(minutes: 3);

/// How long a test that runs the generator on the pinned parent's model may take before it is taken
/// for hung: each run on that model is seconds of work, which a machine under load stretches past the
/// half minute a test stands with by default. It is the bound every long test of this package carries.
const Timeout generateBound = Timeout(Duration(minutes: 10));

/// The generator compiled once, for every test of this file to start.
///
/// Every test starts the generator as a program of its own, some more than once. Started with
/// `dart run`, each start compiles it first, which is most of what a start costs and what a machine under
/// load stretches past the half minute a test is given. Compiled once, a start costs a fraction of a
/// second, so a test that hands it no model it can read keeps that half minute, and a generator that
/// hangs is named within it. A run on the pinned parent's model has the work itself beside the start,
/// and its test has [generateBound].
late File compiledGenerator;

/// Compiles the generator into [folder], or fails naming what the compiler said or that it hung.
Future<File> compileGenerator(Directory folder) async {
  final File kernel = File(p.join(folder.path, 'generate.dill'));
  final Process compile = await Process.start('dart', <String>[
    'compile',
    'kernel',
    'tool/generate.dart',
    '-o',
    kernel.path,
  ], workingDirectory: repositoryRoot.path);
  final Future<String> said = compile.stderr.transform(utf8.decoder).join();
  // What the compiler prints as it goes is read and dropped, so a full pipe never holds it up.
  unawaited(compile.stdout.drain<void>());
  const int hung = -1;
  final int code = await compile.exitCode.timeout(
    compileBound,
    onTimeout: () {
      compile.kill();
      return hung;
    },
  );
  if (code == hung) {
    fail('compiling tool/generate.dart did not end in $compileBound');
  }
  expect(code, 0, reason: 'compiling tool/generate.dart failed: ${await said}');
  return kernel;
}

/// Runs the generator with [arguments], as the gate does with the built parent and the place to write,
/// with [environment] added to the environment, and answers how it ended and what it printed.
///
/// A generator still running when its test ends, as one that hangs is when the test's time runs out,
/// is stopped there: a test that fails leaves no program running on a machine others share.
Future<ProcessResult> generate(
  List<String> arguments, {
  Map<String, String> environment = const <String, String>{},
}) async {
  final Process generator = await Process.start(
    'dart',
    <String>[compiledGenerator.path, ...arguments],
    workingDirectory: repositoryRoot.path,
    environment: environment,
  );
  addTearDown(generator.kill);
  final (String printed, String said, int code) = await (
    generator.stdout.transform(utf8.decoder).join(),
    generator.stderr.transform(utf8.decoder).join(),
    generator.exitCode,
  ).wait;
  return ProcessResult(generator.pid, code, printed, said);
}

Map<String, String> filesIn(Directory folder) => <String, String>{
  for (final FileSystemEntity entity in folder.listSync(recursive: true))
    if (entity is File)
      p.relative(entity.path, from: folder.path): entity.readAsStringSync(),
};

/// The facade the repository holds, each file of it by its name.
Map<String, String> heldFacade() =>
    filesIn(Directory(p.join(repositoryRoot.path, 'lib', 'src', 'generated')));

/// The names of the constructors the class [name] of the Dart [source] declares, in their order.
List<String> constructorsOf(String source, String name) => <String>[
  for (final ClassMember member
      in parseString(content: source).unit.declarations
          .whereType<ClassDeclaration>()
          .singleWhere(
            (ClassDeclaration each) => each.namePart.typeName.lexeme == name,
          )
          .body
          .members)
    if (member is ConstructorDeclaration) ?member.name?.lexeme,
];

/// The constants of the Dart [source] that are another constant of their class, by the names
/// [constantsOf] gives them, each with that one's name: the aliases of the enums' words.
Map<String, String> aliasesOf(String source) => <String, String>{
  for (final MapEntry<String, String> constant in constantsOf(source).entries)
    if (RegExp(r'^[a-z]\w*$').hasMatch(constant.value))
      constant.key: constant.value,
};

/// The module of the parent's Swift SDK that declares its own item reference, in the built parent.
const String swiftEffectsModule =
    '$builtParentSwiftPackage/Sources/CraftBridgeEffects';

/// The keys each of [requests] takes, by its name, as the generated table of them holds them.
Map<String, List<String>> keysOf(List<RequestModel> requests) =>
    <String, List<String>>{
      for (final RequestModel request in requests)
        request.name: <String>[
          for (final RequestKeyModel key in request.keys) key.key,
        ],
    };

/// Those of [requests] the model marks as changing nothing in the document.
Set<String> changingNothing(List<RequestModel> requests) => <String>{
  for (final RequestModel request in requests)
    if (!request.changesDocument) request.name,
};

/// Writes [json] as the file [name] of the stand-in parent [parent].
void writeModelFile(Directory parent, String name, Object? json) =>
    File(p.join(parent.path, name))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(json));

void main() {
  late Directory compiled;
  late Directory place;
  late Directory standIn;

  setUpAll(() async {
    compiled = Directory.systemTemp.createTempSync('real-model-generator-');
    compiledGenerator = await compileGenerator(compiled);
  });
  tearDownAll(() => compiled.deleteSync(recursive: true));

  setUp(() {
    place = Directory.systemTemp.createTempSync('real-model-');
    standIn = Directory.systemTemp.createTempSync('real-model-parent-');
  });
  tearDown(() {
    place.deleteSync(recursive: true);
    standIn.deleteSync(recursive: true);
  });

  group('on a folder that holds no model it can read', () {
    test('a command line without both the built parent and the place to write '
        'is a usage error', () async {
      for (final List<String> arguments in <List<String>>[
        <String>[],
        <String>[place.path],
        <String>[standIn.path, place.path, place.path],
      ]) {
        final ProcessResult result = await generate(arguments);
        expect(result.exitCode, 64, reason: '$arguments');
        expect(
          result.stderr,
          'usage: dart run tool/generate.dart <built parent> <folder to '
          'write>\n',
          reason: '$arguments',
        );
      }
      expect(place.listSync(), isEmpty);
    });

    test('a built parent that holds no facade model is refused by name, and '
        'nothing is written', () async {
      final ProcessResult result = await generate(<String>[
        standIn.path,
        place.path,
      ]);
      expect(result.exitCode, 1);
      expect(
        result.stderr,
        'generate: refused: the built parent ${standIn.path} holds no '
        'model/facade-model.json, which the facade is generated from\n',
      );
      expect(place.listSync(), isEmpty);
    });

    test('a built parent that holds the facade model and no surface is '
        'refused by name', () async {
      writeModelFile(
        standIn,
        facadeModelFile,
        modelJson(<Map<String, Object?>>[]),
      );
      final ProcessResult result = await generate(<String>[
        standIn.path,
        place.path,
      ]);
      expect(result.exitCode, 1);
      expect(
        result.stderr,
        'generate: refused: the built parent ${standIn.path} holds no '
        'model/api-surface.json, which the facade is generated from\n',
      );
      expect(place.listSync(), isEmpty);
    });

    test('a model of a schema version the generator does not know is refused '
        'by name, and nothing is written', () async {
      writeModelFile(
        standIn,
        facadeModelFile,
        modelJson(<Map<String, Object?>>[], schemaVersion: 2),
      );
      writeModelFile(standIn, surfaceFile, surfaceJson(<String>[]));
      final ProcessResult result = await generate(<String>[
        standIn.path,
        place.path,
      ]);
      expect(result.exitCode, 1);
      expect(
        result.stderr,
        'generate: refused: the facade model has schemaVersion 2, which this '
        'generator does not know (it reads 6)\n',
      );
      expect(place.listSync(), isEmpty);
    });
  });

  group('on the model of the pinned parent', () {
    test(
      'writes what the repository holds, byte for byte, and nothing else',
      () async {
        final Stopwatch clock = Stopwatch()..start();
        final ProcessResult result = await generate(<String>[
          builtParent().path,
          place.path,
        ]);
        clock.stop();
        expect(result.exitCode, 0, reason: '${result.stderr}');
        printOnFailure('generated in ${clock.elapsedMilliseconds} ms');
        expect(filesIn(place), heldFacade());
      },
      skip: runWithoutParent(),
      timeout: generateBound,
    );

    test(
      'writes the same bytes in another locale and another time zone',
      () async {
        final Directory other = Directory.systemTemp.createTempSync(
          'real-model-',
        );
        addTearDown(() => other.deleteSync(recursive: true));
        final String parent = builtParent().path;
        final ProcessResult first = await generate(<String>[
          parent,
          place.path,
        ]);
        final ProcessResult second = await generate(
          <String>[parent, other.path],
          environment: <String, String>{
            'LANG': 'tr_TR.UTF-8',
            'LC_ALL': 'tr_TR.UTF-8',
            'TZ': 'Pacific/Kiritimati',
          },
        );
        expect(first.exitCode, 0, reason: '${first.stderr}');
        expect(second.exitCode, 0, reason: '${second.stderr}');
        expect(filesIn(other), filesIn(place));
      },
      skip: runWithoutParent(),
      timeout: generateBound,
    );

    test('the facade says it was written from this model: its numbers, its '
        'engine, its pin and its tick, whatever they are at this pin', () {
      final FacadeModel model = FacadeModel.fromJson(parentModel());
      expect(FacadeCounts.namespaces, model.namespaces.length);
      expect(FacadeCounts.methods, model.methodCount);
      expect(FacadeCounts.parameters, model.paramCount);
      expect(FacadeCounts.enums, model.enumCount);
      expect(
        FacadeCounts.keyClasses,
        <MethodModel>[
          for (final NamespaceModel namespace in model.namespaces)
            for (final MethodModel method in namespace.methods)
              if (method.params.isNotEmpty) method,
        ].length,
      );
      expect(FacadeCounts.tableMethods, model.table.length);
      expect(FacadeCounts.doors, model.doors.length);
      expect(FacadeCounts.engineVersion, model.engineVersion);
      expect(FacadeCounts.pin, model.pin);
      expect(
        FacadeCounts.ticksPerSecond,
        Surface.fromJson(
          jsonDecode(
            File(p.join(builtParent().path, surfaceFile)).readAsStringSync(),
          ),
        ).ticksPerSecond,
      );
      expect(FacadeCounts.schemaVersion, knownSchemaVersion);
    }, skip: runWithoutParent());

    test('the method table is the model\'s: every method in its order, the '
        'keys each takes in theirs, the methods that change nothing and the '
        'methods that report progress; and the tools that change nothing are '
        'the surface\'s', () {
      final FacadeModel model = FacadeModel.fromJson(parentModel());
      final Surface surface = Surface.fromJson(parentSurface());
      expect(EngineMethods.all, <String>[
        for (final TableMethodModel method in model.table) method.name,
      ]);
      expect(EngineMethods.keysOf, keysOf(model.table));
      expect(EngineMethods.changingNothing, changingNothing(model.table));
      expect(EngineMethods.reportingProgress, <String>{
        for (final TableMethodModel method in model.table)
          if (method.reportsProgress) method.name,
      });
      expect(EngineTools.changingNothing, <String>{
        for (final SurfaceTool tool in surface.tools)
          if (!tool.changesDocument) tool.name,
      });
      // Both ways of each mark are at this pin, so neither set can pass by being empty or whole.
      expect(EngineMethods.changingNothing, isNotEmpty);
      expect(EngineMethods.changingNothing, isNot(EngineMethods.all.toSet()));
      expect(EngineTools.changingNothing, isNotEmpty);
      expect(EngineTools.changingNothing, isNot(EngineTools.all.toSet()));
    }, skip: runWithoutParent());

    test('the doors are the model\'s: every door in its order, the keys each '
        'takes in theirs, and the doors that change nothing', () {
      final List<DoorModel> doors = FacadeModel.fromJson(parentModel()).doors;
      expect(EngineDoors.all, <String>[
        for (final DoorModel door in doors) door.name,
      ]);
      expect(EngineDoors.keysOf, keysOf(doors));
      expect(EngineDoors.changingNothing, changingNothing(doors));
      expect(EngineDoors.changingNothing, isNotEmpty);
      expect(EngineDoors.changingNothing, isNot(EngineDoors.all.toSet()));
    }, skip: runWithoutParent());

    test('the constants of the keys are the model\'s: for each command that '
        'takes a key a class of exactly its keys, in the order of its '
        'parameters, each named as its parameter and holding the key as the '
        'engine spells it, and no class beside', () {
      final FacadeModel model = FacadeModel.fromJson(parentModel());
      expect(
        keysDeclared(
          File(p.join(repositoryRoot.path, 'lib', 'src', 'generated', keysFile))
              .readAsStringSync(),
        ),
        <String, List<(String, String)>>{
          for (final NamespaceModel namespace in model.namespaces)
            for (final MethodModel method in namespace.methods)
              if (method.params.isNotEmpty)
                keysClassOf(namespace, method): <(String, String)>[
                  for (final ParamModel param in method.params)
                    (escapeName(param.name), param.key),
                ],
        },
      );
    }, skip: runWithoutParent());

    test('the aliases of the enums are the model\'s: beside the word each '
        'stands for a constant of its name, and none beside', () {
      final FacadeModel model = FacadeModel.fromJson(parentModel());
      final Map<String, String> held = heldFacade();
      expect(
        <String, String>{
          for (final String source in held.values) ...aliasesOf(source),
        },
        <String, String>{
          for (final NamespaceModel namespace in model.namespaces)
            for (final EnumModel each in namespace.enums)
              for (final AliasModel alias in each.aliases)
                '${prefixOf(namespace.typeName)}${each.name}'
                    '.${escapeName(alias.name)}': escapeName(
                  each.cases
                      .singleWhere((CaseModel one) => one.value == alias.of)
                      .name,
                ),
        },
      );
    }, skip: runWithoutParent());

    test(
      'an alias the model gains is in its enum on the next generate, with '
      'nothing else edited and nothing else changed',
      () async {
        final Map<String, Object?> json = parentModel();
        List<Map<String, Object?>> listed(
          Map<String, Object?> of,
          String key,
        ) => (of[key]! as List<Object?>).cast<Map<String, Object?>>();
        final (
          Map<String, Object?> namespace,
          Map<String, Object?> gaining,
        ) = <(Map<String, Object?>, Map<String, Object?>)>[
          for (final Map<String, Object?> namespace in listed(
            json,
            'namespaces',
          ))
            for (final Map<String, Object?> each in listed(namespace, 'enums'))
              if (!each.containsKey('aliases')) (namespace, each),
        ].first;
        final Map<String, Object?> word = listed(gaining, 'cases').last;
        gaining['aliases'] = <Object?>[
          <String, Object?>{'name': 'aliasAddedHere', 'of': word['value']},
        ];
        writeModelFile(standIn, facadeModelFile, json);
        writeModelFile(standIn, surfaceFile, parentSurface());
        final ProcessResult result = await generate(<String>[
          standIn.path,
          place.path,
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        final Map<String, String> held = heldFacade();
        final Map<String, String> written = filesIn(place);
        expect(written.keys.toSet(), held.keys.toSet());
        final String typeName = namespace['typeName']! as String;
        final String file = fileNameOf(typeName);
        expect(
          <String>[
            for (final String each in held.keys)
              if (written[each] != held[each]) each,
          ],
          <String>[file],
        );
        expect(aliasesOf(written[file]!), <String, String>{
          ...aliasesOf(held[file]!),
          '${prefixOf(typeName)}${gaining['name']}.aliasAddedHere': escapeName(
            word['name']! as String,
          ),
        });
      },
      skip: runWithoutParent(),
      timeout: generateBound,
    );

    test(
      'the item reference is the model\'s and the Swift SDK\'s: a '
      'constructor for each form of the model, in its order, named as the '
      'form, and the cases of the SDK\'s own reference are those forms',
      () async {
        final Directory parent = builtParent();
        final List<String> forms = <String>[
          for (final ReferenceFormModel form in FacadeModel.fromJson(
            parentModel(),
          ).referenceForms)
            form.form,
        ];
        expect(
          constructorsOf(
            File(
              p.join(
                repositoryRoot.path,
                'lib',
                'src',
                'generated',
                referenceFile,
              ),
            ).readAsStringSync(),
            referenceType,
          ),
          forms,
        );
        final Directory scratch = Directory.systemTemp.createTempSync(
          'reference-cases-',
        );
        addTearDown(() => scratch.deleteSync(recursive: true));
        final (
          files: List<List<SwiftSymbol>>? declared,
          :String? problem,
        ) = await symbolsDeclaredIn(SystemShell(), <File>[
          for (final FileSystemEntity entity in Directory(
            p.join(parent.path, swiftEffectsModule),
          ).listSync(recursive: true))
            if (entity is File && p.extension(entity.path) == '.swift') entity,
        ], scratch);
        expect(problem, isNull);
        // The language server names a case that carries a value with its label after it, as Swift writes
        // a compound name (`number(_:)`), so a form is the name before it. The SDK orders its
        // cases its own way.
        expect(<String>[
          for (final List<SwiftSymbol> file in declared!)
            for (final SwiftSymbol symbol in file)
              if (symbol.name == referenceType && symbol.isType)
                for (final SwiftSymbol each in symbol.children)
                  if (each.kind == SwiftSymbol.enumCaseKind)
                    each.name.split('(').first,
        ], unorderedEquals(forms));
      },
      skip: runWithoutParent(),
    );

    test('escapes every doc sentence of the model, and every tool\'s, so that '
        'no reference is made and a reader is shown the engine\'s words', () {
      final FacadeModel model = FacadeModel.fromJson(parentModel());
      final Surface surface = Surface.fromJson(parentSurface());
      final List<String> sentences = <String>[
        for (final SurfaceTool tool in surface.tools) tool.description,
        model.extraDoc,
        model.returnsDoc,
        model.throwsDoc,
        model.wordDoc,
        model.fromWordDoc,
        model.stepReturnsDoc,
        model.runOnlyStepReturnsDoc,
        for (final NamespaceModel n in model.namespaces) ...<String>[
          n.doc,
          for (final MethodModel m in n.methods) ...<String>[
            m.summary,
            '${m.summary} ${model.stepDoc}',
            m.detail,
            for (final ParamModel param in m.params) param.doc,
          ],
          for (final EnumModel e in n.enums) ...<String>[
            e.doc,
            for (final CaseModel c in e.cases) c.doc,
          ],
        ],
        for (final RequestModel request in <RequestModel>[
          ...model.table,
          ...model.doors,
        ])
          for (final RequestKeyModel key in request.keys) key.doc,
        for (final ReferenceFormModel form in model.referenceForms) ...<String>[
          form.doc,
          for (final WritingModel writing in form.writings) writing.text,
        ],
      ];
      // Every command has two sentences of its own at the least.
      expect(sentences.length, greaterThan(model.methodCount * 2));
      for (final String sentence in sentences) {
        expect(referencesIn(docLines(sentence)), isEmpty, reason: sentence);
        expect(
          wordsShown(escapedLines(sentence).join('\n')),
          wordsOf(sentence),
          reason: sentence,
        );
      }
    }, skip: runWithoutParent());
  });
}
