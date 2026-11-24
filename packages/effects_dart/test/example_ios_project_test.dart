// Flutter adds the plugin's own Swift package to its example app's Xcode project as a local package, which
// Xcode takes in place of the package the app's build reaches through `Flutter/ephemeral/Packages/.packages`.
// Taken from where it is written, the plugin's manifest names a sibling plugin at `../<name>`, a folder that
// only the `.packages` layout has, so Xcode says the package cannot be accessed whenever a resolution reads
// the folder that is not there. A local package of the project for each such sibling, as Flutter writes for
// `FlutterFramework`, takes that name away from the manifest's path, so no folder is read.
//
// The Swift Package Manager reads the manifest and `plutil` the project, as Flutter's own migration does. Both
// are a Mac's, the one system that builds this project, and the manifest needs the built parent to be read.

import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/workbench.dart';

/// Where Flutter links each plugin for an app's build, from the folder of the app's Xcode project.
const String _linkedPackages = 'Flutter/ephemeral/Packages/.packages';

/// What [tool] prints as JSON for [arguments].
Map<String, Object?> _jsonFrom(String tool, List<String> arguments) {
  final ProcessResult result = Process.runSync(tool, arguments);
  expect(
    result.exitCode,
    0,
    reason: '$tool ${arguments.join(' ')}: ${result.stderr}',
  );
  return jsonDecode('${result.stdout}') as Map<String, Object?>;
}

/// The packages the manifest of the package in [folder] names by a path beside that folder, in its order.
List<String> siblingPackages(String folder) {
  final Directory scratch = Directory.systemTemp.createTempSync('manifest');
  addTearDown(() => scratch.deleteSync(recursive: true));
  final Map<String, Object?> manifest = _jsonFrom('swift', <String>[
    'package',
    '--package-path',
    folder,
    '--scratch-path',
    scratch.path,
    '--manifest-cache',
    'none',
    'dump-package',
  ]);
  final String beside = p.dirname(Directory(folder).resolveSymbolicLinksSync());
  return <String>[
    for (final Object? dependency in manifest['dependencies']! as List<Object?>)
      for (final Object? local
          in (dependency! as Map<String, Object?>)['fileSystem']
                  as List<Object?>? ??
              const <Object?>[])
        if ((local! as Map<String, Object?>)['path'] case final String path
            when p.dirname(path) == beside)
          p.basename(path),
  ];
}

/// Where the project's groups place each of its folder references, from the folder of the project.
Set<String> localPackages(String projectFile) {
  final Map<String, Object?> project = _jsonFrom('/usr/bin/plutil', <String>[
    '-convert',
    'json',
    '-o',
    '-',
    projectFile,
  ]);
  final Map<String, Object?> objects =
      project['objects']! as Map<String, Object?>;
  Map<String, Object?> entry(Object? id) =>
      objects[id]! as Map<String, Object?>;
  final Set<String> places = <String>{};
  void walk(Object? id, String from) {
    final Map<String, Object?> item = entry(id);
    if (item['sourceTree'] != '<group>') return;
    final String place = p.join(from, item['path'] as String? ?? '');
    if (item['isa'] == 'PBXGroup') {
      for (final Object? child in item['children']! as List<Object?>) {
        walk(child, place);
      }
    } else if (item['isa'] == 'PBXFileReference' &&
        item['lastKnownFileType'] == 'wrapper') {
      places.add(place);
    }
  }

  walk(entry(project['rootObject'])['mainGroup'], '');
  return places;
}

void main() {
  final String manifestFolder = p.join(repositoryRoot.path, 'ios/effects_dart');
  final String projectFile = p.join(
    repositoryRoot.path,
    'example/ios/Runner.xcodeproj/project.pbxproj',
  );

  group(
    'the example project',
    () {
      // A test that read no sibling would hold nothing.
      test(
        'reads the core among the siblings the plugin\'s manifest names',
        () {
          expect(siblingPackages(manifestFolder), contains('dart_craft'));
        },
      );

      test('holds a local package for each sibling the plugin\'s manifest '
          'names by a path', () {
        final Set<String> held = localPackages(projectFile);
        expect(
          <String>[
            for (final String name in siblingPackages(manifestFolder))
              if (!held.contains(p.join(_linkedPackages, name))) name,
          ],
          isEmpty,
          reason:
              'example/ios/Runner.xcodeproj/project.pbxproj has no local package that its groups place at '
              '$_linkedPackages/<name> for these siblings of ios/effects_dart/Package.swift',
        );
      });
    },
    skip: Platform.isMacOS ? runWithoutParent() : 'plutil and the Swift Package Manager read the project and the manifest on a Mac alone',
  );
}
