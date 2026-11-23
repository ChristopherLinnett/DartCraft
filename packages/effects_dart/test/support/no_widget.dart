// What "no widget" is held to, for every folder of the package that must hold none: which libraries a
// source may import, and whether a type the package exports from a folder is a view.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'exported_names.dart';
import 'workbench.dart';

/// The libraries of Flutter a source of a folder that holds no widget may import: the two below
/// every widget that such a folder needs, a listenable and a frame.
const Set<String> allowedOfFlutter = <String>{
  'package:flutter/foundation.dart',
  'package:flutter/scheduler.dart',
};

/// The folders of Flutter a type that draws or lays out comes from: its widgets and everything
/// built on them, and the render objects under them.
const List<String> viewLibraries = <String>[
  'package:flutter/src/widgets/',
  'package:flutter/src/material/',
  'package:flutter/src/cupertino/',
  'package:flutter/src/rendering/',
];

/// Why a source of a folder that holds no widget may not import [uri], or `null` when it may.
///
/// A relative import is followed instead, and held to the same rule. An import of this package by
/// its name would escape that, so it is refused: a source under `lib/` names its own package's
/// files by their relative path.
String? refused(String uri) {
  if (!uri.contains(':') || uri.startsWith('dart:')) {
    return null;
  }
  if (uri.startsWith('package:dart_craft/') || allowedOfFlutter.contains(uri)) {
    return null;
  }
  if (uri.startsWith('package:flutter/')) {
    return 'a library of Flutter that is neither its foundation nor its '
        'scheduler: this folder holds no widget and draws nothing';
  }
  if (uri.startsWith('package:effects_dart/')) {
    return 'this package by its name, which the check cannot follow: a source '
        'names its own package\'s files by a relative path';
  }
  return 'a package this folder is not built on';
}

/// The Dart sources of [folder], from the repository's root.
List<String> sourcesOf(String folder) => <String>[
  for (final FileSystemEntity entity in Directory(
    p.join(repositoryRoot.path, folder),
  ).listSync(recursive: true))
    if (entity is File && entity.path.endsWith('.dart'))
      p.relative(entity.path, from: repositoryRoot.path),
]..sort();

/// The imports, exports and parts of [source] that are refused, each with why.
Map<String, String> refusedDirectives(String source) => <String, String>{
  for (final Directive directive in parseString(
    content: File(p.join(repositoryRoot.path, source)).readAsStringSync(),
  ).unit.directives)
    if (directive is UriBasedDirective)
      if (directive.uri.stringValue case final String uri)
        if (refused(uri) case final String why) uri: why,
};

/// What the package exports from [folder] that is a widget, a widget's state or element, or a render
/// object, by name, each with the types above it that make it one.
Future<Map<String, List<String>>> viewsExportedFrom(String folder) async {
  final Map<String, Element> exported = await exportedNames();
  final String path = p.join(repositoryRoot.absolute.path, folder);
  return <String, List<String>>{
    for (final MapEntry<String, Element> entry in exported.entries)
      if (entry.value.library?.firstFragment.source.fullName
          case final String library when p.isWithin(path, library))
        if (entry.value case final InterfaceElement type)
          if (<String>[
                for (final InterfaceType above in type.allSupertypes)
                  if (viewLibraries.any(
                    above.element.library.uri.toString().startsWith,
                  ))
                    '${above.element.name} of ${above.element.library.uri}',
              ]
              case final List<String> found when found.isNotEmpty)
            entry.key: found,
  };
}

/// The names the package exports from [folder].
Future<Set<String>> namesExportedFrom(String folder) async {
  final Map<String, Element> exported = await exportedNames();
  final String path = p.join(repositoryRoot.absolute.path, folder);
  return <String>{
    for (final MapEntry<String, Element> entry in exported.entries)
      if (entry.value.library?.firstFragment.source.fullName
          case final String library when p.isWithin(path, library))
        entry.key,
  };
}

/// Fails unless no source [sources] reach, through relative imports, imports a library with a widget
/// in it.
void expectNoWidgetLibraryReached(List<String> sources) {
  final Set<String> reached = sourceClosure(sources);
  expect(<String, Map<String, String>>{
    for (final String source in reached)
      if (refusedDirectives(source) case final Map<String, String> found
          when found.isNotEmpty)
        source: found,
  }, isEmpty);
}
