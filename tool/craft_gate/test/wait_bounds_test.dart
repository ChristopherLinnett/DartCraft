// The waits of both examples' integration tests are bounded by one rule, held here, over the one
// package that holds them: `tool/integration_waits`.
//
// A test of either example's `integration_test` folder runs where the integration binding gives
// tests no limit of their own, so a test that waited for good would wait past its run. The package
// fixes that from both ends. Every test of those folders is declared with its `boundedTest` or
// `boundedTestWidgets`, which hand the test's own limit down to every wait of its body; no file
// of those folders times a future by itself, so nothing waits under a number with no words beside
// it; and no file awaits a call of either plugin package, or a method channel, bare — such a
// call goes to `answered(...)`, which ends the test with the name of what it was waiting for.
// The shared file keeps patience shorter than a test's limit, so a waiting test is ended by a
// wait, in its own words, before the test's limit can say anything duller; and each example's
// `dart_test.yaml` names, for the whole folder, the same span the package names for one test, so
// one number cannot move without the other being seen.
//
// What a static rule cannot see, it says here: an await of a variable or of a function held in a
// value, and a call made inside a helper that stands outside these folders, are not calls this
// rule can resolve at the test's own line. The runtime bound catches those all the same — the
// test's own limit is finite, and a wait the test cannot finish inside says so with the test's
// words — and the helpers themselves wait through the package.
//
// The rule reads every file through the analyzer, which is the only tool that can tell a call of
// the framework's own `test` and `testWidgets` from a function someone named the same, resolve a
// call of the packages behind the name a variable wears, and say whether a limit is a finite span
// rather than `Timeout.none` wearing a number's clothes. The plants prove the rule bites. They
// stand on a copy of the repository in a folder of its own — a test never edits the repository it
// stands in — where every planted file goes back byte for byte and the whole copy is removed at
// the end.

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/constant/value.dart' hide ConstructorInvocation;
import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'test_tree.dart';

void main() {
  final repo = coreRepository();

  test('every test of both examples\' integration folders is bounded: it is declared with the '
      'shared package\'s own words, it times no future itself, it awaits no package call bare, '
      'and no listenable is waited for without a name', () async {
    expect(await waitProblems(repo), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
    'the shared waits file keeps patience shorter than a test\'s own limit, and each '
    'example\'s dart_test.yaml names that same limit for the whole suite',
    () async {
      expect(await waitsProblems(repo), isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('a plant that declares a plain test, that bounds a test below the suite\'s own limit, '
      'that times a future in a test folder, that awaits a package call bare, that waits a '
      'nameless listenable, that makes patience as long as a test is allowed, or that moves a '
      'suite limit off testLimit, is named — on a copy, and the repository this test '
      'stands in is not touched', () async {
    final copy = _copyForPlants(repo);
    addTearDown(() => copy.deleteSync(recursive: true));

    Future<void> plant(
      String file,
      String from,
      String to,
      Future<List<String>> Function() rule,
    ) async {
      // The copy holds the file as the repository does; the planted bytes go into the copy
      // alone, and the rule reads the copy.
      final original = File(p.join(repo.path, file)).readAsStringSync();
      expect(original, contains(from), reason: 'plant site in $file');
      final path = File(p.join(copy.path, file));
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
          File(p.join(copy.path, file)).readAsStringSync(),
          original,
          reason: '$file did not go back in the copy',
        );
      }
    }

    // Patience as long as a test's own limit, so a limit rather than a wait would end a
    // waiting test; and a suite whose dart_test.yaml moves off the shared limit.
    await plant(
      _waitsFile,
      'Duration(seconds: 30)',
      'Duration(minutes: 4)',
      () => waitsProblems(copy),
    );
    await plant(
      'packages/dart_craft/example/dart_test.yaml',
      'timeout: 3m',
      'timeout: 45s',
      () => waitsProblems(copy),
    );
    await plant(
      'packages/effects_dart/example/dart_test.yaml',
      'timeout: 3m',
      'timeout: 45s',
      () => waitsProblems(copy),
    );

    // A test declared plain, a bounded limit shorter than the suite's, a limit of none, a
    // future timed in the folder, and a package call awaited bare — all on bridge_test,
    // where every shape these rules hold stands.
    await plant(
      'packages/dart_craft/example/integration_test/bridge_test.dart',
      '  boundedTest(',
      '  test(',
      () => waitProblems(copy),
    );
    await plant(
      'packages/dart_craft/example/integration_test/bridge_test.dart',
      'timeout: testLimit,',
      'timeout: const Timeout(Duration(minutes: 1)),',
      () => waitProblems(copy),
    );
    await plant(
      'packages/dart_craft/example/integration_test/bridge_test.dart',
      'timeout: testLimit,',
      'timeout: Timeout.none,',
      () => waitProblems(copy),
    );
    await plant(
      'packages/dart_craft/example/integration_test/bridge_test.dart',
      'await Future<void>.delayed(const Duration(milliseconds: 20));',
      'await Future<void>.delayed(const Duration(milliseconds: 20))'
          '.timeout(const Duration(seconds: 1));',
      () => waitProblems(copy),
    );
    await plant(
      'packages/dart_craft/example/integration_test/bridge_test.dart',
      "await answered(mine.request('echo', {'still': true}), 'the echo')",
      "await mine.request('echo', {'still': true})",
      () => waitProblems(copy),
    );

    // A listenable waited for with no name, on the export controller's status.
    await plant(
      'packages/effects_dart/example/integration_test/export_controller_test.dart',
      "exporter.status,\n        what: 'the export controller\\'s status, told next',",
      "exporter.status,",
      () => waitProblems(copy),
    );

    // A namespace call awaited bare: a call operator of a package namespace, not a plain method.
    await plant(
      'packages/effects_dart/example/integration_test/engine_test.dart',
      'await answered(\n        engine.edit.history(steps: 2.0),\n        \'the history read back two steps\',\n      );',
      'await engine.edit.history(steps: 2.0);',
      () => waitProblems(copy),
    );

    // PLANTS
  }, timeout: const Timeout(Duration(minutes: 10)));
}

/// A copy of the repository for the plants: every file its listing names, byte for byte, plus the
/// one package configuration pub wrote at the root — its paths reach the copy's own folders, so
/// the analyzer resolves the copy as it resolves the tree. What the configuration's packages
/// hold outside the repository (the Flutter SDK, the pub cache) is read where it stands.
Directory _copyForPlants(Directory repo) {
  final listed = Process.runSync('git', [
    'ls-files',
    '-co',
    '--exclude-standard',
  ], workingDirectory: repo.path);
  expect(
    listed.exitCode,
    0,
    reason: 'git could not list the tree: ${listed.stderr}',
  );
  final config = File(p.join(repo.path, '.dart_tool', 'package_config.json'));
  expect(
    config.existsSync(),
    isTrue,
    reason: 'resolve the workspace first (flutter pub get in its root)',
  );
  final copy = Directory.systemTemp.createTempSync('wait-bounds-');
  void copyFile(String rel) {
    final target = File(p.join(copy.path, rel));
    target.parent.createSync(recursive: true);
    File(p.join(repo.path, rel)).copySync(target.path);
  }

  for (final rel in (listed.stdout as String).split('\n')) {
    if (rel.isNotEmpty) copyFile(rel);
  }
  copyFile(p.join('.dart_tool', 'package_config.json'));
  return copy;
}

/// The folders the rule holds: each example's integration tests.
const _folders = [
  'packages/dart_craft/example/integration_test',
  'packages/effects_dart/example/integration_test',
];

/// Where the one waits file lives now, in the package both examples import.
const _waitsFile = 'tool/integration_waits/lib/waits.dart';

/// What breaks the rule that every wait of those folders is bounded and named, one line per
/// fault: a test declared plain rather than bounded; a bounded test whose own limit is none or
/// shorter than the suite's; a future timed in the folder, where no words name what it waited
/// for; a listenable waited for without a name; and a call of the packages or a channel awaited
/// bare.
Future<List<String>> waitProblems(Directory repo) async {
  final (limit, readProblems) = await _sharedTestLimit(repo);
  final found = <String>[...readProblems];
  found.addAll(
    await _readEach(repo, (unit, file, lineOf) {
      final found = <String>[];
      unit.accept(
        _Tests(limit, (node, what) {
          found.add('$file:${lineOf(node.offset)}: $what');
        }),
      );
      return found;
    }),
  );
  return found;
}

/// The span `testLimit` names in the shared package, in microseconds, with the faults that kept
/// it from being read. Every bounded test's own limit is weighed against it.
Future<(int?, List<String>)> _sharedTestLimit(Directory repo) async {
  final folder = repo.resolveSymbolicLinksSync();
  final path = p.join(folder, _waitsFile);
  final contexts = AnalysisContextCollection(includedPaths: [folder]);
  try {
    final session = contexts.contextFor(path).currentSession;
    final read = await session.getResolvedUnit(path);
    if (read is! ResolvedUnitResult) {
      return (null, ['$_waitsFile: the analyzer cannot read it']);
    }
    final waits = _Waits(read.libraryElement);
    final limit = waits.spanOf('testLimit');
    if (limit == null) {
      return (
        null,
        ['$_waitsFile: testLimit names no finite span this rule can read'],
      );
    }
    return (limit, const <String>[]);
  } finally {
    await contexts.dispose();
  }
}

/// What breaks the one-definition rule the shared waits file stands under, one line per fault:
/// patience as long as the limit a test holds itself to, and a folder whose `dart_test.yaml`
/// names the suite another span than the package names one test.
Future<List<String>> waitsProblems(Directory repo) async {
  final folder = repo.resolveSymbolicLinksSync();
  final path = p.join(folder, _waitsFile);
  final contexts = AnalysisContextCollection(includedPaths: [folder]);
  final found = <String>[];
  try {
    final session = contexts.contextFor(path).currentSession;
    final read = await session.getResolvedUnit(path);
    if (read is! ResolvedUnitResult) {
      return ['$_waitsFile: the analyzer cannot read it'];
    }
    final waits = _Waits(read.libraryElement);
    final patience = waits.spanOf('patience');
    final limit = waits.spanOf('testLimit');
    if (patience == null || limit == null) {
      found.add(
        '$_waitsFile: it must name patience and testLimit as finite spans this rule can read',
      );
    } else if (patience >= limit) {
      found.add(
        '$_waitsFile: patience reaches the limit a test holds itself to, so the limit, '
        'not a wait, would end the test',
      );
    }
    for (final rel in _folders) {
      final suite = p.join(folder, p.dirname(rel), 'dart_test.yaml');
      if (!File(suite).existsSync()) {
        found.add(
          '${p.dirname(rel)}: no dart_test.yaml to name the suite\'s own limit, '
          'which must be the shared testLimit',
        );
        continue;
      }
      final doc = loadYaml(File(suite).readAsStringSync());
      final named = doc is Map ? doc['timeout'] : null;
      final span = named is String ? _yamlSpan(named) : null;
      if (span == null || limit == null || span != limit) {
        found.add(
          '${p.dirname(rel)}: its dart_test.yaml names '
          '${named == null ? "no timeout" : '"$named"'} as the suite\'s limit, and '
          '$_waitsFile names ${_spanWords(limit)} as a test\'s own',
        );
      }
    }
  } finally {
    await contexts.dispose();
  }
  return found;
}

/// The shared waits file's top-level constants and functions by name, so spans can be weighed
/// from the analyzer and not guessed from text.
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

/// The span a `dart_test.yaml` timeout names: spans of hours, minutes, seconds and milliseconds
/// written one after another, as the test runner reads them. Null for anything else, including
/// none and infinite.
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

/// The span [value] names, in microseconds: a `Timeout` over a `Duration`, or a `Duration`
/// spelled with its own word for the unit. Null when the value is none, infinite, or not a span
/// the rule can read.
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

/// The span the expression [expression] names, in microseconds, or null when it names none the
/// rule can read: `Timeout.none`, a bare `null`, and a limit the rule cannot follow to a number
/// all give null.
int? _span(Expression expression) {
  switch (expression) {
    case SimpleIdentifier(element: final element):
      return switch (element) {
        final VariableElement variable => _spanValue(
          variable.computeConstantValue(),
        ),
        // A name of a constant is the constant's getter, which knows its variable.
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

/// The libraries a bare await is refused on: the two plugin packages and their examples' own
/// libraries — which cross the bridge — and where Flutter keeps method channels. An await of one
/// of their calls either goes through the shared package, with its words, or the rule names it.
const _reached = [
  'package:dart_craft/',
  'package:dart_craft_example/',
  'package:effects_dart/',
  'package:effects_dart_example/',
  'package:flutter/src/services/',
];

/// Walks one file: [onProblem] hears, with the node, what stands against the rule. Nothing in
/// these folders is exempt — the waits moved out of the folders into the package, so a timed
/// future here is a wait with no words, everywhere here, without exception.
class _Tests extends RecursiveAstVisitor<void> {
  _Tests(this._limit, this._onProblem);

  final int? _limit;
  final void Function(AstNode node, String what) _onProblem;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);
    final library = node.methodName.element?.library?.uri.toString() ?? '';
    final framework =
        library.startsWith('package:flutter_test/') ||
        library.startsWith('package:test_api/');
    final shared = library.startsWith('package:integration_waits/');
    switch (node.methodName.name) {
      case 'test' || 'testWidgets' when framework:
        _onProblem(
          node,
          'a test declared plain: declare it with boundedTest or '
          'boundedTestWidgets, so every wait inside it takes a share of the '
          'test\'s own time',
        );
      case 'boundedTest' || 'boundedTestWidgets' when shared:
        final limits = node.argumentList.arguments
            .whereType<NamedArgument>()
            .where((a) => a.name.lexeme == 'timeout')
            .toList();
        if (limits.isEmpty) {
          break; // the default, testLimit, is finite by the other rule
        }
        final span = _span(limits.single.argumentExpression);
        if (span == null) {
          _onProblem(
            node,
            'a limit of none, no span, or a span this rule cannot read: the '
            'test would outrun its waits or wait for good',
          );
        } else if (_limit != null && span < _limit) {
          _onProblem(
            node,
            'a test limit shorter than the suite\'s own: one patience must '
            'always fit inside a test\'s time',
          );
        }
      case 'nextChangeOf' when shared:
        final named = node.argumentList.arguments
            .whereType<NamedArgument>()
            .any((a) => a.name.lexeme == 'what');
        if (!named) {
          _onProblem(
            node,
            'a listenable waited for without a name: say what it is with '
            'what:, so its timeout says what it waited for',
          );
        }
      case 'timeout' when node.target != null:
        _onProblem(
          node,
          'a future timed here, where no words name what it waited for: '
          'wait through the shared package, which does',
        );
    }
  }

  @override
  void visitAwaitExpression(AwaitExpression node) {
    super.visitAwaitExpression(node);
    final element = switch (node.expression) {
      final MethodInvocation invocation => invocation.methodName.element,
      // A call of a call operator stands as an invocation of a property — a namespace like
      // engine.edit.history is one — and reaches the same packages by the same right.
      final FunctionExpressionInvocation invocation =>
        switch (invocation.function) {
          final PropertyAccess property => property.propertyName.element,
          _ => null,
        },
      // The plugin libraries' awaits are calls of their methods and static factories, which all
      // arrive here as method invocations. Anything else — a variable, a value, a constructed
      // future — is invisible to this arm and bound by the runtime one, as the header says.
      _ => null,
    };
    final library = element?.library?.uri.toString() ?? '';
    if (_reached.any(library.startsWith)) {
      _onProblem(
        node,
        'a call of the packages or a channel awaited bare: give it to '
        'answered(...), which ends the test with its name when it does not answer',
      );
    }
  }
}

/// Resolves every Dart file of the rule's folders and runs [hold] on each, with the file's path
/// from the repository and a finder of a line from a place in the file.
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
