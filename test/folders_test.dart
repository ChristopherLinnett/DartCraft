import 'package:dart_craft/dart_craft.dart';
import 'package:flutter_test/flutter_test.dart';

/// The layout one app would name: the container holds every working folder, the bundle is the
/// unpacked assets, and two font folders come after the system's own.
Folders named({
  String container = '/sandbox',
  String? bundle = '/sandbox/assets',
  String config = '/sandbox/config',
  String cache = '/sandbox/cache',
  String models = '/sandbox/models',
  String staged = '/sandbox/staged',
  String? plugins,
  List<String> fonts = const <String>['/fonts/one'],
}) => Folders(
  container: container,
  bundle: bundle,
  config: config,
  cache: cache,
  models: models,
  staged: staged,
  plugins: plugins,
  fonts: fonts,
);

void main() {
  group('the folders an engine starts in', () {
    test(
      'name the one container, the read-only folder, and the working folders',
      () {
        final Folders folders = named();
        expect(folders.container, '/sandbox');
        expect(folders.bundle, '/sandbox/assets');
        expect(folders.config, '/sandbox/config');
        expect(folders.cache, '/sandbox/cache');
        expect(folders.models, '/sandbox/models');
        expect(folders.staged, '/sandbox/staged');
        expect(folders.fonts, <String>['/fonts/one']);
      },
    );

    test('the bundle and the plug-ins are there only where they exist', () {
      final Folders bare = Folders(
        container: '/sandbox',
        config: '/sandbox/config',
        cache: '/sandbox/cache',
        models: '/sandbox/models',
        staged: '/sandbox/staged',
        fonts: <String>[],
      );
      expect(bare.bundle, isNull);
      expect(bare.plugins, isNull);
      expect(bare.fonts, isEmpty);
    });

    test('the same folders are the same value, the font folders included', () {
      expect(named(), named());
      expect(named().hashCode, named().hashCode);
      expect(named(), isNot(named(fonts: <String>['/fonts/other'])));
      expect(named(), isNot(named(fonts: <String>[])));
      expect(
        named(fonts: <String>['/a', '/b']),
        named(fonts: <String>['/a', '/b']),
      );
      expect(
        named(fonts: <String>['/a', '/b']),
        isNot(named(fonts: <String>['/b', '/a'])),
      );
      expect(
        named(fonts: <String>['/a', '/b']).hashCode,
        named(fonts: <String>['/a', '/b']).hashCode,
      );
      expect(
        named(fonts: <String>['/a', '/b']).hashCode,
        isNot(named(fonts: <String>['/a', '/c']).hashCode),
      );
    });

    test('one folder moved is not the same folders, whichever it is', () {
      final Folders home = named();
      for (final Folders moved in <Folders>[
        named(container: '/elsewhere'),
        named(bundle: null),
        named(bundle: '/sandbox/moved'),
        named(config: '/sandbox/config2'),
        named(cache: '/sandbox/cache2'),
        named(models: '/sandbox/models2'),
        named(staged: '/sandbox/staged2'),
        named(plugins: '/sandbox/plugins'),
        named(fonts: <String>['/fonts/other']),
      ]) {
        expect(home, isNot(moved));
        expect(home.hashCode, isNot(moved.hashCode));
      }
    });
  });
}
