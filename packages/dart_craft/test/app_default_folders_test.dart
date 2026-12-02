// The folders the host answers for itself, as an app asks them through `Folders.appDefault` and a stand-in host
// answers them: what the call gives back, and that it answers by asking and nothing else.

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late StandInHost host;

  setUp(() {
    host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
  });

  // Folders a test gives the stand-in to resolve, with a value in every field it has, the two that can be
  // absent included.
  final given = Folders(
    container: '/given',
    bundle: '/given/App.app',
    config: '/given/config',
    cache: '/given/cache',
    models: '/given/models',
    staged: '/given/staged',
    plugins: '/given/plug-ins',
    fonts: const ['/given/fonts/open', '/given/fonts/closed'],
  );

  group('Folders.appDefault:', () {
    test('answers the very folders the host resolved for itself', () async {
      host.onDefaultFolders(() => given);
      expect(await Folders.appDefault(), given);
    });

    test(
      'answers absent fields absent and an empty list empty, as they were',
      () async {
        final bare = Folders(
          container: '/bare',
          config: '/bare/config',
          cache: '/bare/cache',
          models: '/bare/models',
          staged: '/bare/staged',
          fonts: const [],
        );
        host.onDefaultFolders(() => bare);
        final answered = await Folders.appDefault();
        expect(answered, bare);
        expect(answered.bundle, isNull);
        expect(answered.plugins, isNull);
        expect(answered.fonts, isEmpty);
      },
    );

    test(
      'answers a whole a start takes: a start named the answer takes it',
      () async {
        host.onDefaultFolders(() => given);
        final answered = await Folders.appDefault();
        host
          ..onStart((_) => 5)
          ..onShutDown((_) {});
        final engine = await CraftEngine.start('stand-in', folders: answered);
        addTearDown(engine.shutDown);
        expect(host.starts.single.folders, answered);
      },
    );

    test(
      'starts nothing to answer: one call crosses, and nothing else',
      () async {
        host.onDefaultFolders(() => given);
        host.onStart((_) => 5);
        expect(await Folders.appDefault(), given);
        expect(host.starts, isEmpty);
        expect(
          [for (final (name, _) in host.calls) name],
          ['appDefaultFolders'],
        );
      },
    );
  });
}
