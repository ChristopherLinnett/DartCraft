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
/// the model's `stepType` with its sentences), the engine's method table
/// (`methods`): each method's name, the name and the sentence of each of its
/// keys, whether it can change the document and whether it reports progress;
/// and the doors that are no method of that table (`doors`): each door's name,
/// the call that takes its keys, those keys, and whether it can change the
/// document. A key's type, and whether a request needs the key, are not read,
/// since no call is typed from the table or from a door. The model's own list
/// of its tools' marks (`tools`) is not read either: the surface lists every
/// tool `EngineTools` names with its mark, those only the desktop's bridge
/// answers among them, which the model leaves out. It reads the forms a
/// reference is written in (`referenceForms`), which the item reference is
/// written from, and the aliases the engine states of an enum's words
/// (`aliases`), which each enum names beside its words. The mark of a command
/// that acts in the active composition whatever `comp` names (`ignoresComp`)
/// is not read, since no call is written from it.
const int knownSchemaVersion = 6;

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

/// Another spelling the engine states of a word of an enum key.
final class AliasModel {
  /// An alias read from the model.
  const AliasModel({required this.name, required this.of});

  /// The alias, as the engine takes it.
  final String name;

  /// The word it stands for.
  final String of;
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
    required this.aliases,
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

  /// The aliases of its words, in the model's order.
  final List<AliasModel> aliases;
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

/// The JSON shapes a writing of a reference takes, and what each is.
enum WritingShape {
  /// A JSON number.
  number('number'),

  /// A JSON string.
  string('string');

  const WritingShape(this.word);

  /// The word the model spells the shape with.
  final String word;
}

/// One way the engine reads a form of reference written: its JSON shape, and
/// the model's words for what is written.
final class WritingModel {
  /// A writing read from the model.
  const WritingModel({required this.shape, required this.text});

  /// The JSON it is written as.
  final WritingShape shape;

  /// What is written, in the model's words.
  final String text;
}

/// How one kind of item reads a form of reference.
final class ReadingModel {
  /// A reading read from the model.
  const ReadingModel({
    required this.item,
    required this.reads,
    required this.otherwise,
    required this.shadowedBy,
  });

  /// The kind of item.
  final String item;

  /// What the kind reads the reference as.
  final String reads;

  /// What it reads the reference as where no item answers to [reads], or
  /// `null` where it reads it as nothing else.
  final String? otherwise;

  /// The forms whose writing the kind reads as that form before it reads
  /// [reads].
  final List<String> shadowedBy;
}

/// One form a reference to an item is written in.
final class ReferenceFormModel {
  /// A form read from the model.
  const ReferenceFormModel({
    required this.form,
    required this.doc,
    required this.writings,
    required this.readings,
  });

  /// Its name.
  final String form;

  /// Its documentation.
  final String doc;

  /// The ways the engine reads it written, the one the SDKs write first.
  final List<WritingModel> writings;

  /// How each kind of item reads it.
  final List<ReadingModel> readings;
}

/// One key of a request of the engine's: of a method of its table, or of a
/// door.
final class RequestKeyModel {
  /// A key read from the model.
  const RequestKeyModel({required this.key, required this.doc});

  /// The key as the engine spells it.
  final String key;

  /// Its documentation.
  final String doc;
}

/// What the engine takes a request for beside its commands, by the keys the
/// request may hold: a method of its table, or a door.
sealed class RequestModel {
  const RequestModel({
    required this.name,
    required this.keys,
    required this.changesDocument,
  });

  /// What it is, as a refusal and a doc call it.
  String get kind;

  /// Its name, as the engine's surface spells it.
  final String name;

  /// The keys it takes, in the order the engine names them.
  final List<RequestKeyModel> keys;

  /// Whether the engine's surface marks it as able to change the document:
  /// `false` only for one that leaves the document's history and state as they
  /// were whatever it is given.
  final bool changesDocument;
}

/// One method of the engine's method table: what the engine's generic doors,
/// a request and a job, send beside the commands.
final class TableMethodModel extends RequestModel {
  /// A method read from the model.
  const TableMethodModel({
    required super.name,
    required super.keys,
    required super.changesDocument,
    required this.reportsProgress,
  });

  @override
  String get kind => 'method';

  /// Whether it reports progress, and so runs as a job.
  final bool reportsProgress;
}

/// One door of the engine's that is no method of its table: a call of its own
/// that takes an object of keys, a frame's for one.
final class DoorModel extends RequestModel {
  /// A door read from the model.
  const DoorModel({
    required super.name,
    required this.call,
    required super.keys,
    required super.changesDocument,
  });

  /// The call that takes the keys, which two doors share where it answers a
  /// request of either's keys: `template.frame` is a frame asked for by a
  /// template's.
  final String call;

  @override
  String get kind => 'door';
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
    required this.doors,
    required this.referenceForms,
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
      doors: <DoorModel>[
        for (final _Object door in model.objects('doors')) _door(door),
      ],
      referenceForms: <ReferenceFormModel>[
        for (final _Object form in model.objects('referenceForms'))
          _referenceForm(form),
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

  /// The doors that are no method of the table, in the model's order.
  final List<DoorModel> doors;

  /// The forms a reference to an item is written in, in the model's order.
  final List<ReferenceFormModel> referenceForms;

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
  keys: _requestKeys(json),
  changesDocument: json.boolean('changesDocument'),
  reportsProgress: json.boolean('progress'),
);

DoorModel _door(_Object json) => DoorModel(
  name: json.string('name'),
  call: json.string('call'),
  keys: _requestKeys(json),
  changesDocument: json.boolean('changesDocument'),
);

List<RequestKeyModel> _requestKeys(_Object request) => <RequestKeyModel>[
  for (final _Object key in request.objects('keys'))
    RequestKeyModel(key: key.string('name'), doc: key.string('doc')),
];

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
  // The model leaves the key out of an enum the engine states no alias for.
  aliases: <AliasModel>[
    if (json.has('aliases'))
      for (final _Object each in json.objects('aliases'))
        AliasModel(name: each.string('name'), of: each.string('of')),
  ],
);

/// A form of reference, refusing by name one the SDKs could not write: a form
/// with no writing has none to write first.
ReferenceFormModel _referenceForm(_Object json) {
  final String form = json.string('form');
  final List<WritingModel> writings = <WritingModel>[
    for (final _Object writing in json.objects('writings'))
      WritingModel(
        shape: _writingShape(form, writing.string('shape')),
        text: writing.string('text'),
      ),
  ];
  if (writings.isEmpty) {
    throw Refusal('the reference form `$form` has no writing');
  }
  return ReferenceFormModel(
    form: form,
    doc: json.string('doc'),
    writings: writings,
    readings: <ReadingModel>[
      for (final _Object reading in json.objects('readings'))
        ReadingModel(
          item: reading.string('item'),
          reads: reading.string('reads'),
          otherwise: reading.has('otherwise')
              ? reading.string('otherwise')
              : null,
          shadowedBy: reading.has('shadowedBy')
              ? reading.strings('shadowedBy')
              : const <String>[],
        ),
    ],
  );
}

WritingShape _writingShape(String form, String word) {
  for (final WritingShape shape in WritingShape.values) {
    if (shape.word == word) return shape;
  }
  throw Refusal(
    'the reference form `$form` is written in the shape `$word`, which this '
    'generator does not know',
  );
}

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

/// The JSON types a description of a reply names, and what each is.
enum JsonType {
  /// A list.
  array,

  /// True or false.
  boolean,

  /// JSON's `null`.
  null_,

  /// A number, whole or not: a description does not tell the two apart.
  number,

  /// An object.
  object,

  /// Text.
  string;

  /// The word the surface spells the type with.
  String get word => this == null_ ? 'null' : name;
}

/// What the surface says of a reply, or of one value in it.
final class ReplyShape {
  /// A shape read from the surface.
  const ReplyShape({
    required this.types,
    required this.optional,
    required this.fields,
    required this.entries,
    required this.items,
    required this.recursive,
  });

  /// The JSON types the value takes: none where the parent's corpus answers
  /// no such value, and for one that is [recursive].
  final Set<JsonType> types;

  /// Whether some reply leaves the field out.
  final bool optional;

  /// The fields of an object, by the name the engine gives each.
  final Map<String, ReplyShape> fields;

  /// Each value of an object keyed by ids.
  final ReplyShape? entries;

  /// Each item of a list.
  final ReplyShape? items;

  /// Whether the value is, again, the object that holds the field it lies
  /// under: it is described as that object is, and by nothing of its own.
  final bool recursive;
}

/// What the surface says a tool or a command answers when it is given no
/// argument that picks another form of its reply.
final class DescribedReply {
  /// A description read from the surface.
  const DescribedReply({required this.name, required this.shape});

  /// The tool, or the command, as the engine names it.
  final String name;

  /// The shape of its reply.
  final ReplyShape shape;
}

/// The keys of a description this generator reads, and `words`, which it does
/// not: they are the words the parent's corpus came to, and no set of the
/// engine's that a constant could be written from.
const Set<String> _shapeKeys = <String>{
  'types',
  'optional',
  'words',
  'fields',
  'entries',
  'items',
  'recursive',
};

ReplyShape _shape(_Object json) {
  final bool recursive = json.has('recursive') && json.boolean('recursive');
  for (final String key in json.keys) {
    if (!_shapeKeys.contains(key)) {
      throw Refusal(
        '${json.where}: a description holds `$key`, which this generator '
        'does not know',
      );
    }
    if (recursive && key != 'recursive') {
      throw Refusal(
        '${json.where}: a recursive value is described by `$key` as well, '
        'which this generator does not know',
      );
    }
  }
  return ReplyShape(
    types: <JsonType>{
      if (json.has('types'))
        for (final String word in json.strings('types'))
          JsonType.values.firstWhere(
            (JsonType type) => type.word == word,
            orElse: () => throw Refusal(
              '${json.where}: the JSON type `$word` is not one this generator '
              'knows',
            ),
          ),
    },
    optional: json.has('optional') && json.boolean('optional'),
    fields: <String, ReplyShape>{
      if (json.has('fields'))
        for (final String field in json.object('fields').keys)
          field: _shape(json.object('fields').object(field)),
    },
    entries: json.has('entries') ? _shape(json.object('entries')) : null,
    items: json.has('items') ? _shape(json.object('items')) : null,
    recursive: recursive,
  );
}

/// The replies the surface describes on [json], a tool or a command named
/// [name]: the form of no argument, the one a caller is answered in that asks
/// for no other.
Iterable<DescribedReply> _repliesOf(_Object json, String name) =>
    <DescribedReply>[
      if (json.has('replies'))
        for (final _Object form in json.objects('replies'))
          if (form.object('arguments').keys.isEmpty)
            DescribedReply(name: name, shape: _shape(form.object('shape'))),
    ];

/// The engine's own surface, as the parent writes it.
final class Surface {
  /// A surface read from JSON.
  const Surface({
    required this.engineVersion,
    required this.pin,
    required this.ticksPerSecond,
    required this.commands,
    required this.tools,
    required this.replies,
  });

  /// Reads [json], the surface the parent writes.
  factory Surface.fromJson(Object? json) {
    final _Object surface = _Object(json, 'the engine surface');
    return Surface(
      engineVersion: surface.string('engineVersion'),
      pin: surface.string('pin'),
      ticksPerSecond: surface.count('ticksPerSecond'),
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
      replies: <DescribedReply>[
        for (final _Object tool in surface.objects('tools'))
          ..._repliesOf(tool, tool.string('name')),
        for (final _Object command in surface.objects('commands'))
          ..._repliesOf(command, command.string('id')),
      ],
    );
  }

  /// The engine version it was written for.
  final String engineVersion;

  /// The engine commit it was written for.
  final String pin;

  /// How many of the engine's units of time make one second.
  final int ticksPerSecond;

  /// Every command.
  final List<SurfaceCommand> commands;

  /// Every tool.
  final List<SurfaceTool> tools;

  /// What it says of replies: those of the tools, then those of the commands.
  final List<DescribedReply> replies;

  /// The commands an app can call.
  List<SurfaceCommand> get callable => <SurfaceCommand>[
    for (final SurfaceCommand command in commands)
      if (command.callable) command,
  ];
}

/// A JSON object read by key, refusing a missing key or one of the wrong shape
/// by naming it and where it lies.
final class _Object {
  _Object(Object? json, this.where)
    : _map = json is Map<String, Object?>
          ? json
          : throw Refusal('$where is not a JSON object');

  final Map<String, Object?> _map;

  /// Where it lies, as a refusal names it.
  final String where;

  Iterable<String> get keys => _map.keys;

  bool has(String key) => _map.containsKey(key);

  Object? value(String key) => _map[key];

  String string(String key) {
    final Object? value = _map[key];
    return value is String
        ? value
        : throw Refusal('$where: `$key` is not text');
  }

  bool boolean(String key) {
    final Object? value = _map[key];
    return value is bool
        ? value
        : throw Refusal('$where: `$key` is not true or false');
  }

  int count(String key) {
    final Object? value = _map[key];
    return value is int && value > 0
        ? value
        : throw Refusal('$where: `$key` is not a whole number above zero');
  }

  _Object object(String key) => _Object(_map[key], '$where: `$key`');

  List<String> strings(String key) {
    final Object? value = _map[key];
    if (value is List<Object?>) {
      final List<String> texts = value.whereType<String>().toList();
      if (texts.length == value.length) return texts;
    }
    throw Refusal('$where: `$key` is not a list of text');
  }

  List<_Object> objects(String key) {
    final Object? value = _map[key];
    if (value is! List<Object?>) {
      throw Refusal('$where: `$key` is not a list');
    }
    return <_Object>[
      for (int place = 0; place < value.length; place++)
        _Object(value[place], '$where: `$key`[$place]'),
    ];
  }
}
