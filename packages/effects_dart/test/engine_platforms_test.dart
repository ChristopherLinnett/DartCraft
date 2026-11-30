// Where an engine starts and where it is refused: the platforms the plugin registers an engine on are the
// ones its manifest declares, and a start anywhere else is a typed failure that names where the app runs.

import 'dart:io';

import 'package:dart_craft/testing.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/engine_platforms.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'support/workbench.dart';

/// The sentence a start is refused with on each platform the plugin registers no engine on.
const Map<TargetPlatform, String> refusals = <TargetPlatform, String>{
  TargetPlatform.fuchsia: 'effects_dart registers no engine on Fuchsia: it starts one on Android and iOS',
  TargetPlatform.linux: 'effects_dart registers no engine on Linux: it starts one on Android and iOS',
  TargetPlatform.macOS: 'effects_dart registers no engine on macOS: it starts one on Android and iOS',
  TargetPlatform.windows: 'effects_dart registers no engine on Windows: it starts one on Android and iOS',
};

/// Runs [body] as an app on [platform] would, and puts the platform back.
Future<void> on(TargetPlatform platform, Future<void> Function() body) async {
  debugDefaultTargetPlatformOverride = platform;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

/// Matches the refusal of a start in [words], which are its sentence and its detail alike.
Matcher refusedIn(String words) => throwsA(
  isA<UnsupportedException>()
      .having((UnsupportedException e) => e.message, 'message', words)
      .having((UnsupportedException e) => e.detail, 'detail', words),
);

void main() {
  final TestWidgetsFlutterBinding binding =
      TestWidgetsFlutterBinding.ensureInitialized();

  test('the platforms an engine starts on are the ones the manifest declares '
      'the plugin for', () {
    final Object? pubspec = loadYaml(
      File(p.join(repositoryRoot.path, 'pubspec.yaml')).readAsStringSync(),
    );
    final Object? declared = switch (pubspec) {
      {'flutter': {'plugin': {'platforms': final YamlMap platforms}}} =>
        platforms.keys.toSet(),
      _ => null,
    };
    expect(declared, isNotNull, reason: 'the manifest declares no plugin');
    expect(<String>{
      for (final TargetPlatform platform in enginePlatforms)
        platform.name.toLowerCase(),
    }, declared);
  });

  test('every platform has its sentence here, or an engine', () {
    expect(<TargetPlatform>{
      ...refusals.keys,
      ...enginePlatforms,
    }, TargetPlatform.values.toSet());
    expect(refusals.keys.toSet().intersection(enginePlatforms), isEmpty);
  });

  group('a platform the plugin registers no engine on is named', () {
    for (final MapEntry<TargetPlatform, String> refusal in refusals.entries) {
      test('${refusal.key.name}, in exact words', () {
        expect(
          enginePlatformRefusal(web: false, platform: refusal.key),
          refusal.value,
        );
      });

      test('${refusal.key.name}: a start fails with them, through its '
          'future', () async {
        await on(refusal.key, () async {
          final Future<EffectsEngine> started = EffectsEngine.start();
          await expectLater(started, refusedIn(refusal.value));
        });
      });

      test('${refusal.key.name}: a document\'s start fails with them, '
          'through its future', () async {
        await on(refusal.key, () async {
          final Future<EffectsDocument> started = EffectsDocument.start();
          await expectLater(started, refusedIn(refusal.value));
        });
      });
    }

    test('a browser, whatever system it runs on, one an engine starts on '
        'among them', () {
      for (final TargetPlatform platform in TargetPlatform.values) {
        expect(
          enginePlatformRefusal(web: true, platform: platform),
          'effects_dart registers no engine on the web: it starts one on '
          'Android and iOS',
          reason: platform.name,
        );
      }
    });
  });

  group('a platform the plugin registers an engine on', () {
    for (final TargetPlatform platform in enginePlatforms) {
      test('${platform.name} is not refused', () {
        expect(enginePlatformRefusal(web: false, platform: platform), isNull);
      });

      // The host answers no start, as no native side does on this machine, and holds each that reaches it: the start
      // asked the core for an engine, and did not stop at the platform.
      test('${platform.name}: a start goes on to the core, whose failure is '
          'typed', () async {
        final StandInHost host = StandInHost()
          ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
        addTearDown(host.uninstall);
        await on(platform, () async {
          await expectLater(
            EffectsEngine.start(),
            throwsA(
              isA<InternalErrorException>().having(
                (InternalErrorException e) => e.message,
                'message',
                startsWith('channel-error: '),
              ),
            ),
          );
        });
        expect(host.starts, hasLength(1));
      });
    }
  });
}
