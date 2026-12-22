/// The facade model and the engine's surface, as the parent writes them, read
/// into typed values. Every shape the generator relies on is checked here, so
/// a file that is not what it expects is refused by name and never reaches the
/// writer as a cast that fails.
library;

import 'refusal.dart';

/// The `schemaVersion` of the facade model this generator reads.
///
/// Of that version it reads what a typed call needs, the typed step the model
/// gives each command beside its call (each method's `step` and `inBatch`, and
/// the model's `stepType` with its sentences), and the engine's method table
/// (`methods`): each method's name, the name and the sentence of each of its
/// keys, whether it can change the document and whether it reports progress.
/// A key's type is not read, since no call is typed from the table. The
/// model's own list of its tools' marks (`tools`) is not read either: the
/// surface lists every tool `EngineTools` names with its mark, those only the
/// desktop's bridge answers among them, which the model leaves out. How a
/// reference is read (`referenceForms`) and an enum's `aliases` are not read,
/// so the facade writes neither, and nor is the mark of a command that acts in
/// the active composition whatever `comp` names (`ignoresComp`), which no call
/// is written from.
const int knownSchemaVersion = 5;

/// The type the model's `stepType` names: the step every typed step answers,
/// which this package declares under the same name (`lib/src/run_step.dart`).
const String knownStepType = 'RunStep';

/// The key types the model names, and what each is.
enum KeyType {
  /// A boolean.
  bool('bool'),

  /// A number.
  number('number'),

  /// A string.
  string('string'),

  /// One of a listed set of words, open to any other.
  enumeration('enum'),

  /// Two numbers.
  vec2('vec2'),

  /// Three numbers.
  vec3('vec3'),

  /// A colour.
  color('color'),

  /// A reference to a project item.
  ref('ref'),

  /// A list of references to project items.
  refList('refList'),

  /// Any JSON.
  json('json');

  const KeyType(this.word);

  /// The word the model spells the type with.
  final String word;

  /// The type the model spells [word] as, or null when it names none.
  static KeyType? named(String word) {
    for (final KeyType type in values) {
      if (type.word == word) return type;
    }
    return null;
  }
}

/// The types the SDK defines itself (the model's `sdkTypes`): the key types
/// that are passed as a type of the SDK and not of the language.
const Set<String> knownSdkTypes = <String>{
  'vec2',
  'vec3',
  'color',
  'ref',
  'json',
};

/// One value of an enum key.
final class CaseModel {
  /// A case read from the model.
  const CaseModel({required this.name, required this.value, required this.doc});

  /// Its name.
  final String name;

  /// The word the engine takes.
  final String value;

  /// Its documentation.
  final String doc;
}

/// The type of an enum key.
final class EnumModel {
  /// An enum read from the model.
  const EnumModel({
    required this.name,
    required this.command,
    required this.key,
    required this.doc,
    required this.cases,
  });

  /// Its name, within its namespace.
  final String name;

  /// The command whose key it types.
  final String command;

  /// The key it types.
  final String key;

  /// Its documentation.
  final String doc;

  /// Its listed words.
  final List<CaseModel> cases;
}

/// One key of a command.
final class ParamModel {
  /// A key read from the model.
  const ParamModel({
    required this.key,
    required this.name,
    required this.required,
    required this.type,
    required this.enumName,
    required this.doc,
  });

  /// The key as the engine spells it.
  final String key;

  /// The parameter's name.
  final String name;

  /// Whether a call must give it.
  final bool required;

  /// Its type.
  final KeyType type;

  /// The name of its enum, for an enum key.
  final String? enumName;

  /// Its documentation.
  final String doc;
}

/// One command.
final class MethodModel {
  /// A command read from the model.
  const MethodModel({
    required this.id,
    required this.name,
    required this.step,
    required this.inBatch,
    required this.summary,
    required this.detail,
    required this.params,
  });

  /// The command id.
  final String id;

  /// The method's name.
  final String name;

  /// The name of its typed step.
  final String step;

  /// Whether the engine's batch command takes the command as a step: a step
  /// of one it refuses so is for `run` alone.
  final bool inBatch;

  /// The first sentence of its documentation.
  final String summary;

  /// The rest of its documentation.
  final String detail;

  /// Its keys, in order.
  final List<ParamModel> params;
}

/// One namespace of commands.
final class NamespaceModel {
  /// A namespace read from the model.
  const NamespaceModel({
    required this.path,
    required this.typeName,
    required this.name,
    required this.parent,
    required this.doc,
    required this.methods,
    required this.enums,
  });

  /// The namespace as the ids spell it.
  final String path;

  /// The name of the type that holds its commands.
  final String typeName;

  /// What its holder calls it.
  final String name;

  /// The type name of the namespace that holds it, null for the engine's own.
  final String? parent;

  /// Its documentation.
  final String doc;

  /// Its commands.
  final List<MethodModel> methods;

  /// The enums of its commands' keys.
  final List<EnumModel> enums;
}

/// One key of a method of the engine's method table.
final class TableKeyModel {
  /// A key read from the model.
  const TableKeyModel({required this.key, required this.doc});

  /// The key as the engine spells it.
  final String key;

  /// Its documentation.
  final String doc;
}

/// One method of the engine's method table: what the engine's generic doors,
/// a request and a job, send beside the commands.
final class TableMethodModel {
  /// A method read from the model.
  const TableMethodModel({
    required this.name,
    required this.keys,
    required this.changesDocument,
    required this.reportsProgress,
  });

  /// The method's name, as the engine spells it.
  final String name;

  /// The keys it takes, in the order the engine names them.
  final List<TableKeyModel> keys;

  /// Whether the engine's surface marks it as able to change the document:
  /// `false` only for a method that leaves the document's history and state
  /// as they were whatever it is given.
  final bool changesDocument;

  /// Whether it reports progress, and so runs as a job.
  final bool reportsProgress;
}

/// The facade model.
final class FacadeModel {
  /// A model read from JSON.
  const FacadeModel({
    required this.engineVersion,
    required this.pin,
    required this.extra,
    required this.extraDoc,
    required this.returnsDoc,
    required this.throwsDoc,
    required this.wordDoc,
    required this.fromWordDoc,
    required this.stepDoc,
    required this.stepReturnsDoc,
    required this.runOnlyStepReturnsDoc,
    required this.namespaces,
    required this.table,
  });

  /// Reads [json], the facade model the parent writes, refusing by name a
  /// schema version, a key type, an SDK type or a step type it does not know
  /// and any shape it cannot rely on.
  factory FacadeModel.fromJson(Object? json) {
    final _Object model = _Object(json, 'the facade model');
    final Object? version = model.value('schemaVersion');
    if (version != knownSchemaVersion) {
      throw Refusal(
        'the facade model has schemaVersion $version, which this generator '
        'does not know (it reads $knownSchemaVersion)',
      );
    }
    for (final String name in model.object('sdkTypes').keys) {
      if (!knownSdkTypes.contains(name)) {
        throw Refusal(
          'the facade model names the SDK type `$name`, which this generator '
          'does not know',
        );
      }
    }
    final String stepType = model.string('stepType');
    if (stepType != knownStepType) {
      throw Refusal(
        'the facade model names the step type `$stepType`, which this '
        'generator does not know (it writes `$knownStepType`)',
      );
    }
    return FacadeModel(
      engineVersion: model.string('engineVersion'),
      pin: model.string('pin'),
      extra: model.string('extra'),
      extraDoc: model.string('extraDoc'),
      returnsDoc: model.string('returnsDoc'),
      throwsDoc: model.string('throwsDoc'),
      wordDoc: model.string('wordDoc'),
      fromWordDoc: model.string('fromWordDoc'),
      stepDoc: model.string('stepDoc'),
      stepReturnsDoc: model.string('stepReturnsDoc'),
      runOnlyStepReturnsDoc: model.string('runOnlyStepReturnsDoc'),
      namespaces: <NamespaceModel>[
        for (final _Object namespace in model.objects('namespaces'))
          _namespace(namespace),
      ],
      table: <TableMethodModel>[
        for (final _Object method in model.objects('methods'))
          _tableMethod(method),
      ],
    );
  }

  /// The engine version the model was written for.
  final String engineVersion;

  /// The engine commit the model was written for.
  final String pin;

  /// The name of the parameter that passes the keys the typed ones do not
  /// cover.
  final String extra;

  /// What documents it.
  final String extraDoc;

  /// What documents a method's reply.
  final String returnsDoc;

  /// What documents a method's failure.
  final String throwsDoc;

  /// What documents the word an enum value carries.
  final String wordDoc;

  /// What documents making an enum value from a word.
  final String fromWordDoc;

  /// What documents a typed step, after its command's summary.
  final String stepDoc;

  /// What documents the step a typed step answers.
  final String stepReturnsDoc;

  /// What documents the step a typed step answers, for a command the engine's
  /// batch command refuses as a step.
  final String runOnlyStepReturnsDoc;

  /// Its namespaces, in the model's order.
  final List<NamespaceModel> namespaces;

  /// The engine's method table, in the model's order.
  final List<TableMethodModel> table;

  /// The number of commands.
  int get methodCount =>
      <int>[for (final NamespaceModel n in namespaces) n.methods.length]
          .fold(0, (int a, int b) => a + b);

  /// The number of keys.
  int get paramCount => <int>[
    for (final NamespaceModel n in namespaces)
      for (final MethodModel m in n.methods) m.params.length,
  ].fold(0, (int a, int b) => a + b);

  /// The number of enums.
  int get enumCount =>
      <int>[for (final NamespaceModel n in namespaces) n.enums.length]
          .fold(0, (int a, int b) => a + b);
}

NamespaceModel _namespace(_Object json) {
  final String path = json.string('path');
  return NamespaceModel(
    path: path,
    typeName: json.string('typeName'),
    name: json.string('name'),
    parent: json.has('parent') ? json.string('parent') : null,
    doc: json.string('doc'),
    methods: <MethodModel>[
      for (final _Object method in json.objects('methods')) _method(method),
    ],
    enums: <EnumModel>[
      for (final _Object each in json.objects('enums')) _enum(each),
    ],
  );
}

MethodModel _method(_Object json) {
  final String id = json.string('id');
  return MethodModel(
    id: id,
    name: json.string('name'),
    step: json.string('step'),
    inBatch: json.boolean('inBatch'),
    summary: json.string('summary'),
    detail: json.string('detail'),
    params: <ParamModel>[
      for (final _Object param in json.objects('params')) _param(id, param),
    ],
  );
}

ParamModel _param(String command, _Object json) {
  final String key = json.string('key');
  final String word = json.string('type');
  final KeyType? type = KeyType.named(word);
  if (type == null) {
    throw Refusal(
      'command `$command` key `$key`: the key type `$word` is not one this '
      'generator knows',
    );
  }
  final String? enumName = json.has('enumName')
      ? json.string('enumName')
      : null;
  if (type == KeyType.enumeration && enumName == null) {
    throw Refusal('command `$command` key `$key`: an enum key names no enum');
  }
  return ParamModel(
    key: key,
    name: json.string('name'),
    required: json.boolean('required'),
    type: type,
    enumName: enumName,
    doc: json.string('doc'),
  );
}

TableMethodModel _tableMethod(_Object json) => TableMethodModel(
  name: json.string('name'),
  keys: <TableKeyModel>[
    for (final _Object key in json.objects('keys'))
      TableKeyModel(key: key.string('name'), doc: key.string('doc')),
  ],
  changesDocument: json.boolean('changesDocument'),
  reportsProgress: json.boolean('progress'),
);

EnumModel _enum(_Object json) => EnumModel(
  name: json.string('name'),
  command: json.string('command'),
  key: json.string('key'),
  doc: json.string('doc'),
  cases: <CaseModel>[
    for (final _Object each in json.objects('cases'))
      CaseModel(
        name: each.string('name'),
        value: each.string('value'),
        doc: each.string('doc'),
      ),
  ],
);

/// One command of the engine's surface.
final class SurfaceCommand {
  /// A command read from the surface.
  const SurfaceCommand({
    required this.id,
    required this.label,
    required this.callable,
  });

  /// The command id.
  final String id;

  /// Its label.
  final String label;

  /// Whether an app can call it: neither refused under confinement nor
  /// withheld by the plugin.
  final bool callable;
}

/// One tool of the engine's surface.
final class SurfaceTool {
  /// A tool read from the surface.
  const SurfaceTool({
    required this.name,
    required this.description,
    required this.changesDocument,
  });

  /// The tool's name.
  final String name;

  /// What the engine says it does.
  final String description;

  /// Whether the surface marks it as able to change the document: `false`
  /// only for a tool that leaves the document's history and state as they
  /// were whatever it is given.
  final bool changesDocument;
}

/// The engine's own surface, as the parent writes it.
final class Surface {
  /// A surface read from JSON.
  const Surface({
    required this.engineVersion,
    required this.pin,
    required this.commands,
    required this.tools,
  });

  /// Reads [json], the surface the parent writes.
  factory Surface.fromJson(Object? json) {
    final _Object surface = _Object(json, 'the engine surface');
    return Surface(
      engineVersion: surface.string('engineVersion'),
      pin: surface.string('pin'),
      commands: <SurfaceCommand>[
        for (final _Object command in surface.objects('commands'))
          SurfaceCommand(
            id: command.string('id'),
            label: command.string('label'),
            callable:
                !command.boolean('refusedUnderConfinement') &&
                !command.boolean('withheldByPlugin'),
          ),
      ],
      tools: <SurfaceTool>[
        for (final _Object tool in surface.objects('tools'))
          SurfaceTool(
            name: tool.string('name'),
            description: tool.string('description'),
            changesDocument: tool.boolean('changesDocument'),
          ),
      ],
    );
  }

  /// The engine version it was written for.
  final String engineVersion;

  /// The engine commit it was written for.
  final String pin;

  /// Every command.
  final List<SurfaceCommand> commands;

  /// Every tool.
  final List<SurfaceTool> tools;

  /// The commands an app can call.
  List<SurfaceCommand> get callable => <SurfaceCommand>[
    for (final SurfaceCommand command in commands)
      if (command.callable) command,
  ];
}

/// A JSON object read by key, refusing a missing key or one of the wrong shape
/// by naming it and where it lies.
final class _Object {
  _Object(Object? json, this._where)
    : _map = json is Map<String, Object?>
          ? json
          : throw Refusal('$_where is not a JSON object');

  final Map<String, Object?> _map;
  final String _where;

  Iterable<String> get keys => _map.keys;

  bool has(String key) => _map.containsKey(key);

  Object? value(String key) => _map[key];

  String string(String key) {
    final Object? value = _map[key];
    return value is String
        ? value
        : throw Refusal('$_where: `$key` is not text');
  }

  bool boolean(String key) {
    final Object? value = _map[key];
    return value is bool
        ? value
        : throw Refusal('$_where: `$key` is not true or false');
  }

  _Object object(String key) => _Object(_map[key], '$_where: `$key`');

  List<_Object> objects(String key) {
    final Object? value = _map[key];
    if (value is! List<Object?>) {
      throw Refusal('$_where: `$key` is not a list');
    }
    return <_Object>[
      for (int place = 0; place < value.length; place++)
        _Object(value[place], '$_where: `$key`[$place]'),
    ];
  }
}
