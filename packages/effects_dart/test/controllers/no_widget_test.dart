// A controller holds no UI: nothing the controllers' folder is made of imports a library with a
// widget in it, and nothing the package exports from that folder is a widget.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/exported_names.dart';
import '../support/workbench.dart';

/// The folder of the controllers, from the repository's root.
const String controllersFolder = 'lib/src/controllers';

/// The libraries of Flutter a controller's source may import: the two below every widget that a
/// controller needs, a listenable and a frame.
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

/// Why a controller's source may not import [uri], or `null` when it may.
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
        'scheduler: a controller is no widget and draws nothing';
  }
  if (uri.startsWith('package:effects_dart/')) {
    return 'this package by its name, which the check cannot follow: a source '
        'names its own package\'s files by a relative path';
  }
  return 'a package the controllers are not built on';
}

/// The Dart sources of the controllers' folder, from the repository's root.
List<String> controllerSources() => <String>[
  for (final FileSystemEntity entity in Directory(
    p.join(repositoryRoot.path, controllersFolder),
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

void main() {
  test('nothing a controller is made of imports a library with a widget in it: '
      'neither the folder\'s sources nor any source they reach', () {
    final List<String> sources = controllerSources();
    expect(
      sources,
      containsAll(<String>[
        '$controllersFolder/timeline_controller.dart',
        '$controllersFolder/inspector_controller.dart',
        '$controllersFolder/document_gesture.dart',
        '$controllersFolder/frame_pacer.dart',
      ]),
    );
    final Set<String> reached = sourceClosure(sources);
    expect(
      reached,
      contains('lib/src/state/effects_document.dart'),
      reason: 'the search follows what the folder imports',
    );
    expect(<String, Map<String, String>>{
      for (final String source in reached)
        if (refusedDirectives(source) case final Map<String, String> found
            when found.isNotEmpty)
          source: found,
    }, isEmpty);
  });

  test('the check refuses every library of Flutter with a widget in it, by any '
      'path, and any package the controllers are not built on', () {
    for (final String uri in <String>[
      'package:flutter/widgets.dart',
      'package:flutter/material.dart',
      'package:flutter/cupertino.dart',
      'package:flutter/rendering.dart',
      'package:flutter/painting.dart',
      'package:flutter/gestures.dart',
      'package:flutter/services.dart',
      'package:flutter/src/widgets/framework.dart',
      'package:effects_dart/effects_dart.dart',
      'package:flutter_test/flutter_test.dart',
    ]) {
      expect(refused(uri), isNotNull, reason: uri);
    }
    for (final String uri in <String>[
      'dart:async',
      'package:dart_craft/dart_craft.dart',
      'package:flutter/foundation.dart',
      'package:flutter/scheduler.dart',
      '../state/effects_document.dart',
      'frame_pacer.dart',
    ]) {
      expect(refused(uri), isNull, reason: uri);
    }
  });

  test('nothing the package exports from the controllers\' folder is a widget, '
      'a widget\'s state or element, or a render object', () async {
    final String root = repositoryRoot.absolute.path;
    final Map<String, Element> exported = await exportedNames();
    final String folder = p.join(root, controllersFolder);
    final Map<String, Element> ofControllers = <String, Element>{
      for (final MapEntry<String, Element> entry in exported.entries)
        if (entry.value.library?.firstFragment.source.fullName
            case final String path when p.isWithin(folder, path))
          entry.key: entry.value,
    };
    expect(
      ofControllers.keys,
      containsAll(<String>[
        'TimelineController',
        'InspectorController',
        'DocumentController',
        'DocumentGesture',
        'FramePacer',
      ]),
    );
    final Map<String, List<String>> views = <String, List<String>>{
      for (final MapEntry<String, Element> entry in ofControllers.entries)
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
    expect(views, isEmpty);
  });
}
