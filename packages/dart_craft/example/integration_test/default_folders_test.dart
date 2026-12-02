// The folders the host answers for itself, on a device against the real host: that what `Folders.appDefault`
// answers is the very folders that host starts in, whole, and that answering neither starts nor creates.

import 'dart:io';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// This answer as one whole, in the shape a start takes it: what an engine reads back its start from.
Map<String, Object?> wholeOf(Folders folders) => {
  'container': folders.container,
  'bundle': folders.bundle,
  'config': folders.config,
  'cache': folders.cache,
  'models': folders.models,
  'staged': folders.staged,
  'plugins': folders.plugins,
  'fonts': folders.fonts,
};

/// What each folder of [paths] holds, by name, and `null` where it is no folder at all: what a call
/// must not change is recorded as it is — a missing folder kept apart from an empty one — so a call
/// that makes a missing folder shows as a change, and one that leaves an empty folder alone does not.
Map<String, List<String>?> listings(List<String> paths) => {
  for (final path in paths)
    path: Directory(path).existsSync()
        ? (Directory(path)
              .listSync()
              .map(
                (entry) => entry.uri.pathSegments
                    .where((segment) => segment.isNotEmpty)
                    .last,
              )
              .toList()
            ..sort())
        : null,
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a start named the answer starts the engine in exactly those folders',
    () async {
      final answered = await Folders.appDefault();
      final engine = await CraftEngine.start(standInNoun, folders: answered);
      addTearDown(engine.shutDown);
      expect(await engine.request('startFolders', {}), wholeOf(answered));
    },
  );

  test(
    'a start naming no folders reads the very folders the call answered',
    () async {
      final answered = await Folders.appDefault();
      final engine = await CraftEngine.start(standInNoun);
      addTearDown(engine.shutDown);
      expect(await engine.request('startFolders', {}), wholeOf(answered));
    },
  );

  test('a start from the answer with a font folder added keeps the rest and adds that one', () async {
    final answered = await Folders.appDefault();
    final fonts = Directory(
      '${answered.staged}${Platform.pathSeparator}extra-fonts',
    )..createSync(recursive: true);
    addTearDown(() => fonts.deleteSync(recursive: true));
    final withFont = Folders(
      container: answered.container,
      bundle: answered.bundle,
      config: answered.config,
      cache: answered.cache,
      models: answered.models,
      staged: answered.staged,
      plugins: answered.plugins,
      fonts: [...answered.fonts, fonts.path],
    );
    final engine = await CraftEngine.start(standInNoun, folders: withFont);
    addTearDown(engine.shutDown);
    expect(await engine.request('startFolders', {}), wholeOf(withFont));
  });

  test(
    'a file the engine makes of a name lands inside the answered config folder',
    () async {
      final answered = await Folders.appDefault();
      final engine = await CraftEngine.start(standInNoun);
      addTearDown(engine.shutDown);
      final made =
          (await engine.request('makeFile', {'name': 'note.txt'}))!
              as Map<String, Object?>;
      addTearDown(() => File(made['path']! as String).deleteSync());
      // iOS answers its folders with a trailing separator, Android without: the folder is the same.
      final config = answered.config.endsWith(Platform.pathSeparator)
          ? answered.config.substring(
              0,
              answered.config.length - Platform.pathSeparator.length,
            )
          : answered.config;
      expect(made['path'], '$config${Platform.pathSeparator}note.txt');
      expect(File(made['path']! as String).readAsStringSync(), 'made\n');
      // A name already there is refused, not overwritten: an engine's making is a making anew, and
      // the refusal is the engine's ordinary kind for a name it cannot take.
      await expectLater(
        engine.request('makeFile', {'name': 'note.txt'}),
        throwsA(isA<InvalidParamsException>()),
      );
    },
  );

  test('answering starts nothing and creates nothing', () async {
    final first = await Folders.appDefault();
    final paths = [
      first.container,
      first.config,
      first.cache,
      first.models,
      first.staged,
    ];
    // What the bridge answers of the engines running, before and after the call: the call starts
    // nothing, and every earlier test ends its engine in its own teardown.
    expect(await CraftEngine.running(), isEmpty);
    final before = listings(paths);
    final again = await Folders.appDefault();
    expect(again, first);
    expect(listings(paths), before);
    expect(await CraftEngine.running(), isEmpty);
  });
}
