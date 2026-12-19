// The example's integration tests and the controllers are the same Dart on every platform the
// package starts an engine on: no file of either folder asks which platform it runs on, so a run of
// the folder on one platform and on the other runs the same tests over the same code. The files are
// read as the analyzer resolves them, so a question is found by what it names, whatever it is
// called in the file.

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/no_widget.dart' show sourcesOf;
import 'support/workbench.dart';

/// The folders whose Dart is one for both platforms, from the package's root: the example's
/// integration tests, and the controllers they run.
const List<String> oneDartFolders = <String>[
  'example/integration_test',
  'lib/src/controllers',
];

/// The library of Flutter's foundation that says which platform the code runs on: every name it
/// declares, `defaultTargetPlatform` and `TargetPlatform` among them, asks it.
const String flutterPlatformLibrary =
    'package:flutter/src/foundation/platform.dart';

/// Whether [element] says which platform the code runs on: a name of [flutterPlatformLibrary],
/// Flutter's `kIsWeb`, or a getter of `dart:io`'s `Platform` that names the operating system, its
/// `is…` getters among them.
bool asksThePlatform(Element element) {
  final String? library = element.library?.uri.toString();
  final String name = element.name ?? '';
  return library == flutterPlatformLibrary ||
      (library == 'package:flutter/src/foundation/constants.dart' &&
          name == 'kIsWeb') ||
      (library == 'dart:io' &&
          element.enclosingElement?.name == 'Platform' &&
          (name.startsWith('is') || name.startsWith('operatingSystem')));
}

/// Every place in the files of [folder] that asks which platform the code runs on, as
/// `<file>:<line>: <what it names>`.
Future<List<String>> platformQuestionsIn(String folder) async {
  final String root = repositoryRoot.absolute.path;
  final AnalysisContextCollection collection = AnalysisContextCollection(
    includedPaths: <String>[p.join(root, folder)],
    sdkPath: dartSdkPath,
  );
  final List<String> questions = <String>[];
  for (final String source in sourcesOf(folder)) {
    final String file = p.join(root, source);
    final SomeResolvedUnitResult result = await collection
        .contextFor(file)
        .currentSession
        .getResolvedUnit(file);
    expect(result, isA<ResolvedUnitResult>(), reason: source);
    final ResolvedUnitResult resolved = result as ResolvedUnitResult;
    expect(
      <String>[
        for (final Diagnostic diagnostic in resolved.diagnostics)
          if (diagnostic.severity == Severity.error) diagnostic.message,
      ],
      isEmpty,
      reason: '$source resolves, so that every name in it is known',
    );
    resolved.unit.accept(_Questions(source, resolved.lineInfo, questions));
  }
  return questions;
}

/// Adds to [found] each name of a unit that asks which platform the code runs on.
final class _Questions extends RecursiveAstVisitor<void> {
  _Questions(this._source, this._lines, this._found);

  final String _source;
  final LineInfo _lines;
  final List<String> _found;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    _weigh(node.element, node);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitNamedType(NamedType node) {
    _weigh(node.element, node);
    super.visitNamedType(node);
  }

  void _weigh(Element? element, AstNode node) {
    if (element != null && asksThePlatform(element)) {
      _found.add(
        '$_source:${_lines.getLocation(node.offset).lineNumber}: '
        '${node.toSource()}',
      );
    }
  }
}

void main() {
  for (final String folder in oneDartFolders) {
    test('no file of $folder asks which platform it runs on', () async {
      expect(
        sourcesOf(folder),
        isNotEmpty,
        reason: 'the folder holds the files the rule is about',
      );
      expect(await platformQuestionsIn(folder), isEmpty);
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}
