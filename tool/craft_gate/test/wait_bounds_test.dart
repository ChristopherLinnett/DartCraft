// The waits of both examples' integration tests are bounded by one rule, held here, over the one
// package that holds them: `tool/integration_waits`.
//
// A test of either example's `integration_test` folder runs where the integration binding gives
// tests no limit of their own, so a test that waited for good would wait past its run. The rule
// says which waits may end a test, and nothing else may be waited on. A value is a wait because
// the analyzer says its static type is a Future or a FutureOr — not because of what it is called
// — and a value of no such type is no wait and is passed freely. What the rule allows a test to
// wait on:
//
//  * a future the shared package hands back. Every future `integration_waits` gives out is a
//    bounded wait that says what it waits for — the package says so in its own words, and its own
//    tests hold it to that — so any of them ends a test by name;
//  * a function of these folders that the rule itself bounds. A function here is bounded when
//    every wait inside it is one of these allowed forms — the same test the rule applies to a
//    test body, applied to a helper: a body whose awaits all end by name ends by name, however
//    deep the helpers reach. Nothing here is trusted by its name or its file: a returned future
//    is traced to what made it, and a helper that waits bare stands unbounded and names whoever
//    awaits it along with its own waits;
//  * the tester's own frame work — its pumps, taps, typing and gesture steps, which advance the
//    fake clock and finish at the frame they stand for, and `runAsync`, whose waited-on real
//    work is the body at the call, held to this rule itself. The tester's own settling stands
//    refused among them: it would wait ten minutes by default, longer than any test here, and
//    speaks of the pump and not the step, so the shared `settleFrames` waits it and names it;
//  * a join or a chain of allowed waits — `Future.wait` of them, a `.then` on one — which add
//    no waiting of their own to what they wait on.
//
// Everything else that is waited on — a package call, a getter's future, a Flutter draw or
// readback, a helper whose own awaits this rule cannot bound, a future handed over without a
// name it can be traced to — is named at its file and line, and stands until it goes through the
// shared package, which ends the test by the name of what it waited for. A future *handed* to
// `expectLater`, `Future.wait`, `.then` or the tester's `runAsync` counts the same as one
// awaited: a wait begins when the future is set running, not where the await stands, so each of
// two futures waited on together is bounded where it was made, and the join says both their
// names.
//
// What a static rule cannot see, it says here: a future kept in a local is traced back to what
// made it, so no name hides a wrap; a future carried in a field of an object is not traced into
// the object that stored it — reading such a field back and waiting on it is itself refused, so
// nothing escapes into one unseen; a
// future kept by code outside these folders is bounded only by whatever names it there; and a
// wait no one awaits — a `.timeout` that ends nothing, say — waits for nothing and is refused
// where it stands all the same. The runtime bound catches what no static eye reaches: a test
// declared with the package's bounded words hands its own limit to every wait of its body, so
// even a wait this rule let pass cannot outlast the test, and says so with the test's words.
//
// The rule reads every file through the analyzer, which is the only tool that can tell a call of
// the framework's own `test` and `testWidgets` from a function someone named the same, tell a
// Future from a non-future whatever the names beside it say, resolve a call behind the name a
// variable wears, and say whether a limit is a finite span rather than `Timeout.none` wearing a
// number's clothes. The plants prove the rule bites, both ways: a refused shape planted is named,
// and an allowed one passes. They stand on a copy of the repository in a folder of its own — a
// test never edits the repository it stands in — where every planted file goes back byte for byte
// and the whole copy is removed at the end.

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/constant/value.dart' hide ConstructorInvocation;
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'test_tree.dart';

void main() {
  final repo = coreRepository();

  test('every wait of both examples\' integration folders is bounded: every awaited future, and '
      'every future handed to an expectLater, a join or a chain, is a shared wait, the future of '
      'a folder function the rule itself bounds, or the tester\'s own frame work; tests are '
      'declared bounded; no listenable is waited for nameless; and no future is timed', () async {
    expect(await waitProblems(repo), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 10)));

  test(
    'the shared waits file keeps patience shorter than a test\'s own limit, and each '
    'example\'s dart_test.yaml names that same limit for the whole suite',
    () async {
      expect(await waitsProblems(repo), isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('a plant that waits a package call, a getter\'s future, a Flutter future, a helper '
      'future that was left to stand awaited late, a namespace call, an expectLater of an '
      'unbounded future, or a nameless listenable is named; a plant that waits only what the rule '
      'allows passes; and limits, suites and durations are weighed as their own tools weigh them '
      '— on a copy, and the repository this test stands in is not touched', () async {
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

    Future<void> allowed(
      String file,
      String from,
      String to,
      Future<List<String>> Function() rule,
    ) async {
      // The other half of a plant: a form the rule must let stand, planted, to prove it bit the
      // refused shape and not the file it stands in.
      final original = File(p.join(repo.path, file)).readAsStringSync();
      expect(original, contains(from), reason: 'plant site in $file');
      final path = File(p.join(copy.path, file));
      try {
        path.writeAsStringSync(original.replaceFirst(from, to));
        expect(
          await rule(),
          isEmpty,
          reason: 'the rule refused a plant in $file it must allow',
        );
      } finally {
        path.writeAsStringSync(original);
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

    // The suite's timeout is the test runner's to read: the same three minutes written
    // as `180000ms` is the suite's own limit and passes, where a relative `2x`, a longer
    // `1d` and a nonsense `1mo` each name another limit than the shared one.
    await allowed(
      'packages/effects_dart/example/dart_test.yaml',
      'timeout: 3m',
      'timeout: 180000ms',
      () => waitsProblems(copy),
    );
    await plant(
      'packages/effects_dart/example/dart_test.yaml',
      'timeout: 3m',
      'timeout: 2x',
      () => waitsProblems(copy),
    );
    await plant(
      'packages/effects_dart/example/dart_test.yaml',
      'timeout: 3m',
      'timeout: 1d',
      () => waitsProblems(copy),
    );
    await plant(
      'packages/effects_dart/example/dart_test.yaml',
      'timeout: 3m',
      'timeout: 1mo',
      () => waitsProblems(copy),
    );
    // A shared limit whose days component goes unread would pass for the plain minutes the
    // suites stand at: the days must be weighed into it, or nothing may pass for it. A test
    // limit of a whole day is a whole day to the rule, and long enough to stand.
    await plant(
      _waitsFile,
      '= Timeout(Duration(minutes: 3));',
      '= Timeout(Duration(days: 1, minutes: 3));',
      () => waitsProblems(copy),
    );
    await allowed(
      'packages/dart_craft/example/integration_test/bridge_test.dart',
      'timeout: testLimit,',
      'timeout: const Timeout(Duration(days: 1)),',
      () => waitProblems(copy),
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
      "'what was under way when the context went to reach the object still "
          "held',\n      );",
      "'what was under way when the context went to reach the object still "
          "held',\n      ).timeout(const Duration(seconds: 1));",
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
  }, timeout: const Timeout(Duration(minutes: 20)));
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
/// for; a listenable waited for without a name; and a future waited on that is none of the
/// allowed forms — with every waited-on value read as the analyzer types it, never as its name
/// sounds.
Future<List<String>> waitProblems(Directory repo) async {
  final (limit, readProblems) = await _sharedTestLimit(repo);
  final found = <String>[...readProblems];
  final root = repo.resolveSymbolicLinksSync();
  _folderPaths = [for (final rel in _folders) p.join(root, rel) + p.separator];
  final waits = <_Wait>[];
  final inside = <Element, List<_Wait>>{};
  final names = <Element, Expression>{};
  found.addAll(
    await _readEach(repo, limit, names, (site) {
      final wait = _Wait(site.waited, site.where);
      waits.add(wait);
      if (site.inFunction case final element?) {
        inside.putIfAbsent(element, () => <_Wait>[]).add(wait);
      }
    }),
  );
  // What a folder function bounds is what its own waits bound: the helpers are not trusted but
  // held to this same rule, until no more of them can stand bounded. A helper that still waits
  // bare never joins, and names its own waits and whoever awaits it in turn; one with no waits
  // of its own bounds trivially, and is absent from both maps.
  final bounded = <Element, List<_Wait>>{};
  var grew = true;
  while (grew) {
    grew = false;
    for (final entry in inside.entries.toList()) {
      if (bounded.containsKey(entry.key)) continue;
      if (entry.value.every(
        (wait) => _unallowed(wait.waited, bounded, names) == null,
      )) {
        bounded[entry.key] = const <_Wait>[];
        grew = true;
      }
    }
  }
  // What the rule never bounded keeps its waits on record, so a wait of one says so at the call
  // too, and not only in its own body.
  for (final entry in inside.entries) {
    bounded.putIfAbsent(entry.key, () => entry.value);
  }
  final faults = <String>[];
  for (final wait in waits) {
    final why = _unallowed(wait.waited, bounded, names);
    if (why != null) {
      faults.add('${wait.where}: $why [${wait.waited.toSource()}]');
    }
  }
  found
    ..addAll(faults)
    ..sort();
  return found;
}

/// One place a future is waited on: the value itself and the file and line to name it with.
class _Wait {
  _Wait(this.waited, this.where);

  final Expression waited;
  final String where;
}

/// Why a waited-on value [waited] stands outside the allowed forms, or null when it stands
/// inside one. Every value's own static type says whether it is a wait at all; the analyzer's
/// element says what made it, which no name could be trusted to tell.
String? _unallowed(
  Expression waited,
  Map<Element, List<_Wait>> bounded,
  Map<Element, Expression> names,
) {
  if (!_isWait(waited.staticType)) {
    return null; // not a wait: nothing bounds it, nothing asks.
  }
  final madeBy = _madeBy(waited, names);
  final library = madeBy?.library.uri.toString() ?? '';
  // The shared package's futures are its waits: it says so, and its tests hold it to it.
  if (library.startsWith('package:integration_waits/')) return null;
  if (madeBy != null && _isTesterFrameWork(madeBy)) return null;
  // The joining and chaining forms wait on the futures they were given, every one of which this
  // rule weighed where it stood; they wait on no future of their own.
  if (_ownsFuture(madeBy)) {
    switch (madeBy!.name) {
      case 'wait':
        return null;
      case 'then' || 'whenComplete' || 'catchError':
        final Expression target = switch (waited) {
          MethodInvocation(:final target?) => target,
          _ => waited,
        };
        return _unallowed(target, bounded, names);
    }
  }
  // `expectLater` waits on the future it was given — weighed where the call stood — and on no
  // future of its own; its matcher cannot end a test that its future cannot outlive. The
  // widget-test file gives its own of the same name, which frames the wait with the tester's
  // pumps: the same right, from the tester's own place.
  if (madeBy != null &&
      madeBy.name == 'expectLater' &&
      (library.startsWith('package:test_api/') ||
          library.startsWith('package:matcher/') ||
          library.startsWith('package:flutter_test/'))) {
    return null;
  }
  // A function of these folders, held to this same rule: bounded by its own waits, or not at
  // all. One with no waits of its own bounds trivially.
  if (madeBy != null && madeBy is! VariableElement) {
    if (_declaredHere(madeBy)) {
      if (bounded[madeBy]?.isEmpty ?? true) return null;
      return madeBy is PropertyAccessorElement
          ? 'a future read from ${madeBy.displayName}, which these folders declare but whose '
                'own waits this rule does not bound: fix what it waits there'
          : 'a wait of ${madeBy.displayName}, which these folders declare but whose own waits '
                'this rule does not bound: fix what it waits there';
    }
  }
  return switch (waited) {
    PropertyAccess() || PrefixedIdentifier() || SimpleIdentifier() =>
      'a future read from its place, which none of the words here names: give it to '
          'answered(...), which ends the test with its name when it does not answer',
    InstanceCreationExpression() =>
      'a future made here with no words and no bound of its own: give it to '
          'answered(...), which ends the test with its name when it does not answer',
    _ =>
      'a future none of the allowed forms waits on: only a shared wait, a function of '
          'these folders this rule bounds, or the tester\'s own frame work may be waited on',
  };
}

/// Whether [madeBy] lives in one of the folders the rule holds, comparing the library's file
/// location (the analyzer gives it as a `file:` uri) with each folder's absolute path.
bool _declaredHere(ExecutableElement madeBy) {
  final uri = madeBy.library.identifier;
  final path = uri.startsWith('file:') ? Uri.parse(uri).toFilePath() : uri;
  return _folderPaths.any(path.startsWith);
}

/// The function or getter that made [waited]: its element, resolved through whatever name the
/// value wears — behind a namespace, behind a property, behind a prefix, and through a name of
/// convenience holding nothing but a reference to one of these folders' own functions.
ExecutableElement? _madeBy(Expression waited, Map<Element, Expression> names) {
  final made = switch (waited) {
    MethodInvocation(:final methodName) => methodName.element,
    FunctionExpressionInvocation() => switch (waited.function) {
      // A call of a call operator stands as an invocation of a property — a namespace like
      // engine.edit.history is one — and reaches the same packages by the same right.
      PropertyAccess(:final propertyName) => propertyName.element,
      // A function called under a name of its own stands on that name; the name is followed
      // to the function it wears below.
      SimpleIdentifier(:final element) => element,
      PrefixedIdentifier(:final identifier) => identifier.element,
      _ => null,
    },
    PropertyAccess(:final propertyName) => propertyName.element,
    PrefixedIdentifier(:final identifier) => identifier.element,
    SimpleIdentifier(:final element) => element,
    _ => null,
  };
  return switch (made) {
    final ExecutableElement element => element,
    // A folder function worn by a local's name (`final preview = rig.preview;`) is that
    // function: tracing the name is not tracing what a value carries.
    final VariableElement name => _heldName(name, names, 0),
    _ => null,
  };
}

/// The function [name] stands for when it holds nothing but a reference to one — the local's
/// own initializer, followed through no more than a couple of such names. An initializer that
/// makes its value right here (`final told = nextChangeOf(...)`) lends that maker to the name:
/// what made what the name holds made the wait the name is awaited under.
ExecutableElement? _heldName(
  VariableElement name,
  Map<Element, Expression> names,
  int depth,
) {
  if (depth > 3) return null;
  final given = names[name];
  if (given == null) return null;
  final made = switch (given) {
    PropertyAccess(:final propertyName) => propertyName.element,
    PrefixedIdentifier(:final identifier) => identifier.element,
    SimpleIdentifier(:final element) => element,
    _ => null,
  };
  if (made is ExecutableElement) return made;
  if (made is VariableElement) return _heldName(made, names, depth + 1);
  // Not a bare name or reference: whatever call or expression made the value made the wait too.
  return _madeBy(given, names);
}

/// Whether a value of this type is a wait: a Future or a FutureOr, the static types that say a
/// value is waited on whatever the names beside it claim.
bool _isWait(DartType? type) =>
    type is InterfaceType &&
    type.element.library.uri.toString() == 'dart:async' &&
    (type.element.name == 'Future' || type.element.name == 'FutureOr');

/// Whether [madeBy] is a member of the runner's own `Future` class, where the joins and chains
/// that wait on what they are given live.
bool _ownsFuture(Element? madeBy) =>
    madeBy is ExecutableElement &&
    madeBy.library.uri.toString() == 'dart:async' &&
    madeBy.enclosingElement?.name == 'Future';

/// The types whose calls the frame clock alone answers for: the tester's pumps, taps, typing and
/// gestures, and `runAsync`, which waits only on real work whose body this rule itself holds.
/// `pumpAndSettle` stands refused among them: its own ten-minute default outlasts any test here
/// and says of the pump and not of the step, so the shared `settleFrames` waits it; the tester's
/// `waitFor` keeps finding under the same too-long default, and a shared pumping wait watches it.
bool _isTesterFrameWork(ExecutableElement madeBy) {
  if (!madeBy.library.uri.toString().startsWith('package:flutter_test/')) {
    return false;
  }
  final owner = madeBy.enclosingElement;
  if (owner is! InterfaceElement) return false;
  if (!const {
    'WidgetTester',
    'WidgetController',
    'TestGesture',
    'TestTextInput',
    'TestPointer',
    'LiveTestWidgetsFlutterBinding',
    'AutomatedTestWidgetsFlutterBinding',
    'TestWidgetsFlutterBinding',
  }.contains(owner.name)) {
    return false;
  }
  return madeBy.name != 'pumpAndSettle' && madeBy.name != 'waitFor';
}

/// The span `dart_test.yaml` names, as the test runner reads it: null for none, for a relative
/// factor, and for anything the runner would itself refuse.
int? _yamlSpan(String text) {
  try {
    return Timeout.parse(text).duration?.inMicroseconds;
  } on FormatException {
    return null;
  }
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

/// The span [value] names, in microseconds: a `Timeout` over a `Duration`, or a `Duration`
/// spelled with its own word for the unit. Null when the value is none, infinite, names a
/// component this table cannot weigh, or spells no span the rule can read at all.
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
    var unread = false;
    invocation.namedArguments.forEach((unit, amount) {
      final factor = _durationUnits[unit];
      final count = amount.toIntValue();
      if (factor == null || count == null) {
        unread = true;
        return;
      }
      micros += factor * count;
      known = true;
    });
    return known && !unread ? micros : null;
  }
  return null;
}

const _durationUnits = <String, int>{
  'microseconds': 1,
  'milliseconds': 1000,
  'seconds': 1000000,
  'minutes': 60000000,
  'hours': 3600000000,
  'days': 86400000000,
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

/// The folders the rule holds, as absolute paths, set for each repository the rule is read over.
List<String> _folderPaths = const [];

/// Resolves every Dart file of the rule's folders and runs the declaration walk on each:
/// [waits] hears every place a wait begins, so the caller can weigh them together — a helper
/// bounds its callers only once its own waits are bounded, which one file alone cannot say.
/// Faults around a test's declaration are named where the walk finds them.
Future<List<String>> _readEach(
  Directory repo,
  int? limit,
  Map<Element, Expression> names,
  void Function(_Site site) waits,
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
        final file = p.relative(path, from: folder);
        int lineOf(int offset) => read.lineInfo.getLocation(offset).lineNumber;
        final unit = read.unit;
        unit.accept(
          _Hold(
            limit,
            names,
            (node, what) {
              found.add('$file:${lineOf(node.offset)}: $what');
            },
            (node, inFunction) {
              waits(_Site(node, inFunction, '$file:${lineOf(node.offset)}'));
            },
          ),
        );
      }
    }
  } finally {
    await contexts.dispose();
  }
  return found;
}

/// One place a wait begins, as the walk found it: the future waited on, the folder function
/// standing around it — nothing, at the top of a test body — and where to name it.
class _Site {
  _Site(this.waited, this.inFunction, this.where);

  final Expression waited;
  final Element? inFunction;
  final String where;
}

/// Walks one file for what stands outside the rule around a test's declaration, and gathers
/// every place a wait begins for the caller to weigh together. Nothing in these folders is
/// exempt — the waits moved out of the folders into the package, so a wait here is a wait of the
/// whole folder, and one without the package's words is a wait of none, everywhere here.
class _Hold extends RecursiveAstVisitor<void> {
  _Hold(this._limit, this._names, this._onProblem, this._onWait);

  final int? _limit;

  /// Every local of the folders that wears nothing but a reference to a function, and the
  /// reference it was given: names are followed to the function behind them, nowhere else.
  final Map<Element, Expression> _names;
  final void Function(AstNode node, String what) _onProblem;
  final void Function(Expression waited, Element? inFunction) _onWait;

  /// The named function this place in the file stands inside, or nothing: a body passed to
  /// `boundedTest` or `setUp` is nobody's, and every wait it holds is weighed where it stands.
  Element? _in;

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final outside = _in;
    _in = node.declaredFragment?.element;
    super.visitFunctionDeclaration(node);
    _in = outside;
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final outside = _in;
    _in = node.declaredFragment?.element;
    super.visitMethodDeclaration(node);
    _in = outside;
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    super.visitVariableDeclaration(node);
    final given = node.initializer;
    final name = node.declaredFragment?.element;
    if (given != null && name != null) {
      _names[name] = given;
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);
    final library = node.methodName.element?.library?.uri.toString() ?? '';
    final framework =
        library.startsWith('package:flutter_test/') ||
        library.startsWith('package:test_api/') ||
        library.startsWith('package:matcher/');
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
      case 'expectLater' when framework:
        // expectLater waits on the future it is given wherever the call stands: it is one of
        // the places a wait begins, so that future goes through the rule right here.
        for (final given
            in node.argumentList.arguments.whereType<Expression>().take(1)) {
          _onWait(given, _in);
        }
      case 'wait' when _ownsFuture(node.methodName.element):
        // A joined wait: every future it was given began waiting at its own making, and each
        // goes through the rule there; the join itself waits on nothing they do not name.
        if (node.argumentList.arguments.first case final Expression given) {
          for (final future in _futuresGiven(given)) {
            _onWait(future, _in);
          }
        }
      case 'then' || 'whenComplete' || 'catchError'
          when _ownsFuture(node.methodName.element):
        if (node.target case final target?) _onWait(target, _in);
    }
  }

  /// The futures a join was given: each element of the list it stands on, every one weighed
  /// where it stands. A join handed a value the rule cannot trace is left to the runtime bound,
  /// which ends the test by its own words when such a wait outlasts it.
  List<Expression> _futuresGiven(Expression argument) {
    if (argument is! ListLiteral) return const [];
    return [
      for (final element in argument.elements)
        if (element is Expression && _isWait(element.staticType)) element,
    ];
  }

  @override
  void visitAwaitExpression(AwaitExpression node) {
    super.visitAwaitExpression(node);
    _onWait(node.expression, _in);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    super.visitFunctionExpression(node);
    // A body written as one expression returns what it stands on: whoever holds the function
    // waits on it, so it goes through the rule as surely as an await would.
    if (node.body case ExpressionFunctionBody(:final expression)
        when _isWait(expression.staticType)) {
      _onWait(expression, _in);
    }
  }

  @override
  void visitReturnStatement(ReturnStatement node) {
    super.visitReturnStatement(node);
    final given = node.expression;
    if (given != null && _isWait(given.staticType)) {
      // A returned future is waited on by whoever called: its bound is the caller's to hold,
      // and what it waits on is this function's.
      _onWait(given, _in);
    }
  }
}
