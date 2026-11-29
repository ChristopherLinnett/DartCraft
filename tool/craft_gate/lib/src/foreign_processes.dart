/// The process rule, as the analyzer reads code: code touches only a process
/// it started itself, through the handle `Process.start` gave it.
///
/// Reaching any other process is intrusive. A signal sent by a number hits
/// whatever holds that number by then, and a listing of the machine's
/// processes reads what is not the code's. So the rule refuses what reaches
/// one, wherever it is written: `Process.killPid`; the start of a program that
/// lists processes or signals one by a number, or groups them, named itself or
/// in what a shell, or a program that runs another, is given; and the C
/// library's own calls for it.
///
/// The gate resolves each file itself, through the analyzer's own library. An
/// analyzer plugin would hold the rule only where a package's analysis options
/// turn it on and no comment turns it off, and the analyzer, which fetches a
/// plugin's packages from pub.dev each time it starts one, says nothing when
/// it cannot: it finds no fault, and the rule is off.
///
/// What no reading of the code can show it does not refuse: a program whose
/// name is made while the code runs, a script in a file or handed to a shell's
/// input, and a function called through one that takes it.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;

import 'gate.dart';
import 'packages.dart';
import 'shell.dart';

/// The programs that list the machine's processes, signal one by a number or
/// group them, by the name their executable has.
const foreignProcessPrograms = {
  'ps',
  'pgrep',
  'pidof',
  'lsof',
  'fuser',
  'kill',
  'pkill',
  'killall',
  'killpg',
  'setsid',
  'tasklist',
  'taskkill',
};

/// The programs that run what their arguments name, by the name their
/// executable has: the shells, and what starts another program. One of
/// [foreignProcessPrograms] named in what they are given is run all the same.
const runningPrograms = {
  'sh',
  'bash',
  'zsh',
  'dash',
  'ksh',
  'fish',
  'csh',
  'tcsh',
  'cmd',
  'powershell',
  'pwsh',
  'env',
  'xargs',
  'sudo',
  'doas',
  'nohup',
  'nice',
  'timeout',
  'time',
};

/// The functions of the C library, and of Windows, that signal a process by a
/// number or group processes.
const foreignProcessFunctions = {
  'kill',
  'killpg',
  'setsid',
  'setpgid',
  'setpgrp',
  'TerminateProcess',
};

/// What hands a shell its command line: `-c`, alone or after other letters,
/// `-Command` of PowerShell, and `/c` and `/k` of Windows' own.
final _commandLineOption = RegExp(
  r'^(-[a-z]*c|-command|/[ck])$',
  caseSensitive: false,
);

/// What ends a word of a command line: whitespace, the operators that chain or
/// group commands, and the quotes, the backticks and the `$(` that open a
/// command of their own.
final _wordEnds = RegExp(r'''[\s;|&()`'"$<>{}]+''');

/// Runs `dart run craft_gate:foreign_processes`: holds every Dart file of the
/// tree at [root] to the rule, and answers the exit code, 0 when none breaks
/// it, 1 when one does or cannot be read, each said in a line that names the
/// file, the line and what it reaches, and [usageError] for a command line
/// that names anything.
Future<int> runForeignProcesses({
  required List<String> arguments,
  required Directory root,
  required Shell shell,
  required void Function(String line) say,
}) async {
  if (arguments.isNotEmpty) {
    say('usage: dart run craft_gate:foreign_processes');
    return usageError;
  }
  final files = filesOfKind(root, await filesOf(root, shell), '.dart');
  final found = await foreignProcesses(root, files);
  found.forEach(say);
  return found.isEmpty ? 0 : 1;
}

/// What in [files], each a path from [root], reaches a process the code did
/// not start, in their order, a line for each: the file, the line and the
/// column, and what it is.
///
/// Every file is read, whatever the analysis options of its package say: no
/// option turns the rule off, excludes a folder from it or takes a comment's
/// word. A file the analyzer cannot read is said too, since what it reaches is
/// not known.
Future<List<String>> foreignProcesses(
  Directory root,
  List<String> files,
) async {
  final folder = root.resolveSymbolicLinksSync();
  final paths = [for (final file in files) p.normalize(p.join(folder, file))];
  final contexts = AnalysisContextCollection(includedPaths: [folder, ...paths]);
  final found = <String>[];
  for (final (at, file) in files.indexed) {
    final path = paths[at];
    final session = contexts.contextFor(path).currentSession;
    final read = await session.getResolvedUnit(path);
    if (read is! ResolvedUnitResult || !read.exists) {
      found.add(
        '$file: the analyzer cannot read it, so whether it reaches a process '
        'the code did not start is not known',
      );
      continue;
    }
    read.unit.accept(
      _Reader((node, what) {
        final place = read.lineInfo.getLocation(node.offset);
        found.add(
          '$file:${place.lineNumber}:${place.columnNumber}: this reaches a '
          'process the code did not start, $what: code signals or waits on a '
          'process only through the handle its own Process.start gave it, and '
          'lists none',
        );
      }),
    );
  }
  await contexts.dispose();
  return found;
}

/// The name of the program that [executable] names: the last part of its path,
/// as a system that takes a name in either case and with or without `.exe`
/// reads it.
String _programNamed(String executable) {
  final name = executable.trim().split(RegExp(r'[/\\]')).last.toLowerCase();
  return name.endsWith('.exe') ? name.substring(0, name.length - 4) : name;
}

/// Finds each form the rule refuses.
final class _Reader extends RecursiveAstVisitor<void> {
  _Reader(this._found);

  final void Function(AstNode node, String what) _found;

  /// What each variable of the file is first given, by its element: what a
  /// name stands for where it is no constant.
  final Map<Element, Expression> _given = {};

  @override
  void visitCompilationUnit(CompilationUnit node) {
    node.accept(_Givens(_given));
    super.visitCompilationUnit(node);
  }

  /// A comment names things and calls none.
  @override
  void visitComment(Comment node) {}

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.element
        case ExecutableElement(
          name: 'killPid',
          isStatic: true,
          enclosingElement: InterfaceElement(name: 'Process', :final library),
        )
        when library.uri.toString() == 'dart:io') {
      _found(node, 'Process.killPid');
    }
  }

  @override
  void visitAnnotation(Annotation node) {
    super.visitAnnotation(node);
    final native = node.elementAnnotation?.computeConstantValue();
    if (native?.type?.element
        case InterfaceElement(name: 'Native', :final library)
        when library.uri.toString() == 'dart:ffi') {
      final symbol =
          native?.getField('symbol')?.toStringValue() ??
          switch (node.parent) {
            FunctionDeclaration(:final name) => name.lexeme,
            MethodDeclaration(:final name) => name.lexeme,
            _ => null,
          };
      if (foreignProcessFunctions.contains(symbol)) {
        _found(node, 'the native function $symbol');
      }
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);
    final method = node.methodName.element;
    if (method?.library?.uri.toString() == 'dart:ffi' &&
        const {'lookup', 'lookupFunction'}.contains(method?.name)) {
      for (final argument in node.argumentList.arguments) {
        for (final text in _textsIn(argument)) {
          if (foreignProcessFunctions.contains(text)) {
            _found(argument, 'the native function $text');
          }
        }
      }
    }
  }

  /// A program started, by `dart:io` or by anything that takes one as it does:
  /// what is given for the parameter `executable`, the name `Process.start`,
  /// `Process.run` and `Process.runSync` have for it, whatever calls them or
  /// hands it on to them, as the gate's own shell does.
  @override
  void visitArgumentList(ArgumentList node) {
    super.visitArgumentList(node);
    // What a constructor is given is kept, as an exception keeps the program
    // that would not start.
    if (node.parent is! InvocationExpression) return;
    final program = node.arguments
        .where(
          (argument) => argument.correspondingParameter?.name == 'executable',
        )
        .firstOrNull;
    if (program == null) return;
    final texts = _textsIn(program);
    // Where a name that is not known ends the text, the text names no program.
    final names = {
      for (final text in texts)
        if (_programNamed(text) case final name when name.isNotEmpty) name,
    };
    for (final name in names) {
      if (foreignProcessPrograms.contains(name)) {
        _found(program, 'a start of $name');
        return;
      }
    }
    final given = [
      for (final argument in node.arguments)
        if (argument.correspondingParameter?.name == 'arguments')
          ..._textsIn(argument),
    ];
    // A shell the program is run in splits the program's own words too.
    final inShell = node.arguments.any(
      (argument) =>
          argument is NamedArgument &&
          argument.name.lexeme == 'runInShell' &&
          switch (argument.argumentExpression) {
            BooleanLiteral(:final value) => value,
            _ => true,
          },
    );
    // A program whose name is not known here runs a command line where it is
    // handed one as a shell is.
    final handedCommandLine =
        names.isEmpty && given.any(_commandLineOption.hasMatch);
    if (!inShell &&
        !handedCommandLine &&
        !names.any(runningPrograms.contains)) {
      return;
    }
    for (final text in [if (inShell) ...texts, ...given]) {
      for (final word in text.split(_wordEnds)) {
        if (foreignProcessPrograms.contains(_programNamed(word))) {
          _found(program, 'a command line that names ${_programNamed(word)}');
          return;
        }
      }
    }
  }

  List<String> _textsIn(AstNode node) {
    final texts = _Texts(_given);
    node.accept(texts);
    return texts.found;
  }
}

/// Reads what each variable of a file is first given.
final class _Givens extends RecursiveAstVisitor<void> {
  _Givens(this._given);

  final Map<Element, Expression> _given;

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    super.visitVariableDeclaration(node);
    if ((node.declaredFragment?.element, node.initializer) case (
      final element?,
      final initializer?,
    )) {
      _given[element] = initializer;
    }
  }
}

/// Collects every piece of text an expression can come to: its literals, the
/// literal parts of what it puts together, either side of a choice, and what a
/// name in it stands for, a constant's value or what its file first gives it.
final class _Texts extends RecursiveAstVisitor<void> {
  _Texts(this._given);

  final Map<Element, Expression> _given;
  final List<String> found = [];
  final Set<Element> _followed = {};

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) =>
      found.add(node.value);

  @override
  void visitInterpolationString(InterpolationString node) =>
      found.add(node.value);

  @override
  void visitAdjacentStrings(AdjacentStrings node) {
    final whole = node.stringValue;
    if (whole == null) return super.visitAdjacentStrings(node);
    found.add(whole);
  }

  /// The name a map is asked by is no text it answers.
  @override
  void visitIndexExpression(IndexExpression node) => node.target?.accept(this);

  @override
  void visitMapLiteralEntry(MapLiteralEntry node) => node.value.accept(this);

  /// What a choice is made by is no text of what is chosen.
  @override
  void visitConditionalExpression(ConditionalExpression node) {
    node.thenExpression.accept(this);
    node.elseExpression.accept(this);
  }

  @override
  void visitSwitchExpression(SwitchExpression node) {
    for (final each in node.cases) {
      each.expression.accept(this);
    }
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final element = switch (node.element) {
      PropertyAccessorElement(:final variable) => variable,
      final element => element,
    };
    if (element is! VariableElement || !_followed.add(element)) return;
    final value = element.computeConstantValue();
    if (value != null && value.hasKnownValue) return _read(value);
    _given[element]?.accept(this);
  }

  void _read(DartObject value) {
    final text = value.toStringValue();
    if (text != null) found.add(text);
    for (final inside in [
      ...?value.toListValue(),
      ...?value.toSetValue(),
      ...?value.toMapValue()?.values.nonNulls,
    ]) {
      _read(inside);
    }
  }
}
