// What the check that no command's key is written by hand reads: the files it holds, resolved by the
// analyzer, and each place in them where a command's parameters are read or written with a key that
// is not the generated constant of it.

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:effects_dart/effects_dart.dart' show EffectsEngine;
import 'package:effects_dart/src/generated/engine_methods.dart'
    show ExecMethodKeys;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/generator/plan.dart' show keyType;
import 'workbench.dart';

/// The generated file of the commands' keys, from the package's root.
const String keysSource = 'lib/src/generated/command_keys.dart';

/// The library that declares the commands' keys, as a constant of it is resolved.
const String keysLibrary =
    'package:effects_dart/src/generated/command_keys.dart';

/// The one key of a command written by hand, which the engine takes with every command and its
/// description types for some alone, by its class and its name: `EffectsEngine.compositionKey`.
const (String, String) everyCommandKey = ('EffectsEngine', 'compositionKey');

/// The library [everyCommandKey] is declared in.
const String everyCommandKeyLibrary =
    'package:effects_dart/src/effects_engine.dart';

/// The type of what a stand-in was sent with a command (`test/support/sent_params.dart`).
const String sentParamsType = 'SentParams';

/// The places that hold no command's key as a string, from the package's root: the package's
/// library but what the generator writes, the example app, its stand-ins and their tests, and the
/// package's tests.
const List<String> heldPlaces = <String>[
  'lib',
  'example/lib',
  'example/test',
  'example/integration_test',
  'test',
];

/// What [heldPlaces] leave out, from the package's root: the generated facade, which writes every
/// key through its constant, as `test/generated_facade_test.dart` holds.
const String generatedPlace = 'lib/src/generated';

/// The classes of the keys [source] declares, each with its constants in order, as each constant's
/// name and the text it holds: the string each makes its typed key of (`CommandKey._('start')`).
Map<String, List<(String, String)>> keysDeclared(
  String source,
) => <String, List<(String, String)>>{
  for (final ClassDeclaration each in parseString(
    content: source,
  ).unit.declarations.whereType<ClassDeclaration>())
    each.namePart.typeName.lexeme: <(String, String)>[
      for (final ClassMember member in each.body.members)
        if (member is FieldDeclaration)
          for (final VariableDeclaration constant in member.fields.variables)
            (constant.name.lexeme, keyMadeBy(constant.initializer!)),
    ],
};

/// The text the typed key [made] holds, as the generator makes one: `CommandKey._('start')`, read
/// unresolved. Anything else is no key the generator made, and fails the test.
String keyMadeBy(Expression made) => switch (made) {
  MethodInvocation(
    target: SimpleIdentifier(name: keyType),
    methodName: SimpleIdentifier(name: '_'),
    argumentList: ArgumentList(arguments: [final SimpleStringLiteral spelled]),
  ) =>
    spelled.value,
  _ => throw TestFailure('this is no key the generator made: $made'),
};

/// Every key the generated constants hold: those of every command that takes one, as the model
/// gives them, read from what the generator wrote.
Set<String> generatedKeys() => <String>{
  for (final List<(String, String)> constants in keysDeclared(
    File(p.join(repositoryRoot.path, keysSource)).readAsStringSync(),
  ).values)
    for (final (_, String key) in constants) key,
};

/// The keys of each command, by its id, as the generated steps write them, and the id of the command
/// each generated call and step runs, by its class and its name.
({Map<String, Set<String>> keys, Map<(String, String), String> ids})
generatedCommands() {
  final Map<String, List<(String, String)>> classes = keysDeclared(
    File(p.join(repositoryRoot.path, keysSource)).readAsStringSync(),
  );
  final Map<String, Set<String>> keys = <String, Set<String>>{};
  final Map<(String, String), String> ids = <(String, String), String>{};
  for (final FileSystemEntity entity in Directory(
    p.join(repositoryRoot.path, p.dirname(keysSource)),
  ).listSync()) {
    if (entity is! File || !entity.path.endsWith('_commands.dart')) continue;
    for (final ClassDeclaration declared in parseString(
      content: entity.readAsStringSync(),
    ).unit.declarations.whereType<ClassDeclaration>()) {
      for (final ClassMember member in declared.body.members) {
        if (member case MethodDeclaration(
          body: ExpressionFunctionBody(
            expression: MethodInvocation(
              target: SimpleIdentifier(name: 'GeneratedCommandEntry'),
              :final SimpleIdentifier methodName,
              :final ArgumentList argumentList,
            ),
          ),
        )) {
          final List<Expression> given = <Expression>[
            for (final Argument argument in argumentList.arguments)
              argument.argumentExpression,
          ];
          final int at = methodName.name == 'step' ? 0 : 1;
          final String id = (given[at] as SimpleStringLiteral).value;
          ids[(declared.namePart.typeName.lexeme, member.name.lexeme)] = id;
          keys[id] = <String>{
            for (final CollectionElement entry
                in (given[at + 1] as SetOrMapLiteral).elements)
              if (entry case MapLiteralEntry(
                key: PrefixedIdentifier(:final SimpleIdentifier prefix),
              ))
                for (final (_, String key)
                    in classes[prefix.name] ?? const <(String, String)>[])
                  key,
          };
        }
      }
    }
  }
  return (keys: keys, ids: ids);
}

/// The Dart files of [places], each from the package's root: a folder's files, or the file named;
/// none of [generatedPlace].
List<String> heldSources(List<String> places) => <String>[
  for (final String place in places)
    if (place.endsWith('.dart'))
      place
    else
      for (final FileSystemEntity entity in Directory(
        p.join(repositoryRoot.path, place),
      ).listSync(recursive: true))
        if (entity is File &&
            entity.path.endsWith('.dart') &&
            !p.isWithin(
              generatedPlace,
              p.relative(entity.path, from: repositoryRoot.path),
            ))
          p.relative(entity.path, from: repositoryRoot.path),
]..sort();

/// The units of [sources], each from the package's root, as the analyzer resolves them over the
/// tree with [overlays] laid over it, the text of a file by its path from the package's root; and
/// the errors of each, by its source.
Future<(Map<String, ResolvedUnitResult>, Map<String, List<String>>)> resolve(
  List<String> sources, {
  Map<String, String> overlays = const <String, String>{},
}) async {
  final String root = repositoryRoot.absolute.path;
  final OverlayResourceProvider provider = OverlayResourceProvider(
    PhysicalResourceProvider.INSTANCE,
  );
  for (final MapEntry<String, String> overlay in overlays.entries) {
    provider.setOverlay(
      p.join(root, overlay.key),
      content: overlay.value,
      modificationStamp: 0,
    );
  }
  final AnalysisContextCollection collection = AnalysisContextCollection(
    includedPaths: <String>[
      for (final String source in sources) p.join(root, source),
    ],
    sdkPath: dartSdkPath,
    resourceProvider: provider,
  );
  final Map<String, ResolvedUnitResult> units = <String, ResolvedUnitResult>{};
  final Map<String, List<String>> errors = <String, List<String>>{};
  for (final String source in sources) {
    final String file = p.join(root, source);
    final SomeResolvedUnitResult result = await collection
        .contextFor(file)
        .currentSession
        .getResolvedUnit(file);
    expect(result, isA<ResolvedUnitResult>(), reason: source);
    final ResolvedUnitResult resolved = result as ResolvedUnitResult;
    units[source] = resolved;
    errors[source] = <String>[
      for (final Diagnostic diagnostic in resolved.diagnostics)
        if (diagnostic.severity == Severity.error)
          '${resolved.lineInfo.getLocation(diagnostic.offset).lineNumber}: '
              '${diagnostic.message}',
    ];
  }
  return (units, errors);
}

/// Each place in [sources], from the package's root, where a command's key is written as anything
/// but its constant, as `<source>:<line>: <what>`, with [overlays] laid over the tree as [resolve]
/// lays them. Every source must resolve with no error, so that every name in it is known.
///
/// The composition written by [everyCommandKey] is such a place where it is written for a command
/// whose typed call takes `comp`, and for one of [ignoringComp], the ids of the commands the
/// parent's model marks as acting in the active composition whatever `comp` names
/// ([commandsIgnoringComp]).
Future<List<String>> handWrittenKeys(
  List<String> sources, {
  Map<String, String> overlays = const <String, String>{},
  Set<String> ignoringComp = const <String>{},
}) async {
  final (
    Map<String, ResolvedUnitResult> units,
    Map<String, List<String>> errors,
  ) = await resolve(
    sources,
    overlays: overlays,
  );
  expect(
    <String, List<String>>{
      for (final MapEntry<String, List<String>> each in errors.entries)
        if (each.value.isNotEmpty) each.key: each.value,
    },
    isEmpty,
    reason: 'each held file resolves, so that every name in it is known',
  );
  final ({Map<String, Set<String>> keys, Map<(String, String), String> ids})
  commands = generatedCommands();
  final Map<String, _Answered> answered = <String, _Answered>{
    for (final MapEntry<String, ResolvedUnitResult> unit in units.entries)
      ..._answeredMaps(unit.key, unit.value),
  };
  final Set<String> keys = generatedKeys();
  final List<String> found = <String>[];
  final Set<(String, int)> reported = <(String, int)>{};
  for (final MapEntry<String, ResolvedUnitResult> unit in units.entries) {
    unit.value.unit.accept(
      _Keys(
        unit.key,
        unit.value.lineInfo,
        keys,
        commands.keys,
        commands.ids,
        ignoringComp,
        answered,
        found,
        reported,
      ),
    );
  }
  return found;
}

/// The ids of the commands [model], the parent's facade model as its JSON reads, marks as acting in
/// the active composition whatever `comp` names (`ignoresComp`).
Set<String> commandsIgnoringComp(Map<String, Object?> model) => <String>{
  for (final Object? namespace in model['namespaces']! as List<Object?>)
    for (final Object? method
        in (namespace! as Map<String, Object?>)['methods']! as List<Object?>)
      if (method case {'id': final String id, 'ignoresComp': true}) id,
};

/// A map literal a function, a method, a getter or a final variable answers, with the file it
/// stands in.
typedef _Answered = ({String source, LineInfo lines, SetOrMapLiteral map});

/// How [element], a function, a method, a getter or a variable, is known across files: the file and
/// the place its declaration names it at, a variable's for the getter that reads it.
String? _answererKey(Element element) {
  String? keyOf(Fragment fragment) => fragment.nameOffset == null
      ? null
      : '${fragment.libraryFragment?.source.fullName}@${fragment.nameOffset}';
  return keyOf(element.firstFragment) ??
      switch (element) {
        // The getter a variable makes is named where the variable is.
        final PropertyAccessorElement getter => keyOf(
          getter.variable.firstFragment,
        ),
        _ => null,
      };
}

/// The map literal each function, method, getter and final variable of [unit] answers, where all
/// it does is answer one: its expression body, the one statement of its block, a `return`, or its
/// initializer.
Map<String, _Answered> _answeredMaps(String source, ResolvedUnitResult unit) {
  final Map<String, _Answered> found = <String, _Answered>{};
  void answers(Element? element, Expression? answer) {
    if (element == null || answer is! SetOrMapLiteral || !answer.isMap) return;
    if (_answererKey(element) case final String key) {
      found[key] = (source: source, lines: unit.lineInfo, map: answer);
    }
  }

  Expression? answerOf(FunctionBody body) => switch (body) {
    ExpressionFunctionBody(:final Expression expression) => expression,
    BlockFunctionBody(
      block: Block(statements: [ReturnStatement(:final expression)]),
    ) =>
      expression,
    _ => null,
  };

  unit.unit.accept(
    _Declarations(
      onMethod: (MethodDeclaration node) =>
          answers(node.declaredFragment?.element, answerOf(node.body)),
      onFunction: (FunctionDeclaration node) => answers(
        node.declaredFragment?.element,
        answerOf(node.functionExpression.body),
      ),
      onVariable: (VariableDeclaration node) {
        if (node.parent
            case VariableDeclarationList(isFinal: true) ||
                VariableDeclarationList(isConst: true)) {
          answers(node.declaredFragment?.element, node.initializer);
        }
      },
    ),
  );
  return found;
}

final class _Declarations extends RecursiveAstVisitor<void> {
  _Declarations({
    required this.onMethod,
    required this.onFunction,
    required this.onVariable,
  });

  final void Function(MethodDeclaration node) onMethod;
  final void Function(FunctionDeclaration node) onFunction;
  final void Function(VariableDeclaration node) onVariable;

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    onMethod(node);
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    onFunction(node);
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    onVariable(node);
    super.visitVariableDeclaration(node);
  }
}

/// Whether [type] is the type of what a stand-in was sent with a command.
bool isSentParams(DartType? type) =>
    type?.element is ExtensionTypeElement &&
    type!.element!.name == sentParamsType;

/// Whether [type] is what a command was sent, or a list or another collection of them.
bool isSentOrMany(DartType? type) =>
    isSentParams(type) ||
    (type is InterfaceType &&
        type.typeArguments.length == 1 &&
        isSentParams(type.typeArguments.single));

/// Whether [type] is a plain map, or a list or another collection of them, a `Future` of either
/// among them: what holds what was sent where its keys are read unseen.
bool isPlainMapOrMany(DartType? type) {
  if (type is! InterfaceType) return false;
  if (type.isDartCoreMap) return true;
  if (type.typeArguments.length != 1) return false;
  final DartType element = type.typeArguments.single;
  return (type.isDartAsyncFuture || type.isDartAsyncFutureOr)
      ? isPlainMapOrMany(element)
      : element is InterfaceType && element.isDartCoreMap;
}

/// What [expression] names, where it is a name: a variable, a getter or a constant, read alone or
/// through what holds it.
Element? namedBy(Expression expression) => switch (expression) {
  Identifier(:final Element? element) => element,
  PropertyAccess(:final SimpleIdentifier propertyName) => propertyName.element,
  _ => null,
};

/// Whether [expression] names a generated key's constant, or [everyCommandKey].
bool namesAKey(Expression expression) =>
    namedBy(expression)?.library?.uri.toString() == keysLibrary ||
    namesEveryCommandKey(expression);

/// Whether [expression] names [everyCommandKey].
bool namesEveryCommandKey(Expression expression) {
  final Element? element = namedBy(expression);
  return element?.library?.uri.toString() == everyCommandKeyLibrary &&
      element?.enclosingElement?.name == everyCommandKey.$1 &&
      element?.name == everyCommandKey.$2;
}

/// The text [expression] holds when it is a string written out, in any form: a literal, literals
/// side by side, or an interpolation of no value.
String? writtenString(Expression expression) => switch (expression) {
  final StringLiteral literal => literal.stringValue,
  _ => null,
};

/// The text [expression] stands for when it is a constant, a literal or a name of one, and `null`
/// when it is no constant.
String? constantText(Expression expression) {
  if (writtenString(expression) case final String text) return text;
  return switch (namedBy(expression)) {
    final PropertyAccessorElement getter =>
      getter.variable.computeConstantValue()?.toStringValue(),
    final VariableElement variable =>
      variable.computeConstantValue()?.toStringValue(),
    _ => null,
  };
}

/// The text [key] spells by hand: a string written out, or a constant of the code's own that holds
/// one, which a key the engine renames would leave behind as much; `null` for a generated key's
/// constant, for [everyCommandKey], and for what is no constant.
String? handWrittenText(Expression key) =>
    namesAKey(key) ? null : constantText(key);

/// Whether [parameter] takes a command's keys: the parameters of a step made by hand, of an `exec`,
/// the extra keys of a call or a step of the facade, and what a stand-in was sent.
bool takesKeys(FormalParameterElement parameter) {
  final Element? owner = parameter.enclosingElement;
  final String? library = owner?.library?.uri.toString();
  final String? type = switch (owner) {
    final ConstructorElement constructor => constructor.enclosingElement.name,
    final MethodElement method => method.enclosingElement?.name,
    _ => null,
  };
  return switch ((library, type, parameter.name)) {
    ('package:effects_dart/src/run_step.dart', 'RunStep', 'params') => true,
    ('package:effects_dart/src/effects_engine.dart', 'EffectsEngine', 'params')
        when owner?.name == 'exec' =>
      true,
    (final String library, _, 'extra')
        when library.startsWith('package:effects_dart/src/generated/') =>
      true,
    (_, const (sentParamsType), _) => owner is ConstructorElement,
    _ => false,
  };
}

final class _Keys extends RecursiveAstVisitor<void> {
  _Keys(
    this._source,
    this._lines,
    this._keys,
    this._commandKeys,
    this._ids,
    this._ignoringComp,
    this._answered,
    this._found,
    this._reported,
  );

  final String _source;
  final LineInfo _lines;

  /// Every key of every command: what a map whose command is not known may hold of none.
  final Set<String> _keys;

  /// The keys of each command, by its id.
  final Map<String, Set<String>> _commandKeys;

  /// The id of the command each generated call and step runs, by its class and its name.
  final Map<(String, String), String> _ids;

  /// The ids of the commands the parent's model marks as acting in the active composition whatever
  /// `comp` names.
  final Set<String> _ignoringComp;

  /// The map literal each function, method, getter and final variable of the held files answers,
  /// by [_answererKey].
  final Map<String, _Answered> _answered;

  final List<String> _found;

  /// Where a key was reported already, by its file and its offset, across the files: a map many
  /// calls are given is named once, for the first.
  final Set<(String, int)> _reported;

  void _report(AstNode node, String what, {String? source, LineInfo? lines}) {
    final String file = source ?? _source;
    if (!_reported.add((file, node.offset))) return;
    _found.add(
      '$file:${(lines ?? _lines).getLocation(node.offset).lineNumber}: $what',
    );
  }

  /// A key of what a stand-in was sent, matched by [key] in a map pattern, which takes any constant
  /// where `SentParams` itself takes a `CommandKey` alone: a string written out, or a constant, that
  /// is a key of a command; not a constant of the keys, nor a constant that names no command's key.
  void _read(Expression key, String how) {
    if (namesAKey(key)) return;
    if (constantText(key) case final String text when !_keys.contains(text)) {
      return;
    }
    _report(key, '$how ${key.toSource()}');
  }

  /// The keys a map of the parameters of [command] is written with: any written as a string that is
  /// a key of it, `EffectsEngine.compositionKey`'s among them, or of any command where [command] is
  /// not known; and `EffectsEngine.compositionKey` itself where [command] is known and takes no
  /// composition by it ([_compositionRefused]). A command no generated call runs, as a test's own
  /// `a.command`, takes no key of the engine's. A map a function, a method, a getter or a final
  /// variable answers is held in the file it stands in.
  void _written(
    SetOrMapLiteral map,
    String how, {
    String? command,
    String? source,
    LineInfo? lines,
  }) {
    final Set<String> keys = command == null
        ? _keys
        : <String>{
            ...?_commandKeys[command],
            if (_commandKeys.containsKey(command)) EffectsEngine.compositionKey,
          };
    // A map spread into the one given holds keys of the map the call is given, so it is read
    // through too, wherever it was answered. A map that reaches itself through a spread is read
    // once.
    if (!_reading.add(map)) return;
    void entries(Iterable<CollectionElement> elements) {
      for (final CollectionElement element in elements) {
        switch (element) {
          case MapLiteralEntry(:final Expression key):
            if (handWrittenText(key) case final String text
                when keys.contains(text)) {
              _report(
                key,
                '$how ${key.toSource()}',
                source: source,
                lines: lines,
              );
            } else if (command != null && namesEveryCommandKey(key)) {
              if (_compositionRefused(command) case final String why) {
                _report(
                  key,
                  '$how ${key.toSource()}, $why',
                  source: source,
                  lines: lines,
                );
              }
            }
          case IfElement(:final CollectionElement thenElement):
            entries(<CollectionElement>[thenElement, ?element.elseElement]);
          case ForElement(:final CollectionElement body):
            entries(<CollectionElement>[body]);
          case SpreadElement(:final Expression expression):
            _given(
              expression,
              how,
              command: command,
              source: source,
              lines: lines,
            );
          default:
        }
      }
    }

    try {
      entries(map.elements);
    } finally {
      _reading.remove(map);
    }
  }

  /// Why [command] is given no composition by `EffectsEngine.compositionKey`, or `null` where it may
  /// be: its typed call takes `comp`, which is where the composition goes; or the parent's model
  /// marks it as acting in the active composition whatever `comp` names, so that none goes to it.
  String? _compositionRefused(String command) =>
      (_commandKeys[command]?.contains(EffectsEngine.compositionKey) ?? false)
      ? 'where its typed call takes `comp`'
      : _ignoringComp.contains(command)
      ? 'which it ignores: it acts in the active composition'
      : null;

  /// The maps being read through, so that a map whose spread reaches itself is read once.
  final Set<SetOrMapLiteral> _reading = <SetOrMapLiteral>{};

  /// [given], a map a command is given or a test expects sent: written in place, or answered by a
  /// function, a method, a getter or a final variable it names, wherever that stands among the held
  /// files. One written in place stands in [source], whose lines are [lines], where a map answered
  /// in another file spreads it; in the file read where neither is given.
  void _given(
    Expression given,
    String how, {
    String? command,
    String? source,
    LineInfo? lines,
  }) {
    if (given is SetOrMapLiteral) {
      if (given.isMap) {
        _written(given, how, command: command, source: source, lines: lines);
      }
      return;
    }
    final Element? named = switch (given) {
      MethodInvocation(:final SimpleIdentifier methodName) =>
        methodName.element,
      Identifier(:final Element? element) => element,
      PropertyAccess(:final SimpleIdentifier propertyName) =>
        propertyName.element,
      _ => null,
    };
    if (named == null) return;
    if (_answered[_answererKey(named)] case final _Answered answered) {
      _written(
        answered.map,
        how,
        command: command,
        source: answered.source,
        lines: answered.lines,
      );
    }
  }

  /// What a command was sent, [sent], handed on to [node], which holds it as [held]: reported where
  /// [held] is a plain map, or a collection of them, under which its keys would be read unseen.
  void _held(AstNode node, DartType? sent, DartType? held) {
    if (!isSentOrMany(sent) || !isPlainMapOrMany(held)) return;
    _report(
      node,
      'what was sent held as ${held?.getDisplayString()}, where its keys are '
      'read unseen',
    );
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    _held(
      node,
      node.initializer?.staticType,
      node.declaredFragment?.element.type,
    );
    super.visitVariableDeclaration(node);
  }

  @override
  void visitForEachPartsWithDeclaration(ForEachPartsWithDeclaration node) {
    final DartType? iterable = node.iterable.staticType;
    if (isSentOrMany(iterable) && !isSentParams(iterable)) {
      final DartType? held = node.loopVariable.declaredFragment?.element.type;
      if (held is InterfaceType && held.isDartCoreMap) {
        _held(node.loopVariable, iterable, held);
      }
    }
    super.visitForEachPartsWithDeclaration(node);
  }

  @override
  void visitReturnStatement(ReturnStatement node) {
    _returned(node, node.expression);
    super.visitReturnStatement(node);
  }

  @override
  void visitExpressionFunctionBody(ExpressionFunctionBody node) {
    _returned(node, node.expression);
    super.visitExpressionFunctionBody(node);
  }

  /// [answer], what [node] answers, held as the answer of the function it stands in is declared.
  void _returned(AstNode node, Expression? answer) {
    if (answer == null || !isSentOrMany(answer.staticType)) return;
    final AstNode? function = node.thisOrAncestorMatching(
      (AstNode each) => each is FunctionExpression || each is MethodDeclaration,
    );
    final DartType? declared = switch (function) {
      final MethodDeclaration method =>
        method.declaredFragment?.element.returnType,
      final FunctionExpression expression =>
        expression.declaredFragment?.element.returnType,
      _ => null,
    };
    _held(answer, answer.staticType, declared);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // A function a collection of what was sent is walked with takes each as its first parameter,
    // handed over as it stands or by a name.
    final AstNode? arguments = switch (node.parent) {
      final NamedArgument named => named.parent,
      final AstNode other => other,
      null => null,
    };
    if (arguments
        case ArgumentList(
          parent: MethodInvocation(:final Expression? realTarget),
        )
        when isSentOrMany(realTarget?.staticType) &&
            !isSentParams(realTarget?.staticType)) {
      if (node.parameters?.parameters.firstOrNull
          case final FormalParameter first) {
        final DartType? held = first.declaredFragment?.element.type;
        if (held is InterfaceType && held.isDartCoreMap) {
          _held(first, realTarget?.staticType, held);
        }
      }
    }
    super.visitFunctionExpression(node);
  }

  // A key read of what was sent by its index or a member that takes a key is the compiler's to
  // hold: `SentParams` takes a `CommandKey` there and no other string.

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (_expectsSent(node) case final Expression expected) {
      _expected(expected);
    }
    super.visitMethodInvocation(node);
  }

  /// What [node] expects, where it is a test's `expect` of what a command was sent: a `SentParams`,
  /// or a list of them.
  static Expression? _expectsSent(MethodInvocation node) {
    final String? library = node.methodName.element?.library?.uri.toString();
    if (node.methodName.name != 'expect' ||
        library == null ||
        !(library.startsWith('package:matcher/') ||
            library.startsWith('package:flutter_test/'))) {
      return null;
    }
    final List<Argument> arguments = node.argumentList.arguments;
    if (arguments.length < 2) return null;
    return isSentOrMany(arguments[0].argumentExpression.staticType)
        ? arguments[1].argumentExpression
        : null;
  }

  /// The maps [expected] holds a test's sent parameters to, and the keys it names of them: a map,
  /// one in a list, or one a matcher compares with, but none inside another map or under a key
  /// `containsPair` names, which is a value sent; and the key `containsPair` and `contains` name.
  /// A map answered by a name, as one held in a final variable, is read through as every map is.
  void _expected(Expression expected) {
    const String how = 'a key written in what a test expects sent:';
    switch (expected) {
      case ListLiteral(:final NodeList<CollectionElement> elements):
        for (final CollectionElement element in elements) {
          if (element is Expression) _expected(element);
        }
      case MethodInvocation(
        :final SimpleIdentifier methodName,
        :final ArgumentList argumentList,
      ):
        final Element? named = methodName.element;
        if (named != null && _answered.containsKey(_answererKey(named))) {
          _given(expected, how);
        } else if (const <String>{
          'containsPair',
          'contains',
        }.contains(methodName.name)) {
          if (argumentList.arguments.firstOrNull?.argumentExpression
              case final Expression key) {
            if (handWrittenText(key) case final String text
                when _keys.contains(text)) {
              _report(key, '$how ${key.toSource()}');
            }
            // What a list of them contains is a map of its own.
            if (methodName.name == 'contains') _expected(key);
          }
        } else {
          for (final Argument argument in argumentList.arguments) {
            _expected(argument.argumentExpression);
          }
        }
      default:
        _given(expected, how);
    }
  }

  @override
  void visitArgumentList(ArgumentList node) {
    for (final Argument argument in node.arguments) {
      final FormalParameterElement? parameter = switch (argument) {
        final NamedArgument named => named.correspondingParameter,
        _ => argument.correspondingParameter,
      };
      if (parameter == null) continue;
      if (!takesKeys(parameter)) {
        // A parameter that takes a command's keys sends them on, and reads none.
        _held(argument, argument.argumentExpression.staticType, parameter.type);
      } else {
        final String? command = _commandOf(node, parameter);
        _given(
          argument.argumentExpression,
          'a key${command == null ? '' : ' of $command'} written for '
          '${parameter.name}:',
          command: command,
        );
      }
    }
    super.visitArgumentList(node);
  }

  @override
  void visitMapPattern(MapPattern node) {
    if (isSentParams(node.matchedValueType)) {
      for (final MapPatternElement element in node.elements) {
        if (element is MapPatternEntry) {
          _read(element.key, 'a key matched of what was sent:');
        }
      }
    }
    super.visitMapPattern(node);
  }

  @override
  void visitSetOrMapLiteral(SetOrMapLiteral node) {
    if (node.isMap) {
      if (_enveloped(node) case (
        final Expression named,
        final SetOrMapLiteral params,
      )) {
        final String? command = constantText(named);
        _written(
          params,
          'a key${command == null ? '' : ' of $command'} written in its '
          'envelope:',
          command: command,
        );
      }
    }
    super.visitSetOrMapLiteral(node);
  }

  /// The command [map] names and the map of its parameters, where [map] is written as the envelope
  /// a command is sent in (`commandEnvelope`), as a test writes what it expects to be sent.
  static (Expression, SetOrMapLiteral)? _enveloped(SetOrMapLiteral map) {
    Expression? named;
    SetOrMapLiteral? params;
    for (final CollectionElement element in map.elements) {
      if (element case MapLiteralEntry(:final Expression key, :final value)) {
        // An envelope's key is one whether it is written out or named by its constant.
        switch (constantText(key)) {
          case ExecMethodKeys.command:
            named = value;
          case ExecMethodKeys.params
              when value is SetOrMapLiteral && value.isMap:
            params = value;
        }
      }
    }
    return named == null || params == null ? null : (named, params);
  }

  /// The id of the command whose parameters [parameter], of the call [arguments] belong to, takes:
  /// the one a generated call or step runs, or the one a step made by hand or an `exec` names first
  /// where that is a constant; `null` where it is not known.
  String? _commandOf(ArgumentList arguments, FormalParameterElement parameter) {
    final Element? owner = parameter.enclosingElement;
    if (owner is MethodElement &&
        (owner.library.uri.toString()).startsWith(
          'package:effects_dart/src/generated/',
        )) {
      return _ids[(owner.enclosingElement?.name ?? '', owner.name ?? '')];
    }
    if (owner is! ExecutableElement) return null;
    if (owner.enclosingElement?.name == sentParamsType) return null;
    final Argument? first = arguments.arguments.firstOrNull;
    return first == null || first is NamedArgument
        ? null
        : constantText(first.argumentExpression);
  }
}
