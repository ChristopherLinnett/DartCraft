import 'dart:io';

import 'package:package_config/package_config.dart'
    show PackageConfig, PackageConfigError, findPackageConfigAndFile;
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'gate.dart';
import 'packages.dart';
import 'parent.dart';

/// The core every plugin is built on, and the gate package that lives beside
/// it in the same repository: the two whose commit must be written once.
const _corePackage = 'dart_craft';
const _gatePackage = 'craft_gate';

/// The two packages of DartCraft a repository can take from git, so the two
/// whose source may name DartCraft's commit.
const _dartCraftPackages = [_corePackage, _gatePackage];

/// The file a plugin repository names DartCraft's commit in: the one place
/// it is written, as one anchor both DartCraft overrides use.
const _overridesFile = 'pubspec_overrides.yaml';

/// The `pins` stage. In every repository: `parent.yaml` is well formed. In a
/// plugin repository, one whose own package depends on [_corePackage]: its
/// pin names the same CraftBridge commit and version as the pin of the
/// `dart_craft` pub resolved, found through pub's own package configuration
/// so one rule holds for a path, a git and a hosted dependency alike; and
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
  final package = _ownPackage(gate);
  if (package == null ||
      !package.directDependencies.containsKey(_corePackage)) {
    gate.say(
      'gate: pins: no $_corePackage dependency: only the pin itself is '
      'checked',
    );
    return true;
  }
  var passed = await _agreesWithTheResolvedCore(gate, package, own);
  if (!_commitIsWrittenOnce(gate, package)) passed = false;
  return passed;
}

/// The package at the repository's root: the one pub resolves for the
/// repository, so the one whose dependencies make it a plugin repository. A
/// package below the root, such as an example that depends on the core, does
/// not make the core's own repository a plugin's.
Package? _ownPackage(Gate gate) {
  for (final package in gate.packages) {
    if (p.equals(package.directory.path, gate.root.path)) return package;
  }
  return null;
}

/// Whether the repository's own pin names the same commit and version as the
/// pin of the core pub resolved, naming both files and both values at every
/// disagreement.
Future<bool> _agreesWithTheResolvedCore(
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
  return passed;
}

/// The pin of the [_corePackage] pub resolved for [package], or null with a
/// line saying why there is none to read.
///
/// The package is resolved first, exactly as its lock file names it, so the
/// package configuration read is pub's answer for the tree as it stands, never
/// one an earlier resolution left behind. `package:package_config`, the Dart
/// tools' own reader of that file, reads it: it is at the package's own root,
/// a pub workspace's root included, and names every resolved package's root
/// folder for a path, a git and a hosted dependency alike.
Future<Parent?> _readResolvedCore(Gate gate, Package package) async {
  if (!await gate.resolve(package)) return null;
  ({PackageConfig config, File file})? found;
  String? unreadable;
  try {
    found = await findPackageConfigAndFile(package.directory, recurse: false);
  } on FormatException catch (error) {
    unreadable = error.message;
  } on PackageConfigError catch (error) {
    unreadable = '$error';
  }
  if (unreadable != null) {
    gate.say(
      'gate: pins: ${package.directory.path}: pub wrote no package '
      'configuration the Dart tools can read: $unreadable',
    );
    return null;
  }
  if (found == null) {
    gate.say(
      'gate: pins: ${package.directory.path}: pub has made no package '
      'configuration here: run pub get',
    );
    return null;
  }
  final root = found.config[_corePackage]?.root;
  if (root == null) {
    gate.say('gate: pins: ${found.file.path}: pub resolved no $_corePackage');
    return null;
  }
  if (!root.isScheme('file')) {
    gate.say(
      'gate: pins: ${found.file.path}: the resolved $_corePackage names no '
      'folder: $root',
    );
    return null;
  }
  final core = Directory.fromUri(root);
  final pin = File(p.join(core.path, parentFile));
  if (!pin.existsSync()) {
    gate.say(
      'gate: pins: ${pin.path}: the resolved $_corePackage carries no '
      '$parentFile',
    );
    return null;
  }
  try {
    return Parent.read(core);
  } on PinRefusal catch (refusal) {
    gate.say('gate: pins: ${refusal.message}');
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
  final overrides = File(p.join(root.directory.path, _overridesFile));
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
    final second = File(p.join(package.directory.path, _overridesFile));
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
  for (final name in _dartCraftPackages) {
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
  for (final name in _dartCraftPackages) {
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
