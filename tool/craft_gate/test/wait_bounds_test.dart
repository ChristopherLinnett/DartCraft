// The waits of both examples' integration tests are bounded by one rule, held here.
//
// A test of either example's `integration_test` folder runs where the integration binding gives
// tests no limit of their own, so a test that waits for good would wait past its run. Each folder
// keeps its waits in one `waits.dart` beside the tests, and a test's own limit is longer than
// those waits, so what ends a waiting test is always a wait, saying the words of what it waited
// for. This holds three things: every test of those folders passes a limit of its own to the
// framework, finite and not none; no code of those folders times a future by itself outside the
// one waits file, so no timeout hides a wait that names nothing; and the two folders' waits files
// stay one definition — same members, same shapes, same numbers — naming a wait shorter than a
// test's limit; and each package's `dart_test.yaml` names, as the whole suite's limit, the same
// span its waits file names for one test, so one number cannot move without the other being seen.
// The plants prove the rule bites; every file goes back byte for byte.
//
// The rule reads every file through the analyzer, which is the only tool that can tell a call of
// the framework's own `test` and `testWidgets` from a function someone named the same, and say
// whether a limit is a finite span rather than `Timeout.none` wearing a number's clothes.

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'test_tree.dart';

void main() {
  final repo = coreRepository();

  test('every test of both examples\' integration folders passes its own limit '
      'to the framework, finite, and no future times out outside the waits '
      'file that names what it waited for', () async {
    expect(await waitProblems(repo), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('the two waits files of the examples are one definition: the same '
      'members, written the same, naming the same spans, a wait shorter than a '
      'test\'s own limit, and a suite limit that says the same span', () async {
    expect(await waitsProblems(repo), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
    'a plant that drops a test of its own limit, that times a future outside '
    'the waits file, that moves one waits file off its twin, or that makes a '
    'wait as long as a test is allowed, is named — and every file goes back '
    'byte for byte',
    () async {
      Future<void> plant(
        String file,
        String from,
        String to,
        Future<List<String>> Function() rule,
      ) async {
        final path = File(p.join(repo.path, file));
        final original = path.readAsStringSync();
        expect(original, contains(from), reason: 'plant site in $file');
        try {
          path.writeAsStringSync(original.replaceFirst(from, to));
          expect(
            await rule(),
            isNotEmpty,
            reason: 'the rule let a plant in $file pass',
          );
        } finally {
          path.writeAsStringSync(original);
          expect(
            File(p.join(repo.path, file)).readAsStringSync(),
            original,
            reason: '$file did not go back',
          );
        }
      }

      await plant(
        'packages/dart_craft/example/integration_test/preview_test.dart',
        'timeout: testLimit',
        'timeout: Timeout.none',
        () => waitProblems(repo),
      );
      await plant(
        'packages/effects_dart/example/integration_test/engine_test.dart',
        "import 'dart:io';",
        "import 'dart:io';\n\n// ignore: unused_element\nFuture<void> _plant() => "
            'Future<void>.value().timeout(const Duration(seconds: 1));',
        () => waitProblems(repo),
      );
      await plant(
        'packages/effects_dart/example/integration_test/waits.dart',
        'const Duration patience = Duration(seconds: 30);',
        'const Duration patience = Duration(seconds: 31);',
        () => waitsProblems(repo),
      );
      await plant(
        'packages/dart_craft/example/integration_test/waits.dart',
        'const Timeout testLimit = Timeout(Duration(minutes: 3));',
        'const Timeout testLimit = Timeout(Duration(seconds: 10));',
        () => waitsProblems(repo),
      );
      await plant(
        'packages/effects_dart/example/dart_test.yaml',
        'timeout: 3m',
        'timeout: 45s',
        () => waitsProblems(repo),
      );
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

/// The folders the rule holds: each example's integration tests.
const _folders = [
  'packages/dart_craft/example/integration_test',
  'packages/effects_dart/example/integration_test',
];

/// What breaks the rule that a waiting test is ended by a wait, not by no
/// limit at all: one line per fault. A test of those folders that passes the
/// framework no limit, or one whose limit is none or a span that cannot be
/// read; and a future timed outside the folder's `waits.dart`, where no words
/// name what it waited for.
Future<List<String>> waitProblems(Directory repo) =>
    _readEach(repo, (unit, file, lineOf) {
      final found = <String>[];
      unit.accept(
        _Tests(file.endsWith('waits.dart'), (node, what) {
          found.add('$file:${lineOf(node.offset)}: $what');
        }),
      );
      return found;
    });

/// What breaks the one-definition rule the two `waits.dart` files stand
/// under, one line per fault: a folder without one, a member one holds and
/// the other not, a shape written differently, a number moved, or a wait not
/// shorter than the limit a test holds itself to.
Future<List<String>> waitsProblems(Directory repo) async {
  final folder = repo.resolveSymbolicLinksSync();
  final contexts = AnalysisContextCollection(includedPaths: [folder]);
  final found = <String>[];
  try {
    final held = <(String, _Waits)>[];
    for (final rel in _folders) {
      final path = p.join(folder, rel, 'waits.dart');
      if (!File(path).existsSync()) {
        found.add('$rel: no waits.dart to hold the waits in');
        continue;
      }
      final session = contexts.contextFor(path).currentSession;
      final read = await session.getResolvedUnit(path);
      if (read is! ResolvedUnitResult) {
        found.add('$rel: the analyzer cannot read its waits.dart');
        continue;
      }
      held.add((rel, _Waits(read.libraryElement)));
    }
    if (held.length < 2) return found;
    final (oneFile, one) = held[0];
    final (twoFile, two) = held[1];
    for (final name in {...one.members.keys, ...two.members.keys}) {
      final a = one.members[name];
      final b = two.members[name];
      if (a == null || b == null) {
        final missing = a == null ? oneFile : twoFile;
        final heldIt = a == null ? twoFile : oneFile;
        found.add('$missing: no $name, which $heldIt names');
        continue;
      }
      if (a is VariableElement && b is VariableElement) {
        if (a.isConst != b.isConst) {
          found.add('$name: const in $oneFile, not in $twoFile');
        }
        if ('${a.type}' != '${b.type}') {
          found.add('$name: ${a.type} in $oneFile, ${b.type} in $twoFile');
        }
        final left = _spanValue(a.computeConstantValue());
        final right = _spanValue(b.computeConstantValue());
        if (left != right) {
          found.add(
            '$name: ${_spanWords(left)} in $oneFile, ${_spanWords(right)} '
            'in $twoFile',
          );
        }
        continue;
      }
      if (a is ExecutableElement && b is ExecutableElement) {
        if ('${a.returnType}' != '${b.returnType}') {
          found.add(
            '$name: answers ${a.returnType} in $oneFile, ${b.returnType} '
            'in $twoFile',
          );
        }
        final here = [for (final q in a.formalParameters) _shape(q)];
        final there = [for (final q in b.formalParameters) _shape(q)];
        if (here.join(' | ') != there.join(' | ')) {
          found.add(
            '$name: takes (${here.join(', ')}) in $oneFile, '
            '(${there.join(', ')}) in $twoFile',
          );
        }
      }
    }
    for (final (rel, waits) in held) {
      final patience = waits.spanOf('patience');
      final limit = waits.spanOf('testLimit');
      if (patience == null || limit == null) {
        found.add(
          '$rel: its waits file must name patience and testLimit as finite '
          'spans this rule can read',
        );
      } else if (patience >= limit) {
        found.add(
          '$rel: its waits file lets a wait reach the limit a test holds '
          'itself to, so the limit, not the wait, would end the test',
        );
      }
      final suite = p.join(folder, p.dirname(rel), 'dart_test.yaml');
      if (!File(suite).existsSync()) {
        found.add(
          '${p.dirname(rel)}: no dart_test.yaml to name the suite\'s own '
          'limit, which must be the waits file\'s testLimit',
        );
        continue;
      }
      final doc = loadYaml(File(suite).readAsStringSync());
      final named = doc is Map ? doc['timeout'] : null;
      final span = named is String ? _yamlSpan(named) : null;
      if (span == null || span != limit) {
        found.add(
          '${p.dirname(rel)}: its dart_test.yaml names '
          '${named == null ? 'no timeout' : '"$named"'} as the suite\'s '
          'limit, and the waits file names ${_spanWords(limit)} as a test\'s '
          'own',
        );
      }
    }
  } finally {
    await contexts.dispose();
  }
  return found;
}

/// One waits file's members by name: what its constants and functions are,
/// from the analyzer, so values and shapes can be weighed and not guessed.
class _Waits {
  _Waits(LibraryElement library) {
    for (final variable in library.topLevelVariables) {
      members['${variable.name}'] = variable;
    }
    for (final function in library.topLevelFunctions) {
      members['${function.name}'] = function;
    }
  }

  final Map<String, Element> members = {};

  int? spanOf(String name) {
    final member = members[name];
    return member is VariableElement
        ? _spanValue(member.computeConstantValue())
        : null;
  }
}

String _spanWords(int? micros) =>
    micros == null ? 'no finite span' : '$micros microseconds';

/// The span a `dart_test.yaml` timeout names: spans of hours, minutes,
/// seconds and milliseconds written one after another, as the test runner
/// reads them. Null for anything else, including none and infinite.
int? _yamlSpan(String text) {
  var micros = 0;
  var rest = text.trim();
  if (rest.isEmpty) return null;
  const units = {'h': 3600000000, 'm': 60000000, 's': 1000000, 'ms': 1000};
  while (rest.isNotEmpty) {
    var hit = false;
    for (final unit in units.keys) {
      final match = RegExp('^(\\d+)$unit').matchAsPrefix(rest);
      if (match != null) {
        micros += int.parse(match.group(1)!) * units[unit]!;
        rest = rest.substring(match.end);
        hit = true;
        break;
      }
    }
    if (!hit) return null;
  }
  return micros;
}

/// How one parameter reads: its type, its place, and, when it has one, the
/// default it stands at — a span in its own words when it is one.
String _shape(FormalParameterElement parameter) {
  final given = parameter.hasDefaultValue
      ? ' = ${_spanValue(parameter.computeConstantValue()) ?? parameter.defaultValueCode}'
      : '';
  return '${parameter.type}'
      '${parameter.isRequiredNamed ? ' (required)' : ''}'
      '${parameter.isNamed ? ' (named)' : ''}'
      '${parameter.isOptional && !parameter.isRequiredNamed ? ' (optional)' : ''}'
      '$given';
}

/// The span [value] names, in microseconds: a `Timeout` over a `Duration`,
/// or a `Duration` spelled with its own word for the unit. Null when the
/// value is none, infinite, or not a span the rule can read.
int? _spanValue(DartObject? value) {
  if (value == null || value.isNull) return null;
  final invocation = value.constructorInvocation;
  if (invocation == null) return null;
  final typeName = '${value.type}';
  if (typeName == 'Timeout') {
    if (invocation.positionalArguments.isEmpty) return null;
    return _spanValue(invocation.positionalArguments.first);
  }
  if (typeName == 'Duration') {
    var micros = 0;
    var known = false;
    invocation.namedArguments.forEach((unit, amount) {
      final factor = _durationUnits[unit];
      final count = amount.toIntValue();
      if (factor != null && count != null) {
        micros += factor * count;
        known = true;
      }
    });
    return known ? micros : null;
  }
  return null;
}

const _durationUnits = <String, int>{
  'microseconds': 1,
  'milliseconds': 1000,
  'seconds': 1000000,
  'minutes': 60000000,
  'hours': 3600000000,
};

/// The span the expression [expression] names, in microseconds, or null when
/// it names none the rule can read: `Timeout.none`, a bare `null`, and a
/// limit the rule cannot follow to a number all give null.
int? _span(Expression expression) {
  switch (expression) {
    case SimpleIdentifier(element: final element):
      return switch (element) {
        final VariableElement variable => _spanValue(
          variable.computeConstantValue(),
        ),
        // A name of a constant is the constant's getter, which knows its
        // variable.
        PropertyAccessorElement(:final variable) => _spanValue(
          variable.computeConstantValue(),
        ),
        _ => null,
      };
    case InstanceCreationExpression(:final bool isConst) when isConst:
      final arguments = expression.argumentList.arguments;
      switch (expression.constructorName.toSource()) {
        case 'Timeout':
          final positional = arguments.whereType<Expression>().toList();
          if (positional.isEmpty) return null;
          return _span(positional.first);
        case 'Duration':
          var micros = 0;
          for (final argument in arguments.whereType<NamedArgument>()) {
            final factor = _durationUnits[argument.name.lexeme];
            final count = switch (argument.argumentExpression) {
              final IntegerLiteral literal => literal.value,
              SimpleIdentifier(element: final element) => switch (element) {
                final VariableElement variable => _spanValue(
                  variable.computeConstantValue(),
                ),
                PropertyAccessorElement(:final variable) => _spanValue(
                  variable.computeConstantValue(),
                ),
                _ => null,
              },
              _ => null,
            };
            if (factor == null || count == null) return null;
            micros += factor * count;
          }
          return micros;
      }
      return null;
  }
  return null;
}

/// Walks one file: [onProblem] hears, with the node, what stands against the
/// rule. The folder's own waits file is exempt from the timeout rule, since
/// timing a future there is what the waits are, each with its words beside it.
class _Tests extends RecursiveAstVisitor<void> {
  _Tests(this._isWaits, this._onProblem);

  final bool _isWaits;
  final void Function(AstNode node, String what) _onProblem;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);
    final library = node.methodName.element?.library?.uri.toString() ?? '';
    final framework =
        library.startsWith('package:flutter_test/') ||
        library.startsWith('package:test_api/');
    switch (node.methodName.name) {
      case 'test' || 'testWidgets' when framework:
        final limits = node.argumentList.arguments
            .whereType<NamedArgument>()
            .where((a) => a.name.lexeme == 'timeout')
            .toList();
        if (limits.isEmpty) {
          _onProblem(
            node,
            'a test the framework would run with no limit of its own: pass '
            'the waits file\'s own limit',
          );
        } else if (_span(limits.single.argumentExpression) == null) {
          _onProblem(
            node,
            'a limit of none, no span, or a span this rule cannot read: the '
            'test would outrun its waits or wait for good',
          );
        }
      case 'timeout' when !_isWaits && node.target != null:
        _onProblem(
          node,
          'a future timed here, where no words name what it waited for: '
          'wait through the waits file, which does',
        );
    }
  }
}

/// Resolves every Dart file of the rule's folders and runs [hold] on each,
/// with the file's path from the repository and a finder of a line from a
/// place in the file.
Future<List<String>> _readEach(
  Directory repo,
  List<String> Function(
    CompilationUnit unit,
    String file,
    int Function(int offset) lineOf,
  )
  hold,
) async {
  final folder = repo.resolveSymbolicLinksSync();
  final contexts = AnalysisContextCollection(includedPaths: [folder]);
  final found = <String>[];
  try {
    for (final rel in _folders) {
      final files =
          Directory(p.join(folder, rel))
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))
              .map((f) => f.path)
              .toList()
            ..sort();
      for (final path in files) {
        final session = contexts.contextFor(path).currentSession;
        final read = await session.getResolvedUnit(path);
        if (read is! ResolvedUnitResult) {
          found.add('$rel: the analyzer cannot read $path');
          continue;
        }
        found.addAll(
          hold(
            read.unit,
            p.relative(path, from: folder),
            (offset) => read.lineInfo.getLocation(offset).lineNumber,
          ),
        );
      }
    }
  } finally {
    await contexts.dispose();
  }
  return found;
}
