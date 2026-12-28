import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'test_tree.dart';

/// The heading the READMEs tell an app under how it takes the packages.
const _heading = 'Use it from GitHub';

/// The READMEs a newcomer meets: the repository's own and each package's.
const _readmes = [
  'README.md',
  'packages/dart_craft/README.md',
  'packages/effects_dart/README.md',
];

/// The section under [_heading] of [readme], as it is written, up to the next
/// heading of its level.
String _sectionOf(String readme) {
  final text = File(p.join(coreRepository().path, readme)).readAsStringSync();
  final start = text.indexOf('\n## $_heading\n');
  expect(start, isNonNegative, reason: '$readme has no "$_heading"');
  final end = text.indexOf('\n## ', start + 1);
  expect(end, isNonNegative, reason: '$readme ends in "$_heading"');
  return text.substring(start, end);
}

/// The lines the section gives an app's `pubspec.yaml`: its one yaml block.
String _manifestLines() {
  final blocks = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parse(_sectionOf(_readmes.first)).whereType<md.Element>();
  return [
    for (final block in blocks)
      if (block.children?.first
          case md.Element(tag: 'code', :final attributes, :final textContent)
          when attributes['class'] == 'language-yaml')
        textContent,
  ].single;
}

/// Each package the lines take, with what they say of where it is.
Map<String, YamlMap> _taken() {
  final lines = loadYaml(_manifestLines()) as YamlMap;
  expect(lines.keys, ['dependencies', 'dependency_overrides']);
  return {
    for (final section in lines.values.cast<YamlMap>())
      for (final MapEntry(:key, :value) in section.entries)
        key as String: (value as YamlMap)['git'] as YamlMap,
  };
}

void main() {
  test('every README tells it in the same words', () {
    for (final readme in _readmes.skip(1)) {
      expect(_sectionOf(readme), _sectionOf(_readmes.first), reason: readme);
    }
  });

  test('the lines take each published package from its own folder of the '
      'repository its manifest names, all at one commit', () {
    final root = coreRepository();
    final taken = _taken();
    expect(taken.keys, unorderedEquals(['dart_craft', 'effects_dart']));
    for (final MapEntry(key: name, value: git) in taken.entries) {
      final manifest = loadYaml(
        File(p.join(root.path, git['path'] as String, 'pubspec.yaml'))
            .readAsStringSync(),
      ) as YamlMap;
      expect(manifest['name'], name);
      expect(git['url'], manifest['repository']);
      expect(git['ref'], '<commit>');
    }
  });

  // The whole of what an app writes, and the machine as it is before it has
  // ever run pub: an empty cache but for the packages Flutter itself takes, a
  // git that reads GitHub's address from a commit of this tree and no network.
  // What this cannot hold is the app's native builds, which take minutes, both
  // toolchains and the built parent: those are made by hand.
  test('an app with those lines and nothing else resolves both packages from '
      'the commit, asking pub.dev nothing, and analyses clean', () async {
    final shell = SystemShell();
    final served = TestTree.bare();
    final machine = TestTree.bare();
    addTearDown(() {
      for (final tree in [served, machine]) {
        tree.root.deleteSync(recursive: true);
      }
    });
    await served.copyFrom(coreRepository(), shell);
    served.commit();
    final commit = served.idOf('HEAD');

    final cache = p.join(machine.root.path, 'pub-cache');
    final config = await loadPackageConfig(File(packageConfigFile()));
    for (final package in config.packages) {
      final folder = Directory.fromUri(package.root).path;
      if (p.basename(p.dirname(folder)) != 'pub.dev') continue;
      machine.link(
        p.relative(
          p.join(cache, 'hosted', 'pub.dev', p.basename(folder)),
          from: machine.root.path,
        ),
        folder,
      );
    }

    machine
      ..write(
        'app/pubspec.yaml',
        'name: app\n'
            'publish_to: none\n'
            'environment:\n'
            '  sdk: ^3.14.0\n'
            '${_manifestLines().replaceAll('<commit>', commit)}',
      )
      ..write(
        'app/lib/main.dart',
        "import 'package:effects_dart/effects_dart.dart';\n"
            '\n'
            'Future<void> main() async {\n'
            '  final document = await EffectsDocument.start();\n'
            '  await document.dispose();\n'
            '}\n',
      );
    final app = Directory(p.join(machine.root.path, 'app'));
    final url = _taken().values.first['url'] as String;
    final settings = int.parse(Platform.environment['GIT_CONFIG_COUNT'] ?? '0');
    final environment = {
      'PUB_CACHE': cache,
      'GIT_ALLOW_PROTOCOL': 'file',
      'GIT_CONFIG_COUNT': '${settings + 1}',
      'GIT_CONFIG_KEY_$settings': 'url.${served.root.uri}.insteadOf',
      'GIT_CONFIG_VALUE_$settings': url,
    };

    final got = await shell.capture(
      'flutter',
      ['pub', 'get', '--offline'],
      directory: app,
      environment: environment,
    );
    expect(got.exitCode, 0, reason: '${got.stdout}${got.stderr}');
    final lock =
        (loadYaml(File(p.join(app.path, 'pubspec.lock')).readAsStringSync())
                as YamlMap)['packages']
            as YamlMap;
    for (final MapEntry(key: name, value: git) in _taken().entries) {
      final entry = lock[name] as YamlMap;
      expect(entry['source'], 'git', reason: name);
      final description = entry['description'] as YamlMap;
      expect(
        (description['url'], description['path'], description['resolved-ref']),
        (url, git['path'], commit),
        reason: name,
      );
    }

    final analysed = await shell.capture(
      'dart',
      ['analyze', '--fatal-infos'],
      directory: app,
      environment: environment,
    );
    expect(
      analysed.exitCode,
      0,
      reason: '${analysed.stdout}${analysed.stderr}',
    );
  });
}
