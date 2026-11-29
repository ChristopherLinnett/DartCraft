// The example is built on the package's public library and Flutter alone, and each part of its
// editor lives in a folder of its own, so the issues that build the later parts never meet in a
// file.

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/editor_imports.dart';

void main() {
  test('every source of the example imports only what it is built on, and each '
      'part of its editor only its own folder and the shared one', () {
    expect(
      exampleSources(),
      containsAll(<String>[
        'example/lib/main.dart',
        'example/lib/editor_main.dart',
        'example/lib/editor/editor_app.dart',
        'example/lib/editor/common/project_session.dart',
        'example/lib/editor/shell/workspace_screen.dart',
        'example/lib/editor/projects/projects_screen.dart',
      ]),
    );
    expect(refusedExampleImports(), isEmpty);
  });

  test('every part of the editor is put together with the others: the '
      'workspace lists its one file, and the app shows the projects', () {
    expect(
      <String>[
        for (final String uri in urisOfFile('$editorFolder/$partsFile'))
          p.posix.normalize(
            p.posix.join(p.posix.dirname('$editorFolder/$partsFile'), uri),
          ),
      ],
      unorderedEquals(<String>[
        '$editorFolder/$commonFolder/editor_part.dart',
        for (final String part in partFolders().difference(<String>{
          'projects',
        }))
          '$editorFolder/$part/${part}_part.dart',
      ]),
    );
    expect(
      urisOfFile('$editorFolder/editor_app.dart'),
      contains('projects/projects_screen.dart'),
    );
    expect(
      partFolders(),
      containsAll(<String>[
        'projects',
        'media',
        'text',
        'preview',
        'timeline',
        'inspector',
        'history',
        'export',
      ]),
    );
  });

  test('a library the example is not built on is refused', () {
    for (final String uri in <String>[
      'package:dart_craft/dart_craft.dart',
      'package:effects_dart/src/effects_engine.dart',
      'package:flutter/src/widgets/framework.dart',
      'package:path/path.dart',
      'package:effects_dart_example/main.dart',
      'file:///tmp/anything.dart',
    ]) {
      expect(importRefusal(uri), isNotNull, reason: uri);
    }
    for (final String uri in <String>[
      'dart:io',
      'package:flutter/services.dart',
      'package:material_ui/material_ui.dart',
      'package:effects_dart/effects_dart.dart',
    ]) {
      expect(importRefusal(uri), isNull, reason: uri);
    }
  });

  test('an import that reaches another part is refused, whichever folder the '
      'part is in', () {
    void holds(String source, Map<String, String?> refusals) =>
        refusals.forEach((String uri, String? why) {
          expect(
            relativeRefusal('$exampleFolder/$source', uri),
            why,
            reason: '$source imports $uri',
          );
        });

    const String anotherPart =
        'the folder media, which is neither its own nor the shared one';
    const String root =
        'a file of the editor\'s root, which puts the parts together';
    // The rule is of every folder, one no list could hold yet among them.
    for (final String part in <String>['timeline', 'added_later']) {
      holds('editor/$part/${part}_part.dart', <String, String?>{
        '../media/media_part.dart': anotherPart,
        '../shell/parts.dart':
            'the folder shell, which is neither its own nor the shared one',
        '../editor_app.dart': root,
        '../../tour.dart': 'a file outside the editor',
        '../../../tool/hot_restart.dart':
            'a file outside the example\'s sources',
        '../common/editor_part.dart': null,
        'row.dart': null,
        'rows/row.dart': null,
      });
    }
    holds('editor/timeline/rows/row.dart', <String, String?>{
      '../../media/media_part.dart': anotherPart,
      '../timeline_part.dart': null,
      '../../common/editor_part.dart': null,
    });
    holds('editor/common/editor_part.dart', <String, String?>{
      '../media/media_part.dart': anotherPart,
      '../editor_app.dart': root,
      'project_session.dart': null,
    });
    holds('editor/shell/parts.dart', <String, String?>{
      '../media/media_part.dart': null,
      '../../tour.dart': 'a file outside the editor',
    });
    holds('editor/editor_app.dart', <String, String?>{
      'projects/projects_screen.dart': null,
      '../tour.dart': 'a file outside the editor',
    });
    holds('editor_main.dart', <String, String?>{
      'editor/editor_app.dart': null,
      '../tool/hot_restart.dart': 'a file outside the example\'s sources',
    });
  });

  test('what a source names is read from each of its directives, the choices '
      'of a conditional one among them', () {
    expect(
      urisOf('''
import 'a.dart';
import 'b.dart' if (dart.library.io) 'c.dart' if (dart.library.ffi) 'd.dart';
export 'e.dart' if (dart.library.io) 'f.dart';
import '../me' 'dia/g.dart' show Nothing;
part 'h.dart';
'''),
      <String>[
        'a.dart',
        'b.dart',
        'c.dart',
        'd.dart',
        'e.dart',
        'f.dart',
        '../media/g.dart',
        'h.dart',
      ],
    );
  });
}
