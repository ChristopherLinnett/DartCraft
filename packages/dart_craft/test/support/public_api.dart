// The package's public library as the analyzer resolves it, so that a test of what the package exports reads
// elements and types, never text.

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:path/path.dart' as p;

/// The library at [path], resolved, and what [read] makes of it.
///
/// Under `flutter test` the analyzer looks for the Dart SDK beside the test runner, where Flutter has none; the one
/// Flutter ships is in its own folder.
Future<T> resolvedLibrary<T>(
  String path,
  T Function(LibraryElement library) read,
) async {
  final library = p.normalize(File(path).absolute.path);
  final collection = AnalysisContextCollection(
    includedPaths: [library],
    sdkPath: p.join(
      Platform.environment['FLUTTER_ROOT']!,
      'bin',
      'cache',
      'dart-sdk',
    ),
  );
  try {
    final resolved = await collection
        .contextFor(library)
        .currentSession
        .getResolvedLibrary(library);
    if (resolved is! ResolvedLibraryResult) {
      throw StateError('$path does not resolve: $resolved');
    }
    return read(resolved.element);
  } finally {
    await collection.dispose();
  }
}

/// How each public member of [type] reads, one line each, as the analyzer displays it: constructors, fields,
/// getters and methods, the type's own and none it inherits.
List<String> membersOf(InterfaceElement type) => [
  for (final constructor in type.constructors)
    if (constructor.isPublic) constructor.displayString(),
  for (final field in type.fields)
    if (field.isPublic && field.isOriginDeclaration)
      '${field.isStatic ? 'static ' : ''}${field.displayString()}',
  for (final getter in type.getters)
    if (getter.isPublic && getter.isOriginDeclaration) getter.displayString(),
  for (final method in type.methods)
    if (method.isPublic)
      '${method.isStatic ? 'static ' : ''}${method.displayString()}',
];

/// Every type a public member of [type] names: a field's, a getter's, and what each constructor and method takes
/// and answers, with the types those are made of.
Set<DartType> typesNamedBy(InterfaceElement type) {
  final named = <DartType>{};
  void add(DartType found) {
    if (!named.add(found)) {
      return;
    }
    if (found is InterfaceType) {
      found.typeArguments.forEach(add);
    } else if (found is FunctionType) {
      add(found.returnType);
      for (final parameter in found.formalParameters) {
        add(parameter.type);
      }
    }
  }

  for (final field in type.fields.where((field) => field.isPublic)) {
    add(field.type);
  }
  for (final ExecutableElement member in [
    ...type.constructors,
    ...type.getters,
    ...type.methods,
  ].where((member) => member.isPublic)) {
    add(member.type);
  }
  return named;
}

/// Every library that [library], or a library of its own package that it reaches, imports or exports.
Set<LibraryElement> reachedBy(LibraryElement library) => {
  for (final own in ownLibraries(library)) ...[
    ...own.exportedLibraries,
    for (final fragment in own.fragments) ...fragment.importedLibraries,
  ],
};

/// The libraries [library] is made of and reaches inside its own package, itself included: each one it exports
/// or imports there, and each of theirs. A library that is in no package is itself alone.
Set<LibraryElement> ownLibraries(LibraryElement library) {
  bool isOwn(LibraryElement other) =>
      identical(other, library) ||
      (library.uri.scheme == 'package' &&
          other.uri.scheme == 'package' &&
          other.uri.pathSegments.first == library.uri.pathSegments.first);
  final found = <LibraryElement>{};
  void visit(LibraryElement next) {
    if (!isOwn(next) || !found.add(next)) {
      return;
    }
    next.exportedLibraries.forEach(visit);
    for (final fragment in next.fragments) {
      fragment.importedLibraries.forEach(visit);
    }
  }

  visit(library);
  return found;
}
