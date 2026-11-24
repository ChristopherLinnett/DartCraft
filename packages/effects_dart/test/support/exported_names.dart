// The names the package's one public library exports, as the analyzer resolves them.

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'workbench.dart';

/// What `lib/effects_dart.dart` exports, by name.
Future<Map<String, Element>> exportedNames() async {
  final String root = repositoryRoot.absolute.path;
  final String library = p.join(root, 'lib', 'effects_dart.dart');
  final SomeLibraryElementResult result =
      await AnalysisContextCollection(
            includedPaths: <String>[root],
            sdkPath: dartSdkPath,
          )
          .contextFor(library)
          .currentSession
          .getLibraryByUri(Uri.file(library).toString());
  expect(result, isA<LibraryElementResult>());
  return (result as LibraryElementResult).element.exportNamespace.definedNames2;
}
