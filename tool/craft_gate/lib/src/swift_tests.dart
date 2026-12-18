/// The tests a Swift file declares and the tests a run made, so the `ios`
/// stage can say which was written and never ran.
///
/// What a file declares is what Apple's Swift language server, which Xcode
/// ships, answers of it, asked through the gate's one reading of Swift
/// ([askSwiftServer]): `textDocument/tests`, the request an editor lists a
/// file's tests by, and the file's symbols for the classes it names. It reads
/// Swift Testing and XCTest alike, what a condition leaves out of one build
/// included, and needs no module the file imports. What a run made is what
/// `xcresulttool` reads of its result bundle. Both name a test by one
/// identifier, so nothing here reads Swift, or works out what a run calls a
/// suite.
library;

import 'dart:convert';
import 'dart:io';

import 'shell.dart';
import 'swift_symbols.dart';

/// The tests a file declares in one suite, the suite named as a run names it
/// (`Outer/Inner`), each test by its own identifier in it
/// (`Outer/Inner/aTest()`). A test in no suite stands alone, under its own
/// name.
typedef DeclaredSuite = ({String name, Set<String> tests});

/// What [testsDeclaredIn] answers: what each file declares, in the order they
/// were asked, and why it is not known. Beside the suites stand two readings
/// of the same files that inheritance asks after: the names every class of
/// those files, and the tests of XCTest style among the declared ones — for
/// a run of XCTest lists a test a class inherits under that class, which no
/// file declares a test of, and only XCTest inherits tests at all. Class
/// names stand qualified as a suite's does (`Outer/Inner`). Last stand, for
/// each file in the order asked, the XCTest classes it declares inside a type
/// or an extension, which a run names by their runtime names and so can be
/// matched to no declared test: a class stands there where the server places
/// an XCTest test inside it, and the tests of such a class are left out of
/// the suites and of [xctest]. And, for each file, every class it declares,
/// named as [classes] are.
typedef DeclaredTests = ({
  List<List<DeclaredSuite>>? files,
  Set<String>? classes,
  Set<String>? xctest,
  List<Set<String>>? nested,
  List<Set<String>>? classesIn,
  String? problem,
});

/// The style XCTest's own tests stand under in the language server's answer,
/// as against Swift Testing's.
const _xctestStyle = 'XCTest';

/// The request a language server lists the tests of a file by, under which it
/// also names the version of its answers.
const _testsRequest = 'textDocument/tests';

/// The version of those answers this reading is written for. A server of
/// another version, or with none, is refused by name, where an answer of
/// another shape would be read as a file that declares no test.
const _testsVersion = 2;

/// What the Swift of each of [files] declares of tests, asked of one language
/// server started in [directory].
Future<DeclaredTests> testsDeclaredIn(
  Shell shell,
  List<File> files,
  Directory directory,
) => askSwiftServer(
  shell,
  directory,
  unknown: (problem) => (
    files: null,
    classes: null,
    xctest: null,
    nested: null,
    classesIn: null,
    problem: problem,
  ),
  talk: (server) async {
    if (server.offers case {
      'capabilities': {
        'experimental': {_testsRequest: {'version': _testsVersion}},
      },
    }) {
      final declared = <List<DeclaredSuite>>[];
      final classes = <String>{};
      final xctest = <String>{};
      final nested = <Set<String>>[];
      final classesIn = <Set<String>>[];
      for (final file in files) {
        final document = server.open(file);
        final placed = <_PlacedClass>[];
        _addClasses(await server.symbolsOf(document), '', placed);
        classes.addAll([for (final each in placed) each.name]);
        classesIn.add({for (final each in placed) each.name});
        final answer = await server.askOf(_testsRequest, document);
        final suites = <DeclaredSuite>[];
        final ofFile = <String>{};
        final refused = <String>{};
        if (!_collect(answer, null, suites, ofFile, (item) {
          final owner = _ownerOf(placed, item);
          if (owner != null) refused.add(owner);
          return owner != null;
        })) {
          throw FormatException(
            'its $_testsRequest of ${document.name} answered no list of '
            'tests',
          );
        }
        declared.add(suites);
        xctest.addAll(ofFile);
        nested.add(refused);
      }
      return (
        files: declared,
        classes: classes,
        xctest: xctest,
        nested: nested,
        classesIn: classesIn,
        problem: null,
      );
    }
    return (
      files: null,
      classes: null,
      xctest: null,
      nested: null,
      classesIn: null,
      problem:
          'xcrun sourcekit-lsp does not offer $_testsRequest version '
          '$_testsVersion, which is what the gate reads',
    );
  },
);

/// What Apple's demangler (`xcrun swift-demangle`) reads each of [names] as,
/// module included (`Module.Outer.Nested`); one demangler run asks every
/// name. A name it does not read as a Swift name is left out, and so are all
/// of them where the tool does not answer a line for each.
Future<Map<String, String>> demangledNames(
  Shell shell,
  Directory directory,
  Set<String> names,
) async {
  final asked = names.toList();
  if (asked.isEmpty) return const {};
  final answer = await shell.read('xcrun', [
    'swift-demangle',
    '--compact',
    ...asked,
  ], directory: directory);
  if (answer == null) return const {};
  final lines = const LineSplitter().convert(answer);
  if (lines.length != asked.length) return const {};
  return {
    for (final (at, name) in asked.indexed)
      if (lines[at] != name) name: lines[at],
  };
}

/// A class of a file with the name it stands under and the symbol that
/// places it.
typedef _PlacedClass = ({String name, SwiftSymbol symbol});

/// The class that holds the test [item] by where the server places it: the
/// innermost class whose range holds the test's first place, and the name of
/// that class where it is written inside a type or an extension, which is
/// the one a run names by its runtime name. Null for a test no class holds,
/// one in a class at file scope, or one the server gives no place.
String? _ownerOf(List<_PlacedClass> classes, Map<Object?, Object?> item) {
  final start = switch (item['location']) {
    {'range': {'start': final Object? start}} => swiftPlaceOf(start),
    _ => null,
  };
  if (start == null) return null;
  _PlacedClass? owner;
  for (final each in classes) {
    final range = each.symbol.range;
    if (range != null && swiftRangeHolds(range, start)) owner = each;
  }
  return owner != null && owner.name.contains('/') ? owner.name : null;
}

/// Adds to [classes] the classes of [symbols], in the order the file
/// declares them, each named under [within] (empty, or ending in a slash)
/// where it is in a type or an extension.
void _addClasses(
  List<SwiftSymbol> symbols,
  String within,
  List<_PlacedClass> classes,
) {
  for (final symbol in symbols) {
    final name = symbol.nestsUnder;
    final inside = name == null ? within : '$within$name';
    if (symbol.kind == SwiftSymbol.classKind) {
      classes.add((name: inside, symbol: symbol));
    }
    _addClasses(symbol.children, name == null ? within : '$inside/', classes);
  }
}

/// Adds to [suites] what the server's [items] declare, inside the suite named
/// [within] where they are in one, and answers whether [items] are a list the
/// server writes. A test's identifier ends with its parameter list, and a
/// suite's never does. Of [xctest] it adds the identifier of every test the
/// server gives XCTest's style, the tests that run of every subclass of the
/// class that declares them. A test of that style that [refuses] — one a
/// class inside a type or an extension holds — is left out of both: a run
/// reports it under a name no reading of the file gives.
bool _collect(
  Object? items,
  String? within,
  List<DeclaredSuite> suites,
  Set<String> xctest,
  bool Function(Map<Object?, Object?> test) refuses,
) {
  if (items is! List<Object?>) return false;
  final tests = <String>{};
  for (final item in items) {
    if (item case {'id': final String id, 'children': final Object? children}) {
      if (!id.endsWith(')')) {
        if (!_collect(children, id, suites, xctest, refuses)) return false;
      } else {
        final isXCTest = item['style'] == _xctestStyle;
        if (isXCTest && refuses(item)) continue;
        if (isXCTest) xctest.add(id);
        if (within == null) {
          suites.add((name: id, tests: {id}));
        } else {
          tests.add(id);
        }
      }
    } else {
      return false;
    }
  }
  if (within != null && tests.isNotEmpty) {
    suites.add((name: within, tests: tests));
  }
  return true;
}

/// The test cases in what `xcresulttool get test-results tests` read of a
/// result bundle, decoded, each as it stands there: the tests of the run, and
/// one for each failure outside any test, which Xcode lists as a case too.
/// Null where [tests] is no such reading.
List<Map<String, Object?>>? testCases(Object? tests) {
  if (tests case {'testNodes': final List<Object?> nodes}) {
    final cases = <Map<String, Object?>>[];
    void collect(List<Object?> nodes) {
      for (final node in nodes.whereType<Map<String, Object?>>()) {
        if (node['nodeType'] == 'Test Case') cases.add(node);
        if (node['children'] case final List<Object?> children) {
          collect(children);
        }
      }
    }

    collect(nodes);
    return cases;
  }
  return null;
}

/// The tests that ran, by their identifiers, of the [testCases] of [tests]: a
/// test the run skipped, or tells no outcome of, did not run. Null where
/// [tests] is no reading of a run's tests.
Set<String>? testsThatRan(Object? tests) {
  final cases = testCases(tests);
  if (cases == null) return null;
  return {
    for (final each in cases)
      if (each case {
        'nodeIdentifier': final String identifier,
        'result': 'Passed' || 'Failed' || 'Expected Failure',
      })
        identifier,
  };
}

/// The tests the bundle's list of [tests] holds, by their identifiers: every
/// test case with an identifier URL, which is every test the built bundle
/// held — skipped ones and failed ones among them — and no failure outside a
/// test, which Xcode lists as a case with no identifier URL. Null where
/// [tests] is no reading of a run's tests.
Set<String>? testsListed(Object? tests) {
  final cases = testCases(tests);
  if (cases == null) return null;
  return {
    for (final each in cases)
      if (each case {
        'nodeIdentifier': final String identifier,
        'nodeIdentifierURL': _,
      })
        identifier,
  };
}
