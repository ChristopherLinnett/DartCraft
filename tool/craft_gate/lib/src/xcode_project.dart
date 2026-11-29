/// An Xcode project file as Apple's own tool reads it, and what the `ios`
/// stage asks of it: which files its targets build, and which folders it
/// holds as local packages.
///
/// The project is read by `plutil`, which turns a `project.pbxproj` into JSON;
/// nothing here parses the file's own text. What `plutil` reads is the object
/// graph Xcode builds from the file, so a question about it is a question
/// about what Xcode sees.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'shell.dart';

/// The product types of the targets that hold tests: a unit-test bundle and a
/// UI-test bundle.
const _testProductTypes = {
  'com.apple.product-type.bundle.unit-test',
  'com.apple.product-type.bundle.ui-testing',
};

/// The keys of a project's objects that list the objects each is made of: a
/// group's members, a build phase's files, a target's phases and dependencies,
/// a project's targets, and the configurations of either. Each object is in one
/// such list, once, so an id that stands twice in them, in one list or in two,
/// is what two declarations of one id leave.
const _listsOfParts = {
  'children',
  'files',
  'buildPhases',
  'dependencies',
  'targets',
  'buildConfigurations',
};

/// A target of the project: what it is called, whether it holds tests, and the
/// files it builds.
final class XcodeTarget {
  /// The target [name], of [productType], building [sources] and what is in
  /// [synchronized], and keeping its files in [folders].
  XcodeTarget({
    required this.name,
    required this.productType,
    required this.sources,
    required this.synchronized,
    required this.folders,
  });

  /// The name Xcode shows.
  final String name;

  /// The product type, as Xcode names it.
  final String productType;

  /// The files it is told by name to build, each by its place from the folder
  /// of the project: those its sources build phase lists, and those it takes
  /// out of a synchronized folder of another target.
  final Set<String> sources;

  /// The folders it takes whole, each by its place from the folder of the
  /// project, with the files of it that it is told to leave out: every other
  /// file in one is built by the target (Xcode's synchronized folders).
  final Map<String, Set<String>> synchronized;

  /// The folders its files are kept in, each by its place from the folder of
  /// the project: those of the files it builds, those it takes whole, and the
  /// group of its own name, which Xcode makes with a target and which stands
  /// when the target builds nothing in it any more.
  final Set<String> folders;

  /// Whether the target holds tests.
  bool get holdsTests => _testProductTypes.contains(productType);

  /// Whether the target builds [place], a place from the folder of the
  /// project.
  bool builds(String place) =>
      sources.contains(place) ||
      synchronized.entries.any(
        (folder) =>
            p.posix.isWithin(folder.key, place) &&
            !folder.value.contains(place),
      );
}

/// A project file read by `plutil`.
final class XcodeProject {
  XcodeProject._(this.file, this._objects, this._rootObject);

  /// Reads the project file [file] as `plutil` converts it to JSON. Null where
  /// `plutil` cannot read it, which says nothing of what the project holds.
  static Future<XcodeProject?> read(Shell shell, File file) async {
    final answer = await shell.read('/usr/bin/plutil', [
      '-convert',
      'json',
      '-o',
      '-',
      file.path,
    ], directory: file.parent);
    return answer == null ? null : fromJson(file, answer);
  }

  /// The project in [file] whose JSON, as `plutil` writes it, is [json]. Null
  /// where that is no project.
  static XcodeProject? fromJson(File file, String json) {
    try {
      if (jsonDecode(json) case {
        'objects': final Map<String, Object?> objects,
        'rootObject': final String root,
      }) {
        if (objects[root] case Map<String, Object?>()) {
          return XcodeProject._(file, objects, root);
        }
      }
    } on FormatException {
      // Not JSON: plutil answered nothing a project is.
    }
    return null;
  }

  /// The project file.
  final File file;

  final Map<String, Object?> _objects;
  final String _rootObject;

  /// The folder the project's relative paths start from: the one that holds
  /// the `.xcodeproj` folder.
  Directory get folder => file.parent.parent;

  Map<String, Object?>? _object(Object? id) => switch (_objects[id]) {
    final Map<String, Object?> object => object,
    _ => null,
  };

  List<String> _ids(Object? list) => switch (list) {
    final List<Object?> ids => [for (final id in ids) '$id'],
    _ => const [],
  };

  /// The place a reference or a group is at, from the folder of the project,
  /// given the place of the group it stands in: null for a thing whose place
  /// no path from the project gives, as a product in the build folder.
  String? _placeOf(Map<String, Object?> item, String from) {
    final path = item['path'];
    final here = path is String ? path : '';
    return switch (item['sourceTree']) {
      '<group>' => p.posix.normalize(p.posix.join(from, here)),
      'SOURCE_ROOT' => p.posix.normalize(here),
      '<absolute>' => here,
      _ => null,
    };
  }

  bool _onDisk(String place) =>
      FileSystemEntity.typeSync(p.join(folder.path, place)) !=
      FileSystemEntityType.notFound;

  Map<String, String>? _places;

  /// Where each group and each reference reachable from the project's main
  /// group is, by id, as a place from the folder of the project. A reference
  /// that no group leads to has none: Xcode shows it nowhere. One that two
  /// groups lead to, as two declarations of its id leave it, is at the place
  /// of the two that a file is at.
  Map<String, String> get places {
    final found = _places;
    if (found != null) return found;
    final root = _object(_rootObject)!;
    final places = _places = {};
    void walk(String id, String from) {
      final item = _object(id);
      final place = item == null ? null : _placeOf(item, from);
      if (item == null || place == null) return;
      final known = places[id];
      if (known != null && (_onDisk(known) || !_onDisk(place))) return;
      places[id] = place;
      for (final child in _ids(item['children'])) {
        walk(child, place);
      }
    }

    if (root['mainGroup'] case final String main) walk(main, '');
    return places;
  }

  /// What a reference or a group is called in the project: the path it names,
  /// or its name.
  String nameOf(String id) {
    final item = _object(id);
    final named = item?['path'] ?? item?['name'];
    return named is String ? named : id;
  }

  /// Every id that stands twice in the project's lists of parts, with the
  /// objects whose lists hold it. Xcode keeps one object for an id, so two
  /// declarations of it in the file, as two changes merged one after the other
  /// can leave, are read as one and the other's file drops out of the build.
  Map<String, List<String>> get repeatedIds {
    final holders = <String, List<String>>{};
    for (final MapEntry(key: holder, value: object) in _objects.entries) {
      if (object is! Map<String, Object?>) continue;
      for (final key in _listsOfParts) {
        for (final id in _ids(object[key])) {
          (holders[id] ??= []).add(holder);
        }
      }
    }
    return holders..removeWhere((_, lists) => lists.length < 2);
  }

  /// The place of the file [id] stands for, a file reference or a build file
  /// that names one, or null where it stands for none.
  String? fileOf(String id) {
    final reference = _object(id)?['fileRef'] ?? id;
    return _object(reference)?['isa'] == 'PBXFileReference'
        ? places[reference]
        : null;
  }

  /// The targets of the project.
  List<XcodeTarget> get targets => [
    for (final id in _ids(_object(_rootObject)!['targets']))
      if (_object(id) case final Map<String, Object?> target
          when target['isa'] == 'PBXNativeTarget')
        _target(id, target),
  ];

  XcodeTarget _target(String id, Map<String, Object?> target) {
    final sources = {
      for (final phase in _ids(target['buildPhases']))
        if (_object(phase) case final Map<String, Object?> listed
            when listed['isa'] == 'PBXSourcesBuildPhase')
          for (final built in _ids(listed['files'])) ?fileOf(built),
    };
    final synchronized = <String, Set<String>>{};
    final taken = _ids(target['fileSystemSynchronizedGroups']);
    for (final MapEntry(key: group, value: place) in places.entries) {
      // Xcode writes one set of exceptions for a target and a folder: what a
      // target that takes the folder leaves out of it, and what any other
      // takes of it.
      final excepted = {
        for (final exception in _ids(_object(group)?['exceptions']))
          if (_object(exception) case final Map<String, Object?> set
              when set['target'] == id)
            for (final file in _ids(set['membershipExceptions']))
              p.posix.join(place, file),
      };
      if (taken.contains(group)) {
        synchronized[place] = excepted;
      } else {
        sources.addAll(excepted);
      }
    }
    return XcodeTarget(
      name: '${target['name']}',
      productType: '${target['productType']}',
      sources: sources,
      synchronized: synchronized,
      folders: {
        for (final source in sources) p.posix.dirname(source),
        ...synchronized.keys,
        for (final MapEntry(key: group, value: place) in places.entries)
          if (_object(group)?['isa'] == 'PBXGroup' &&
              nameOf(group) == target['name'])
            place,
      },
    );
  }

  /// Whether a build phase of any target takes the reference [id] in as a
  /// file.
  bool inABuildPhase(String id) => _objects.values
      .whereType<Map<String, Object?>>()
      .where((object) => '${object['isa']}'.endsWith('BuildPhase'))
      .any(
        (phase) =>
            _ids(phase['files'])
                .any((built) => _object(built)?['fileRef'] == id),
      );

  /// The ids of the file references a group leads to that stand at [place],
  /// a place from the folder of the project.
  List<String> referencesAt(String place) => [
    for (final entry in places.entries)
      if (entry.value == place &&
          _object(entry.key)?['isa'] == 'PBXFileReference')
        entry.key,
  ];

  /// The places of the file references a group leads to whose path ends in
  /// the folder [name], wherever a group puts them.
  List<String> placesNamed(String name) => [
    for (final entry in places.entries)
      if (p.posix.basename(entry.value) == name &&
          _object(entry.key)?['isa'] == 'PBXFileReference')
        entry.value,
  ];

  /// Whether the reference [id] is a folder Xcode takes as a package, as it
  /// shows a local package: `wrapper`.
  bool isFolderReference(String id) =>
      _object(id)?['lastKnownFileType'] == 'wrapper';
}
