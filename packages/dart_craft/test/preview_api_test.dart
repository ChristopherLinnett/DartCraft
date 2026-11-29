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
    'PreviewStatus(PreviewState state, {CraftException? error})',
    'PreviewState state',
    'CraftException? error',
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
  'PreviewPlayback': [
    'PreviewPlayback({required PreviewSource source, required int startMicros, '
        'required double from, required double framesPerSecond, double? until, '
        'double rate = 1, bool loop = false})',
    'PreviewSource source',
    'int startMicros',
    'double from',
    'double? until',
    'double rate',
    'double framesPerSecond',
    'bool loop',
    'double timeAt(int micros)',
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
    'ValueListenable<PreviewShown?> get shown',
    'ValueListenable<PreviewStats> get stats',
  ],
  'PreviewController': [
    'PreviewHandle handle',
    'static Future<PreviewController> create(CraftEngine engine, '
        '{required Size pixelSize})',
    'Future<PreviewShown?> show(PreviewSource source, '
        '{required double seconds})',
    'Future<PreviewPlayback> play(PreviewSource source, {required double from, '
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
