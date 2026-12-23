import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/public_api.dart';

/// The preview API as it is recorded: each type, and every public member it has, as the analyzer displays one.
/// The value types' constructors and their `==`, `hashCode` and `toString` are this package's own additions to
/// the record, for an app that makes or compares one in its own tests; nothing recorded is renamed or left out.
const _recorded = {
  'PreviewSource': ['PreviewSource(Uint8List params)', 'Uint8List params'],
  'PreviewState': [
    'PreviewState()',
    'static PreviewState starting',
    'static PreviewState ready',
    'static PreviewState lost',
    'static PreviewState unavailable',
    'static PreviewState disposed',
  ],
  'PreviewStatus': [
    'PreviewStatus(PreviewState state, {CraftException? error, PreviewFeed? feed})',
    'PreviewState state',
    'CraftException? error',
    'PreviewFeed? feed',
    'int get hashCode',
    'bool ==(Object other)',
    'String toString()',
  ],
  'PreviewFeed': [
    'PreviewFeed()',
    'static PreviewFeed frame',
    'static PreviewFeed gpu',
  ],
  'PreviewShown': [
    'PreviewShown({required PreviewSource source, required double seconds, '
        'required int presentedMicros})',
    'PreviewSource source',
    'double seconds',
    'int presentedMicros',
    'int get hashCode',
    'bool ==(Object other)',
    'String toString()',
  ],
  'PreviewPlay': ['PreviewSource source', 'Future<PreviewShown?> stop()'],
  'PreviewPlayback': [
    'PreviewPlayback({required PreviewSource source, required int startMicros, '
        'required double from, required double framesPerSecond, double? until, '
        'double rate = 1, bool loop = false, '
        'Future<PreviewShown?> Function()? stop})',
    'PreviewSource source',
    'int startMicros',
    'double from',
    'double? until',
    'double rate',
    'double framesPerSecond',
    'bool loop',
    'double timeAt(int micros)',
    'Future<PreviewShown?> stop()',
    'String toString()',
  ],
  'PreviewStats': [
    'PreviewStats({int drawn = 0, int replaced = 0, int late = 0, '
        'double renderMillis = 0})',
    'int drawn',
    'int replaced',
    'int late',
    'double renderMillis',
    'int get hashCode',
    'bool ==(Object other)',
    'String toString()',
  ],
  'PreviewHandle': [
    'int textureId',
    'PreviewFeed feed',
    'ValueListenable<Size> get pixelSize',
    'ValueListenable<PreviewStatus> get status',
    'ValueListenable<PreviewPlayback?> get playback',
    'ValueListenable<PreviewShown?> get shown',
    'ValueListenable<PreviewStats> get stats',
  ],
  'PreviewController': [
    'PreviewHandle handle',
    'static Future<PreviewController> create(CraftEngine engine, '
        '{required Size pixelSize})',
    'Future<PreviewShown?> show(PreviewSource source, '
        '{required double seconds})',
    'PreviewPlay play(PreviewSource source, {required double from, '
        'required double framesPerSecond, double rate = 1, double? until, '
        'bool loop = false, bool reportShown = true})',
    'Future<PreviewShown?> stop()',
    'Future<PreviewShown?> currentShown()',
    'Future<void> setPixelSize(Size pixelSize)',
    'Future<void> dispose()',
  ],
};

/// Where Flutter keeps what draws: a type from any of these is a widget, a render object or a platform view.
const _drawingLibraries = [
  'package:flutter/widgets.dart',
  'package:flutter/material.dart',
  'package:flutter/cupertino.dart',
  'package:flutter/rendering.dart',
  'package:flutter/src/widgets/',
  'package:flutter/src/material/',
  'package:flutter/src/cupertino/',
  'package:flutter/src/rendering/',
  'package:flutter/src/services/platform_views.dart',
];

bool _draws(LibraryElement library) =>
    _drawingLibraries.any('${library.uri}'.startsWith);

/// What draws among what [library] exports or reaches, one line for each: a type whose supertypes include one of
/// Flutter's drawing libraries', and a library of the package that imports one of them.
List<String> _drawingIn(LibraryElement library) => [
  for (final MapEntry(key: name, value: element)
      in library.exportNamespace.definedNames2.entries)
    if (element is InterfaceElement)
      for (final supertype in element.allSupertypes)
        if (_draws(supertype.element.library))
          '$name is a ${supertype.element.name}',
  for (final own in ownLibraries(library))
    for (final fragment in own.fragments)
      for (final imported in fragment.importedLibraries)
        if (_draws(imported)) '${own.uri} imports ${imported.uri}',
];

/// An issue or a pull request as GitHub links one in text: `#` and its number after a repository's name
/// (`name#12`, `owner/name#12`) or standing alone (`#12`). After a slash it is an engine's path
/// (`effects/#1`), which names none.
final _namedIssue = RegExp(r'(?:\b[A-Za-z][\w.-]*|(?<![^\s(\[]))#\d+\b');

/// Each issue or pull request [doc] names, one line for each, with the [name] of what it documents.
Iterable<String> _issuesIn(String? doc, String name) =>
    _namedIssue.allMatches(doc ?? '').map((found) => '$name names ${found[0]}');

/// Each issue or pull request the docs of [element], named [name], and of every element it declares name.
List<String> _issuesNamedIn(Element element, String name) => [
  ..._issuesIn(element.documentationComment, name),
  for (final child in element.children)
    ..._issuesNamedIn(child, '$name.${child.displayName}'),
];

/// Each issue or pull request named by the doc of [library] itself, by its file's name, and by the docs of
/// everything it exports.
List<String> _issuesNamedBy(LibraryElement library) => [
  ..._issuesIn(library.documentationComment, library.uri.pathSegments.last),
  for (final element in library.exportNamespace.definedNames2.values)
    ..._issuesNamedIn(element, element.displayName),
];

void main() {
  late LibraryElement library;
  late LibraryElement testing;
  late Map<String, Element> api;

  // Resolved once and read after: the elements outlive the session that made them.
  setUpAll(() async {
    library = await resolvedLibrary('lib/dart_craft.dart', (found) => found);
    testing = await resolvedLibrary('lib/testing.dart', (found) => found);
    api = library.exportNamespace.definedNames2;
  });

  Iterable<InterfaceElement> previewTypes() => [
    for (final element in api.values)
      if (element is InterfaceElement &&
          '${element.library.uri}' == 'package:dart_craft/src/preview.dart')
        element,
  ];

  test('the preview is the recorded types and no others', () {
    expect({
      for (final type in previewTypes()) type.name,
    }, _recorded.keys.toSet());
  });

  test('every recorded type has its recorded members and no others', () {
    for (final MapEntry(key: name, value: members) in _recorded.entries) {
      expect(
        membersOf(api[name]! as InterfaceElement),
        unorderedEquals(members),
        reason: name,
      );
    }
  });

  test('no member of the preview names a Duration: a composition time is '
      'seconds in a double, and a moment is microseconds in an int', () {
    for (final type in previewTypes()) {
      expect([
        for (final named in typesNamedBy(type))
          if (named is InterfaceType && named.element.name == 'Duration')
            '${type.name} names a Duration',
      ], isEmpty);
    }
  });

  test('the package exports no widget and no platform view, and none of its '
      'libraries imports where Flutter keeps them', () {
    expect(_drawingIn(library), isEmpty);
    expect(_drawingIn(testing), isEmpty);
  });

  // A comment says why the code is as it is, and never names an issue or a pull request: a doc that waits on one
  // describes what the code will do once it lands, not what it does.
  test('no doc of the public libraries, or of what they export, names an '
      'issue or a pull request', () {
    expect([..._issuesNamedBy(library), ..._issuesNamedBy(testing)], isEmpty);
  });

  test('an issue a doc names is found, by its repository or alone, and an '
      'engine\'s path is none', () async {
    expect(
      await resolvedLibrary('test/support/issue_in_doc.dart', _issuesNamedBy),
      [
        'issue_in_doc.dart names #5',
        'Waiting names parent#12',
        'Waiting names #34',
        'Waiting.counted names name#56',
      ],
    );
  });

  test('a library with a widget of its own is found, by the widget and by '
      'the import', () async {
    final found = await resolvedLibrary(
      'test/support/a_widget_export.dart',
      _drawingIn,
    );
    expect(found, hasLength(3));
    expect(found.sublist(0, 2), [
      'OwnWidget is a StatelessWidget',
      'OwnWidget is a Widget',
    ]);
    expect(found.last, endsWith(' imports package:flutter/widgets.dart'));
  });
}
