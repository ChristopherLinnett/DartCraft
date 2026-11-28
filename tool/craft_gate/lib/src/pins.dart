import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'gate.dart';
import 'packages.dart';
import 'parent.dart';
import 'recordings.dart';

/// The core every plugin is built on, as pub names it. It is one package under
/// [packagesFolder], and the only package under it that another may depend
/// on.
const corePackage = 'dart_craft';

/// The folder whose packages the sibling rule cuts: a plugin package depends
/// on [corePackage] and on no other package under it, [corePackage] depends
/// on none of them, and everything an app needs that two plugins share goes
/// into [corePackage].
const packagesFolder = 'packages';

/// The file that would name dependency overrides beside a manifest. Pub itself
/// refuses to override a package the workspace resolves, so no such file has a
/// place anywhere in the tree.
const overridesFile = 'pubspec_overrides.yaml';

/// The `pins` stage. The repository has one `parent.yaml`, at its root, and it
/// is well formed; no `pubspec_overrides.yaml` lies anywhere in the tree;
/// every edge between the packages under [packagesFolder] obeys the rule in
/// [packagesFolder]'s words above; and the recordings a move of the pin makes
/// again are registered soundly.
Future<bool> pinsStage(Gate gate) async {
  try {
    Parent.read(gate.root);
  } on PinRefusal catch (refusal) {
    gate.say('gate: pins: ${refusal.message}');
    return false;
  }
  final files = await filesOf(gate.root, gate.shell);
  var passed = true;
  if (!_pinsTheRootHolds(gate, files)) passed = false;
  if (!_noOverrideFiles(gate, files)) passed = false;
  if (!_siblingEdges(gate)) passed = false;
  if (!_recordingsSound(gate)) passed = false;
  return passed;
}

/// Whether the registry of the recordings a move of the pin makes again
/// ([recordingsSection]) can be run. A move refuses one that cannot, with
/// nothing changed, so a registry held by no stage would be found only by
/// the next move, which could then not be made in one command.
bool _recordingsSound(Gate gate) {
  final registry = RecordingRegistry.read(gate.root);
  for (final problem in registry.problems) {
    gate.say('gate: pins: $problem');
  }
  return registry.isSound;
}

/// Whether every `parent.yaml` of the tree is the root's: the repository is
/// built against one commit of the parent, and the one reader of the pin, and
/// every command that shares it, take it from the root alone.
bool _pinsTheRootHolds(Gate gate, List<String> files) {
  final extra = files.where((file) => p.basename(file) == parentFile);
  var passed = true;
  for (final file in extra) {
    if (p.equals(file, parentFile)) continue;
    gate.say(
      'gate: pins: $file: the one $parentFile is the root\'s: a package '
      'takes the commit the root pins, and the generated pin files carry it '
      'to Gradle and to the Swift tools',
    );
    passed = false;
  }
  return passed;
}

/// Whether the tree holds no `pubspec_overrides.yaml`. The workspace resolves
/// every member by name; pub refuses an override of one outright, so such a
/// file could only ever lie about where a package comes from.
bool _noOverrideFiles(Gate gate, List<String> files) {
  final found = files.where((file) => p.basename(file) == overridesFile);
  for (final file in found) {
    gate.say(
      'gate: pins: $file: no $overridesFile has a place in a pub workspace: '
      'pub refuses to override a package the workspace resolves, so the file '
      'could only ever lie about where a package comes from',
    );
  }
  return found.isEmpty;
}

/// Whether every edge between packages under [packagesFolder] obeys the rule:
/// a plugin depends on [corePackage] and on no other package under it, and
/// [corePackage] on none of them. An example belongs to the package beside
/// which it stands, and depends on that package and on [corePackage].
///
/// The edge is named by the manifest that writes it and the line of the
/// dependency, which the file is read for: a rule this repository stands on
/// fails by pointing.
bool _siblingEdges(Gate gate) {
  // Every package under packages/, each with the folder of the tree package
  // it is part of: packages/<folder> for the package itself, and for an
  // example, or any other package nested below one, that same first folder.
  final homes = <Package, String>{};
  for (final package in gate.packages) {
    final relative = p.relative(package.directory.path, from: gate.root.path);
    final parts = p.split(relative);
    if (parts.first != packagesFolder || parts.length < 2) continue;
    homes[package] = parts[1];
  }
  // The names a sibling edge can be drawn to, with the folder they live in:
  // an edge is told by the manifest that reads one, not by the name alone,
  // since the manifest of the folder it sits in is the dependency itself.
  final named = <String, String>{};
  for (final package in homes.keys) {
    named[package.name] = homes[package]!;
  }
  var passed = true;
  for (final package in homes.keys) {
    final home = homes[package]!;
    final manifest = p.relative(
      p.join(package.directory.path, Package.manifest),
      from: gate.root.path,
    );
    final lines = _dependencyLines(package);
    for (final dependency in package.directDependencies.keys) {
      final other = named[dependency];
      if (other == null || other == home) continue;
      if (dependency == corePackage && home != corePackage) continue;
      gate.say(
        'gate: pins: $manifest:${lines[dependency] ?? 0}: $dependency is a '
        'sibling of the package this manifest is: a plugin depends on '
        '$corePackage, and on no other package under $packagesFolder/, and '
        '$corePackage depends on none of them',
      );
      passed = false;
    }
  }
  return passed;
}

/// The line each direct dependency of [package] stands on in its own manifest,
/// in its dependencies and its dev dependencies alike. The manifest is read
/// with the YAML reader's own spans, which is the same read pub makes of the
/// file's structure.
Map<String, int> _dependencyLines(Package package) {
  final file = File(p.join(package.directory.path, Package.manifest));
  final document = loadYamlNode(file.readAsStringSync(), sourceUrl: file.uri);
  if (document is! YamlMap) return {};
  final lines = <String, int>{};
  for (final section in ['dependencies', 'dev_dependencies']) {
    final Object? named = document.nodes[section];
    if (named is! YamlMap) continue;
    for (final key in named.nodes.keys.whereType<YamlNode>()) {
      if (key.value case final String name) {
        lines[name] ??= key.span.start.line + 1;
      }
    }
  }
  return lines;
}
