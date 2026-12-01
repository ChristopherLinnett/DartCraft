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

/// What each folder of [paths] holds, by name, or empty where it is no folder: what a call must not change.
Map<String, List<String>> listings(List<String> paths) => {
  for (final path in paths)
    path:
        (Directory(path).existsSync()
              ? Directory(path)
                    .listSync()
                    .map((entry) => entry.uri.pathSegments.last)
                    .toList()
              : <String>[])
          ..sort(),
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a start named the answer starts the engine in exactly those folders',
    () async {
      final answered = await Folders.appDefault();
      final engine = await CraftEngine.start(standInNoun, folders: answered);
      expect(await engine.request('startFolders', {}), wholeOf(answered));
      await engine.shutDown();
    },
  );

  test(
    'a start naming no folders reads the very folders the call answered',
    () async {
      final answered = await Folders.appDefault();
      final engine = await CraftEngine.start(standInNoun);
      expect(await engine.request('startFolders', {}), wholeOf(answered));
      await engine.shutDown();
    },
  );

  test('a start from the answer with a font folder added keeps the rest and adds that one', () async {
    final answered = await Folders.appDefault();
    final fonts = Directory(
      '${answered.staged}${Platform.pathSeparator}core28-fonts',
    )..createSync(recursive: true);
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
    expect(await engine.request('startFolders', {}), wholeOf(withFont));
    await engine.shutDown();
  });

  test(
    'a file the engine makes of a name lands inside the answered config folder',
    () async {
      final answered = await Folders.appDefault();
      final engine = await CraftEngine.start(standInNoun);
      final made =
          (await engine.request('makeFile', {'name': 'core28-note.txt'}))!
              as Map<String, Object?>;
      // iOS answers its folders with a trailing separator, Android without: the folder is the same.
      final config = answered.config.endsWith(Platform.pathSeparator)
          ? answered.config.substring(
              0,
              answered.config.length - Platform.pathSeparator.length,
            )
          : answered.config;
      expect(made['path'], '$config${Platform.pathSeparator}core28-note.txt');
      expect(File(made['path']! as String).readAsStringSync(), 'made\n');
      await engine.shutDown();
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
    final before = listings(paths);
    final again = await Folders.appDefault();
    expect(again, first);
    expect(listings(paths), before);
  });
}
