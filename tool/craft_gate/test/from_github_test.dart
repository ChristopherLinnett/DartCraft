import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:html/dom.dart' show DocumentFragment, Element;
import 'package:html/parser.dart' as html;
import 'package:markdown/markdown.dart' as md;
import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'test_tree.dart';

/// Where the root's README tells an app how it takes the packages: the name a
/// link gives the place, which GitHub makes of its heading.
const _section = 'use-it-from-github';

/// The README in [folder] of the repository, its root when it names none, as
/// GitHub shows it.
DocumentFragment _readme([String folder = '']) => html.parseFragment(
  md.markdownToHtml(
    File(p.join(coreRepository().path, folder, 'README.md')).readAsStringSync(),
    extensionSet: md.ExtensionSet.gitHubWeb,
  ),
);

/// What stands under [_section], up to the next heading of its level.
Iterable<Element> _told() => _readme().children
    .skipWhile((block) => block.id != _section)
    .skip(1)
    .takeWhile((block) => block.localName != 'h2');

/// The lines the section gives an app's `pubspec.yaml`: its one yaml block.
String _manifestLines() => _told()
    .expand((block) => block.querySelectorAll('code.language-yaml'))
    .single
    .text;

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

/// The one tag the lines take every package at.
String _release() =>
    {for (final git in _taken().values) git['ref'] as String}.single;

void main() {
  test('each package\'s README sends an app there, and repeats none of what it '
      'tells', () {
    final told = {for (final block in _told()) block.text};
    for (final MapEntry(key: name, value: git) in _taken().entries) {
      final readme = _readme(git['path'] as String);
      final link = 'a[href="${git['url']}#$_section"]';
      expect(readme.querySelector(link), isNotNull, reason: name);
      final own = {for (final block in readme.children) block.text};
      expect(own.intersection(told), isEmpty, reason: name);
    }
  });

  // The last release's tag, which a move of the pin leaves as it is, so it is
  // the version the packages declare or an earlier one. A tag with a letter
  // before the version, or a branch, is no version and fails here.
  test('the lines take each published package from its own folder of the '
      'repository its manifest names, all at the tag of one release, none '
      'later than the version it declares', () {
    final root = coreRepository();
    final taken = _taken();
    expect(taken.keys, unorderedEquals(['dart_craft', 'effects_dart']));
    final release = Version.parse(_release());
    for (final MapEntry(key: name, value: git) in taken.entries) {
      final manifest = loadYaml(
        File(p.join(root.path, git['path'] as String, 'pubspec.yaml'))
            .readAsStringSync(),
      ) as YamlMap;
      expect(manifest['name'], name);
      expect(git['url'], manifest['repository']);
      expect(
        release,
        lessThanOrEqualTo(Version.parse(manifest['version'] as String)),
        reason: name,
      );
    }
  });

  // The whole of what an app writes, and the machine as it is before it has
  // ever run pub: an empty cache but for the packages Flutter itself takes, a
  // git that reads GitHub's address from a commit of this tree, under the tag
  // the lines name, and no network. What this cannot hold is the app's native
  // builds, which take minutes, both toolchains and the download of the
  // parent's release: those are made by hand.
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
    served
      ..commit()
      ..git(['tag', _release()]);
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
            '${_manifestLines()}',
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
