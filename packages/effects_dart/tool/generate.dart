// The generator of the typed Dart facade: it reads the facade model and the
// engine surface of the built CraftBridge parent the gate hands it, the one of
// the commit `parent.yaml` pins, and writes the Dart facade into the folder
// the gate hands it as its last argument.
//
//   dart run tool/generate.dart <built parent> <folder to write>
//
// It is registered in `tool/gate.yaml` with `needs: parent`, and run only by
// `dart run craft_gate:generate` and the gate's `generated` stage. Which
// commit is pinned and where its built parent lies are the gate's to know:
// this program reads only the folder it is handed.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';

import 'generator/emit.dart';
import 'generator/model.dart';
import 'generator/plan.dart';
import 'generator/refusal.dart';
import 'generator/scope.dart';

/// The name this generator is registered under in `tool/gate.yaml`, which the
/// first line of every file it writes names.
const String generatorName = 'effects-facade';

/// The facade model, by its path in a built parent.
const String facadeModelFile = 'model/facade-model.json';

/// The engine's surface, by its path in a built parent.
const String surfaceFile = 'model/api-surface.json';

/// This package's folder: the one holding this tool's manifest, found from
/// the script's place first and the folder the program runs in second.
Directory _packageRoot() {
  for (final Directory candidate in <Directory>[
    File(Platform.script.toFilePath()).parent.parent,
    Directory.current,
  ]) {
    if (File(p.join(candidate.path, 'pubspec.yaml')).existsSync() &&
        Directory(p.join(candidate.path, 'lib')).existsSync()) {
      return candidate;
    }
  }
  throw const Refusal(
    'this program runs where no package holds both a manifest and a lib',
  );
}

Future<void> main(List<String> arguments) async {
  if (arguments.length != 2) {
    stderr.writeln(
      'usage: dart run tool/generate.dart <built parent> <folder to write>',
    );
    exitCode = 64;
    return;
  }
  try {
    // The package this generator writes into is the one holding the tool,
    // not the repository the gate runs from: in a workspace the two differ.
    // The script names the tool's folder when Dart can see it; a compiled
    // start knows its own folder only as far as its file goes, so the folder
    // it runs in stands for the package where the script's own folder does
    // not: the one of the two that holds this package's manifest and lib.
    final Directory root = _packageRoot();
    final Directory parent = Directory(arguments.first);
    final FacadeModel model = FacadeModel.fromJson(
      _readJson(parent, facadeModelFile),
    );
    final Surface surface = Surface.fromJson(_readJson(parent, surfaceFile));
    final FacadePlan plan = planFacade(model, surface, await readScope(root));
    final Map<String, String> files = writeFacade(
      plan,
      generator: generatorName,
      language: _languageVersion(root),
    );
    final Directory place = Directory(arguments.last)
      ..createSync(recursive: true);
    for (final MapEntry<String, String> file in files.entries) {
      File(p.join(place.path, file.key)).writeAsStringSync(file.value);
    }
  } on Refusal catch (refusal) {
    stderr.writeln('generate: refused: $refusal');
    exitCode = 1;
  } on YamlException catch (error) {
    stderr.writeln('generate: ${error.message}');
    exitCode = 1;
  } on FileSystemException catch (error) {
    stderr.writeln('generate: ${error.message}: ${error.path}');
    exitCode = 1;
  }
}

/// The JSON of [name], a file of the built [parent], refusing by name a
/// parent that holds no such file: one built from a commit that wrote none,
/// or a folder that is no built parent at all.
Object? _readJson(Directory parent, String name) {
  final File file = File(p.join(parent.path, name));
  if (!file.existsSync()) {
    throw Refusal(
      'the built parent ${parent.path} holds no $name, which the facade is '
      'generated from',
    );
  }
  try {
    return jsonDecode(file.readAsStringSync());
  } on FormatException catch (error) {
    throw Refusal('${file.path} is not JSON: ${error.message}');
  }
}

/// The Dart language version the package is formatted as: the lowest its
/// `pubspec.yaml` allows, which `dart format` takes as well.
Version _languageVersion(Directory root) {
  final Object? yaml = loadYaml(
    File(p.join(root.path, 'pubspec.yaml')).readAsStringSync(),
  );
  if (yaml is YamlMap) {
    if (yaml['environment'] case final YamlMap environment) {
      if (environment['sdk'] case final String sdk) {
        final VersionConstraint constraint = VersionConstraint.parse(sdk);
        if (constraint is VersionRange) {
          final Version? lowest = constraint.min;
          if (lowest != null) return lowest;
        }
      }
    }
  }
  throw const Refusal(
    'pubspec.yaml names no Dart SDK constraint with a lowest version',
  );
}
