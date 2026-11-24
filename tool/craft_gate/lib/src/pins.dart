import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'gate.dart';
import 'packages.dart';
import 'parent.dart';

/// The core every plugin is built on, as pub names it: with [gatePackage],
/// which lives beside it in the same repository, one of the two whose commit
/// must be written once.
const corePackage = 'dart_craft';

/// The two packages of DartCraft a repository can take from git, so the two
/// whose source may name DartCraft's commit.
const dartCraftPackages = [corePackage, gatePackage];

/// The file a plugin repository names DartCraft's commit in, at its root:
/// the one place it is written, as one anchor both DartCraft overrides use.
const overridesFile = 'pubspec_overrides.yaml';

/// The `pins` stage. In every repository: `parent.yaml` is well formed. In a
/// plugin repository, one whose own package depends on [corePackage]: its
/// pin names the same CraftBridge commit and version, and the same release
/// places or none, as the pin of the `dart_craft` pub resolved, found through
/// pub's own package configuration so one rule holds for a path, a git and a
/// hosted dependency alike; and
/// DartCraft's commit is written once, as one YAML anchor both DartCraft
/// overrides in the override file use, with no manifest and no other
/// override file of the repository taking DartCraft from git.
Future<bool> pinsStage(Gate gate) async {
  Parent own;
  try {
    own = Parent.read(gate.root);
  } on PinRefusal catch (refusal) {
    gate.say('gate: pins: ${refusal.message}');
    return false;
  }
  final package = rootPackageOf(gate.packages, gate.root);
  if (package == null || !takesCoreFromPub(package)) {
    gate.say(
      'gate: pins: no $corePackage dependency: only the pin itself is '
      'checked',
    );
    return true;
  }
  var passed = await agreesWithTheResolvedCore(gate, package, own);
  if (!_commitIsWrittenOnce(gate, package)) passed = false;
  return passed;
}

/// The package at the root of the repository at [root], among its
/// [packages]: the one pub resolves for the repository, so the one whose
/// dependencies make it a plugin repository ([takesCoreFromPub]). A package
/// below the root, such as an example that depends on the core, does not make
/// the core's own repository a plugin's.
Package? rootPackageOf(List<Package> packages, Directory root) {
  for (final package in packages) {
    if (p.equals(package.directory.path, root.path)) return package;
  }
  return null;
}

/// Whether [package], the root package of a repository, takes CraftBridge
/// through the core `dart_craft`: it depends on it, as a plugin repository
/// does. The core's own repository takes CraftBridge itself, and so does any
/// repository whose package does not depend on the core.
bool takesCoreFromPub(Package package) =>
    package.directDependencies.containsKey(corePackage);

/// Whether the repository's own pin names the same commit, version and
/// release places as the pin of the core pub resolved, naming both files and
/// both values at every disagreement: the one comparison of the two, for the
/// `pins` stage and for the command that says a release stands.
Future<bool> agreesWithTheResolvedCore(
  Gate gate,
  Package package,
  Parent own,
) async {
  final core = await _readResolvedCore(gate, package);
  if (core == null) return false;
  var passed = true;
  if (own.commit != core.commit) {
    gate.say(
      'gate: pins: ${own.file.path} and ${core.file.path} disagree on the '
      'CraftBridge commit: ${own.commit} is not ${core.commit}',
    );
    passed = false;
  }
  if (own.version != core.version) {
    gate.say(
      'gate: pins: ${own.file.path} and ${core.file.path} disagree on the '
      'CraftBridge version: ${own.version} is not ${core.version}',
    );
    passed = false;
  }
  // One app takes one copy of the parent, so a plugin takes it from where the
  // core does: a released core beside an unreleased plugin, or two released
  // from two places, name two Swift packages for the one parent.
  final ownPlaces = _placesOf(own);
  final corePlaces = _placesOf(core);
  if (ownPlaces != corePlaces) {
    gate.say(
      'gate: pins: ${own.file.path} and ${core.file.path} disagree on where '
      'the released parent is: $ownPlaces is not $corePlaces',
    );
    passed = false;
  }
  return passed;
}

/// Where [pin] takes the released parent from, in words two pins can be
/// compared by.
String _placesOf(Parent pin) => switch (pin.release) {
  final release? => 'maven ${release.maven}, swift ${release.swift}',
  null => 'no release',
};

/// The pin of the [corePackage] pub resolved for [package], or null with a
/// line saying why there is none to read.
///
/// The package is resolved first, exactly as its lock file names it, so the
/// package configuration read is pub's answer for the tree as it stands, never
/// one an earlier resolution left behind.
Future<Parent?> _readResolvedCore(Gate gate, Package package) async {
  if (!await gate.resolve(package)) return null;
  return (await resolvedCore(
    package,
    (line) => gate.say('gate: pins: $line'),
  ))?.pin;
}

/// The [corePackage] pub resolved for [package] as its package configuration
/// stands, its folder and its pin, or null after [say] has been handed the
/// line that says why there is none to read: the one reader of it, for the
/// `pins` stage and for the command that moves a plugin repository's pin.
/// [resolvedFolderOf] finds it, for a path, a git and a hosted dependency
/// alike.
Future<({Directory folder, Parent pin})?> resolvedCore(
  Package package,
  void Function(String line) say,
) async {
  final resolved = await resolvedFolderOf(package.directory, corePackage);
  final core = resolved.folder;
  if (core == null) {
    say(resolved.problem ?? 'pub resolved no $corePackage');
    return null;
  }
  final pin = File(p.join(core.path, parentFile));
  if (!pin.existsSync()) {
    say('${pin.path}: the resolved $corePackage carries no $parentFile');
    return null;
  }
  try {
    return (folder: core, pin: Parent.read(core));
  } on PinRefusal catch (refusal) {
    say(refusal.message);
    return null;
  }
}

/// Whether DartCraft's commit is written once in the repository whose root
/// package is [root]: both DartCraft overrides in the root's override file
/// share one YAML anchor, and nothing else pub reads a source from takes
/// DartCraft from git. That is every section of every package's manifest, an
/// example's below the root included, and the override file of any package
/// but the root.
bool _commitIsWrittenOnce(Gate gate, Package root) {
  final overrides = File(p.join(root.directory.path, overridesFile));
  var passed = true;
  for (final package in gate.packages) {
    final manifest = File(p.join(package.directory.path, Package.manifest));
    for (final (kind, named) in [
      ('dependency', package.directDependencies),
      ('override', package.overrides),
    ]) {
      if (!_takesNoneFromGit(gate, manifest, kind, named, overrides)) {
        passed = false;
      }
    }
    if (identical(package, root)) continue;
    final second = File(p.join(package.directory.path, overridesFile));
    final (:parses, :named) = _overridesIn(gate, second);
    if (!parses ||
        !_takesNoneFromGit(gate, second, 'override', named, overrides)) {
      passed = false;
    }
  }
  if (!_oneAnchor(gate, overrides)) passed = false;
  return passed;
}

/// Whether none of what [file] names, as [named] gives it, takes a package of
/// DartCraft from git: [file] is no place DartCraft's commit is written, and
/// each [kind] of entry there that takes one from git is named in a line,
/// with the commit it names when it names one and with [overrides], the one
/// file that may.
bool _takesNoneFromGit(
  Gate gate,
  File file,
  String kind,
  Map<Object?, Object?> named,
  File overrides,
) {
  var passed = true;
  for (final name in dartCraftPackages) {
    final Object? spec = named[name];
    final YamlNode? git = spec is YamlMap ? spec.nodes['git'] : null;
    if (git == null) continue;
    final ref = git is YamlMap ? git.nodes['ref'] : null;
    if (ref != null) {
      gate.say(
        'gate: pins: ${file.path}: the $name $kind names DartCraft\'s commit '
        '${ref.span.text}: it is written once, in ${overrides.path}',
      );
    } else {
      gate.say(
        'gate: pins: ${file.path}: the $name $kind takes DartCraft from git: '
        'only ${overrides.path} names commits',
      );
    }
    passed = false;
  }
  return passed;
}

/// What the override file [file] overrides, each name with its specification
/// as `package:yaml` reads it, and whether the file could be read at all: a
/// file that is not there overrides nothing, and one YAML cannot parse is
/// named in a line.
({bool parses, Map<Object?, Object?> named}) _overridesIn(
  Gate gate,
  File file,
) {
  if (!file.existsSync()) return (parses: true, named: const {});
  final Object? document;
  try {
    document = loadYaml(file.readAsStringSync(), sourceUrl: file.uri);
  } on YamlException catch (error) {
    gate.say('gate: pins: ${file.path} does not parse: ${error.message}');
    return (parses: false, named: const {});
  }
  final Object? overrides = document is YamlMap
      ? document['dependency_overrides']
      : null;
  return (parses: true, named: overrides is YamlMap ? overrides : const {});
}

/// Whether the DartCraft overrides in [file] name DartCraft's commit once:
/// each that takes DartCraft from git names the commit in its `ref`, and the
/// refs of the two, when both are there, are one anchor and its alias.
///
/// An anchor and its alias are one node of the document: `package:yaml` hands
/// an alias the very node its anchor names. Two literals, however equal, are
/// each a node of their own, at their own place in the file, so equal text
/// can never pass for one anchor.
bool _oneAnchor(Gate gate, File file) {
  final (:parses, :named) = _overridesIn(gate, file);
  if (!parses) return false;
  final refs = <(String, YamlNode)>[];
  for (final name in dartCraftPackages) {
    final Object? spec = named[name];
    final YamlNode? git = spec is YamlMap ? spec.nodes['git'] : null;
    if (git == null) continue;
    final ref = git is YamlMap ? git.nodes['ref'] : null;
    final Object? commit = ref?.value;
    if (ref == null || commit == null) {
      gate.say(
        'gate: pins: ${file.path}: the $name override takes DartCraft from '
        'git with no ref: DartCraft is taken at its commit, $commitForm',
      );
      return false;
    }
    // Pub reads the ref as YAML types it, and refuses one that is no text,
    // as a commit of digits is unquoted.
    if (commit is! String) {
      gate.say(
        "gate: pins: ${file.path}: the $name override's ref, ${ref.span.text}, "
        'is no text to YAML, and pub takes a ref only as text: write the '
        'commit quoted',
      );
      return false;
    }
    if (!isCommitText(commit)) {
      gate.say(
        'gate: pins: ${file.path}: the $name override names DartCraft with '
        '$commit: DartCraft is taken at its commit, $commitForm',
      );
      return false;
    }
    refs.add((name, ref));
  }
  if (refs.length < 2) return true;
  final [(coreName, coreRef), (gateName, gateRef)] = refs;
  if (identical(coreRef, gateRef)) return true;
  if (coreRef.value == gateRef.value) {
    gate.say(
      'gate: pins: ${file.path}: the $coreName override and the $gateName '
      "override repeat DartCraft's commit ${coreRef.value} instead of naming "
      'it once as one anchor and its alias',
    );
    return false;
  }
  gate.say(
    'gate: pins: ${file.path}: the $coreName override names DartCraft\'s '
    'commit ${coreRef.value} and the $gateName override names '
    "${gateRef.value}: DartCraft's commit is written once",
  );
  return false;
}
