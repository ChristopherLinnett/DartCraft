/// What the model says, settled into the names Dart writes and checked for
/// every pair of names Dart would merge.
///
/// Names, grouping, order and documentation are the model's. What is decided
/// here is Dart's alone: how a reserved word is spelled ([escapeName]), which
/// type a key takes ([dartTypeOf]), how a namespace below another and a
/// method of the same name both keep the spelling of their ids, and the names
/// of the top-level types, which Dart has no nesting to hold.
library;

import 'dart:convert';

import 'dart_words.dart';
import 'key_types.dart';
import 'model.dart';
import 'refusal.dart';

/// The suffix every namespace type of the model ends in; what comes before it
/// is what the namespace's enums are named after.
const String typeSuffix = 'Commands';

/// The Dart class of the engine the facade hangs from.
const String engineClass = 'EffectsEngine';

/// The name a namespace below another that holds a method of its own name
/// takes that method as: the instance is called, `engine.edit.history(...)`.
const String callName = 'call';

/// The member through which the calls written by hand beside a namespace reach
/// its engine. Only a namespace that has such calls declares it.
const String engineMember = 'engine';

/// The name of the generated class that holds the tools' names.
const String toolsClass = 'EngineTools';

/// The name of the generated class that holds the command ids.
const String commandIdsClass = 'EngineCommandIds';

/// The name of the generated class that holds what was written.
const String countsClass = 'FacadeCounts';

/// The name of the generated class that holds the engine's method table: its
/// methods, the keys each takes, and their marks.
const String methodsClass = 'EngineMethods';

/// The name of the generated class that holds the doors of the engine's that
/// are no method of its table: their names, the keys each takes, and their
/// mark.
const String doorsClass = 'EngineDoors';

/// The suffix of the name of the generated class that holds a command's keys:
/// `LayerTimingKeys` holds those of `layer.timing`.
const String keysSuffix = 'Keys';

/// The suffix of the name of the generated class that holds the keys of a
/// method of the engine's method table: `TemplateOpenMethodKeys` holds those of
/// `template.open`. It sets them apart from a command's, whose class a command
/// of the same words would name alike.
const String methodKeysSuffix = 'MethodKeys';

/// The suffix of the name of the generated class that holds the keys of a door
/// of the engine's: `FrameDoorKeys` holds those of `frame`.
const String doorKeysSuffix = 'DoorKeys';

/// The name of the map, in [methodsClass] and in [doorsClass], of the keys each
/// method and each door takes.
const String keysOfName = 'keysOf';

/// The name of the set, in [methodsClass], in [doorsClass] and in [toolsClass],
/// of the methods, the doors and the tools the engine's surface marks as
/// changing nothing in the document.
const String changingNothingName = 'changingNothing';

/// The name of the set, in [methodsClass], of the methods that report
/// progress.
const String reportingProgressName = 'reportingProgress';

/// The name of the generated type of every key of a command: a `String` of its
/// own, so that what reads what a command was sent can take a key and no other
/// string.
const String keyType = 'CommandKey';

/// The suffix of the name of the generated view of a described reply:
/// `GetCompReply` is what `get_comp` answers.
const String replySuffix = 'Reply';

/// The type every generated view of an object is one of, as
/// `state/reply_views.dart` declares it.
const String viewType = 'ReplyObject';

/// The name of the list of every constant of a class that holds constants.
const String allName = 'all';

/// The members every generated enum type has of its own.
const Set<String> enumMembers = <String>{'word', 'toJson'};

/// The types of the language's own that the members of every generated enum
/// type are written with and that begin as a member's name does. Inside a
/// class a name is a member's before it is a type's, so a value of one of
/// these names would stand in for the type where those members are typed.
const Set<String> enumTypes = <String>{'bool', 'int'};

/// The types a key of a namespace's commands may take, as the type table
/// names them, each with what it is. A command or a namespace below named as
/// one of them would stand in for the type inside the namespace's class, for
/// the same reason. Every namespace claims them all, whichever its keys take
/// today, so that a key the engine adds later breaks no name that stood.
final Map<String, String> _keyTypeNames = <String, String>{
  for (final KeyType type in KeyType.values)
    if (dartTypeOf(type) case final DartType dart)
      dart.name: 'the type `${dart.name}` a `${type.word}` key takes',
};

/// What the generator must know of the Dart it writes beside.
final class GenerationScope {
  /// A scope with the public instance members of [engineClass] (those of
  /// `Object` among them), those of `Object` alone, and the top-level names the
  /// generated files see through their imports.
  const GenerationScope({
    required this.engineMembers,
    required this.objectMembers,
    required this.importedNames,
    this.writtenCalls = const <String, Set<String>>{},
    this.viewMembers = const <String>{},
  });

  /// The public instance members of the engine: a namespace getter of one of
  /// these names, written as an extension, would be shadowed by it.
  final Set<String> engineMembers;

  /// The public instance members every object has.
  final Set<String> objectMembers;

  /// The top-level names the generated files import.
  final Set<String> importedNames;

  /// The public members written by hand as extensions of a namespace's class,
  /// by that class's name: a generated member of one of these names would hide
  /// the call without a word, as a member always wins over an extension.
  final Map<String, Set<String>> writtenCalls;

  /// The public instance members of [viewType], which every generated view
  /// has: a field of one of these names would hide the member without a word.
  final Set<String> viewMembers;
}

/// One key of a method.
final class PlannedParam {
  /// A parameter.
  const PlannedParam({
    required this.key,
    required this.name,
    required this.required,
    required this.type,
    required this.library,
    required this.doc,
  });

  /// The key the engine takes.
  final String key;

  /// The parameter's name.
  final String name;

  /// Whether a call must give it.
  final bool required;

  /// The Dart type, without a question mark.
  final String type;

  /// The library that declares [type] when the method's file must import it
  /// for that type: null for a type of the language's own and for an enum,
  /// which the file of its namespace declares.
  final String? library;

  /// Its documentation.
  final String doc;
}

/// One method.
final class PlannedMethod {
  /// A method.
  const PlannedMethod({
    required this.id,
    required this.name,
    required this.keysClass,
    required this.summary,
    required this.detail,
    required this.params,
  });

  /// The command id.
  final String id;

  /// The method's name.
  final String name;

  /// The class that holds the command's keys as constants, which the method
  /// writes them through: named after the command, so the call of a namespace
  /// below and the step of its command name the same class.
  final String keysClass;

  /// The first sentence of its documentation.
  final String summary;

  /// The rest of it.
  final String detail;

  /// Its parameters, in order.
  final List<PlannedParam> params;
}

/// One command's typed step: a static method of the class of the namespace
/// the model lists the command in, which takes the keys the command's call
/// takes and answers the step that call would send, making no call.
final class PlannedStep {
  /// A step.
  const PlannedStep({
    required this.name,
    required this.inBatch,
    required this.method,
  });

  /// The step's name.
  final String name;

  /// Whether the engine's batch command takes the step, or `run` alone.
  final bool inBatch;

  /// The command whose step it is: its id, its documentation and its
  /// parameters.
  final PlannedMethod method;
}

/// One alias of a word of an open enum: a second constant of the word's value.
final class PlannedAlias {
  /// An alias.
  const PlannedAlias({required this.name, required this.word});

  /// The constant's name.
  final String name;

  /// The alias, as the engine takes it.
  final String word;
}

/// One word of an open enum.
final class PlannedCase {
  /// A case.
  const PlannedCase({
    required this.name,
    required this.value,
    required this.doc,
    required this.aliases,
  });

  /// The constant's name.
  final String name;

  /// The word.
  final String value;

  /// Its documentation.
  final String doc;

  /// The aliases that stand for it, in the model's order.
  final List<PlannedAlias> aliases;
}

/// One open enum.
final class PlannedEnum {
  /// An enum.
  const PlannedEnum({
    required this.className,
    required this.doc,
    required this.cases,
  });

  /// The class's name.
  final String className;

  /// Its documentation.
  final String doc;

  /// Its listed words.
  final List<PlannedCase> cases;
}

/// A namespace one below another, as the class that holds it gets it.
final class PlannedChild {
  /// A child.
  const PlannedChild({
    required this.name,
    required this.typeName,
    required this.doc,
  });

  /// The getter's name.
  final String name;

  /// The class it answers.
  final String typeName;

  /// Its documentation.
  final String doc;
}

/// One namespace and its file.
final class PlannedNamespace {
  /// A namespace.
  const PlannedNamespace({
    required this.path,
    required this.typeName,
    required this.fileName,
    required this.getterName,
    required this.isTopLevel,
    required this.doc,
    required this.children,
    required this.callMethod,
    required this.callTypesFrom,
    required this.methods,
    required this.steps,
    required this.enums,
    required this.exposesEngine,
  });

  /// The namespace as the ids spell it.
  final String path;

  /// Its class.
  final String typeName;

  /// Its file's name.
  final String fileName;

  /// What its holder calls it.
  final String getterName;

  /// Whether the engine holds it, by an extension on the engine.
  final bool isTopLevel;

  /// Its documentation.
  final String doc;

  /// The namespaces below it.
  final List<PlannedChild> children;

  /// The method of the namespace above that has this one's name, which the
  /// instance answers when it is called.
  final PlannedMethod? callMethod;

  /// The file of the namespace above it when [callMethod] is typed by an enum
  /// that namespace declares, which the file then imports.
  final String? callTypesFrom;

  /// Its methods.
  final List<PlannedMethod> methods;

  /// The typed step of each command the model lists in it, in the model's
  /// order: those of [methods], and the step of a command whose call is the
  /// call of the namespace below of its name, whose class holds the call.
  final List<PlannedStep> steps;

  /// Its enums.
  final List<PlannedEnum> enums;

  /// Whether calls written by hand beside it reach its engine through
  /// [engineMember].
  final bool exposesEngine;
}

/// One tool's constant.
final class PlannedTool {
  /// A tool.
  const PlannedTool({
    required this.name,
    required this.constant,
    required this.description,
    required this.changesDocument,
  });

  /// The tool's name.
  final String name;

  /// The constant's name.
  final String constant;

  /// What the engine says it does.
  final String description;

  /// Whether the engine's surface marks it as able to change the document.
  final bool changesDocument;
}

/// One key of a method of the engine's method table or of a door, as the class
/// of its keys holds it.
final class PlannedRequestKey {
  /// A key.
  const PlannedRequestKey({
    required this.key,
    required this.constant,
    required this.doc,
  });

  /// The key as the engine spells it.
  final String key;

  /// The constant's name.
  final String constant;

  /// Its documentation.
  final String doc;
}

/// What the engine takes a request for by the keys it holds, a method of its
/// table or a door ([model] says which, with its name and its marks): its
/// constant in the class of its kind, and the class of its keys.
final class PlannedRequest<T extends RequestModel> {
  /// A request.
  const PlannedRequest({
    required this.model,
    required this.constant,
    required this.keysClass,
    required this.keys,
  });

  /// The method or the door as the model gives it.
  final T model;

  /// The constant's name.
  final String constant;

  /// The name of the class of its keys, which is written only for one that
  /// takes a key.
  final String keysClass;

  /// Its keys, in the order the engine names them.
  final List<PlannedRequestKey> keys;
}

/// One command id's constant.
final class PlannedCommandId {
  /// A command id.
  const PlannedCommandId({
    required this.id,
    required this.constant,
    required this.label,
  });

  /// The id.
  final String id;

  /// The constant's name.
  final String constant;

  /// What the engine labels it.
  final String label;
}

/// One constructor of the item reference ([referenceType]): the form it makes,
/// and how it writes the form, which is the form's first writing, the one the
/// parent's SDKs write.
final class PlannedForm {
  /// A form.
  const PlannedForm({
    required this.form,
    required this.name,
    required this.argument,
    required this.prefix,
  });

  /// The form, as the model gives it.
  final ReferenceFormModel form;

  /// The constructor's name, which its one parameter takes too.
  final String name;

  /// The Dart type the constructor takes.
  final String argument;

  /// The text written before the argument, or `null` where the argument is
  /// written as it is.
  final String? prefix;
}

/// What Dart reads a described value as.
enum ReadingKind {
  /// A value of which the surface names no one shape, read by hand.
  open,

  /// A number.
  number,

  /// Text.
  text,

  /// True or false.
  flag,

  /// An object, through its generated view.
  object,

  /// A list.
  list,

  /// An object keyed by ids.
  entries,
}

/// How Dart reads one described value.
final class PlannedReading {
  /// A reading.
  const PlannedReading(
    this.kind, {
    this.view,
    this.each,
    this.nullable = false,
  });

  /// What it is read as.
  final ReadingKind kind;

  /// The name of the view of an object.
  final String? view;

  /// The reading of each item of a list, or of each entry of an object keyed
  /// by ids.
  final PlannedReading? each;

  /// Whether some reply answers it `null`. An [ReadingKind.open] value is
  /// never marked so: whoever reads it by hand asks.
  final bool nullable;
}

/// One field of an object of a described reply.
final class PlannedReplyField {
  /// A field.
  const PlannedReplyField({
    required this.key,
    required this.name,
    required this.optional,
    required this.reading,
  });

  /// The field as the engine spells it.
  final String key;

  /// The getter's name.
  final String name;

  /// Whether some reply leaves it out.
  final bool optional;

  /// How it is read.
  final PlannedReading reading;
}

/// The view of one object of a described reply.
final class PlannedView {
  /// A view.
  const PlannedView({
    required this.name,
    required this.doc,
    required this.fields,
  });

  /// The name of its type.
  final String name;

  /// What it is a view of.
  final String doc;

  /// Its fields, in the surface's order.
  final List<PlannedReplyField> fields;
}

/// Everything the writer needs, settled.
final class FacadePlan {
  /// A plan.
  const FacadePlan({
    required this.model,
    required this.namespaces,
    required this.tools,
    required this.commandIds,
    required this.keys,
    required this.table,
    required this.doors,
    required this.references,
    required this.ticksPerSecond,
    required this.views,
  });

  /// The model it was made from.
  final FacadeModel model;

  /// Its namespaces, in the model's order.
  final List<PlannedNamespace> namespaces;

  /// Its tools, in the surface's order.
  final List<PlannedTool> tools;

  /// Its command ids, in the model's order.
  final List<PlannedCommandId> commandIds;

  /// Each command that takes a key, once, in the model's order: the class of
  /// its keys holds one constant for each of [PlannedMethod.params].
  final List<PlannedMethod> keys;

  /// The engine's method table, in the model's order.
  final List<PlannedRequest<TableMethodModel>> table;

  /// The engine's doors that are no method of the table, in the model's order.
  final List<PlannedRequest<DoorModel>> doors;

  /// The constructors of the item reference, one for each form of the model,
  /// in its order.
  final List<PlannedForm> references;

  /// How many of the engine's units of time make one second.
  final int ticksPerSecond;

  /// The view of each object of each reply the surface describes, an object
  /// before those inside it.
  final List<PlannedView> views;
}

/// Plans the facade of [model] beside [surface], within [scope], or refuses
/// by name the first thing it cannot write.
FacadePlan planFacade(
  FacadeModel model,
  Surface surface,
  GenerationScope scope,
) {
  _checkSurface(model, surface);
  final Map<String, NamespaceModel> byType = _namespacesByType(model);
  final Map<String, List<NamespaceModel>> children =
      <String, List<NamespaceModel>>{
        for (final NamespaceModel namespace in model.namespaces)
          namespace.typeName: <NamespaceModel>[],
      };
  for (final NamespaceModel namespace in model.namespaces) {
    final String? parent = namespace.parent;
    if (parent == null) continue;
    final List<NamespaceModel>? siblings = children[parent];
    if (siblings == null) {
      throw Refusal(
        'namespace `${namespace.path}`: its parent `$parent` is no namespace '
        'of the model',
      );
    }
    siblings.add(namespace);
  }
  final List<PlannedNamespace> namespaces = <PlannedNamespace>[
    for (final NamespaceModel namespace in model.namespaces)
      _planNamespace(
        model,
        namespace,
        byType,
        children[namespace.typeName]!,
        scope,
      ),
  ];
  _checkTopLevel(namespaces, scope);
  final List<PlannedTool> tools = _planTools(surface, scope);
  final List<PlannedCommandId> commandIds = _planCommandIds(model, scope);
  final List<PlannedMethod> keys = _planKeys(namespaces, scope);
  final List<PlannedRequest<TableMethodModel>> table = _planRequests(
    model.table,
    holder: methodsClass,
    keysSuffix: methodKeysSuffix,
    beside: const <String, String>{
      allName: 'the list of every method',
      keysOfName: 'the map of each method\'s keys',
      changingNothingName: 'the set of the methods that change nothing',
      reportingProgressName: 'the set of the methods that report progress',
    },
    scope: scope,
  );
  final List<PlannedRequest<DoorModel>> doors = _planRequests(
    model.doors,
    holder: doorsClass,
    keysSuffix: doorKeysSuffix,
    beside: const <String, String>{
      allName: 'the list of every door',
      keysOfName: 'the map of each door\'s keys',
      changingNothingName: 'the set of the doors that change nothing',
    },
    scope: scope,
  );
  final List<PlannedView> views = _planViews(surface, scope);
  _checkTopLevelNames(
    namespaces,
    keys,
    <PlannedRequest<RequestModel>>[...table, ...doors],
    views,
    scope,
  );
  return FacadePlan(
    model: model,
    namespaces: namespaces,
    tools: tools,
    commandIds: commandIds,
    keys: keys,
    table: table,
    doors: doors,
    references: _planReferences(model, scope),
    ticksPerSecond: surface.ticksPerSecond,
    views: views,
  );
}

final RegExp _replyName = RegExp(r'^[a-z][A-Za-z0-9]*([._][A-Za-z0-9]+)*$');

/// [name], a tool, a command or a field of a reply, as a member's name: its
/// words joined, every word after the first with a capital, refused as [what]
/// where it is not words so joined.
String _joined(String name, String what) {
  if (!_replyName.hasMatch(name)) {
    throw Refusal(
      '$what: its name is not words of letters and digits, the first '
      'beginning with a lower-case letter, joined by dots or underscores',
    );
  }
  return _camel(name.split(RegExp('[._]')));
}

/// The views of the replies [surface] describes, named after the tool or the
/// command and the field each object lies under.
List<PlannedView> _planViews(Surface surface, GenerationScope scope) {
  final List<PlannedView> views = <PlannedView>[];
  for (final DescribedReply reply in surface.replies) {
    final String name = _joined(reply.name, 'the reply of `${reply.name}`');
    final PlannedReading whole = _planReading(
      reply.shape,
      '${_upperFirst(name)}$replySuffix',
      'What `${reply.name}` answers',
      null,
      views,
      scope,
    );
    if (whole.kind != ReadingKind.object || whole.nullable) {
      throw Refusal(
        'the reply of `${reply.name}` is not described as an object of named '
        'fields',
      );
    }
  }
  return views;
}

/// How [shape] is read, with the view of each object in it added to [views]:
/// its own named [name] and documented as [doc]. [holder] is how the object
/// whose field it lies under is read, `null` where that may be, and so is a
/// recursive node, which stands for it.
///
/// A value the surface gives no type, `null` alone or several is
/// [ReadingKind.open], and so is a list, or an object keyed by ids, of such
/// values.
PlannedReading _planReading(
  ReplyShape shape,
  String name,
  String doc,
  PlannedReading? holder,
  List<PlannedView> views,
  GenerationScope scope,
) {
  const PlannedReading open = PlannedReading(ReadingKind.open);
  if (shape.recursive) {
    return holder ??
        (throw Refusal('$doc: a recursive value lies under no field'));
  }
  final Set<JsonType> types = shape.types.difference(<JsonType>{
    JsonType.null_,
  });
  if (types.length != 1) return open;
  final bool nullable = shape.types.length > 1;
  PlannedReading eachOf(ReadingKind kind, ReplyShape each, String what) {
    final PlannedReading reading = _planReading(
      each,
      '$name${_upperFirst(what)}',
      '$doc, each $what',
      holder,
      views,
      scope,
    );
    return reading.kind == ReadingKind.open
        ? open
        : PlannedReading(kind, each: reading, nullable: nullable);
  }

  switch (types.single) {
    case JsonType.number:
      return PlannedReading(ReadingKind.number, nullable: nullable);
    case JsonType.string:
      return PlannedReading(ReadingKind.text, nullable: nullable);
    case JsonType.boolean:
      return PlannedReading(ReadingKind.flag, nullable: nullable);
    case JsonType.array:
      final ReplyShape? items = shape.items;
      return items == null ? open : eachOf(ReadingKind.list, items, 'item');
    case JsonType.object when shape.fields.isNotEmpty:
      final PlannedReading reading = PlannedReading(
        ReadingKind.object,
        view: name,
        nullable: nullable,
      );
      _planView(shape, reading, name, doc, views, scope);
      return reading;
    case JsonType.object:
      final ReplyShape? entries = shape.entries;
      return entries == null
          ? open
          : eachOf(ReadingKind.entries, entries, 'entry');
    case JsonType.null_:
      return open;
  }
}

/// Adds the view of [shape], an object of named fields that is read as
/// [reading], to [views], and those of the objects inside it after it.
void _planView(
  ReplyShape shape,
  PlannedReading reading,
  String name,
  String doc,
  List<PlannedView> views,
  GenerationScope scope,
) {
  final Map<String, String> members = <String, String>{
    ..._objectMembers(scope),
    'bool': 'the type `bool` a described value is read as',
    for (final String member in scope.viewMembers)
      member: 'the member `$member` of every view',
  };
  final List<PlannedReplyField> fields = <PlannedReplyField>[];
  views.add(PlannedView(name: name, doc: '$doc.', fields: fields));
  shape.fields.forEach((String key, ReplyShape field) {
    final String what = 'field `$key` of `$name`';
    final String joined = _joined(key, what);
    final String getter = escapeName(joined);
    _claim(members, getter, what);
    fields.add(
      PlannedReplyField(
        key: key,
        name: getter,
        optional: field.optional,
        reading: _planReading(
          field,
          '$name${_upperFirst(joined)}',
          '$doc, under `$key`',
          reading,
          views,
          scope,
        ),
      ),
    );
  });
}

/// The member of the item reference that answers it as the engine takes it.
const String referenceJsonMember = 'toJson';

/// The constructors of the item reference, one for each form of [model], each
/// named as its form and claimed among the members of the type.
List<PlannedForm> _planReferences(FacadeModel model, GenerationScope scope) {
  if (model.referenceForms.isEmpty) {
    throw const Refusal(
      'the facade model lists no form of reference, which every reference '
      'key is written in',
    );
  }
  final Map<String, String> members = <String, String>{
    ..._objectMembers(scope),
    referenceJsonMember: 'the reference as the engine takes it',
  };
  return <PlannedForm>[
    for (final ReferenceFormModel form in model.referenceForms)
      _planForm(form, members),
  ];
}

PlannedForm _planForm(ReferenceFormModel form, Map<String, String> members) {
  _requireMemberName(form.form, 'a reference form');
  final String name = escapeName(form.form);
  _claim(
    members,
    name,
    'the reference form `${form.form}`',
    where: '`$referenceType`',
  );
  final WritingModel first = form.writings.first;
  final ({String argument, String? prefix})? writing = switch (first.shape) {
    WritingShape.number when _argumentAsItIs.hasMatch(first.text) => (
      argument: 'int',
      prefix: null,
    ),
    WritingShape.string when _argumentsText.hasMatch(first.text) => (
      argument: 'String',
      prefix: null,
    ),
    WritingShape.string => switch (_prefixOf(first.text)) {
      final String prefix => (argument: 'int', prefix: prefix),
      null => null,
    },
    WritingShape.number => null,
  };
  if (writing == null) {
    throw Refusal(
      'the reference form `${form.form}` is written first as a '
      '${first.shape.word}, "${first.text}", which this generator cannot '
      'write',
    );
  }
  return PlannedForm(
    form: form,
    name: name,
    argument: writing.argument,
    prefix: writing.prefix,
  );
}

// The model says in words how a form is written. The words of a first writing
// this generator can write are of three kinds: the argument as it is, a whole
// number written as a JSON number (`the id`) or text written as a JSON string
// (`the name's text`); or text the model quotes as a JSON string, followed by
// a whole number, which is what the engine reads after it (`"#" followed by
// the place`). Any other words are refused, since no Dart is written from what
// the generator cannot read.
final RegExp _argumentAsItIs = RegExp(r'^the [a-z]+$');
final RegExp _argumentsText = RegExp(r"^the [a-z]+'s text$");
final RegExp _quotedPrefix = RegExp(
  r'^("(?:[^"\\]|\\.)*") followed by the [a-z]+$',
);

/// The text [words] quote before the argument, or `null` where they are not
/// of that kind or quote no text.
String? _prefixOf(String words) {
  final String? quoted = _quotedPrefix.firstMatch(words)?[1];
  if (quoted == null) return null;
  try {
    final Object? prefix = jsonDecode(quoted);
    return prefix is String && prefix.isNotEmpty ? prefix : null;
  } on FormatException {
    return null;
  }
}

/// The methods of [model] must be the surface's callable commands, no more and
/// no fewer, and both must be of the same engine.
void _checkSurface(FacadeModel model, Surface surface) {
  if (model.pin != surface.pin ||
      model.engineVersion != surface.engineVersion) {
    throw Refusal(
      'the facade model is of the engine ${model.engineVersion} at '
      '${model.pin} but the surface is of ${surface.engineVersion} at '
      '${surface.pin}',
    );
  }
  final Set<String> methods = <String>{
    for (final NamespaceModel namespace in model.namespaces)
      for (final MethodModel method in namespace.methods) method.id,
  };
  final Set<String> callable = <String>{
    for (final SurfaceCommand command in surface.callable) command.id,
  };
  final List<String> missing = <String>[
    for (final String id in callable)
      if (!methods.contains(id)) id,
  ];
  final List<String> extra = <String>[
    for (final String id in methods)
      if (!callable.contains(id)) id,
  ];
  if (missing.isNotEmpty || extra.isNotEmpty) {
    throw Refusal(
      'the methods of the model are not the surface\'s callable commands: '
      '${methods.length} methods and ${callable.length} callable commands'
      '${missing.isEmpty ? '' : '; no method for ${_some(missing)}'}'
      '${extra.isEmpty ? '' : '; no callable command for ${_some(extra)}'}',
    );
  }
}

String _some(List<String> ids) =>
    '${ids.take(5).map((String id) => '`$id`').join(', ')}'
    '${ids.length > 5 ? ' and ${ids.length - 5} more' : ''}';

Map<String, NamespaceModel> _namespacesByType(FacadeModel model) {
  final Map<String, NamespaceModel> byType = <String, NamespaceModel>{};
  final Map<String, NamespaceModel> byFile = <String, NamespaceModel>{};
  for (final NamespaceModel namespace in model.namespaces) {
    _requireTypeName(
      namespace.typeName,
      'the type of namespace `${namespace.path}`',
    );
    if (!namespace.typeName.endsWith(typeSuffix) ||
        namespace.typeName == typeSuffix) {
      throw Refusal(
        'namespace `${namespace.path}`: its type `${namespace.typeName}` does '
        'not end in `$typeSuffix`, so its enums have no prefix to be named '
        'after',
      );
    }
    final NamespaceModel? same = byType[namespace.typeName];
    if (same != null) {
      throw Refusal(
        'namespaces `${same.path}` and `${namespace.path}` take the same type '
        'name `${namespace.typeName}`',
      );
    }
    byType[namespace.typeName] = namespace;
    final String file = fileNameOf(namespace.typeName);
    final NamespaceModel? sameFile = byFile[file];
    if (sameFile != null) {
      throw Refusal(
        'namespaces `${sameFile.path}` and `${namespace.path}` take the same '
        'file `$file`',
      );
    }
    byFile[file] = namespace;
  }
  return byType;
}

/// The file a namespace's type is written in: its name in snake case.
String fileNameOf(String typeName) =>
    '${typeName.replaceAllMapped(RegExp('(?<=[a-z0-9])(?=[A-Z])'), (Match _) => '_').toLowerCase()}.dart';

/// What a namespace's enums and command ids are named after: its type name
/// without its suffix, `Layer` of `LayerCommands`.
String prefixOf(String typeName) =>
    typeName.substring(0, typeName.length - typeSuffix.length);

// The model names a member in lower camel case and a type in upper camel
// case, each of letters and digits alone. A name is held to that, because the
// rest stands on it: no member can take the name of a type the generated code
// writes with a capital (its own class, `String`, `Object`, the entry's
// class), the underscore that spells a reserved word is never a model's own,
// and the analyzer's rules for how a name is cased are met by every name.
// The types of the language's own that begin with a lower-case letter, such
// as `bool`, are a member's name by this rule, so each class claims them
// beside its members: a namespace every type a key may take, whichever its
// keys take today ([_keyTypeNames]), an enum type the ones its class is
// written with ([enumTypes]).
final RegExp _memberName = RegExp(r'^[a-z][A-Za-z0-9]*$');
final RegExp _typeName = RegExp(r'^[A-Z][A-Za-z0-9]*$');

void _requireMemberName(String name, String what) {
  if (!_memberName.hasMatch(name)) {
    throw Refusal(
      "$what, `$name`, is not a member's name as the model writes one: "
      'letters and digits, the first a lower-case letter',
    );
  }
}

void _requireTypeName(String name, String what) {
  if (!_typeName.hasMatch(name)) {
    throw Refusal(
      "$what, `$name`, is not a type's name as the model writes one: "
      'letters and digits, the first a capital',
    );
  }
}

PlannedNamespace _planNamespace(
  FacadeModel model,
  NamespaceModel namespace,
  Map<String, NamespaceModel> byType,
  List<NamespaceModel> below,
  GenerationScope scope,
) {
  _requireMemberName(
    namespace.name,
    'the name of namespace `${namespace.path}`',
  );
  final String getterName = escapeName(namespace.name);
  final ({PlannedMethod method, String? typesFrom})? call = _callMethodOf(
    model,
    namespace,
    byType,
  );
  // Every name the class declares is claimed here, each against all the
  // others and against the types a key may take: what every
  // object has, the call the namespace answers, the namespaces below it and
  // its own commands.
  final Set<String> written =
      scope.writtenCalls[namespace.typeName] ?? const <String>{};
  final Map<String, String> members = <String, String>{
    ..._keyTypeNames,
    ..._objectMembers(scope),
    if (written.isNotEmpty)
      engineMember: 'the engine the calls written beside the namespace reach',
    for (final String name in written)
      name: 'the call `$name` written by hand beside the namespace',
    if (call != null)
      callName: 'the call that answers command `${call.method.id}`',
  };
  final Set<String> childNames = <String>{};
  for (final NamespaceModel child in below) {
    _requireMemberName(child.name, 'the name of namespace `${child.path}`');
    final String name = escapeName(child.name);
    _claim(
      members,
      name,
      'namespace `${child.path}`',
      where: '`${namespace.path}`',
    );
    childNames.add(name);
  }
  final List<PlannedMethod> methods = <PlannedMethod>[];
  final List<PlannedStep> steps = <PlannedStep>[];
  for (final MethodModel method in namespace.methods) {
    _requireMemberName(method.name, 'the name of command `${method.id}`');
    final String name = escapeName(method.name);
    final PlannedMethod planned = _planMethod(model, namespace, method, name);
    // A method of the name of a namespace below it keeps its place on that
    // namespace's instance, which is called. Its step is static, so it stays
    // in this class, beside the steps of the namespace's other commands.
    if (!childNames.contains(name)) {
      _claim(
        members,
        name,
        'command `${method.id}`',
        where: '`${namespace.path}`',
      );
      methods.add(planned);
    }
    // A class cannot declare a static member and an instance member of one
    // name, so a step claims its name among every member of the class.
    _requireMemberName(method.step, 'the step of command `${method.id}`');
    final String step = escapeName(method.step);
    _claim(
      members,
      step,
      'the step of command `${method.id}`',
      where: '`${namespace.path}`',
    );
    steps.add(
      PlannedStep(name: step, inBatch: method.inBatch, method: planned),
    );
  }
  return PlannedNamespace(
    path: namespace.path,
    typeName: namespace.typeName,
    fileName: fileNameOf(namespace.typeName),
    getterName: getterName,
    isTopLevel: namespace.parent == null,
    doc: namespace.doc,
    children: <PlannedChild>[
      for (final NamespaceModel child in below)
        PlannedChild(
          name: escapeName(child.name),
          typeName: child.typeName,
          doc: child.doc,
        ),
    ],
    callMethod: call?.method,
    callTypesFrom: call?.typesFrom,
    methods: methods,
    steps: steps,
    enums: <PlannedEnum>[
      for (final EnumModel each in namespace.enums)
        _planEnum(namespace, each, scope),
    ],
    exposesEngine: written.isNotEmpty,
  );
}

/// The method of the namespace above [namespace] that has its name, if one
/// does, made into the method its instance is called with.
({PlannedMethod method, String? typesFrom})? _callMethodOf(
  FacadeModel model,
  NamespaceModel namespace,
  Map<String, NamespaceModel> byType,
) {
  final String? parentType = namespace.parent;
  if (parentType == null) return null;
  final NamespaceModel parent = byType[parentType]!;
  final String own = escapeName(namespace.name);
  for (final MethodModel method in parent.methods) {
    if (escapeName(method.name) != own) continue;
    final PlannedMethod planned = _planMethod(model, parent, method, callName);
    final Set<String> enums = <String>{
      for (final EnumModel each in parent.enums)
        '${prefixOf(parent.typeName)}${each.name}',
    };
    return (
      method: planned,
      typesFrom: planned.params.any((PlannedParam p) => enums.contains(p.type))
          ? fileNameOf(parent.typeName)
          : null,
    );
  }
  return null;
}

PlannedMethod _planMethod(
  FacadeModel model,
  NamespaceModel namespace,
  MethodModel method,
  String name,
) {
  final Map<String, String> taken = <String, String>{
    model.extra: 'the parameter that passes the extra keys',
  };
  final List<PlannedParam> params = <PlannedParam>[];
  for (final ParamModel param in method.params) {
    _requireMemberName(
      param.name,
      'the name of key `${param.key}` of command `${method.id}`',
    );
    final String paramName = escapeName(param.name);
    _claim(
      taken,
      paramName,
      'key `${param.key}`',
      where: 'command `${method.id}`',
    );
    final DartType type = _typeOf(namespace, method, param);
    params.add(
      PlannedParam(
        key: param.key,
        name: paramName,
        required: param.required,
        type: type.name,
        library: type.library,
        doc: param.doc,
      ),
    );
  }
  return PlannedMethod(
    id: method.id,
    name: name,
    keysClass: keysClassOf(namespace, method),
    summary: method.summary,
    detail: method.detail,
    params: params,
  );
}

/// The class that holds the keys of [method], a command of [namespace]: its
/// command id's constant, spelled as a type, and [keysSuffix].
String keysClassOf(NamespaceModel namespace, MethodModel method) =>
    '${prefixOf(namespace.typeName)}${_upperFirst(method.name)}$keysSuffix';

DartType _typeOf(
  NamespaceModel namespace,
  MethodModel method,
  ParamModel param,
) {
  final DartType? plain = dartTypeOf(param.type);
  if (plain != null) return plain;
  final String name = param.enumName!;
  if (!namespace.enums.any((EnumModel each) => each.name == name)) {
    throw Refusal(
      'command `${method.id}` key `${param.key}`: its enum `$name` is no enum '
      'of `${namespace.path}`',
    );
  }
  return (name: '${prefixOf(namespace.typeName)}$name', library: null);
}

PlannedEnum _planEnum(
  NamespaceModel namespace,
  EnumModel each,
  GenerationScope scope,
) {
  final String where = 'command `${each.command}` key `${each.key}`';
  _requireTypeName(each.name, 'the enum of $where');
  final Map<String, String> taken = <String, String>{
    for (final String type in enumTypes)
      type: 'the type `$type` every enum type is written with',
    for (final String member in enumMembers)
      member: 'the member `$member` every enum type has',
    ..._objectMembers(scope),
  };
  final Map<String, List<PlannedAlias>> aliases = <String, List<PlannedAlias>>{
    for (final CaseModel one in each.cases) one.value: <PlannedAlias>[],
  };
  final List<PlannedCase> cases = <PlannedCase>[];
  for (final CaseModel one in each.cases) {
    _requireMemberName(one.name, 'the value `${one.value}` of $where');
    final String name = escapeName(one.name);
    _claim(taken, name, 'the value `${one.value}`', where: where);
    cases.add(
      PlannedCase(
        name: name,
        value: one.value,
        doc: one.doc,
        aliases: aliases[one.value]!,
      ),
    );
  }
  for (final AliasModel alias in each.aliases) {
    final List<PlannedAlias>? ofWord = aliases[alias.of];
    if (ofWord == null) {
      throw Refusal(
        '$where: the alias `${alias.name}` stands for `${alias.of}`, which is '
        'no value of the key',
      );
    }
    _requireMemberName(alias.name, 'an alias of `${alias.of}` of $where');
    final String name = escapeName(alias.name);
    _claim(
      taken,
      name,
      'the alias `${alias.name}` of `${alias.of}`',
      where: where,
    );
    ofWord.add(PlannedAlias(name: name, word: alias.name));
  }
  return PlannedEnum(
    className: '${prefixOf(namespace.typeName)}${each.name}',
    doc: each.doc,
    cases: cases,
  );
}

/// The members every object has, each with what it is: names no member of a
/// class the facade writes can take, an instance member and a constant alike,
/// since a class cannot declare a static member of the name of an instance
/// member it inherits.
Map<String, String> _objectMembers(GenerationScope scope) => <String, String>{
  for (final String member in scope.objectMembers)
    member: 'the member `$member` of every object',
};

/// Records that [what] takes [name] in [taken], or refuses naming both it and
/// what took it.
void _claim(
  Map<String, String> taken,
  String name,
  String what, {
  String? where,
}) {
  final String? other = taken[name];
  if (other != null) {
    throw Refusal(
      '$other and $what take the same name `$name`'
      '${where == null ? '' : ' in $where'}',
    );
  }
  taken[name] = what;
}

/// A namespace the engine holds is an extension getter, which an instance
/// member of the engine of the same name would shadow without a word.
void _checkTopLevel(List<PlannedNamespace> namespaces, GenerationScope scope) {
  final Map<String, String> taken = <String, String>{
    for (final String member in scope.engineMembers)
      member: 'the member `$member` of `$engineClass`',
  };
  for (final PlannedNamespace namespace in namespaces) {
    if (!namespace.isTopLevel) continue;
    _claim(
      taken,
      namespace.getterName,
      'namespace `${namespace.path}`',
      where: 'the engine',
    );
  }
}

/// Each command of [namespaces] that takes a key, once and in the model's
/// order, with the names of its keys claimed in the class that holds them.
///
/// A class cannot declare a static member of the name of an instance member it
/// inherits, so a key named as a member every object has is refused there,
/// naming both. Each key's name is the name of the parameter that sends it,
/// which no two keys of a command share.
List<PlannedMethod> _planKeys(
  List<PlannedNamespace> namespaces,
  GenerationScope scope,
) {
  final List<PlannedMethod> keys = <PlannedMethod>[];
  for (final PlannedNamespace namespace in namespaces) {
    for (final PlannedStep step in namespace.steps) {
      final PlannedMethod method = step.method;
      if (method.params.isEmpty) continue;
      final Map<String, String> taken = _objectMembers(scope);
      for (final PlannedParam param in method.params) {
        _claim(
          taken,
          param.name,
          'key `${param.key}`',
          where: '`${method.keysClass}`',
        );
      }
      keys.add(method);
    }
  }
  return keys;
}

/// Every top-level name the facade writes, against every other and against
/// what the generated files import.
void _checkTopLevelNames(
  List<PlannedNamespace> namespaces,
  List<PlannedMethod> keys,
  List<PlannedRequest<RequestModel>> requests,
  List<PlannedView> views,
  GenerationScope scope,
) {
  final Map<String, String> taken = <String, String>{
    for (final String name in scope.importedNames)
      name: 'the name `$name` the generated files import',
  };
  // Each is claimed against what the generated files import, so a type of one
  // of these names written by hand, a reference beside the generated one among
  // them, is refused.
  for (final (String name, String what) in <(String, String)>[
    (toolsClass, 'the class of the tools'),
    (commandIdsClass, 'the class of the command ids'),
    (countsClass, 'the class of the counts'),
    (keyType, 'the type of the commands\' keys'),
    (methodsClass, 'the class of the engine\'s methods'),
    (doorsClass, 'the class of the engine\'s doors'),
    (referenceType, 'the type of a reference to an item'),
  ]) {
    _claim(taken, name, what);
  }
  for (final PlannedMethod method in keys) {
    _claim(
      taken,
      method.keysClass,
      'the class of the keys of command `${method.id}`',
    );
  }
  for (final PlannedRequest<RequestModel> request in requests) {
    if (request.keys.isEmpty) continue;
    _claim(
      taken,
      request.keysClass,
      'the class of the keys of ${request.model.kind} `${request.model.name}`',
    );
  }
  for (final PlannedView view in views) {
    _claim(taken, view.name, 'a view (${view.doc})');
  }
  for (final PlannedNamespace namespace in namespaces) {
    _claim(taken, namespace.typeName, 'namespace `${namespace.path}`');
    if (namespace.isTopLevel) {
      _claim(
        taken,
        extensionNameOf(namespace.typeName),
        'the extension of namespace `${namespace.path}`',
      );
    }
    for (final PlannedEnum each in namespace.enums) {
      _claim(taken, each.className, 'an enum of namespace `${namespace.path}`');
    }
  }
}

/// The name of the extension that hands a top-level namespace out of the
/// engine.
String extensionNameOf(String typeName) => '${typeName}On$engineClass';

final RegExp _toolName = RegExp(r'^[a-z][a-z0-9]*(_[a-z0-9]+)*$');

List<PlannedTool> _planTools(Surface surface, GenerationScope scope) {
  final Map<String, String> taken = <String, String>{
    ..._objectMembers(scope),
    allName: 'the list of every tool',
    changingNothingName: 'the set of the tools that change nothing',
  };
  final List<PlannedTool> tools = <PlannedTool>[];
  for (final SurfaceTool tool in surface.tools) {
    if (!_toolName.hasMatch(tool.name)) {
      throw Refusal(
        'tool `${tool.name}`: its name is not words of letters and digits '
        'joined by underscores',
      );
    }
    final String constant = escapeName(_camel(tool.name.split('_')));
    _claim(taken, constant, 'tool `${tool.name}`', where: '`$toolsClass`');
    tools.add(
      PlannedTool(
        name: tool.name,
        constant: constant,
        description: tool.description,
        changesDocument: tool.changesDocument,
      ),
    );
  }
  return tools;
}

final RegExp _requestName = RegExp(
  r'^[a-z][A-Za-z0-9]*(\.[a-z][A-Za-z0-9]*)*$',
);

/// The class [holder] of [requests], the engine's methods or its doors: each
/// one's constant, named as its words joined, every word after the first with a
/// capital (`templateOpen` of `template.open`), and the class of its keys,
/// named as that with a capital and [keysSuffix], holding a constant for each
/// key, named as the key. [beside] names the members the class holds beside the
/// constants, each with what it is.
List<PlannedRequest<T>> _planRequests<T extends RequestModel>(
  List<T> requests, {
  required String holder,
  required String keysSuffix,
  required Map<String, String> beside,
  required GenerationScope scope,
}) {
  final Map<String, String> taken = <String, String>{
    ..._objectMembers(scope),
    ...beside,
  };
  final List<PlannedRequest<T>> planned = <PlannedRequest<T>>[];
  for (final T request in requests) {
    final String named = '${request.kind} `${request.name}`';
    if (!_requestName.hasMatch(request.name)) {
      throw Refusal(
        '$named: its name is not words of letters and digits, each beginning '
        'with a lower-case letter, joined by dots',
      );
    }
    final String joined = _camel(request.name.split('.'));
    final String constant = escapeName(joined);
    _claim(taken, constant, named, where: '`$holder`');
    final String keysClass = '${_upperFirst(joined)}$keysSuffix';
    final Map<String, String> keysTaken = _objectMembers(scope);
    final List<PlannedRequestKey> keys = <PlannedRequestKey>[];
    for (final RequestKeyModel key in request.keys) {
      _requireMemberName(key.key, 'a key of $named');
      final String keyConstant = escapeName(key.key);
      _claim(keysTaken, keyConstant, 'key `${key.key}`', where: '`$keysClass`');
      keys.add(
        PlannedRequestKey(key: key.key, constant: keyConstant, doc: key.doc),
      );
    }
    planned.add(
      PlannedRequest<T>(
        model: request,
        constant: constant,
        keysClass: keysClass,
        keys: keys,
      ),
    );
  }
  return planned;
}

List<PlannedCommandId> _planCommandIds(
  FacadeModel model,
  GenerationScope scope,
) {
  final Map<String, String> taken = <String, String>{
    ..._objectMembers(scope),
    allName: 'the list of every command id',
  };
  final List<PlannedCommandId> ids = <PlannedCommandId>[];
  for (final NamespaceModel namespace in model.namespaces) {
    for (final MethodModel method in namespace.methods) {
      final String constant = escapeName(
        _lowerFirst(prefixOf(namespace.typeName)) + _upperFirst(method.name),
      );
      _claim(
        taken,
        constant,
        'command `${method.id}`',
        where: '`$commandIdsClass`',
      );
      ids.add(
        PlannedCommandId(
          id: method.id,
          constant: constant,
          label: method.summary,
        ),
      );
    }
  }
  return ids;
}

/// [words] as one name, every word after the first with a capital.
String _camel(List<String> words) =>
    words.first + words.skip(1).map(_upperFirst).join();

String _upperFirst(String word) =>
    word.isEmpty ? word : '${word[0].toUpperCase()}${word.substring(1)}';

String _lowerFirst(String word) =>
    word.isEmpty ? word : '${word[0].toLowerCase()}${word.substring(1)}';
