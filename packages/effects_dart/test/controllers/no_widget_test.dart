// A controller holds no UI: nothing the controllers' folder is made of imports a library with a
// widget in it, and nothing the package exports from that folder is a widget.

import 'package:flutter_test/flutter_test.dart';

import '../support/no_widget.dart';
import '../support/workbench.dart';

/// The folder of the controllers, from the repository's root.
const String controllersFolder = 'lib/src/controllers';

void main() {
  test('nothing a controller is made of imports a library with a widget in it: '
      'neither the folder\'s sources nor any source they reach', () {
    final List<String> sources = sourcesOf(controllersFolder);
    expect(
      sources,
      containsAll(<String>[
        '$controllersFolder/timeline_controller.dart',
        '$controllersFolder/inspector_controller.dart',
        '$controllersFolder/document_gesture.dart',
        '$controllersFolder/frame_pacer.dart',
        '$controllersFolder/export_controller.dart',
      ]),
    );
    expect(
      sourceClosure(sources),
      contains('lib/src/state/effects_document.dart'),
      reason: 'the search follows what the folder imports',
    );
    expectNoWidgetLibraryReached(sources);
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
    expect(
      await namesExportedFrom(controllersFolder),
      containsAll(<String>[
        'TimelineController',
        'InspectorController',
        'DocumentController',
        'DocumentGesture',
        'FramePacer',
        'ExportController',
      ]),
    );
    expect(await viewsExportedFrom(controllersFolder), isEmpty);
  });
}
