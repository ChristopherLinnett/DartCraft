// What the example's sources may import, which is what keeps the example built on the public API
// and keeps each part of its editor in a folder of its own.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import 'workbench.dart';

/// The folder of the example's sources, from the package's root.
const String exampleFolder = 'example/lib';

/// The editor's folder, from the package's root.
const String editorFolder = '$exampleFolder/editor';

/// The folder every part may import: what the parts share.
const String commonFolder = 'common';

/// The folder that puts the parts together, as the files of the editor's root do.
const String shellFolder = 'shell';

/// The file of the shell that lists the parts of the workspace, from the editor's folder.
const String partsFile = '$shellFolder/parts.dart';

/// The libraries outside the package the example may import: its Material widgets and the package's
/// one public library, beside Flutter's own.
const Set<String> allowedPackages = <String>{
  'package:material_ui/material_ui.dart',
  'package:effects_dart/effects_dart.dart',
};

/// Why a source of the example may not import [uri], or `null` when it may. A relative import is
/// judged by [relativeRefusal].
String? importRefusal(String uri) {
  if (!uri.contains(':') || uri.startsWith('dart:')) return null;
  if (allowedPackages.contains(uri)) return null;
  if (uri.startsWith('package:flutter/') &&
      !uri.startsWith('package:flutter/src/')) {
    return null;
  }
  return 'a library the example is not built on: it takes only effects_dart\'s public '
      'library, Flutter and its Material widgets';
}

/// Why [source], a file of the example, may not import the relative [uri], or `null` when it may:
/// no source reaches a file outside the example's, a source of the editor none outside the
/// editor's, a file of a part none but its own folder's and the shared one's, and a shared file
/// none but the shared ones.
String? relativeRefusal(String source, String uri) {
  final String target = p.posix.normalize(
    p.posix.join(p.posix.dirname(source), uri),
  );
  if (!p.posix.isWithin(exampleFolder, target)) {
    return 'a file outside the example\'s sources';
  }
  if (!p.posix.isWithin(editorFolder, source)) return null;
  if (!p.posix.isWithin(editorFolder, target)) {
    return 'a file outside the editor';
  }
  final String own = _folderOf(source);
  if (own == shellFolder || own.isEmpty) return null;
  final String other = _folderOf(target);
  if (other == own || other == commonFolder) return null;
  return other.isEmpty
      ? 'a file of the editor\'s root, which puts the parts together'
      : 'the folder $other, which is neither its own nor the shared one';
}

/// The folder of the editor that [path], a file of it, lies in, and nothing for a file of its root.
String _folderOf(String path) {
  final List<String> parts = p.posix.split(
    p.posix.relative(path, from: editorFolder),
  );
  return parts.length < 2 ? '' : parts.first;
}

/// The Dart sources of the example, from the package's root.
List<String> exampleSources() => <String>[
  for (final FileSystemEntity entity in Directory(
    p.join(repositoryRoot.path, exampleFolder),
  ).listSync(recursive: true))
    if (entity is File && entity.path.endsWith('.dart'))
      p.posix.joinAll(
        p.split(p.relative(entity.path, from: repositoryRoot.path)),
      ),
]..sort();

/// The folders of the editor that are one part of it each: every one but those that hold what the
/// parts share and what puts them together. There is no list of them to keep, so a folder a later
/// part adds is held to the rules from its first file.
Set<String> partFolders() => <String>{
  for (final String source in exampleSources())
    if (p.posix.isWithin(editorFolder, source))
      if (_folderOf(source) case final String folder
          when folder.isNotEmpty &&
              folder != commonFolder &&
              folder != shellFolder)
        folder,
};

/// Everything the directives of [content], the text of a Dart source, name: what it imports,
/// exports and is made of, the choices of a conditional one among them.
List<String> urisOf(String content) => <String>[
  for (final Directive directive in parseString(
    content: content,
  ).unit.directives)
    if (directive is UriBasedDirective) ...<String>[
      ?directive.uri.stringValue,
      if (directive is NamespaceDirective)
        for (final Configuration choice in directive.configurations)
          ?choice.uri.stringValue,
    ],
];

/// What [source], a file of the package by its path from the package's root, names as [urisOf].
List<String> urisOfFile(String source) =>
    urisOf(File(p.join(repositoryRoot.path, source)).readAsStringSync());

/// Why [source] may not import [uri], relative or not, or `null` when it may.
String? refusalOf(String source, String uri) =>
    uri.contains(':') ? importRefusal(uri) : relativeRefusal(source, uri);

/// Every import of the example that is refused, by file and import, with why.
Map<String, String> refusedExampleImports() => <String, String>{
  for (final String source in exampleSources())
    for (final String uri in urisOfFile(source))
      if (refusalOf(source, uri) case final String why)
        '$source imports $uri': why,
};
