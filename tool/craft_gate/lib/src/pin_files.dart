import 'generators.dart';
import 'parent.dart';

/// The name of the file [craftbridgeProperties] writes, where a plugin's build
/// keeps it.
const craftbridgePropertiesName = 'craftbridge.properties';

/// The Maven group of the parent's Kotlin libraries, by which the plugins'
/// build files take them: a release of another group is none of theirs.
const craftbridgeGroup = 'io.github.christopherlinnett.craftbridge';

/// The key of the one line [craftbridgePropertiesName]'s file gives only for
/// some pins: how the files of a release lie, for a release that is no Maven
/// repository ([ParentRelease.pattern]).
const craftbridgePatternKey = 'pattern';

/// Each line of that file, in order: its key, and what the key says of a pin
/// and of the plugin's modules, or null for a pin the file has no such line
/// for. The one list of them, so the file's writer and the `android` stage,
/// which holds a file written earlier to giving every key, cannot disagree.
final List<(String, String? Function(Parent pin, List<String> modules))>
_craftbridgeLines = [
  ('version', (pin, _) => pin.libraryVersion),
  ('modules', (_, modules) => modules.join(',')),
  ('repository', (pin, _) => pin.release?.maven ?? ''),
  (craftbridgePatternKey, (pin, _) => pin.release?.pattern),
  ('folder', (pin, _) => pin.shortCommit),
  ('maven', (_, _) => builtParentMaven),
  ('unset', (_, _) => parentsNotSet),
  ('missing', (pin, _) => pin.notBuiltIn('{folder}')),
];

/// What is said of a pin file that lacks a key `parent.gradle.kts` reads, after
/// the key: the script's own words, which the `android` stage says for it
/// before any build, and a test holds the two to one sentence.
const pinFileWrittenEarlier =
    'an earlier generator wrote this file; write it again with dart run '
    'craft_gate:generate, in the repository the file is in';

/// The keys [craftbridgePropertiesName]'s file gives for every pin, in the
/// order it writes them: `parent.gradle.kts` reads of these what it needs, and
/// [craftbridgePatternKey] where the file gives it.
Iterable<String> get craftbridgePropertiesKeys => _craftbridgeLines
    .map((line) => line.$1)
    .where((key) => key != craftbridgePatternKey);

/// The name a plugin's Swift manifest gives the parent's Swift package while it
/// takes it by path, from a built parent, which leaves the name to the manifest.
const _builtSwiftPackage = 'SwiftEffects';

/// The name Swift Package Manager gives the package it takes by [url], which a
/// manifest names its products by: the url's last part, without `.git`. Null
/// where [url] ends in no name, so no manifest could name a product of it.
String? swiftPackageName(String url) {
  final last = url.split(RegExp('[/:]')).last;
  final name = last.endsWith('.git')
      ? last.substring(0, last.length - '.git'.length)
      : last;
  return name.isEmpty ? null : name;
}

/// The text of a plugin's `android/generated/craftbridge.properties`, written
/// by the generator [generator]: what `parent.gradle.kts` reads to find the
/// parent's Kotlin libraries and to hold the plugin's [modules] of them to the
/// pinned version.
///
/// It is written from [pin] alone, the repository's `parent.yaml` as its one
/// reader gives it, and from no file of the built parent: Gradle refuses in
/// the reader's own two sentences, which the file carries to it, with
/// `{folder}` where Gradle fills in the place it looked. It carries the place
/// of the Maven repository in the built parent too ([builtParentMaven]), so
/// the build logic holds no copy of what the parent's builder writes.
String craftbridgeProperties(
  Parent pin, {
  required String generator,
  required List<String> modules,
}) => [
  generatedHeader(generator, craftbridgePropertiesName),
  for (final (key, value) in _craftbridgeLines)
    if (value(pin, modules) case final given?) '$key=$given',
  '',
].join('\n');

/// The one name a Swift package's manifest has, wherever the package lies:
/// the name the Swift tools read it by, and the one name a `file` generator
/// owns it under.
const packageManifestName = 'Package.swift';

/// The option of the `swift_package` generator that says the package holds
/// Pigeon's generated Swift, and so keeps it in the older language mode. A
/// generator's command without it writes the same manifest in the tools' own
/// mode, which is how the `ios` stage gets its Swift 6 manifest.
const pigeonSwiftOption = 'pigeon-swift';

/// The text of a plugin's `ios/<package>/Package.swift`, written by the
/// generator [generator].
///
/// The [package] reaches the parent's Swift library for each of its [modules]
/// (`core`, and `effects` for a plugin of that Craft app), and the core plugin
/// [corePlugin] when it is built on one. [pigeonSwift] says that Pigeon's
/// generated Swift is in it, which compiles in Swift 5 language mode only.
///
/// The manifest carries the pinned commit itself and reads no file to check
/// it, because SwiftPM caches a manifest's result and does not see a file
/// change, only an environment change.
String swiftPackage(
  Parent pin, {
  required String generator,
  required String package,
  required List<String> modules,
  required bool pigeonSwift,
  String? corePlugin,
}) {
  final product = package.replaceAll('_', '-');
  final release = pin.release;
  final parentPackage = release == null
      ? _builtSwiftPackage
      : swiftPackageName(release.swift) ??
            (throw FormatException(
              '${pin.file.path}: craftbridge/release/swift is ${release.swift}, '
              'which ends in no name to take its products by',
            ));
  final parentDependency = release != null
      ? '''
let craftbridge: Package.Dependency = .package(url: "${release.swift}", exact: "${pin.version}")
'''
      : '''
// One place for every plugin of every repository, named by $parentsVariable alone, and in it one folder per
// pinned commit that is never changed after it is made, so a parent of another commit cannot be there. There is
// no default: a manifest that cannot see the variable refuses with the fix. Resolved, so that every manifest
// names the one package at the one path: Xcode refuses one package at two paths.
guard let parents = ProcessInfo.processInfo.environment["$parentsVariable"], !parents.isEmpty else {
  fatalError("$parentsNotSet")
}
let parent = URL(fileURLWithPath: parents).appendingPathComponent("${pin.shortCommit}").resolvingSymlinksInPath()
if !FileManager.default.fileExists(atPath: parent.appendingPathComponent("$builtParentSwiftPackage/Package.swift").path) {
  fatalError("${pin.notBuiltIn(r'\(parent.path)')}")
}
let craftbridge: Package.Dependency = .package(name: "$parentPackage", path: parent.appendingPathComponent("$builtParentSwiftPackage").path)
''';
  // The core plugin is named exactly so: Flutter finds a plugin's dependencies on other plugins with the regular
  // expression `"\.\./([^"]+)"` over the manifest.
  final coreDependency = corePlugin == null
      ? ''
      : '    .package(name: "$corePlugin", path: "../$corePlugin"),\n';
  final coreProduct = corePlugin == null
      ? ''
      : '        .product(name: "${corePlugin.replaceAll('_', '-')}", package: "$corePlugin"),\n';
  final moduleProducts = [
    for (final module in modules)
      '        .product(name: "${_swiftProduct(module)}", package: "$parentPackage"),\n',
  ].join();
  // SwiftPM takes a line above the tools-version line only from tools-version 6.0 on, and that version compiles in
  // Swift 6 language mode, as the parent does. Pigeon's generated Swift is the one thing in that mode it does not
  // compile in ("sending 'api' risks causing data races"), so a package that holds it alone stays in Swift 5 mode.
  final languageModes = pigeonSwift ? ',\n  swiftLanguageModes: [.v5]' : '';
  return '''
${generatedHeader(generator, packageManifestName)}
// swift-tools-version: 6.0

import Foundation
import PackageDescription

$parentDependency
let package = Package(
  name: "$package",
  platforms: [.iOS("17.0")],
  products: [.library(name: "$product", targets: ["$package"])],
  dependencies: [
    craftbridge,
$coreDependency    .package(name: "FlutterFramework", path: "../FlutterFramework"),
  ],
  targets: [
    .target(
      name: "$package",
      dependencies: [
$moduleProducts$coreProduct        .product(name: "FlutterFramework", package: "FlutterFramework"),
      ]
    )
  ]$languageModes
)
''';
}

/// The parent's Swift product that carries [module]'s library.
String _swiftProduct(String module) => switch (module) {
  'core' => 'CraftBridge',
  'effects' => 'CraftBridgeEffects',
  _ => throw FormatException('no Swift product is known for module $module'),
};
