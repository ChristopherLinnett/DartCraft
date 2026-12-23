/// What the generator learns of the Dart it writes beside, from the Dart
/// itself: the analyzer reads the engine's own source, so no list of its
/// members is kept by hand.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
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
  final Map<String, Set<String>> calls = _writtenCalls(root);
  final String generated = p.join(
    root.absolute.path,
    sourcesFolder,
    'generated',
  );
  final Set<String> imported = <String>{};
  final Set<String> view = <String>{};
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
    // A source may import a generated file, as the engine imports its method table: what that file
    // declares is what this run writes again, so it is no name of another's that the run must keep
    // clear of.
    imported
      ..addAll(library.exportNamespace.definedNames2.keys)
      ..addAll(<String>[
        for (final LibraryElement used
            in library.firstFragment.importedLibraries)
          if (!p.isWithin(generated, used.firstFragment.source.fullName))
            ...used.exportNamespace.definedNames2.keys,
      ]);
    final ExtensionTypeElement? views = library.getExtensionType(viewType);
    if (views != null) view.addAll(_instanceMembers(views));
    final ClassElement? found = library.getClass(engineClass);
    if (found != null) {
      // The calls written by hand as extensions of the engine are members an app calls on it as any
      // other, so a namespace of the same name would be shadowed by one of them without a word.
      engine = <String>{..._instanceMembers(found), ...?calls[engineClass]};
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
    writtenCalls: calls,
    viewMembers: view.difference(object),
  );
}

/// The public members of every extension in the package's hand-written sources,
/// by the name of the type it extends. The sources are parsed, not resolved: a
/// namespace's class is what this run is about to write, so it may not exist
/// yet.
Map<String, Set<String>> _writtenCalls(Directory root) {
  final String sources = p.join(root.absolute.path, sourcesFolder);
  final String generated = p.join(sources, 'generated');
  final Map<String, Set<String>> calls = <String, Set<String>>{};
  for (final File file in Directory(
    sources,
  ).listSync(recursive: true).whereType<File>()) {
    if (p.extension(file.path) != '.dart' || p.isWithin(generated, file.path)) {
      continue;
    }
    final CompilationUnit unit = parseString(
      content: file.readAsStringSync(),
      throwIfDiagnostics: false,
    ).unit;
    for (final ExtensionDeclaration extension
        in unit.declarations.whereType<ExtensionDeclaration>()) {
      final TypeAnnotation? type = extension.onClause?.extendedType;
      if (type is! NamedType) continue;
      calls.putIfAbsent(type.name.lexeme, () => <String>{}).addAll(<String>[
        for (final ClassMember member in extension.body.members)
          if (member case MethodDeclaration(:final name)
              when !name.lexeme.startsWith('_'))
            name.lexeme,
      ]);
    }
  }
  return calls;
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
