// The folders the host answers for itself, on a device against the real host: that what `Folders.appDefault`
// answers is the very folders that host starts in, whole, and that answering neither starts nor creates.

import 'dart:io';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';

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

  /// The folders the host answers for itself.
  Future<Folders> appDefault() =>
      answered(Folders.appDefault(), 'the app\'s default folders');

  /// A stand-in engine started in [folders], or the host's own when none are named, which ends with
  /// the test.
  Future<CraftEngine> start({Folders? folders}) => made(
    CraftEngine.start(standInNoun, folders: folders),
    'the stand-in engine start',
    end: (held) => held.shutDown(),
  );

  /// The folders [engine] read back its start from.
  Future<Object?> startFolders(CraftEngine engine) => answered(
    engine.request('startFolders', {}),
    'the folders the engine started in',
  );

  boundedTest(
    'a start named the answer starts the engine in exactly those folders',
    () async {
      final defaults = await appDefault();
      final engine = await start(folders: defaults);
      expect(await startFolders(engine), wholeOf(defaults));
    },
  );

  boundedTest(
    'a start naming no folders reads the very folders the call answered',
    () async {
      final defaults = await appDefault();
      final engine = await start();
      expect(await startFolders(engine), wholeOf(defaults));
    },
  );

  boundedTest('a start from the answer with a font folder added keeps the rest and adds that one', () async {
    final defaults = await appDefault();
    final fonts = Directory(
      '${defaults.staged}${Platform.pathSeparator}extra-fonts',
    )..createSync(recursive: true);
    addTearDown(() => fonts.deleteSync(recursive: true));
    final withFont = Folders(
      container: defaults.container,
      bundle: defaults.bundle,
      config: defaults.config,
      cache: defaults.cache,
      models: defaults.models,
      staged: defaults.staged,
      plugins: defaults.plugins,
      fonts: [...defaults.fonts, fonts.path],
    );
    final engine = await start(folders: withFont);
    expect(await startFolders(engine), wholeOf(withFont));
  });

  boundedTest(
    'a file the engine makes of a name lands inside the answered config folder',
    () async {
      final defaults = await appDefault();
      final engine = await start();
      final note =
          (await made(
                engine.request('makeFile', {'name': 'note.txt'}),
                'the file the engine made of a name',
                end: (made) =>
                    File((made! as Map<String, Object?>)['path']! as String)
                        .deleteSync(),
              ))!
              as Map<String, Object?>;
      // iOS answers its folders with a trailing separator, Android without: the folder is the same.
      final config = defaults.config.endsWith(Platform.pathSeparator)
          ? defaults.config.substring(
              0,
              defaults.config.length - Platform.pathSeparator.length,
            )
          : defaults.config;
      expect(note['path'], '$config${Platform.pathSeparator}note.txt');
      expect(File(note['path']! as String).readAsStringSync(), 'made\n');
      // A name already there is refused, not overwritten: an engine's making is a making anew, and
      // the refusal is the engine's ordinary kind for a name it cannot take.
      await expectLater(
        answered(
          engine.request('makeFile', {'name': 'note.txt'}),
          'the second making of the same name, refused',
        ),
        throwsA(isA<InvalidParamsException>()),
      );
    },
  );

  boundedTest('answering starts nothing and creates nothing', () async {
    final first = await appDefault();
    final paths = [
      first.container,
      first.config,
      first.cache,
      first.models,
      first.staged,
    ];
    // What the bridge answers of the engines running, before and after the call: the call starts
    // nothing, and every earlier test ends its engine in its own teardown.
    expect(
      await answered(CraftEngine.running(), 'the engines running before'),
      isEmpty,
    );
    final before = listings(paths);
    final again = await appDefault();
    expect(again, first);
    expect(listings(paths), before);
    expect(
      await answered(CraftEngine.running(), 'the engines running after'),
      isEmpty,
    );
  });
}
