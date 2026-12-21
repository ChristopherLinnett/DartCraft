// Small facade models and surfaces, built in a test, in the shape the parent writes them.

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

/// The JSON of an enum of [command]'s [key] with [words] as its cases.
Map<String, Object?> enumJson(
  String name,
  String command,
  String key,
  List<String> words, {
  List<String>? names,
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

/// The JSON of a model of [namespaces].
Map<String, Object?> modelJson(
  List<Map<String, Object?>> namespaces, {
  Object? schemaVersion = knownSchemaVersion,
  Map<String, Object?>? sdkTypes,
  Object? stepType = knownStepType,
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
};

/// The JSON of a surface whose callable commands are [callable].
Map<String, Object?> surfaceJson(
  Iterable<String> callable, {
  Iterable<String> refused = const <String>[],
  Iterable<String> tools = const <String>[],
}) => <String, Object?>{
  'app': 'effectcraft',
  'engineVersion': '1.2.3',
  'pin': 'abc12345',
  'commands': <Map<String, Object?>>[
    for (final String id in callable)
      <String, Object?>{
        'id': id,
        'label': 'A command.',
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
        'refusedUnderConfinement': false,
        'inputSchema': <String, Object?>{},
      },
  ],
};

/// The ids of the methods of [namespaces] as JSON.
List<String> idsOf(List<Map<String, Object?>> namespaces) => <String>[
  for (final Map<String, Object?> namespace in namespaces)
    for (final Object? method in namespace['methods']! as List<Object?>)
      (method! as Map<String, Object?>)['id']! as String,
];

/// What [planFacade] makes of [namespaces], with a surface of just their
/// methods, within the real package's scope.
FacadePlan planOf(
  List<Map<String, Object?>> namespaces,
  GenerationScope scope, {
  Iterable<String> tools = const <String>[],
}) => planFacade(
  FacadeModel.fromJson(modelJson(namespaces)),
  Surface.fromJson(surfaceJson(idsOf(namespaces), tools: tools)),
  scope,
);
