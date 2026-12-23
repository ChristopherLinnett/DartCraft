// The keys of a reply each read of the state layer names in its code, as the analyzer resolves
// them: what the recordings must reach for every field a parser reads to be pinned, however rarely
// the branch that reads it runs.

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/session.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/generator/emit.dart' show repliesFile;
import 'workbench.dart';

/// The file of the generated views of the described replies, from the package's root.
final String repliesSource = p.join('lib', 'src', 'generated', repliesFile);

/// What one function of the parsers names, directly.
final class _Named {
  /// The keys it reads as text.
  final Set<String> keys = <String>{};

  /// The parameters it reads a key through.
  final Set<Element> keyParameters = <Element>{};

  /// The functions of the library it calls or hands on, and the getters it reads.
  final Set<Element> calls = <Element>{};

  /// The text it gives each parameter of a function it calls.
  final Map<Element, Set<String>> given = <Element, Set<String>>{};
}

/// Collects what the code it visits names into [named].
final class _Collector extends RecursiveAstVisitor<void> {
  _Collector(this.named);

  final _Named named;

  static bool _isReply(Expression? target) =>
      target?.staticType?.element?.name == 'ReplyValue';

  void _key(Expression key) {
    if (key is SimpleStringLiteral) {
      named.keys.add(key.value);
    } else if (key is SimpleIdentifier &&
        key.element is FormalParameterElement) {
      named.keyParameters.add(key.element!);
    }
  }

  @override
  void visitIndexExpression(IndexExpression node) {
    if (_isReply(node.realTarget)) {
      _key(node.index);
    }
    super.visitIndexExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'undescribed' ||
        node.methodName.name == 'optional' && _isReply(node.realTarget)) {
      _key(node.argumentList.arguments.single.argumentExpression);
    }
    if (node.methodName.element is TopLevelFunctionElement) {
      for (final Argument argument in node.argumentList.arguments) {
        final Expression value = argument.argumentExpression;
        final Element? parameter = argument.correspondingParameter;
        if (value is SimpleStringLiteral && parameter != null) {
          named.given.putIfAbsent(parameter, () => <String>{}).add(value.value);
        }
      }
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    // A getter of a generated view reads the field it is written with, as a function would.
    if (node.element case final ExecutableElement called
        when called is TopLevelFunctionElement || called is GetterElement) {
      named.calls.add(called);
    }
    super.visitSimpleIdentifier(node);
  }
}

/// The keys of a reply each class of `document_reads.dart` names through its `parse` and its
/// `answersAnotherLayer`, and through every function of `reply_parsers.dart` those reach, by the
/// name of the class.
Future<Map<String, Set<String>>> keysNamedByReads() async {
  final String state = p.join(
    repositoryRoot.absolute.path,
    'lib',
    'src',
    'state',
  );
  final String readsFile = p.join(state, 'document_reads.dart');
  final String parsersFile = p.join(state, 'reply_parsers.dart');
  final AnalysisSession session = AnalysisContextCollection(
    includedPaths: <String>[repositoryRoot.absolute.path],
    sdkPath: dartSdkPath,
  ).contextFor(readsFile).currentSession;

  Future<CompilationUnit> unitOf(String file) async {
    final SomeResolvedUnitResult result = await session.getResolvedUnit(file);
    expect(result, isA<ResolvedUnitResult>(), reason: file);
    return (result as ResolvedUnitResult).unit;
  }

  final Map<Element, _Named> functions = <Element, _Named>{};
  for (final FunctionDeclaration function in (await unitOf(
    parsersFile,
  )).declarations.whereType<FunctionDeclaration>()) {
    final _Named named = _Named();
    function.accept(_Collector(named));
    functions[function.declaredFragment!.element] = named;
  }
  for (final ExtensionTypeDeclaration view in (await unitOf(
    p.join(repositoryRoot.absolute.path, repliesSource),
  )).declarations.whereType<ExtensionTypeDeclaration>()) {
    for (final MethodDeclaration getter
        in view.body.members.whereType<MethodDeclaration>()) {
      final _Named named = _Named();
      getter.accept(_Collector(named));
      functions[getter.declaredFragment!.element] = named;
    }
  }

  // What a function reaches, itself among it, and every key that names.
  Set<String> keysFrom(_Named start) {
    final Set<_Named> reached = <_Named>{start};
    final List<_Named> waiting = <_Named>[start];
    while (waiting.isNotEmpty) {
      for (final Element call in waiting.removeLast().calls) {
        final _Named? next = functions[call];
        if (next != null && reached.add(next)) {
          waiting.add(next);
        }
      }
    }
    final Map<Element, Set<String>> given = <Element, Set<String>>{};
    for (final _Named named in reached) {
      named.given.forEach((Element parameter, Set<String> words) {
        given.putIfAbsent(parameter, () => <String>{}).addAll(words);
      });
    }
    return <String>{
      for (final _Named named in reached) ...<String>{
        ...named.keys,
        for (final Element parameter in named.keyParameters)
          ...?given[parameter],
      },
    };
  }

  final Map<String, Set<String>> keys = <String, Set<String>>{};
  for (final ClassDeclaration declaration in (await unitOf(
    readsFile,
  )).declarations.whereType<ClassDeclaration>()) {
    final _Named named = _Named();
    for (final ClassMember member in declaration.body.members) {
      if (member is MethodDeclaration &&
          (member.name.lexeme == 'parse' ||
              member.name.lexeme == 'answersAnotherLayer') &&
          member.body is! EmptyFunctionBody) {
        member.accept(_Collector(named));
      }
    }
    if (named.calls.isNotEmpty) {
      keys[declaration.namePart.typeName.lexeme] = keysFrom(named);
    }
  }
  return keys;
}
