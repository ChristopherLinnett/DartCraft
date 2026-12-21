// The state layer and the controllers name the engine's tools and its commands by the constants
// the generator writes, and by nothing else: no file of theirs spells a name one of those
// constants holds.

import 'dart:io';

import 'package:effects_dart/src/generated/engine_command_ids.dart';
import 'package:effects_dart/src/generated/engine_tools.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/hand_written_names.dart';
import '../support/workbench.dart';

/// The folders held to the generated names, each with the library of it that names the engine
/// most, which the search must have read to have found nothing where there is something.
const Map<String, String> heldFolders = <String, String>{
  'lib/src/state': 'document_reads.dart',
  controllersFolder: 'inspector_controller.dart',
};

void main() {
  // Every name, a tool of one plain word among them. The check of every hand-written file leaves
  // such a tool to review, since a string equal to it may be a reply's key; the state layer and the
  // controllers read no key spelled as one, so here a string equal to any name is that name
  // written by hand.
  final Set<String> names = <String>{
    ...EngineTools.all,
    ...EngineCommandIds.all,
  };

  for (final MapEntry<String, String> held in heldFolders.entries) {
    final String folder = held.key;
    test('no file under $folder/ spells an engine name a generated constant '
        'holds, a tool of one plain word included', () {
      final Map<String, Set<String>> found = <String, Set<String>>{};
      final List<String> read = <String>[];
      for (final FileSystemEntity entity in Directory(
        folder,
      ).listSync(recursive: true)) {
        if (entity is File && entity.path.endsWith('.dart')) {
          read.add(entity.path);
          final Set<String> named = literalsIn(entity.readAsStringSync())
              .intersection(names);
          if (named.isNotEmpty) {
            found[entity.path] = named;
          }
        }
      }
      expect(found, isEmpty);
      // The search read the library that names them, so it found nothing where there is
      // something.
      expect(read, contains('$folder/${held.value}'));
    });
  }

  test('the check sees a name written by hand, a plain word too', () {
    expect(names, containsAll(<String>['history', 'get_state', 'jobs.list']));
    expect(
      literalsIn('''
String get tool => 'history';
const Map<String, Object?> arguments = <String, Object?>{'id': 'jobs.list'};
''').intersection(names),
      <String>{'history', 'jobs.list'},
    );
  });
}
