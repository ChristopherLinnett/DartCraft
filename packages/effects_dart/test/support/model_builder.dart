// Small facade models and surfaces, built in a test, in the shape the parent writes them.

import 'package:effects_dart/src/generated/engine_doors.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';

import '../../tool/generator/model.dart';
import '../../tool/generator/plan.dart';

/// The sentences every model holds once, which the writers put into every method and enum.
const String extraDoc = 'Keys the typed parameters do not cover.';

/// The reply's sentence.
const String returnsDoc = 'The engine reply.';

/// The failure's sentence.
const String throwsDoc = 'Whatever the engine refuses the call with.';

/// The sentence of an enum's word.
const String wordDoc = 'The word of this value.';

/// The sentence of making an enum value.
const String fromWordDoc = 'The value of any word.';

/// The sentence a typed step adds to its command's summary.
const String stepDoc = 'The step a call makes.';

/// The step's sentence.
const String stepReturnsDoc = 'The step, for a run or a batch.';

/// The step's sentence, for a command the batch refuses as a step.
const String runOnlyStepReturnsDoc = 'The step, for a run alone.';

/// The JSON of a key: [type] is one of the model's key types.
Map<String, Object?> paramJson(
  String key,
  String type, {
  String? name,
  bool required = false,
  String? enumName,
  String doc = 'A key.',
}) => <String, Object?>{
  'key': key,
  'name': name ?? key,
  'required': required,
  'type': type,
  'enumName': ?enumName,
  'doc': doc,
};

/// The JSON of a command of [id], whose step is named after its name unless
/// [step] names it.
Map<String, Object?> methodJson(
  String id, {
  String? name,
  String? step,
  bool inBatch = true,
  List<Map<String, Object?>> params = const <Map<String, Object?>>[],
  String summary = 'A command.',
  String detail = 'Its detail.',
}) => <String, Object?>{
  'id': id,
  'name': name ?? id.split('.').last,
  'step': step ?? '${name ?? id.split('.').last}Step',
  'inBatch': inBatch,
  'summary': summary,
  'detail': detail,
  'journal': true,
  'params': params,
};

/// The JSON of an enum of [command]'s [key] with [words] as its cases, and with [aliases], each an
/// alias and the word it stands for, under a key the parent leaves out where there is none.
Map<String, Object?> enumJson(
  String name,
  String command,
  String key,
  List<String> words, {
  List<String>? names,
  List<(String, String)> aliases = const <(String, String)>[],
}) => <String, Object?>{
  'name': name,
  'command': command,
  'key': key,
  'doc': 'The values of the key.',
  'cases': <Map<String, Object?>>[
    for (int at = 0; at < words.length; at++)
      <String, Object?>{
        'name': names?[at] ?? words[at],
        'value': words[at],
        'doc': 'The value `${words[at]}`.',
      },
  ],
  if (aliases.isNotEmpty)
    'aliases': <Map<String, Object?>>[
      for (final (String alias, String of) in aliases)
        <String, Object?>{'name': alias, 'of': of},
    ],
};

String _typeNameOf(String path) =>
    '${path.split('.').map((String part) => '${part[0].toUpperCase()}${part.substring(1)}').join()}Commands';

/// The JSON of the namespace at [path], whose type, name and parent follow
/// from the path unless they are given.
Map<String, Object?> namespaceJson(
  String path, {
  String? typeName,
  String? name,
  String? parent,
  List<Map<String, Object?>> methods = const <Map<String, Object?>>[],
  List<Map<String, Object?>> enums = const <Map<String, Object?>>[],
}) {
  final List<String> parts = path.split('.');
  return <String, Object?>{
    'path': path,
    'typeName': typeName ?? _typeNameOf(path),
    'name': name ?? parts.last,
    if (parent != null)
      'parent': parent
    else if (parts.length > 1)
      'parent': _typeNameOf(parts.take(parts.length - 1).join('.')),
    'doc': 'The `$path` commands.',
    'methods': methods,
    'enums': enums,
  };
}

/// The JSON of a method of the engine's method table named [name], which takes [keys] and is
/// marked as [changesDocument] says and as reporting progress where [progress] says so.
Map<String, Object?> tableMethodJson(
  String name, {
  List<String> keys = const <String>[],
  bool changesDocument = true,
  bool progress = false,
}) => <String, Object?>{
  'changesDocument': changesDocument,
  'keys': _requestKeysJson(keys),
  'name': name,
  'progress': progress,
};

/// The JSON of a door of the engine's named [name], a request of [call] (its own name when none is
/// given), which takes [keys] and is marked as [changesDocument] says.
Map<String, Object?> doorJson(
  String name, {
  String? call,
  List<String> keys = const <String>[],
  bool changesDocument = true,
}) => <String, Object?>{
  'call': call ?? name,
  'changesDocument': changesDocument,
  'keys': _requestKeysJson(keys),
  'name': name,
};

List<Map<String, Object?>> _requestKeysJson(List<String> keys) =>
    <Map<String, Object?>>[
      for (final String key in keys)
        <String, Object?>{
          'doc': 'The key $key.',
          'name': key,
          'required': false,
          'type': 'json',
        },
    ];

/// The JSON of the engine's method table as the package's generated `EngineMethods` holds it,
/// marks and keys alike: a facade written from a model of it writes the methods and the keys the
/// package's own sources name, which they need to compile beside it.
List<Map<String, Object?>> packageTableJson() => <Map<String, Object?>>[
  for (final String method in EngineMethods.all)
    tableMethodJson(
      method,
      keys: EngineMethods.keysOf[method]!,
      changesDocument: !EngineMethods.changingNothing.contains(method),
      progress: EngineMethods.reportingProgress.contains(method),
    ),
];

/// The JSON of the engine's doors as the package's generated `EngineDoors` holds them, for what
/// [packageTableJson] is.
List<Map<String, Object?>> packageDoorsJson() => <Map<String, Object?>>[
  for (final String door in EngineDoors.all)
    doorJson(
      door,
      keys: EngineDoors.keysOf[door]!,
      changesDocument: !EngineDoors.changingNothing.contains(door),
    ),
];

/// The JSON of a form of reference named [form], written first in [shape] as [text] and then as
/// each of [more], and read by a layer as [reads].
Map<String, Object?> referenceFormJson(
  String form,
  String shape,
  String text, {
  List<Map<String, Object?>> more = const <Map<String, Object?>>[],
  String reads = 'id',
}) => <String, Object?>{
  'form': form,
  'doc': 'The form `$form`.',
  'writings': <Map<String, Object?>>[
    <String, Object?>{'shape': shape, 'text': text},
    ...more,
  ],
  'readings': <Map<String, Object?>>[
    <String, Object?>{'item': 'layer', 'reads': reads},
  ],
};

/// The JSON of the forms of reference the package's own sources make, each first written in the
/// words the pinned model writes it in: a facade written from a model of them holds the reference
/// those sources compile against.
List<Map<String, Object?>> packageReferenceFormsJson() =>
    <Map<String, Object?>>[
      referenceFormJson('number', 'number', 'the id'),
      referenceFormJson('place', 'string', '"#" followed by the place'),
      referenceFormJson('name', 'string', "the name's text"),
      referenceFormJson('id', 'string', '"@" followed by the id'),
    ];

/// The JSON of a model of [namespaces], whose method table is [table], or the package's own
/// ([packageTableJson]) when none is given, whose doors are [doors], or the package's own
/// ([packageDoorsJson]), and whose forms of reference are [referenceForms], or the package's own
/// ([packageReferenceFormsJson]).
Map<String, Object?> modelJson(
  List<Map<String, Object?>> namespaces, {
  Object? schemaVersion = knownSchemaVersion,
  Map<String, Object?>? sdkTypes,
  Object? stepType = knownStepType,
  List<Map<String, Object?>>? table,
  List<Map<String, Object?>>? doors,
  List<Map<String, Object?>>? referenceForms,
}) => <String, Object?>{
  'schemaVersion': schemaVersion,
  'app': 'effectcraft',
  'engineVersion': '1.2.3',
  'pin': 'abc12345',
  'engine': 'engine',
  'extra': 'extra',
  'extraDoc': extraDoc,
  'returnsDoc': returnsDoc,
  'throwsDoc': throwsDoc,
  'wordDoc': wordDoc,
  'fromWordDoc': fromWordDoc,
  'stepType': stepType,
  'stepDoc': stepDoc,
  'stepReturnsDoc': stepReturnsDoc,
  'runOnlyStepReturnsDoc': runOnlyStepReturnsDoc,
  'sdkTypes':
      sdkTypes ??
      <String, Object?>{
        'color': 'CraftColor',
        'json': 'JSONValue',
        'ref': 'ItemReference',
        'vec2': 'Vec2',
        'vec3': 'Vec3',
      },
  'namespaces': namespaces,
  'methods': table ?? packageTableJson(),
  'doors': doors ?? packageDoorsJson(),
  'referenceForms': referenceForms ?? packageReferenceFormsJson(),
};

/// The JSON of a surface whose callable commands are [callable], and whose tools are [tools], each
/// marked as changing the document but those [reading] names. The tool or the command [replies]
/// names answers the shape given for it.
Map<String, Object?> surfaceJson(
  Iterable<String> callable, {
  Iterable<String> refused = const <String>[],
  Iterable<String> tools = const <String>[],
  Iterable<String> reading = const <String>[],
  Map<String, Object?> replies = const <String, Object?>{},
}) => <String, Object?>{
  'app': 'effectcraft',
  'engineVersion': '1.2.3',
  'pin': 'abc12345',
  'ticksPerSecond': 600,
  'commands': <Map<String, Object?>>[
    for (final String id in callable)
      <String, Object?>{
        'id': id,
        'label': 'A command.',
        ..._repliesJson(replies[id]),
        'journal': true,
        'keys': <Object?>[],
        'params': '{}',
        'refusedUnderConfinement': false,
        'withheldByPlugin': false,
      },
    for (final String id in refused)
      <String, Object?>{
        'id': id,
        'label': 'A refused command.',
        ..._repliesJson(replies[id]),
        'journal': true,
        'keys': <Object?>[],
        'params': '{}',
        'refusedUnderConfinement': true,
        'withheldByPlugin': false,
      },
  ],
  'tools': <Map<String, Object?>>[
    for (final String tool in tools)
      <String, Object?>{
        'name': tool,
        'description': 'A tool.',
        'bridgeOnly': false,
        'changesDocument': !reading.contains(tool),
        'refusedUnderConfinement': false,
        'inputSchema': <String, Object?>{},
        ..._repliesJson(replies[tool]),
      },
  ],
};

/// The descriptions of a reply of [shape], if one is given: the form of no argument, and beside it
/// one an argument picks, which nothing is written from.
Map<String, Object?> _repliesJson(Object? shape) => <String, Object?>{
  if (shape != null)
    'replies': <Map<String, Object?>>[
      <String, Object?>{'arguments': <String, Object?>{}, 'shape': shape},
      <String, Object?>{
        'arguments': <String, Object?>{'flat': true},
        'shape': shapeJson(<String>['object']),
      },
    ],
};

/// The JSON of the shape of a value of the JSON [types].
Map<String, Object?> shapeJson(
  List<String> types, {
  bool optional = false,
  Map<String, Object?>? fields,
  Object? items,
  Object? entries,
}) => <String, Object?>{
  'types': types,
  if (optional) 'optional': true,
  'fields': ?fields,
  'items': ?items,
  'entries': ?entries,
};

/// The ids of the methods of [namespaces] as JSON.
List<String> idsOf(List<Map<String, Object?>> namespaces) => <String>[
  for (final Map<String, Object?> namespace in namespaces)
    for (final Object? method in namespace['methods']! as List<Object?>)
      (method! as Map<String, Object?>)['id']! as String,
];

/// What [planFacade] makes of [namespaces], with a surface of just their
/// methods, of the commands [refused] that no app can call and of [tools],
/// those [reading] names marked as changing nothing,
/// the method table [table] or the package's own, the doors [doors] or the
/// package's own, the forms of reference [referenceForms] or the package's own,
/// and the shapes [replies] gives the tools and the commands it names, within
/// the real package's scope.
FacadePlan planOf(
  List<Map<String, Object?>> namespaces,
  GenerationScope scope, {
  Iterable<String> refused = const <String>[],
  Iterable<String> tools = const <String>[],
  Iterable<String> reading = const <String>[],
  List<Map<String, Object?>>? table,
  List<Map<String, Object?>>? doors,
  List<Map<String, Object?>>? referenceForms,
  Map<String, Object?> replies = const <String, Object?>{},
}) => planFacade(
  FacadeModel.fromJson(
    modelJson(
      namespaces,
      table: table,
      doors: doors,
      referenceForms: referenceForms,
    ),
  ),
  Surface.fromJson(
    surfaceJson(
      idsOf(namespaces),
      refused: refused,
      tools: tools,
      reading: reading,
      replies: replies,
    ),
  ),
  scope,
);
