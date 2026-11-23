/// What the generator learns of the Dart it writes beside, from the Dart
/// itself: the analyzer reads the engine's own source, so no list of its
/// members is kept by hand.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;

import 'plan.dart';
import 'refusal.dart';
import 'sources.dart';

/// The libraries of the package the generated files import, from its root.
final List<String> importedSources = <String>[
  for (final String source in importedSourceNames) '$sourcesFolder/$source',
];

/// Reads the scope of the package at [root] with the analyzer, which finds the
/// Dart SDK the program runs from unless [sdkPath] names one (a program that
/// does not run on the Dart VM itself, as the tests do not, has to).
Future<GenerationScope> readScope(Directory root, {String? sdkPath}) async {
  final AnalysisContextCollection collection = AnalysisContextCollection(
    includedPaths: <String>[root.absolute.path],
    sdkPath: sdkPath,
  );
  final Set<String> imported = <String>{};
  Set<String>? engine;
  Set<String>? object;
  for (final String source in importedSources) {
    final String path = p.join(root.absolute.path, source);
    final SomeLibraryElementResult result = await collection
        .contextFor(path)
        .currentSession
        .getLibraryByUri(Uri.file(path).toString());
    if (result is! LibraryElementResult) {
      throw Refusal('the analyzer cannot read $source');
    }
    final LibraryElement library = result.element;
    imported
      ..addAll(library.exportNamespace.definedNames2.keys)
      ..addAll(<String>[
        for (final LibraryElement used
            in library.firstFragment.importedLibraries)
          ...used.exportNamespace.definedNames2.keys,
      ]);
    final ClassElement? found = library.getClass(engineClass);
    if (found != null) {
      engine = _instanceMembers(found);
      object = _instanceMembers(found.allSupertypes.last.element);
    }
  }
  if (engine == null || object == null) {
    throw const Refusal(
      'the analyzer finds no class $engineClass in the package\'s sources',
    );
  }
  return GenerationScope(
    engineMembers: engine,
    objectMembers: object,
    importedNames: imported,
  );
}

/// The public instance members of [element] and of every type it inherits
/// them from, by name.
Set<String> _instanceMembers(InterfaceElement element) => <String>{
  for (final InterfaceElement type in <InterfaceElement>[
    element,
    for (final supertype in element.allSupertypes) supertype.element,
  ])
    for (final Element member in <Element>[
      ...type.methods,
      ...type.getters,
      ...type.setters,
      ...type.fields,
    ])
      if (member.name case final String name?
          when !name.startsWith('_') &&
              !(member is ExecutableElement && member.isStatic) &&
              !(member is FieldElement && member.isStatic))
        name,
};
