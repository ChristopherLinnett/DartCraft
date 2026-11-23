// The state layer names the engine's tools and its one command by the constants the generator
// writes, and by nothing else: no file of it spells a name one of those constants holds.

import 'dart:io';

import 'package:effects_dart/src/generated/engine_command_ids.dart';
import 'package:effects_dart/src/generated/engine_tools.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/hand_written_names.dart';

/// The folder of the state layer.
const String stateFolder = 'lib/src/state';

void main() {
  // Every name, a tool of one plain word among them. The check of every hand-written file leaves
  // such a tool to review, since a string equal to it may be a reply's key; the state layer reads no
  // key spelled as one, so here a string equal to any name is that name written by hand.
  final Set<String> names = <String>{
    ...EngineTools.all,
    ...EngineCommandIds.all,
  };

  test('no file under lib/src/state/ spells an engine name a generated '
      'constant holds, a tool of one plain word included', () {
    final Map<String, Set<String>> found = <String, Set<String>>{};
    final List<String> read = <String>[];
    for (final FileSystemEntity entity in Directory(
      stateFolder,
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
    // The search read the library that names them, so it found nothing where there is something.
    expect(read, contains('$stateFolder/document_reads.dart'));
  });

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
