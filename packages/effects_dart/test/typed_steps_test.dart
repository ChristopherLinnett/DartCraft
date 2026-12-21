// The controllers, and the example app an app is shown the package by, make no step of the
// engine's batch by hand: each step is the facade's typed step of its command, which carries the
// keys the command's call would, so no file of theirs spells a step's command or its keys.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:effects_dart/effects_dart.dart' show RunStep;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/no_widget.dart' show sourcesOf;
import 'support/workbench.dart';

/// The folders that make no step by hand, from the package's root, each with the sources of it
/// that send the engine's batch, which the search must have read to have found nothing where there
/// is something.
const Map<String, List<String>> typedStepFolders = <String, List<String>>{
  controllersFolder: <String>[
    '$controllersFolder/timeline_controller.dart',
    '$controllersFolder/inspector_controller.dart',
  ],
  'example/lib': <String>['example/lib/editor/text/text_calls.dart'],
};

/// The lines of [source] that make a step by hand: the step's constructor called, in any form, or
/// torn off. A step's type named, as a list of steps is, makes none.
List<int> handMadeSteps(String source) {
  final CompilationUnit unit = parseString(content: source).unit;
  final _HandMadeSteps found = _HandMadeSteps(unit);
  unit.accept(found);
  return found.lines;
}

final class _HandMadeSteps extends RecursiveAstVisitor<void> {
  _HandMadeSteps(this._unit);

  final CompilationUnit _unit;

  final List<int> lines = <int>[];

  static final String _step = '$RunStep';

  void _found(AstNode node) =>
      lines.add(_unit.lineInfo.getLocation(node.offset).lineNumber);

  // `const RunStep(…)` and `new RunStep(…)`.
  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (node.constructorName.type.name.lexeme == _step) _found(node);
    super.visitInstanceCreationExpression(node);
  }

  // `RunStep(…)`, and `a.RunStep(…)` reached through a prefixed import, neither
  // of which a source not resolved can tell from a call of a function. No other
  // member these folders' sources can reach takes the step's name, so every
  // call of it makes a step.
  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == _step) _found(node);
    super.visitMethodInvocation(node);
  }

  // `RunStep.new` and `a.RunStep.new`, which a source not resolved reads as
  // names and a member of them, and the `a.RunStep` of the second among them:
  // a prefixed import reaches the step, torn off or called, through that name.
  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    if (node.prefix.name == _step || node.identifier.name == _step) {
      _found(node);
    }
    super.visitPrefixedIdentifier(node);
  }
}

void main() {
  for (final MapEntry<String, List<String>> folder
      in typedStepFolders.entries) {
    test('no file under ${folder.key}/ makes a step of a batch by hand: each '
        'is the typed step of its command', () {
      final List<String> sources = sourcesOf(folder.key);
      expect(sources, containsAll(folder.value));
      expect(<String, List<int>>{
        for (final String source in sources)
          if (handMadeSteps(
                File(p.join(repositoryRoot.path, source)).readAsStringSync(),
              )
              case final List<int> lines when lines.isNotEmpty)
            source: lines,
      }, isEmpty);
    });
  }

  test('the check finds a step made by hand in every form, and a step\'s type '
      'or a typed step is none', () {
    const String source = r'''
final a = RunStep('a.command', params: <String, Object?>{'k': 1});
const b = RunStep('a.command');
final c = new RunStep('a.command');
final d = RunStep.new;
final List<RunStep> e = <RunStep>[LayerCommands.newTextStep(text: 'x')];
RunStep f(RunStep g) => g;
final h = <RunStep>[const RunStep('b.command')];
final i = ed.RunStep('c.command');
final j = ed.RunStep.new;
const k = ed.RunStep('d.command');
final ed.RunStep m = ed.RunStep('e.command');
''';
    expect(handMadeSteps(source), <int>[1, 2, 3, 4, 7, 8, 9, 10, 11]);
  });
}
