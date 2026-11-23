import 'generators.dart';
import 'parent.dart';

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
}) =>
    '${generatedHeader(generator, 'craftbridge.properties')}\n'
    'version=${pin.libraryVersion}\n'
    'modules=${modules.join(',')}\n'
    'repository=${pin.release?.maven ?? ''}\n'
    'folder=${pin.shortCommit}\n'
    'maven=$builtParentMaven\n'
    'unset=$parentsNotSet\n'
    'missing=${pin.notBuiltIn('{folder}')}\n';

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
let craftbridge: Package.Dependency = .package(name: "SwiftEffects", path: parent.appendingPathComponent("$builtParentSwiftPackage").path)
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
      '        .product(name: "${_swiftProduct(module)}", package: "SwiftEffects"),\n',
  ].join();
  // SwiftPM takes a line above the tools-version line only from tools-version 6.0 on, and that version compiles in
  // Swift 6 language mode, as the parent does. Pigeon's generated Swift is the one thing in that mode it does not
  // compile in ("sending 'api' risks causing data races"), so a package that holds it alone stays in Swift 5 mode.
  final languageModes = pigeonSwift ? ',\n  swiftLanguageModes: [.v5]' : '';
  return '''
${generatedHeader(generator, 'Package.swift')}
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
